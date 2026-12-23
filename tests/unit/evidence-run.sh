#!/usr/bin/env bash
# Unit test for scripts/evidence.mjs run: how it runs a command, whatever that prints, leaves
# running or writes, and what becomes of the ledger meanwhile. What it enters is in evidence.sh.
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
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WINDOWS=1 ;; *) WINDOWS=0 ;; esac

T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
P="$T/shop & co"; mkdir -p "$P/src" "$P/web" "$T/tmp"
export TMPDIR="$T/tmp" TMP="$T/tmp" TEMP="$T/tmp"
git init -q -b main "$P"; printf '.harness-anchor/\n' > "$P/.gitignore"; echo one > "$P/src/pay.py"; echo '{}' > "$P/web/index.js"
ledger() { # [<how many features next to it>]
    node -e '
const text = "word ".repeat(60);
const more = Array.from({ length: Number(process.argv[2] ?? 0) }, (_, i) => ({ id: `f${i}`, name: text, description: text, status: "planned", done_criteria: [text], evidence: null }));
const own = { id: "checkout", name: "Checkout", description: "d", status: "in-progress", done_criteria: ["Unit tests pass", "A card is charged once", "Works offline"], evidence: null };
require("fs").writeFileSync(process.argv[1], JSON.stringify({ project: "shop", features: [own, ...more] }, null, 2) + "\n");' "$P/feature_list.json" "${1:-0}"
}
ledger; git -C "$P" add -A; git -C "$P" commit -qm start
e() { out=$(cd "${IN:-$P}" && node "$E" "$@" 2>&1); rc=$?; }
get() { # <JavaScript about f, the feature checkout, and c, its checks>
    node -e 'const l = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); const f = l.features.find((f) => f.id === "checkout"); const c = f.evidence?.checks ?? []; const v = eval(process.argv[2]); console.log(typeof v === "string" ? v : JSON.stringify(v))' "$P/feature_list.json" "$1" 2>/dev/null
}
edit() { # <JavaScript that changes f, the feature checkout>
    node -e 'const fs = require("fs"), l = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); const f = l.features[0]; eval(process.argv[2]); fs.writeFileSync(process.argv[1], JSON.stringify(l, null, 2) + "\n")' "$P/feature_list.json" "$1"
}

echo "=== what a command prints ==="
echo needle > "$P/src/hay.py"
if [ "$WINDOWS" -eq 0 ]; then e run -- 'echo one; echo two > /dev/stderr; echo three'; is "a script may open /dev/stderr anew" "$(head -3 <<< "$out" | paste -sd ' ' -)" "one two three"; fi
e run -- "head -c 3000000 /dev/zero | tr '\\0' x; echo; echo end"; is "three megabytes arrive whole" "$(head -1 <<< "$out" | wc -c | tr -d ' ') $(sed -n 2p <<< "$out")" "3000001 end"
e run -- grep -rn needle . ; is "a search does not find its own output" "$(grep -c 'hay.py:1:needle' <<< "$out")" 1
(cd "$P" && node "$E" run --criterion 1 -- seq 1 200000) | head -1 > /dev/null; is "whoever reads the output may have seen enough" "$(get c.length)" 1
start=$SECONDS; out=$(cd "$P" && exec 3< <(sleep 6) && node "$E" run -- 'cat; echo read' 2>&1 <&3); is "a command that reads finds nothing to read" "$(head -1 <<< "$out")" read
if [ $((SECONDS - start)) -lt 5 ]; then ok "and does not wait for more"; else bad "it has waited for the input of its caller"; fi
e run --criterion 1 -- 'seq 1 200000 | head -1'; is "a reader that stops early makes the pipe fail" "$rc" 141; has "and it says why" "stopped reading"
rm "$P/src/hay.py"

echo "=== while it runs, and if it is stopped ==="
ledger
(cd "$P" && exec node "$E" run --criterion 2 -- "echo first; sleep 9") > "$T/out" & pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.3; ! grep -q first "$T/out" || break; done
if grep -q first "$T/out" && kill -0 "$pid"; then ok "output is shown while the command runs"; else bad "nothing is shown before the end"; fi
kill "$pid"; wait "$pid" 2>/dev/null; rc=$?; out=$(cat "$T/out")
if [ "$rc" -ne 0 ]; then ok "a check that is stopped is no success"; else bad "a stopped check ends with 0"; fi
is    "and is not entered" "$(get c.length)" 0
log=$(find "$P/.harness-anchor" -name 'echo-first*' | head -1)
if [ -n "$log" ]; then e add "$log"; is "nor can its log be" "$rc" 2; fi
e run --criterion 1 -- 'echo more >> src/pay.py'; has "a file of the code that changes meanwhile is named" "changed while it ran: src/pay.py"
git -C "$P" checkout -q src/pay.py

