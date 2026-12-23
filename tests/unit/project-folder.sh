#!/usr/bin/env bash
# project-folder.sh — A session can start in any folder of a project. A script that is given
# such a folder has to find the project from there, the way the hooks do. Otherwise the
# start-up text names the active feature while /status says there is no project, and
# following its advice gives the project a second set of state files.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
S="$(cd "$SCRIPT_DIR/../.." && pwd)/scripts"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
has() { if [[ "$3" == *"$2"* ]]; then ok "$1"; else bad "$1: '$2' is missing in: $(head -c 600 <<< "$3")"; fi; }
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
P="$T/shop"; IN="$P/web/deep"; mkdir -p "$IN" "$P/src"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
git -C "$P" init -q -b main
bash "$S/scaffold.sh" --target "$P" > /dev/null
printf '{ "project": "shop", "features": [ { "id": "cart", "name": "Cart", "description": "d", "status": "in-progress", "done_criteria": ["c"], "evidence": null } ] }\n' > "$P/feature_list.json"
printf '### GR-1 — no floats\n- **Why / origin:** a bug\n- **Check:** `grep -rn float src`\n' > "$P/golden-rules.md"
{ echo '# Progress'; for i in $(seq 22 -1 1); do printf '\n## Session %d\n\n- work\n' "$i"; done; } > "$P/progress.md"
printf 'cmake_minimum_required(VERSION 3.20)\nproject(shop C)\n' > "$P/CMakeLists.txt"
printf 'int total_of(void)\n{\n    return 1;\n}\n' > "$P/src/total.c"
echo '`total_of` returns 1.' > "$P/README.md"; echo x > "$IN/a.txt"
git -C "$P" add -A; git -C "$P" commit -qm start; git -C "$P" switch -qc work
sed 's/return 1/return 2/' "$P/src/total.c" > "$T/c" && cat "$T/c" > "$P/src/total.c"; git -C "$P" commit -qam change

# ---- reading ----
has "status-report.sh"       "- **cart**: Cart"            "$(bash "$S/status-report.sh" --target "$IN")"
out=$(bash "$S/session-end-precheck.sh" --target "$IN")
has "session-end-precheck.sh" "- **cart**: Cart"           "$out"
has "and it says where the files are" "Project folder: $P"  "$out"
out=$(bash "$S/session-end-precheck.sh" --target "$P" --skip-init)
if [[ "$out" == *"Project folder"* ]]; then bad "that line is there although it is the folder asked for"; else ok "which it does not if that is the folder asked for"; fi
has "golden-rules-check.sh"  "1 rule(s), 1 mechanical"     "$(bash "$S/golden-rules-check.sh" --target "$IN")"
has "doc-drift-scan.sh"      "README.md"                   "$(bash "$S/doc-drift-scan.sh" --target "$IN" 2>/dev/null)"
has "state-archive.mjs"      "22 sections → keep 20"       "$(node "$S/state-archive.mjs" --dry-run --target "$IN" 2>&1)"
(cd "$IN" && node "$S/feature-list-validate.mjs" --check cart) > "$T/out" 2>&1; rc=$?
if [ "$rc" -eq 3 ]; then ok "feature-list-validate.mjs knows the ids that are taken"; else bad "feature-list-validate.mjs calls 'cart' free: exit $rc $(cat "$T/out")"; fi

echo 'See `src/gone.c`.' > "$P/AGENTS.md"
has "instructions-check.mjs"  "AGENTS.md:1 names src/gone.c" "$(node "$S/instructions-check.mjs" --target "$IN")"

# ---- writing ----
has "index-builder.mjs says which file" "../../PROJECT-TOC.md" "$(cd "$IN" && node "$S/index-builder.mjs" --target "$IN" 2>&1)"   # with these slashes on Windows, too
if [ -f "$P/PROJECT-TOC.md" ] && [ ! -e "$IN/PROJECT-TOC.md" ]; then ok "and writes it where the hooks look"; else bad "the index is in the wrong folder"; fi
out=$(bash "$S/scaffold.sh" --target "$IN" --cpp 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ -f "$P/.clang-format" ] && [ ! -e "$IN/.clang-format" ]; then ok "scaffold.sh --cpp adds to the project"; else bad "scaffold.sh --cpp: exit $rc $out"; fi
has "and says where that is" "$P" "$out"
out=$(bash "$S/scaffold.sh" --target "$IN" 2>&1); rc=$?
if [ "$rc" -eq 5 ] && [ "$(ls -A "$IN")" = "a.txt" ]; then ok "scaffold.sh does not start a second project unasked: exit 5"; else bad "scaffold.sh: exit $rc, wrote $(ls -A "$IN" | paste -sd ' ' -)"; fi
has "and names the one that is there" "$P" "$out"
has "and how to have another all the same" "--nested" "$out"
bash "$S/scaffold.sh" --target "$IN" --nested > /dev/null 2>&1; rc=$?
if [ "$rc" -eq 0 ] && [ -f "$IN/feature_list.json" ]; then ok "scaffold.sh --nested does"; else bad "scaffold.sh --nested: exit $rc"; fi

# ---- the C/C++ part of a repository is where its build file is ----
M="$T/mono"; mkdir -p "$M/native/src"; git init -q "$M"; echo '{ "features": [] }' > "$M/feature_list.json"
printf 'cmake_minimum_required(VERSION 3.20)\nproject(n CXX)\n' > "$M/native/CMakeLists.txt"; echo 'int main() {}' > "$M/native/src/main.cpp"
out=$(bash "$S/scaffold.sh" --target "$M/native/src" --cpp 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ -f "$M/native/.clang-format" ] && [ -x "$M/native/scripts/sanitizer-build.sh" ] && [ ! -e "$M/.clang-format" ] && [ ! -e "$M/scripts" ]; then
    ok "scaffold.sh --cpp writes next to the build file, not to the top"
else bad "scaffold.sh --cpp: exit $rc, top: $(ls -A "$M" | paste -sd ' ' -), native: $(ls -A "$M/native" | paste -sd ' ' -)"; fi
has "and says where that is" "$M/native" "$out"

# ---- a project ends where its repository does ----
git init -q "$P/engine"
has "a repository inside it is none of its folders" "Project not anchored" "$(bash "$S/status-report.sh" --target "$P/engine")"
if bash "$S/scaffold.sh" --target "$P/engine" > /dev/null 2>&1; then ok "and can be set up without a question"; else bad "scaffold.sh refuses a repository of its own"; fi

# ---- no script is forgotten ----
# tests/unit/cpp-detect.sh is about cpp-detect.sh, which looks for a build file instead.
for f in $(cd "$S" && grep -l -- '--target' *.sh *.mjs | grep -vx -e cpp-detect.sh -e validate-anchor.sh); do
    if grep -q -F "\$S/$f" "$0"; then ok "$f is tried here"; else bad "$f takes a --target and is not tried here"; fi
done

echo ""
echo "project-folder: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
