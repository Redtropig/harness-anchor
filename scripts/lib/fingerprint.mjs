/**
 * fingerprint.mjs — One short id for the state of a project's code. A check notes the id of
 * the code it was made with, and later the id tells whether that is still the code.
 *
 * The id depends on the names and contents of the files git knows or would add, and on
 * nothing else: not on the commit, the machine, or the line endings of a checkout. Left out:
 *   - the ledger and this plugin's logs, because entering a check would outdate it;
 *   - prose such as README.md, which is usually written after the tests have run. It counts
 *     if somebody asks for it by its path;
 *   - as long as git does not track it, what a build or a test run leaves behind, and any
 *     file of more than LARGE bytes, which is data.
 *
 * Read-only. There is no id, and so nothing to compare, outside git, during a merge conflict,
 * if git cannot read one of the files, and if there are more than LIMIT bytes to read.
 * Not noticed: a file that only became executable, edits inside a submodule that are not
 * committed there, and new files in a folder that is named like one for build output.
 */
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { lstatSync, readlinkSync } from 'node:fs';
import { join } from 'node:path';

const LIMIT = 256 * 1024 * 1024;   // about half a second
const LARGE = 50 * 1024 * 1024;
const OWN = /^(feature_list(\.schema)?|feature_archive)\.json$|(^|\/)\.harness-anchor\//;
const PROSE = /\.(md|markdown|rst|adoc)$/i;
const OUTPUT = new RegExp([
    /^(build|builddir|coverage|dist|out|target)\//,   // only at the top: "src/build/plan.py" is source
    /(^|\/)(node_modules|__pycache__|CMakeFiles|htmlcov|\.build|\.next|\.tox|\.?venv|\.(mypy|pytest|ruff)_cache|[^/]+\.dSYM)\//,
    /(^|\/)(\.coverage|\.DS_Store|CMakeCache\.txt|compile_commands\.json)$/,
    /\.(pyc|o|obj|class|gcda|gcno|log)$/,
].map((kind) => kind.source).join('|'));
// Source and settings: what a check hardly ever writes itself.
const SOURCE = new RegExp(`(^|/)((GNUm|M|m)akefile|(Docker|Gem|Jenkins|Just|Proc|Rake)file|CMakeLists\\.txt|package\\.json)$|\\.(${[
    'c|cc|cpp|cxx|cu|h|hh|hpp|hxx|m|mm|cs|fsx?|vb|java|kts?|scala|groovy|gradle|cljs?|go|rs|zig|nim|swift|dart',
    'pyi?|rb|php|p[lm]|lua|r|jl|exs?|erl|hs|elm|mli?|[cm]?[jt]s|[jt]sx|vue|svelte|astro|css|s[ac]ss|less',
    'sql|proto|graphql|sh|bash|zsh|ps1|bat|nix|tf|sol|asm|s|v|sv|vhdl?|f90|glsl|hlsl|wgsl|metal|ya?ml|toml|ini|cfg',
].join('|')})$`, 'i');

const statOf = (path) => { try { return lstatSync(path); } catch { return undefined; } };
const runGit = (root, args, input = '') => {
    const { status, stdout } = spawnSync('git', ['-C', root, ...args], { input, encoding: 'utf8', maxBuffer: 2 ** 30 });
    return status === 0 ? stdout : null;
};
const names = (output) => (output ?? '').split('\0').filter(Boolean);

/**
 * Every file that can count, with the id of its content: a Map of path → id, or null. Those
 * that git does not track are also in its property `loose`.
 */
