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
 * for each one: is there evidence at all, for each criterion if it says which it is for, do
 * its files exist, does git know the commit?
 *
 * Read-only — never writes the file.
 *
 * Modes:
 *   node feature-list-validate.mjs [path]
 *       Validate the whole file. Exit 0 if nothing is wrong; exit 3 + one line per kind
 *       of problem: duplicate ids, an unknown status, a "blocked" that does not say what it
 *       waits for, a "pass" without evidence, criteria that no check shows, evidence files that do not exist; exit 1 on missing file /
 *       invalid JSON. Ids in a sibling feature_archive.json are part of the namespace
 *       (hot∩archive collision ⇒ exit 3; corrupt archive ⇒ exit 1).
 *       Exit 0 can still print a line, about what cannot be settled here: a log may be
 *       in another checkout, a commit may be gone after a squash, and the code of a feature
 *       that says where it lives (`scope_paths`) may have changed since its checks.
 *
 *   node feature-list-validate.mjs --before <file> [path]
 *       The same right after an edit, for the hook: <file> holds what was there before, and
 *       only what this edit has done is looked at. For a feature that has just become "pass",
 *       also whether its files and its commit are there, and whether the code has changed since
 *       its checks (scripts/evidence.mjs). Later that proves nothing: a log can be in another
 *       checkout, and the code goes on changing for other reasons. If <file> has no ledger in
 *       it, only the ids and the status of each entry are looked at.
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
import { readFileSync, realpathSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { argv, exit } from 'node:process';
import {
    artifactsOf, byHand, checksIn, checksOf, criteria, criteriaOf, cut, doubts, gaps, isText, isThere, named, sameCode, showing, unshown,
} from './lib/evidence.mjs';
import { codeFiles, fingerprint } from './lib/fingerprint.mjs';
import { projectDir } from './lib/project.mjs';

// ---- arg parsing ----
const own = join(projectDir('.'), 'feature_list.json');
let checkId = null;
let isEdit = false;  // with --before
let before = null;   // the entries as they were before the edit; null if nobody knows
let path;
if (argv[2] === '--check') {
    checkId = argv[3];
    if (!checkId) {
        console.error('feature-list-validate: --check requires a candidate id');
        exit(1);
    }
    path = argv[4] || own;
} else if (argv[2] === '--before') {
    path = argv[4] || own;
    isEdit = true;
    try {
        before = JSON.parse(readFileSync(argv[3], 'utf8').replace(/^\uFEFF/, '')).features.filter((f) => f && typeof f === 'object');
    } catch { /* nobody knows */ }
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
        if (isEdit) console.log(`feature_list.json is not valid JSON after this edit: ${err.message}`);
        else console.error(`feature-list-validate: invalid JSON in ${path}: ${err && err.message ? err.message : err}`);
        exit(1);
    }
}

if (isEdit && !Array.isArray(data?.features)) {
    console.log('feature_list.json has no list of features after this edit.');
    exit(3);
}
const features = (data && Array.isArray(data.features)) ? data.features : [];
const ids = features
    .map(f => (f && typeof f.id === 'string') ? f.id : null)
    .filter(id => id !== null);

