#!/usr/bin/env bash
# Unit test for scripts/evidence.mjs: it runs a check, keeps the output, and enters into
# feature_list.json what has been observed, not what somebody says about it.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
E="$(cd "$SCRIPT_DIR/../.." && pwd)/scripts/evidence.mjs"
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', expected '$3'"; fi; }
has() { if [[ "$out" == *"$2"* ]]; then ok "$1"; else bad "$1: no '$2' in: $(head -c 700 <<< "$out")"; fi; }
hasnt() { if [[ "$out" == *"$2"* ]]; then bad "$1: '$2' is in: $(head -c 700 <<< "$out")"; else ok "$1"; fi; }

T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
P="$T/shop & co"; mkdir -p "$P/src" "$P/web" "$T/tmp"
export TMPDIR="$T/tmp" TMP="$T/tmp" TEMP="$T/tmp"
git init -q -b main "$P"; printf '.harness-anchor/\n' > "$P/.gitignore"; echo one > "$P/src/pay.py"; echo '{}' > "$P/web/index.js"
ledger() { # <status> [<its evidence>]
    local evidence='"evidence": null'; [ -z "${2:-}" ] || evidence="$2"
    cat > "$P/feature_list.json" <<JSON
{
  "\$schema": "./feature_list.schema.json",
  "project": "shop",
  "owner": "a field this script does not know",
  "features": [
    {
      "id": "checkout",
      "name": "Checkout",
      "description": "d",
      "status": "$1",
      "done_criteria": [
        "Unit tests pass",
        "A card is charged once",
        "Works offline"
      ],
      $evidence
    },
    {
      "id": "reports",
      "name": "Reports",
      "description": "d",
      "status": "planned",
      "done_criteria": [
        "A report opens"
      ],
      "evidence": null
    }
  ]
}
JSON
}
ledger in-progress; git -C "$P" add -A; git -C "$P" commit -qm start
e() { out=$(cd "${IN:-$P}" && node "$E" "$@" 2>&1); rc=$?; }
get() { # <JavaScript about f, the feature checkout, and c, its checks>
    node -e 'const l = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); const f = l.features.find((f) => f.id === "checkout"); const c = f.evidence && f.evidence.checks; const v = eval(process.argv[2]); console.log(typeof v === "string" ? v : JSON.stringify(v))' "$P/feature_list.json" "$1" 2>/dev/null
}