export function codeFiles(root, limit = LIMIT) {
    const git = (args, input) => runGit(root, args, input);
    const tracked = git(['ls-files', '--stage', '-z']);
    const touched = git(['ls-files', '--modified', '--others', '--exclude-standard', '-z']);
    if (tracked === null || touched === null) return null;

    const files = new Map(), modules = new Set();
    for (const line of names(tracked)) {
        const [, mode, id, stage, path] = /^(\d+) (\S+) (\d)\t(.*)$/s.exec(line);
        if (stage !== '0') return null;
        files.set(path, id);
        if (mode === '160000') modules.add(path);
    }
    files.loose = new Set();
    if (touched) {
        const [top, prefix, format] = git(['rev-parse', '--show-toplevel', '--show-prefix', '--show-object-format'])?.split('\n') ?? [];
        const blob = (text) => createHash(format === 'sha256' ? 'sha256' : 'sha1').update(`blob ${Buffer.byteLength(text)}\0${text}`).digest('hex');
        const read = [];
        let bytes = 0;
        for (const path of new Set(names(touched))) {
            const isNew = !files.has(path), stat = statOf(join(root, path));
            if (OWN.test(path) || (isNew && (OUTPUT.test(path) || stat?.size > LARGE))) continue;
            // A folder that is no submodule is another repository, or it has taken the place of a file.
            if (!stat || (stat.isDirectory() && !modules.has(path))) { files.delete(path); continue; }
            if (isNew) files.loose.add(path);
            if (stat.isDirectory()) files.set(path, git(['-C', path, 'rev-parse', 'HEAD'])?.trim() ?? 'none');
            else if (stat.isSymbolicLink()) files.set(path, blob(readlinkSync(join(root, path))));
            else { read.push(path); bytes += stat.size; }
        }
        if (bytes > limit) return null;

        // Git reads them the way it would add them, so filters and line endings do not matter.
        // But hash-object does not know that git leaves CRLF alone in a file that has it in
        // the repository already, unless an attribute says that this is text.
        const crlf = read.some((path) => files.has(path)) ? names(git(['ls-files', '--eol', '--modified', '-z']))
            .map((line) => /^i\/(?:crlf|mixed) .*? attr\/(?!text )[^\t]*\t(.*)$/s.exec(line)?.[1]) : [];
        const asIs = new Set(crlf);
        for (const [how, wanted] of [['--stdin-paths', (path) => !asIs.has(path)], ['--no-filters', (path) => asIs.has(path)]]) {
            for (let left = read.filter(wanted); left.length;) {
                // It takes these paths from the top of the repository, wherever it is started.
                const ids = git(['-C', top, 'hash-object', '--stdin-paths', how], left.map((path) => `${prefix}${path}\n`).join(''))?.trim().split('\n');
                if (ids?.length === left.length) { left.forEach((path, i) => files.set(path, ids[i])); break; }
                // One that has gone away meanwhile is no reason to give up on the others.
                const still = left.filter((path) => statOf(join(root, path)) || (files.delete(path), false));
                if (still.length === left.length) return null;
                left = still;
            }
        }
    }
    for (const path of files.keys()) if (OWN.test(path)) files.delete(path);
    return files;
}

/**
 * Is `path` one of `paths`, or in one of them? "*" stands for anything, slashes included, so
 * "src/pay", "src/pay/*" and "src/pay/**" are the same. "." and "./" are the whole project.
 */
export function inPaths(path, paths) {
    return paths.some((given) => {
        if (typeof given !== 'string') return false;
        const pattern = given.replaceAll('\\', '/').replace(/^(\.?\/)+|\/+$/g, '')
            .replace(/[.+^${}()|[\]\\]/g, '\\$&')
            .replace(/\*\*\/|\*+|\?/g, (wild) => (wild === '**/' ? '(.*/)?' : wild === '?' ? '[^/]' : '.*'));
        return pattern === '' || pattern === '\\.' || new RegExp(`^${pattern}(/|$)`, 's').test(path);
    });
}

/** The id of `files`, which come from codeFiles, or of those in `paths`. null if there are none. */
export function fingerprint(files, paths) {
    const counts = paths ? (path) => inPaths(path, paths) : (path) => !PROSE.test(path);
    const lines = [...files].filter(([path]) => counts(path)).map(([path, id]) => `${path}\0${id}\n`).sort();
    return lines.length ? createHash('sha256').update(lines.join('')).digest('hex').slice(0, 16) : null;
}

/**
 * What is different in `after`. Both come from codeFiles, before and after a command has run.
 *   code     what git tracks, and new source files. Whoever has changed that, it is not the
 *            code any more that the command, or a check before it, has begun with.
 *   output   other files that git does not track, such as a report. The command has probably
 *            written them itself, and that is no reason to doubt anything.
 */
export function changes(before, after) {
    const all = [...new Set([...before.keys(), ...after.keys()])].filter((path) => !PROSE.test(path) && before.get(path) !== after.get(path));
    const isOutput = (path) => !SOURCE.test(path) && (before.loose.has(path) || after.loose.has(path));
    return { code: all.filter((path) => !isOutput(path)), output: all.filter(isOutput) };
}

const differing = new Map();   // a commit → the files that are not as they are in it

/**
 * Files that count and have probably changed since `check`, to name a few of them: what is
 * not as it is in the commit of the check, and was written later. If there is nothing like
 * that, what is gone. Without that commit it can be any file that was written later, and
 * after a checkout those are all of them. A hint, no proof.
 */
export function changedSince(root, files, { at, commit }) {
    const known = /^[0-9a-f]{7,64}$/i.test(commit) ? commit : '';
    if (!differing.has(known)) {
        // For each file ":<mode> <mode> <id in the commit> <id> <letter>", then its path.
        const parts = known ? runGit(root, ['diff-index', '--no-renames', '--no-abbrev', '--relative', '--ignore-submodules=dirty', '-z', known, '--'])?.split('\0') : null;
        differing.set(known, parts ? [...parts.filter((path, i) => i % 2 && files.get(path) !== parts[i - 1].split(' ')[2]), ...files.loose] : [...files.keys()]);
    }
    const paths = differing.get(known).filter((path) => !PROSE.test(path) && !OWN.test(path));
    const newer = paths.filter((path) => statOf(join(root, path))?.mtimeMs > Date.parse(at));
    return (newer.length ? newer : paths.filter((path) => !files.has(path))).sort();
}
