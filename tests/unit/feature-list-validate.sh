#!/usr/bin/env bash
# Unit test for scripts/feature-list-validate.mjs — the schema's two blind spots: feature
# `id` uniqueness (draft-07 cannot express per-field uniqueness) and whether the evidence
# behind a "pass" is there. Covers default (whole-file) mode, --check candidate mode,
# error paths, the -N suggestion, and read-only.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
VALIDATE="$PLUGIN_ROOT/scripts/feature-list-validate.mjs"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# expect_exit <label> <expected-code> <actual-code>
expect_exit() {
    if [ "$2" = "$3" ]; then ok "$1 (exit $3)"; else bad "$1 — expected exit $2, got $3"; fi
}

UNIQUE="$TMP/unique.json"
cat > "$UNIQUE" <<'JSON'
{ "project": "p", "features": [
  { "id": "cli-parser", "name": "A", "description": "d", "status": "in-progress", "done_criteria": ["x"] },
  { "id": "engine-init", "name": "B", "description": "d", "status": "planned", "done_criteria": ["x"] },
  { "id": "logging", "name": "C", "description": "d", "status": "planned", "done_criteria": ["x"] }
] }
JSON

DUP="$TMP/dup.json"
cat > "$DUP" <<'JSON'
{ "project": "p", "features": [
  { "id": "parser", "name": "A", "description": "d", "status": "planned", "done_criteria": ["x"] },
  { "id": "parser", "name": "B", "description": "d", "status": "in-progress", "done_criteria": ["x"] },
  { "id": "auth", "name": "C", "description": "d", "status": "planned", "done_criteria": ["x"] },
  { "id": "auth", "name": "D", "description": "d", "status": "planned", "done_criteria": ["x"] }
] }
JSON

# ---- default mode ----
node "$VALIDATE" "$UNIQUE" >/dev/null 2>&1
expect_exit "unique file passes" 0 "$?"

out=$(node "$VALIDATE" "$DUP" 2>&1); rc=$?
expect_exit "duplicate file rejected" 3 "$rc"
grep -q "parser" <<< "$out" && ok "names the duplicated id 'parser'" || bad "did not name 'parser' (got: $out)"
grep -q "auth" <<< "$out" && ok "names the duplicated id 'auth'" || bad "did not name 'auth'"

# ---- --check candidate mode ----
node "$VALIDATE" --check brand-new "$UNIQUE" >/dev/null 2>&1
expect_exit "--check free id passes" 0 "$?"

out=$(node "$VALIDATE" --check cli-parser "$UNIQUE" 2>&1); rc=$?
expect_exit "--check taken id rejected" 3 "$rc"
grep -q "cli-parser-2" <<< "$out" && ok "--check suggests a free id (cli-parser-2)" || bad "no suggestion (got: $out)"

# trailing -N suffix bumps rather than stacks
SUFFIXED="$TMP/suffixed.json"
cat > "$SUFFIXED" <<'JSON'
{ "project": "p", "features": [
  { "id": "parser", "name": "A", "description": "d", "status": "planned", "done_criteria": ["x"] },
  { "id": "parser-2", "name": "B", "description": "d", "status": "planned", "done_criteria": ["x"] }
] }
JSON
out=$(node "$VALIDATE" --check parser "$SUFFIXED" 2>&1)
grep -q "parser-3" <<< "$out" && ok "--check bumps past existing -N (suggests parser-3)" || bad "expected parser-3 suggestion (got: $out)"

# ---- error paths ----
node "$VALIDATE" "$TMP/missing.json" >/dev/null 2>&1
expect_exit "missing file (default) errors" 1 "$?"

node "$VALIDATE" --check anything "$TMP/missing.json" >/dev/null 2>&1
expect_exit "missing file (--check) is free" 0 "$?"

printf '{not json' > "$TMP/bad.json"
node "$VALIDATE" "$TMP/bad.json" >/dev/null 2>&1
expect_exit "invalid JSON errors" 1 "$?"

node "$VALIDATE" --check >/dev/null 2>&1
expect_exit "--check without id is a usage error" 1 "$?"

