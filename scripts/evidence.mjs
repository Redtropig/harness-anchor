#!/usr/bin/env node
/**
 * evidence.mjs — Evidence that a feature is done, entered into feature_list.json by the
 * program that has seen it, and tied to the code it was seen with.
 *
 * A model that writes its evidence by hand can name a log that does not exist, a commit that
 * never was, or a test run from before the last change. This runs the check and enters what
 * has happened: the command, the exit code, the time, the commit, and a fingerprint of the
 * code. Later that fingerprint tells whether the code is still the same.
 *
 *   run  [--feature <id>] [--criterion <n>]... [--log-only] -- <command>
 *        Runs the command here, in bash with pipefail, shows what it prints, and saves that
 *        in .harness-anchor/. If it passes, it is entered as evidence for these criteria (1
 *        is the first). Run again, a command replaces its earlier result and keeps its
 *        criteria. Without a criterion, or with --log-only, only the log is written.
 *   note [--feature <id>] --criterion <n>... <what was looked at, and what was seen>
 *        For what no command can tell.
 *   add  [--feature <id>] [--criterion <n>]... <log>...
 *        Enters checks that were run with --log-only, for example by a reviewer.
 *   pass [--feature <id>]
 *        Marks the feature as pass if every criterion has evidence and the code has not
 *        changed since. Otherwise it says what is missing, and changes nothing.
 *   show [--feature <id>]
 *        Prints what there is for each criterion, for the features that are in-progress and
 *        those that have passed since session-handoff.md was written.
 *   goal [--feature <id>]
 *        Prints a line for Claude Code's /goal, which keeps a session at work until a second
 *        model finds that the condition is met.
 *
 * Without --feature it is the one that is in-progress. The project is the one around the
 * current folder. A check that should fail says so itself: -- '! tool broken.csv'
 *
 * Exit: for run, the exit code of the command. Otherwise 0 done · 3 not passed · 2 refused,
 *       before anything was run or written.
 *
 * `run` runs whatever it is given. Whoever allows this script without a question allows
 * every command.
 */
import { spawn, spawnSync } from 'node:child_process';
import {
    appendFileSync, closeSync, constants as mode, copyFileSync, createReadStream, existsSync, mkdirSync, mkdtempSync, open, openSync, readFileSync,
    rmdirSync, rmSync, statSync, writeFileSync, writeSync,
} from 'node:fs';
import { constants, tmpdir } from 'node:os';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
    artifactsOf, checksOf, criteria, criteriaOf, cut, hasNotes, numbersOf, objections, outdated, showing, unshown, whatChanged,
} from './lib/evidence.mjs';
import { codeFiles, fingerprint } from './lib/fingerprint.mjs';
import { projectDir } from './lib/project.mjs';

const here = process.cwd();
const root = projectDir(here);
const ledgerPath = join(root, 'feature_list.json');
const logs = join(root, '.harness-anchor');
const RECEIPT = '[evidence] {';

class Refusal extends Error {}
const refuse = (message) => { throw new Refusal(message); };
const say = (line) => console.log(`[evidence] ${line}`);
const slashes = (path) => path.replaceAll('\\', '/');
const shown = (path) => slashes(path.startsWith(root) ? relative(here, path) : path);
const seconds = (time) => String(time).replace(/\.\d+Z$/, 'Z');

// ---- the ledger ----

