#!/usr/bin/env node
/**
 * instructions-check.mjs — What AGENTS.md and CLAUDE.md tell an agent to use, and is not
 * there any more. An agent follows a line that is out of date and fails, and seldom corrects
 * it.
 *
 * It reads code in backticks and in code blocks, links, and @imports, and names
 *   - a file or folder that git has had and that is gone, with the commit and the new name, or
 *     that nobody has committed it yet. One that never was is an example, a pattern, or a
 *     place in another project;
 *   - a link or an import that leads nowhere;
 *   - `npm run <script>` and `make <target>` if there is no such script or target here, and
 *     the command is not for another folder.
 * Not noticed: options and commands of programs, a script or target that only another folder of
 * the project has (the text may mean that one), scripts that pnpm, yarn or bun start without
 * `run`, text without backticks, and the name of a file without a folder and an extension.
 * Where the history is missing or cut off, a last line says so.
 *
 * Usage: instructions-check.mjs [--target <dir>]     any folder of the project
 * Exit:  0, with one line per finding and at most 20 · 2 usage error
 */
import { spawnSync } from 'node:child_process';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { basename, dirname, join } from 'node:path';
import { projectDir } from './lib/project.mjs';

const [flag, given] = process.argv.slice(2);
if ((flag !== undefined && flag !== '--target') || !statSync(given ?? '.', { throwIfNoEntry: false })?.isDirectory()) {
    console.error('usage: instructions-check.mjs [--target <dir>]');
    process.exit(2);
}
const root = projectDir(given ?? '.');
/** The lines that git prints, or null if it fails. */
const ask = (...args) => {
    const options = { encoding: 'utf8', timeout: 20_000, maxBuffer: 2 ** 28 };   // a long history can take a while
    const { status, stdout } = spawnSync('git', ['-C', root, '--literal-pathspecs', '-c', 'core.quotePath=false', ...args], options);
    return status === 0 ? stdout.split('\n').filter(Boolean) : null;
};
const git = (...args) => ask(...args) ?? [];
// What is gone since the last commit, staged or not. A file that is merely not checked out here is not in it.
const goneNow = new Set(git('diff', '--name-only', '--no-renames', '--diff-filter=D', '--relative', 'HEAD'));
const read = (name) => { try { return readFileSync(join(root, name), 'utf8'); } catch { return null; } };
/** Is there such a file, or a folder with something in it? `git mv` leaves empty ones behind. */
const isHere = (path) => {
    try { return !statSync(join(root, path)).isDirectory() || readdirSync(join(root, path)).length > 0; } catch { return false; }
};