# ---- read-only: validating must not mutate the file ----
before=$(shasum "$DUP" | awk '{print $1}')
node "$VALIDATE" "$DUP" >/dev/null 2>&1 || true
after=$(shasum "$DUP" | awk '{print $1}')
if [ "$before" = "$after" ]; then ok "read-only (file byte-identical after run)"; else bad "validator mutated the file"; fi

# ---- archive-aware (v0.9.0): feature_archive.json shares the id namespace ----
ARCHD="$TMP/archd"; mkdir -p "$ARCHD"
cat > "$ARCHD/feature_list.json" <<'JSON'
{ "project": "p", "features": [
  { "id": "parser", "name": "A", "description": "d", "status": "in-progress", "done_criteria": ["x"] },
  { "id": "auth", "name": "B", "description": "d", "status": "planned", "done_criteria": ["x"] }
] }
JSON
cat > "$ARCHD/feature_archive.json" <<'JSON'
{ "project": "p", "features": [
  { "id": "auth", "name": "OLD", "description": "d", "status": "pass", "done_criteria": ["x"],
    "evidence": { "timestamp": "2026-01-01T00:00:00Z", "commit": "aaa", "artifacts": ["a.log"] },
    "createdAt": "2026-01-01T00:00:00Z", "completedAt": "2026-01-02T00:00:00Z" },
  { "id": "old-thing", "name": "O", "description": "d", "status": "pass", "done_criteria": ["x"],
    "evidence": { "timestamp": "2026-01-01T00:00:00Z", "commit": "bbb", "artifacts": ["b.log"] },
    "createdAt": "2026-01-01T00:00:00Z", "completedAt": "2026-01-03T00:00:00Z" }
] }
JSON

out=$(node "$VALIDATE" "$ARCHD/feature_list.json" 2>&1); rc=$?
expect_exit "hot∩archive collision rejected" 3 "$rc"
grep -q "auth" <<< "$out" && ok "collision names 'auth'" || bad "did not name 'auth' (got: $out)"
grep -q "feature_archive.json" <<< "$out" && ok "collision names the archive" || bad "archive not named"

out=$(node "$VALIDATE" --check old-thing "$ARCHD/feature_list.json" 2>&1); rc=$?
expect_exit "--check archived id is taken" 3 "$rc"
grep -q "old-thing-2" <<< "$out" && ok "--check suggestion clears both files" || bad "no suggestion (got: $out)"
grep -q "feature_archive.json" <<< "$out" && ok "--check says where it lives" || bad "archive not named in --check"

node "$VALIDATE" --check brand-new "$ARCHD/feature_list.json" >/dev/null 2>&1
expect_exit "--check id free of both files passes" 0 "$?"

printf '{ nope' > "$ARCHD/feature_archive.json"
node "$VALIDATE" "$ARCHD/feature_list.json" >/dev/null 2>&1
expect_exit "corrupt archive is a hard error (not silently ignored)" 1 "$?"
node "$VALIDATE" --check anything "$ARCHD/feature_list.json" >/dev/null 2>&1
expect_exit "corrupt archive hard-errors --check too" 1 "$?"


