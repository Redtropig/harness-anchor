#!/usr/bin/env bash
# Unit test for scripts/evidence.mjs: what it enters into feature_list.json, when it marks a
# feature as pass, and what it says about it. How it runs a command is in evidence-run.sh.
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
edit() { # <JavaScript that changes l, the ledger, or f, the feature checkout>
    node -e 'const fs = require("fs"), l = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); const f = l.features[0]; eval(process.argv[2]); fs.writeFileSync(process.argv[1], JSON.stringify(l, null, 2) + "\n")' "$P/feature_list.json" "$1"
}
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
is    "what is only for the log stays there" "$(get "Object.keys(c[0]).join(' ')")" "criteria asked command exit at commit fingerprint log"
is    "with its command, exit code and criterion" "$(get "[c[0].command, c[0].exit, c[0].criteria]")" '["echo 47 passed",0,[1]]'
is    "the time"              "$(get "Math.abs(Date.now() - Date.parse(c[0].at)) < 60000")" true
is    "the commit"            "$(get "c[0].commit")" "$(git -C "$P" rev-parse --short=12 HEAD)"
is    "the state of the code" "$(get "/^[0-9a-f]{16}\$/.test(c[0].fingerprint)")" true
is    "and the log, which is there" "$(head -1 "$P/$(get "c[0].log")")" "47 passed"
is    "what the schema asks for is there too" "$(get '[f.evidence.checks[0].at.startsWith(f.evidence.timestamp.slice(0, 19)), f.evidence.commit === f.evidence.checks[0].commit, f.evidence.artifacts]')" '[true,true,[]]'
is    "the status is not its business" "$(get f.status)" in-progress
has   "and it says for which" "entered for 'checkout', criterion 1 (Unit tests pass)"; hasnt "without pressing for the others" "Works offline"
is    "the rest of the ledger is as it was" "$(node -e 'const l = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); l.features[0].evidence = null; process.stdout.write(JSON.stringify(l, null, 2) + "\n")' "$P/feature_list.json")" "$before"

first=$(get "c[0].log"); e run --criterion 2 -- echo 47 passed; second=$(get "c[0].log")
is    "the same command again replaces its earlier result, and still shows what it showed" "$(get "[c.map((c) => c.criteria), '$second' !== '$first']")" '[[[1,2]],true]'
e run --feature checkout -- echo 47 passed
is    "also if no criterion is named" "$(get "[c.map((c) => c.criteria), c[0].log !== '$second']")" '[[[1,2]],true]'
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
ledger in-progress; (cd "$P/web" && node "$E" run --criterion 1 -- ls > /dev/null 2>&1); (cd "$P/src" && node "$E" run --criterion 2 -- ls > /dev/null 2>&1)
is    "the same command in two folders is two checks" "$(get "c.map((c) => [c.dir, c.criteria])")" '[["web",[1]],["src",[2]]]'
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

echo "=== the log ==="
ledger in-progress
name() { e run -- "$1"; sed -n 's/.*output in \.harness-anchor\/\(.*\)-2[0-9]*T[0-9]*Z.*/\1/p' <<< "$out"; }
is    "a log is named after what was run" "$(name 'echo hi there')" "echo-hi-there"
is    "and not after its environment"      "$(name 'env A=1 B="x" echo hi')" "echo-hi"
is    "or the shell around it"             "$(name "sh -c 'echo hi'")" "echo-hi"
is    "whatever that is"                   "$(name ': ???')" "check"

