/**
 * progress.mjs — Where the entries of a progress log begin. Shared by progress-prepend.mjs
 * and state-archive.mjs, so that both mean the same by "the newest entry".
 */

/**
 * The index of the first line that starts an entry: a `## ` heading. One in a comment or a
 * code block is an example. -1 if there is no entry.
 */
export function firstEntry(lines) {
    let comment = false, code = false;
    for (let i = 0; i < lines.length; i++) {
        const line = lines[i];
        if (!comment && /^\s*(```|~~~)/.test(line)) code = !code;
        if (code) continue;
        if (line.includes('<!--')) comment = true;
        if (!comment && line.startsWith('## ')) return i;
        if (line.includes('-->')) comment = false;
    }
    return -1;
}

/** What is wrong with the shape of `entry`, or '' if nothing is. */
export function entryTrouble(entry) {
    const lines = entry.split('\n');
    if (firstEntry(lines) !== 0) return 'an entry starts with a heading such as "## 2026-12-23 14:02 — checkout"';
    if (firstEntry(lines.slice(1)) !== -1) return 'every "## " counts as an entry, so this would be several. Use "###" for the headings inside one';
    return '';
}

/** `text` with `entry` as its newest one. Everything else stays as it is, in its order. */
export function insertEntry(text, entry) {
    const lines = text.split('\n');
    let at = firstEntry(lines);
    if (at === -1) {
        // No entry yet: below the template's `---`, or below a title and what follows it.
        // Text without a title may be a log of another kind, whose newest line is on top.
        const line = lines.findIndex(l => l.trim() === '---');
        at = line !== -1 ? line + 1 : /^\s*# /.test(text) ? lines.length : 0;
    }
    const above = lines.slice(0, at).join('\n').trimEnd();
    const below = lines.slice(at).join('\n').replace(/^\n+/, '');
    return [above, entry, below].filter(Boolean).join('\n\n').replace(/\n*$/, '\n');
}
