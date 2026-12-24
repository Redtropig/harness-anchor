#!/usr/bin/env bash
# Contract test for hooks/post-tool-use-failure: the third identical failure with no
# change to the code in between is pointed out once, and everything else stays silent.
# The payloads have the shape Claude Code sends (tests/platform/cases/tool-failure.test.mjs
# checks that against a real session).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOOK="$PLUGIN_ROOT/hooks/post-tool-use-failure"
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh" 2>/dev/null || true
# Without a JSON engine the description of a command counts too, so less is recognised.
ha_json_engine_init; [ "$HA_JSON_ENGINE" != "none" ] || { echo "SKIP: needs python or node"; exit 0; }

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
silent() { if [ -z "$2" ]; then ok "$1"; else bad "$1, but got: $(printf '%s' "$2" | head -c 200)"; fi; }
says()   { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1: no '$2' in: $(printf '%s' "$3" | head -c 200)" ;; esac; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
new_project() { # $1 = name. Does not ignore .harness-anchor/, so the hook's own files are visible to git.
    mkdir -p "$T/$1/src"
    ( cd "$T/$1" && git init -q && printf '{ "project": "p", "features": [] }\n' > feature_list.json \
        && echo 'int a;' > src/a.c && git add -A && git -c user.name=t -c user.email=t@e.com commit -qm init )
}
# fail_call <directory below $T> <session> <tool> <tool_input JSON> [is_interrupt] [extra envelope JSON]
fail_call() {
    printf '{"session_id":"%s","transcript_path":"/t/%s.jsonl","cwd":"%s","prompt_id":"p","permission_mode":"default",%s"effort":{"level":"medium"},"model":"m","context_window":{"context_window_size":1000000},"hook_event_name":"PostToolUseFailure","tool_name":"%s","tool_input":%s,"tool_use_id":"toolu_%s","error":"Exit code 1\\nboom \\"x\\"","is_interrupt":%s,"duration_ms":%s}' \
        "$2" "$2" "$T/$1" "${6:-}" "$3" "$4" "$RANDOM" "${5:-false}" "$RANDOM" | bash "$HOOK" 2>/dev/null
}
cmd() { printf '{"command":"%s","description":"%s"}' "$1" "${2:-Run it}"; }

echo "=== the same command, three times ==="
new_project a
silent "1st failure" "$(fail_call a s1 Bash "$(cmd 'npm test')")"
silent "2nd failure, described differently" "$(fail_call a s1 Bash "$(cmd 'npm test' 'Try again')")"
out=$(fail_call a s1 Bash "$(cmd 'npm test' 'Once more')")
says "3rd failure names the tool" "This Bash call has failed 3 times with the same input" "$out"
says "and says what it compared" "the files git can see were in the same state each time" "$out"
says "answers for its own event" '"hookEventName": "PostToolUseFailure"' "$out"
printf '%s' "$out" | ha_json_valid; case $? in 0) ok "valid JSON" ;; 2) echo "  SKIP valid JSON (no engine)" ;; *) bad "invalid JSON" ;; esac
silent "4th failure" "$(fail_call a s1 Bash "$(cmd 'npm test')")"

echo "=== other failures in between do not hide the pattern ==="
fail_call a s2 Bash "$(cmd 'npm test')" >/dev/null; fail_call a s2 Bash "$(cmd 'ls x')" >/dev/null
fail_call a s2 Bash "$(cmd 'npm test')" >/dev/null; fail_call a s2 Bash "$(cmd 'ls y')" >/dev/null
says "still the 3rd time" "has failed 3 times" "$(fail_call a s2 Bash "$(cmd 'npm test')")"

echo "=== a worktree that Claude Code has made inside the project is no obstacle ==="
new_project wt; git -C "$T/wt" worktree add -q .claude/worktrees/fix -b fix
for i in 1 2; do fail_call wt s1 Bash "$(cmd 'make')" > /dev/null; done
says "the 3rd failure is pointed out" "has failed 3 times" "$(fail_call wt s1 Bash "$(cmd 'make')")"
touch -t 202001010000 "$T/wt/.harness-anchor/fail-long-ago.tsv"; fail_call wt s2 Bash "$(cmd 'make')" > /dev/null
if [ ! -e "$T/wt/.harness-anchor/fail-long-ago.tsv" ]; then ok "the notes of old sessions are removed"; else bad "fail-long-ago.tsv is still there"; fi

