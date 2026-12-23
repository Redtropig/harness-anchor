#!/usr/bin/env bash
# cpp-detect.sh — compile_commands.json is found in the same folders everywhere: by
# scripts/cpp-detect.sh, by the hook, and by the lint script that /cpp-init writes. What the
# skill says about it is what they do.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/p/scripts"
printf '#!/bin/sh\necho "x.cpp:1:1: warning: called with $* [stub]"\n' > "$T/bin/clang-tidy"; chmod +x "$T/bin/clang-tidy"
cp "$ROOT/templates/cpp/lint.sh.tpl" "$T/p/scripts/lint.sh"
printf 'cmake_minimum_required(VERSION 3.20)\nproject(x CXX)\n' > "$T/p/CMakeLists.txt"
echo 'int main() {}' > "$T/p/x.cpp"; echo '{"features":[]}' > "$T/p/feature_list.json"
git -C "$T/p" init -q; git -C "$T/p" add -A

# "in the project root, `.build/`, `build/` and `builddir/`"
folders=$(grep 'look for it in the project root' "$ROOT/skills/cpp-build-systems/SKILL.md" | sed 's/\. A link.*//' | grep -oE '`[^`]+/`' | tr -d '`/')
[ "$(grep -c . <<< "$folders")" -ge 3 ] && ok "the skill names $(paste -sd ' ' - <<< "$folders")" || bad "cannot read the folders from the skill: '$folders'"

for d in "" $folders; do
    at="$T/p${d:+/$d}"; mkdir -p "$at"; echo '[]' > "$at/compile_commands.json"
    name="${d:+$d/}compile_commands.json"
    out=$(bash "$ROOT/scripts/cpp-detect.sh" --target "$T/p")
    if grep -qF "\"compile_commands\": \"$name\"" <<< "$out"; then ok "cpp-detect.sh finds $name"; else bad "cpp-detect.sh does not find $name"; fi
    out=$(cd "$T/p" && PATH="$T/bin:$PATH" bash scripts/lint.sh x.cpp 2>&1)
    if grep -qE -- "-p ${d:-\.} " <<< "$out"; then ok "lint.sh finds $name"; else bad "lint.sh does not find $name"; fi
    out=$(printf '{"tool_name":"Edit","tool_input":{"file_path":"%s"}}' "$T/p/x.cpp" | PATH="$T/bin:$PATH" bash "$ROOT/hooks/post-tool-use" 2>/dev/null)
    if grep -qF -- "-p $T/p${d:+/$d} " <<< "$out"; then ok "the hook finds $name"; else bad "the hook does not find $name: $out"; fi
    rm "$at/compile_commands.json"
done

echo ""
echo "cpp-detect: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
