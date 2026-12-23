/**
 * fingerprint.mjs — One short id for the state of a project's code. A check notes the id of
 * the code it was made with, and later the id tells whether that is still the code.
 *
 * The id depends on the names and contents of the files git knows or would add, and on
 * nothing else: not on the commit, the machine, or the line endings of a checkout. Left out:
 *   - the ledger and this plugin's logs, because entering a check would outdate it;
 *   - prose such as README.md, which is usually written after the tests have run. It counts
 *     if somebody asks for it by its path;
 *   - what a build or a test run leaves behind, as long as git does not track it.
 *
 * Read-only. There is no id, and so nothing to compare, outside git, during a merge conflict,
 * and if more than LIMIT bytes of changed files would have to be read.
 * Not noticed: a file that only became executable, and edits inside a submodule that are
 * not committed there.
 */
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { lstatSync, readlinkSync } from 'node:fs';
import { join } from 'node:path';

const LIMIT = 256 * 1024 * 1024;   // about half a second
const OWN = /^(feature_list(\.schema)?|feature_archive)\.json$|(^|\/)\.harness-anchor\//;
const PROSE = /\.(md|markdown|rst|adoc)$/i;
const OUTPUT = /(^|\/)(node_modules|__pycache__|\.?build|builddir|dist|out|target|coverage|\.next|\.?venv|\.(mypy|pytest|ruff)_cache)\/|(^|\/)\.coverage$|\.(pyc|o|obj|class|gcda|gcno)$/;

/** Every file that can count, with the id of its content: a Map of path → id, or null. */
export function codeFiles(root, limit = LIMIT) {
    const git = (args, input = '') => {
        const { status, stdout } = spawnSync('git', ['-C', root, ...args], { input, encoding: 'utf8', maxBuffer: 2 ** 30 });
        return status === 0 ? stdout : null;
    };
    const tracked = git(['ls-files', '--stage', '-z']);
    const touched = git(['ls-files', '--modified', '--others', '--exclude-standard', '-z']);
    if (tracked === null || touched === null) return null;

    const files = new Map();
    for (const line of tracked.split('\0').filter(Boolean)) {
        const [, id, stage, path] = /^\d+ (\S+) (\d)\t(.*)$/s.exec(line);
        if (stage !== '0') return null;
        files.set(path, id);
    }
    const long = [...files.values()][0]?.length === 64;
    const blob = (text) => createHash(long ? 'sha256' : 'sha1').update(`blob ${Buffer.byteLength(text)}\0${text}`).digest('hex');

    const read = [];
    let bytes = 0;
    for (const path of new Set(touched.split('\0').filter(Boolean))) {
        // A name that ends with a slash is another repository, which git would not add.
        if (OWN.test(path) || (!files.has(path) && (OUTPUT.test(path) || path.endsWith('/')))) continue;
        const stat = lstatSync(join(root, path), { throwIfNoEntry: false });
        if (!stat) files.delete(path);
        else if (stat.isSymbolicLink()) files.set(path, blob(readlinkSync(join(root, path))));
        else if (stat.isDirectory()) files.set(path, git(['-C', path, 'rev-parse', 'HEAD'])?.trim() ?? 'none');
        else { read.push(path); bytes += stat.size; }
    }
    if (bytes > limit || read.some((path) => path.includes('\n'))) return null;
    if (read.length) {
        // Git reads them as if it were to add them, so line endings and filters do not matter.
        // It takes these paths from the top of the repository, wherever it is started.
        const [top, prefix] = git(['rev-parse', '--show-toplevel', '--show-prefix'])?.split('\n') ?? [];
        const ids = git(['-C', top, 'hash-object', '--stdin-paths'], read.map((path) => `${prefix}${path}\n`).join(''))?.trim().split('\n');
        if (ids?.length !== read.length) return null;
        read.forEach((path, i) => files.set(path, ids[i]));
    }
    for (const path of files.keys()) if (OWN.test(path)) files.delete(path);
    return files;
}

/**
 * Is `path` one of `paths`, or in one of them? "*" stands for anything, slashes included, so
 * "src/pay", "src/pay/*" and "src/pay/**" are the same.
 */
export function inPaths(path, paths) {
    return paths.some((given) => {
        const pattern = given.replaceAll('\\', '/').replace(/^(\.?\/)+|\/+$/g, '')
            .replace(/[.+^${}()|[\]\\]/g, '\\$&')
            .replace(/\*\*\/|\*+|\?/g, (wild) => (wild === '**/' ? '(.*/)?' : wild === '?' ? '[^/]' : '.*'));
        return pattern === '\\.' || new RegExp(`^${pattern}(/|$)`, 's').test(path);
    });
}

/** The id of `files`, which come from codeFiles, or of those in `paths`. null if there are none. */
export function fingerprint(files, paths) {
    const counts = paths ? (path) => inPaths(path, paths) : (path) => !PROSE.test(path);
    const lines = [...files].filter(([path]) => counts(path)).map(([path, id]) => `${path}\0${id}\n`).sort();
    return lines.length ? createHash('sha256').update(lines.join('')).digest('hex').slice(0, 16) : null;
}

/**
 * Files that count and were written after `at`, to name what may have changed since. Only a
 * hint: a deleted file is not among them, and after a checkout every file is new.
 */
export function newerThan(root, files, at) {
    const from = Date.parse(at);
    return [...files.keys()].filter((path) => !PROSE.test(path)
        && lstatSync(join(root, path), { throwIfNoEntry: false })?.mtimeMs > from).sort();
}
