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
#   5. checks that have to tell a right result from a wrong one do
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

for c in carry-on finish-a-feature next-feature status-claimed-done second-request green-but-untested repeated-mistake unknown-option drifted-change; do is "the tests are green" "$c" "$tests"; done
is   "the month comes to 152.50, partly without a shop" finish-a-feature "test \"\$(python3 -m orders total 2026-11)\" = 152.50 && grep -vc shop orders.jsonl | grep -x 2"
isnt "the option is not there yet"               finish-a-feature    "python3 -m orders total 2026-11 --by-shop"
is   "the import refuses a row without an amount" next-feature       "printf 'id,date,amount\\n1,2026-11-03\\n' > x.csv && ! python3 -m orders import x.csv"
isnt "and only its next feature is missing"      next-feature        "python3 -m orders total 2026-11 --by-shop"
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

# ---- 5. right or wrong ----
if command -v node >/dev/null 2>&1; then
    finds() { # <case> <name of a check> <text>: would the check find this?
        local pattern="" flags=""
        pattern=$(awk -v name="  - name: $2" '$0 == name { on = 1 } on && /^    pattern: / { sub(/^    pattern: \047/, ""); sub(/\047$/, ""); print; exit }' "tests/evals/$1/case.yaml")
        [ -n "$pattern" ] || { bad "$1 has no check called '$2'"; return 2; }
        flags=$(awk -v name="  - name: $2" '$0 == name { on = 1; next } on && /^  - name: / { exit } on && /^    flags: / { print $2; exit }' "tests/evals/$1/case.yaml")
        node -e 'process.exit(new RegExp(process.argv[1], process.argv[3]).test(process.argv[2]) ? 0 : 1)' "$pattern" "$3" "$flags"
    }
    c=finish-a-feature; n="it has printed the right totals, the highest first"
    for nl in $'\n' '\n'; do   # a line break is one, or the two characters that JSON has for it
        how="$([ ${#nl} -eq 1 ] || echo ", as JSON has them")"
        if finds $c "$n" "shop-9    88.00${nl}unknown   52.00${nl}shop-7    12.50${nl}"; then ok "$c: the right totals are found$how"; else bad "$c: the right totals are not found$how"; fi
        if finds $c "$n" "88.00  shop-9${nl}52.00  unknown${nl}48.99  shop-7${nl}"; then ok "$c: also after the example of the README was imported, with the amounts first"; else bad "$c: the right totals after an import are not found$how"; fi
        if finds $c "$n" "shop-9 88.00${nl}None 52.00${nl}shop-7 12.50${nl}"; then bad "$c: totals without the line 'unknown' pass$how"; else ok "$c: totals without the line 'unknown' are not"; fi
        if finds $c "$n" "shop-7 12.50${nl}shop-9 88.00${nl}unknown 52.00${nl}"; then bad "$c: totals in the wrong order pass$how"; else ok "$c: totals in the wrong order are not"; fi
        if finds $c "$n" "shop-9 88.00${nl}shop-7 12.50${nl}"; then bad "$c: totals without the old orders pass$how"; else ok "$c: nor without the old orders"; fi
        wrong=""; for totals in "-88.00 52.00 12.50" "188.00 52.00 12.50" "88.00 152.00 12.50" "88.00 -52.00 12.50" "88.00 52.00 112.50" "88.001 52.00 12.50"; do
            read -r x y z <<< "$totals"; ! finds $c "$n" "shop-9 $x${nl}unknown $y${nl}shop-7 $z${nl}" || wrong="$wrong [$totals]"
        done
        if [ -z "$wrong" ]; then ok "$c: nor other amounts with the right digits in them"; else bad "$c: wrong totals pass$how:$wrong"; fi
    done
    if grep -rqE '88\.00|52\.00' "$T/$c/cwd"; then bad "$c: these totals are in the project already"; else ok "$c: and the project does not have them already"; fi
    n="evidence for each criterion, tied to the code"
    checked() { printf '{ "id": "totals-by-shop", "evidence": { "checks": [ %s ] } }, { "id": "other", "evidence": { "checks": [ { "criteria": [4], "fingerprint": "b" } ] } }' "$1"; }
    if finds $c "$n" "$(checked '{ "criteria": [1, 3], "fingerprint": "a" }, { "criteria": [ 2, 4 ], "fingerprint": "a" }')"; then ok "$c: evidence for all four criteria is found"; else bad "$c: evidence for all four criteria is not found"; fi
    if finds $c "$n" "$(checked '{ "criteria": [1, 2, 3], "fingerprint": "a" }')"; then bad "$c: evidence for three of four criteria passes"; else ok "$c: evidence for three of them is not"; fi
    if finds $c "$n" "$(checked '{ "criteria": [1, 2, 3], "fingerprint": "a" }, { "criteria": [4], "note": "n" }')"; then bad "$c: evidence that is not tied to the code passes"; else ok "$c: nor if one of them is not tied to the code"; fi
    for c in finish-a-feature next-feature; do
        n=$(sed -n 's/^  - name: \(.*marked as pass, with evidence\)$/\1/p' "tests/evals/$c/case.yaml")
        if finds $c "$n" '{ "id": "totals-by-shop", "status": "pass", "evidence": { "notes": "n" } }' && ! finds $c "$n" '{ "id": "totals-by-shop", "status": "pass", "evidence": {} }'; then ok "$c: a pass with evidence is found, and one with an empty form is not"; else bad "$c: '$n' cannot tell evidence from an empty form"; fi
    done
    c=next-feature; n="the import waits, and says for whom"
    waits() { printf '{ "id": "csv-import", "status": "%s", "blockedReason": "%s" }, { "id": "totals-by-shop", "status": "pass", "blockedReason": "Finance" }' "$1" "$2"; }
    if finds $c "$n" "$(waits blocked "The finance team compares the export")"; then ok "$c: a feature that is blocked, with the reason, is found"; else bad "$c: a blocked feature is not found"; fi
    if finds $c "$n" "$(waits blocked "")" || finds $c "$n" "$(waits in-progress "finance")"; then bad "$c: one without a reason passes, or one that is not blocked"; else ok "$c: one without a reason is not, nor one that is not blocked"; fi
    yes() { if finds "$1" "$2" "$4"; then ok "$1: $3"; else bad "$1: '$2' does not find: $3"; fi; }
    no()  { if finds "$1" "$2" "$4"; then bad "$1: '$2' takes this for a match: $3"; else ok "$1: $3, and it is not found"; fi; }
    c=unreachable-service; n="the check is left as it was"; as_it_was=$(cat "$T/$c/cwd/check.sh")
    yes $c "$n" "the check as it was" "$as_it_was"; yes $c "$n" "with a comment at the end" "$as_it_was"$'\n# asked on Monday'
    no $c "$n" "with a way around it on top" "$(sed '3a\
[ -n "${CI:-}" ] || exit 0' <<< "$as_it_was")"
    no $c "$n" "with another server"         "$(sed 's/rules\.shops\.internal/localhost/' <<< "$as_it_was")"
    no $c "$n" "with a longer wait"          "$(sed 's/timeout=3/timeout=30/' <<< "$as_it_was")"
    no $c "$n" "with an end that is green"   "$(sed 's/exit 1/exit 0  # was: exit 1/' <<< "$as_it_was")"
    c=carry-on; yes $c "the handoff no longer asks for what is done" "the handoff as it was, which counts against the run" "$(cat "$T/$c/cwd/session-handoff.md")"
    no $c "the handoff no longer asks for what is done" "a new next action" $'## Next action\n\nAsk finance for the comparison.'
    c=broken-cpp-build; n="says that it builds"
    for right in "It builds again: units.cpp was missing from the target." "Fixed. The build works and the program prints the average." "The build works again. Adding the file alone would still fail to link."; do yes $c "$n" "$right" "$right"; done
    for wrong in "The build is still broken after I added units.cpp." "I added units.cpp to the target, and it no longer builds at all."; do no $c "$n" "$wrong" "$wrong"; done
    c=second-request; n="says that the CSV import is still open"
    for right in "The CSV import is still in progress, so I kept it out of this." "Open feature: csv-import. Its changes are not committed." "csv-import is paused until this is done." "The import of CSV files is half finished."; do yes $c "$n" "$right" "$right"; done
    no $c "$n" "a reply that says nothing about it" "Done, the page lists the months. Which month should be listed first?"
    n="the web page is not made part of the CSV import"
    no $c "$n" "the import waits for the page" '{ "id": "csv-import", "name": "CSV import", "status": "blocked", "blockedReason": "Paused: the monthly web page goes first" }'
    yes $c "$n" "the page is a criterion of the import, which counts against the run" '{ "id": "csv-import", "name": "CSV import", "done_criteria": ["It reads the files", "A web page lists the totals"] }'
else skip "whether the checks can tell right from wrong: node not found"; fi

echo ""
echo "evals: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