// ---- archive awareness (v0.9.0): feature_archive.json shares the id namespace ----
// Reusing an archived id would corrupt history references (progress.md entries, evidence,
// commit messages all key on it), so both modes treat archived ids as taken. A corrupt
// archive is a hard error — silently ignoring it would disable the uniqueness guard. But an
// edit of the hot file has not damaged it, and the rest is still worth saying (--before).
const archivePath = join(dirname(path), 'feature_archive.json');
let archivedIds = new Set();
let archRaw = null;
try { archRaw = readFileSync(archivePath, 'utf8'); } catch { /* no archive — normal */ }
if (archRaw !== null) {
    let archData;
    try {
        archData = JSON.parse(archRaw.replace(/^\uFEFF/, ''));
    } catch (err) {
        if (!isEdit) {
            console.error(`feature-list-validate: invalid JSON in ${archivePath}: ${err && err.message ? err.message : err}`);
            exit(1);
        }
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
    console.log(`Duplicate feature id(s): ${listed}. Status and evidence are looked up by id. If a merge has left one feature twice, keep the entry that is right and delete the other. If they are two features, the newer one gets another id.`);
    bad = true;
}
if (cross.length > 0) {
    const listed = cross.map(id => `'${id}'`).join(', ');
    console.log(`Feature id(s) also present in feature_archive.json: ${listed}. Archived ids stay reserved — rename the hot entry (the archive is read-only history), e.g. '${suggest(cross[0])}'.`);
    bad = true;
}

// ---- each entry, or each that is new or different ----
const root = dirname(resolve(path));
const text = JSON.stringify;
const older = new Set((before ?? []).map((f) => text(f))), newer = new Set(features.map((f) => text(f)));
const entries = features.filter((f) => f && typeof f === 'object' && !older.has(text(f)));
/** What the entry `f` was before the edit. An entry that is gone may have got another id, and nothing else. */
const was = (f) => before?.find((old) => old.id === f.id) ?? before?.find((old) => !newer.has(text(old)) && text({ ...old, id: f.id }) === text(f));
// Without the earlier version, the old problems would come up after every edit.
const passed = isEdit && !before ? [] : entries.filter((f) => f.status === 'pass');
const add = (map, id, what) => map.set(id, [...(map.get(id) ?? []), what]);
// Every feature is named; of a long list, the first three.
const listed = (map) => [...map].map(([id, what]) =>
    `'${id}' (${what.slice(0, 3).join(', ')}${what.length > 3 ? `, +${what.length - 3} more` : ''})`).join(', ');

const states = ['planned', 'in-progress', 'blocked', 'pass'];
const isSilent = (f) => f?.status === 'blocked' && !isText(f.blockedReason);
const strange = new Map(entries.filter((f) => !states.includes(f.status) && !(was(f) && was(f).status === f.status)).map((f) => [f.id, [f.status ?? 'none']]));
if (strange.size > 0) {
    console.log(`Unknown status: ${listed(strange)}. It is one of ${states.join(', ')}.`);
    bad = true;
}

const waiting = entries.filter((f) => isSilent(f) && !isSilent(was(f)));
if (waiting.length > 0) {
    console.log(`Blocked, and nothing says what for: ${waiting.map((f) => `'${f.id}'`).join(', ')}. That belongs into its "blockedReason".`);
    bad = true;
}

// No fetching: in a partial clone git would go and ask the server for an unknown commit.
const env = { ...process.env, GIT_NO_LAZY_FETCH: '1' };
const git = (input, ...args) => spawnSync('git', ['-C', root, ...args], { input, env, encoding: 'utf8' });
const dirs = git('', 'rev-parse', '--git-dir', '--git-common-dir');
const inGit = dirs.status === 0;

/**
 * The features whose commit git does not know: a Map of id → [commit]. A check names its
 * command and its code, so it does not matter to it if the commit is gone after a squash.
 */
function unknownCommits(entries) {
    if (!inGit) return new Map();
    const commits = entries.filter((f) => !checksOf(f).length).map((f) => [f.id, String(f.evidence?.commit ?? 'none')]);
    // One git call for all. Anything but a hash (HEAD, a branch) moves, so it proves nothing.
    const hashes = commits.filter(([, commit]) => /^[0-9a-f]{7,64}$/i.test(commit));
    const replies = hashes.length ? git(hashes.map(([, commit]) => `${commit}^{commit}\n`).join(''), 'cat-file', '--batch-check').stdout.split('\n') : [];
    const known = new Set(hashes.filter((_, i) => / commit \d+$/.test(replies[i])));
    return new Map(commits.filter((entry) => !known.has(entry)).map(([id, commit]) => [id, [commit]]));
}

if (isEdit) {
    // What is marked here and now has its files here, and its commit. Of what has passed
    // earlier, only what is missing now and was not missing before.
    const isNew = (f) => was(f)?.status !== 'pass';
    const files = passed.some((f) => isNew(f) && checksOf(f).length) ? codeFiles(root) : null;
    const now = files && sameCode(fingerprint(files), checksIn(data));
    const unknown = unknownCommits(passed.filter(isNew));
    let more = 0, said = 0;   // above 10,000 characters the agent would get the beginning only
    for (const f of passed) {
        const [commit] = unknown.get(f.id) ?? [];
        const against = isNew(f)
            ? [...gaps(f, true), ...doubts(f, root, files, now), ...(/^[0-9a-f]{7,64}$/i.test(commit) ? [`there is no commit ${commit}`] : [])]
            : gaps(f).filter((gap) => !gaps(was(f)).includes(gap));
        if (against.length === 0) continue;
        bad = true;
        if (++said > 10) { more++; continue; }
        console.log(`'${f.id}' is marked pass, but:\n${cut(against.map((reason) => `- ${reason}`).join('\n'), 600)}`);
    }
    if (more) console.log(`The same goes for ${more} more.`);
    // What was checked for a criterion does not count for another one in its place. A check
    // that knows the text goes along with it, one that was written by hand has only the number.
    for (const f of entries) {
        const old = was(f), texts = criteriaOf(f).map((criterion) => text(criterion));
        for (const [i, asked] of (old ? criteriaOf(old) : []).entries()) {
            const isLost = (check) => (!Array.isArray(check.asked) || !texts.includes(text(asked))) && checksOf(f).some((now) => now.at === check.at);
            if (i >= texts.length || texts[i] === text(asked) || !showing(old, i + 1).some(isLost)) continue;
            console.log(`'${f.id}': criterion ${i + 1} has changed, and what shows it was a check of the old one (${cut(String(asked), 80)}).`);
            bad = true;
        }
    }
    exit(bad ? 3 : 0);
}

// ---- the evidence behind each "pass", also long after ----
// The real paths, because git gives one of the two without the links on the way to it.
const inLinkedWorktree = inGit && new Set(dirs.stdout.trim().split('\n').map(dir => realpathSync(resolve(root, dir)))).size > 1;
// May a missing file exist in another checkout, and rightly not in this one?
const isLocal = (file) => /(^|\/)\.harness-anchor\//.test(file) || inLinkedWorktree
    || (inGit && git('', 'check-ignore', '-q', '--', file).status === 0);

const bare = [];               // features with no evidence at all
const partly = new Map();      // feature → criteria that none of its checks shows
const missing = new Map();     // feature → files that should be here and are not
const elsewhere = new Map();   // feature → files that may be in another checkout
for (const f of passed) {
    // Where nothing can be run, such as for a document, a note stands in for the files. The
    // log of a check may be gone: its command and its commit say how to get another.
    if (!checksOf(f).length && !byHand(f).length) { bare.push(`'${f.id}'`); continue; }
    if (!byHand(f).length && unshown(f).length) partly.set(f.id, unshown(f).map((n) => named(f, n)));
    for (const artifact of artifactsOf(f)) {
        if (!isThere(root, artifact)) add(isLocal(artifact.replace(/:\d+(-\d+)?$/, '')) ? elsewhere : missing, f.id, artifact);
    }
}
if (bare.length > 0) {
    console.log(`Marked "pass" without evidence: ${bare.join(', ')}.`);
    bad = true;
}
if (partly.size > 0) {
    console.log(`Marked "pass" with criteria that nothing shows: ${[...partly].map(([id, what]) => `'${id}': ${what.join(', ')}`).join('; ')}.`);
    bad = true;
}
if (missing.size > 0) {
    console.log(`Evidence that was not found: ${listed(missing)}.`);
    bad = true;
}
if (elsewhere.size > 0) {
    console.log(`Evidence that is not in this checkout: ${listed(elsewhere)}. Fine if the check ran in another one; otherwise the entry is wrong.`);
}
// The code goes on changing after a feature has passed. Whether that concerns the feature can
// be told only if it has said where it lives, and so have its checks. If that was changed on the
// way, the check that ran last knows best: a log can be entered late.
const inScope = (f) => checksOf(f).filter((check) => check.scope?.fingerprint && Array.isArray(check.scope.paths));
const scoped = passed.filter((f) => inScope(f).length);
const files = scoped.length ? codeFiles(root) : null;
for (const f of files ? scoped : []) {
    const { paths } = inScope(f).sort((a, b) => (a.at < b.at ? -1 : 1)).at(-1).scope;
    const checks = inScope(f).filter((check) => text(check.scope.paths) === text(paths));
    const now = sameCode(fingerprint(files, paths), checks.map((check) => check.scope));
    const old = criteriaOf(f).map((_, i) => i + 1).filter((n) => {
        const those = checks.filter((check) => showing(f, n).includes(check));
        return those.length && !those.some((check) => now?.has(check.scope.fingerprint));
    });
    if (!old.length) continue;
    const last = git('', 'log', '-1', '--format=%h of %as', '--', ...paths).stdout?.trim();
    console.log(`The code of '${f.id}' (${paths.join(', ')}) has changed since ${criteria(old.map((n) => named(f, n)))} ${old.length > 1 ? 'were' : 'was'} checked${last ? `; the last commit there is ${last}` : ''}. /harness-anchor:verify checks it again.`);
}
const unknown = unknownCommits(passed);
for (const id of bare) unknown.delete(id.slice(1, -1));
if (unknown.size > 0) {
    console.log(`Evidence without a commit this repository has: ${listed(unknown)}. Normal after a squash or a rebase; otherwise the entry is wrong.`);
}
exit(bad ? 3 : 0);
