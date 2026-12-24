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
 *        in .harness-anchor/. If it passes, and the code is the same before and after it, it
 *        is entered as evidence for these criteria (1 is the first). Without a criterion, or
 *        with --log-only, only the log is written.
 *        Run again, a command replaces its earlier result and keeps its criteria. If one of
 *        them was wrong, delete the entry first.
 *        The ledger keeps the command as it is, and git tracks it, so no secret in it: in
 *        single quotes, '$TOKEN' stays a name.
 *   note [--feature <id>] --criterion <n>... [--log-only] <what was looked at, and what was seen>
 *        For what no command can tell. It is tied to the code as it is when you enter it, so do
 *        that right away. A second note for the same criteria replaces the first.
 *   add  [--feature <id>] [--criterion <n>]... <log>...
 *        Enters checks and notes that were made with --log-only, for example by a reviewer. A
 *        check that failed takes the earlier success of the same command out, so give all of
 *        them at once, also those that failed.
 *   pass [--feature <id>]
 *        Marks the feature as pass if every criterion has a check or a note and the code has
 *        not changed since. Otherwise it says what is missing, and changes nothing.
 *   show [--feature <id>]
 *        Prints what there is for each criterion, for the features that are in-progress and
 *        those that have passed since session-handoff.md was written, and what the blocked
 *        ones wait for.
 *   recheck [--feature <id>] [--run <key>]
 *        For whether what has passed still holds. Lists the commands that have shown it, each
 *        once, runs none of them, and ends with a key. With --run and that key it runs them
 *        and says which ones fail now. The ledger stays as it is.
 *   goal [--feature <id>]
 *        Prints a line for Claude Code's /goal, which keeps a session at work until a second
 *        model finds that the condition is met.
 *
 * Without --feature it is the one that is in-progress, and for recheck every one that is pass,
 * apart from those in the archive. The project is the one around the current folder. Only the
 * exit code of a command counts, so it has to fail if the criterion does not hold:
 * -- 'tool total | grep -x 360', or -- '! tool broken.csv'
 *
 * Exit: for run, the exit code of the command, also if it could not be entered. Otherwise
 *       0 done · 3 not passed. 2: refused, before anything was run or written.
 *
 * `run` runs whatever it is given, and `recheck --run` what is in the ledger. Whoever allows
 * this script without a question allows every command.
 */
import { spawn, spawnSync } from 'node:child_process';
import {
    appendFileSync, closeSync, constants as mode, copyFileSync, createReadStream, existsSync, mkdirSync, mkdtempSync, open, openSync,
    readdirSync, readFileSync, rmSync, statSync, writeFileSync, writeSync,
} from 'node:fs';
import { constants, tmpdir } from 'node:os';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
    byHand, checksIn, checksOf, criteria, criteriaOf, cut, doubts, gaps, idOf, isText, named, numbersOf, outdated, sameCode, scopeOf, showing, unshown,
    whatChanged,
} from './lib/evidence.mjs';
import { indentOf, locked, replace } from './lib/files.mjs';
import { changes, codeFiles, fingerprint } from './lib/fingerprint.mjs';
import { projectDir } from './lib/project.mjs';

if (![].at) {
    console.error(`evidence: this needs Node 16.6 or later, and this is ${process.version}. Nothing was run`);
    process.exit(2);
}
const here = process.cwd();
const root = projectDir(here);
const ledgerPath = join(root, 'feature_list.json');
const logs = join(root, '.harness-anchor');
const RECEIPT = '[evidence] {';   // how the last line of a log begins
const receipt = (check) => `${RECEIPT.slice(0, -1)}${JSON.stringify(check)}\n`;

class Refusal extends Error {}
const refuse = (message) => { throw new Refusal(message); };
let held = null;   // while the ledger is open: what to say once it has been written
const say = (line) => { if (held) held.push(line); else console.log(`[evidence] ${line}`); };
const few = (names) => `${names.slice(0, 5).join(', ')}${names.length > 5 ? ` and ${names.length - 5} more` : ''}`;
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
    return { ledger, indent: indentOf(raw) };
}

function pick(ledger, id) {
    const features = ledger.features.filter((feature) => feature && typeof feature === 'object');
    const found = id === undefined ? features.filter((f) => f.status === 'in-progress') : features.filter((f) => f.id === id);
    if (found.length === 1) return found[0];
    if (id !== undefined) refuse(found.length ? `there are ${found.length} features with the id '${id}'` : `there is no feature '${id}'`);
    return refuse(`${found.length ? `${found.length} features are` : 'no feature is'} in-progress, so name the one you mean with --feature <id>`);
}