# ---- evidence behind a "pass" ----
R="$TMP/repo"; mkdir -p "$R/logs" "$R/.harness-anchor"
rg() { git -C "$R" -c user.name=t -c user.email=t@e.com "$@"; }
rg init -q; echo '.harness-anchor/' > "$R/.gitignore"; echo ok > "$R/logs/test.txt"; echo ok > "$R/.harness-anchor/build.log"
rg add -A; rg commit -qm init; sha=$(rg rev-parse HEAD)
pass() { printf '{ "id": "%s", "name": "N", "description": "d", "status": "pass", "done_criteria": ["x"], "evidence": %s }' "$1" "$2"; }
ev() { printf '{ "timestamp": "2026-12-01T00:00:00Z", "commit": "%s", "artifacts": [%s] }' "$1" "$2"; }
check() { # features as arguments → sets out and rc
    local IFS=,; printf '{ "project": "p", "features": [ %s ] }' "$*" > "$R/feature_list.json"
    out=$(node "$VALIDATE" "$R/feature_list.json" 2>&1); rc=$?
}
has()  { case "$out" in *"$2"*) ok "$1" ;; *) bad "$1 — no '$2' in: $out" ;; esac; }
# C:/... on Windows. No slash in the code itself: Git Bash would turn it into a path.
absolute=$(cd "$R" && node -p 'require("path").resolve("logs", "test.txt").split("\\").join(String.fromCharCode(47))')
good=$(pass good "$(ev "$sha" '"logs/test.txt:12", ".harness-anchor/build.log", "'"$absolute"'", "https://ci.example.com/run/7"')")
open='{ "id": "open", "name": "N", "description": "d", "status": "in-progress", "done_criteria": ["x"], "evidence": null }'

check "$good" "$open"
expect_exit "evidence that exists, and an open feature without any" 0 "$rc"
if [ -z "$out" ]; then ok "nothing to say about them"; else bad "said: $out"; fi

notes=$(pass notes "$(printf '{ "timestamp": "t", "commit": "%s", "artifacts": [], "notes": "The guide covers install and update, see docs/guide.md" }' "$sha")")
check "$good" "$notes" "$(pass bare null)" "$(pass hollow "$(ev "$sha" '')")"
expect_exit "a pass without evidence" 3 "$rc"
has "names both features" "'bare', 'hollow'"
case "$out" in *"'good'"*|*"'notes'"*) bad "names one with evidence or notes: $out" ;; *) ok "and only those: notes are what our checklist asks for where nothing can be run" ;; esac

check "$good" "$(pass gone "$(ev "$sha" '"logs/test.txt", "logs/1", "logs/2", "logs/3", "logs/4", "logs/5"')")" "$(pass lost "$(ev "$sha" '"logs/lint.txt"')")"
expect_exit "files that are neither here nor ignored" 3 "$rc"
has "names every feature, however many files the first one lacks" "'gone' (logs/1, logs/2, logs/3, +2 more), 'lost' (logs/lint.txt)"

# Logs live in .harness-anchor/, which git ignores, so in another clone they are missing
# for a good reason. A commit disappears in a squash. Both are worth saying, not failing.
check "$good" "$(pass elsewhere "$(ev "$sha" '".harness-anchor/none.log"')")" "$(pass squashed "$(ev deadbeef00 '"logs/test.txt"')")" "$(pass moving "$(ev HEAD '"logs/test.txt"')")" "$(pass uncommitted '{ "timestamp": "t", "artifacts": ["logs/test.txt"] }')"
expect_exit "evidence that cannot be checked here" 0 "$rc"
has "names the log that is not here" "'elsewhere' (.harness-anchor/none.log)"
has "names the commit that is not here, and what is no commit" "'squashed' (deadbeef00), 'moving' (HEAD), 'uncommitted' (none)"

# ---- evidence for each criterion, as scripts/evidence.mjs enters it ----
three() { printf '{ "id": "%s", "name": "N", "description": "d", "status": "%s", "done_criteria": ["It parses", "It prints", "It works offline"], "evidence": { "timestamp": "2026-12-01T00:00:00Z", "commit": "%s", "artifacts": [%s], "checks": [%s] } }' "$1" "$2" "$sha" "${4:-}" "$3"; }
ran()  { printf '{ "criteria": [%s], "command": "npm test", "exit": %s, "at": "2026-12-01T00:00:00Z", "log": ".harness-anchor/gone.log" }' "$1" "${2:-0}"; }
seen='{ "criteria": [3], "note": "Pulled the plug", "at": "2026-12-01T00:00:00Z" }'
check "$(three whole pass "$(ran 1,2),$seen")"
expect_exit "every criterion has a check" 0 "$rc"
if [ -z "$out" ]; then ok "and a log that is in another checkout is not missed: the command says what was done"; else bad "said: $out"; fi
check "$good" "$(three short pass "$(ran 1)")" "$(three red pass "$(ran 1,2,3 1)")" "$(three open2 in-progress "$(ran 1)")"
expect_exit "a criterion without one" 3 "$rc"
has "is named, with its text" "'short': 2 (It prints), 3 (It works offline)"
has "a check that failed shows nothing" "'red': 1 (It parses), 2 (It prints), 3 (It works offline)"
case "$out" in *"'open2'"*|*"'good'"*) bad "names an open feature, or evidence without checks: $out" ;; *) ok "open features are no concern of this, nor is evidence without checks" ;; esac
check "$(three odd pass '"the tests pass, says Ann", { "criteria": 1, "note": "n" }, { "criteria": "2", "note": "n" }, { "criteria": [3], "note": "n" }')"
expect_exit "checks written by hand" 0 "$rc"
check "$(three odd pass '{ "criteria": [1, 2, 3], "note": "n", "scope": { "fingerprint": "x" } }, { "criteria": [1], "note": "n", "scope": "src", "at": 7 }')"
expect_exit "whatever is in them" 0 "$rc"; if [ -z "$out" ]; then ok "without a word"; else bad "said: $out"; fi
whole=$(three whole pass "$(ran 1,2,3)"); check "${whole/$sha/deadbeef00}"
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "a commit that is gone after a squash is not missed: the command says what was done"; else bad "exit $rc: $out"; fi
check "$(three both pass "$(ran 1,2,3)" '"logs/none.txt"')"
expect_exit "a missing file next to them" 3 "$rc"; has "is still missed" "'both' (logs/none.txt)"

