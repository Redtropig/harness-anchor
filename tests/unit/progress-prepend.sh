#!/usr/bin/env bash
# Unit test for scripts/progress-prepend.mjs — newest-first insert after the header block,
# existing entries intact (append-only), graceful on a headerless file, stdin mode.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PP="$PLUGIN_ROOT/scripts/progress-prepend.mjs"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PM="$TMP/progress.md"

cat > "$PM" <<'EOF'
# Progress Log

> Append-only history. Most-recent first.

---

## 2026-01-01 00:00 — Session 1
OLD-ENTRY-MARKER
EOF

printf '## 2026-05-01 12:00 — Session 2\nNEW-ENTRY-MARKER\n' > "$TMP/entry.md"
node "$PP" "$PM" "$TMP/entry.md" || bad "progress-prepend exited non-zero"

# 1. header preserved
if [[ "$(head -1 "$PM")" == *'# Progress Log'* ]]; then ok "header preserved"; else bad "header lost"; fi

new_line=$(grep -n 'NEW-ENTRY-MARKER' "$PM" | head -1 | cut -d: -f1)
old_line=$(grep -n 'OLD-ENTRY-MARKER' "$PM" | head -1 | cut -d: -f1)
sep_line=$(grep -n '^---$' "$PM" | head -1 | cut -d: -f1)

# 2. new entry above old (most-recent-first)
if [ -n "$new_line" ] && [ -n "$old_line" ] && [ "$new_line" -lt "$old_line" ]; then
    ok "new entry above old (most-recent-first)"; else bad "ordering wrong (new=$new_line old=$old_line)"; fi

# 3. old entry intact (append-only — nothing deleted)
if grep -qF 'OLD-ENTRY-MARKER' "$PM"; then ok "existing entry intact"; else bad "existing entry dropped"; fi

# 4. new entry sits after the header separator
if [ -n "$sep_line" ] && [ -n "$new_line" ] && [ "$new_line" -gt "$sep_line" ]; then
    ok "entry after header separator"; else bad "entry not after separator (sep=$sep_line new=$new_line)"; fi

# 5. headerless file: safe top-prepend, original content intact
P2="$TMP/p2.md"
printf 'no header here\njust text\n' > "$P2"
printf '## 2026-06-01 NEWEST\nSTDIN-MARKER\n' | node "$PP" "$P2" - || bad "stdin mode exited non-zero"
sm=$(grep -n 'STDIN-MARKER' "$P2" | head -1 | cut -d: -f1)
nh=$(grep -n 'no header here' "$P2" | head -1 | cut -d: -f1)
if [ -n "$sm" ] && [ -n "$nh" ] && [ "$sm" -lt "$nh" ]; then
    ok "headerless: safe top-prepend, content intact"; else bad "headerless handling wrong (stdin=$sm orig=$nh)"; fi

# 6. an entry starts at a "## " heading, whatever stands around it
order() { # <what> <file content> <expected order of the lines that matter>
    printf '%s\n' "$2" > "$TMP/p.md"
    printf '## 2026-05-01 — NEW\n\n- done\n' | node "$PP" "$TMP/p.md" - || bad "$1: exited non-zero"
    local got=""; got=$(grep -oE 'TITLE|INTRO|EXAMPLE|NEW|FIRST|SECOND|^---$|-->' "$TMP/p.md" | paste -sd ' ' -)
    if [ "$got" = "$3" ]; then ok "$1"; else bad "$1: got '$got', want '$3'"; fi
}
order "no separator: below the title"            $'# TITLE\n\n## FIRST\n\n- a'                               "TITLE NEW FIRST"
order "no separator: below the introduction"     $'# TITLE\n\nINTRO\n\n## FIRST'                             "TITLE INTRO NEW FIRST"
order "a line between entries is no separator"   $'# TITLE\n\n## FIRST\n\n---\n\n## SECOND'                 "TITLE NEW FIRST --- SECOND"
order "an example in a comment is no entry"      $'# TITLE\n<!--\n## EXAMPLE\n-->\n\n---\n\n## FIRST'       "TITLE EXAMPLE --> --- NEW FIRST"
order "nor is one in a code block"               $'# TITLE\n```\n## EXAMPLE\n```\n\n## FIRST'                 "TITLE EXAMPLE NEW FIRST"
order "the first entry goes below the title"     $'# TITLE\n\nINTRO'                                         "TITLE INTRO NEW"
order "or below the separator of the template"   "$(sed 's/^# Progress$/# TITLE/' "$PLUGIN_ROOT/templates/progress.md.tpl")" "TITLE --> --- NEW"