/** Changes the ledger with `edit`, which returns whether there is something to write. */
function change(edit) {
    const said = held = [];
    try {
        locked(logs, () => {
            const { ledger, indent } = read();
            if (edit(ledger)) replace(ledgerPath, `${JSON.stringify(ledger, null, indent)}\n`, logs);
        });
    } finally { held = null; }
    said.forEach(say);
}

/** What a check is for: the numbers of the criteria, and an id for the text of each. */
const askedFor = (feature, numbers) => ({ criteria: numbers, asked: numbers.map((n) => idOf(criteriaOf(feature)[n - 1])) });

/**
 * Puts the result of a check into the evidence of `feature`, in place of an earlier one of
 * the same, and says so. A failure only takes the earlier one out. `code` is the fingerprint
 * of the code as it is now. → whether anything is new.
 */
function enter(ledger, feature, { feature: id, ...check }, code = check.fingerprint) {
    const old = feature.evidence ?? {};
    const { timestamp, commit, artifacts, checks, ...rest } = typeof old === 'object' && !Array.isArray(old) ? old
        : { notes: typeof old === 'string' ? old : JSON.stringify(old) };
    const all = Array.isArray(checks) ? checks : [];
    const shown = numbersOf(feature, check);
    // There can be more than one of the same, if two people have worked and their ledgers were merged.
    const same = all.filter((other) => (check.command === undefined
        ? other?.note !== undefined && String(numbersOf(feature, other)) === String(shown)
        : other?.command === check.command && other.dir === check.dir)).sort((a, b) => (a.at < b.at ? -1 : 1));
    const earlier = same.at(-1), others = all.filter((other) => !same.includes(other));

    if (check.command !== undefined && check.exit !== 0) {
        const what = `not entered, because it failed: \`${cut(check.command, 80)}\``;
        if (feature.status === 'pass') return say(`${what}. '${feature.id}' is pass, so ask whether that still holds`);
        if (!earlier || earlier.at > check.at) return say(what);
        feature.evidence.checks = others;
        say(`${what}. Its earlier result, of ${seconds(earlier.at)}, is taken out`);
        return true;
    }
    if (check.changed) return say(`not entered, because ${check.changed} changed while it ran: \`${cut(check.command, 80)}\``);
    if (shown.length < check.criteria.length) {
        const lost = check.criteria.find((n, i) => !criteriaOf(feature).some((text) => idOf(text) === check.asked[i]));
        return say(`not entered, because criterion ${lost} of '${feature.id}' says something else now, or is gone. \`add --criterion <n> ${check.log}\` enters it for another one`);
    }
    // What a command has shown before, it shows now as well.
    const shows = [...new Set([...same.flatMap((other) => numbersOf(feature, other)), ...shown])].sort((a, b) => a - b);
    if (!shows.length) return say(`not entered, because it is for no criterion: \`${cut(check.command, 80)}\`. --criterion <n> says which it shows`);

    const latest = earlier?.at > check.at ? earlier : check;   // a log can be added late
    feature.evidence = {
        timestamp: seconds(latest.at), commit: latest.commit ?? commit ?? 'none', artifacts: artifacts ?? [],
        checks: [...others, { ...latest, ...askedFor(feature, shows) }], ...rest,
    };
    const notes = same.filter((other) => other.note !== undefined && other.note !== check.note).map((other) => `"${cut(String(other.note), 200)}"`);
    const isComplete = feature.status !== 'pass' && !unshown(feature).length && !outdated(feature, sameCode(code, checksIn(ledger))).length;
    say(`entered for '${feature.id}', ${criteria(shows.map((n) => named(feature, n)))}${notes.length ? `, in place of ${notes.join(' and ')}` : ''}${isComplete ? '. Every criterion has evidence, so `pass` can mark it' : ''}`);
    return true;
}

// ---- what a check notes about the code ----

const git = (...args) => {
    const { status, stdout } = spawnSync('git', ['-C', root, ...args], { encoding: 'utf8' });
    return status === 0 ? stdout.trim() : undefined;
};

