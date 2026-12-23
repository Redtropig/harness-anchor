/**
 * progress.mjs — Where the entries of a progress log begin. Shared by progress-prepend.mjs
 * and state-archive.mjs, so that both mean the same by "the newest entry".
 */

/**
 * Every `## ` heading, by index, except those in a comment or a code block, which are an
 * example or the output of a command such as `git status -sb`. Also the first `---` between
 * them, and what is still open at the end.
 */
function scan(lines) {
    const headings = [];
    let line = -1, comment = false, fence = '';
    for (let i = 0; i < lines.length; i++) {
        const text = lines[i].replace(/\r$/, '');
        const [, ticks = '', rest = ''] = /^ {0,3}(`{3,}(?=[^`]*$)|~{3,})(.*)$/.exec(text) ?? [];
        if (fence) {
            if (ticks.startsWith(fence) && !rest.trim()) fence = '';
        } else if (!comment && ticks) {
            fence = ticks;
        } else {
            if (!comment && text.startsWith('## ')) headings.push(i);
            if (!comment && line === -1 && text.trim() === '---') line = i;
            const opened = text.lastIndexOf('<!--'), closed = text.lastIndexOf('-->');
            if (opened !== closed) comment = opened > closed;
        }
    }
    return { headings, line, open: fence ? 'code block' : comment ? 'comment' : '' };
}

/** The lines that start an entry, by index, the newest first. */
export function entryStarts(lines) {
    const { headings, line, open } = scan(lines);
    // Something that is never closed would hide all older entries, so everything counts then.
    const all = open ? [...lines.keys()].filter((i) => lines[i].startsWith('## ')) : headings;
    // Above the separator, a heading without a date or number is a section of the header, such
    // as "How to read this". Unless none has one: then a line may just separate two entries.
    const dated = (i) => /\d/.test(lines[i]);
    return all.some(dated) && !all.some((i) => i < line && dated(i)) ? all.filter((i) => i > line) : all;
}

/** What is wrong with the shape of `entry`, or '' if nothing is. */
export function entryTrouble(entry) {
    const [heading, ...body] = entry.split('\n');
    const { headings, open } = scan(body);
    if (!/^## .*\d/.test(heading)) return 'an entry starts with a heading such as "## 2026-12-23 14:02 — checkout"';
    if (open) return `a ${open} in it is never closed, and would swallow the entries below`;
    if (headings.length) return 'every "## " counts as an entry, so this would be several. Use "###" for the headings inside one';
    return '';
}

/** `text` with `entry` as its newest one. Everything else stays as it is, in its order. */
export function insertEntry(text, entry) {
    const lines = text.split('\n');
    let at = entryStarts(lines)[0];
    if (at === undefined) {
        // No entry yet: below the template's `---`, or below a title and what follows it.
        // Text without a title may be a log of another kind, whose newest line is on top.
        const line = lines.findIndex(l => l.trim() === '---');
        at = line !== -1 ? line + 1 : /^\s*# /.test(text) ? lines.length : 0;
    }
    const above = lines.slice(0, at).join('\n').trimEnd();
    const below = lines.slice(at).join('\n').replace(/^\n+/, '');
    return [above, entry, below].filter(Boolean).join('\n\n').replace(/\n*$/, '\n');
}
