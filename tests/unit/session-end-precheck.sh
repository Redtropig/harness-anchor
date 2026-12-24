#!/usr/bin/env bash
# Unit test for scripts/session-end-precheck.sh — its fact sections: active feature,
# init.sh result (PASS/FAIL/absent/skip), archival dry-run relay, ledger validation
# relay (duplicate ids), evidence and instructions, two-column working tree, secrets.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PC="$PLUGIN_ROOT/scripts/session-end-precheck.sh"

PASS=0; FAIL=0
expect_contains() {
  case "$3" in
    *"$2"*) echo "  OK   $1"; PASS=$((PASS+1));;
    *)      echo "  FAIL $1 → missing '$2'"; echo "---"; printf '%s\n' "$3" | head -30; echo "---"; FAIL=$((FAIL+1));;
  esac
}

ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
mkproj() { # $1 = dir
  mkdir -p "$1"; ( cd "$1" || exit 1; git init -q; git config user.email t@e.com; git config user.name t; )
  cat > "$1/feature_list.json" <<'EOF'
{ "project": "p",
  "features": [ {"id":"f-x","name":"X","description":"d","status":"in-progress","createdAt":"2026-07-01T00:00:00Z"} ] }
EOF
  printf '# handoff\n' > "$1/session-handoff.md"
  printf '# Progress\n' > "$1/progress.md"
}

# ---- full pass path ----
mkproj "$ROOT/ok"
printf '#!/bin/sh\necho env ok\nexit 0\n' > "$ROOT/ok/init.sh"; chmod +x "$ROOT/ok/init.sh"
mkdir "$ROOT/ok/sub dir" "$ROOT/ok/docs"; echo a > "$ROOT/ok/sub dir/session-handoff.md"; echo a > "$ROOT/ok/docs/progress.md"
( cd "$ROOT/ok" && git add -A && git commit -qm init )
echo new > "$ROOT/ok/newfile.c"
echo new > "$ROOT/ok/模块 b.c"   # git prints such a path escaped
echo touch >> "$ROOT/ok/progress.md"
echo touch >> "$ROOT/ok/sub dir/session-handoff.md"; echo touch >> "$ROOT/ok/docs/progress.md"

out=$(bash "$PC" --target "$ROOT/ok")
expect_contains "header"        "## Session-end pre-check" "$out"
expect_contains "active id"     "f-x" "$out"
expect_contains "counts"        "in-progress 1" "$out"
expect_contains "init pass"     "init.sh: PASS" "$out"
expect_contains "tree state col"   "state files:" "$out"
expect_contains "tree state entry" "progress.md" "$out"
expect_contains "tree source col"  "source/other:" "$out"
expect_contains "tree source entry" "newfile.c" "$out"
expect_contains "a file with the name of a state file, in another folder, is none" "sub dir/session-handoff.md" \
  "$(printf '%s\n' "$out" | sed -n '/^source/,/^$/p')"
expect_contains "nor without a space in its path" "docs/progress.md" "$(printf '%s\n' "$out" | sed -n '/^source/,/^$/p')"
expect_contains "a path outside ASCII, in the tree" "?? \"模块 b.c\"" "$out"
if command -v node >/dev/null 2>&1; then
  expect_contains "archival relay" "nothing to archive" "$out"
  expect_contains "ledger ok"      "ledger: OK" "$out"
else echo "  SKIP what the archive and the ledger say: node not found"; fi

# ---- init.sh FAIL + --skip-init ----
printf '#!/bin/sh\necho boom >&2\nexit 7\n' > "$ROOT/ok/init.sh"
out=$(bash "$PC" --target "$ROOT/ok")
expect_contains "init fail"     "init.sh: FAIL (exit 7)" "$out"
expect_contains "init fail tail" "boom" "$out"
out=$(bash "$PC" --target "$ROOT/ok" --skip-init)
expect_contains "init skipped"  "init.sh: SKIPPED (--skip-init)" "$out"

# ---- init.sh is the user's program: it sees none of the settings our own commands use ----
printf 'env | grep -E "^(PYTHONUTF8|GIT_OPTIONAL_LOCKS|GIT_NO_LAZY_FETCH)=" > seen.txt; exit 0\n' > "$ROOT/ok/init.sh"
env -u PYTHONUTF8 -u GIT_OPTIONAL_LOCKS -u GIT_NO_LAZY_FETCH bash "$PC" --target "$ROOT/ok" >/dev/null; seen=$(cat "$ROOT/ok/seen.txt"); rm "$ROOT/ok/seen.txt"
if [ -z "$seen" ]; then echo "  OK   init.sh runs in the user's own environment"; PASS=$((PASS+1)); else echo "  FAIL init.sh was given: $seen"; FAIL=$((FAIL+1)); fi

