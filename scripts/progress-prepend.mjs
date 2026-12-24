#!/usr/bin/env node
/**
 * progress-prepend.mjs — Insert a new entry at the top of progress.md (most-recent-first)
 * WITHOUT the caller loading the whole file into context.
 *
 * The new entry goes above the first one (scripts/lib/progress.mjs says where that is), below
 * the title and whatever else the file starts with. All existing entries follow, untouched
 * (append-only history is never rewritten or dropped).
 *
 * Usage:
 *   node progress-prepend.mjs <progress.md> <entry-file>   (entry read from a file)
 *   node progress-prepend.mjs <progress.md> -              (entry read from stdin)
 * Exit: 0 on success; 1 with nothing written (no such target; an entry that is empty,
 * unreadable, or does not have the one `## ` heading at its top that makes it an entry).
 */

import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { argv, exit } from 'node:process';
import { replace } from './lib/files.mjs';
import { entryTrouble, insertEntry } from './lib/progress.mjs';

const target = argv[2];
const entrySrc = argv[3];

if (!target || !entrySrc) {
    console.error('usage: progress-prepend.mjs <progress.md> <entry-file|->');
    exit(1);
}

function readEntry() {
    try {
        return readFileSync(entrySrc === '-' ? 0 : entrySrc, 'utf8'); // fd 0 = stdin
    } catch {
        return null;
    }
}

try {
    const rawEntry = readEntry();
    if (rawEntry === null) {
        console.error(`progress-prepend: cannot read entry from ${entrySrc}`);
        exit(1);
    }
    const entry = rawEntry.trim();
    if (!entry) {
        console.error('progress-prepend: empty entry; nothing to do');
        exit(1);
    }
    const trouble = entryTrouble(entry);
    if (trouble) {
        console.error(`progress-prepend: nothing written: ${trouble}`);
        exit(1);
    }

    let body;
    try {
        body = readFileSync(target, 'utf8');
    } catch {
        console.error(`progress-prepend: cannot read ${target}`);
        exit(1);
    }

    replace(target, insertEntry(body, entry), join(dirname(target), '.harness-anchor'));
    exit(0);
} catch (err) {
    console.error(`progress-prepend: ${err && err.message ? err.message : err}`);
    exit(1);
}