/** `before`: the files as they were before the command, if that stands for the same code. */
function stateOf(files, feature, before) {
    const paths = feature ? scopeOf(feature) : [];
    const ids = (part) => {
        const now = (files && fingerprint(files, part)) ?? undefined, was = before && fingerprint(before, part);
        return { before: was && was !== now ? was : undefined, fingerprint: now };
    };
    const part = paths.length ? ids(paths) : {};
    return {
        at: new Date().toISOString(),
        commit: git('rev-parse', '--short=12', '--verify', 'HEAD'),
        ...ids(),
        scope: part.fingerprint ? { paths, ...part } : undefined,
    };
}

/** Why there is no fingerprint. */
const why = () => (git('rev-parse', '--git-dir') === undefined ? 'this is no git repository'
    : git('ls-files', '--unmerged') ? 'there is a merge conflict' : 'git has no files here, cannot read one of them, or they are too large');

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
 * Stops reading from a pipe that somebody still writes to. A program ends when it prints
 * something that nobody reads, so cat goes on reading in our place, for as long as it takes.
 */
async function leave({ path, out }, ended, stopped) {
    // While `out` is open the pipe has a reader. Then it has a writer as well, which is us, so
    // neither of these waits for somebody at the other end.
    let into;
    try { into = openSync(path, mode.O_WRONLY | mode.O_NONBLOCK); } catch { return; }   // the last writer has gone just now
    const from = openSync(path, 'r');
    out.destroy();
    try { writeSync(into, '\n'); } catch { /* it is full */ }   // the read that is under way has to end
    await ended;
    if (!stopped) spawn('cat', { stdio: [from, 'ignore', 'ignore'], detached: true }).on('error', () => {}).unref();
    closeSync(into);
    closeSync(from);
}

let child = null, stopped = false;   // the last command that was started, and whether somebody has stopped this

/**
 * Runs `command` in `folder`, shows what it prints as it comes in, unless `isQuiet`, and writes
 * it to `path`. That is not in the project, or a search through the project would find what it
 * has just found.
 * → its exit code, and whether something it has started goes on.
 */
async function execute(command, path, folder = here, isQuiet = false) {
    const file = openSync(path, 'w');
    const pipe = await makePipe(dirname(path));
    const [program, args, options] = shellFor(command), isFirst = !child;
    child = spawn(program, args, { ...options, cwd: folder, stdio: ['ignore', pipe?.into ?? 'pipe', pipe?.into ?? 'pipe'] });
    if (pipe) closeSync(pipe.into);
    if (isFirst) {
        for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => { stopped = true; child.kill(signal); });
        process.stdout.on('error', () => {});   // whoever reads this may have seen enough
    }
    if (stopped) child.kill();   // between two commands
    let over = false, last = 10;
    const take = (chunk) => { if (!over) { writeSync(file, chunk); if (!isQuiet) process.stdout.write(chunk); last = chunk.at(-1); } };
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
    if (late && pipe) await leave(pipe, ended, stopped);
    else for (const stream of streams) stream.destroy();   // on Windows this does end a server at its next line
    closeSync(file);
    return { exit, isLeft: late };
}

/** A folder of its own, outside the project. */
function temporary() {
    for (const dir of [tmpdir(), '/tmp']) try { return mkdtempSync(join(dir, 'evidence-')); } catch { /* the other one */ }
    return refuse(`the folder for temporary files, ${tmpdir()}, cannot be used`);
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
        sweep();
        return path;
    }
}

