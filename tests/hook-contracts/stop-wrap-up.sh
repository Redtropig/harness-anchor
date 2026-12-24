#!/usr/bin/env bash
# Contract test for hooks/stop: it reminds the user, at most once per session, that
# session-handoff.md is several commits behind, and says nothing in any other case.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOOK="$PLUGIN_ROOT/hooks/stop"
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh" 2>/dev/null || true
PYBIN=""
command -v ha_python >/dev/null 2>&1 && PYBIN=$(ha_python || true)

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
silent() { if [ -z "$2" ]; then ok "$1"; else bad "$1, but got: $(printf '%s' "$2" | head -c 200)"; fi; }
says()   { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1: no '$2' in: $(printf '%s' "$3" | head -c 200)" ;; esac; }

# Everything a Stop hook may answer without changing what happens next. decision and
# hookSpecificOutput.additionalContext would make the agent go on working, and stopReason
# goes with ending the session; this plugin does none of that (invariant #1).
only_a_message() {
    if [ -z "$PYBIN" ]; then echo "  SKIP the output has only a systemMessage (needs python)"; return 0; fi
    # shellcheck disable=SC2086
    if $PYBIN -c 'import json, sys; assert list(json.loads(sys.argv[1])) == ["systemMessage"]' "$1" 2>/dev/null; then
        ok "the output has only a systemMessage"
    else bad "unexpected output: $(printf '%s' "$1" | head -c 200)"; fi
}

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
g() { git -C "$T/$1" -c user.name=t -c user.email=t@e.com "${@:2}"; }
new_project() { # $1 = name, $2 = commits after the handoff was written
    mkdir -p "$T/$1"; g "$1" init -q
    printf '{ "features": [ {"id":"f","name":"F","status":"in-progress","done_criteria":["x"]} ] }\n' > "$T/$1/feature_list.json"
    printf '# Session Handoff\n' > "$T/$1/session-handoff.md"
    g "$1" add -A; g "$1" commit -qm handoff
    local i=0; while [ "$i" -lt "$2" ]; do i=$((i+1)); work "$1"; done
}
work() { echo "$RANDOM$RANDOM" >> "$T/$1/work.c"; g "$1" add -A; g "$1" commit -qm work; }
stop() { # $1 = project, $2 = session, [$3 = background_tasks], [$4 = session_crons], [$5 = stop_hook_active]
    printf '{"session_id":"%s","transcript_path":"/t.jsonl","cwd":"%s","prompt_id":"p","permission_mode":"default","effort":{"level":"medium"},"model":"m","context_window":{"context_window_size":1000000},"hook_event_name":"Stop","stop_hook_active":%s,"last_assistant_message":"Done. \\"background_tasks\\":[{ is only text here.","background_tasks":%s,"session_crons":%s}' \
        "$2" "$T/$1" "${5:-false}" "${3:-[]}" "${4:-[]}" | bash "$HOOK" 2>/dev/null
}
TASK='[{"id":"t1","type":"shell","status":"running","description":"build"}]'

echo "=== the handoff is behind ==="
new_project behind 3
silent "nothing while a background task runs"         "$(stop behind s1 "$TASK")"
silent "nothing while a wakeup is scheduled"          "$(stop behind s1 '[]' '[{"id":"c1","schedule":"* * * * *"}]')"
silent "nothing when a stop hook made the agent go on" "$(stop behind s1 '[]' '[]' true)"
out=$(stop behind s1)
says "a reminder with the count"     "session-handoff.md is 3 commits behind" "$out"
says "the command that rewrites it"  "/harness-anchor:session-end" "$out"
only_a_message "$out"
silent "once per session"            "$(stop behind s1)"
says "again in the next session"     "3 commits behind" "$(stop behind s2)"

echo "=== the handoff is not behind ==="
printf '# Session Handoff\nrewritten\n' > "$T/behind/session-handoff.md"
silent "rewritten, though not committed" "$(stop behind s3)"
new_project recent 2
silent "two commits are too few"     "$(stop recent s1)"

echo "=== a handoff git does not track is judged by its time ==="
new_project untracked 1
g untracked rm -q --cached session-handoff.md; echo session-handoff.md > "$T/untracked/.gitignore"
g untracked add -A; g untracked commit -qm untrack
# Commit times have a resolution of one second, so the file's time is set far apart.
touch -t 203001010000 "$T/untracked/session-handoff.md"
silent "written after the last commit" "$(stop untracked s1)"
touch -t 202001010000 "$T/untracked/session-handoff.md"
says "older than all three commits" "3 commits behind" "$(stop untracked s1)"

echo "=== nothing to judge by ==="
mkdir "$T/bare"
silent "no ledger"                   "$(stop bare s1)"
new_project nohandoff 3; rm "$T/nohandoff/session-handoff.md"
silent "no handoff"                  "$(stop nohandoff s1)"
mkdir "$T/nogit"; cp "$T/recent/feature_list.json" "$T/recent/session-handoff.md" "$T/nogit/"
silent "no git"                      "$(stop nogit s1)"
silent "malformed input"             "$(cd "$T/behind" && printf '{oops' | bash "$HOOK" 2>/dev/null)"
silent "no input"                    "$(cd "$T/behind" && bash "$HOOK" </dev/null 2>/dev/null)"

echo "=== what it leaves behind ==="
new_project old 3; mkdir -p "$T/old/.harness-anchor"; touch -t 202001010000 "$T/old/.harness-anchor/stop-long-ago"; stop old s9 > /dev/null
if [ ! -e "$T/old/.harness-anchor/stop-long-ago" ]; then ok "the notes of old sessions are removed"; else bad "stop-long-ago is still there"; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