echo "=== run ==="
before=$(cat "$P/feature_list.json")
e run -- sh -c 'echo to stdout; echo to stderr >&2; exit 4'
is    "the exit code is that of the command" "$rc" 4
has   "what it prints is shown, from both streams" $'to stdout\nto stderr'
is    "without a feature or a criterion the ledger stays as it is" "$(cat "$P/feature_list.json")" "$before"
log=$(ls "$P"/.harness-anchor/*.log); has "and it says where the output is" ".harness-anchor/$(basename "$log")"
is    "there it is" "$(head -2 "$log")" $'to stdout\nto stderr'

e run --criterion 1 -- echo 47 passed
is    "a check that has passed" "$rc" 0
is    "is entered for the active feature" "$(get "c.length")" 1
is    "with its command, exit code and criterion" "$(get "[c[0].command, c[0].exit, c[0].criteria]")" '["echo 47 passed",0,[1]]'
is    "the time"              "$(get "Math.abs(Date.now() - Date.parse(c[0].at)) < 60000")" true
is    "the commit"            "$(get "c[0].commit")" "$(git -C "$P" rev-parse --short=12 HEAD)"
is    "the state of the code" "$(get "/^[0-9a-f]{16}\$/.test(c[0].fingerprint)")" true
is    "and the log, which is there" "$(head -1 "$P/$(get "c[0].log")")" "47 passed"
is    "what the schema asks for is there too" "$(get '[f.evidence.checks[0].at.startsWith(f.evidence.timestamp.slice(0, 19)), f.evidence.commit === f.evidence.checks[0].commit, f.evidence.artifacts]')" '[true,true,[]]'
is    "the status is not its business" "$(get f.status)" in-progress
has   "and it says for which" "criterion 1"; hasnt "without pressing for the others" "Works offline"
is    "the rest of the ledger is as it was" "$(node -e 'const l = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); l.features[0].evidence = null; process.stdout.write(JSON.stringify(l, null, 2) + "\n")' "$P/feature_list.json")" "$before"

e run --criterion 2 -- echo 47 passed
is    "the same command again replaces its earlier result, and still shows what it showed" "$(get "c.map((c) => c.criteria)")" '[[1,2]]'
e run --feature checkout -- echo 47 passed
is    "also if no criterion is named" "$(get "c.map((c) => c.criteria)")" '[[1,2]]'
e run --criterion 3 -- 'printf "a b" | grep -c "a b"'
is    "one argument is a command line" "$(get "[c.length, c[1].command]")" '[2,"printf \"a b\" | grep -c \"a b\""]'
has   "with everything shown, it says what comes next" "\`pass\` can mark it"

echo "=== what is no evidence ==="
ledger in-progress
e run --feature checkout -- echo ready; is "a check that is for no criterion is run" "$rc" 0
is    "and not entered" "$(get f.evidence)" null; has "it says how to" "--criterion"
e run --criterion 1 -- 'echo "3 failed" && false | cat'
is    "a failure in the middle of a pipe is a failure" "$rc" 1
is    "a failed check is not entered" "$(get f.evidence)" null
has   "and it says so" "not entered"
e run --criterion 1 -- test -f "$T/flag"; touch "$T/flag"; e run --criterion 1 -- test -f "$T/flag"; rm "$T/flag"; e run --criterion 1 -- test -f "$T/flag"
is    "a check that fails now takes its earlier success with it" "$(get c)" '[]'
has   "and it says that, too" "earlier result"
e run --criterion 1 -- cd web; is "a command that only changes the shell is refused" "$rc" 2
has   "with the way to do it" "quotes"
for args in "--criterion 4" "--criterion 0" "--criterion x" "--feature nope" "--feature reports --criterion 2" "--nonsense"; do
    # shellcheck disable=SC2086
    e run $args -- touch "$T/ran"; is "$args: refused" "$rc" 2
done
e run --criterion 1; is "no command: refused" "$rc" 2
if [ -e "$T/ran" ]; then bad "it ran the command although it could not have entered the result"; else ok "and nothing was run"; fi

for args in "" --help run\ --help; do
    # shellcheck disable=SC2086
    e $args; has "'$args' explains the commands" "run  [--feature <id>] [--criterion <n>]"
done

echo "=== commands that need care ==="
ledger in-progress; echo needle > "$P/src/hay.py"
start=$SECONDS; e run --criterion 1 -- "sleep 9 & echo \$! > '$T/pid'; echo started"
if [ $((SECONDS - start)) -lt 6 ] && kill -0 "$(cat "$T/pid")" 2>/dev/null; then ok "a server that the command leaves running is not waited for, and goes on"; else bad "a background process: $((SECONDS - start)) s"; fi
kill "$(cat "$T/pid")" 2>/dev/null
command -v mkfifo >/dev/null 2>&1 && [ "$(uname -s | cut -c1-5)" != MINGW ] &&
    e run --criterion 1 -- 'echo one; echo two > /dev/stderr; echo three' && is "a script may open /dev/stderr anew" "$(head -3 <<< "$out" | paste -sd ' ' -)" "one two three"
e run --criterion 1 -- "head -c 3000000 /dev/zero | tr '\\0' x; echo; echo end"; is "three megabytes arrive whole" "$(head -1 <<< "$out" | wc -c | tr -d ' ') $(sed -n 2p <<< "$out")" "3000001 end"
e run --criterion 1 -- grep -rn needle . ; is "a search does not find its own output" "$(grep -c 'hay.py:1:needle' <<< "$out")" 1
(cd "$P" && exec node "$E" run --criterion 2 -- "echo first; sleep 9") > "$T/out" & pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.3; [ ! -s "$T/out" ] || break; done; kill "$pid"; wait "$pid" 2>/dev/null; rc=$?; out=$(cat "$T/out")
has   "output is shown while the command runs" "first"; is "a check that is stopped is not entered" "$(get "c.some((c) => c.criteria.includes(2))")" false
if [ "$rc" -ne 0 ]; then ok "nor is that a success"; else bad "a stopped check ends with 0"; fi
rm "$P/src/hay.py"

name() { e run -- "$1"; sed -n 's/.*output in \.harness-anchor\/\(.*\)-2[0-9]*T[0-9]*Z.*/\1/p' <<< "$out"; }
is    "a log is named after what was run" "$(name 'echo hi there')" "echo-hi-there"
is    "and not after its environment"      "$(name 'env A=1 B="x" echo hi')" "echo-hi"
is    "or the shell around it"             "$(name "sh -c 'echo hi'")" "echo-hi"
is    "whatever that is"                   "$(name ': ???')" "check"

echo "=== where it is run ==="
ledger in-progress
IN="$P/web" e run --criterion 1 -- 'test -f index.js && pwd'
is    "the command runs where you are" "$rc" 0
is    "which is noted if it is not the folder of the project" "$(get "c[0].dir")" web
e show; has "and shown" "\`test -f index.js && pwd\` in web/, exit 0"
is    "the logs of a project are in one place" "$(ls "$P/web/.harness-anchor" 2>/dev/null)$(get "c[0].log.startsWith('.harness-anchor/')")" true
is    "no temporary file is left behind" "$(ls "$T/tmp")" ""
mkdir "$T/plain"; IN="$T/plain" e run -- echo fine; is "a folder that is no project: it runs" "$rc" 0
is    "and nothing is left in it" "$(ls -A "$T/plain")" ""
is    "the output is somewhere else" "$(head -1 "$(sed -n 's/^\[evidence\] exit 0, output in //p' <<< "$out")")" fine
IN="$T/plain" e run --criterion 1 -- echo fine; is "but there is nothing to enter it into" "$rc" 2

echo "=== note and add ==="
ledger in-progress
e note --criterion 2 "Charged a test card twice in a row: one booking"
is    "what somebody has looked at" "$(get "[c[0].criteria, c[0].note, 'exit' in c[0]]")" '[[2],"Charged a test card twice in a row: one booking",false]'
is    "is about a state of the code as well" "$(get "/^[0-9a-f]{16}\$/.test(c[0].fingerprint)")" true
e note "Something"; is "a note has to say what for" "$rc" 2
e note --criterion 2; is "and what was seen" "$rc" 2
ledger in-progress; before=$(cat "$P/feature_list.json")
e run --log-only --feature checkout --criterion 1 --criterion 3 -- echo 48 passed; log=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)
is    "--log-only leaves the ledger alone" "$(cat "$P/feature_list.json")" "$before"
e run --log-only --feature checkout --criterion 2 -- false; failed=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)
e add "$log" "$failed"
is    "add enters what such a log says" "$(get "c.map((c) => [c.command, c.criteria, c.log === '$log'])")" '[["echo 48 passed",[1,3],true]]'
has   "but not a failure" "$failed"
e run --log-only --feature checkout -- echo ready; e add "$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)"
is    "nor what is for no criterion" "$rc $(get c.length)" "0 1"; has "which it says" "for no criterion"
echo "47 passed" > "$P/.harness-anchor/typed.log"; e add --criterion 1 .harness-anchor/typed.log
is    "nor a file that no check has written" "$rc" 2
printf '[evidence] {"command": "true", ' > "$P/.harness-anchor/cut.log"; e add --criterion 1 .harness-anchor/cut.log
is    "nor one that is cut off" "$rc" 2; hasnt "which is no reason for a stack trace" "at JSON.parse"