echo "=== note and add ==="
ledger in-progress
e note --criterion 2 "Charged a test card twice in a row: one booking"
is    "what somebody has looked at" "$(get "[c[0].criteria, c[0].note, 'exit' in c[0]]")" '[[2],"Charged a test card twice in a row: one booking",false]'
is    "is about a state of the code as well" "$(get "/^[0-9a-f]{16}\$/.test(c[0].fingerprint)")" true
hasnt "which is all there is to say" "in place of"
e note --criterion 2 "Charged it twice in a row: one booking"; is "a second note replaces the first" "$(get "c.map((c) => c.note)")" '["Charged it twice in a row: one booking"]'
has   "and it says what is gone" "Charged a test card twice in a row: one booking"
e note --criterion 1 "A report opens in Preview" --feature reports; is "an option after the text is an option" "$(get "[c.length, l.features[1].evidence.checks[0].note]")" '[1,"A report opens in Preview"]'
e note "Something"; is "a note has to say what for" "$rc" 2
e note --criterion 2; is "and what was seen" "$rc" 2
ledger in-progress; before=$(cat "$P/feature_list.json")
e run --log-only --feature checkout --criterion 1 --criterion 3 -- echo 48 passed; log=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)
is    "--log-only leaves the ledger alone" "$(cat "$P/feature_list.json")" "$before"
e run --log-only --feature checkout --criterion 2 -- false; failed=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)
e add "$log" "$failed"
is    "add enters what such a log says" "$(get "c.map((c) => [c.command, c.criteria, c.log === '$log'])")" '[["echo 48 passed",[1,3],true]]'
has   "but not a failure" "because it failed: \`false\`"; is "which its exit code says as well" "$rc" 3
ledger in-progress; e run --criterion 2 -- echo 48 passed; late=$(get "c[0].at"); e add "$log"
is    "a log that is older than what is there adds its criteria and nothing else" "$(get "c.map((c) => [c.criteria, c.at === '$late'])")" '[[[1,2,3],true]]'
e add "$log" --criterion 9; is "add knows how many criteria there are" "$rc" 2
ledger in-progress; e add "$log" .harness-anchor/none.log; is "one log that is not there, and none is entered" "$rc $(get f.evidence)" "2 null"
edit 'l.features[1].status = "in-progress"'; e run --log-only --feature reports --criterion 1 -- echo opened; third=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1); edit 'l.features.pop()'; e add "$log" "$third"
is "nor if one is for a feature that is gone" "$rc $(get f.evidence)" "2 null"; hasnt "and it does not say that one was" "entered for"; ledger in-progress
flag="$T/flag"; rm -f "$flag"; e run --criterion 2 -- test ! -e "$flag"; touch "$flag"; e run --log-only --criterion 2 -- test ! -e "$flag"
e add "$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)"; is "a check that a reviewer saw fail takes its earlier success with it" "$(get c)" '[]'; has "and it says that" "earlier result"
touch "$flag"; e run --log-only --criterion 2 -- test ! -e "$flag"; log2=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1); rm "$flag"; e run --criterion 2 -- test ! -e "$flag"; e add "$log2"
is    "but not one that was seen after it" "$(get c.length)" 1
ledger in-progress; e run --log-only --criterion 2 -- echo charged; other=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)
ledger in-progress; edit 'f.done_criteria.unshift("A refund is booked once")'; e add "$other"; is "a criterion that has another number since then keeps its evidence" "$(get "c.map((c) => c.criteria)")" '[[3]]'
ledger in-progress; edit 'f.done_criteria[1] = "A card is charged at most twice"'; e add "$other"; is "one that says something else is not shown by it" "$rc $(get f.evidence)" "3 null"; has "which it says" "criterion 2"
e add --criterion 2 "$other"; is "unless somebody says so" "$(get "c.map((c) => c.criteria)")" '[[2]]'
ledger in-progress
e add "$log"; e run --log-only --feature checkout -- echo ready; e add "$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)"
is    "nor what is for no criterion" "$rc $(get c.length)" "0 1"; has "which it says" "for no criterion"
echo "47 passed" > "$P/.harness-anchor/typed.log"; e add --criterion 1 .harness-anchor/typed.log
is    "nor a file that no check has written" "$rc" 2
printf '[evidence] {"command": "true", ' > "$P/.harness-anchor/cut.log"; e add --criterion 1 .harness-anchor/cut.log
is    "nor one that is cut off" "$rc" 2; hasnt "which is no reason for a stack trace" "at JSON.parse"

