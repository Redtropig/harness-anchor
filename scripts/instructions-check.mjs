#!/usr/bin/env node
/**
 * instructions-check.mjs — What AGENTS.md and CLAUDE.md tell an agent to use, and is not
 * there: files, npm scripts, make targets, imports. An agent follows a line that is out of
 * date and fails, and seldom corrects it.
 *
 * It reads code in backticks and in code blocks, links and @imports. Not every word with a
 * slash is a path, so a file is only named if git has had it, or if it looks like a file of
 * this project: it has an extension, or its first folder is there. What a build makes is
 * left out, and so are patterns, placeholders and commands for another folder.
 * Not noticed: options and commands of programs, and text without backticks.
 *
 * Usage: instructions-check.mjs [--target <dir>]     any folder of the project
 * Exit:  0, with one line per finding and at most 20 · 2 usage error
 */
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { projectDir } from './lib/project.mjs';

const [flag, given] = process.argv.slice(2);
if ((flag !== undefined && flag !== '--target') || !statSync(given ?? '.', { throwIfNoEntry: false })?.isDirectory()) {
    console.error('usage: instructions-check.mjs [--target <dir>]');
    process.exit(2);
}
const root = projectDir(given ?? '.');
const git = (...args) => {
    const { status, stdout } = spawnSync('git', ['-C', root, ...args], { encoding: 'utf8' });
    return status === 0 ? stdout.trim() : '';
};
const read = (name) => { try { return readFileSync(join(root, name), 'utf8'); } catch { return null; } };

// ---- what is there ----
let scripts = null;
try { scripts = JSON.parse(read('package.json')).scripts ?? {}; } catch { /* no package.json, or none that can be read */ }
const makefile = ['GNUmakefile', 'makefile', 'Makefile'].map(read).find((text) => text !== null);
// With another file, or a rule for any name, nobody can tell without running make.
const targets = makefile === undefined || /^\s*-?include\s|^[^\t#]*%[^:=]*:/m.test(makefile) ? null
    : new Set([...makefile.matchAll(/^([^\s#:=][^#:=]*):(?!=)/gm)].flatMap(([, names]) => names.trim().split(/\s+/)));

/** What is wrong with a path that somebody has written down, or ''. */
function pathTrouble(word) {
    const path = word.replace(/^["'(]+|["'),;]+$/g, '').replace(/^\.\//, '').replace(/(::.*|:\d+(-\d+)?|#.*)$/, '').replace(/\/$/, '');
    const isPath = /^[\w.+-][\w.@+[\]()-]*(\/[\w.@+[\]()-]+)*$/.test(path) && !/^(path\/to\/|\.\.?$)/.test(path);
    if (!isPath || existsSync(join(root, path))) return '';
    const [first, ...rest] = path.split('/');
    const hasExtension = /\.[A-Za-z][A-Za-z0-9]{0,9}$/.test(path);
    // "card.py" may be in any folder. Without a slash, only history can tell a file from a word.
    if (!rest.length && (!hasExtension || git('ls-files', '--', `*/${path}`))) return '';
    if (git('check-ignore', '--', path) || /(^|\/)(node_modules|dist|build|target|out|\.harness-anchor)\//.test(`${path}/`)) return '';

    const gone = git('log', '-1', '--diff-filter=D', '--no-renames', '--format=%h %as', '--', path);
    if (gone) {
        const [commit, day] = gone.split(' ');
        const move = git('show', '--format=', '--name-status', '-M', '--diff-filter=R', commit).split('\n').map((line) => line.split('\t')).find(([, from]) => from === path);
        return `names ${path}, ${move ? `renamed to ${move[2]}` : 'removed'} in ${commit} (${day})`;
    }
    const looksLikeOurs = rest.length && (existsSync(join(root, first)) || (hasExtension && !first.includes('.')));
    return looksLikeOurs ? `names ${path}, which is not there${git('rev-parse', '--git-dir') ? ' and never was, says git' : ''}` : '';
}

/** What is wrong with a command: one phrase per problem. */
function commandTrouble(command) {
    if (/(^|[;&|]\s*)cd\s|\s(-C|--prefix|--filter|--workspace|-w|--cwd)[ =]/.test(command)) return [];
    const [, script] = /\b(?:npm|pnpm|yarn|bun) run(?:-script)? ([\w:.-]+)/.exec(command) ?? /\bnpm (test|start)\b/.exec(command) ?? [];
    const [, wanted = ''] = /(?:^|[;&|]\s*)make\s+([^;&|#]*)/.exec(command) ?? [];
    return [
        ...(script && scripts && !(script in scripts) && !(script === 'start' && existsSync(join(root, 'server.js'))) ? [`says \`${command}\`, but package.json has no script "${script}"`] : []),
        ...(targets ? wanted.split(/\s+/).filter((word) => /^[\w.-]+$/.test(word) && !word.startsWith('-') && !targets.has(word)).slice(0, 1)
            .map((word) => `says \`${command}\`, but the Makefile has no target "${word}"`) : []),
    ];
}

// ---- what is written ----
const findings = [];
for (const name of ['AGENTS.md', 'CLAUDE.md']) {
    // Comments are not loaded. Their line breaks stay, for the numbers of the lines.
    const text = (read(name) ?? '').replace(/<!--[\s\S]*?(-->|$)/g, (comment) => comment.replace(/[^\n]/g, ''));
    let fence = false;
    text.split('\n').forEach((line, i) => {
        if (/^\s*(```|~~~)/.test(line)) { fence = !fence; return; }
        const code = fence ? [line.replace(/\s#\s.*$/, '').trim()] : [...line.matchAll(/`([^`]+)`/g)].map((match) => match[1].trim());
        const prose = fence ? '' : line.replace(/`[^`]*`/g, '');
        const paths = [
            ...code.flatMap((span) => (existsSync(join(root, span)) ? [] : span.split(/\s+/))),   // a name can have a space in it
            ...[...prose.matchAll(/(?:^|\s)@([\w./-]+\.\w+)/g)].map((match) => match[1]),
            ...[...prose.matchAll(/\]\(([^)\s:]+)\)/g)].map((match) => match[1]).filter((link) => !/^[#/]/.test(link)),
        ];
        for (const problem of new Set([...code.flatMap(commandTrouble), ...paths.map(pathTrouble)])) if (problem) findings.push(`${name}:${i + 1} ${problem}`);
    });
}
for (const finding of findings.slice(0, 20)) console.log(finding);
if (findings.length > 20) console.log(`and ${findings.length - 20} more`);