# ---- a project that does not use the plugin: nothing of it is run ----
mkdir "$ROOT/plain"; printf 'echo ran > ran.log\n' > "$ROOT/plain/init.sh"; out=$(bash "$PC" --target "$ROOT/plain")
expect_contains "un-anchored" "un-anchored" "$out"
if [ ! -e "$ROOT/plain/ran.log" ]; then echo "  OK   its init.sh is left alone"; PASS=$((PASS+1)); else echo "  FAIL it has run the init.sh of a project that is not ours"; FAIL=$((FAIL+1)); fi

# ---- an init.sh that does not end is stopped, with everything it has started ----
printf '(sleep 3; echo late > late.log) & echo begun; sleep 3; echo late > late.log\n' > "$ROOT/ok/init.sh"
out=$(HA_INIT_LIMIT=1 bash "$PC" --target "$ROOT/ok")
expect_contains "init timeout" "init.sh: TIMEOUT (>1s)" "$out"; expect_contains "with what it has said" "begun" "$out"
sleep 3
if [ ! -e "$ROOT/ok/late.log" ]; then echo "  OK   nothing goes on in the background"; PASS=$((PASS+1)); else echo "  FAIL it went on after it had been given up"; FAIL=$((FAIL+1)); rm "$ROOT/ok/late.log"; fi
printf 'echo ready\n' > "$ROOT/ok/init.sh"

# ---- absent init.sh ----
mkproj "$ROOT/noinit"
out=$(bash "$PC" --target "$ROOT/noinit")
expect_contains "no init"       "(no init.sh)" "$out"

# ---- duplicate id relay (needs node) ----
if command -v node >/dev/null 2>&1; then
  cat > "$ROOT/noinit/feature_list.json" <<'EOF'
{ "project": "p",
  "features": [ {"id":"dup","name":"A","description":"d","status":"pass"},
                {"id":"dup","name":"B","description":"d","status":"planned"} ] }
EOF
  out=$(bash "$PC" --target "$ROOT/noinit")
  expect_contains "dup relay"   "Duplicate feature id(s)" "$out"

  # What cannot be settled here is shown below an OK; a pass without evidence is not OK.
  pass() { printf '{ "project": "p", "features": [ {"id":"far","name":"A","description":"d","status":"pass","evidence":%s} ] }' "$1" > "$ROOT/ok/feature_list.json"; }
  pass '{"timestamp":"t","commit":"deadbeef00","artifacts":["session-handoff.md"]}'
  expect_contains "a note, below OK" "- ledger: OK
Evidence without a commit this repository has: 'far' (deadbeef00)." "$(bash "$PC" --target "$ROOT/ok" --skip-init)"
  pass null; out=$(bash "$PC" --target "$ROOT/ok" --skip-init)
  expect_contains "a pass without evidence" "Marked \"pass\" without evidence: 'far'." "$out"
  case "$out" in *"ledger: OK"*) echo "  FAIL and calls the ledger OK"; FAIL=$((FAIL+1)) ;; *) echo "  OK   and does not call the ledger OK"; PASS=$((PASS+1)) ;; esac
else echo "  SKIP a ledger with something wrong in it: node not found"; fi

# ---- facts for the handoff: what was checked, and what the instructions get wrong ----
if command -v node >/dev/null 2>&1; then
  F="$ROOT/facts"; mkproj "$F"; mkdir "$F/scripts"; echo x > "$F/scripts/test.sh"
  printf '{ "project": "p", "features": [ {"id":"cart","name":"Cart","description":"d","status":"in-progress","done_criteria":["It adds up","It is fast"]} ] }' > "$F/feature_list.json"
  printf 'Test with `scripts/test.sh`.\n' > "$F/AGENTS.md"
  ( cd "$F" && git add -A && git commit -qm init && git rm -q scripts/test.sh && git commit -qm "no script any more" && node "$PLUGIN_ROOT/scripts/evidence.mjs" run --criterion 1 -- echo 12 passed ) > /dev/null
  out=$(bash "$PC" --target "$F" --skip-init)
  expect_contains "what was checked"      "\`echo 12 passed\`, exit 0" "$out"
  expect_contains "and what was not"      "2. It is fast
   no evidence" "$out"
  expect_contains "a line of AGENTS.md that is out of date" "- AGENTS.md:1 names scripts/test.sh, removed in " "$out"
  echo '# Shop' > "$F/AGENTS.md"
  expect_contains "or none"               "### Instructions
- (nothing that is gone)" "$(bash "$PC" --target "$F" --skip-init)"
else echo "  SKIP the facts for the handoff: node not found"; fi