# ---- long after: only a feature that says where it lives can be outdated by later work ----
mkdir -p "$R/pay" "$R/cart"; echo one > "$R/pay/card.py"; echo one > "$R/cart/total.py"; rg add -A; rg commit -qm "two folders"
enter() { (cd "$R" && node "$PLUGIN_ROOT/scripts/evidence.mjs" "$@") > "$TMP/entered" 2>&1 || bad "the preparation, evidence.mjs $*: $(tail -2 "$TMP/entered")"; }
check '{ "id": "pay", "status": "in-progress", "done_criteria": ["x"], "scope_paths": ["pay/**"] }' '{ "id": "all", "status": "in-progress", "done_criteria": ["x"] }'
for id in pay all; do enter run --feature "$id" --criterion 1 -- true; enter pass --feature "$id"; done
later() { out=$(node "$VALIDATE" "$R/feature_list.json" 2>&1); rc=$?; }
later; if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "two features have just passed"; else bad "exit $rc: $out"; fi
echo two > "$R/cart/total.py"; later
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "work on another part is nothing to report"; else bad "exit $rc: $out"; fi
echo two > "$R/pay/card.py"; rg add -A; rg commit -qm "another card"; later
expect_exit "work on its own part is no error" 0 "$rc"; has "but worth knowing" "'pay'"; has "with the commit it was last changed in" "$(rg rev-parse --short HEAD)"
case "$out" in *"'all'"*) bad "it says that of a feature that has not said where it lives: $out" ;; *) ok "and nothing of a feature that has not said where it lives" ;; esac

check '{ "id": "pay", "status": "in-progress", "done_criteria": ["x", "y"], "scope_paths": ["pay/**"] }'; for n in 1 2; do enter run --feature pay --criterion $n -- "date +%s%N > pay/report.xml; echo $n"; done; enter pass --feature pay; rm "$R/pay/report.xml"; later
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "a report in the folder of a feature may be removed"; else bad "exit $rc: $out"; fi
check '{ "id": "pay", "status": "in-progress", "done_criteria": ["x", "y"], "scope_paths": ["cart/**"] }'; enter run --feature pay --criterion 1 -- echo cart
node -e 'const fs = require("fs"), l = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); l.features[0].scope_paths = ["pay/**"]; fs.writeFileSync(process.argv[1], JSON.stringify(l))' "$R/feature_list.json"
enter run --feature pay --criterion 2 -- echo pay; enter pass --feature pay; echo three > "$R/cart/total.py"; later
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "the latest check says where it lives"; else bad "exit $rc: $out"; fi
# The same, but the older check is entered later, from its log.
check '{ "id": "pay", "status": "in-progress", "done_criteria": ["x", "y"], "scope_paths": ["cart/**"] }'; enter run --feature pay --log-only --criterion 1 -- echo older
node -e 'const fs = require("fs"), l = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); l.features[0].scope_paths = ["pay/**"]; fs.writeFileSync(process.argv[1], JSON.stringify(l))' "$R/feature_list.json"
enter run --feature pay --criterion 2 -- echo pay; enter add "$(find "$R/.harness-anchor" -name 'echo-older-*')"; enter pass --feature pay; echo four > "$R/cart/total.py"; later
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "and that is the one that ran last, not the one that was entered last"; else bad "exit $rc: $out"; fi
echo four > "$R/pay/card.py"; later; has "so a change there is noticed" "The code of 'pay' (pay/**) has changed"
# One check that is run again says nothing about the criteria it is not for.
enter run --feature pay --criterion 2 -- echo pay; later; if [ -z "$out" ]; then ok "checked again, and the other check was made with another scope"; else bad "said: $out"; fi
enter run --feature pay --criterion 1 -- echo first; echo five > "$R/pay/card.py"; enter run --feature pay --criterion 2 -- echo pay; later
has "of two checks, the one that is still old" "since criterion 1 (x) was checked"
enter run --feature pay --criterion 1 -- echo first; later; if [ -z "$out" ]; then ok "until that has run again as well"; else bad "said: $out"; fi

