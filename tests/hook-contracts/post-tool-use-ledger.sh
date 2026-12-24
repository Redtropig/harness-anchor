#!/usr/bin/env bash
# Contract test for hooks/post-tool-use: what it says right after feature_list.json was
# edited, and about a file outside the paths that the active feature has declared. It speaks
# about what this edit has done, once, and not about what was there before.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh"
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
has() { if [[ "$out" == *"$2"* ]]; then ok "$1"; else bad "$1: no '$2' in: $(head -c 600 <<< "$out")"; fi; }
silent() { if [ -z "$out" ]; then ok "silent: $1"; else bad "should be silent: $1 — $(head -c 400 <<< "$out")"; fi; }

P=$(mktemp -d); P=$(cd "$P" && pwd -P); trap 'rm -rf "$P"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
mkdir -p "$P/src/pay" "$P/src/cart" "$P/tests" "$P/docs"
git init -q "$P"; echo '.harness-anchor/' > "$P/.gitignore"; echo one > "$P/src/pay/card.py"; echo log > "$P/build.txt"
evidence() { node "$PLUGIN_ROOT/scripts/evidence.mjs" "$@" > /dev/null 2>&1; }
feature() { # <id> <status> <evidence> [<more>]
    printf '{ "id": "%s", "name": "N", "description": "d", "status": "%s", "done_criteria": ["It parses", "It prints"], "evidence": %s%s }' "$1" "$2" "$3" "${4:+, $4}"
}
ledger() { local IFS=,; printf '{ "project": "shop", "features": [ %s ] }\n' "$*"; }
old=$(feature old pass null)          # from a time when nobody asked
ledger "$old" "$(feature pay in-progress null)" > "$P/feature_list.json"
git -C "$P" add -A; git -C "$P" commit -qm start

