#!/usr/bin/env bash
# session-end-precheck.sh — One-call fact gathering for /session-end.
# Replaces the ritual's scattered mechanical steps (active feature, init.sh
# run, archival dry-run, ledger validation, evidence for each criterion, files and
# commands that AGENTS.md names and that are gone, whole-tree scan, secrets scan,
# state hygiene) with a single deterministic block.
# FACTS ONLY — the judgment half of
# /session-end (handoff/progress composition, status flips, archival consent,
# commits) stays with the calling agent.
#
# Usage: session-end-precheck.sh [--target <dir>] [--skip-init]     any folder of the project
# Exit 0 always (facts reported); 2 = usage error.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/portable.sh" || exit 1
ha_platform_init
TARGET="."; SKIP_INIT=0
while [ $# -gt 0 ]; do
    case "$1" in
        --target)
            shift
            [ $# -gt 0 ] && [ -d "${1:-}" ] || { echo "session-end-precheck: --target requires an existing directory" >&2; exit 2; }
            TARGET="$1" ;;
        --skip-init) SKIP_INIT=1 ;;
        *) echo "session-end-precheck: unknown argument '$1'" >&2; exit 2 ;;
    esac
    shift
done

given=$(cd "$TARGET" && pwd)
TARGET=$(ha_project_dir "$TARGET")

echo "## Session-end pre-check — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
[ "$TARGET" = "$given" ] || echo "Project folder: $TARGET"
echo ""

# ---- 1. Active feature + counts ----
echo "### Active feature"
FLIST="$TARGET/feature_list.json"
if [ ! -f "$FLIST" ]; then
    # Its init.sh is somebody else's, so nothing here runs it.
    echo "(no feature_list.json — un-anchored; suggest /harness-anchor:anchor)"
    exit 0
fi
facts=$(ha_flist_facts "$FLIST")
if [ -z "$facts" ]; then
    echo "(unknown: $(ha_flist_trouble))"
else
    if grep -q '^active=' <<< "$facts"; then sed -n 's/^active=\([^:]*\):/- **\1**:/p' <<< "$facts"; else echo "- (no in-progress feature)"; fi
    echo "- counts: $(for k in planned in-progress pass blocked; do sed -n "s/^$k=/$k /p" <<< "$facts"; done | paste -sd / - | sed 's,/, / ,g')"
fi
echo ""

# ---- 2. init.sh, for a minute at most ----
echo "### init.sh"
LIMIT="${HA_INIT_LIMIT:-60}"
if [ "$SKIP_INIT" -eq 1 ]; then
    echo "- init.sh: SKIPPED (--skip-init)"
elif [ ! -f "$TARGET/init.sh" ]; then
    echo "- init.sh: (no init.sh)"
else
    of=$(mktemp)
    ( cd "$TARGET" && ha_limited "$LIMIT" "$of" bash init.sh ); irc=$?
    case "$irc" in
        0)   echo "- init.sh: PASS (exit 0)" ;;
        124) echo "- init.sh: TIMEOUT (>${LIMIT}s), stopped with everything it had started" ;;
        *)   echo "- init.sh: FAIL (exit $irc)" ;;
    esac
    [ "$irc" -eq 0 ] || tail -5 "$of" | sed 's/^/    /'
    rm -f "$of"
fi
echo ""

# ---- 3. Archival backlog ----
echo "### Archival backlog (state-archive --dry-run)"
if command -v node >/dev/null 2>&1 && [ -f "$SCRIPT_DIR/state-archive.mjs" ]; then
    node "$SCRIPT_DIR/state-archive.mjs" --dry-run --target "$TARGET" 2>&1 || true
else
    echo "archival needs Node. Without it the files just grow longer"
fi
echo ""

# ---- 4. Ledger validation ----
echo "### Ledger validation (feature-list-validate)"
if command -v node >/dev/null 2>&1 && [ -f "$SCRIPT_DIR/feature-list-validate.mjs" ]; then
    if lv=$(node "$SCRIPT_DIR/feature-list-validate.mjs" "$FLIST" 2>&1); then
        echo "- ledger: OK"
        [ -z "$lv" ] || printf '%s\n' "$lv"
    else
        printf '%s\n' "$lv"
    fi
else
    echo "- ledger: (needs Node)"
fi
echo ""

# ---- 4b. What was checked, criterion by criterion, and what the instructions get wrong ----
echo "### Evidence"
ha_evidence "$TARGET" 2>/dev/null || echo "(unknown)"
echo ""
echo "### Instructions"
if wrong=$(node "$SCRIPT_DIR/instructions-check.mjs" --target "$TARGET" 2>/dev/null); then
    if [ -n "$wrong" ]; then printf '%s\n' "$wrong" | sed 's/^/- /'; else echo "- (nothing that is gone)"; fi