echo "=== pass ==="
ledger in-progress; before=$(cat "$P/feature_list.json")
e pass; is "nothing is shown, so nothing passes" "$rc" 3
is    "and nothing is written" "$(cat "$P/feature_list.json")" "$before"
for c in 1 2; do e run --criterion $c -- echo "check $c"; done; e pass
is    "one criterion short" "$rc" 3; has "and it says which" "3 (Works offline)"; has "and how to enter what no command can tell" "note --criterion"; is "the feature stays open" "$(get f.status)" in-progress
e note --criterion 3 "Pulled the plug: orders wait in the queue"; echo two > "$P/src/pay.py"; e pass
is    "the code has changed since" "$rc" 3; has "and it says where" "src/pay.py"; is "the feature is still open" "$(get f.status)" in-progress
for c in 1 2; do e run --criterion $c -- echo "check $c"; done; e pass
has   "what was not looked at again is named" "criterion 3"; is "and holds it up" "$rc" 3
e note --criterion 3 "Pulled the plug: orders wait in the queue"
echo "# Shop" > "$P/README.md"; echo "# Progress" > "$P/progress.md"; git -C "$P" add -A; git -C "$P" commit -qm "pay twice"
e pass; is "a commit and some prose later, the evidence still holds" "$rc" 0
is    "the feature is pass" "$(get '[f.status, /^20.*Z$/.test(f.completedAt)]')" '["pass",true]'
has   "and it says so" "'checkout' is pass"
is    "the ledger is in order" "$(node "$(dirname "$E")/feature-list-validate.mjs" "$P/feature_list.json" 2>&1; echo $?)" 0
before=$(cat "$P/feature_list.json"); echo five > "$P/src/pay.py"; e pass --feature checkout
is    "a second time, with other code: it has passed when it did" "$rc $([ "$(cat "$P/feature_list.json")" = "$before" ] && echo unchanged)" "0 unchanged"
e run --feature checkout --criterion 1 -- false
is    "a check of a passed feature that fails: the record of that day stays" "$(cat "$P/feature_list.json")" "$before"
has   "but somebody should look" "is pass"