# A reviewer looks at something, and it is entered later, when somebody may have gone on working.
ledger in-progress; before=$(cat "$P/feature_list.json"); e note --log-only --criterion 2 "Charged a card twice: one booking"; seen=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1)
is    "a note can wait in a log as well" "$rc $([ "$(cat "$P/feature_list.json")" = "$before" ] && echo unchanged) $(head -1 "$P/$seen")" "0 unchanged Charged a card twice: one booking"
echo later > "$P/src/pay.py"; e add "$seen"; is "and is entered from there" "$rc $(get "c.map((c) => [c.criteria, c.note])")" '0 [[[2],"Charged a card twice: one booking"]]'
e run --criterion 1,3 -- true; hasnt "with the code of the moment when it was seen" "can mark it"; e pass; is "so it does not count for what was changed after that" "$rc" 3; has "which it says" "criterion 2: src/pay.py has changed since this was seen"
git -C "$P" checkout -q src/pay.py; e note --log-only --feature nope --criterion 1 "x"; is "for a feature that is not there: refused" "$rc" 2
e run --log-only --criterion 1 -- 'echo more >> src/pay.py'; changed=$(grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1); git -C "$P" checkout -q src/pay.py; ledger in-progress; e add "$changed"
is    "nor does add take a check that has changed the code" "$rc $(get f.evidence)" "3 null"; has "which it says, with the file" "src/pay.py"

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

for command in pass show goal; do e $command reports; is "$command reports, without --feature: refused" "$rc" 2; has "with the way to say it" "--feature reports"; done
is    "and nothing is marked" "$(cat "$P/feature_list.json")" "$before"

echo "=== a pass, and what was checked when ==="
ledger in-progress; e run --criterion 1,2,3 -- true; echo six > "$P/src/pay.py"; e run --criterion 1,2 -- echo now
hasnt "with one criterion out of date, it does not promise that pass can mark it" "can mark it"
e run --criterion 3 -- echo now; e pass; is "a newer check of the same criterion is enough" "$rc" 0
ledger in-progress; edit 'f.done_criteria = []'; e pass; is "without criteria nothing says when it is done" "$rc" 3
ledger in-progress; edit 'l.features[1].status = "in-progress"'; e pass; is "two active features, and none named" "$rc" 2; has "it says how to name one" "--feature <id>"
# Two checks that write a report, with the time in it, which git neither tracks nor ignores.
report='date +%s%N > report.xml; echo $RANDOM$RANDOM >> report.xml'
ledger in-progress; for c in 1 2 3; do e run --criterion $c -- "$report; echo $c"; done; hasnt "what a check writes is no change of the code" "changed while it ran"
has   "but it is named" "wrote report.xml, which git does not track"
e pass; is "and does not outdate the checks before it" "$rc" 0; has "which is said, too" "apart from files that git does not track, which are taken for output of a check"
ledger in-progress; e run --criterion 1,2,3 -- true; hasnt "without such a file there is nothing to say" "git does not track"; e pass; hasnt "neither when it passes" "apart from"
ledger in-progress; for c in 1 2 3; do e run --log-only --criterion $c -- "$report; echo $c"; grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1; done > "$T/logs"
# shellcheck disable=SC2046
e add $(sort -r "$T/logs"); e pass; is "the same with logs that are added later, in any order" "$rc" 0
echo later >> "$P/report.xml"; ledger in-progress; for c in 1 2; do e run --criterion $c -- "$report; echo $c"; done; echo seven > "$P/src/pay.py"; e run --criterion 3 -- "$report"; e pass
is    "but a change of the code in between does" "$rc" 3; has "for both of them" "criterion 2"
ledger in-progress; e run --criterion 1,2,3 -- "echo '# more' >> src/pay.py"; is "a check that changes the code is not entered" "$rc $(get f.evidence)" "0 null"; e pass; is "so nothing passes on it" "$rc" 3
for c in 1 2; do e run --criterion 1,2,3 -- "echo formatted > src/pay.py"; done; e pass; is "but one that finds nothing left to change is" "$rc" 0
rm "$P/report.xml"; ledger in-progress; for c in 1 2 3; do e run --criterion $c -- "$report; echo $c"; done; rm "$P/report.xml"; e pass; is "reports may be removed when all is checked" "$rc" 0
echo stays > "$P/notes.txt"; ledger in-progress; e run --criterion 1,2,3 -- true; rm "$P/notes.txt"; e pass; has "a file that git never knew cannot be named" "perhaps a file that git does not track"
git -C "$P" checkout -q src/pay.py; echo '{ "currency": "EUR" }' > "$P/config.json"; git -C "$P" add -A; git -C "$P" commit -qm config
echo 'currency: EUR' > "$P/new.yml"; ledger in-progress; e run --criterion 1 -- grep EUR new.yml; e run --criterion 2 -- "echo 'currency: USD' > new.yml"; has "nor is a new file with settings taken for output" "changed while it ran: new.yml"; is "and what has written it shows nothing" "$(get "c.map((c) => c.criteria)")" '[[1]]'; rm "$P/new.yml"
ledger in-progress; e run --criterion 1 -- grep EUR config.json; e run --criterion 2 -- "echo '{ \"currency\": \"USD\" }' > config.json"; has "a file that git tracks may have been changed by somebody else" "changed while it ran: config.json"
e run --criterion 2,3 -- true; e pass; is "and what was shown before is out of date" "$rc" 3; has "by name" "criterion 1: config.json has changed since"; git -C "$P" checkout -q config.json
# Two features, checked in turns, each check with a report of its own.
ledger in-progress; edit 'f.done_criteria.pop(); l.features[1].status = "in-progress"; l.features[1].done_criteria.push("It prints")'
for x in "checkout 1 a" "reports 1 b" "checkout 2 c" "reports 2 d"; do read -r f n r <<< "$x"; e run --log-only --feature "$f" --criterion "$n" -- "date +%s%N > $r.xml"; grep -o '\.harness-anchor/[^ ]*\.log' <<< "$out" | head -1; done > "$T/logs"
# shellcheck disable=SC2046
e add $(cat "$T/logs"); e pass --feature checkout; one=$rc; e pass --feature reports; is "checks of two features in turns do not outdate each other" "$one $rc" "0 0"; rm "$P"/[abcd].xml

