#!/usr/bin/env bash
# Contract test for hooks/pre-compact: the instructions it adds to the compaction summary.
# It writes nothing into the project, and is silent on unanchored or malformed input.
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
echo "=== from a subfolder; and nothing is left behind ==="
mkdir -p src/deep
o3=$(printf '{"session_id":"s","cwd":"%s/src/deep","trigger":"manual"}' "$TMPDIR" | bash "$HOOK" 2>/dev/null || true)
assert_contains "This project tracks its work" "$o3"
if [ -e .harness-anchor ]; then bad "it wrote $(ls .harness-anchor)"; else ok "no file written"; fi

echo ""
echo "=== unanchored cwd -> silent ==="
UN=$(mktemp -d)
o4=$(printf '{"session_id":"s-un","transcript_path":"","cwd":"%s","trigger":"auto"}' "$UN" | bash "$HOOK" 2>/dev/null || true)
if [ -z "$o4" ]; then ok "unanchored silent"; else bad "unanchored emitted"; fi
rm -rf "$UN"

echo ""
echo "=== malformed stdin -> exit 0, silent ==="
o5=$(printf '{oops' | bash "$HOOK" 2>/dev/null || true)
if [ -z "$o5" ]; then ok "malformed silent"; else bad "malformed emitted"; fi

echo ""
echo "==================================="
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
