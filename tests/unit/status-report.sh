#!/usr/bin/env bash
# Unit test for scripts/status-report.sh — all sections, unanchored line,
# archive suffix, over-budget marker, and the python3+node degraded path.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SR="$PLUGIN_ROOT/scripts/status-report.sh"

PASS=0; FAIL=0
expect_contains() {
  case "$3" in
    *"$2"*) echo "  OK   $1"; PASS=$((PASS+1));;
    *)      echo "  FAIL $1 → missing '$2'"; echo "---"; printf '%s\n' "$3" | head -30; echo "---"; FAIL=$((FAIL+1));;
  esac
}

expect_absent() {
  case "$3" in
    *"$2"*) echo "  FAIL $1 → there is '$2'"; FAIL=$((FAIL+1));;
    *)      echo "  OK   $1"; PASS=$((PASS+1));;
  esac
}

ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
mkgit() { mkdir -p "$1"; ( cd "$1" || exit 1; git init -q; git config user.email t@e.com; git config user.name t; ); }

# ---- unanchored ----
mkdir -p "$ROOT/bare"
expect_contains "unanchored" "Project not anchored — run /harness-anchor:anchor first" "$(bash "$SR" --target "$ROOT/bare")"

# ---- anchored, full state ----
mkgit "$ROOT/proj"
cat > "$ROOT/proj/feature_list.json" <<'EOF'
{ "project": "proj-x",
  "features": [
    {"id":"f-a","name":"Alpha","description":"first","status":"pass"},
    {"id":"f-b","name":"Beta","description":"second thing","status":"in-progress","createdAt":"2026-07-01T00:00:00Z"},
    {"id":"f-c","name":"Gamma","description":"third","status":"planned"}
  ] }
EOF
printf '{ "features": [ {"id":"old-1"}, {"id":"old-2"} ] }\n' > "$ROOT/proj/feature_archive.json"
printf '# Handoff\nline2\n' > "$ROOT/proj/session-handoff.md"
cat > "$ROOT/proj/golden-rules.md" <<'EOF'
## Rules
### GR-1 — a
- **Check:** `true`
### GR-2 — b
- **Check:** manual review.
EOF
mkdir -p "$ROOT/proj/.harness-anchor"
printf '## Drift Report\n\n### Verdict\n- CLEAN — no drift in scope\n' > "$ROOT/proj/.harness-anchor/drift-20260713.md"
( cd "$ROOT/proj" && git add -A && git commit -qm init )
echo dirty > "$ROOT/proj/wip.txt"; echo dirty > "$ROOT/proj/草稿.txt"

out=$(bash "$SR" --target "$ROOT/proj")
expect_contains "header"          "## Status — proj-x" "$out"
expect_contains "active feature"  "- **f-b**: Beta" "$out"
expect_contains "counts planned"  "- planned: 1" "$out"
expect_contains "counts archived" "- pass: 1 (+2 archived)" "$out"
expect_contains "counts blocked"  "- blocked: 0" "$out"
expect_contains "git dirty"       "?? wip.txt" "$out"
expect_contains "git dirty, not ASCII" "?? 草稿.txt" "$out"
expect_contains "handoff head"    "# Handoff" "$out"
expect_contains "gr count"        "- golden rules: 2 rule(s) (1 mechanical)" "$out"
expect_contains "drift verdict"   "— CLEAN" "$out"
expect_contains "budget line"     "- state budgets: feature_list.json 1KB/32KB" "$out"
expect_absent   "no file is over its budget" "OVER" "$out"
expect_absent   "AGENTS.md has no budget: nothing here makes it shorter" "AGENTS.md" "$out"

# ---- how old the handoff is: git knows, the time of the file is that of the checkout ----
( cd "$ROOT/proj" && echo '# Handoff' > session-handoff.md && git add session-handoff.md && GIT_AUTHOR_DATE="2026-01-05T10:00:00Z" GIT_COMMITTER_DATE="2026-01-05T10:00:00Z" git commit -qm handoff && git commit -q --allow-empty -m one && touch session-handoff.md )
days=$(( ( $(date +%s) - 1767607200 ) / 86400 ))
expect_contains "the age of a handoff that git has" "- handoff age: $days day(s) ago" "$(bash "$SR" --target "$ROOT/proj")"
echo more >> "$ROOT/proj/session-handoff.md"
expect_contains "and of one that has been changed since" "- handoff age: 0 minute(s) ago" "$(bash "$SR" --target "$ROOT/proj")"

# ---- a formatter has touched everything ----
mkgit "$ROOT/many"; cp "$ROOT/proj/feature_list.json" "$ROOT/many/"; for i in $(seq 1 80); do echo a > "$ROOT/many/f$i.txt"; done
out=$(bash "$SR" --target "$ROOT/many")
expect_contains "a long list is cut, and says so" "… and 31 more" "$out"

