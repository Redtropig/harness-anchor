#!/usr/bin/env bash
# Contract test for the SessionStart meta-skill slimming (v0.10.0; os-region + Platform line v0.14.0).
#
# The injected body must be the SLIMMED form of using-harness-anchor/SKILL.md:
# no YAML frontmatter, no cpp-only marker text ever, cpp-only regions present
# exactly when cpp-detect says the project is C/C++ — and the un-skipped
# remainder must be intact (anchor sections survive), within the cap.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# additionalContext extraction via the shared engine chain (python3→python→py→node). (v0.13.0)
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh" 2>/dev/null || true
# The limit is Claude Code's, not ours: a longer additionalContext reaches the model
# only as a short preview (https://code.claude.com/docs/en/hooks#json-output).
LIMIT=10000
PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

decode_ctx() {
    printf '%s' "$1" | ha_json_field hookSpecificOutput.additionalContext
}
run_hook() {
    # $2 (optional): pre-set HA_OS — exercises the v0.14.0 override semantics
    # (portable.sh respects a caller-set HA_OS; PATH shield stays uname-keyed).
    if [ -n "${2:-}" ]; then
        HA_OS="$2" CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT" CLAUDE_PROJECT_DIR="$1" bash "$PLUGIN_ROOT/hooks/session-start" 2>/dev/null || true
    else
        CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT" CLAUDE_PROJECT_DIR="$1" bash "$PLUGIN_ROOT/hooks/session-start" 2>/dev/null || true
    fi
}

G=""; C=""
trap 'rm -rf "$G" "$C"' EXIT

echo "=== generic project -> cpp-only regions + frontmatter NOT injected ==="
G=$(mktemp -d)
git -C "$G" init -q
printf 'x\n' > "$G/README.md"
ctx=$(decode_ctx "$(run_hook "$G")")
[ -n "$ctx" ] && ok "hook produced context" || bad "no context"
if grep -q 'cpp-build-systems' <<< "$ctx"; then bad "cpp sibling lines injected in generic"; else ok "no cpp sibling lines"; fi
if grep -q 'harness-anchor:cpp-init' <<< "$ctx"; then bad "/cpp-init line injected in generic"; else ok "no /cpp-init line"; fi
if grep -q 'harness-anchor:sanitize' <<< "$ctx"; then bad "/sanitize line injected in generic"; else ok "no /sanitize line"; fi
if grep -q 'name: using-harness-anchor' <<< "$ctx"; then bad "frontmatter injected"; else ok "frontmatter stripped"; fi
if grep -q 'cpp-only' <<< "$ctx"; then bad "marker text leaked"; else ok "no marker text"; fi
# Skip-leak guard: content AFTER each cpp-only region must survive the filter.
grep -q '## Hard Rules' <<< "$ctx" && ok "Hard Rules section present" || bad "Hard Rules missing (skip leak?)"
grep -q '/harness-anchor:session-end' <<< "$ctx" && ok "commands after cpp regions present" || bad "post-region command lines missing (skip leak?)"
len=${#ctx}
if [ "$len" -le "$LIMIT" ]; then ok "context ${len} <= $LIMIT"; else bad "context ${len} > $LIMIT"; fi

echo ""
echo "=== cpp project -> cpp-only regions ARE injected, markers still absent ==="
C=$(mktemp -d)
git -C "$C" init -q
printf 'cmake_minimum_required(VERSION 3.16)\nproject(s CXX)\n' > "$C/CMakeLists.txt"
printf 'int main(){return 0;}\n' > "$C/main.cpp"
ctx=$(decode_ctx "$(run_hook "$C")")
grep -q 'Project type:     cpp' <<< "$ctx" && ok "fixture detected as cpp" || bad "fixture NOT detected as cpp — cpp assertions below are vacuous"
grep -q 'cpp-build-systems' <<< "$ctx" && ok "cpp sibling lines injected" || bad "cpp sibling lines missing"
grep -q 'harness-anchor:cpp-init' <<< "$ctx" && ok "/cpp-init line injected" || bad "/cpp-init line missing"
grep -q 'harness-anchor:sanitize' <<< "$ctx" && ok "/sanitize line injected" || bad "/sanitize line missing"
if grep -q 'cpp-only' <<< "$ctx"; then bad "marker text leaked (cpp mode)"; else ok "no marker text (cpp mode)"; fi
len=${#ctx}
if [ "$len" -le "$LIMIT" ]; then ok "context ${len} <= $LIMIT"; else bad "context ${len} > $LIMIT"; fi

echo ""
echo "=== os-region: HA_OS=windows -> os-windows region + Platform line injected ==="
ctx=$(decode_ctx "$(run_hook "$G" windows)")
grep -q 'Windows session (Git-Bash)' <<< "$ctx" && ok "os-windows region injected" || bad "os-windows region missing under HA_OS=windows"
grep -q 'Platform:         windows (Git-Bash)' <<< "$ctx" && ok "banner Platform line (windows)" || bad "banner Platform line missing/wrong (windows)"
if grep -q '<!-- os-' <<< "$ctx"; then bad "os marker text leaked"; else ok "no os marker text"; fi
grep -q '## Priority Order' <<< "$ctx" && ok "content after os region survives" || bad "post-os-region content missing (skip leak?)"

echo ""
echo "=== os-region: HA_OS=linux -> os-windows region dropped, Platform line = linux ==="
ctx=$(decode_ctx "$(run_hook "$G" linux)")
if grep -q 'Windows session (Git-Bash)' <<< "$ctx"; then bad "os-windows region injected under HA_OS=linux"; else ok "os-windows region dropped"; fi
grep -q 'Platform:         linux' <<< "$ctx" && ok "banner Platform line (linux)" || bad "banner Platform line missing (linux)"

echo ""
echo "=== cpp project + HA_OS=windows -> cpp-only AND os-windows both injected ==="
ctx=$(decode_ctx "$(run_hook "$C" windows)")
grep -q 'cpp-build-systems' <<< "$ctx" && ok "cpp regions present (combined)" || bad "cpp regions missing (combined)"
grep -q 'Windows session (Git-Bash)' <<< "$ctx" && ok "os-windows region present (combined)" || bad "os-windows region missing (combined)"

echo ""
echo "==================================="
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
