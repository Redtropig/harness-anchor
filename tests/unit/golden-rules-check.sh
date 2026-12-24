#!/usr/bin/env bash
# Unit test for scripts/golden-rules-check.sh — tier precedence, three-state
# verdicts (CLEAN / FINDINGS / CHECK-ERROR incl. timeout), --count, edge files.
# Runs alone: a check that hangs has to be stopped in time.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GRC="$PLUGIN_ROOT/scripts/golden-rules-check.sh"

PASS=0; FAIL=0
expect_contains() { # <label> <needle> <haystack>
  case "$3" in
    *"$2"*) echo "  OK   $1"; PASS=$((PASS+1));;
    *)      echo "  FAIL $1 → missing '$2' in output"; echo "---"; printf '%s\n' "$3" | head -20; echo "---"; FAIL=$((FAIL+1));;
  esac
}
expect_not_contains() { # <label> <needle> <haystack>
  case "$3" in
    *"$2"*) echo "  FAIL $1 → unexpected '$2'"; FAIL=$((FAIL+1));;
    *)      echo "  OK   $1"; PASS=$((PASS+1));;
  esac
}

ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT

# ---- fixture: 7 rules covering every tier/verdict ----
mkdir -p "$ROOT/proj/src"
printf 'clean code\n' > "$ROOT/proj/src/ok.txt"
i=1; while [ $i -le 12 ]; do echo "line $i: TODO fix" >> "$ROOT/proj/notes.txt"; i=$((i+1)); done
cat > "$ROOT/proj/golden-rules.md" <<'EOF'
# Golden Rules — proj

## Rules

### GR-1 — no forbidden token in src
- **Why / origin:** shipped one once.
- **Check:** `grep -rn "FORBIDDEN" src/` returns nothing unexpected.

### GR-2 — no TODO pileup
- **Why / origin:** TODOs rotted.
- **Check:** `grep -n "TODO" notes.txt` should stay empty.

### GR-3 — tool must exist
- **Why / origin:** broken check once.
- **Check:** `nonexistent-cmd-xyz --scan`

### GR-4 — bounded check runtime
- **Why / origin:** a hung check.
- **Check:** `sleep 10`

### GR-5 — error handling style
- **Why / origin:** inconsistent handlers.
- **Check:** manual review of changed handlers.

### GR-6 — precedence pin
- **Why / origin:** backticks inside a manual note.
- **Check:** Manual review of `foo()` call sites.

### GR-7 — no check command
- **Why / origin:** eyeball rule.
- **Check:** eyeball the diff.
EOF

t0=$(date +%s)
out=$(bash "$GRC" --target "$ROOT/proj")
t1=$(date +%s)

expect_contains "header counts"        "## Golden-rules check — 7 rule(s), 4 mechanical" "$out"
expect_contains "GR-1 clean"           'GR-1 [MECH] CLEAN' "$out"
expect_contains "GR-2 findings count"  'GR-2 [MECH] FINDINGS(12 line(s), first 10 shown)' "$out"
expect_contains "GR-2 evidence line"   '    1:line 1: TODO fix' "$out"
expect_not_contains "GR-2 truncated"   'line 11: TODO fix' "$out"
expect_contains "GR-3 check-error"     'GR-3 [MECH] CHECK-ERROR (exit 127)' "$out"
expect_contains "GR-4 timeout"         'GR-4 [MECH] CHECK-ERROR (timeout >5s)' "$out"
expect_contains "GR-5 manual"          'GR-5 [MANUAL] error handling style' "$out"
expect_contains "GR-6 manual beats backticks" 'GR-6 [MANUAL] precedence pin' "$out"
expect_contains "GR-7 no-span manual"  'GR-7 [MANUAL] no check command' "$out"
# timeout bounded: whole run must finish well under GR-4's sleep 10
if [ $((t1 - t0)) -lt 9 ]; then echo "  OK   watchdog bounds GR-4"; PASS=$((PASS+1)); else echo "  FAIL watchdog: run took $((t1-t0))s"; FAIL=$((FAIL+1)); fi

