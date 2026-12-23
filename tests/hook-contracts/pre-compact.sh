#!/usr/bin/env bash
# Contract test for hooks/pre-compact: the instructions it adds to the compaction
# summary, and the marker it leaves for the notice after compaction. Never blocks,
# silent on unanchored or malformed input.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOOK="$PLUGIN_ROOT/hooks/pre-compact"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
assert_contains() {
    if grep -q "$1" <<< "$2"; then ok "contains: $1"
    else bad "missing: $1 (in: $(printf '%s' "$2" | head -c 200))"; fi
}

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT
cd "$TMPDIR" || exit 1
git init -q .; git config user.email t@e.com; git config user.name t
printf '{ "project": "pc-fixture", "features": [] }\n' > feature_list.json
tr="$TMPDIR/tr.jsonl"; printf 'transcript-body\n' > "$tr"

mkev() { # $1 = trigger
    printf '{"session_id":"s-pc","transcript_path":"%s","cwd":"%s","hook_event_name":"PreCompact","trigger":"%s"}' "$tr" "$TMPDIR" "$1"
}
META="$TMPDIR/.harness-anchor/last-compact.meta"

lacks() { if grep -q "$1" <<< "$2"; then bad "contains: $1"; else ok "lacks: $1"; fi; }

echo "=== what it prints becomes part of the summary prompt -> plain text, no JSON ==="
o1=$(mkev auto | bash "$HOOK" 2>/dev/null || true)
assert_contains "This project tracks its work with harness-anchor" "$o1"
assert_contains "not yet in feature_list.json, progress.md, session-handoff.md or golden-rules.md" "$o1"
lacks "active feature" "$o1"          # there is none in this ledger
lacks "systemMessage" "$o1"
case "$o1" in "{"*) bad "starts like JSON, which Claude Code would parse instead" ;; *) ok "does not start like JSON" ;; esac

echo ""
echo "=== an active feature is named, cut to a length that leaves room for the rest ==="
long=$(printf 'n%.0s' $(seq 1 12000))
printf '{ "features": [ {"id":"f-1","name":"Pay by card %s","status":"in-progress","done_criteria":["x"]} ] }\n' "$long" > feature_list.json
o1b=$(mkev auto | bash "$HOOK" 2>/dev/null || true)
assert_contains "the active feature, f-1: Pay by card" "$o1b"
assert_contains "out of scope" "$o1b"
if [ "${#o1b}" -lt 1000 ]; then ok "${#o1b} characters, far below the 10,000 Claude Code takes"; else bad "${#o1b} characters"; fi
printf '{ "project": "pc-fixture", "features": [] }\n' > feature_list.json

echo ""
echo "=== the marker for the notice after compaction ==="
if [ -f "$META" ]; then
    ok "meta written"
    for k in ts epoch trigger tbytes branch dirty handoff_age_min; do
        grep -q "^${k}=" "$META" && ok "meta has $k" || bad "meta missing $k"
    done
    grep -q '^trigger=auto$' "$META" && ok "trigger recorded" || bad "trigger wrong: $(grep '^trigger=' "$META")"
    grep -q '^handoff_age_min=absent$' "$META" && ok "handoff absent recorded" || bad "handoff_age_min wrong"
else
    bad "meta not written"
fi

echo ""
echo "=== a second compaction overwrites the marker ==="
printf '# handoff\n' > session-handoff.md
mkev manual | bash "$HOOK" >/dev/null 2>&1 || true
grep -q '^trigger=manual$' "$META" && ok "meta overwritten (manual)" || bad "meta not overwritten"
grep -q '^handoff_age_min=0$' "$META" && ok "age 0 recorded" || bad "age wrong: $(grep '^handoff_age_min=' "$META")"

echo ""
echo "=== the age of the handoff is recorded ==="
touch -t 202601010000 session-handoff.md
mkev auto | bash "$HOOK" >/dev/null 2>&1 || true
age=$(sed -n 's/^handoff_age_min=//p' "$META")
if [ "${age:-0}" -gt 1000 ] 2>/dev/null; then ok "an old handoff: $age min"; else bad "an old handoff recorded as '$age' min"; fi

echo ""
echo "=== dirty counts the user's files, not the plugin's own ==="
# The marker this hook just wrote is untracked here, as in any project that does
# not ignore .harness-anchor/. It must not read as work the user left uncommitted.
mkdir -p svc other/.harness-anchor; cp feature_list.json svc/; echo x > app.py
git add feature_list.json session-handoff.md tr.jsonl app.py svc; git commit -qm init
mkev auto | bash "$HOOK" >/dev/null 2>&1 || true
grep -q '^dirty=0$' "$META" && ok "clean tree -> dirty=0" || bad "clean tree counted as $(grep '^dirty=' "$META")"
# In a repo with several projects, an edit outside this one is still the user's
# work, and another project's runtime files still are not.
echo y >> app.py; echo 1 > other/.harness-anchor/pulse-s2.tsv
printf '{"session_id":"s-pc","transcript_path":"","cwd":"%s/svc","trigger":"auto"}' "$TMPDIR" | bash "$HOOK" >/dev/null 2>&1 || true
SUBMETA="$TMPDIR/svc/.harness-anchor/last-compact.meta"
grep -q '^dirty=1$' "$SUBMETA" && ok "subdirectory project, one edit elsewhere -> dirty=1" || bad "subdirectory project counted $(grep '^dirty=' "$SUBMETA")"

echo ""
echo "=== unanchored cwd -> silent, no meta ==="
UN=$(mktemp -d)
o4=$(printf '{"session_id":"s-un","transcript_path":"","cwd":"%s","trigger":"auto"}' "$UN" | bash "$HOOK" 2>/dev/null || true)
if [ -z "$o4" ]; then ok "unanchored silent"; else bad "unanchored emitted"; fi
[ ! -e "$UN/.harness-anchor/last-compact.meta" ] && ok "no meta in unanchored dir" || bad "meta created in unanchored dir"
rm -rf "$UN"

echo ""
echo "=== malformed stdin -> exit 0, silent ==="
o5=$(printf '{oops' | bash "$HOOK" 2>/dev/null || true)
if [ -z "$o5" ]; then ok "malformed silent"; else bad "malformed emitted"; fi

echo ""
echo "==================================="
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
