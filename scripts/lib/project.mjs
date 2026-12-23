/**
 * project.mjs — Which project a folder belongs to. For bash, ha_project_dir in portable.sh
 * says the same.
 */
import { existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';

/**
 * The nearest folder at or above `dir` with a feature_list.json, in the same repository, or
 * `dir` itself if there is none. A session can start in any folder of a project.
 */
export function projectDir(dir) {
    for (let at = resolve(dir); ; at = dirname(at)) {
        if (existsSync(join(at, 'feature_list.json'))) return at;
        if (existsSync(join(at, '.git')) || dirname(at) === at) return resolve(dir);
    }
}