echo "=== two ledgers that were merged ==="
twice='const at = "2020-01-01T00:00:00.000Z"; f.evidence.checks.push({ ...f.evidence.checks[0], at, criteria: [2], asked: undefined })'
ledger in-progress; e run --criterion 1 -- echo merged; edit "$twice"; e run --criterion 3 -- echo merged; is "a check that is there twice is one afterwards" "$(get "c.map((c) => c.criteria)")" '[[1,2,3]]'
ledger in-progress; e note --criterion 2 "Ann: opened in Preview"; edit 'f.evidence.checks.push({ ...f.evidence.checks[0], note: "Bob: opened in Acrobat" })'; e note --criterion 2 "both"
is    "a note that is there twice as well" "$(get "c.map((c) => c.note)")" '["both"]'; has "and it says what is gone" "Ann: opened in Preview"; has "all of it" "Bob: opened in Acrobat"
flag="$T/flag"; ledger in-progress; e run --criterion 1 -- test ! -e "$flag"; edit "$twice"; touch "$flag"; e run --criterion 1 -- test ! -e "$flag"; rm "$flag"; is "and if it fails, neither is left" "$(get c)" '[]'

echo "=== the criteria change ==="
ledger in-progress; e run --criterion 1 -- echo 47 passed; edit 'f.done_criteria.unshift("No refund is booked twice")'; e show
is    "evidence goes with the text of a criterion" "$(sed -n '/^2\. Unit tests pass/{n;p;}' <<< "$out" | grep -c 47)" 1
e run --criterion 2 -- echo 47 passed; is "and a check that is run again shows what it showed, not its old number" "$(get "c.map((c) => c.criteria)")" '[[2]]'
e pass; has "what is new has no evidence" "1 (No refund is booked twice)"
edit 'f.done_criteria[1] = "Unit tests pass, most of them"'; e show; hasnt "nor has what says something else now" "47 passed"
ledger in-progress; edit 'f.done_criteria = [{ text: "It parses", met: false }]'; e run --criterion 1 -- true; e pass; is "criteria of another shape than the schema asks for" "$rc" 0

ledger in-progress; for c in 1 2 3; do e run --criterion $c -- echo $c; done; edit 'delete f.evidence.checks[1].fingerprint'; e pass; is "a check that does not say which code it was made with" "$rc" 0; has "is taken as it is, and that is said" "cannot be told for all of it"