# 7. state-archive.mjs takes every "## " for an entry, so an entry has exactly one
refuses() { # <what> <entry> <what the message says>
    printf '# TITLE\n\n## FIRST\n' > "$TMP/p.md"; local before="" said=""
    before=$(cat "$TMP/p.md")
    if said=$(printf '%s\n' "$2" | node "$PP" "$TMP/p.md" - 2>&1); then bad "$1: accepted"
    elif [ "$(cat "$TMP/p.md")" != "$before" ]; then bad "$1: refused, and written all the same"
    elif [[ "$said" != *"$3"* ]]; then bad "$1: says '$said'"
    else ok "$1"; fi
}
order "a heading that ends in a comment"         $'# TITLE\n\n## FIRST <!-- 5 -->\n\n## SECOND'        "TITLE NEW FIRST --> SECOND"
order "a section above the separator is no entry" $'# TITLE\n\n## INTRO\n\n---\n\n## 2026-01-01 FIRST'  "TITLE INTRO --- NEW FIRST"
order "a <!-- in the text opens no comment"       $'# TITLE\nINTRO `<!--`\n\n## FIRST\n\n## SECOND'       "TITLE INTRO NEW FIRST SECOND"
order "the newest entry has no date, but is below the separator" $'# TITLE\n\n---\n\n## FIRST, with Anna\n\n## 2026-01-01 SECOND' "TITLE --- NEW FIRST SECOND"
order "nor has it one, and there is no separator" $'# TITLE\n\n## FIRST, with Anna\n\n## 2026-01-01 SECOND' "TITLE NEW FIRST SECOND"
order "three backticks within a line open no block" $'# TITLE\n```INTRO``` is code\n\n## FIRST\n\n## SECOND' "TITLE INTRO NEW FIRST SECOND"
refuses "an entry whose code block is never closed"        $'## 2026-05-01 — NEW\n\n```\nnpm test'  "never closed"
# Lines that end the way Windows ends them
order "CRLF: a ## in a code block is no heading" $'# TITLE\r\n\r\n## 2026-01-02 FIRST\r\n\r\n```\r\n## EXAMPLE\r\n```\r\n\r\n## 2026-01-01 SECOND\r' "TITLE NEW FIRST EXAMPLE SECOND"
printf '# TITLE\r\n' > "$TMP/p.md"
if printf '## 2026-05-01 — NEW\r\n\r\n```\r\nnpm test\r\n```\r\n' | node "$PP" "$TMP/p.md" - 2>/dev/null; then ok "CRLF: an entry that ends in a code block"; else bad "CRLF: an entry that ends in a code block was refused"; fi
refuses "CRLF: a code block that is never closed"          $'## 2026-05-01 — NEW\r\n\r\n```\r\nnpm test\r'  "never closed"
refuses "a heading without a date"                         $'## Fixed the login\n\n- done'              "2026"
refuses "an entry without a heading is refused"             'did this and that'                     "## "
refuses "one with a heading of another level, too"          $'### 2026-05-01 — NEW\n\n- done'        "## "
refuses "and one that would count as three"                 $'## 2026-05-01 NEW\n\n## Achieved\n\n- a\n\n## Open' "###"
order   "a ## in a code block is no heading"                $'# TITLE\n\n## FIRST'                  "TITLE NEW FIRST"
printf '# TITLE\n' > "$TMP/p.md"
if printf '## 2026-05-01 NEW\n\n### Achieved\n\n```md\n## an example\n```\n' | node "$PP" "$TMP/p.md" - 2>/dev/null; then ok "and does not count"; else bad "an example in a code block was taken for a heading"; fi

# Written in one step: a reader never sees half of it, and what goes wrong leaves the old one.
D="$TMP/step"; mkdir -p "$D/real"; printf '# Log\n' > "$D/real/progress.md"
ln -s real/progress.md "$D/progress.md" 2>/dev/null; chmod 640 "$D/real/progress.md"
if [ -L "$D/progress.md" ] && [ "$(ls -l "$D/real/progress.md" | cut -c1-10)" = "-rw-r-----" ]; then
    printf '## 2026-12-23 — one\n\n- work\n' | node "$PP" "$D/progress.md" -
    if [ -L "$D/progress.md" ] && grep -q '^## 2026-12-23' "$D/real/progress.md"; then ok "a link stays a link"; else bad "the link is gone, or the entry"; fi
    if [ "$(ls -l "$D/real/progress.md" | cut -c1-10)" = "-rw-r-----" ]; then ok "with the same permissions"; else bad "$(ls -l "$D/real/progress.md")"; fi
else echo "  SKIP a progress.md that is a link: this system has no links, or no permissions"; fi
before=$(cat "$D/real/progress.md"); mkdir "$D/real/progress.md.new"
if printf '## 2026-12-24 — two\n' | node "$PP" "$D/real/progress.md" - 2>/dev/null; then bad "it says that it has written, and could not"; else ok "it says so if it could not write"; fi
if [ "$(cat "$D/real/progress.md")" = "$before" ] && [ -d "$D/real/progress.md.new" ]; then ok "and the old one is still there, and so is what was in the way"; else bad "changed"; fi

echo ""
echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
