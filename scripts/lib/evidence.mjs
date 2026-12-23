/**
 * evidence.mjs — What shows that a feature is done, criterion by criterion. Shared by
 * scripts/evidence.mjs, which enters it, and feature-list-validate.mjs, which checks it.
 *
 * `evidence.checks` holds commands that have passed, and notes on what somebody has seen:
 *   { criteria: [1, 2], command: "npm test", exit: 0, at, commit, fingerprint, log }
 *   { criteria: [3], note: "Opened it in Preview: 3 pages", at, commit, fingerprint }
 * `criteria` are numbers of done_criteria, beginning with 1. `fingerprint` stands for the
 * code the check was made with (fingerprint.mjs). Evidence can also be written by hand, as
 * `artifacts` and `notes`. That does not say which criterion it is for, so nothing here
 * says whether one is missing.
 */
import { existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { newerThan } from './fingerprint.mjs';

const list = (value) => (Array.isArray(value) ? value : []);
const isText = (value) => typeof value === 'string' && value.trim() !== '';
export const cut = (value, length) => (value.length > length ? `${value.slice(0, length - 1).trimEnd()}…` : value);

export const criteriaOf = (feature) => list(feature.done_criteria);
export const checksOf = (feature) => list(feature.evidence?.checks).filter((check) => check && typeof check === 'object');
export const artifactsOf = (feature) => list(feature.evidence?.artifacts).filter(isText);
export const hasNotes = (feature) => isText(feature.evidence?.notes);

/** The numbers of the criteria that `check` is for. Written by hand, it may be one number. */
export const numbersOf = (check) => [check.criteria ?? []].flat().map(Number);

/** The checks that show criterion `n`. A command that has failed shows nothing. */
export const showing = (feature, n) => checksOf(feature).filter((check) =>
    numbersOf(check).includes(n) && (isText(check.note) || (isText(check.command) && check.exit === 0)));

/** The numbers of the criteria that no check shows. */
export const unshown = (feature) => criteriaOf(feature).map((_, i) => i + 1).filter((n) => !showing(feature, n).length);

/** "3 (Works offline)", so that nobody has to count. */
export const named = (feature, n) => `${n} (${cut(String(criteriaOf(feature)[n - 1]), 80)})`;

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

/** "`npm test` ran before src/pay.py was changed", for a check that is outdated. */
export function howOld(check, root, files) {
    const what = isText(check.command) ? `\`${cut(check.command, 80)}\` ran` : 'this was seen';
    const paths = newerThan(root, files, check.at);
    if (!paths.length) return `the code has changed since ${what}`;
    const more = paths.length > 3 ? ` and ${paths.length - 3} more files` : '';
    return `${what} before ${paths.slice(0, 3).join(', ')}${more} ${paths.length > 1 ? 'were' : 'was'} changed`;
}

/**
 * What stands against `feature` being done, one phrase each. `files` and `now` are the code
 * and its fingerprint, or null where nobody can say.
 */
export function objections(feature, root, files, now) {
    const checks = checksOf(feature).length > 0;
    const none = !checks && !artifactsOf(feature).length && !hasNotes(feature);
    const missing = checks ? unshown(feature) : [];
    return [
        ...(criteriaOf(feature).length ? [] : ['it has no done_criteria, so nothing says when it is done']),
        ...(none ? ['no evidence for any of its done_criteria'] : []),
        ...(missing.length ? [`no evidence for ${criteria(missing.map((n) => named(feature, n)))}`] : []),
        ...outdated(feature, now).map((check) => `${criteria(numbersOf(check))}: ${howOld(check, root, files)}`),
        ...artifactsOf(feature).filter((artifact) => !isThere(root, artifact)).map((artifact) => `there is no ${artifact}`),
    ];
}

/** "criterion 3", "criteria 1, 2" */
export const criteria = (numbers) => `${numbers.length > 1 ? 'criteria' : 'criterion'} ${numbers.join(', ')}`;
