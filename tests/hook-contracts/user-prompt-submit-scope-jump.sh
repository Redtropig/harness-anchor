#!/usr/bin/env bash
# Contract test for hooks/user-prompt-submit.
#
# Happy path: scope-jump keyword + active feature triggers warning.
# Negative: benign prompt stays silent.
# "Also" as the first word fires; the same letters elsewhere do not.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# JSON validity via the shared engine chain (rc=2 = no engine → honest SKIP). (v0.13.0)
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh" 2>/dev/null || true

PASS=0
FAIL=0

ok()   { echo "  OK   $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

assert_json_valid() {
    printf '%s' "$1" | ha_json_valid
    case $? in
        0) echo "  OK   valid JSON"; PASS=$((PASS+1)) ;;
        2) echo "  SKIP json-validity (no JSON engine on this machine)" ;;
        *) echo "  FAIL invalid JSON output: $(printf '%s' "$1" | head -c 200)"; FAIL=$((FAIL+1)) ;;
    esac
}

assert_contains() {
    if printf '%s' "$2" | grep -q "$1"; then
        echo "  OK   contains: $1"
        PASS=$((PASS+1))
    else
        echo "  FAIL missing: $1 (in: $(printf '%s' "$2" | head -c 200))"
        FAIL=$((FAIL+1))
    fi
}

# ---- Set up anchored project with in-progress feature ----
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

cd "$TMPDIR" || exit 1

cat > feature_list.json <<'EOF'
{
  "project": "scope-test",
  "features": [
    {
      "id": "feat-current",
      "name": "Current Feature",
      "description": "in-progress",
      "status": "in-progress",
      "done_criteria": ["build"]
    }
  ]
}
EOF

# ---- Happy path: scope-jump keyword ----
echo "=== user-prompt-submit (scope-jump keyword) ==="
scope_input='{"prompt":"Can you also add a login page?"}'
output=$(printf '%s' "$scope_input" | bash "$PLUGIN_ROOT/hooks/user-prompt-submit" 2>/dev/null || true)

if [ -n "$output" ]; then
    assert_json_valid "$output"
    assert_contains "UserPromptSubmit" "$output"
    assert_contains "feat-current" "$output"
else
    fail "no output emitted; expected scope-jump warning"
fi

# ---- Happy path: Chinese scope-jump keyword ----
echo ""
echo "=== user-prompt-submit (Chinese scope-jump keyword) ==="
cn_input='{"prompt":"顺便帮我修一下那个bug"}'
output2=$(printf '%s' "$cn_input" | bash "$PLUGIN_ROOT/hooks/user-prompt-submit" 2>/dev/null || true)

if [ -n "$output2" ]; then
    assert_json_valid "$output2"
    assert_contains "feat-current" "$output2"
else
    fail "no output emitted for Chinese scope-jump keyword"
fi

# ---- Negative: benign prompt ----
echo ""
echo "=== user-prompt-submit (benign prompt) ==="
benign_input='{"prompt":"Continue implementing the parser for feat-current"}'
output3=$(printf '%s' "$benign_input" | bash "$PLUGIN_ROOT/hooks/user-prompt-submit" 2>/dev/null || true)

if [ -z "$output3" ]; then
    ok "silent for benign prompt"
else
    fail "expected silent for benign prompt, got: $(printf '%s' "$output3" | head -c 100)"
fi

# ---- A prompt that OPENS with "also" ----
# " also " in the keyword list needs a space on both sides, so it cannot see the
# word at the start of a prompt, which is where people put it.
ha_json_engine_init   # once here, so the runs below inherit it instead of probing
run_prompt() { printf '{"prompt":"%s"}' "$1" | bash "$PLUGIN_ROOT/hooks/user-prompt-submit" 2>/dev/null || true; }
expect_fires() { # <prompt> [label]
    case "$(run_prompt "$1")" in
        *feat-current*) ok "fires:  ${2:-$1}" ;;
        *)              fail "silent, expected a warning: ${2:-$1}" ;;
    esac
}
expect_silent() {
    if [ -z "$(run_prompt "$1")" ]; then ok "silent: $1"; else fail "fired, expected silence: $1"; fi
}

echo ""
echo "=== user-prompt-submit (opens with \"also\") ==="
expect_fires "Also, could you add CSV export?"
expect_fires "also could you add CSV export?"
expect_fires "also帮我把导出做成 CSV"   # mixed-language prompts often have no space here
# Every prompt passes through this match, so it has to stay linear. Trimming the
# leading space with parameter expansion was quadratic: this input used up the 5s
# watchdog, and the hook went silent.
expect_fires "$(printf '%100000s' '')Also, add CSV export" "the same after 100,000 leading spaces"

echo ""
echo "=== user-prompt-submit (\"also\" that is not an opening word) ==="
expect_silent "alsoft.conf needs a different default device"
expect_silent "Also-rans belong at the bottom of the results table"
expect_silent "The parser is slow; also, it leaks memory"

# ---- Negative: no active feature ----
TMPDIR2=$(mktemp -d)
trap 'rm -rf "$TMPDIR" "$TMPDIR2"' EXIT
cd "$TMPDIR2" || exit 1

cat > feature_list.json <<'EOF'
{
  "project": "no-active",
  "features": [
    {
      "id": "feat-done",
      "name": "Done Feature",
      "description": "already passed",
      "status": "pass",
      "done_criteria": ["build"],
      "evidence": {"timestamp":"2026-01-01T00:00:00Z","commit":"abc123","artifacts":[]}
    }
  ]
}
EOF

echo ""
echo "=== user-prompt-submit (scope keyword but no active feature) ==="
no_active_input='{"prompt":"Also fix the footer"}'
output4=$(printf '%s' "$no_active_input" | bash "$PLUGIN_ROOT/hooks/user-prompt-submit" 2>/dev/null || true)

if [ -z "$output4" ]; then
    ok "silent when no in-progress feature"
else
    fail "expected silent when no active feature, got: $(printf '%s' "$output4" | head -c 100)"
fi

echo ""
echo "==================================="
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then
    echo " STATUS: PASSED"
    exit 0
else
    echo " STATUS: FAILED"
    exit 1
fi