# ---- secrets scan + state hygiene (v0.15.0) ----
SEC="$ROOT/secproj"; mkproj "$SEC"
FAKE="ghp_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"   # ghp_ + 36 chars -> github-token
printf '# handoff\ntoken %s\n' "$FAKE" > "$SEC/session-handoff.md"
printf '# log\ncurl -H "Authorization: Bearer abcdef0123456789xyz"\ncurl -H "Authorization: Bearer $TOKEN_OF_THE_SHOP"\n' > "$SEC/progress.md"
out=$(bash "$PC" --target "$SEC" --skip-init)
expect_contains "secret flagged (file:line + label)" "SECRET? session-handoff.md:2 (github-token)" "$out"
expect_contains "a token in a command that was entered as evidence" "SECRET? progress.md:2 (bearer-token)" "$out"
# Names that end in "sk", and what a pasted environment looks like.
printf '%s\n' '"log": ".harness-anchor/python3-tests-test-task-queue-20261224T002344Z.log"' 'see docs/risk-assessment-and-rollout-plan.md' 'OPENAI_API_KEY=$OPENAI_API_KEY_OF_THE_SHOP' 'API_KEY=<paste the key of the shop>' > "$SEC/golden-rules.md"
printf '%s\n' 'DATABASE_PASSWORD=Sup3rS3cretValue99x' 'STRIPE_SECRET_KEY=rk_live_51Habcdefghijklmnop' 'export OPENAI_API_KEY="proj-abcdefghijklmnopqrstuvwx"' 'key is sk-proj-abcdefghijklmnopqrstuvwx' '-----BEGIN OPENSSH PRIVATE KEY-----' > "$SEC/init.sh"
env_out=$(bash "$PC" --target "$SEC" --skip-init | grep 'SECRET?')
case "$env_out" in *golden-rules.md*) echo "  FAIL a path or a placeholder is taken for a key: $(grep golden <<< "$env_out")"; FAIL=$((FAIL+1));; *) echo "  OK   task-, risk- and placeholders are no keys"; PASS=$((PASS+1));; esac
if [ "$(grep -c 'SECRET? init.sh' <<< "$env_out")" = 5 ]; then echo "  OK   and each line of a pasted environment is found, and a private key"; PASS=$((PASS+1)); else echo "  FAIL of 5 lines it has found: $(grep init.sh <<< "$env_out")"; FAIL=$((FAIL+1)); fi
rm "$SEC/golden-rules.md" "$SEC/init.sh"
case "$out" in *"progress.md:3"*) echo "  FAIL a variable is taken for a token"; FAIL=$((FAIL+1));; *) echo "  OK   but not the name of a variable"; PASS=$((PASS+1));; esac
case "$out" in
  *"$FAKE"*) echo "  FAIL secret value echoed in output"; FAIL=$((FAIL+1));;
  *)         echo "  OK   secret value never echoed"; PASS=$((PASS+1));;
esac
expect_contains "hygiene without golden-rules" "(no golden-rules.md)" "$out"

CLN="$ROOT/clnproj"; mkproj "$CLN"
out=$(bash "$PC" --target "$CLN" --skip-init)
expect_contains "secrets clean" "- (clean)" "$out"
printf '# GR\n\n### GR-1 — a\n- **Why / origin:** x\n- **Check:** manual review\n\n### GR-2 — b\n- **Why / origin:** y [user]\n- **Check:** manual review\n' > "$CLN/golden-rules.md"
out=$(bash "$PC" --target "$CLN" --skip-init)
expect_contains "golden-rules counted" "2 rule(s)" "$out"
cp "$PLUGIN_ROOT/templates/golden-rules.md.tpl" "$CLN/golden-rules.md"; printf '{ "features": [ { "id": "a", } ] }' > "$CLN/feature_list.json"
out=$(bash "$PC" --target "$CLN" --skip-init)
expect_contains "the example in the template is no rule" "golden-rules: 0 rule(s)" "$out"
expect_contains "a broken ledger" "(unknown: feature_list.json is not valid JSON, or has no list of features)" "$out"

# ---- the plugin's own runtime files are not source ----
# /session-end warns about uncommitted source whenever that column is not clean. The project
# here is a subdirectory: one runtime file is committed, others are untracked, one belongs to
# another project, and the only real change is outside the project.
M="$ROOT/mono"; mkproj "$M"; mkdir -p "$M/svc/.harness-anchor" "$M/other/.harness-anchor"
mv "$M/feature_list.json" "$M/svc/"; echo a > "$M/lib.c"
echo o > "$M/other/f"   # tracked, or git would list other/ as one untracked entry
echo 1 > "$M/svc/.harness-anchor/verify-1.log"; ( cd "$M" && git add -A && git commit -qm init )
for d in svc other; do echo 1 > "$M/$d/.harness-anchor/fail-s1.tsv"; done; echo b >> "$M/lib.c"
out=$(bash "$PC" --target "$M/svc" --skip-init)
source_col=$(printf '%s\n' "$out" | sed -n '/^source\/other:/,/^$/p' | grep -v '^source\|^$')
if [ "$source_col" = "     M ../lib.c" ]; then echo "  OK   source column: the user's change only"; PASS=$((PASS+1));
else echo "  FAIL source column → '$source_col'"; FAIL=$((FAIL+1)); fi

echo ""; echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