echo "=== what has changed ==="
ledger in-progress; git -C "$P" add -A; git -C "$P" commit -qm now; for f in a b c d; do echo $f > "$P/src/$f.py"; done; git -C "$P" add -A; git -C "$P" commit -qm four
e run --criterion 1,2,3 -- true; git clone -q "$P" "$T/fresh"; cp "$P/feature_list.json" "$T/fresh/"; echo x >> "$T/fresh/src/b.py"; echo "# Shop?" > "$T/fresh/README.md"
IN="$T/fresh" e pass; has "in a new checkout every file is new, but only the one that differs is named" "criteria 1, 2, 3: src/b.py has changed since"
git -C "$T/fresh" checkout -q src/b.py; rm "$T/fresh/src/c.py"; IN="$T/fresh" e pass; has "or the one that is gone" "criteria 1, 2, 3: src/c.py has changed since"
git -C "$P" rm -qr src/[abcd].py; git -C "$P" commit -qm none
ledger in-progress; edit 'f.scope_paths = ["src", null, 7, ""]'; e run --criterion 1 -- true; is "a scope with something else than paths in it" "$rc $(get "c[0].scope.paths")" '0 ["src"]'

echo "=== a pass with evidence written by hand ==="
echo ok > "$P/.harness-anchor/build.log"
hand='"evidence": { "timestamp": "2026-12-23T00:00:00Z", "commit": "x", "artifacts": [".harness-anchor/build.log"], "notes": "Open gap: nobody has tried an empty cart" }'
ledger in-progress "$hand"; e pass; is "it does not say what it is for, so whoever marks the feature has to" "$rc" 3; has "with a check or a note" "note --criterion"
for c in 1 2 3; do e note --criterion $c "Tried it"; done; e pass; is "and then it is pass" "$rc" 0
ledger pass "$hand"; e pass --feature checkout; is "one that has passed on it stays as it is" "$rc" 0
ledger pass "${hand/build.log/none.log}"; e pass --feature checkout; is "also where its files are not, such as in a new checkout" "$rc" 0
e run --feature checkout --criterion 1 -- true; e pass --feature checkout; is "nor does one new check make the rest of it worthless" "$rc" 0
ledger in-progress "${hand/build.log/none.log}"; for c in 1 2 3; do e note --criterion $c "Tried it"; done; e pass
is    "a file that is named and is not there" "$rc" 3; has "is asked for when it is marked" "none.log"

echo "=== show ==="
ledger in-progress; e run --criterion 1 -- echo 47 passed; echo three > "$P/src/pay.py"; e show
is    "it only looks" "$rc" 0
has   "each criterion" "2. A card is charged once"; has "what has shown it" "echo 47 passed"; has "and whether that is about this code" "src/pay.py"

echo "# Handoff" > "$P/session-handoff.md"; touch -t 202001010000 "$P/session-handoff.md"
for n in 1 2 3; do e run --criterion $n -- echo 47 passed; done; e pass; e show
has   "a feature that has passed since the last handoff is shown as well" "'checkout' (pass)"
touch "$P/session-handoff.md"; e show; hasnt "an older one is not" "'checkout'"
ledger in-progress; e run --criterion 1,2,3 -- true; node -e 'setTimeout(() => {}, 1050 - Date.now() % 1000)'; touch "$P/session-handoff.md"; e pass; e show
has   "one that has passed in the same second, but later, is" "'checkout' (pass)"
ledger blocked; edit 'f.blockedReason = "finance compares the export"'; e show; has "a feature that waits is shown with what it waits for" "'checkout' (blocked): finance compares the export"
edit 'l.features[1].status = "in-progress"'; for c in 1 2 3; do e note --feature checkout --criterion $c "finance has compared it"; done; e pass --feature checkout
is    "when the answer is there, it can pass, and waits for nothing any more" "$(get "[f.status, 'blockedReason' in f]")" '["pass",false]'
ledger blocked; e show; has "if nothing says what for, that is shown" "'checkout' (blocked): no blockedReason"