else
    echo "- (needs Node)"
fi
echo ""

# The whole repository except the plugin's own runtime files, wherever a project
# in it keeps them: those are neither state nor source. Listing them made a project
# that does not ignore the directory report uncommitted source every time.
NOT_RUNTIME=(':(top)' ':(top,exclude,glob)**/.harness-anchor/**')

# Paths are shown to a reader, so they are printed as they are, not escaped. git
# still puts quotes around one with a space.
GIT=(git -C "$TARGET" -c core.quotePath=false -c status.relativePaths=true)

# ---- 5. Working tree, two columns (state files vs source) ----
echo "### Working tree"
if git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1; then
    # A state file is one of these in the project's folder. In another one the same name is
    # source: docker/db/init.sh, docs/progress.md.
    own='^...(AGENTS\.md|feature_list\.json|feature_list\.schema\.json|progress\.md|progress-archive\.md|session-handoff\.md|golden-rules\.md|feature_archive\.json|init\.sh)$'
    porcelain=$("${GIT[@]}" status --short -- "${NOT_RUNTIME[@]}" 2>/dev/null || true)
    column() { # $1 = its lines
        if [ -n "$1" ]; then ha_first 50 "$1" | sed 's/^/    /'; else echo "    (clean)"; fi
    }
    echo "state files:"; column "$(grep -E "$own" <<< "$porcelain")"
    echo "source/other:"; column "$(grep -vE "$own" <<< "$porcelain")"
else
    echo "(not a git repo)"
fi
echo ""

# ---- 5b. Secrets scan over state files (v0.15.0) ----
# The commit that /session-end offers stages these files; a pasted command
# output can carry a live credential into git history. Warn-only: labeled
# file:line pointers, the matched VALUE is never echoed. Patterns are heuristic
# (blind spot: novel token formats pass; prose containing "token=..." may
# false-positive — the human adjudicates).
echo "### Secrets scan (state files)"
sec_hits=0
for sf in AGENTS.md feature_list.json feature_archive.json progress.md progress-archive.md session-handoff.md golden-rules.md init.sh; do
    p="$TARGET/$sf"
    [ -f "$p" ] || continue
    while IFS= read -r pl; do
        [ -n "$pl" ] || continue
        pat="${pl%|*}"; label="${pl##*|}"
        lines=$(grep -nE -e "$pat" "$p" 2>/dev/null | head -5 | cut -d: -f1 | tr '\n' ' ')
        for ln in $lines; do
            echo "- SECRET? ${sf}:${ln} (${label}) — redact before committing"
            sec_hits=$((sec_hits + 1))
        done
    done <<'PATTERNS'
AKIA[0-9A-Z]{16}|aws-access-key
(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}|github-token
github_pat_[A-Za-z0-9_]{22,}|github-fine-grained-pat
(^|[^A-Za-z0-9_-])sk-[A-Za-z0-9_-]{20,}|api-secret-key
xox[baprs]-[A-Za-z0-9-]{10,}|slack-token
-----BEGIN [A-Z ]*PRIVATE KEY-----|private-key
[Bb]earer +[A-Za-z0-9._~+/-]{16,}|bearer-token
[A-Z0-9_]*(KEY|SECRET|TOKEN|PASSWORD|PASSWD)=["']?[^"' $<{]{12,}|environment-variable
(api[_-]?key|secret|token|password|passwd)["' ]*[:=]["' ]*[^"' ]{12,}|credential-assignment
PATTERNS
done
if [ "$sec_hits" -eq 0 ]; then echo "- (clean)"; fi
echo ""

# ---- 5c. State hygiene (golden-rules pruning signal, v0.15.0) ----
echo "### State hygiene"
grf="$TARGET/golden-rules.md"
if [ -f "$grf" ]; then
    grn=$(grep -c '^### GR-[0-9]' "$grf" 2>/dev/null | tr -cd '0-9'); [ -n "$grn" ] || grn=0
    grb=$(wc -c < "$grf" 2>/dev/null | tr -cd '0-9'); [ -n "$grb" ] || grb=0
    echo "- golden-rules: ${grn} rule(s), $(( (grb + 1023) / 1024 ))KB of 8KB budget"
    if [ "$grn" -gt 30 ] || [ "$grb" -gt 8192 ]; then
        echo "- consolidation suggested (>30 rules or over budget). Rules marked [user] stay as they are"
    fi
else
    echo "- (no golden-rules.md)"
fi
exit 0
