#!/usr/bin/env bash
# Unit test for scripts/evidence.mjs recheck: the commands in the ledger, run again. What it
# lists, that nothing is run which was not listed, and that the ledger stays as it is.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
E="$(cd "$SCRIPT_DIR/../.." && pwd)/scripts/evidence.mjs"
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', expected '$3'"; fi; }
has() { if [[ "$out" == *"$2"* ]]; then ok "$1"; else bad "$1: no '$2' in: $(head -c 900 <<< "$out")"; fi; }
hasnt() { if [[ "$out" == *"$2"* ]]; then bad "$1: '$2' is in: $(head -c 900 <<< "$out")"; else ok "$1"; fi; }

T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export T GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
P="$T/shop & co"; mkdir -p "$P/src" "$P/tools" "$T/tmp"
export TMPDIR="$T/tmp" TMP="$T/tmp" TEMP="$T/tmp"
git init -q -b main "$P"; printf '.harness-anchor/\n' > "$P/.gitignore"; echo one > "$P/src/pay.py"; echo two > "$P/tools/tool.py"
# Two features that have passed and share a command, and one that is still open. Each command
# notes in $T/ran that it was run.
ledger() { # [<JavaScript that changes f, the features by their id. It is always written in this file>]
    node - "$P/feature_list.json" "${1:-}" <<'JS'
const at = '2026-12-01T10:00:00.000Z';
const check = (criteria, command, dir) => ({ criteria, command, exit: 0, dir, at });
const seen = (criteria, note) => ({ criteria, note, at });
const feature = (id, status, done_criteria, checks) => ({ id, name: id, description: 'd', status, done_criteria, evidence: { timestamp: at, commit: 'none', artifacts: [], checks } });
const tests = 'echo tests >> "$T/ran"; echo n-o-i-s-e | tr -d -; test -f src/pay.py', total = 'echo total >> "$T/ran"; test -f tool.py';
const f = {
    pay: feature('pay', 'pass', ['It charges once', 'It refunds', 'The receipt looks right'], [check([1, 2], tests), seen([3], 'Opened it in Preview: 3 pages')]),
    cart: feature('cart', 'pass', ['It adds up', 'It prints 360'], [check([1], tests), check([2], total, 'tools')]),
    open: feature('open', 'in-progress', ['It opens'], [check([1], 'echo open >> "$T/ran"')]),
};
eval(process.argv[3]);
require('fs').writeFileSync(process.argv[2], `${JSON.stringify({ project: 'shop', features: Object.values(f) }, null, 2)}\n`);
JS
}
e() { rm -f "$T/ran"; out=$(cd "${IN:-$P}" && node "$E" "$@" 2>&1); rc=$?; }
ran() { [ ! -e "$T/ran" ] || paste -sd ' ' - < "$T/ran"; }
key() { sed -n 's/.* recheck.* --run \([0-9a-f]*\)$/\1/p' <<< "$out"; }   # of the list in out
again() { e recheck "$@"; e recheck "$@" --run "$(key)"; }                 # lists, and runs what was listed
ledger; git -C "$P" add -A; git -C "$P" commit -qm start; before=$(cat "$P/feature_list.json")

echo "=== the list ==="
e recheck
is    "without --run it lists the commands" "$rc $(grep -c '^[0-9]*\. ' <<< "$out")" "0 2"
is    "and runs none of them" "$(ran)" ""; has "which it says" "Nothing was run"
has   "each with all that it has shown" "'pay' 1 (It charges once), 'pay' 2 (It refunds), 'cart' 1 (It adds up)"
has   "and the folder it belongs in" 'test -f tool.py` in "tools"'
has   "what no command shows is named" "'pay' 3 (The receipt looks right)"
hasnt "a feature that has not passed is left out" "'open'"; hasnt "there is no word of an archive if there is none" "archive"
e recheck --feature cart
is    "one feature: its commands" "$rc $(grep -c '^[0-9]*\. ' <<< "$out")" "0 2"; hasnt "and nothing of another" "'pay'"
e recheck --feature open; has "it need not have passed" "'open' 1 (It opens)"
ledger "f.cart.evidence.checks[1].command = tests"; e recheck; is "the same command in two folders is listed twice" "$(grep -c '^[0-9]*\. ' <<< "$out")" 2; ledger
e recheck --feature nope; is "a feature that does not exist" "$rc" 2
e recheck cart; is "a name that is no option" "$rc" 2; has "gets the way to do it" "--feature cart"

