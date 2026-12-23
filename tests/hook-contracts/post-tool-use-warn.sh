#!/usr/bin/env bash
# Contract test for hooks/post-tool-use: what it says about the ledger and about evidence,
# and that it is silent about ordinary work.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

P=$(mktemp -d); trap 'rm -rf "$P"' EXIT
mkdir -p "$P/src" "$P/docs"
git -C "$P" init -q
ledger() { # <id of the second feature>
    cat > "$P/feature_list.json" <<JSON
{ "project": "shop", "features": [
  { "id": "cart", "name": "Cart", "description": "d", "status": "pass", "done_criteria": ["c"],
    "evidence": { "timestamp": "2026-01-01T00:00:00Z", "commit": "abc1234", "artifacts": ["docs/cart.md:12-40", "test.log"] } },
  { "id": "$1", "name": "Checkout", "description": "d", "status": "in-progress", "done_criteria": ["c"] }
] }
JSON
}
ledger checkout
git -C "$P" add -A; git -C "$P" -c user.name=t -c user.email=t@example.com commit -qm start

says() { # <tool> <path in the project>
    printf '{"session_id":"s","cwd":"%s","tool_name":"%s","tool_input":{"file_path":"%s/%s"},"tool_response":{}}' "$P" "$1" "$P" "$2" \
        | bash "$PLUGIN_ROOT/hooks/post-tool-use" 2>/dev/null
}
silent() { # <label> <tool> <path>
    local out; out=$(says "$2" "$3")
    if [ -z "$out" ]; then ok "silent: $1"; else bad "should be silent: $1 — got $(head -c 200 <<< "$out")"; fi
}
expect() { # <label> <tool> <path> <text>...
    local out label="$1" missing="" t; out=$(says "$2" "$3"); shift 3
    printf '%s' "$out" | ha_json_valid
    case $? in 1) missing=" valid-JSON" ;; esac
    for t in '"hookEventName": "PostToolUse"' "$@"; do grep -qF "$t" <<< "$out" || missing="$missing '$t'"; done
    if [ -z "$missing" ]; then ok "$label"; else bad "$label: missing$missing in: $(head -c 300 <<< "$out")"; fi
}

echo "=== ordinary work: nothing to say ==="
echo x > "$P/src/pay.py"; silent "a new module while a feature is open" Write src/pay.py
echo y > "$P/src/pay.py"; silent "a change to a source file after another feature has passed" Edit src/pay.py
echo z > "$P/docs/cart.md.bak"; silent "a file whose name only resembles a piece of evidence" Write docs/cart.md.bak
silent "a ledger in good order" Edit feature_list.json
{ says Edit src/pay.py; says Edit src/pay.py; says Edit src/pay.py; says Edit src/pay.py; } > "$P/out"
if [ -s "$P/out" ]; then bad "the same edit four times is no business of this hook: $(head -c 200 "$P/out")"; else ok "silent: the same edit, several times"; fi
if [ -e "$P/.harness-anchor" ]; then bad "it leaves files behind: $(ls "$P/.harness-anchor")"; else ok "it writes nothing into the project"; fi

echo "=== something is wrong with the file ==="
expect "a file that is evidence for a passed feature" Edit docs/cart.md "docs/cart.md" "'cart'" "evidence"
ledger cart
expect "two features with one id" Write feature_list.json "'cart'" "id"
printf '{ "project": "shop", "features": [' > "$P/feature_list.json"
if command -v node >/dev/null 2>&1; then expect "a ledger that does not parse" Write feature_list.json "not valid JSON"
else echo "  SKIP a ledger that does not parse: node not found"; fi

# One entry in a bad shape is no reason to keep quiet about the others.
odd_shapes() { # <prefix of the labels>
    local broken="" path="" full=""
    for broken in '"see the log"' '["docs/b.md"]' '{ "artifacts": "docs/b.md" }' '{ "artifacts": [7, null] }'; do
        cat > "$P/feature_list.json" <<JSON
{ "features": [ "a note", { "id": "odd", "status": "pass", "evidence": $broken },
  { "id": "cart", "status": "pass", "evidence": { "artifacts": ["docs/cart.md"] } }, { "id": "cart", "status": "planned" } ] }
JSON
        expect "$1an entry with the evidence $broken: the ids are looked at"      Write feature_list.json "'cart'" " id"
        expect "$1an entry with the evidence $broken: so is the others' evidence" Edit docs/cart.md "'cart'" "evidence"
    done
    # On Windows a full path is written C:/..., and that is how Python and Node see the project.
    full="$P"; ! command -v cygpath >/dev/null 2>&1 || full=$(cygpath -m "$P")
    for path in './docs/cart.md' "$full/docs/cart.md:3" 'docs//cart.md' 'docs\\cart.md'; do
        printf '{ "features": [ { "id": "cart", "status": "pass", "evidence": { "artifacts": ["%s"] } } ] }' "$path" > "$P/feature_list.json"
        expect "$1evidence written as ${path/#"$full"/<project>}" Edit docs/cart.md "'cart'" "evidence"
    done
    printf '{ "features": [ { "id": "cart", "status": "pass", "evidence": { "artifacts": "docs/cart.md" } } ] }' > "$P/feature_list.json"
    expect "$1a single file instead of a list" Edit docs/cart.md "'cart'" "evidence"
}
odd_shapes ""

echo "=== with Node instead of Python, and with neither ==="
SHIM=$(mktemp -d); trap 'rm -rf "$P" "$SHIM"' EXIT
for t in python3 python py; do printf '#!/bin/sh\nexit 127\n' > "$SHIM/$t"; chmod +x "$SHIM/$t"; done
ledger cart
if command -v node >/dev/null 2>&1; then
    PATH="$SHIM:$PATH" expect "node: two features with one id" Write feature_list.json "'cart'" "id"
    ledger checkout
    PATH="$SHIM:$PATH" expect "node: a file that is evidence" Edit docs/cart.md "'cart'" "evidence"
    PATH="$SHIM:$PATH" silent "node: a file whose name only resembles one" Write docs/cart.md.bak
    PATH="$SHIM:$PATH" odd_shapes "node: "
    ledger checkout
else echo "  SKIP Node instead of Python: node not found"; fi
printf '#!/bin/sh\nexit 127\n' > "$SHIM/node"; chmod +x "$SHIM/node"
PATH="$SHIM:$PATH" silent "no engine: the checks are skipped" Write feature_list.json

echo "=== outside an anchored project ==="
rm "$P/feature_list.json"; silent "no ledger, nothing to say" Edit src/pay.py

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