# ---- the same feature twice, as a merge can leave it ----
check '{ "id": "pay", "status": "blocked", "blockedReason": "r", "done_criteria": ["x"] }' '{ "id": "pay", "status": "in-progress", "done_criteria": ["x"] }'
has "which of them goes depends on whether it is one feature or two" "If a merge has left one feature twice"

# ---- a status that is none of the four ----
check '{ "id": "a", "status": "done", "done_criteria": ["x"] }' '{ "id": "b", "status": "in progress", "done_criteria": ["x"] }' "$open"
expect_exit "a status nobody knows" 3 "$rc"; has "is named" "'a' (done), 'b' (in progress)"
check '{ "id": "export", "done_criteria": ["x"] }' "$open"; expect_exit "none at all" 3 "$rc"; has "is as unknown" "'export' (none)"

# ---- --before: what an edit has just made of the file ----
edit() { # <features before> <features after> → sets out and rc
    printf '{ "features": [ %s ] }' "$1" > "$TMP/before.json"; printf '{ "features": [ %s ] }' "$2" > "$R/feature_list.json"
    out=$(node "$VALIDATE" --before "$TMP/before.json" "$R/feature_list.json" 2>&1); rc=$?
}
was=$(pass was null)
edit "$open" "$open, { \"id\": \"export\", \"done_criteria\": [\"x\"] }"; expect_exit "a new entry without a status" 3 "$rc"; has "is named" "'export' (none)"
edit "$was, $open" "$was, ${open/\"x\"/\"x\", \"y\"}"
expect_exit "an old entry in bad order, and an edit of another one" 0 "$rc"
if [ -z "$out" ]; then ok "nothing is said about what the edit has not touched"; else bad "said: $out"; fi
edit "$was" "$was, $(three short pass "$(ran 1)")"
expect_exit "a new pass with two criteria that nothing shows" 3 "$rc"
has "says which" "no evidence for criteria 2 (It prints), 3 (It works offline)"
case "$out" in *"'was'"*) bad "names the old one: $out" ;; *) ok "and not a word about the old one" ;; esac
edit "$was" "$was, $(pass hollow null)"; expect_exit "a new pass without anything" 3 "$rc"; has "says that" "'hollow'"
edit "" "$(pass invented "$(ev deadbeef00 '".harness-anchor/never.log"')")"
expect_exit "a log and a commit that nobody has made" 3 "$rc"; has "the log" ".harness-anchor/never.log"; has "the commit" "deadbeef00"
edit "" "$(pass honest "$(ev uncommitted '"logs/test.txt"')")"; case "$out" in *"no commit"*|*"there is no logs"*) bad "work that is not committed, and says so: $out" ;; *) ok "work that is not committed, and says so" ;; esac
expect_exit "but evidence by hand does not say what it is for" 3 "$rc"; has "which is said when a feature is marked on it" "written by hand"
gap=$(printf '{ "timestamp": "t", "commit": "%s", "artifacts": [], "notes": "unit tests fail, see log" }' "$sha"); edit "" "$(pass failing "$gap")"; expect_exit "nor that it is for anything" 3 "$rc"
edit "" '{ "id": "waits", "status": "blocked", "done_criteria": ["x"] }'; expect_exit "a feature that waits, and nothing says for what" 3 "$rc"; has "it is named" "'waits'"; has "with the field" "blockedReason"
edit '{ "id": "waits", "status": "blocked", "done_criteria": ["x"] }, { "id": "odd", "status": "done" }' '{ "id": "waits", "status": "blocked", "done_criteria": ["x"], "note": "n" }, { "id": "odd", "status": "done", "note": "n" }'
expect_exit "which this edit has not done, nor given another one an unknown status" 0 "$rc"; if [ -z "$out" ]; then ok "so it is silent"; else bad "said: $out"; fi
edit "" '{ "id": "waits", "status": "blocked", "blockedReason": "the user chooses", "done_criteria": ["x"] }'; expect_exit "and one that says it" 0 "$rc"
# A log can be in another checkout, a commit can be gone, and the code has changed since.
old=$(pass long "$(ev deadbeef00 '".harness-anchor/gone.log"')"); edit "$old" "${old/\"name\": \"N\"/\"name\": \"New name\"}"
expect_exit "another name for a feature that passed long ago" 0 "$rc"; if [ -z "$out" ]; then ok "is no reason to ask for its files again"; else bad "said: $out"; fi
bare=$(pass bare null); edit "$bare" "${bare/\"id\": \"bare\"/\"id\": \"bare-2\"}"; expect_exit "nor for one without any evidence that gets another id" 0 "$rc"
form='{ "timestamp": null, "commit": null, "artifacts": [] }'; edit "$(pass old "$form")" "$(pass old "$form"), $(pass new "$form" | sed 's/"name": "N"/"name": "New"/')"
expect_exit "but a new feature with the same empty form as an old one is a new one" 3 "$rc"; has "by name" "'new'"
edit "$old" "${old/\"id\": \"long\"/\"id\": \"long-2\"}"; expect_exit "or another id" 0 "$rc"; if [ -z "$out" ]; then ok "neither"; else bad "said: $out"; fi
edit "$old" "${old/\[\"x\"\]/[\"x\", \"y\"]}"; expect_exit "nor one criterion more, if its evidence was written by hand" 0 "$rc"
once=$(three once pass "$(ran 1,2,3)"); edit "$once" "${once/\"It works offline\"/\"It works offline\", \"It is fast\"}"
expect_exit "a criterion more for a feature that has passed" 3 "$rc"; has "with nothing that shows it" "no evidence for criterion 4 (It is fast)"
edit "$(three bare pass "")" "$(three bare pass "" | sed 's/"name": "N"/"name": "M"/')"; expect_exit "what was missing before this edit" 0 "$rc"
check "$(three mixed pass "$(ran 1)" '"logs/test.txt"')"; expect_exit "one new check next to evidence by hand" 0 "$rc"
edit "$(three both in-progress "$(ran 1)" '"logs/test.txt"')" "$(three both pass "$(ran 1)" '"logs/test.txt"')"
expect_exit "but whoever marks a feature that has checks is told what no check shows" 3 "$rc"; has "by name" "2 (It prints), 3 (It works offline)"
one=$(three moved in-progress "$(ran 1)"); edit "$one" "${one/It parses/It parses most files}"
expect_exit "a criterion that is changed after it was checked" 3 "$rc"; has "the evidence was for the old one" "'moved'"; has "which is quoted" "It parses"
edit "$one" "${one/It prints/It prints a page}"; expect_exit "one that nobody has checked yet" 0 "$rc"
edit "$one" "${one/\"It parses\"/\"It is new\", \"It parses\"}"; expect_exit "a new one in front, and a check that has only the number" 3 "$rc"; has "is taken for the new one" "criterion 1 has changed"
named=${one/\"command\"/\"asked\": [\"$(node -p 'require("crypto").createHash("sha256").update(JSON.stringify("It parses")).digest("hex").slice(0, 8)')\"], \"command\"}
edit "$named" "${named/\"It parses\"/\"It is new\", \"It parses\"}"; expect_exit "a check that knows the text goes along with it" 0 "$rc"
edit "$named" "${named/It parses/It parses most files}"; expect_exit "and is for nothing if that has changed" 3 "$rc"; has "which is said" "criterion 1 has changed"
new=${one/It parses/It parses most files}; edit "$one" "${new/\"npm test\", \"exit\": 0, \"at\": \"2026-12-01/\"npm test\", \"exit\": 0, \"at\": \"2026-12-02}"; expect_exit "or that has been checked anew" 0 "$rc"
edit "$one" "${one/\"It works offline\"/\"It works offline\", \"It is fast\"}"; expect_exit "or one more" 0 "$rc"
edit "$was" "$was, $was"; expect_exit "two features with one id, new or not" 3 "$rc"; has "that is always worth a word" "Duplicate feature id(s): 'was'"
printf '{ "features": [' > "$TMP/before.json"; out=$(node "$VALIDATE" --before "$TMP/before.json" "$R/feature_list.json" 2>&1); rc=$?
expect_exit "an earlier version that does not parse" 3 "$rc"; has "says nothing about the ids now" "Duplicate feature id(s): 'was'"
case "$out" in *"marked pass"*) bad "but it cannot tell old problems from new ones: $out" ;; *) ok "and nobody can tell which problems are new" ;; esac
printf '{ "features": [ { "id": "a", } ] }' > "$R/feature_list.json"; out=$(node "$VALIDATE" --before "$TMP/before.json" "$R/feature_list.json" 2>&1)
expect_exit "an edit that breaks the file" 1 "$?"; has "is told where" "$(node -e 'try { JSON.parse("{ ]") } catch (e) { console.log(/line \d/.test(e.message) ? "line 1" : "position") }')"
printf '{ "features": [ %s ] }' "$open" > "$TMP/before.json"
for text in '{ "features": {} }' '{ "project": "p" }' '[]' 'null'; do printf '%s' "$text" > "$R/feature_list.json"; out=$(node "$VALIDATE" --before "$TMP/before.json" "$R/feature_list.json" 2>&1); expect_exit "an edit that leaves $text" 3 "$?"; has "it says what is gone" "no list of features"; done
printf '{ "features": [ ' > "$R/feature_archive.json"; edit "$was" "$was, $(pass hollow null)"; expect_exit "an archive that is damaged is no reason to keep quiet about this edit" 3 "$rc"; has "it says the same" "'hollow'"; rm "$R/feature_archive.json"