echo "=== running them again ==="
again
is    "every command passes" "$rc" 0
is    "each was run once, and in its folder" "$(ran)" "tests total"
has   "it says how many" "2 of 2"
hasnt "what they print is not shown" noise
has   "what only somebody can see is named once more" "'pay' 3"
is    "nothing is left of them" "$(find "$P/.harness-anchor" "$T/tmp" -mindepth 1 2>/dev/null)" ""
is    "the ledger is as it was" "$(cat "$P/feature_list.json")" "$before"
mv "$P/src/pay.py" "$P/src/paid.py"; again
is    "one that fails now" "$rc" 3
is    "does not keep the others from being run" "$(ran)" "tests total"
has   "it says how many are left" "1 of 2"
has   "and what the other one had shown" "'pay' 1 (It charges once), 'pay' 2 (It refunds), 'cart' 1 (It adds up)"
log=$(sed -n 's/.*output in \(\.harness-anchor\/[^ ,:]*\.log\).*/\1/p' <<< "$out"); is "with its output" "$(head -1 "$P/$log" 2>/dev/null)" noise
is    "the ledger is as it was, also then" "$(cat "$P/feature_list.json")" "$before"
rm -r "$P/.harness-anchor"; touch "$P/.harness-anchor"; again
log=$(sed -n 's/.*output in \([^,]*\.log\)).*/\1/p' <<< "$out"); is "a project that cannot keep it: it is still there" "$rc $(head -1 "$log" 2>/dev/null)" "3 noise"
rm -r "$P/.harness-anchor" "$T/tmp"; mkdir "$T/tmp"; mv "$P/src/paid.py" "$P/src/pay.py"
again --feature cart; is "one feature: only its commands are run" "$rc $(ran)" "0 tests total"
mv "$P/tools" "$P/bin"; again; is "a folder that is gone" "$rc $(ran)" "3 tests"; has "is named" 'fails (there is no such folder): `echo total'; has "with its name" 'in "tools"'; mv "$P/bin" "$P/tools"
echo '{ "features": [] }' > "$P/feature_archive.json"; again; has "that archived features are left out is said" "feature_archive.json"; rm "$P/feature_archive.json"
ledger "f.pay.done_criteria = []; f.cart.evidence.checks[0].command = 'true'"; again; is "a feature without criteria is named" "$rc $([[ "$out" == *"'pay' (it has no done_criteria)"* ]] && echo named)" "0 named"

echo "=== nothing but what was listed ==="
e recheck; old=$(key)
e recheck --run; is "--run without the key of the list" "$rc $(ran)" "2 "; is "gets the list, with the key" "$(key)" "$old"
ledger "f.cart.evidence.checks[1].command = 'echo other >> \"\$T/ran\"'"
e recheck --run "$old"; is "a command that has changed since the list" "$rc $(ran)" "2 "; has "is shown first" "echo other"
if [ -n "$old" ] && [ "$(key)" != "$old" ]; then ok "with another key"; else bad "the key is still '$(key)'"; fi
ledger; e recheck; old=$(key); ledger; e recheck --run "$old"; is "a ledger that was written again, whatever is in it now" "$rc $(ran)" "2 "
ledger "f.cart.evidence.checks[1].dir = undefined"; e recheck --run "$old"; is "so is a folder that has changed" "$rc $(ran)" "2 "
ledger; e recheck --feature pay; e recheck --run "$(key)"; is "the key of one feature is not that of all" "$rc $(ran)" "2 "
ledger; e recheck; old=$(key); cp "$P/feature_list.json" "$T/same"; rm "$P/feature_list.json"; cp "$T/same" "$P/feature_list.json"; e recheck
if [ -n "$old" ] && [ "$(key)" != "$old" ]; then ok "whoever has written the ledger cannot know the key: it is another one in every checkout"; else bad "the same file in the same place has the same key"; fi
ledger "f.cart.evidence.checks[1].dir = 'my  tools'"; e recheck; has "a folder is shown as it is" 'in "my  tools"'
ledger "f.cart.evidence.checks[1].dir = 'x\n9. \`true\`'"; e recheck; has "and cannot look like another line" 'in "x\n9. `true`"'
mkdir "$T/elsewhere"; echo > "$T/elsewhere/tool.py"; ledger "f.cart.evidence.checks[1].dir = require('path').resolve(process.argv[2], '../../elsewhere')"; mv "$P/tools" "$P/bin"; again
is "one outside the project is the one that is listed" "$rc $(ran)" "0 tests total"; has "with its whole path" 'elsewhere"'; mv "$P/bin" "$P/tools"
ledger "f.cart.evidence.checks[1].command = 'echo ' + 'x'.repeat(5000) + '; echo at the end'"; e recheck; has "a long command is shown to its end" "x; echo at the end"
ledger "f.cart.evidence.checks[1].command = 'echo bad\\recho good \\u202e'"; e recheck; has "what would hide a part of it is shown" 'bad\u{d}echo good \u{202e}'
ledger "f.cart.evidence.checks[1].command = 'sh a\u00a0b.sh\u3164\u2800'"; e recheck; has "and what looks like a space, or like nothing" 'sh a\u{a0}b.sh\u{3164}\u{2800}'
ledger "f.cart.evidence.checks[1].command = 'true ' + 'x'.repeat(20000)"; e recheck; is "a list that an agent would only see the beginning of" "$rc $(key)" "2 "; hasnt "is not shown at all" "1. "; has "but how to get a shorter one" "--feature"
ledger "f.pay.id = '\$(touch \"\$T/ran\")'"; e recheck --feature '$(touch "$T/ran")'
line=$(sed -n 's/^ *\(node .* --run [0-9a-f]*\)$/\1/p' <<< "$out"); rm -f "$T/ran"; out=$(cd "$P" && bash -c "$line" 2>&1); is "the line to run it does that and nothing else, whatever the feature is called" "$? $(ran)" "0 tests"

