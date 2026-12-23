#!/usr/bin/env bash
# Contract test for hooks/session-start: what the agent is told when a session starts, what
# it is not told, and how long that is at most.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh"
PYBIN=$(ha_python) || { echo "this test needs Python"; exit 1; }

NORMAL=1800     # a project in good order
MOST=2600       # whatever the project's files contain
UNUSED=200      # a project that does not use the plugin

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
P="$T/shop"; mkdir -p "$P/web"
commit() { git -C "$P" add -A; git -C "$P" -c user.name=t -c user.email=t@example.com commit -qm "$1" --allow-empty; }

# What was said in two conversations, the way Claude Code writes it down.
printf '{"type":"user","message":{"content":"hello"}}\n' > "$T/without.jsonl"
$PYBIN - "$PLUGIN_ROOT/hooks/rules.md" "$T/with.jsonl" <<'PY'
import json, sys
json.dump({"attachment": {"content": [open(sys.argv[1], encoding="utf-8").read()]}}, open(sys.argv[2], "w"))
PY

text=""
start() { # <source> [directory]: puts what the agent is told into $text
    local out
    out=$(printf '{"session_id":"s","transcript_path":"%s","cwd":"%s","hook_event_name":"SessionStart","source":"%s"}' "$T/with.jsonl" "${2:-$P}" "$1" |
        CLAUDE_PROJECT_DIR="${2:-$P}" bash "$PLUGIN_ROOT/hooks/session-start" 2>/dev/null)
    text=$(ha_json_field hookSpecificOutput.additionalContext <<< "$out")
    [ -z "$out" ] || printf '%s' "$out" | ha_json_valid || bad "$1: not valid JSON: $(head -c 200 <<< "$out")"
}
has()   { if [[ "$text" == *"$2"* ]]; then ok "$1"; else bad "$1: '$2' is missing in: $(head -c 900 <<< "$text")"; fi; }
hasnt() { if [[ "$text" == *"$2"* ]]; then bad "$1: '$2' should not be in: $(head -c 900 <<< "$text")"; else ok "$1"; fi; }
INSTALLED=$(sed -n 's/^INSTALLED=//p' "$PLUGIN_ROOT/scripts/measure-context.sh")
fits()  { # In UTF-16 units, because Claude Code counts like that, and with the path an installed plugin has.
    local n; n=$(printf '%s' "${text//"$PLUGIN_ROOT"/$INSTALLED}" | $PYBIN -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8").encode("utf-16-le")) // 2)')
    if [ "$n" -gt 0 ] && [ "$n" -le "$2" ]; then ok "$1: $n characters, at most $2"; else bad "$1: $n characters, at most $2"; fi
}
all_rules() {
    local line found=0 all=0
    while IFS= read -r line; do
        all=$((all+1)); [[ "$text" != *"$line"* ]] || found=$((found+1))
    done < <(grep -E '^[0-9]+\. ' "$PLUGIN_ROOT/hooks/rules.md")
    if [ "$all" -gt 0 ] && [ "$found" -eq "$all" ]; then ok "$1: all $all rules are there"; else bad "$1: $found of $all rules"; fi
}

echo "=== a project that does not use the plugin ==="
git -C "$P" init -q
echo x > "$P/a.txt"; commit start
start startup
fits "one line" "$UNUSED"
has   "it says how to begin"  "/harness-anchor:anchor"
hasnt "no state"              "<harness-anchor-state>"
hasnt "no rules"              "feature_list.json"
start resume; if [ -z "$text" ]; then ok "nothing again when it is resumed"; else bad "said again: $text"; fi

start startup; hasnt "and does not name a command the agent could not start as its own" "/harness-anchor:anchor sets it up"
echo "=== an anchored project in good order ==="
cat > "$P/feature_list.json" <<'JSON'
{ "project": "shop", "features": [
  { "id": "cart", "name": "Cart", "description": "d", "status": "pass", "done_criteria": ["c"] },
  { "id": "pay", "name": "Payment — 结算", "description": "d", "status": "in-progress", "done_criteria": ["c"] } ] }
JSON
printf '# Session handoff\n\n## Next action\n\nWire the renderer into the CLI.\n' > "$P/session-handoff.md"
printf '# Rules\n\n<!--\n### GR-N — an example\n-->\n\n### GR-1 — one\n\n### GR-2 — two\n' > "$P/golden-rules.md"
commit anchored
printf '<!-- generated-at-commit: %s -->\n# PROJECT TOC\n\n## Directory map\n\n- `web/` — 1 file\n\n## Files\n\n- `a.txt` — x\n- `feature_list.json` — y\n\n## Decisions\n- `z` — no file\n' "$(git -C "$P" rev-parse HEAD)" > "$P/PROJECT-TOC.md"
commit index
start startup
has   "the active feature, also outside ASCII" "pay: Payment — 结算"
has   "the next action, and how old it is"     "Wire the renderer into the CLI. (session-handoff.md, 1 commit behind)"
has   "the index, as one fact"                 "PROJECT-TOC.md, 2 files, up to date"
hasnt "and not its content"                    "a.txt"
has   "the number of golden rules"             "2, in golden-rules.md"
hasnt "nothing about files in good order"      "State files:"
hasnt "nothing about C/C++"                    "C/C++"
hasnt "nothing about a compaction"             "ompacted"
version=$(sed -nE 's/.*"version": "([0-9.]+)".*/\1/p' "$PLUGIN_ROOT/.claude-plugin/plugin.json")
has   "the version, to be able to ask for it"  "harness-anchor v$version"
all_rules "at the start"
has   "how evidence is entered, ready to be run" "node \"$PLUGIN_ROOT/scripts/evidence.mjs\" run --criterion 1 -- "
# The same PATH without the folders that have Node, and with links to what else is in them.
mkdir "$T/tools"; nodeless="$T/tools"; IFS=: read -ra folders <<< "$PATH"
for d in "${folders[@]}"; do [ -e "$d/node" ] || [ -e "$d/node.exe" ] || nodeless="$nodeless:$d"; done
for tool in bash git python3; do (PATH="$nodeless"; command -v "$tool") >/dev/null 2>&1 || ln -s "$(command -v "$tool")" "$T/tools/$tool"; done
if (PATH="$nodeless"; [ "$(python3 -c 'print(1)')" = 1 ] && git --version && ! command -v node) >/dev/null 2>&1; then
    keep=$PATH; PATH="$nodeless"; start startup; PATH=$keep
    hasnt "without Node, no command that cannot run" "evidence.mjs"; all_rules "without Node"
    start startup
fi
fits "in good order" "$NORMAL"

echo "=== later in its life ==="
echo y >> "$P/a.txt"; commit work
start resume
has   "resumed: the state of now"       "2 commits behind"
has   "resumed: which one counts"       "replaces the state given earlier"
hasnt "resumed: the rules are still there, so not again" "done_criteria"
has   "the index is behind"             "PROJECT-TOC.md, 2 files, 1 changed since"
start fork;  hasnt "forked: no rules either" "done_criteria"
start clear; all_rules "after /clear"
start compact
has   "compacted: what to trust"        "Just compacted:"
all_rules "after a compaction"
start startup "$P/web"
has   "started in a subfolder: the state is found, and where it is" "Project root:    $(cd "$P" && pwd)"
has   "started in a subfolder: the feature"                         "pay: Payment"

echo "=== what is not there is not mentioned ==="
rm "$P/PROJECT-TOC.md" "$P/session-handoff.md" "$P/golden-rules.md"
printf '{ "project": "shop", "features": [] }' > "$P/feature_list.json"
start startup
has   "no feature is active" "Active feature:  none"
for field in "Next action:" "File index:" "Golden rules:"; do hasnt "no line without a fact" "$field"; done
cp "$PLUGIN_ROOT/templates/golden-rules.md.tpl" "$P/golden-rules.md"; cp "$PLUGIN_ROOT/templates/session-handoff.md.tpl" "$P/session-handoff.md"
start startup
hasnt "the example in our template is no rule" "Golden rules:"
has   "a handoff nobody filled in names no next action" "Next action:     not named (session-handoff.md"

echo "=== state files that have grown too long ==="
head -c 65536 /dev/zero | tr '\0' x > "$P/progress.md"; start startup; hasnt "exactly at the limit" "State files:"
echo x >> "$P/progress.md"; head -c 9000 /dev/zero | tr '\0' x > "$P/AGENTS.md"; start startup
has "beyond it, named on one line" "State files:     too long: progress.md, AGENTS.md"

echo "=== a C/C++ project ==="
printf 'cmake_minimum_required(VERSION 3.20)\nproject(x CXX)\n' > "$P/CMakeLists.txt"
start startup; has "without the clang files" "/harness-anchor:cpp-init"
touch "$P/.clang-tidy"; start startup; hasnt "with one of them" "/harness-anchor:cpp-init"; rm "$P/.clang-tidy"
mkdir -p "$P/native/src"; mv "$P/CMakeLists.txt" "$P/native/"; echo 'int main() {}' > "$P/native/src/main.cpp"
start startup; hasnt "nor if the C++ part is a folder of its own, where the files may well be" "/harness-anchor:cpp-init"; rm -r "$P/native"
mkdir -p "$P/vendor/sys/unix/cgo"; echo 'all:' > "$P/Makefile"; echo 'int x;' > "$P/vendor/sys/unix/cgo/x.c"; git -C "$P" add -A
start startup; hasnt "nor in a project of another language with a Makefile and a C file somewhere" "/harness-anchor:cpp-init"; git -C "$P" rm -rqf vendor Makefile

echo "=== whatever the files contain, the rules arrive ==="
long=$(printf '🧪%.0s' $(seq 1 6000))   # two units each, so nothing takes more room
printf '{ "project": "shop", "features": [ { "id": "f", "name": "%s", "description": "d", "status": "in-progress", "done_criteria": ["c"] } ] }' "$long" > "$P/feature_list.json"
printf '## Next action\n\n%s\n' "$long" > "$P/session-handoff.md"
printf '### GR-1 — %s\n' "$long" > "$P/golden-rules.md"
head -c 40000 /dev/zero | tr '\0' ' ' >> "$P/feature_list.json"
commit long; printf '<!-- generated-at-commit: %s -->\n## Files\n' "$(git -C "$P" rev-parse HEAD)" > "$P/PROJECT-TOC.md"
seq 1 5000 | sed 's|.*|- `src/file&.js` — a file|' >> "$P/PROJECT-TOC.md"
start compact; all_rules "with everything too long"; fits "with everything too long" "$MOST"

echo "=== a ledger that is broken ==="
for broken in '{ "features": [ { "id": "a", } ] }' '<<<<<<< HEAD' '{ "features": { "a": 1 } }'; do
    printf '%s' "$broken" > "$P/feature_list.json"; start startup
    has   "it says what is wrong: $broken" "Active feature:  unknown, because feature_list.json is not valid JSON"
    hasnt "and does not blame Python"      "Python"
done

echo "=== set up while the session was running, and resumed ==="
printf '{ "features": [] }' > "$P/feature_list.json"
resumed() { # <transcript>
    text=$(printf '{"source":"resume","transcript_path":"%s"}' "$1" | CLAUDE_PROJECT_DIR="$P" bash "$PLUGIN_ROOT/hooks/session-start" 2>/dev/null | ha_json_field hookSpecificOutput.additionalContext)
}
resumed "$T/without.jsonl"; all_rules "a conversation that has not had them"
resumed "$T/with.jsonl";    has "one that has gets the state" "Active feature:"; hasnt "and not the rules again" "done_criteria"
resumed "$T/none.jsonl";    hasnt "nor does one without a transcript, like a forked one" "done_criteria"

echo "=== without Python, and without Node too ==="
S="$T/shim"; mkdir "$S"
printf '{ "project": "shop", "features": [ { "id": "pay", "name": "Payment", "description": "d", "status": "in-progress", "done_criteria": ["c"] } ] }' > "$P/feature_list.json"
for e in python3 python py; do printf '#!/bin/sh\nexit 127\n' > "$S/$e"; chmod +x "$S/$e"; done
if command -v node >/dev/null 2>&1; then PATH="$S:$PATH" HA_JSON_ENGINE='' start startup; has "Node will do" "pay: Payment"; fi
printf '#!/bin/sh\nexit 127\n' > "$S/node"; chmod +x "$S/node"
out=$(printf '{"source":"startup"}' | PATH="$S:$PATH" HA_JSON_ENGINE='' CLAUDE_PROJECT_DIR="$P" bash "$PLUGIN_ROOT/hooks/session-start" 2>/dev/null)
text=$(ha_json_field hookSpecificOutput.additionalContext <<< "$out")
has "without either, it says what it cannot tell" "Active feature:  unknown, because reading feature_list.json takes Python or Node"
has "and still knows its version" "harness-anchor v$version"
all_rules "without either"

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