echo "=== what a command leaves running ==="
ledger
tick="while :; do echo tick; sleep 0.2; done"
start=$SECONDS; e run --criterion 1 -- "($tick) & echo \$! > '$T/pid'; echo started"; took=$((SECONDS - start)); sleep 1
if [ "$took" -lt 6 ]; then ok "a server is not waited for"; else bad "a server that is left running: $took s"; fi
if [ "$WINDOWS" -eq 0 ]; then if kill -0 "$(cat "$T/pid")" 2>/dev/null; then ok "and goes on, also when it prints something"; else bad "it has ended at its next line"; fi; fi
kill "$(cat "$T/pid")" 2>/dev/null
is    "the check is entered" "$(get c.length)" 1
# One that ends at the very moment when it is given up. Some of these used to hang for ever.
for d in 0.93 0.95 0.97 0.98 0.99 1.0 1.01 1.02 1.03 1.05; do for _ in 1 2 3; do (cd "$P" && exec node "$E" run -- "sleep $d & echo x") > /dev/null 2>&1 & echo $!; done; done > "$T/pids"
left() { while read -r pid; do ! kill -0 "$pid" 2>/dev/null || echo "$pid"; done < "$T/pids"; }
for _ in $(seq 1 80); do [ -n "$(left)" ] || break; sleep 0.5; done   # a slow machine needs a while for thirty
hung=$(left | wc -l | tr -d ' '); for pid in $(left); do kill -9 "$pid"; done
is    "thirty that end about a second after the command: none hangs" "$hung" 0

echo "=== where it is run ==="
ledger
IN="$P/web" e run --criterion 1 -- 'test -f index.js && pwd'
is    "the command runs where you are" "$rc" 0
is    "which is noted if it is not the folder of the project" "$(get "c[0].dir")" web
IN="$P/web" e show; has "and shown" "\`test -f index.js && pwd\` in web/, exit 0"
is    "the logs of a project are in one place" "$(ls "$P/web/.harness-anchor" 2>/dev/null)$(get "c[0].log.startsWith('.harness-anchor/')")" true
is    "no temporary file is left behind" "$(ls "$T/tmp")" ""
mkdir "$T/plain"; IN="$T/plain" e run -- echo fine; is "a folder that is no project: it runs" "$rc" 0
is    "and nothing is left in it" "$(ls -A "$T/plain")" ""
is    "the output is somewhere else" "$(head -1 "$(sed -n 's/^\[evidence\] exit 0, output in //p' <<< "$out")")" fine
IN="$T/plain" e run --criterion 1 -- echo fine; is "but there is nothing to enter it into" "$rc" 2
if [ "$WINDOWS" -eq 0 ]; then TMPDIR="$T/no/such" e run -- echo fine; is "a TMPDIR that is not there is no obstacle" "$rc $(head -1 <<< "$out")" "0 fine"; fi
for _ in 1 2 3 4; do (cd "$P" && node "$E" run --log-only -- echo same > /dev/null 2>&1) & done; wait
is    "checks of the same name in the same second have a log each" "$(find "$P/.harness-anchor" -name 'echo-same-*' | wc -l | tr -d ' ')" 4
if [ "$WINDOWS" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
    before=$(cat "$P/feature_list.json"); chmod a-w "$P/feature_list.json"; e note --criterion 1 "seen"; chmod u+w "$P/feature_list.json"
    is "a ledger that is read-only stays as it is" "$rc $([ "$(cat "$P/feature_list.json")" = "$before" ] && echo unchanged)" "2 unchanged"
    chmod -R a-w "$P"; e run --criterion 1 -- 'echo fine; exit 0'; chmod -R u+w "$P"
    is "in a project one cannot write to, the exit code is still that of the command" "$rc" 0
    has "and it says that nothing is entered" "not entered"; hasnt "and not that something is" "entered for"
fi

echo "=== the ledger, while a check runs ==="
ledger
(cd "$P" && node "$E" run --criterion 1 -- 'sleep 1.5; echo 47 passed') > "$T/out" 2>&1 & pid=$!
sleep 0.8; edit 'f.done_criteria.unshift("A refund is booked once")'; wait "$pid"; rc=$?; out=$(cat "$T/out")
is    "a criterion that has become another one: the check is not entered" "$(get c.length) $rc" "0 0"
has   "and it says so" "criterion 1"; has "with the way to enter it" "add --criterion"
ledger
(cd "$P" && node "$E" run --criterion 3 -- 'sleep 1.5; echo 47 passed') > "$T/out" 2>&1 & pid=$!
sleep 0.8; edit 'f.done_criteria.pop()'; wait "$pid"; rc=$?; out=$(cat "$T/out")
is    "nor for one that is gone" "$(get c.length) $rc" "0 0"
ledger 300
(cd "$P" && for i in 1 2 3 4 5 6 7 8 9 10 11 12; do node "$E" run --criterion 1 -- "echo $i" > "$T/out.$i" 2>&1 & done; wait)
out=$(cat "$T"/out.*); hasnt "twelve checks at once: none finds a ledger that is half written" "not valid JSON"
is    "and none is lost" "$(get "c.map((c) => Number(c.command.slice(5))).sort((a, b) => a - b).join(' ')")" "1 2 3 4 5 6 7 8 9 10 11 12"
is    "nor is a lock left behind, or half a ledger" "$(find "$P/.harness-anchor" -mindepth 1 ! -name '*.log')" ""
if [ "$WINDOWS" -eq 0 ]; then
    before=$(cksum < "$P/feature_list.json"); (cd "$P" && ulimit -f 8 && node "$E" note --criterion 2 "seen") > /dev/null 2>&1
    is "a disk that is full leaves the ledger as it was" "$(cksum < "$P/feature_list.json")" "$before"
    ln -s "$P/feature_list.json" "$T/link.json"; mv "$P/feature_list.json" "$T/real.json"; ln -s "$T/real.json" "$P/feature_list.json"
    e note --criterion 2 "seen"; if [ -L "$P/feature_list.json" ] && grep -q '"seen"' "$T/real.json"; then ok "a ledger that is a link stays one"; else bad "the link has become a file"; fi
fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
