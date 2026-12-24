/**
 * files.mjs — How the scripts write state files: one at a time, and in one step. Shared by
 * evidence.mjs, state-archive.mjs and progress-prepend.mjs.
 */
import { accessSync, chmodSync, constants, existsSync, mkdirSync, realpathSync, renameSync, rmdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { basename, join } from 'node:path';

const pause = () => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);

/** Does `work` while nobody else has the ledger. `logs` is the folder .harness-anchor of the project. */
export function locked(logs, work) {
    const lock = join(logs, 'ledger.lock');
    mkdirSync(logs, { recursive: true });
    for (let tries = 0; ; tries++) {
        try { mkdirSync(lock); break; } catch (error) {
            // EPERM: on Windows, for a moment after somebody else has removed it.
            if (tries > 300 || !['EEXIST', 'EPERM'].includes(error.code)) throw error;
            // Nobody holds it for longer than an instant, so an old one was left behind.
            const since = statSync(lock, { throwIfNoEntry: false })?.mtimeMs ?? Date.now();
            if (Date.now() - since > 10_000) try { rmdirSync(lock); } catch { /* somebody was faster */ }
            pause();
        }
    }
    try { return work(); } finally { rmdirSync(lock); }
}

/**
 * Puts `text` in place of the file `path`, or makes that file, in one step: nobody reads half
 * of it, and whatever goes wrong leaves the old one. Until then the new text is in `logs`, where
 * git does not look, or next to the file, if there is no such folder or it is on another disk.
 */
export function replace(path, text, logs) {
    const old = statSync(path, { throwIfNoEntry: false });
    if (old) accessSync(path, constants.W_OK);
    const target = old ? realpathSync(path) : path;   // a link stays a link
    const places = [...(logs && existsSync(logs) ? [join(logs, `${basename(path)}.new`)] : []), `${target}.new`];
    for (const next of places) {
        try {
            writeFileSync(next, text);
            if (old) chmodSync(next, old.mode);
            for (let tries = 0; ; tries++) {
                try { return renameSync(next, target); } catch (error) {
                    if (tries > 60 || !['EPERM', 'EACCES', 'EBUSY'].includes(error.code)) throw error;
                    pause();   // on Windows, while somebody has it open
                }
            }
        } catch (error) {
            try { rmSync(next, { force: true }); } catch { /* it is a folder, so it is not ours */ }
            if (error.code !== 'EXDEV' || next === places.at(-1)) throw error;
        }
    }
}

/** How a JSON text is indented, to write it back the same way. */
export const indentOf = (raw) => /^[ \t]+(?=")/m.exec(raw)?.[0] ?? 2;
