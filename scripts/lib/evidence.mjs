/**
 * evidence.mjs — What shows that a feature is done, criterion by criterion. Shared by
 * scripts/evidence.mjs, which enters it, and feature-list-validate.mjs, which checks it.
 *
 * `evidence.checks` holds commands that have passed, and notes on what somebody has seen:
 *   { criteria: [1, 2], command: "npm test", exit: 0, at, commit, fingerprint, log }
 *   { criteria: [3], note: "Opened it in Preview: 3 pages", at, commit, fingerprint }
 * `criteria` are numbers of done_criteria, beginning with 1. `fingerprint` stands for the
 * code the check was made with (fingerprint.mjs).
 *
 * Evidence can also be written by hand, as `artifacts` and `notes`. That does not say which
 * criterion it is for, and a note can just as well say what is missing. So it is not enough
 * to mark a feature. One that has passed on it earlier is left alone.
 */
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

/** The numbers of the criteria that `check` is for. Written by hand, it may be one number. */
export const numbersOf = (check) => [check.criteria ?? []].flat().map(Number);

/** The checks that show criterion `n`. A command that has failed shows nothing. */
export const showing = (feature, n) => checksOf(feature).filter((check) =>
    numbersOf(check).includes(n) && (isText(check.note) || (isText(check.command) && check.exit === 0)));

/** The numbers of the criteria that no check shows. */
export const unshown = (feature) => criteriaOf(feature).map((_, i) => i + 1).filter((n) => !showing(feature, n).length);

/** "3 (Works offline)", so that nobody has to count. */
export const named = (feature, n) => (n in [, ...criteriaOf(feature)] ? `${n} (${cut(String(criteriaOf(feature)[n - 1]), 80)})` : String(n));

/** "criterion 3", "criteria 1, 2" */
export const criteria = (numbers) => `${numbers.length > 1 ? 'criteria' : 'criterion'} ${numbers.join(', ')}`;

/** Is `artifact` there? "logs/test.txt:12" points into a file. */
export const isThere = (root, artifact) => /^https?:\/\//.test(artifact)
    || existsSync(resolve(root, artifact)) || existsSync(resolve(root, artifact.replace(/:\d+(-\d+)?$/, '')));

/**
 * The checks that were made with other code than there is now, as far as a criterion depends
 * on them. `now` is the fingerprint of the project. Without one there is no telling, and that
 * goes for a check as well.
 */
export function outdated(feature, now) {
    const isOld = (check) => Boolean(now && check.fingerprint && check.fingerprint !== now);
    return checksOf(feature).filter((check) => numbersOf(check)
        .some((n) => showing(feature, n).includes(check) && showing(feature, n).every(isOld)));
}

/** "src/pay.py has changed since", for a check that is outdated. */
export function whatChanged(check, root, files) {
    const paths = changedSince(root, files, check);
    const more = paths.length > 3 ? ` and ${paths.length - 3} more files` : '';
    return `${paths.length ? paths.slice(0, 3).join(', ') + more : 'the code'} ${paths.length > 1 ? 'have' : 'has'} changed since`;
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
 * or it is a file that does not exist. `files` and `now` are the code and its fingerprint, or
 * null where nobody can say. Only for a feature that is marked right now: later the code has
 * changed for other reasons, and a log can be in another checkout.
 */
export const doubts = (feature, root, files, now) => [
    ...outdated(feature, now).map((check) => `${criteria(numbersOf(check))}: ${whatChanged(check, root, files)} ${
        isText(check.command) ? `\`${cut(check.command, 80)}\` ran` : 'this was seen'}`),
    ...artifactsOf(feature).filter((artifact) => !isThere(root, artifact)).map((artifact) => `there is no ${artifact}`),
];
