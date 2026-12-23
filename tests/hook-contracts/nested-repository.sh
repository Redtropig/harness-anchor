#!/usr/bin/env bash
# Contract test for all hooks: a session that was started in a project stays with it when the
# agent goes into a repository inside it, such as a submodule. That repository is a project of
# its own only if it has a feature_list.json of its own.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
says()   { if [[ "$3" == *"$2"* ]]; then ok "$1"; else bad "$1: no '$2' in: $(head -c 300 <<< "$3")"; fi; }
silent() { if [ -z "$2" ]; then ok "$1"; else bad "$1, but got: $(head -c 300 <<< "$2")"; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
P="$T/shop"; mkdir -p "$P/engine/src" "$P/engine/docs" "$T/bin" "$T/other/docs"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
git -C "$P" init -q; git -C "$P/engine" init -q; git -C "$T/other" init -q
printf '#!/bin/sh\necho "f.cpp:1:1: warning: seen by the stub [stub]"\n' > "$T/bin/clang-tidy"; chmod +x "$T/bin/clang-tidy"
echo '[]' > "$P/compile_commands.json"
cat > "$P/feature_list.json" <<'JSON'
{ "features": [ { "id": "bench", "status": "pass", "evidence": { "artifacts": ["engine/docs/bench.md", "docs/bench.md"] } },
  { "id": "pay", "name": "Payment", "status": "in-progress" } ] }
JSON
echo '# Handoff' > "$P/session-handoff.md"; git -C "$P" add feature_list.json session-handoff.md; git -C "$P" commit -qm start
for i in 1 2 3; do git -C "$P" commit -q --allow-empty -m "$i"; echo "$i" > "$P/a$i"; git -C "$P" add "a$i"; git -C "$P" commit -qm "work $i"; done

hook() { # <hook> <the rest of its input>
    printf '{"session_id":"s","hook_event_name":"x","trigger":"auto","stop_hook_active":false,"background_tasks":[],"session_crons":[],%s}' "$2" |
        PATH="$T/bin:$PATH" CLAUDE_PROJECT_DIR="${STARTED-$P}" bash "$ROOT/hooks/$1" 2>/dev/null
}
edited() { hook post-tool-use "\"cwd\":\"$P\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$1\"}"; }

echo "=== the agent has gone into a repository inside the project ==="
says "pre-compact: the summary still gets the feature"   "pay: Payment"              "$(hook pre-compact "\"cwd\":\"$P/engine\"")"
says "stop: the handoff of the project is still watched" "3 commits behind"          "$(hook stop "\"cwd\":\"$P/engine/src\"")"
says "post-tool-use: evidence that is kept in there"     "evidence for 'bench'"      "$(edited "$P/engine/docs/bench.md")"
says "post-tool-use: clang-tidy looks at a source file"  "seen by the stub"          "$(edited "$P/engine/src/f.cpp")"

failed() { hook post-tool-use-failure "\"cwd\":\"$1\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$2\"},\"tool_use_id\":\"t\",\"is_interrupt\":false"; }
echo 'int a;' > "$P/engine/src/a.c"
echo /engine/ > "$P/.git/info/exclude"   # so the project's git sees no change in there
for i in 1 2 3; do echo "int a$i;" > "$P/engine/src/a.c"; again=$(failed "$P/engine" make); done
silent "post-tool-use-failure: the code in there was changed before each try" "$again"
for i in 1 2 3; do again=$(failed "$P/engine" 'make all'); done
says "post-tool-use-failure: the same try three times, and nothing changed"  "has failed 3 times"  "$again"

echo "=== and no further than that ==="
silent "post-tool-use: a file outside the project, at a path that is evidence in it" "$(edited "$T/other/docs/bench.md")"
STARTED="" silent "without knowing where the session started, nothing" "$(STARTED='' hook pre-compact "\"cwd\":\"$P/engine\"")"
STARTED="$T/other" silent "nor for a session that started elsewhere" "$(STARTED="$T/other" hook pre-compact "\"cwd\":\"$P/engine\"")"
echo '{ "features": [ { "id": "core", "name": "Core", "status": "in-progress" } ] }' > "$P/engine/feature_list.json"
says "with a ledger of its own, the repository is the project" "core: Core" "$(hook pre-compact "\"cwd\":\"$P/engine/src\"")"

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
