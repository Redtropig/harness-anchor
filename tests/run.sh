#!/usr/bin/env bash
# run.sh — Runs tests, as many at a time as there are processors.
#
# Usage: run.sh [--verbose] [<folder or file>...]
#   Without a name: the unit tests, the hook contracts, and tests/posix-compat.sh and
#   tests/windows-compat.sh, which look for what does not work on another system.
#   It prints a line for each test, then everything that a failed one has printed. A test
#   that has nothing to run with prints "SKIP: <why>", and is not counted as passed. One that
#   leaves out some of its cases prints "  SKIP <which, and why>" for each, and is.
#   --verbose shows the output of the others as well.
# Exit:  0 all passed · 1 something failed · 2 there was nothing to run
#
# On a busy machine, a test that measures time would fail for no reason. Such a test has a
# line that begins with "# Runs alone:" and says why. Those run at the end, one by one.
set -uo pipefail

verbose=0
[ "${1:-}" != --verbose ] || { verbose=1; shift; }
if [ $# -eq 0 ]; then cd "$(dirname "$0")/.." || exit 2; set -- tests/unit tests/hook-contracts tests/posix-compat.sh tests/windows-compat.sh; fi

files=()
for given; do
    if [ -d "$given" ]; then
        for file in "${given%/}"/*.sh; do [ ! -f "$file" ] || files+=("$file"); done
    elif [ -f "$given" ]; then files+=("$given")
    else echo "run.sh: there is no $given" >&2; exit 2; fi
done
[ "${#files[@]}" -gt 0 ] || { echo "run.sh: no tests found" >&2; exit 2; }

# A folder for each test: its name, its output, its result. Tests that run side by side
# never write to the same file.
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT
together=(); alone=()
for i in "${!files[@]}"; do
    dir="$T/$(printf '%04d' "$i")"
    mkdir "$dir"; printf '%s' "${files[$i]}" > "$dir/name"
    if grep -q '^# Runs alone:' "${files[$i]}"; then alone+=("$dir"); else together+=("$dir"); fi
done

one() { # <folder of a test>
    local file="" result=FAIL why="" left=0
    file=$(cat "$1/name")
    if bash "$file" < /dev/null > "$1/log" 2>&1; then
        why=$(sed -n '1s/^SKIP: */: /p' "$1/log"); result=${why:+SKIP}; result=${result:-ok}
        left=$(grep -c '^  SKIP ' "$1/log"); [ "$left" -eq 0 ] || why=", but for $left that were skipped"
    fi
    echo "$result" > "$1/result"
    printf '%-4s %4ds  %s%s\n' "$result" "$SECONDS" "$file" "$why"
}
export -f one
processors=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
[ "${#together[@]}" -eq 0 ] || printf '%s\0' "${together[@]}" | xargs -0 -n1 -P"$processors" "$BASH" -c 'one "$0"'
[ "${#alone[@]}" -eq 0 ]    || printf '%s\0' "${alone[@]}"    | xargs -0 -n1                  "$BASH" -c 'one "$0"'

# A test without a result, because something has stopped it or the disk was full, has not passed.
passed=0; skipped=0; failed=""
for want in ok SKIP FAIL; do
    for dir in "$T"/*/; do
        result=$(cat "$dir/result" 2>/dev/null)
        case "$result" in ok|SKIP) ;; *) result=FAIL ;; esac
        [ "$result" = "$want" ] || continue
        case "$result" in
            ok)   passed=$((passed + 1)) ;;
            SKIP) skipped=$((skipped + 1)); continue ;;
            *)    failed="$failed${failed:+, }$(cat "$dir/name")" ;;
        esac
        [ "$result" = FAIL ] || [ "$verbose" -eq 1 ] || continue
        printf '\n=== %s: %s\n' "$result" "$(cat "$dir/name")"
        cat "$dir/log" 2>/dev/null
    done
done
echo ""
echo "$passed of ${#files[@]} passed$([ "$skipped" -eq 0 ] || echo ", $skipped skipped")${failed:+. Failed: $failed}"
[ -z "$failed" ]
