#!/usr/bin/env node
/**
 * feature-list-validate.mjs — Check feature_list.json for what its schema cannot: that
 * feature ids are unique, and that every "pass" has evidence that is really there.
 *
 * JSON Schema draft-07 cannot express per-field uniqueness (`uniqueItems` is whole-object
 * equality), so feature_list.schema.json is structurally blind to id collisions. This is the
 * imperative companion that closes that gap — `id` is the lookup/mutation key for status and
 * evidence (/verify flips "the" feature by id), so a duplicate corrupts the source of truth.
 *
 * A "pass" is only as good as its evidence, and an entry is easy to write without any. So
 * for each one: is there evidence at all, do its files exist, does git know the commit?
 *
 * Read-only — never writes the file.
 *
 * Modes:
 *   node feature-list-validate.mjs [path]
 *       Validate the whole file. Exit 0 if nothing is wrong; exit 3 + one line per kind
 *       of problem: duplicate ids, a "pass" without evidence, evidence files that do not
 *       exist; exit 1 on missing file / invalid JSON. Ids in a sibling feature_archive.json
 *       are part of the namespace (hot∩archive collision ⇒ exit 3; corrupt archive ⇒ exit 1).
 *       Exit 0 can still print a line, about what cannot be settled here: a log may be
 *       in another checkout, and a commit may be gone after a squash.
 *
 *   node feature-list-validate.mjs --check <candidate-id> [path]
 *       Pre-write candidate test. Exit 0 if the id is free;
 *       exit 3 + "id 'x' already exists; try 'x-2'" if taken (first free -N suggested;
 *       archived ids count as taken);
 *       missing file ⇒ free (exit 0, no features yet); invalid JSON ⇒ exit 1.
 *
 * path defaults to the feature_list.json of the project the current folder is in.
 * Exit codes: 0 ok · 3 problem/taken · 1 hard error.
 */

import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { argv, exit } from 'node:process';
import { projectDir } from './lib/project.mjs';

// ---- arg parsing ----
const own = join(projectDir('.'), 'feature_list.json');
let checkId = null;
let path;
if (argv[2] === '--check') {
    checkId = argv[3];
    if (!checkId) {
        console.error('feature-list-validate: --check requires a candidate id');
        exit(1);
    }
    path = argv[4] || own;
} else {
    path = argv[2] || own;
}

// ---- read (in --check mode a missing file just means "no features yet") ----
let raw = null;
try {
    raw = readFileSync(path, 'utf8');
} catch {
    if (checkId === null) {
        console.error(`feature-list-validate: cannot read ${path}`);
        exit(1);
    }
    // --check with no hot file: fall through — archived ids must still be honored.
}

let data = { features: [] };
if (raw !== null) {
    try {
        data = JSON.parse(raw.replace(/^\uFEFF/, ''));   // Windows PowerShell 5.1 writes one
    } catch (err) {
        console.error(`feature-list-validate: invalid JSON in ${path}: ${err && err.message ? err.message : err}`);
        exit(1);
    }
}

const features = (data && Array.isArray(data.features)) ? data.features : [];
const ids = features
    .map(f => (f && typeof f.id === 'string') ? f.id : null)
    .filter(id => id !== null);

// ---- archive awareness (v0.9.0): feature_archive.json shares the id namespace ----
// Reusing an archived id would corrupt history references (progress.md entries, evidence,
// commit messages all key on it), so both modes treat archived ids as taken. A corrupt
// archive is a hard error — silently ignoring it would disable the uniqueness guard.
const archivePath = join(dirname(path), 'feature_archive.json');
let archivedIds = new Set();
let archRaw = null;
try { archRaw = readFileSync(archivePath, 'utf8'); } catch { /* no archive — normal */ }
if (archRaw !== null) {
    let archData;
    try {
        archData = JSON.parse(archRaw.replace(/^\uFEFF/, ''));
    } catch (err) {
        console.error(`feature-list-validate: invalid JSON in ${archivePath}: ${err && err.message ? err.message : err}`);
        exit(1);
    }
    const archFeatures = (archData && Array.isArray(archData.features)) ? archData.features : [];
    archivedIds = new Set(archFeatures
        .map(f => (f && typeof f.id === 'string') ? f.id : null)
        .filter(id => id !== null));
}

const existing = new Set([...ids, ...archivedIds]);

/** First free `<stem>-<N>` id across hot + archive; bumps a trailing -N rather than stacking. */
function suggest(base) {
    const m = base.match(/^(.*?)-(\d+)$/);
    const stem = m ? m[1] : base;
    let n = m ? parseInt(m[2], 10) + 1 : 2;
    while (existing.has(`${stem}-${n}`)) n++;
    return `${stem}-${n}`;
}

if (checkId !== null) {
    // ---- --check mode: is this candidate already taken (hot OR archived)? ----
    if (existing.has(checkId)) {
        const where = ids.includes(checkId) ? '' : ' (in feature_archive.json — archived ids stay reserved)';
        console.log(`id '${checkId}' already exists${where}; try '${suggest(checkId)}'`);
        exit(3);
    }
    exit(0);
}