# Projects from before v0.18.1 do not ignore that directory. And a linked worktree has
# none of the untracked files of the main one.
rm "$R/.gitignore"; check "$(pass old "$(ev "$sha" '".harness-anchor/none.log"')")"
expect_exit "our own logs, in a project that does not ignore them" 0 "$rc"
check "$(pass untracked "$(ev "$sha" '"build.log"')")"; echo x > "$R/build.log"; rg add feature_list.json; rg commit -qm ledger
rg worktree add -q "$TMP/linked" 2>/dev/null
out=$(node "$VALIDATE" "$TMP/linked/feature_list.json" 2>&1); expect_exit "an untracked file of the main checkout, asked for in a worktree" 0 "$?"
has "is only mentioned" "'untracked' (build.log)"

# A project below the top of its repository, reached through a link, is not a worktree.
mkdir "$R/web"; printf '{ "project": "p", "features": [ %s ] }' "$(pass invented "$(ev "$sha" '"none.txt"')")" > "$R/web/feature_list.json"
if ln -s "$R" "$TMP/way" 2>/dev/null && [ -L "$TMP/way" ]; then
  out=$(node "$VALIDATE" "$TMP/way/web/feature_list.json" 2>&1); expect_exit "a missing file, asked for through a link" 3 "$?"
else echo "  SKIP a project reached through a link: there are none here"; fi

mkdir "$TMP/nogit"; printf '{ "project": "p", "features": [ %s ] }' "$(pass plain "$(ev "$sha" '"none.txt"')")" > "$TMP/nogit/feature_list.json"
out=$(node "$VALIDATE" "$TMP/nogit/feature_list.json" 2>&1); expect_exit "outside git a missing file is still missing" 3 "$?"
has "and commits are not judged" "'plain' (none.txt)"; case "$out" in *"$sha"*) bad "judged a commit without git" ;; *) ok "no word about the commit" ;; esac

echo ""
echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
