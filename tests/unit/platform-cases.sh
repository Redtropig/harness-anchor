#!/usr/bin/env bash
# platform-cases.sh — Every hook has a case in tests/platform/cases/, and every case says
# which behaviour of Claude Code it stands for.
#
# A contract test feeds a hook input we wrote, and never sees what Claude Code does with
# the answer. Before the platform tests existed, three of the five hooks did not do what we
# said they did, and every contract test passed. This check needs no Claude Code: it only
# makes sure that the cases are there (CLAUDE.md, invariant #11).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/../.." || exit 1

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

cases=0
for f in tests/platform/cases/*.test.mjs; do
    [ -f "$f" ] || continue
    cases=$((cases+1)); missing=""
    for line in Fact Source Checked Guards; do
        grep -qE "^// $line: +[^ ]" "$f" || missing="$missing $line"
    done
    grep -qE '^// Checked: +20[0-9]{2}-[0-9]{2}-[0-9]{2}, Claude Code [0-9]+\.[0-9]+\.[0-9]+' "$f" || missing="$missing date-and-version"
    if [ -z "$missing" ]; then ok "$(basename "$f") says what it stands for"; else bad "$(basename "$f") lacks:$missing"; fi
done
[ "$cases" -gt 0 ] || bad "no cases found"

# From the registry, so that a new hook is covered without an edit here.
hooks=$(sed -n 's|.*run-hook\.cmd[^ ]*[[:space:]]\([a-z][a-z0-9-]*\).*|\1|p' hooks/hooks.json | sort -u)
[ -n "$hooks" ] || bad "no hook found in hooks/hooks.json"
for h in $hooks; do
    if grep -lE "^// Guards: .*hooks/$h(,|\$)" tests/platform/cases/*.test.mjs >/dev/null 2>&1; then ok "hooks/$h has a case"
    else bad "hooks/$h has no case in tests/platform/cases/"; fi
done

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