# ---- what shows each criterion, and a line for /goal ----
if command -v node >/dev/null 2>&1; then
    mkgit "$ROOT/ev"; echo x > "$ROOT/ev/a.py"
    printf '{ "project": "p", "features": [ {"id":"cart","name":"Cart","description":"d","status":"in-progress","done_criteria":["It adds up","It is fast"]}, {"id":"old","name":"O","description":"d","status":"pass","done_criteria":["x"],"evidence":null} ] }' > "$ROOT/ev/feature_list.json"
    ( cd "$ROOT/ev" && git add -A && git commit -qm init && node "$PLUGIN_ROOT/scripts/evidence.mjs" run --criterion 1 -- echo 12 passed ) > /dev/null
    out=$(bash "$SR" --target "$ROOT/ev")
    expect_contains "what has shown a criterion"  "\`echo 12 passed\`, exit 0" "$out"
    expect_contains "and what has none"           "2. It is fast
   no evidence" "$out"
    expect_contains "what is wrong with others"   "- Marked \"pass\" without evidence: 'old'." "$out"
    expect_contains "a line to paste for /goal"   "/goal \`node " "$out"
    printf '{ "project": "p", "features": [ {"id":"cart","name":"Cart","description":"d","status":"planned","done_criteria":["x"]} ] }' > "$ROOT/ev/feature_list.json"
    out=$(bash "$SR" --target "$ROOT/ev")
    expect_contains "nothing is active"           "No feature is in-progress." "$out"
    case "$out" in *"/goal "*) echo "  FAIL a goal without an active feature"; FAIL=$((FAIL+1)) ;; *) echo "  OK   and so there is no goal"; PASS=$((PASS+1)) ;; esac
else echo "  SKIP what shows each criterion, and the line for /goal: node not found"; fi

# ---- over-budget marker ----
i=0; while [ $i -lt 700 ]; do printf 'padding line to grow the file well past its budget cap....\n'; i=$((i+1)); done >> "$ROOT/proj/session-handoff.md"
out=$(bash "$SR" --target "$ROOT/proj")
expect_contains "over marker" "OVER — /harness-anchor:session-end offers archival/trim" "$out"

# ---- degraded: ALL engines fail → JSON sections degrade, rest stays ----
# Shim every engine the v0.13.0 chain tries (python3/python/py/node), not just
# python3+node — otherwise a real `python`/`py` on PATH keeps the section alive.
SHIM=$(mktemp -d)
printf '#!/bin/sh\nexit 3\n' > "$SHIM/python3"
for e in python py node; do cp "$SHIM/python3" "$SHIM/$e"; done
chmod +x "$SHIM"/python3 "$SHIM"/python "$SHIM"/py "$SHIM"/node
out=$(PATH="$SHIM:$PATH" bash "$SR" --target "$ROOT/proj")
expect_contains "degraded active"  "(unknown: reading feature_list.json takes Python or Node)" "$out"
expect_contains "degraded keeps git section"  "?? wip.txt" "$out"
expect_contains "degraded evidence" "(unknown: this takes Node)" "$out"
expect_contains "degraded keeps gr" "- golden rules: 2 rule(s) (1 mechanical)" "$out"
rm -rf "$SHIM"

# ---- a broken ledger is not a missing engine ----
mkdir "$ROOT/broken"; printf '{ "features": [ { "id": "a", } ] }' > "$ROOT/broken/feature_list.json"
out=$(bash "$SR" --target "$ROOT/broken")
expect_contains "a broken ledger" "(unknown: feature_list.json is not valid JSON, or has no list of features)" "$out"
if command -v node >/dev/null 2>&1; then expect_contains "a broken ledger has no evidence to show, and Node is not to blame" "(unknown: feature_list.json is not valid JSON:" "$out"
else echo "  SKIP the evidence in a broken ledger: node not found"; fi
printf '[ { "description": "Login", "passes": false } ]' > "$ROOT/broken/feature_list.json"
expect_contains "a list that belongs to another tool" "(unknown: feature_list.json is not valid JSON, or has no list of features)" "$(bash "$SR" --target "$ROOT/broken")"
printf '{ "features": [ "a note", { "id": "a", "name": "A", "status": "in-progress" } ] }' > "$ROOT/broken/feature_list.json"
expect_contains "an entry that is no feature" "- **a**: A" "$(bash "$SR" --target "$ROOT/broken")"

# ---- widened chain: python3 hidden, `python`/`py` present → JSON still parses ----
SHIM2=$(mktemp -d)
printf '#!/bin/sh\nexit 3\n' > "$SHIM2/python3"; chmod +x "$SHIM2/python3"
if command -v python >/dev/null 2>&1 && python -c 'print(1)' >/dev/null 2>&1; then
    out=$(PATH="$SHIM2:$PATH" bash "$SR" --target "$ROOT/proj")
    expect_contains "python-tier active" "- **f-b**: Beta" "$out"
elif command -v node >/dev/null 2>&1; then
    out=$(PATH="$SHIM2:$PATH" bash "$SR" --target "$ROOT/proj")
    expect_contains "node-tier active" "- **f-b**: Beta" "$out"
else
    echo "  SKIP widened-chain lane (no python/node)"
fi
rm -rf "$SHIM2"

echo ""; echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