# What Claude Code sends after an edit: the file as it is now, and what was there before.
SESSION=one
says() { # <file> [<what was in it>, if Claude Code tells] → sets out
    local before=""; [ $# -lt 2 ] || before=",\"originalFile\":\"$(printf '%s' "$2" | ha_json_escape)\""
    out=$(printf '{"session_id":"%s",%s"cwd":"%s","tool_name":"Edit","tool_input":{"file_path":"%s/%s"},"tool_response":{"filePath":"%s/%s"%s}}' \
        "$SESSION" "${AGENT:+\"agent_id\":\"$AGENT\",}" "$P" "$P" "$1" "$P" "$1" "$before" | bash "$PLUGIN_ROOT/hooks/post-tool-use" 2>/dev/null)
    [ -z "$out" ] || printf '%s' "$out" | ha_json_valid || bad "not valid JSON: $(head -c 200 <<< "$out")"
}
edits() { # <the new ledger> → sets out
    local before; before=$(cat "$P/feature_list.json"); printf '%s\n' "$1" > "$P/feature_list.json"; says feature_list.json "$before"
}

echo "=== an edit of the ledger ==="
edits "$(ledger "$old" "$(feature pay in-progress null)" "$(feature reports planned null)")"; silent "a new feature, next to an old pass without evidence"
edits "$(ledger "$old" "$(feature pay in-progress null '"note": "x"')")"; silent "a change to the active one"
edits "$(ledger "$old" "$(feature pay pass null)")"; has "marked pass, with nothing to show" "'pay' is marked pass"
has "what to do about it" "evidence.mjs\\\" run --feature"
if [[ "$out" == *"'old'"* ]]; then bad "it goes on about the old one: $out"; else ok "the old one is not mentioned"; fi
ledger "$old" "$(feature pay in-progress null)" > "$P/feature_list.json"
edits "$(ledger "$old" "$(feature pay pass '{ "timestamp": "t", "commit": "x", "artifacts": [], "notes": "unit tests fail, see log" }')")"; has "or with a note that somebody has written" "'pay' is marked pass"
edits "$(ledger "$old" "$(feature pay "done" null)")"; has "a status that does not exist" "Unknown status: 'pay' (done)"
before=$(cat "$P/feature_list.json"); printf '{ "features": [ ' > "$P/feature_list.json"; says feature_list.json "$before"
has "an edit that breaks the file" "not valid JSON"

# A validator that has crashed has not said that everything is in order.
mkdir "$P/bin"; printf '#!/bin/sh\necho "SyntaxError" >&2; exit 1\n' > "$P/bin/node"; chmod +x "$P/bin/node"
before=$(cat "$P/feature_list.json"); ledger "$(feature pay planned null)" "$(feature pay in-progress null)" > "$P/feature_list.json"
real_path=$PATH; PATH="$P/bin:$PATH"; says feature_list.json "$before"; PATH=$real_path; rm -r "${P:?}/bin"
if command -v python3 >/dev/null 2>&1; then has "a Node that cannot run the validator: the ids are looked at without it" "more than one feature with the id 'pay'"
else echo "  SKIP a Node that cannot run the validator: python3 not found"; fi

echo "=== a pass, and the code it was checked with ==="
ledger "$old" "$(feature pay in-progress null)" > "$P/feature_list.json"
(cd "$P" && evidence run --criterion 1 --criterion 2 -- true)
now=$(cat "$P/feature_list.json"); passed=${now/\"status\": \"in-progress\"/\"status\": \"pass\"}
edits "$passed"; silent "every criterion checked, with this code"
printf '%s\n' "$now" > "$P/feature_list.json"; echo two > "$P/src/pay/card.py"
edits "$passed"; has "checked before the last change" "src/pay/card.py has changed since \`true\` ran"
edits "${passed/\"id\": \"pay\"/\"id\": \"pay\", \"note\": \"x\"}"; silent "the same feature later: its code may go on changing"
printf '%s\n' "$now" > "$P/feature_list.json"; printf '%s\n' "$passed" > "$P/feature_list.json"; says feature_list.json
silent "if Claude Code does not tell what was there before, old and new cannot be told apart"
ledger "$(feature pay planned null)" "$(feature pay in-progress null)" > "$P/feature_list.json"; says feature_list.json
has "but two features with one id are wrong in any case" "'pay'"; printf '%s\n' "$passed" > "$P/feature_list.json"
log=$(sed -n 's/.*"log": "\([^"]*\)".*/\1/p' "$P/feature_list.json" | head -1)
says "$log" "x"; has "a log that is written by hand is evidence as well" "is evidence for 'pay'"

echo "=== the paths of a feature ==="
scope='"scope_paths": ["src/pay/**", "config/pay.json"]'
ledger "$(feature pay in-progress null "$scope")" > "$P/feature_list.json"
for f in src/pay/card.py src/pay/deep/new.py config/pay.json; do says "$f" x; silent "$f, which is in them"; done
for f in tests/helpers.py e2e/login.ts docs/conf.py tests/test_cart.py src/cart/test_cart.py src/cart/tests.py src/cart/conftest.py src/cart/cart.test.js src/cart/cart_test.go src/cart/CartTest.java init.sh feature_list.schema.json docs/cart.md README.md progress.md feature_list.json .gitignore; do
    says "$f" "$(cat "$P/$f" 2>/dev/null || true)"; silent "$f: tests, documents and notes belong to any feature"
done
says src/cart/cart.py x; has "a file outside" "src/cart/cart.py"; has "whose feature that is" "'pay'"; has "and its paths" "src/pay/**"
says src/cart/cart.py x; silent "the same file again"
says src/cart/total.py x; has "another one" "src/cart/total.py"
says src/latest.py x; has "a name that only ends like that of a test" "src/latest.py"
AGENT=sub; says src/told.py x; has "a subagent is told" "src/told.py is outside"; AGENT=""; says src/told.py x; has "and so is the agent that has the rules, when it edits the same file" "src/told.py is outside"; says src/told.py x; silent "but each only once"
touch -t 202001010000 "$P/.harness-anchor/scope-long-ago"; says src/first.py x; if [ ! -e "$P/.harness-anchor/scope-long-ago" ]; then ok "the notes of old sessions are removed"; else bad "scope-long-ago is still there"; fi
SESSION=two; says src/cart/cart.py x; has "a new session is told again" "src/cart/cart.py"
if chmod a-w "$P/.harness-anchor" && ! touch "$P/.harness-anchor/x" 2>/dev/null; then
    SESSION=unwritable; says src/cart/cart.py x; silent "where no note of it can be kept, because it would come again after every edit"
else echo "  SKIP where no note of it can be kept: whoever runs this can write anywhere"; fi
chmod u+w "$P/.harness-anchor"; rm -f "$P/.harness-anchor/x"
ledger "$(feature pay in-progress null "$scope")" "$(feature cart in-progress null '"scope_paths": ["src/cart"]')" > "$P/feature_list.json"
SESSION=three; says src/cart/cart.py x; silent "two active features, and it is in one of them"
says src/main.py x; has "or in neither" "'pay', 'cart'"
ledger "$(feature pay in-progress null "$scope")" "$(feature cart in-progress null)" > "$P/feature_list.json"
says src/other.py x; silent "one of them has not declared any"
ledger "$(feature pay pass null "$scope")" "$(feature cart in-progress null '"scope_paths": []')" > "$P/feature_list.json"
says src/other.py x; silent "nor has the only one that is active"

echo "=== a hundred features at once ==="
many() { local i=0 all=(); for i in $(seq 1 100); do all+=("$(feature "feature-number-$i" "$1" null)"); done; ledger "${all[@]}"; }
many planned > "$P/feature_list.json"; edits "$(many pass)"
if [ "${#out}" -lt 5000 ]; then ok "the message has a limit: ${#out} characters"; else bad "${#out} characters. Above 10,000 the agent gets the beginning only"; fi
has "it says how many there are" "90 more"; has "and what to do comes through" "evidence.mjs"

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