echo "=== a pass with evidence written by hand ==="
echo ok > "$P/.harness-anchor/build.log"
ledger in-progress '"evidence": { "timestamp": "2026-12-23T00:00:00Z", "commit": "'"$(git -C "$P" rev-parse HEAD)"'", "artifacts": [".harness-anchor/build.log"], "notes": "all three" }'
e pass; is "is as good as before" "$rc" 0
ledger in-progress '"evidence": { "timestamp": "2026-12-23T00:00:00Z", "commit": "x", "artifacts": ["reports/none.txt"] }'
e pass; is "if the files are there" "$rc" 3; has "and it says which is not" "reports/none.txt"

echo "=== show ==="
ledger in-progress; e run --criterion 1 -- echo 47 passed; echo three > "$P/src/pay.py"; e show
is    "it only looks" "$rc" 0
has   "each criterion" "2. A card is charged once"; has "what has shown it" "echo 47 passed"; has "and whether that is about this code" "src/pay.py"

echo "# Handoff" > "$P/session-handoff.md"; touch -t 202001010000 "$P/session-handoff.md"
for n in 1 2 3; do e run --criterion $n -- echo 47 passed; done; e pass; e show
has   "a feature that has passed since the last handoff is shown as well" "'checkout' (pass)"
touch "$P/session-handoff.md"; e show; hasnt "an older one is not" "'checkout'"

echo "=== goal ==="
ledger in-progress; e goal
is    "one line to paste" "$(grep -c '' <<< "$out") $(cut -c1-6 <<< "$out")" "1 /goal "
has   "with the criteria" "(2) A card is charged once"; has "what will show that it is reached" "evidence.mjs\" pass --feature checkout"; has "and an end" "stop after"
node -e 'const fs = require("fs"), l = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); l.features[0].done_criteria = Array(40).fill("Works ".repeat(40)); fs.writeFileSync(process.argv[1], JSON.stringify(l))' "$P/feature_list.json"; e goal
if [ "${#out}" -le 4000 ] && [ "${#out}" -gt 100 ]; then ok "never longer than /goal takes: ${#out} characters"; else bad "${#out} characters for /goal"; fi
ledger planned; e goal; is "without an active feature there is no goal" "$rc" 2

echo "=== side by side ==="
ledger in-progress
(cd "$P" && for i in 1 2 3 4 5 6 7 8; do node "$E" run --criterion 1 -- "echo $i" > /dev/null 2>&1 & done; wait)
is    "eight checks at once, and none is lost" "$(get "c.map((c) => c.command.slice(5)).sort().join('')")" 12345678
is    "nor is a lock left behind" "$(find "$P/.harness-anchor" -mindepth 1 ! -name '*.log')" ""

echo "=== files that others have written ==="
printf '{ "features": [' > "$P/feature_list.json"; e run --criterion 1 -- touch "$T/ran"
is    "a ledger that does not parse" "$rc" 2; if [ -e "$T/ran" ]; then bad "it ran first"; else ok "is noticed before the check runs"; fi
printf '\xef\xbb\xbf{\r\n\t"features": [\r\n\t\t{ "id": "checkout", "status": "in-progress", "done_criteria": ["c"], "evidence": "see the wiki" }\r\n\t]\r\n}\r\n' > "$P/feature_list.json"
e run --criterion 1 -- true; is "a byte order mark, tabs, and evidence that is a sentence" "$rc" 0
is    "the sentence is kept as a note" "$(get '[f.evidence.notes, f.evidence.checks.length]')" '["see the wiki",1]'
is    "and so is the indentation" "$(sed -n 2p "$P/feature_list.json")" $'\t"features": ['
ledger planned; e run --criterion 1 -- true; is "no active feature, and none named" "$rc" 2; has "it says what to do" "--feature"
ledger in-progress '"evidence": { "timestamp": "2026-12-23T00:00:00Z", "commit": "x", "artifacts": [], "checks": [ "the tests pass, says Ann", { "criteria": 3, "note": "written by hand" } ], "by": "Ann" }'
e run --criterion 1 -- true
is    "what somebody has written into it stays" "$(get "[c[0], c[1].note, c.length, f.evidence.by]")" '["the tests pass, says Ann","written by hand",3,"Ann"]'
e pass; hasnt "and one number instead of a list is understood" "3 (Works offline)"
mkdir "$P/.harness-anchor/ledger.lock"; touch -t 202001010000 "$P/.harness-anchor/ledger.lock"
e run --criterion 2 -- true; is "a lock that was left behind long ago is no obstacle" "$rc $(get "c.length") $(ls -d "$P"/.harness-anchor/*.lock 2>/dev/null)" "0 3 "

echo "=== outside git ==="
rm -rf "$P/.git"; ledger in-progress; for c in 1 2 3; do e run --criterion $c -- echo "check $c"; done
is    "there is no state of the code to compare" "$(get "['fingerprint' in c[0], 'commit' in c[0]]")" '[false,false]'
echo four > "$P/src/pay.py"; e pass; is "and so no complaint about it" "$rc" 0

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