// ---- default mode: duplicates within the hot file, and hot∩archive collisions ----
const counts = new Map();
for (const id of ids) counts.set(id, (counts.get(id) || 0) + 1);
const dups = [...counts.entries()].filter(([, n]) => n > 1);
const cross = [...new Set(ids)].filter(id => archivedIds.has(id));

let bad = false;
if (dups.length > 0) {
    const listed = dups.map(([id, n]) => `'${id}' (×${n})`).join(', ');
    console.log(`Duplicate feature id(s): ${listed}. Feature ids must be unique — they key status/evidence updates. Rename the newer entry to a unique id.`);
    bad = true;
}
if (cross.length > 0) {
    const listed = cross.map(id => `'${id}'`).join(', ');
    console.log(`Feature id(s) also present in feature_archive.json: ${listed}. Archived ids stay reserved — rename the hot entry (the archive is read-only history), e.g. '${suggest(cross[0])}'.`);
    bad = true;
}

// ---- the evidence behind each "pass" ----
const root = dirname(resolve(path));
// No fetching: in a partial clone git would go and ask the server for an unknown commit.
const env = { ...process.env, GIT_NO_LAZY_FETCH: '1' };
const git = (input, ...args) => spawnSync('git', ['-C', root, ...args], { input, env, encoding: 'utf8' });
const dirs = git('', 'rev-parse', '--git-dir', '--git-common-dir');
const inGit = dirs.status === 0;
// The real paths, because git gives one of the two without the links on the way to it.
const inLinkedWorktree = inGit && new Set(dirs.stdout.trim().split('\n').map(dir => realpathSync(resolve(root, dir)))).size > 1;
// May a missing file exist in another checkout, and rightly not in this one?
const isLocal = (file) => /(^|\/)\.harness-anchor\//.test(file) || inLinkedWorktree
    || (inGit && git('', 'check-ignore', '-q', '--', file).status === 0);

const bare = [];               // features with no evidence at all
const missing = new Map();     // feature → files that should be here and are not
const elsewhere = new Map();   // feature → files that may be in another checkout
const commits = [];            // [feature, commit]
const add = (map, id, what) => map.set(id, [...(map.get(id) ?? []), what]);
for (const f of features) {
    if (!f || f.status !== 'pass') continue;
    const evidence = f.evidence ?? {};
    const artifacts = Array.isArray(evidence.artifacts) ? evidence.artifacts.filter(a => typeof a === 'string' && a.trim()) : [];
    // Where nothing can be run, such as for a document, a note stands in for the files.
    const notes = typeof evidence.notes === 'string' && evidence.notes.trim() !== '';
    if (artifacts.length === 0 && !notes) { bare.push(`'${f.id}'`); continue; }
    for (const artifact of artifacts) {
        if (/^https?:\/\//.test(artifact)) continue;
        const file = artifact.replace(/:\d+(-\d+)?$/, ''); // "logs/test.txt:12" points into the file
        if (existsSync(resolve(root, artifact)) || existsSync(resolve(root, file))) continue;
        add(isLocal(file) ? elsewhere : missing, f.id, artifact);
    }
    commits.push([f.id, String(evidence.commit ?? 'none')]);
}
// One git call for all commits. Anything but a hash (HEAD, a branch) moves, so it proves nothing.
const hashes = inGit ? commits.filter(([, commit]) => /^[0-9a-f]{7,64}$/i.test(commit)) : [];
const replies = hashes.length ? git(hashes.map(([, commit]) => `${commit}^{commit}\n`).join(''), 'cat-file', '--batch-check').stdout.split('\n') : [];
const known = new Set(hashes.filter((_, i) => / commit \d+$/.test(replies[i])));
const unknown = new Map(inGit ? commits.filter(entry => !known.has(entry)).map(([id, commit]) => [id, [commit]]) : []);

// Every feature is named; of a long list of files, the first three.
const listed = (map) => [...map].map(([id, what]) =>
    `'${id}' (${what.slice(0, 3).join(', ')}${what.length > 3 ? `, +${what.length - 3} more` : ''})`).join(', ');
if (bare.length > 0) {
    console.log(`Marked "pass" without evidence: ${bare.join(', ')}.`);
    bad = true;
}
if (missing.size > 0) {
    console.log(`Evidence that was not found: ${listed(missing)}.`);
    bad = true;
}
if (elsewhere.size > 0) {
    console.log(`Evidence that is not in this checkout: ${listed(elsewhere)}. Fine if the check ran in another one; otherwise the entry is wrong.`);
}
if (unknown.size > 0) {
    console.log(`Evidence without a commit this repository has: ${listed(unknown)}. Normal after a squash or a rebase; otherwise the entry is wrong.`);
}
exit(bad ? 3 : 0);
