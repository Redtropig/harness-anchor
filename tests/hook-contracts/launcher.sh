#!/usr/bin/env bash
# Contract test for hooks/hooks.json and hooks/run-hook.cmd: does the command that Claude Code
# is given really start the hook? The other tests here call the hooks directly. On Windows this
# runs the half of run-hook.cmd that is for cmd.exe.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# The real launcher, in a folder with a space, next to hooks that say who they are.
P="$T/the plugin"; mkdir -p "$P/hooks"; cp -p "$ROOT/hooks/run-hook.cmd" "$P/hooks/"
commands=$(sed -nE 's/^ *"command": "(.*)",?$/\1/p' "$ROOT/hooks/hooks.json" | sed 's/\\"/"/g')
n=0
while IFS= read -r command; do
    n=$((n+1)); name="${command##* }"
    printf '#!/usr/bin/env bash\necho "%s got $(cat)"\n' "$name" > "$P/hooks/$name"
    out=$(echo "the input" | CLAUDE_PLUGIN_ROOT="$P" bash -c "$command" 2>&1); out="${out//$'\r'/}"
    if [ "$out" = "$name got the input" ]; then ok "$name is started and gets its input"; else bad "$command → $(head -c 300 <<< "$out")"; fi
    [ -f "$ROOT/hooks/$name" ] || bad "hooks/$name is registered and does not exist"
done <<< "$commands"
if [ "$n" -ge 5 ]; then ok "$n commands were tried"; else bad "only $n commands were found in hooks.json"; fi

# Most projects of a user do not use this plugin, and the hooks run there as well.
S="$T/shim"; mkdir -p "$S" "$T/other"; for e in python3 python py node; do printf '#!/bin/sh\necho %s >> "%s"\nexit 1\n' "$e" "$T/started" > "$S/$e"; chmod +x "$S/$e"; done
for name in post-tool-use post-tool-use-failure pre-compact stop; do
    out=$(printf '{"session_id":"s","cwd":"%s","tool_name":"Edit","tool_input":{"file_path":"%s/a.txt"}}' "$T/other" "$T/other" | PATH="$S:$PATH" CLAUDE_PROJECT_DIR="$T/other" bash "$ROOT/hooks/$name" 2>&1)
    if [ -z "$out" ] && [ ! -e "$T/started" ]; then ok "$name: a project that does not use the plugin costs no Python and no Node"; else bad "$name: started $(cat "$T/started" 2>/dev/null | tr '\n' ' ') $out"; rm -f "$T/started"; fi
done

# A hook ends itself after 5 seconds (ha_hook). Claude Code has to give it a little more.
while IFS= read -r limit; do
    if [ "$limit" -ge 7 ]; then ok "Claude Code waits $limit seconds"; else bad "Claude Code waits only $limit seconds, and the hook takes up to 5"; fi
done < <(sed -nE 's/^ *"timeout": ([0-9]+),?$/\1/p' "$ROOT/hooks/hooks.json" | sort -u)

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
