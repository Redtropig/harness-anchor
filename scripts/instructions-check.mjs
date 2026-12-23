#!/usr/bin/env node
/**
 * instructions-check.mjs — What AGENTS.md and CLAUDE.md tell an agent to use, and is not
 * there any more. An agent follows a line that is out of date and fails, and seldom corrects
 * it.
 *
 * It reads code in backticks and in code blocks, links, and @imports, and names
 *   - a file or folder that git has had and that is gone, with the commit and the new name.
 *     One that never was is an example, a pattern, or a place in another project;
 *   - a link or an import that leads nowhere;
 *   - `npm run <script>` and `make <target>` if there is no such script or target here, and
 *     the command is not for another folder.
 * Not noticed: options and commands of programs, text without backticks, and in a shallow
 * clone what was removed before its history begins.
 *
 * Usage: instructions-check.mjs [--target <dir>]     any folder of the project
 * Exit:  0, with one line per finding and at most 20 · 2 usage error
 */
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, statSync } from 'node:fs';
import { basename, join } from 'node:path';
import { projectDir } from './lib/project.mjs';

const [flag, given] = process.argv.slice(2);
if ((flag !== undefined && flag !== '--target') || !statSync(given ?? '.', { throwIfNoEntry: false })?.isDirectory()) {
    console.error('usage: instructions-check.mjs [--target <dir>]');
    process.exit(2);
}
const root = projectDir(given ?? '.');
const git = (...args) => {
    const options = { encoding: 'utf8', timeout: 20_000, maxBuffer: 2 ** 28 };   // a long history can take a while
    const { status, stdout } = spawnSync('git', ['-C', root, '--literal-pathspecs', '-c', 'core.quotePath=false', ...args], options);
    return status === 0 ? stdout.split('\n').filter(Boolean) : [];
};
const read = (name) => { try { return readFileSync(join(root, name), 'utf8'); } catch { return null; } };
const isHere = (path) => existsSync(join(root, path));

// ---- commands ----
const scriptsOf = (name) => { try { return JSON.parse(read(name)).scripts ?? {}; } catch { return null; } };
const scripts = scriptsOf('package.json');
const makefile = ['GNUmakefile', 'makefile', 'Makefile'].map(read).find((text) => text !== null);
// With another file, a rule for any name, or a name in a variable, only make itself can tell.
const targets = makefile === undefined || /^\s*-?include\s|^[^\t#]*%[^:=]*:|^[^\t#:=]*\$[({][^:=]*:/m.test(makefile) ? null
    : new Set([...makefile.matchAll(/^([^\s#:=][^#:=]*):(?!=)/gm)].flatMap(([, names]) => names.trim().split(/\s+/)));
const tracked = git('ls-files');
const inAnotherPackage = (script) => tracked.some((path) => path.endsWith('/package.json') && script in (scriptsOf(path) ?? {}));

let isAway = false;   // after a cd, the rest of the line or the block is for another folder
/** What is wrong with a line of commands: one phrase for each. */
function commandTrouble(line) {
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
        if (targets && program === 'make') {
            const target = words.find((word) => /^[\w.-]+$/.test(word) && !/^\d+$/.test(word) && !targets.has(word));
            if (target && words.every((word) => /^[\w./-]+$/.test(word))) trouble.push(`says \`${command}\`, but the Makefile has no target "${target}"`);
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

/** When git has lost each of `paths`: a Map of path → "renamed to docs/new.md in 1a2b3c4 (2026-12-23)". */
function whatBecameOf(paths) {
    const lost = new Map();
    let commit = '';
    // One walk through the history for all of them, the newest commit first.
    for (const line of paths.length ? git('log', '--diff-filter=D', '--no-renames', '--relative', '--name-only', '--format=\x01%h %as', '--', ...paths) : []) {
        if (line.startsWith('\x01')) { commit = line.slice(1); continue; }
        for (const path of paths) if (!lost.has(path) && (line === path || line.startsWith(`${path}/`))) lost.set(path, commit);
    }
    for (const [path, found] of lost) {
        const [id, day] = found.split(' ');
        const moves = git('show', '--format=', '--name-status', '--relative', '-M', '--diff-filter=R', id).map((line) => line.split('\t'));
        const [, from, to] = moves.find(([, old]) => old === path || old.startsWith(`${path}/`)) ?? [];
        const rest = from?.slice(path.length);   // of a folder, the file in it
        const target = to?.endsWith(rest) ? to.slice(0, to.length - rest.length) : '';
        lost.set(path, `${from ? 'renamed' : 'removed'}${target && isHere(target) ? ` to ${target}` : ''} in ${id} (${day})`);
    }
    return lost;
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
            for (const trouble of commandTrouble(span)) found.push({ where, trouble });
            if (isHere(span)) continue;   // a name can have a space in it
            for (const word of span.split(/\s+/)) {
                const path = pathIn(word);
                // Without a slash it needs an extension, and "card.py" may be in any folder.
                if (path && !isHere(path) && (path.includes('/') || /\/["'),;]*$/.test(word) || (/\.[A-Za-z]\w{0,9}$/.test(path) && !names.has(path)))) found.push({ where, how: 'names', path });
            }
        }
        if (isBlock) return;
        const prose = line.replace(/`[^`]*`/g, '');
        const links = [...prose.matchAll(/\]\(([^)\s:]+)\)/g)].filter(([, link]) => /[./]/.test(link)).map(([, link]) => ['links to', link]);
        const imports = [...prose.matchAll(/(?:^|\s)@([\w./-]+\.(?:mdc?|markdown|rst|adoc|txt|json|ya?ml|toml))\b/g)].map(([, path]) => ['imports', path]);
        for (const [how, word] of [...links, ...imports]) {
            const path = pathIn(word.replace(/%20/g, ' '));
            if (path && !isHere(path)) found.push({ where, how, path });
        }
    });
}
// What is not checked out here is still there. What git ignores comes from a build or belongs to one person.
const candidates = [...new Set(found.map(({ path }) => path).filter(Boolean))].filter((path) => !tracked.some((name) => name === path || name.startsWith(`${path}/`)));
const ignored = new Set(candidates.length ? git('check-ignore', '--', ...candidates) : []);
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
