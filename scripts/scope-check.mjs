#!/usr/bin/env node
/**
 * scope-check.mjs — Says so if a file is outside the paths that the active feature has
 * declared as its own, in `scope_paths`. For the hook that runs after an edit.
 *
 * Without such a declaration there is nothing to compare, so it is silent. It is also silent
 * about tests, documents, configuration in dotfiles and the state files, which change with
 * any feature, and if several features are active and one of them has declared nothing.
 *
 * Usage: scope-check.mjs <project folder> <file, relative to it>
 * Exit:  always 0. A line on stdout means "outside".
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { inPaths } from './lib/fingerprint.mjs';

const [root, file] = process.argv.slice(2);
const ANYWHERE = [
    /(^|\/)(tests?|specs?|__tests__|e2e|docs?)\//i,       // a folder of tests or documents
    /(^|[._-])(tests?|spec|conftest)[._-][^/]*$/i,         // test_cart.py, cart_test.go, cart.spec.ts
    /Tests?\.\w+$/,                                        // CartTest.java
    /\.(md|markdown|rst|adoc)$/i,
    /(^|\/)\./,                                            // .gitignore, .github/workflows/ci.yml
    /^(feature_list(\.schema)?\.json|feature_archive\.json|init\.sh)$/,
];

let active = [];
try {
    active = JSON.parse(readFileSync(join(root, 'feature_list.json'), 'utf8').replace(/^\uFEFF/, ''))
        .features.filter((feature) => feature?.status === 'in-progress');
} catch { /* nothing can be said */ }
const paths = active.map(({ scope_paths: own }) => (Array.isArray(own) ? own.filter((path) => typeof path === 'string' && path.trim()) : []));

if (active.length && paths.every((own) => own.length) && !ANYWHERE.some((kind) => kind.test(file)) && !inPaths(file, paths.flat())) {
    const all = paths.flat();
    console.log(`${file} is outside the scope_paths of ${active.map(({ id }) => `'${id}'`).join(', ')} (${all.slice(0, 5).join(', ')}${all.length > 5 ? ', …' : ''}). `
        + 'If the feature needs this change, add the path there. If not, it is separate work.');
}
