#!/usr/bin/env bash
# Contract test for the limit every hook runs under (ha_hook in scripts/lib/portable.sh), and
# for what is left when Claude Code stops one.
#
# Python and Node hang here. Each hook still has to end after about 5 seconds, with exit
# 0 and without a word, and must leave nothing running: a hook that is called again and
# again would otherwise pile up processes. The hooks run at the same time, because each
# of them spends those seconds waiting.
# Runs alone: the limit of 5 seconds is what it looks at.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/project"
# Each stand-in notes its process id and then hangs under that same id.
for engine in python3 python py node; do
    printf '#!/bin/sh\necho $$ >> "$HANGING"\nexec sleep 30\n' > "$T/bin/$engine"; chmod +x "$T/bin/$engine"
done

# Anchored and committed, so that no hook has a reason to stop before it needs an engine.
P="$T/project"
echo '{ "project": "t", "features": [ { "id": "f", "name": "F", "description": "d", "status": "in-progress", "done_criteria": ["c"] } ] }' > "$P/feature_list.json"
echo '# handoff' > "$P/session-handoff.md"
git -C "$P" init -q && git -C "$P" add -A && git -C "$P" -c user.name=t -c user.email=t@example.com commit -qm start

input() { # <hook>: what Claude Code sends it
    local common="\"session_id\":\"s\",\"cwd\":\"$P\""
    case "$1" in
        session-start)         echo "{$common,\"source\":\"startup\"}" ;;
        post-tool-use)         echo "{$common,\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$P/a.py\"}}" ;;
        post-tool-use-failure) echo "{$common,\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"make\"},\"is_interrupt\":false}" ;;
        pre-compact)           echo "{$common,\"trigger\":\"auto\"}" ;;
        stop)                  echo "{$common,\"stop_hook_active\":false,\"background_tasks\":[],\"session_crons\":[]}" ;;
    esac
}

# The PATH shield of ha_platform_init does nothing when /usr/bin is already there, so the
# stand-ins stay in front on Git Bash too. HA_JSON_ENGINE='' makes the hook look for one.
run() { # <hook>
    local start; start=$(date +%s)
    input "$1" | (cd "$P" && HANGING="$T/$1.pids" CLAUDE_PROJECT_DIR="$P" HA_JSON_ENGINE='' HA_PY='' \
        PATH="$T/bin:/usr/bin:$PATH" bash "$PLUGIN_ROOT/hooks/$1") > "$T/$1.out" 2> "$T/$1.err"
    echo $? > "$T/$1.exit"
    echo $(( $(date +%s) - start )) > "$T/$1.seconds"
    sleep 3     # a moment to die, and well before they would end by themselves
    while IFS= read -r pid; do ! kill -0 "$pid" 2>/dev/null || echo "$pid"; done < "$T/$1.pids" > "$T/$1.left"
}

# From the registry, so that a new hook is covered, or this test fails for want of an input.
hooks=$(sed -n 's|.*run-hook\.cmd[^ ]*[[:space:]]\([a-z][a-z0-9-]*\).*|\1|p' "$PLUGIN_ROOT/hooks/hooks.json" | sort -u)
[ -n "$hooks" ] || bad "no hook found in hooks/hooks.json"
for h in $hooks; do run "$h" & done; wait
for h in $hooks; do
    [ -n "$(input "$h")" ] || { bad "$h: no input for it in this test"; continue; }
    if [ -s "$T/$h.pids" ]; then ok "$h: it did run into the engine that hangs"; else bad "$h: never needed an engine, so this shows nothing"; continue; fi
    s=$(cat "$T/$h.seconds")
    # Room for a slow machine that starts all of them at once. Unlimited, it would be 30.
    if [ "$s" -le 12 ]; then ok "$h: over after ${s}s"; else bad "$h: took ${s}s"; fi
    if [ "$(cat "$T/$h.exit")" = 0 ]; then ok "$h: exit 0"; else bad "$h: exit $(cat "$T/$h.exit")"; fi
    if [ ! -s "$T/$h.out" ] && [ ! -s "$T/$h.err" ]; then ok "$h: not a word"; else bad "$h: said $(head -c 200 "$T/$h.out" "$T/$h.err")"; fi
    if [ ! -s "$T/$h.left" ]; then ok "$h: nothing is left running"; else bad "$h: left running: $(paste -sd ' ' - < "$T/$h.left")"; fi
done

# Claude Code stops its hooks when the user presses Esc. What a hook has started runs in a
# group of its own, so nobody else would stop that.
mkdir "$T/tmp" "$T/bin2"; input stop > "$T/esc.in"; : > "$T/esc.pids"
printf '#!/bin/sh\n[ "$*" != -d ] || set -- -d "%s/XXXXXX"\nexec "%s" "$@"\n' "$T/tmp" "$(command -v mktemp)" > "$T/bin2/mktemp"; chmod +x "$T/bin2/mktemp"
(cd "$P" && HANGING="$T/esc.pids" CLAUDE_PROJECT_DIR="$P" HA_JSON_ENGINE='' HA_PY='' PATH="$T/bin2:$T/bin:/usr/bin:$PATH" \
    exec bash "$PLUGIN_ROOT/hooks/stop" < "$T/esc.in" > /dev/null 2>&1) &
hook=$!
for _ in $(seq 1 40); do [ ! -s "$T/esc.pids" ] || break; sleep 0.1; done
running=$(ls "$T/tmp"); kill -TERM "$hook"; wait "$hook" 2>/dev/null; sleep 1
left=$(while IFS= read -r pid; do ! kill -0 "$pid" 2>/dev/null || echo "process $pid"; done < "$T/esc.pids")
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) left="$left$(ls "$T/tmp")" ;; esac   # Windows keeps a folder as long as a program has a file open in it
if [ -s "$T/esc.pids" ] && [ -n "$running" ] && [ -z "$left" ]; then ok "a hook that is stopped takes with it what it has started, and its folder"
else bad "stopped while it ran (pid $(tr '\n' ' ' < "$T/esc.pids"), folder $running), left: $left"; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
