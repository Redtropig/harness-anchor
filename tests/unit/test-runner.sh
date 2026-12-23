#!/usr/bin/env bash
# Unit test for tests/run.sh. If the runner lost a failure, every other test would be worth
# nothing, so this shows that it notices one, says which, and never runs two tests at once
# if one of them measures time.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RUN="$SCRIPT_DIR/../run.sh"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', expected '$3'"; fi; }
has() { if grep -qF -- "$2" <<< "$out"; then ok "$1"; else bad "$1: no '$2' in: $out"; fi; }
hasnt() { if grep -qF -- "$2" <<< "$out"; then bad "$1: '$2' in: $out"; else ok "$1"; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/a b" "$T/none" "$T/mixed"
echo 'echo "fine, thanks"' > "$T/a b/good.sh"
echo 'read -r line && echo "read: $line"; true' > "$T/a b/reads.sh"

out=$(echo "input of the caller" | bash "$RUN" "$T/a b" 2>&1); is "all passed" "$?" 0
has   "a line for each test" "good.sh"
hasnt "and no more than that" "fine, thanks"
out=$(echo "input of the caller" | bash "$RUN" --verbose "$T/a b" 2>&1); is "also with --verbose" "$?" 0
has   "--verbose shows what a test printed" "fine, thanks"
hasnt "a test does not read the caller's input" "input of the caller"

echo 'echo "this went wrong"; exit 3' > "$T/mixed/bad.sh"
echo 'echo "fine, thanks"' > "$T/mixed/good.sh"
printf '# Runs alone: it measures time\necho "too slow" >&2; exit 1\n' > "$T/mixed/slow.sh"
out=$(bash "$RUN" "$T/mixed" 2>&1); is "a failure is a failure" "$?" 1
has   "what a failed test printed" "this went wrong"
has   "also if it runs alone, and on stderr" "too slow"
hasnt "but nothing of those that passed" "fine, thanks"
is    "and the list of them at the end" "$(tail -1 <<< "$out" | grep -c 'bad.sh.*slow.sh')" 1

out=$(bash "$RUN" "$T/mixed/good.sh" 2>&1); is "a single file" "$?" 0
echo 'echo "SKIP: node not found"' > "$T/a b/skips.sh"
out=$(bash "$RUN" "$T/a b" 2>&1); is "one that had nothing to run it with is no failure" "$?" 0
is    "but it has not passed" "$(tail -1 <<< "$out")" "2 of 3 passed, 1 skipped"; has "and the reason is there" "node not found"
printf 'echo "  OK   one"; echo "  SKIP two: no such tool"; echo "  SKIP three: not here"\n' > "$T/a b/partly.sh"
out=$(bash "$RUN" "$T/a b" 2>&1); is "one that has left something out has passed" "$(tail -1 <<< "$out")" "3 of 4 passed, 1 skipped"; is "but its line says how much" "$(grep -c 'partly.sh, but for 2 that were skipped$' <<< "$out")" 1
rm "$T/a b/partly.sh"
out=$(bash "$RUN" "$T/none" 2>&1); is "no test at all is not a success" "$?" 2
out=$(bash "$RUN" "$T/no such place" 2>&1); is "nor is a folder that is not there" "$?" 2

# On a full disk a result is a file with nothing in it. This test empties its own, in the folder that
# mktemp has made, so that the runner cannot write into it.
if [ "$(id -u)" -ne 0 ]; then
    mkdir "$T/bin" "$T/lost"; printf '#!/bin/sh\nmkdir "%s/work" && echo "%s/work"\n' "$T" "$T" > "$T/bin/mktemp"; chmod +x "$T/bin/mktemp"
    printf ': > "%s/work/0000/result"; chmod a-w "%s/work/0000/result"\n' "$T" "$T" > "$T/lost/a.sh"
    out=$(PATH="$T/bin:$PATH" bash "$RUN" "$T/lost" 2>&1); is "a result that could not be written is a failure" "$?" 1; has "and it says of which test" "Failed: $T/lost/a.sh"
else echo "  SKIP a result that could not be written: root can write anywhere"; fi

# Each of these fails if another one is at work.
mkdir "$T/alone" "$T/busy"
for i in 1 2 3; do
    printf '# Runs alone: it measures time\nmkdir "%s/busy/alone" || exit 1\n[ -z "$(find "%s/busy" -name "shared*")" ] || exit 1\nsleep 0.2\nrmdir "%s/busy/alone"\n' "$T" "$T" "$T" > "$T/alone/a$i.sh"
    printf 'touch "%s/busy/shared%s"; sleep 0.3; [ ! -d "%s/busy/alone" ] || exit 1; rm "%s/busy/shared%s"\n' "$T" "$i" "$T" "$T" "$i" > "$T/alone/s$i.sh"
done
out=$(bash "$RUN" "$T/alone" 2>&1); is "one that measures time has the machine to itself" "$?" 0
if grep -q '^# Runs alone:' "$SCRIPT_DIR/../hook-contracts/timeout.sh"; then ok "timeout.sh is one of them"; else bad "timeout.sh does not say that it runs alone"; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