/** Removes the logs of checks that are more than a month old and that no ledger names. */
function sweep() {
    const texts = ['feature_list.json', 'feature_archive.json'].map((file) => { try { return readFileSync(join(root, file), 'utf8'); } catch { return ''; } }).join('');
    for (const name of readdirSync(logs)) {
        const isOurs = /-\d{8}T\d{6}Z(-\d+)?\.log$/.test(name);
        if (!isOurs || texts.includes(name)) continue;
        try {
            if (Date.now() - statSync(join(logs, name)).mtimeMs > 30 * 86_400_000) rmSync(join(logs, name));
        } catch { /* a check that has ended at the same time was faster */ }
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
    const output = join(temporary(), 'output.log');
    const { exit } = await execute(command, output);
    process.exitCode = exit;   // whatever becomes of the result
    let path = output;
    try { path = keep(output, command); } catch (error) { say(`the output cannot be kept in the project: ${error.message}`); }
    say(`${stopped ? 'stopped, so nothing is entered' : `exit ${exit}`}, output in ${shown(path)}`);
    if (stopped) return;
    if (exit === 141) say('141: a part of the pipe has stopped reading before the end, as `grep -q` and `head` do. `grep ... > /dev/null` reads all of it');

    const files = before && codeFiles(root);
    const { code, output: written } = files ? changes(before, files) : { code: [], output: [] };
    if (code.length && isFor) {
        say(`changed while it ran: ${few(code)}. Nobody can tell which version it has seen, so run it again. `
            + 'If the command itself changes that every time, let it work on a copy, or put it back at its end');
    } else if (written.length) say(`wrote ${few(written)}, which git does not track. That is taken for output, and not for a change of the code`);
    const result = {
        feature: isFor?.id, ...askedFor(isFor ?? {}, wanted), command, exit, dir: slashes(relative(root, here)) || undefined,
        changed: code.length ? few(code) : undefined, ...stateOf(files, isFor, before), log: path !== output ? slashes(relative(root, path)) : undefined,
    };
    try {
        appendFileSync(path, receipt(result));
        if (isFor && !logOnly) change((ledger) => enter(ledger, pick(ledger, isFor.id), result));
    } catch (error) {
        if (!(error instanceof Refusal) && !error.code) throw error;
        say(`not entered: ${error.message}`);
    }
}

// ---- the other commands ----

function checkNumbers(feature, numbers) {
    const count = criteriaOf(feature).length;
    for (const n of numbers) if (n > count) refuse(`'${feature.id}' has ${count} done_criteria, so there is no criterion ${n}`);
}

function note({ feature: id, criteria: wanted, logOnly, words }) {
    const seen = words.join(' ').trim();
    if (!wanted.length || !seen) refuse('usage: evidence.mjs note --criterion <n> "what you looked at, and what you saw"');
    const isFor = pick(read().ledger, id);
    checkNumbers(isFor, wanted);
    const check = { ...askedFor(isFor, wanted), note: seen, ...stateOf(codeFiles(root), isFor) };
    if (!logOnly) return change((ledger) => enter(ledger, pick(ledger, isFor.id), check));
    const output = join(temporary(), 'output.log');
    writeFileSync(output, `${seen}\n${receipt({ feature: isFor.id, ...check })}`);
    return say(`noted in ${shown(keep(output, `note ${seen}`))}`);
}

function add({ feature: id, criteria: wanted, words }) {
    if (!words.length) refuse('usage: evidence.mjs add <log>...');
    const results = words.map((word) => {
        const last = existsSync(word) ? readFileSync(word, 'utf8').trimEnd().split('\n').at(-1) : refuse(`there is no ${word}`);
        if (!last.startsWith(RECEIPT)) refuse(`${word} was not written by a check. Run it with: evidence.mjs run --criterion <n> -- <command>`);
        let result = null;
        try { result = JSON.parse(last.slice(RECEIPT.length - 1)); } catch { refuse(`the last line of ${word} is damaged`); }
        return { ...result, feature: id ?? result.feature, log: slashes(relative(root, resolve(word))) };
    }).sort((a, b) => (a.at < b.at ? -1 : 1));   // as they were run, so that the latest result counts
    const files = codeFiles(root), code = files && fingerprint(files);
    change((ledger) => {
        const entered = results.map((result) => {
            const feature = pick(ledger, result.feature);
            checkNumbers(feature, wanted);
            const isNew = enter(ledger, feature, { ...result, ...(wanted.length ? askedFor(feature, wanted) : {}) }, code);
            if ((result.command !== undefined && result.exit !== 0) || (!isNew && result.criteria.length)) process.exitCode = 3;
            return isNew;
        });
        return entered.some(Boolean);
    });
}

function pass({ feature: id }) {
    const files = codeFiles(root);
    change((ledger) => {
        const now = files && sameCode(fingerprint(files), checksIn(ledger));
        const feature = pick(ledger, id), already = feature.status === 'pass';
        const against = [...gaps(feature, !already), ...(already ? [] : doubts(feature, root, files, now))];
        if (against.length) {
            process.exitCode = 3;
            say(`'${feature.id}' ${already ? 'is pass, but' : `stays ${feature.status}`}:`);
            for (const reason of against) say(`- ${reason}`);
            if (unshown(feature).length) say('`run --criterion <n> -- <command>` enters a check, `note --criterion <n> "<what you saw>"` what no command can tell');
            return false;
        }
        if (already) return say(`'${feature.id}' is pass already${feature.completedAt ? `, since ${seconds(feature.completedAt)}` : ''}`);
        feature.status = 'pass';
        feature.completedAt = new Date().toISOString();
        delete feature.blockedReason;   // it waits for nothing any more
        const all = criteriaOf(feature);
        const isMadeWith = (codes) => all.every((_, i) => showing(feature, i + 1).some((check) => codes.has(check.fingerprint)));
        say(`'${feature.id}' is pass: ${all.length} of ${all.length} criteria have evidence${
            !now ? `. Whether the code has changed since cannot be told, because ${why()}`
                : !isMadeWith(now) ? '. Whether the code has changed since cannot be told for all of it'
                    : isMadeWith(new Set([fingerprint(files)])) ? ', made with the code as it is now'
                        : ', made with the code as it is now, apart from files that git does not track, which are taken for output of a check'}`);
        return true;
    });
}

function show({ feature: id }) {
    const { ledger } = read();
    const files = codeFiles(root);
    const now = files && sameCode(fingerprint(files), checksIn(ledger));
    const handoff = statSync(join(root, 'session-handoff.md'), { throwIfNoEntry: false })?.mtimeMs ?? Infinity;
    const isNew = (feature) => feature?.status === 'in-progress' || (feature?.status === 'pass' && Date.parse(feature.completedAt) > handoff);
    const all = id === undefined ? ledger.features.filter(isNew) : [pick(ledger, id)];
    if (!all.length) console.log('No feature is in-progress.');
    for (const feature of id === undefined ? ledger.features.filter((f) => f?.status === 'blocked') : []) {
        console.log(`'${feature.id}' (blocked): ${isText(feature.blockedReason) ? cut(feature.blockedReason, 300) : 'no blockedReason'}`);
    }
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
        if (byHand(feature).length) console.log(`   for no criterion in particular: ${byHand(feature).map((what) => cut(what, 300)).join(', ')}`);
        if (!now && feature.status !== 'pass' && checksOf(feature).length) console.log(`   Whether the code has changed since cannot be told, because ${why()}`);
    }
}

