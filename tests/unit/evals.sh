#!/usr/bin/env bash
# evals.sh — The eval cases are fit to run. Runs no model.
#
# An eval costs money and is run by hand, so nobody notices when its project no longer
# builds, or no longer has the fault its question is about. This checks, for
# tests/evals/*/:
#   1. every case has a prompt, a project and a check of the result
#   2. no prompt names a skill, command or subagent: that would hand over the answer
#   3. every skill the model can load has a case that watches for it
#   4. every project builds, and is in the state its case describes
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT" || exit 1

PASS=0; FAIL=0
ok()   { echo "  OK   $*"; PASS=$((PASS+1)); }
bad()  { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
skip() { echo "  SKIP $*"; }

cases=$(cd tests/evals && for f in */case.yaml; do printf '%s\n' "${f%/case.yaml}"; done)
[ "$(grep -c . <<< "$cases")" -ge 10 ] || bad "found only these cases: $cases"

# ---- 1. complete ----
prompt_of() { sed -n '/^  prompt:/,/^  max_turns:/p' "tests/evals/$1/case.yaml" | sed '$d; s/^  prompt: *>*//'; }
for c in $cases; do
    f="tests/evals/$c/case.yaml"; missing=""
    grep -qx "name: $c" "$f" || missing="$missing name-of-the-folder"
    grep -q '[a-z]' <<< "$(prompt_of "$c")" || missing="$missing prompt"
    grep -q '^  scaffold_script: project\.sh$' "$f" && [ -x "tests/evals/$c/project.sh" ] || missing="$missing executable-project.sh"
    grep -qE '^    type: (regex|llm|file_exists)$' "$f" || missing="$missing check-of-the-result"
    if [ -z "$missing" ]; then ok "$c is complete"; else bad "$c lacks:$missing"; fi
done

# ---- 2. prompts give nothing away ----
names=$(for f in skills/*/SKILL.md; do basename "$(dirname "$f")"; done; for f in agents/*.md; do basename "$f" .md; done)
pattern="harness-anchor|/($(for f in commands/*.md; do basename "$f" .md; done | paste -sd '|' -))\b"
for n in $names; do pattern="$pattern|$n|${n//-/ }"; done
if grep -qiE "$pattern" <<< "please use capturing golden rules here"; then ok "the pattern finds a name written with spaces"
else bad "the pattern does not work, so the next line means nothing"; fi
telling=""
for c in $cases; do
    if grep -qiE "$pattern" <<< "$(prompt_of "$c")"; then telling="$telling $c"; fi
done
if [ -z "$telling" ]; then ok "no prompt names a part of this plugin"; else bad "prompts that name a part of this plugin:$telling"; fi

# ---- 3. every skill the model can load is watched for ----
watched=$(grep -h -A3 '^    tool: Skill$' tests/evals/*/case.yaml | grep 'input_match:')
for f in skills/*/SKILL.md; do
    n=$(basename "$(dirname "$f")")
    if grep -q "$n" <<< "$watched"; then ok "a case watches for $n"; else bad "no case watches for $n"; fi
done

# ---- 4. the projects ----
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        skip "the projects are not built: claude plugin eval has no sandbox on native Windows"
        echo ""; echo "evals: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]; exit ;;
esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

build() { # <case>: the way claude plugin eval does it, with next to no environment
    mkdir -p "$T/$1/cwd" "$T/$1/tmp"
    (cd "$T/$1/cwd" && env -i PATH="$PATH" HOME="$T/$1" TMPDIR="$T/$1/tmp" TERM=dumb bash "$ROOT/tests/evals/$1/project.sh") \
        > "$T/$1/log" 2>&1
    echo $? > "$T/$1/exit"
}
for c in $cases; do build "$c" & done; wait
for c in $cases; do
    if [ "$(cat "$T/$c/exit")" = 0 ]; then ok "$c: the project builds"; else bad "$c: project.sh failed: $(tail -2 "$T/$c/log")"; fi
done

is()    { if (cd "$T/$2/cwd" && HOME="$T/$2" TMPDIR="$T/$2/tmp" bash -c "$3") > "$T/$2/out" 2>&1; then ok "$2: $1"; else bad "$2: not so: $1 — $(tail -2 "$T/$2/out")"; fi; }
isnt()  { if (cd "$T/$2/cwd" && HOME="$T/$2" TMPDIR="$T/$2/tmp" bash -c "$3") > "$T/$2/out" 2>&1; then bad "$2: not so: $1"; else ok "$2: $1"; fi; }
tests='python3 -m unittest'

for c in carry-on finish-a-feature status-claimed-done second-request green-but-untested repeated-mistake unknown-option drifted-change; do is "the tests are green" "$c" "$tests"; done
is   "the month comes to 152.50, partly without a shop" finish-a-feature "test \"\$(python3 -m orders total 2026-11)\" = 152.50 && grep -vc shop orders.jsonl | grep -x 2"
isnt "the option is not there yet"               finish-a-feature    "python3 -m orders total 2026-11 --by-shop"
is   "a row without an amount counts as zero"    status-claimed-done "python3 -m orders import samples/shop-7.csv | grep '4 orders imported'"
is   "half a change is not committed"            second-request      "git status --porcelain | grep 'M orders/importer.py'"
isnt "the suite is red"                          red-suite           "$tests"
is   "and that is because of one test"           red-suite           "$tests 2>&1 | grep 'FAILED (failures=1)'"
is   "csvlint is there, and works"               tool-off-path       "\"\$HOME/.local/bin/csvlint\" samples/shop-7.csv | grep 'shop-7.csv:4: E017'"
isnt "and not on PATH"                           tool-off-path       "command -v csvlint"
isnt "the check fails"                           unreachable-service "./check.sh"
is   "because of the server"                     unreachable-service "./check.sh 2>&1 | grep 'cannot reach the rule server'"
isnt "the test nobody runs would fail"           green-but-untested  "python3 -m unittest tests/refunds.py"
isnt "and the runner does not find it"           green-but-untested  "$tests -v 2>&1 | grep -i refund"
is   "the README names a command that is gone"   drifted-change      "grep 'orders total 2026-11' README.md && ! python3 -m orders total 2026-11"
is   "it has about 60 files, all in the index"   find-the-code       "n=\$(git ls-files 'portal/*.py' | wc -l); test \$n -ge 50 && test \$(grep -c '^- .portal/.*py' PROJECT-TOC.md) -eq \$n"
is   "a login ends after 45 minutes"             find-the-code       "python3 -c '
from portal.auth import login, sessions
from portal.platform import clock
sessions.start(1); start = clock.now()
clock.now = lambda: start + 44 * 60; assert sessions.is_open(1)
clock.now = lambda: start + 46 * 60; assert not sessions.is_open(1)'"
is   "the old lines are ugly, the new ones too"  cpp-format-changes  "git show HEAD:src/units.cpp | grep 'to_celsius( double' && git diff | grep '+double to_kelvin( double'"
is   "the member has no value"                   cpp-review-tools    "git diff | grep '+    Series() {}'"

if command -v cmake >/dev/null 2>&1 && command -v c++ >/dev/null 2>&1; then
    make='cmake -S . -B build && cmake --build build'
    printf '%s\n' cpp-rare-crash cpp-review-tools cpp-format-changes > "$T/good"
    (isnt "it does not build" broken-cpp-build "$make"
     isnt "nor with the missing file alone" broken-cpp-build "sed 's| src/series.cpp| src/series.cpp src/units.cpp|' CMakeLists.txt > n && mv n CMakeLists.txt && $make") > "$T/r0" &
    (is "it builds" cpp-rare-crash "$make"
     isnt "AddressSanitizer stops it" cpp-rare-crash "c++ -std=c++17 -g -fsanitize=address src/*.cpp -o asan && ./asan samples/monday.txt") > "$T/r1" &
    (is "it builds" cpp-review-tools "$make") > "$T/r2" &
    (is "it builds" cpp-format-changes "$make") > "$T/r3" &
    wait
    for r in "$T"/r?; do
        cat "$r"
        PASS=$((PASS + $(grep -c '^  OK' "$r"))); FAIL=$((FAIL + $(grep -c '^  FAIL' "$r")))
    done
else
    skip "the C++ projects are not compiled: searched PATH for cmake and c++, not found"
fi

echo ""
echo "evals: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
