#!/usr/bin/env bash
# posix-compat.sh — Verify harness-anchor scripts avoid GNU-only flags, and one
# pipe that gives a wrong answer now and then.
#
# Runs on both macOS (BSD) and Linux (GNU) in CI. Flags that differ between
# BSD and GNU coreutils are the most common portability pitfall.
#
# Exit 1 if any incompatibility is found.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PASS=0
FAIL=0

ok()   { echo "  OK   $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

echo "=== POSIX compatibility check ==="
echo "Root: $PLUGIN_ROOT"
echo ""

# ---- 1. No GNU-only wc flags (e.g., --bytes) ----
echo "[1/5] No GNU-only wc flags..."
grep -rn 'wc\s\+--' "$PLUGIN_ROOT"/hooks/ "$PLUGIN_ROOT"/scripts/ 2>/dev/null | grep -v '\.bak' || true
if [ -n "$(grep -rn 'wc\s\+--' "$PLUGIN_ROOT"/hooks/ "$PLUGIN_ROOT"/scripts/ 2>/dev/null | grep -v '\.bak')" ]; then
    fail "GNU-only wc flags found (use 'wc -c' not 'wc --bytes')"
else
    ok "no GNU-only wc flags"
fi
echo ""

# ---- 2. No GNU-only find flags (e.g., -printf, -regextype) ----
echo "[2/5] No GNU-only find flags..."
gnu_find_flags='\-printf\|\-regextype\|\-fstype'
if [ -n "$(grep -rn "$gnu_find_flags" "$PLUGIN_ROOT"/hooks/ "$PLUGIN_ROOT"/scripts/ 2>/dev/null | grep -v '\.bak')" ]; then
    fail "GNU-only find flags found"
else
    ok "no GNU-only find flags"
fi
echo ""

# ---- 3. No GNU-only sed flags (e.g., -r without -E equivalence) ----
echo "[3/5] No GNU-only sed -r (use -E instead)..."
# -r is GNU-only; -E is POSIX/BSD/GNU-portable
if [ -n "$(grep -rn "sed[^|]* -r[^E]" "$PLUGIN_ROOT"/hooks/ "$PLUGIN_ROOT"/scripts/ 2>/dev/null | grep -v '\.bak')" ]; then
    fail "GNU-only sed -r found (use sed -E instead)"
else
    ok "no GNU-only sed -r"
fi
echo ""

# ---- 4. No GNU-only date flags (e.g., -d, --date) ----
echo "[4/5] No GNU-only date flags..."
if [ -n "$(grep -rn 'date\s\+--\|date\s\+-d' "$PLUGIN_ROOT"/hooks/ "$PLUGIN_ROOT"/scripts/ 2>/dev/null | grep -v '\.bak')" ]; then
    fail "GNU-only date flags found"
else
    ok "no GNU-only date flags"
fi
echo ""

# ---- 5. No pipe into grep -q ----
# It stops reading at the first match. If the other side is still writing, that side
# is killed, and pipefail turns the match into a miss: 34 of 2,400 times on a busy
# machine, for 9 KB of text. A here-string has no other side.
echo "[5/5] No pipe into grep -q..."
into_quiet_grep=$(cd "$PLUGIN_ROOT" && grep -rnE '(^|[^|])[|] *grep +(-[A-Za-z]+ +)*-[A-Za-z]*q' hooks scripts tests templates --exclude='*.md' --exclude='*.mjs' --exclude='*.json')
if [ -n "$into_quiet_grep" ]; then
    fail "use grep -q PATTERN <<< \"\$text\" instead:"; printf '%s\n' "$into_quiet_grep" | cut -c1-160
else
    ok "no pipe into grep -q"
fi
echo ""

# ---- Summary ----
echo "==================================="
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then
    echo " STATUS: PASSED"
    exit 0
else
    echo " STATUS: FAILED"
    exit 1
fi