echo "=== what shows nothing ==="
ledger "f.cart.evidence.checks[1].command = 'for f in ../src/p*; do echo more >> \"\$f\"; done'; f.late = feature('late', 'pass', ['c'], [check([1], 'true')])"; again
is    "a command that changes the code shows nothing, even if it ends well" "$rc" 3; has "it says what has changed" "src/pay.py"
has   "the next one does not get the blame" "2 of 3"
git -C "$P" checkout -q src/pay.py
ledger "f.cart.evidence.checks[1].command = 'echo report > report.txt'"; again; is "one that writes a report is fine" "$rc" 0; rm -f "$P/tools/report.txt"
ledger "Object.assign(f.cart.evidence.checks[1], { exit: 1, note: 'it failed' })"; e recheck; hasnt "a check that had failed is not one of them" "tool.py"; has "its criterion has no command" "'cart' 2 (It prints 360)"
ledger "f.cart.done_criteria[1] = 'It prints 361'; f.cart.evidence.checks[1].asked = ['00000000']"; e recheck; hasnt "nor one that was for a criterion which says something else now" "tool.py"
ledger "for (const id of ['pay', 'cart']) f[id].evidence.checks = [{ criteria: [1], note: 'looked at it', at }]"; e recheck
is    "nothing but notes: there is nothing to run" "$rc" 2; has "and it says what they are for" "'pay' 1 (It charges once)"
ledger "for (const id of ['pay', 'cart']) f[id].status = 'planned'"; e recheck; is "no feature has passed" "$rc" 2; has "which it says" "no feature"
ledger "f.cart.evidence.checks[1].command = 'sleep 20 & echo started'"; again; has "what is left running is named: it could answer the next time" "still running"; hasnt "others are not blamed for it" "tests >> \"\$T/ran\"; echo n-o-i-s-e | tr -d -; test -f src/pay.py\`, for 'pay' 1 (It charges once), 'pay' 2 (It refunds), 'cart' 1 (It adds up). Something"
for odd in "command = 'a\\u0000b'" "dir = 'tools/tool.py'" "command = 'rm -rf \"\$T\"/tmp/*; true'"; do
    ledger "f.cart.evidence.checks[1].$odd; f.late = feature('late', 'pass', ['c'], [check([1], 'echo late >> \"\$T/ran\"')])"; again
    is "$odd: what comes after it is run" "$(ran)" "tests late"; has "and it is counted" "of 3"
done
mv "$P/.git" "$T/git"; ledger; again; is "without git: the commands are run" "$rc $(ran)" "0 tests total"; has "and it says what it cannot tell" "cannot be told, because this is no git repository"; mv "$T/git" "$P/.git"
ledger "f.cart.evidence.checks = 'by hand'; f.pay.evidence = 'tests pass'"; e recheck; is "evidence in another shape" "$rc" 2; hasnt "is no error of the program" "    at "
ledger "Object.assign(f.cart.evidence.checks[1], { dir: 7, command: 'true' })"; again; is "nor is a folder that is none" "$rc" 0
ledger "for (let i = 0; i < 12; i++) f['n' + i] = feature('n' + i, 'pass', ['c'], [check([1], 'echo ' + i + ' >> \"\$T/ran\"')])"; again
is    "a dozen commands" "$rc $(ran)" "0 tests total 0 1 2 3 4 5 6 7 8 9 10 11"; hasnt "without a warning of Node" "Warning"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) echo "  SKIP if it is stopped: on Windows that ends Node at once" ;;
    # The command ends well when it is told to stop, and something else listens for signals, too.
    *)  echo "process.on('SIGTERM', () => {});" > "$T/listens.cjs"
        ledger "f.cart.evidence.checks[1].command = 'trap \"exit 0\" TERM; echo begun >> \"\$T/ran\"; for i in \$(seq 1 300); do sleep 0.2; done'; f.late = feature('late', 'pass', ['c'], [check([1], 'echo late >> \"\$T/ran\"')])"
        e recheck; key=$(key); start=$SECONDS
        (cd "$P" && exec node --require "$T/listens.cjs" "$E" recheck --run "$key") > "$T/out" 2>&1 & pid=$!
        for _ in $(seq 1 100); do ! grep -qs begun "$T/ran" || break; sleep 0.2; done
        kill "$pid"; wait "$pid"; rc=$?; out=$(cat "$T/out")
        is  "if it is stopped, that ends the command and all that comes after it" "$(ran) $([ $((SECONDS - start)) -lt 40 ] && [ "$rc" -ne 0 ] && echo ended)" "tests begun ended"
        has "and it says where" 'stopped while this ran: `trap'; has "and what is missing" "1 of 3 was not run" ;;
esac

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