echo "=== a change to the code starts the count again ==="
# Which changes count is ha_code_state's business: tests/unit/portable-lib.sh.
for i in 1 2 3; do
    out=$(fail_call a s3 Bash "$(cmd 'make')"); silent "edited between tries, failure $i" "$out"
    echo "int a = $i;" > "$T/a/src/a.c"
done
new_project b
for i in 1 2 3 4 5; do   # try, change, try, take it back, try: never three in a row
    out=$(fail_call b s3 Bash "$(cmd 'make')"); silent "changed and taken back, failure $i" "$out"
    if [ $((i % 2)) -eq 1 ]; then echo "int fix = $i;" > "$T/b/src/a.c"; else git -C "$T/b" checkout -q -- src/a.c; fi
done

echo "=== what makes two calls the same ==="
mkdir -p "$T/b/p1" "$T/b/p2" "$T/b/p3"
for d in p1 p2 p3; do out=$(fail_call "b/$d" s4 Bash "$(cmd 'npm test')"); done
silent "the same command in three directories" "$out"
for i in 1000 2000 3000; do out=$(fail_call b s4 Bash "{\"command\":\"make all\",\"timeout\":$i}"); done
silent "with three different timeouts" "$out"
for i in a b c; do out=$(fail_call b s4 mcp__edit__run "{\"command\":\"view\",\"path\":\"$i\"}"); done
silent "another tool that has a command, for three files" "$out"
for i in one two three; do out=$(fail_call b s4 mcp__tracker__create "{\"title\":\"t\",\"description\":\"$i\"}"); done
silent "another tool, whose description is its content" "$out"

echo "=== a long command is compared to its end ==="
long=$(printf 'x%.0s' $(seq 1 5000))
for i in 1 2 3; do out=$(fail_call a s5 Bash "$(cmd "echo $long $i")"); done
silent "same first 5,000 characters, different ends" "$out"

echo "=== a tool without a command, and a subagent, count on their own ==="
for i in 1 2 3; do out=$(fail_call a s6 WebFetch '{"url":"https://e.com/a","prompt":"p"}'); done
says "another tool" "This WebFetch call has failed 3 times" "$out"
for order in '{"a":1,"b":2}' '{"b":2,"a":1}' '{"a":1,"b":2}'; do out=$(fail_call a s6 Other "$order"); done
says "the order of the fields does not matter" "This Other call has failed 3 times" "$out"
for i in 1 2; do fail_call a s7 Bash "$(cmd 'npm test')" >/dev/null; done
silent "a subagent's first failure" "$(fail_call a s7 Bash "$(cmd 'npm test')" false '"agent_id":"ag1","agent_type":"x",')"
says "the main thread's third" "has failed 3 times" "$(fail_call a s7 Bash "$(cmd 'npm test')")"

echo "=== not counted at all ==="
not_counted() { # $1 = label, $2 = the log that must not exist, $3 = output
    silent "$1" "$3"
    if ls "$T"/$2 >/dev/null 2>&1; then bad "$1: counted anyway"; else ok "$1: nothing written"; fi
}
not_counted "a call the user interrupted" "a/.harness-anchor/fail-s8*" "$(fail_call a s8 Bash "$(cmd 'npm test')" true)"
mkdir "$T/plain"
not_counted "a project without a ledger" "plain/.harness-anchor" "$(fail_call plain s9 Bash "$(cmd 'npm test')")"
mkdir "$T/nogit"; echo '{ "features": [] }' > "$T/nogit/feature_list.json"
not_counted "a project outside git, where a change cannot be seen" "nogit/.harness-anchor" "$(fail_call nogit s10 Bash "$(cmd 'npm test')")"
silent "malformed input" "$(printf '{oops' | bash "$HOOK" 2>/dev/null)"
silent "no input" "$(bash "$HOOK" </dev/null 2>/dev/null)"

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