echo "=== goal ==="
ledger in-progress; e goal
is    "one line to paste" "$(grep -c '' <<< "$out") $(cut -c1-6 <<< "$out")" "1 /goal "
has   "with the criteria" "(2) A card is charged once"; has "what will show that it is reached" "evidence.mjs\" pass --feature checkout"; has "and an end" "stop after"
node -e 'const fs = require("fs"), l = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); l.features[0].done_criteria = Array(40).fill("Works ".repeat(40)); fs.writeFileSync(process.argv[1], JSON.stringify(l))' "$P/feature_list.json"; e goal
if [ "${#out}" -le 4000 ] && [ "${#out}" -gt 100 ]; then ok "never longer than /goal takes: ${#out} characters"; else bad "${#out} characters for /goal"; fi
ledger planned; e goal; is "without an active feature there is no goal" "$rc" 2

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

echo "=== old logs ==="
ledger in-progress; e run --criterion 1 -- echo named; log=$(get "c[0].log" | tr -d '"')
for f in "$log" .harness-anchor/npm-test-20250101T000000Z.log .harness-anchor/npm-test-20250101T000000Z-2.log .harness-anchor/mine.log; do echo x >> "$P/$f"; touch -t 202501010000 "$P/$f"; done
ln -s gone-by-now "$P/.harness-anchor/a-check-20250101T000000Z.log" 2>/dev/null   # as if another check had just removed it
e run --criterion 2 -- echo another; is "another check may be clearing them away as well" "$rc $(get "c.length")" "0 2"
rm -f "$P/.harness-anchor/a-check-20250101T000000Z.log"
if [ -e "$P/$log" ] && [ -e "$P/.harness-anchor/mine.log" ]; then ok "a log that the ledger names stays, however old, and so does a file of somebody else"; else bad "gone: $(ls "$P/.harness-anchor")"; fi
left=$(find "$P/.harness-anchor" -name '*20250101*')
if [ -n "$left" ]; then bad "still there: $left"; else ok "those of checks that are more than a month old and in no ledger go"; fi

echo "=== two branches ==="
# Each finishes a feature of its own. What this script writes stays where it was, so git can put them together.
ledger planned; git -C "$P" add -A; git -C "$P" commit -qm "two features are planned"
for who in ann:checkout:0 ben:reports:1; do IFS=: read -r branch id n <<< "$who"
    git -C "$P" switch -qc "$branch" main; edit "l.features[$n].status = 'in-progress'"; echo "$id" > "$P/src/$id.py"; git -C "$P" add -A
    e run --criterion 1 -- echo "the check of $id"; [ "$n" = 1 ] || e run --criterion 2,3 -- echo "the others"
    e pass; is "$branch has finished $id" "$rc" 0; git -C "$P" add -A; git -C "$P" commit -qm "$id"
done
git -C "$P" switch -q main; git -C "$P" merge -q ann > /dev/null 2>&1; out=$(git -C "$P" merge ben 2>&1); rc=$?
is "both go together without a conflict in the ledger" "$rc $(get "l.features.map((f) => [f.id, f.status, f.evidence.checks.length])")" '0 [["checkout","pass",2],["reports","pass",1]]'

echo "=== an old Node ==="
echo 'delete Array.prototype.at; delete Object.getPrototypeOf(Uint8Array.prototype).at;' > "$T/old.cjs"
old="$T/old.cjs"; ! command -v cygpath >/dev/null 2>&1 || old=$(cygpath -m "$old")   # nobody translates a path inside this variable
export NODE_OPTIONS="--require $old"; ledger in-progress; e run --criterion 1 -- touch "$T/ran-on-old"; unset NODE_OPTIONS
is  "it is refused" "$rc" 2; has "with the version that is needed" "needs Node"; if [ -e "$T/ran-on-old" ]; then bad "but the check ran first"; else ok "before anything has run"; fi

echo "=== outside git ==="
rm -rf "$P/.git"; ledger in-progress; for c in 1 2 3; do e run --criterion $c -- echo "check $c"; done
is    "there is no state of the code to compare" "$(get "['fingerprint' in c[0], 'commit' in c[0]]")" '[false,false]'
echo four > "$P/src/pay.py"; e show; has "which show says" "cannot be told"; e pass; is "and so no complaint about it" "$rc" 0
hasnt "but no claim either" "with the code as it is now"; has "it says that nobody can tell" "cannot be told"

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