// ---- commands ----
const scriptsOf = (name) => { try { return { ...JSON.parse(read(name)).scripts }; } catch { return null; } };
const scripts = scriptsOf('package.json');
/** The targets of a Makefile. With another file, a rule for any name, or a name in a variable only make itself can tell: null. */
const targetsOf = (text) => (/^\s*-?include\s|^[^\t#]*%[^:=]*:|^[^\t#:=]*\$[({][^:=]*:/m.test(text) ? null
    : new Set([...text.matchAll(/^([^\s#:=][^#:=]*):(?!=)/gm)].flatMap(([, names]) => names.trim().split(/\s+/))));
const makefile = ['GNUmakefile', 'makefile', 'Makefile'].map(read).find((text) => text !== null);
const targets = makefile === undefined ? null : targetsOf(makefile);
const tracked = git('ls-files').filter((path) => !goneNow.has(path));
// The text around a command may say which folder is meant.
const inAnotherPackage = (script) => tracked.some((path) => path.endsWith('/package.json') && script in (scriptsOf(path) ?? {}));
const inAnotherMakefile = (target, text) => tracked.some((path) => /\/(GNUm|m|M)akefile$/.test(path)
    && (targetsOf(read(path) ?? '')?.has(target) ?? text.includes(dirname(path))));

let isAway = false;   // after a cd, the rest of the line or the block is for another folder
/** What is wrong with the commands in `line`: one phrase for each. `text` is what stands around it. */
function commandTrouble(line, text) {
    const trouble = [];
    for (const part of line.split(/&&|\|\||[;|]/)) {
        const command = part.trim().replace(/^[$>({\s]+/, '').replace(/^(\w+=\S*\s+)+/, '');
        const [program, ...rest] = command.split(/\s+/);
        if (program === 'cd' || program === 'pushd') isAway = true;
        if (isAway || rest.some((word) => /^(-[CFIfrw]|--(prefix|filter|workspaces?|recursive|cwd|dir|directory|file)(=.*)?)$/.test(word))) continue;
        const words = rest.filter((word) => !/^-|=/.test(word));   // no options, no variables

        if (scripts && /^(npm|pnpm|yarn|bun)$/.test(program)) {
            const script = /^run(-script)?$/.test(words[0]) ? words[1] : program === 'npm' && /^(test|start)$/.test(words[0]) ? words[0] : undefined;
            const isKnown = !/^[\w:.-]+$/.test(script ?? '*') || script in scripts || inAnotherPackage(script)
                || (script === 'start' && isHere('server.js'))
                // The others also run programs that a package has brought.
                || (program !== 'npm' && (!isHere('node_modules/.bin') || isHere(`node_modules/.bin/${script}`) || script.includes('.')));
            if (!isKnown) trouble.push(`says \`${command}\`, but package.json has no script "${script}"`);
        }
        if (targets && program === 'make' && words.every((word) => /^[\w./-]+$/.test(word))) {
            const [target, ...others] = words.filter((word) => !/^\d+$/.test(word) && !targets.has(word));
            // With several, it is a sentence: "make sure that all tests pass".
            if (target && !others.length && !target.includes('/') && !inAnotherMakefile(target, text)) trouble.push(`says \`${command}\`, but the Makefile has no target "${target}"`);
        }
    }
    return trouble;
}

// ---- paths ----
/** The path in `word`, without what is around it: `"./src/pay.py:12",` → src/pay.py. '' if it is none. */
function pathIn(word) {
    const path = word.replace(/^["'(]+|["'),;]+$/g, '').replace(/^\.\//, '').replace(/(::.*|:\d+(-\d+)?|#.*)$/, '').replace(/\/$/, '');
    return !path || /[*?<>${}|\\"'`=,:]|^[-/~.]\/?$|^[-/~]|(^|\/)\.\.(\/|$)|\.{3}/.test(path) ? '' : path;
}

let isBlind = false;   // could git not say what has been removed?
/** What has become of each of `paths` that git has had: a Map of path → "renamed to docs/new.md in 1a2b3c4 (2026-12-23)". */
function whatBecameOf(paths) {
    if (!paths.length) return new Map();
    // One walk through the history for all of them, the newest commit first.
    const log = ask('log', '--diff-filter=D', '--no-renames', '--relative', '--name-only', '--format=\x01%h %as', '--', ...paths);
    isBlind = log === null || git('rev-parse', '--is-shallow-repository')[0] !== 'false';
    const lost = new Map();   // path → the commit, and what it has deleted of it
    let commit = '';   // the newest of all is what nobody has committed yet
    for (const line of [...goneNow, ...(log ?? [])]) {
        if (line.startsWith('\x01')) { commit = line.slice(1); continue; }
        for (const path of paths) {
            if (line !== path && !line.startsWith(`${path}/`)) continue;
            if (!lost.has(path)) lost.set(path, { commit, files: [] });
            if (lost.get(path).commit === commit) lost.get(path).files.push(line);
        }
    }
    return new Map([...lost].map(([path, { commit: found, files }]) => {
        const [id, day] = found.split(' ');
        const moves = new Map(git(...(id ? ['show', '--format=', id] : ['diff', 'HEAD']), '--name-status', '--relative', '-M', '--no-rename-empty', '--diff-filter=R')
            .map((line) => line.split('\t').slice(1)));
        // A folder has a new name if everything in it went to the same place, which was not there before.
        const targets = new Set(files.map((file) => {
            const to = moves.get(file), rest = file.slice(path.length);
            return to?.endsWith(rest) ? to.slice(0, to.length - rest.length) : null;
        }));
        let [target] = targets.size === 1 ? targets : [null];
        if (target !== null && git('ls-tree', id ? `${id}^` : 'HEAD', '--', target).length) target = null;
        return [path, `${target === null ? 'removed' : isHere(target) ? `renamed to ${target}` : 'renamed'}${id ? ` in ${id} (${day})` : ', not committed yet'}`];
    }));
}

// ---- what is written ----
const found = [];    // { where, trouble } or { where, how, path }, in the order of the text
const names = new Set(tracked.map((path) => basename(path)));
for (const file of ['AGENTS.md', 'CLAUDE.md']) {
    // Comments are not loaded. Their line breaks stay, for the numbers of the lines.
    const text = (read(file) ?? '').replace(/<!--[\s\S]*?(-->|$)/g, (comment) => comment.replace(/[^\n]/g, ''));
    let isBlock = false;
    text.split('\n').forEach((line, i) => {
        const where = `${file}:${i + 1}`;
        if (/^\s*(```|~~~)/.test(line)) { isBlock = !isBlock; isAway = false; return; }
        const code = isBlock ? [line.replace(/\s#\s.*$/, '').trim()] : [...line.matchAll(/`([^`]+)`/g)].map((match) => match[1].trim());
        for (const span of code) {
            if (!isBlock) isAway = false;
            for (const trouble of commandTrouble(span, line)) found.push({ where, trouble });
            if (isHere(span)) continue;
            // A name can have a space in it, so the whole of it is looked at too, and what is in quotes.
            for (const word of [span, ...span.match(/"[^"]+"|'[^']+'|\S+/g) ?? []]) {
                const path = pathIn(word);
                // Without a slash it needs an extension, and "card.py" may be in any folder.
                if (path && !isHere(path) && (path.includes('/') || /\/["'),;]*$/.test(word) || (/\.[A-Za-z]\w{0,9}$/.test(path) && !names.has(path)))) found.push({ where, how: 'names', path });
            }
        }
        if (isBlock) return;
        const prose = line.replace(/`[^`]*`/g, '');
        const links = [...prose.matchAll(/\]\(([^)\s:]+)(?:\s+"[^"]*")?\)/g)].filter(([, link]) => /[./]/.test(link)).map(([, link]) => ['links to', link]);
        const imports = [...prose.matchAll(/(?:^|\s)@([\w./-]+\.(?:mdc?|markdown|rst|adoc|txt|json|ya?ml|toml))\b/g)].map(([, path]) => ['imports', path]);
        for (const [how, word] of [...links, ...imports]) {
            const path = pathIn(word.replace(/%20/g, ' '));
            if (path && !isHere(path)) found.push({ where, how, path });
        }
    });
}
// What is not checked out here is still there, and so is a folder that other folders have: "`src/` of each package".
// What git ignores comes from a build or belongs to one person.
const candidates = [...new Set(found.map(({ path }) => path).filter(Boolean))]
    .filter((path) => !tracked.some((name) => name === path || `/${name}`.includes(`/${path}/`)));
// (check-ignore refuses --literal-pathspecs. What it reads from its input it takes as it is.)
const ignored = new Set(spawnSync('git', ['-C', root, 'check-ignore', '--stdin', '-z'], { input: candidates.join('\0'), encoding: 'utf8' }).stdout?.split('\0'));
const lost = whatBecameOf(candidates.filter((path) => !ignored.has(path) && !/(^|\/)(node_modules|dist|build|target|out|\.harness-anchor)(\/|$)/.test(path)));

const findings = new Set(found.map(({ where, trouble, how, path }) => {
    if (trouble) return `${where} ${trouble}`;
    if (lost.has(path)) return `${where} ${how} ${path}, ${lost.get(path)}`;
    return how !== 'names' && candidates.includes(path) && !ignored.has(path) ? `${where} ${how} ${path}, which is not there` : '';
}));
findings.delete('');
const lines = [...findings];
for (const line of lines.slice(0, 20)) console.log(line);
if (lines.length > 20) console.log(`and ${lines.length - 20} more`);
if (isBlind) console.log('(The history is missing or cut off here, so files that were removed are not all noticed)');