function read() {
    let raw = '';
    try { raw = readFileSync(ledgerPath, 'utf8').replace(/^\uFEFF/, ''); } catch { refuse('this project has no feature_list.json, so there is nothing to enter evidence into'); }
    let ledger = null;
    try { ledger = JSON.parse(raw); } catch (error) { refuse(`feature_list.json is not valid JSON: ${error.message}`); }
    if (!Array.isArray(ledger?.features)) refuse('feature_list.json has no list of features');
    return { ledger, indent: /^[ \t]+(?=")/m.exec(raw)?.[0] ?? 2 };
}

function pick(ledger, id) {
    const features = ledger.features.filter((feature) => feature && typeof feature === 'object');
    const found = id === undefined ? features.filter((f) => f.status === 'in-progress') : features.filter((f) => f.id === id);
    if (found.length === 1) return found[0];
    if (id !== undefined) refuse(found.length ? `there are ${found.length} features with the id '${id}'` : `there is no feature '${id}'`);
    return refuse(`${found.length ? `${found.length} features are` : 'no feature is'} in-progress, so name the one you mean with --feature <id>`);
}

/** Changes the ledger. Several checks can end at the same moment, so one waits for the other. */
function change(edit) {
    const lock = join(logs, 'ledger.lock');
    mkdirSync(logs, { recursive: true });
    for (let tries = 0; ; tries++) {
        try { mkdirSync(lock); break; } catch (error) {
            // EPERM: on Windows, for a moment after somebody else has removed it.
            if (tries > 300 || !['EEXIST', 'EPERM'].includes(error.code)) throw error;
            // Nobody holds it for longer than an instant, so an old one was left behind.
            const since = statSync(lock, { throwIfNoEntry: false })?.mtimeMs ?? Date.now();
            if (Date.now() - since > 10_000) try { rmdirSync(lock); } catch { /* somebody was faster */ }
            Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
        }
    }
    try {
        const { ledger, indent } = read();
        const result = edit(ledger);
        if (result !== null) writeFileSync(ledgerPath, `${JSON.stringify(ledger, null, indent)}\n`);
        return result;
    } finally { rmdirSync(lock); }
}

/**
 * Puts `check` into the evidence of `feature`, in place of an earlier result of the same, and
 * says so. A check that is for no criterion shows nothing about the feature.
 */
function enter(feature, check) {
    const old = feature.evidence ?? {};
    const { timestamp, commit, artifacts, checks, ...rest } = typeof old === 'object' && !Array.isArray(old) ? old
        : { notes: typeof old === 'string' ? old : JSON.stringify(old) };
    const same = (other) => (check.command === undefined
        ? other?.note !== undefined && String(numbersOf(other)) === String(check.criteria)
        : other?.command === check.command && other.dir === check.dir);
    const all = Array.isArray(checks) ? checks : [];
    // What a command has shown before, it shows now as well.
    const shows = [...new Set([...numbersOf(all.find(same) ?? {}), ...check.criteria])].sort((a, b) => a - b);
    if (!shows.length) { say(`not entered, because it is for no criterion: \`${cut(check.command, 80)}\`. --criterion <n> says which it shows`); return null; }
    feature.evidence = {
        timestamp: seconds(check.at), commit: check.commit ?? commit ?? 'none', artifacts: artifacts ?? [],
        checks: [...all.filter((other) => !same(other)), { ...check, criteria: shows }], ...rest,
    };
    say(`entered for '${feature.id}', ${criteria(shows)}${unshown(feature).length || feature.status === 'pass' ? '' : '. Every criterion has evidence, so `pass` can mark it'}`);
    return feature;
}

// ---- what a check notes about the code ----

const git = (...args) => {
    const { status, stdout } = spawnSync('git', ['-C', root, ...args], { encoding: 'utf8' });
    return status === 0 ? stdout.trim() : undefined;
};

function stateOf(files, feature) {
    const scope = Array.isArray(feature?.scope_paths) && feature.scope_paths.length ? feature.scope_paths : null;
    const part = files && scope ? fingerprint(files, scope) : null;
    return {
        at: new Date().toISOString(),
        commit: git('rev-parse', '--short=12', '--verify', 'HEAD'),
        fingerprint: (files && fingerprint(files)) ?? undefined,
        scope: part ? { paths: scope, fingerprint: part } : undefined,
    };
}

// ---- running a command ----

const quoted = (word) => (/^[\w@%+=:,./-]+$/.test(word) ? word : `'${word.replaceAll("'", "'\\''")}'`);

/**
 * How to run a command line: in bash, so that it means what it means in Claude Code's Bash
 * tool. On Windows, "bash" is often the one of WSL, which sees other files. The one that
 * belongs to git is found by way of git.
 */
function shellFor(command) {
    const args = ['-o', 'pipefail', '-c', `exec 2>&1\n${command}`];   // both streams in one, or their order would be lost
    if (process.platform !== 'win32') return ['bash', args, {}];
    const [, top] = /^(.*)[\\/]\w+[\\/]lib(?:exec)?[\\/]git-core$/.exec(git('--exec-path') ?? '') ?? [];   // …/Git/mingw64/libexec/git-core
    const bash = [process.env.CLAUDE_CODE_GIT_BASH_PATH, top && `${top}/bin/bash.exe`, top && `${top}/usr/bin/bash.exe`].find((path) => path && existsSync(path));
    return bash ? [bash, args, {}] : [command, [], { shell: true }];
}

/**
 * A pipe in `folder`, or null where there is none to be had. What Node itself gives a program
 * is a socket, and on Linux a script that writes to /dev/stderr fails if that is a socket.
 */
async function makePipe(folder) {
    const path = join(folder, 'pipe');
    if (process.platform === 'win32' || spawnSync('mkfifo', [path]).status !== 0) return null;
    // Each end waits for the other to be opened, so one of them is opened in the background.
    const reading = new Promise((done, fail) => { open(path, 'r', (error, end) => (error ? fail(error) : done(end))); });
    const into = openSync(path, 'w');
    return { path, into, out: createReadStream(null, { fd: await reading }) };
}

/**
 * Runs `command`, shows what it prints as it comes in, and writes it to `path`. That is not in
 * the project, or a search through the project would find what it has just found.
 * → its exit code, and whether somebody has stopped it.
 */
async function execute(command, path) {
    const file = openSync(path, 'w');
    const pipe = await makePipe(dirname(path));
    const [program, args, options] = shellFor(command);
    const child = spawn(program, args, { ...options, stdio: ['ignore', pipe?.into ?? 'pipe', pipe?.into ?? 'pipe'] });
    if (pipe) closeSync(pipe.into);
    let stopped = false, over = false, last = 10;
    for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => { stopped = true; child.kill(signal); });
    process.stdout.on('error', () => {});   // whoever reads this may have seen enough
    const take = (chunk) => { if (!over) { writeSync(file, chunk); process.stdout.write(chunk); last = chunk.at(-1); } };
    const streams = pipe ? [pipe.out] : [child.stdout, child.stderr];
    const ended = Promise.all(streams.map((stream) => new Promise((done) => { stream.on('data', take).on('close', done); })));
    const exit = await new Promise((done) => {
        child.on('error', (error) => { take(Buffer.from(`${error.message}\n`)); done(127); });
        child.on('exit', (code, signal) => done(code ?? 128 + (constants.signals[signal] ?? 0)));
    });
    // A server that the command has left running keeps the pipe open. It is not waited for.
    const late = await Promise.race([ended, new Promise((done) => { setTimeout(done, 1000, 'late').unref(); })]) === 'late';
    if (last !== 10) take(Buffer.from('\n'));
    over = true;
    for (const stream of streams) stream.destroy();
    if (late && pipe) { const end = openSync(pipe.path, 'w'); writeSync(end, '\n'); closeSync(end); }   // or the last read would go on for as long
    closeSync(file);
    return { exit, stopped };
}

/** Puts the output into the project's folder for logs, under a name that says what it is. */
function keep(output, command) {
    // Without a ledger the project does not have git ignore that folder, so it stays where it is.
    if (!existsSync(ledgerPath)) return output;
    const name = command.replace(/^\s*(env\s+)?(\w+=("[^"]*"|'[^']*'|\S*)\s+)*((ba|z)?sh\s+-c\s+)?/, '')
        .toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-/, '').slice(0, 30).replace(/-$/, '') || 'check';
    const time = new Date().toISOString().replace(/[-:]|\.\d+/g, '');
    mkdirSync(logs, { recursive: true });
    for (let n = 1; ; n++) {
        const path = join(logs, `${name}-${time}${n > 1 ? `-${n}` : ''}.log`);
        try { copyFileSync(output, path, mode.COPYFILE_EXCL); } catch (error) { if (error.code === 'EEXIST') continue; throw error; }
        rmSync(dirname(output), { recursive: true });
        return path;
    }
}

async function run({ feature: id, criteria: wanted, logOnly, words }) {
    if (!words.length) refuse('there is no command. Usage: evidence.mjs run --criterion 1 -- npm test');
    const command = words.length === 1 && !existsSync(words[0]) ? words[0] : words.map(quoted).join(' ');
    if (/^\s*(cd|pushd|export|source|\.|set)\s[^;&|\n]*$/.test(command)) {
        refuse(`\`${command}\` only changes the shell it runs in, so it shows nothing. Put the whole command line into quotes: -- '${command} && npm test'`);
    }
    // Before the command runs, or a long check would have been for nothing.
    const isFor = id !== undefined || wanted.length ? pick(read().ledger, id) : null;
    if (isFor) checkNumbers(isFor, wanted);

    const before = codeFiles(root);
    const output = join(mkdtempSync(join(tmpdir(), 'evidence-')), 'output.log');
    const { exit, stopped } = await execute(command, output);
    const path = keep(output, command);
    const files = codeFiles(root);
    const { at, ...state } = stateOf(files, isFor);
    const dir = slashes(relative(root, here)) || undefined;
    const check = { criteria: wanted, command, exit, dir, at, ...state, log: existsSync(ledgerPath) ? slashes(relative(root, path)) : undefined };
    if (!stopped) appendFileSync(path, `[evidence] ${JSON.stringify({ feature: isFor?.id, ...check })}\n`);
    process.exitCode = exit;

    say(stopped ? `stopped, so nothing is entered. The output so far is in ${shown(path)}` : `exit ${exit}, output in ${shown(path)}`);
    if (stopped) return;
    const changed = before && files ? [...before.keys()].filter((name) => files.get(name) !== before.get(name)) : [];
    if (changed.length) say(`changed while it ran: ${changed.slice(0, 5).join(', ')}${changed.length > 5 ? ` and ${changed.length - 5} more` : ''}. Unless the command does that itself, run it again`);
    if (!isFor || logOnly) return;
    change((ledger) => {
        const feature = pick(ledger, isFor.id);
        if (exit === 0) return enter(feature, check);
        const earlier = checksOf(feature).find((other) => other.command === command && other.dir === dir);
        if (feature.status === 'pass') return say(`not entered, because it failed. '${feature.id}' is pass, so ask whether that still holds`) ?? null;
        if (!earlier) return say('not entered, because it failed') ?? null;
        feature.evidence.checks = feature.evidence.checks.filter((other) => other !== earlier);
        return say(`not entered, because it failed. Its earlier result, of ${seconds(earlier.at)}, is taken out`) ?? true;
    });
}

// ---- the other commands ----

function checkNumbers(feature, numbers) {
    const count = criteriaOf(feature).length;
    for (const n of numbers) if (n > count) refuse(`'${feature.id}' has ${count} done_criteria, so there is no criterion ${n}`);
}

function note({ feature: id, criteria: wanted, words }) {
    const seen = words.join(' ').trim();
    if (!wanted.length || !seen) refuse('usage: evidence.mjs note --criterion <n> "what you looked at, and what you saw"');
    const isFor = pick(read().ledger, id);
    checkNumbers(isFor, wanted);
    const check = { criteria: wanted, note: seen, ...stateOf(codeFiles(root), isFor) };
    change((ledger) => enter(pick(ledger, isFor.id), check));
}

function add({ feature: id, criteria: wanted, words }) {
    if (!words.length) refuse('usage: evidence.mjs add <log>...');
    const checks = words.map((word) => {
        const last = existsSync(word) ? readFileSync(word, 'utf8').trimEnd().split('\n').at(-1) : refuse(`there is no ${word}`);
        if (!last.startsWith(RECEIPT)) refuse(`${word} was not written by a check. Run it with: evidence.mjs run --criterion <n> -- <command>`);
        let receipt = null;
        try { receipt = JSON.parse(last.slice(RECEIPT.length - 1)); } catch { refuse(`the last line of ${word} is damaged`); }
        const { feature, ...check } = receipt;
        return { word, id: id ?? feature, check: { ...check, criteria: wanted.length ? wanted : check.criteria, log: slashes(relative(root, resolve(word))) } };
    });
    change((ledger) => {
        let entered = null;
        for (const { word, id: whose, check } of checks) {
            const feature = pick(ledger, whose);
            checkNumbers(feature, check.criteria);
            if (check.exit !== 0) say(`not entered, because it failed: ${word}`);
            else entered = enter(feature, check) ?? entered;
        }
        return entered;
    });
}

function pass({ feature: id }) {
    const files = codeFiles(root);
    change((ledger) => {
        const feature = pick(ledger, id);
        const already = feature.status === 'pass';   // since then the code may have changed for other reasons
        const against = objections(feature, root, files, files && !already ? fingerprint(files) : null);
        if (already && !against.length) return say(`'${feature.id}' is pass already, since ${feature.completedAt}`) ?? null;
        if (against.length) {
            process.exitCode = 3;
            say(`'${feature.id}' ${already ? 'is pass, but' : `stays ${feature.status}`}:`);
            for (const reason of against) say(`- ${reason}`);
            if (unshown(feature).length) say('`run --criterion <n> -- <command>` enters a check, `note --criterion <n> "<what you saw>"` what no command can tell');
            return null;
        }
        feature.status = 'pass';
        feature.completedAt = seconds(new Date().toISOString());
        const n = criteriaOf(feature).length;
        say(`'${feature.id}' is pass: ${checksOf(feature).length ? `${n} of ${n} criteria have evidence, made with the code as it is now`
            : 'its evidence was written by hand and does not say which criterion it is for'}`);
        return true;
    });
}

function show({ feature: id }) {
    const { ledger } = read();
    const files = codeFiles(root);
    const now = files && fingerprint(files);
    const handoff = statSync(join(root, 'session-handoff.md'), { throwIfNoEntry: false })?.mtimeMs ?? Infinity;
    const isNew = (feature) => feature?.status === 'in-progress' || (feature?.status === 'pass' && Date.parse(feature.completedAt) > handoff);
    const all = id === undefined ? ledger.features.filter(isNew) : [pick(ledger, id)];
    if (!all.length) console.log('No feature is in-progress.');
    for (const feature of all) {
        console.log(`'${feature.id}' (${feature.status}), ${criteriaOf(feature).length} done_criteria`);
        const old = feature.status === 'pass' ? [] : outdated(feature, now);
        criteriaOf(feature).forEach((criterion, i) => {
            console.log(`${i + 1}. ${cut(String(criterion), 200)}`);
            for (const check of showing(feature, i + 1)) {
                console.log(`   ${check.command ? `\`${cut(check.command, 200)}\`${check.dir ? ` in ${check.dir}/` : ''}, exit 0` : `seen: ${cut(check.note, 300)}`} (${seconds(check.at)})`);
                if (old.includes(check)) console.log(`   but ${whatChanged(check, root, files)}`);
            }
            if (!showing(feature, i + 1).length) console.log('   no evidence');
        });
        const byHand = [...artifactsOf(feature), ...(hasNotes(feature) ? [feature.evidence.notes] : [])];
        if (byHand.length) console.log(`   for no criterion in particular: ${byHand.map((what) => cut(what, 300)).join(', ')}`);
    }
}

/**
 * The model that judges a goal reads the conversation and nothing else, so the condition names
 * something that `pass` prints there (https://code.claude.com/docs/en/goal, 2026-12-23).
 */
function goal({ feature: id }) {
    const feature = pick(read().ledger, id);
    const list = criteriaOf(feature).map((criterion, i) => `(${i + 1}) ${cut(String(criterion).replace(/\s+/g, ' '), 200)}`).join('; ');
    const text = (each) => `/goal \`node "${slashes(fileURLToPath(import.meta.url))}" pass --feature ${feature.id}\` has printed that '${feature.id}' is pass, `
        + `and what was run for it really shows ${each}. No test and no criterion was made easier to get there. Or stop after 20 turns.`;
    const all = text(`each criterion: ${list}`);
    console.log(all.length <= 4000 ? all : text('each of its done_criteria in feature_list.json'));   // the limit of /goal
}

// ---- the command line ----

function parse(args) {
    const options = { criteria: [], words: [] };
    for (let i = 0; i < args.length; i++) {
        const [, name, attached] = /^(--[a-z-]+)(?:=(.*))?$/s.exec(args[i]) ?? [];
        const value = () => attached ?? args[++i] ?? refuse(`${name} needs a value`);
        if (args[i] === '--') { options.words.push(...args.slice(i + 1)); break; }
        else if (name === '--feature') options.feature = value();
        else if (name === '--criterion') {
            for (const n of value().split(/[\s,]+/)) {
                if (!/^[1-9]\d*$/.test(n)) refuse(`--criterion takes the number of a done criterion, beginning with 1, and not '${n}'`);
                if (!options.criteria.includes(Number(n))) options.criteria.push(Number(n));
            }
        } else if (name === '--log-only') options.logOnly = true;
        else if (args[i].startsWith('--')) refuse(`there is no option ${args[i]}`);
        else { options.words.push(...args.slice(i)); break; }
    }
    options.criteria.sort((a, b) => a - b);
    return options;
}

/** The head of this file, from the first command to the exit codes. */
const usage = () => readFileSync(new URL(import.meta.url), 'utf8').split(' * code. Later')[1].split('\n *\n')
    .slice(1, 4).join('\n\n').replace(/^ \* ?( {2})?/gm, '');

try {
    const [what, ...args] = process.argv.slice(2);
    const command = { run, note, add, pass, show, goal }[what];
    if (command && args[0] !== '--help') await command(parse(args));
    else { console.log(usage()); process.exitCode = what === '--help' || command ? 0 : 2; }
} catch (error) {
    console.error(`evidence: ${error instanceof Refusal || error.code ? error.message : error.stack}`);
    process.exitCode = 2;
}
