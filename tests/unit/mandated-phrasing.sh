#!/usr/bin/env bash
# mandated-phrasing.sh — Where the text asks for a tool to be reported as missing, it shows
# the same form everywhere:
#     searched <places>, not found (as of <date>)
# A note without the places is wrong about where, and one without the date about when. The
# files drifted apart twice while nothing checked them.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$PLUGIN_ROOT" || exit 1

PASS=0; FAIL=0
ok()   { echo "  OK   $*"; PASS=$((PASS+1)); }
bad()  { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

# ---- 1. every site carries the dated mandated form ----
# A plain `for` in the CURRENT shell — not `printf | while`, whose body runs in
# a subshell where PASS/FAIL increments are discarded and the summary silently
# reports 0 failures no matter what happened.
for f in commands/cpp-init.md \
         docs/commands.md \
         skills/cpp-static-analysis/SKILL.md \
         skills/cpp-formatting/SKILL.md \
         templates/AGENTS.md.tpl \
         skills/anti-hallucination-gates/SKILL.md
do
    if [ ! -f "$f" ]; then bad "site missing: $f"; continue; fi
    if grep -qF 'not found (as of ' "$f"; then ok "dated mandated form: $f"
    else bad "dated mandated form absent: $f"; fi
done

# ---- 2. the scaffolded artefacts must not EMIT banned phrasing ----
# Templates become someone else's committed files; a banned phrase there is a
# stale assertion frozen into their repo. (Prose that QUOTES the ban in order to
# state it is fine — that is why only templates/ is swept, not the skills.)
banned_hits=$(grep -rniE 'not installed|on this machine' templates/ 2>/dev/null || true)
if [ -z "$banned_hits" ]; then ok "templates/ emit no banned phrasing"
else bad "templates/ emit banned phrasing:"; printf '%s\n' "$banned_hits"; fi

echo ""
echo "mandated-phrasing: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
