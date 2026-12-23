/**
 * evidence.mjs — What shows that a feature is done, criterion by criterion. Shared by
 * scripts/evidence.mjs, which enters it, and feature-list-validate.mjs, which checks it.
 *
 * `evidence.checks` holds commands that have passed, and notes on what somebody has seen:
 *   { criteria: [1, 2], asked, command: "npm test", exit: 0, at, commit, fingerprint, log }
 *   { criteria: [3], asked, note: "Opened it in Preview: 3 pages", at, commit, fingerprint }
 * `criteria` are numbers of done_criteria, beginning with 1, and `asked` has an id for the
 * text of each. `fingerprint` stands for the code the check was made with (fingerprint.mjs).
 * A check that has only written files which git does not track, such as a report, also has
 * the one from `before` it: both stand for the same code.
 *
 * Evidence can also be written by hand, as `artifacts` and `notes`. That does not say which
 * criterion it is for, and a note can just as well say what is missing. So it is not enough
 * to mark a feature. One that has passed on it earlier is left alone.
 */
import { createHash } from 'node:crypto';
import { existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { changedSince } from './fingerprint.mjs';

const list = (value) => (Array.isArray(value) ? value : []);
export const isText = (value) => typeof value === 'string' && value.trim() !== '';
export const cut = (value, length) => (value.length > length ? `${value.slice(0, length - 1).trimEnd()}…` : value);

export const criteriaOf = (feature) => list(feature.done_criteria);
export const scopeOf = (feature) => list(feature.scope_paths).filter(isText);
export const checksOf = (feature) => list(feature.evidence?.checks).filter((check) => check && typeof check === 'object');
export const artifactsOf = (feature) => list(feature.evidence?.artifacts).filter(isText);

/** What somebody has written by hand: files, and a text. */
export const byHand = (feature) => [...artifactsOf(feature), feature.evidence?.notes].filter(isText);

/** A short id for the text of a criterion. */
export const idOf = (criterion) => createHash('sha256').update(JSON.stringify(criterion) ?? '').digest('hex').slice(0, 8);

/**
 * The numbers that the criteria of `check` have now. Somebody may have edited the list since:
 * a check goes with the text it was for, and ends with it. Written by hand it has no `asked`,
 * and `criteria` may be one number.
 */
export function numbersOf(feature, check) {
    const now = criteriaOf(feature).map(idOf), numbers = [check.criteria ?? []].flat().map(Number);
    const asked = Array.isArray(check.asked) ? check.asked : numbers.map((n) => now[n - 1]);
    return numbers.map((n, i) => (now[n - 1] === asked[i] ? n : now.indexOf(asked[i]) + 1)).filter((n) => now[n - 1]);
}

/** The checks that show criterion `n`. A command that has failed shows nothing. */
export const showing = (feature, n) => checksOf(feature).filter((check) =>
    numbersOf(feature, check).includes(n) && (isText(check.note) || (isText(check.command) && check.exit === 0)));

/** The numbers of the criteria that no check shows. */
export const unshown = (feature) => criteriaOf(feature).map((_, i) => i + 1).filter((n) => !showing(feature, n).length);

/** "3 (Works offline)", so that nobody has to count. */
export const named = (feature, n) => (n in [, ...criteriaOf(feature)] ? `${n} (${cut(String(criteriaOf(feature)[n - 1]), 80)})` : String(n));

/** "criterion 3", "criteria 1, 2" */
export const criteria = (numbers) => `${numbers.length > 1 ? 'criteria' : 'criterion'} ${numbers.join(', ')}`;

/** Is `artifact` there? "logs/test.txt:12" points into a file. */
export const isThere = (root, artifact) => /^https?:\/\//.test(artifact)
    || existsSync(resolve(root, artifact)) || existsSync(resolve(root, artifact.replace(/:\d+(-\d+)?$/, '')));

/** Every check in the ledger. */
export const checksIn = (ledger) => list(ledger?.features).filter((feature) => feature && typeof feature === 'object').flatMap(checksOf);

/**
 * The fingerprints that stand for the same code as `now`, as a Set, or null if there is no
 * `now`. `checks` says which are the same, also by way of each other.
 */
export function sameCode(now, checks) {
    if (!now) return null;
    const same = new Set([now]), pairs = checks.filter((check) => check?.before && check.fingerprint);
    for (let size = 0; size !== same.size;) {
        size = same.size;
        for (const { before, fingerprint } of pairs) if (same.has(before) || same.has(fingerprint)) same.add(before).add(fingerprint);
    }
    return same;
}

/**
 * The checks that were made with other code than there is now, as far as a criterion depends
 * on them. `now` comes from sameCode. Without it there is no telling, and that goes for a
 * check without a fingerprint as well.
 */
export function outdated(feature, now) {
    const isOld = (check) => Boolean(now && check.fingerprint && !now.has(check.fingerprint));
    return checksOf(feature).filter((check) => numbersOf(feature, check)
        .some((n) => showing(feature, n).includes(check) && showing(feature, n).every(isOld)));
}

/** "src/pay.py has changed since", for a check that is outdated. */
export function whatChanged(check, root, files) {
    const paths = changedSince(root, files, check);
    if (!paths.length) return 'something, perhaps a file that git does not track, has changed since';
    const more = paths.length > 3 ? ` and ${paths.length - 3} more files` : '';
    return `${paths.slice(0, 3).join(', ')}${more} ${paths.length > 1 ? 'have' : 'has'} changed since`;
}

/**
 * What the criteria of `feature` still need: one phrase, or none. With `strict` each one
 * needs a check or a note. Without it, evidence by hand is taken to be for all of them.
 */
export function gaps(feature, strict) {
    const all = criteriaOf(feature), missing = unshown(feature), isByHand = byHand(feature).length > 0;
    if (!all.length) return ['it has no done_criteria, so nothing says when it is done'];
    if (!missing.length || (!strict && isByHand)) return [];
    if (missing.length < all.length) return [`no evidence for ${criteria(missing.map((n) => named(feature, n)))}`];
    return [isByHand ? 'its evidence was written by hand, and does not say which of its done_criteria it is for' : 'no evidence for any of its done_criteria'];
}

/**
 * What is wrong with the evidence that is there, one phrase each: it was made with other code,
 * or it is a file that does not exist. `files` is the code, `now` comes from sameCode, and
 * both are null where nobody can say. Only for a feature that is marked right now: later the code has
 * changed for other reasons, and a log can be in another checkout.
 */
export const doubts = (feature, root, files, now) => [
    ...outdated(feature, now).map((check) => `${criteria(numbersOf(feature, check))}: ${whatChanged(check, root, files)} ${
        isText(check.command) ? `\`${cut(check.command, 80)}\` ran` : 'this was seen'}`),
    ...artifactsOf(feature).filter((artifact) => !isThere(root, artifact)).map((artifact) => `there is no ${artifact}`),
];
