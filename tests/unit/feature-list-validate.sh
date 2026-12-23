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
fi

mkdir "$TMP/nogit"; printf '{ "project": "p", "features": [ %s ] }' "$(pass plain "$(ev "$sha" '"none.txt"')")" > "$TMP/nogit/feature_list.json"
out=$(node "$VALIDATE" "$TMP/nogit/feature_list.json" 2>&1); expect_exit "outside git a missing file is still missing" 3 "$?"
has "and commits are not judged" "'plain' (none.txt)"; case "$out" in *"$sha"*) bad "judged a commit without git" ;; *) ok "no word about the commit" ;; esac

echo ""
echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