expect_contains "--count" "7 4" "$(bash "$GRC" --target "$ROOT/proj" --count)"

# ---- rules that have been there for long: is their reason still there? ----
A="$ROOT/aged"; mkdir -p "$A"; git init -q "$A"
recent=$(date +%Y-%m-%d)
ago() { node -e 'console.log(new Date(Date.now() - process.argv[1] * 864e5).toISOString().slice(0, 10))' "$1"; }   # days
rule() { printf '### GR-%s — rule %s\n- **Why / origin:** %s\n- **Check:** manual review (since 2020-01-01)\n\n' "$1" "$1" "$2"; }
{ rule 1 'floats lost a cent (a1b2c3d, 2026-01-15, Opus 4.6), the second time'; rule 2 "a new one ($recent, Opus 5.6)"
  rule 3 'asked for by Ann [user] (2025-01-15)'; rule 4 'no date at all'; } > "$A/golden-rules.md"
git -C "$A" add -A; GIT_AUTHOR_DATE=2025-06-01T00:00:00Z GIT_COMMITTER_DATE=2025-06-01T00:00:00Z git -C "$A" -c user.name=t -c user.email=t@e commit -qm rules
rule 40 'not committed yet' >> "$A/golden-rules.md"
out=$(bash "$GRC" --target "$A"); aged=$(grep '^Older than' <<< "$out")
expect_contains "an old rule, with its date and the model of that time" "GR-1 (2026-01-15, Opus 4.6)" "$aged"
expect_contains "one without a date is as old as its line in git" "GR-4 (2025-06-01)" "$aged"
for n in 2 3 40; do expect_not_contains "GR-$n is new, or the user's, or nobody can tell" "GR-$n " "$aged "; done
if command -v node >/dev/null 2>&1; then
  { rule 5 "just now ($(ago 178))"; rule 6 "($(ago 183))"; rule 7 "($(ago 400))"; } > "$A/golden-rules.md"; aged=$(bash "$GRC" --target "$A" | grep '^Older than')
  expect_not_contains "not quite half a year" "GR-5" "$aged"; expect_contains "a little more, and more than a year" "GR-6 ($(ago 183)), GR-7 (" "$aged"
else echo "  SKIP the days around half a year: node not found"; fi
expect_not_contains "nothing old, nothing to say" "Older than" "$(rule 2 "a new one ($recent)" > "$A/golden-rules.md"; bash "$GRC" --target "$A")"

# ---- absent file ----
mkdir -p "$ROOT/none"
expect_contains "absent file"        "no golden-rules.md" "$(bash "$GRC" --target "$ROOT/none")"
expect_contains "absent file count"  "0 0" "$(bash "$GRC" --target "$ROOT/none" --count)"

# ---- template state: file exists, zero GR entries ----
mkdir -p "$ROOT/tpl"
printf '# Golden Rules — x\n\n## Rules\n\n_No rules yet._\n' > "$ROOT/tpl/golden-rules.md"
expect_contains "zero rules header"  "0 rule(s), 0 mechanical" "$(bash "$GRC" --target "$ROOT/tpl")"
expect_contains "zero rules count"   "0 0" "$(bash "$GRC" --target "$ROOT/tpl" --count)"

# ---- a check that does not end is stopped, with what it has started ----
L=$(mktemp -d); printf '### GR-1 — a\n- **Check:** `(sleep 3; echo late > late.txt) & sleep 9`\n' > "$L/golden-rules.md"
out=$(HA_CHECK_LIMIT=1 bash "$GRC" --target "$L")
case "$out" in *"CHECK-ERROR (timeout >1s)"*) echo "  OK   a check that hangs is an error, not clean"; PASS=$((PASS+1)) ;; *) echo "  FAIL it says: $out"; FAIL=$((FAIL+1)) ;; esac
sleep 3; if [ -e "$L/late.txt" ]; then echo "  FAIL it went on"; FAIL=$((FAIL+1)); else echo "  OK   and does not go on"; PASS=$((PASS+1)); fi
rm -rf "$L"

echo ""; echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