/** `text`, with everything that cannot be seen, or that hides something, such as a carriage return, as \u{d}. */
const visible = (text) => text.replace(/(?![\n\t ])[\p{C}\p{Z}\p{DI}\u2800]/gu, (char) => `\\u{${char.codePointAt(0).toString(16)}}`);
const oneLine = (text) => visible(text.replace(/\s+/g, ' '));

/**
 * The ledger comes with the repository, so anybody can have written these commands, and whoever
 * is asked whether `recheck --run` may run does not see them. So they are listed first, just as
 * they are, and the key stands for this list. It also depends on when the ledger was written on
 * this computer. No text in a repository can know that, or it could give the key along.
 */
async function recheck({ feature: id, key: given }) {
    const written = statSync(ledgerPath, { throwIfNoEntry: false })?.ctimeMs;
    const { ledger } = read();
    const features = id === undefined ? ledger.features.filter((feature) => feature?.status === 'pass') : [pick(ledger, id)];
    if (!features.length) refuse('no feature is pass, so there is nothing to look at again');
    const commands = new Map(), others = [];   // what no command shows
    for (const feature of features) {
        if (!criteriaOf(feature).length) others.push(oneLine(`'${feature.id}' (it has no done_criteria)`));
        criteriaOf(feature).forEach((_, i) => {
            const what = oneLine(`'${feature.id}' ${named(feature, i + 1)}`);
            const checks = showing(feature, i + 1).filter((check) => isText(check.command) && check.exit === 0);
            if (!checks.length) others.push(what);
            for (const { command, dir } of checks) {
                const folder = isText(dir) ? dir : '', each = JSON.stringify([command, folder]);
                if (!commands.has(each)) commands.set(each, { command, folder, shows: new Set() });
                commands.get(each).shows.add(what);
            }
        });
    }
    const key = idOf([written, ...commands.keys()]), all = [...commands.values()];
    const place = (folder) => (folder ? ` in ${visible(JSON.stringify(folder))}` : '');
    const isArchived = id === undefined && existsSync(join(root, 'feature_archive.json'));
    if (given !== key || !all.length) {
        const list = all.map(({ command, folder, shows }, i) => `${i + 1}. \`${visible(command).replaceAll('\n', '\n      ')}\`${place(folder)}\n   shows ${[...shows].join(', ')}`);
        if (others.length) list.push(`No command shows these, so somebody has to look: ${others.join(', ')}`);
        if (isArchived) list.push('The features in feature_archive.json are left out.');
        const text = list.join('\n');
        // Of an output above 30,000 characters Claude Code shows the agent the first 2,000 (seen on 2026-12-23), and a
        // hostile command could forge an end there.
        if (text.length > 20_000) refuse(`the list has ${text.length} characters, and of that much an agent sees only the beginning. For a shorter one, name a feature: --feature <id>`);
        console.log(text);
        if (!all.length) refuse('there is no command to run again');
        console.log(`Nothing was run${given === undefined ? '' : ', because --run takes the key of this list'}. These commands come with the project, in feature_list.json, so read them first. This runs them:`);
        console.log(`  node ${quoted(slashes(fileURLToPath(import.meta.url)))} recheck${id === undefined ? '' : ` --feature ${quoted(id)}`} --run ${key}`);
        if (given !== undefined) process.exitCode = 2;
        return;
    }

    let before = codeFiles(root), isKnown = true, good = 0;
    for (const [i, { command, folder, shows }] of all.entries()) {
        const what = `\`${cut(oneLine(command), 200)}\`${place(folder)}, for ${[...shows].join(', ')}`;
        const against = [];   // why it shows nothing now
        let output = '', exit = 1, isLeft = false;
        // Whatever goes wrong with one command, those after it are still run.
        try {
            const where = resolve(root, folder);
            if (!statSync(where, { throwIfNoEntry: false })?.isDirectory()) refuse('there is no such folder');
            output = join(temporary(), 'output.log');
            ({ exit, isLeft } = await execute(command, output, where, true));
            if (exit) against.push(`exit ${exit}`);
        } catch (error) { against.push(cut(oneLine(error.message), 200)); }
        const files = before && codeFiles(root), changed = files ? changes(before, files).code : [];
        if (!files) isKnown = false;
        before = files;
        if (changed.length) against.push(`${few(changed)} changed while it ran`);
        if (against.length && !stopped && existsSync(output)) {
            try { output = keep(output, command); } catch { /* it stays where it is */ }
            against.push(`output in ${shown(output)}`);
        } else if (output) rmSync(dirname(output), { recursive: true, force: true });
        if (stopped) {
            process.exitCode = exit || 130;   // a command can end well when it is told to stop
            const missing = all.length - i - 1;
            return say(`stopped while this ran: ${what}. ${missing} of ${all.length} ${missing === 1 ? 'was' : 'were'} not run`);
        }
        if (!against.length) good++;
        say(`${!against.length ? 'passes' : `${exit ? 'fails' : 'shows nothing'} (${against.join(', ')})`}: ${what}${
            isLeft ? '. Something that it has started is still running, and could answer in its place the next time' : ''}`);
    }
    say(`${good} of ${all.length} commands pass with the code as it is now${good < all.length ? '. Find out whether the code or the check is wrong, before you change either' : ''}`);
    if (!isKnown) say(`Whether one of them has changed the code cannot be told, because ${why()}`);
    if (others.length) say(`Nothing was run for ${others.join(', ')}`);
    if (isArchived) say('The features in feature_archive.json were left out');
    process.exitCode = good < all.length ? 3 : 0;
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

function parse(what, args) {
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
        else if (name === '--run' && what === 'recheck') options.key = attached ?? args[++i] ?? '';
        else if (args[i].startsWith('--')) refuse(`there is no option ${args[i]}`);
        else if (what === 'run') { options.words.push(...args.slice(i)); break; }   // the options after that are those of the command
        else options.words.push(args[i]);
    }
    options.criteria.sort((a, b) => a - b);
    if (options.words.length && ['pass', 'show', 'recheck', 'goal'].includes(what)) refuse(`${what} takes the name of a feature as an option: --feature ${options.words[0]}`);
    return options;
}

/** The head of this file, from the first command to the exit codes. */
const usage = () => readFileSync(new URL(import.meta.url), 'utf8').split(' * code. Later')[1].split('\n *\n')
    .slice(1, 4).join('\n\n').replace(/^ \* ?( {2})?/gm, '');

try {
    const [what, ...args] = process.argv.slice(2);
    const command = { run, note, add, pass, show, recheck, goal }[what];
    if (command && args[0] !== '--help') await command(parse(what, args));
    else { console.log(usage()); process.exitCode = what === '--help' || command ? 0 : 2; }
} catch (error) {
    console.error(`evidence: ${error instanceof Refusal || error.code ? error.message : error.stack}`);
    process.exitCode = 2;
}
