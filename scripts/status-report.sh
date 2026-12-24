#!/usr/bin/env bash
# status-report.sh — Deterministic /status snapshot: all sections in one run.
# Read-only. The /status command prints this output VERBATIM (thin wrapper).
#
# Without Python and Node the sections about feature_list.json say that, and the others
# still report. The evidence for each criterion and the line for /goal come from
# scripts/evidence.mjs, which needs Node.
#
# Usage: status-report.sh [--target <dir>]     any folder of the project
# Exit 0 always (facts reported; "not anchored" is a fact, not an error);
# 2 = usage error.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/portable.sh" || exit 1
ha_platform_init
TARGET="."
while [ $# -gt 0 ]; do
    case "$1" in
        --target)
            shift
            [ $# -gt 0 ] && [ -d "${1:-}" ] || { echo "status-report: --target requires an existing directory" >&2; exit 2; }
            TARGET="$1" ;;
        *) echo "status-report: unknown argument '$1'" >&2; exit 2 ;;
    esac
    shift
done

TARGET=$(ha_project_dir "$TARGET")

FLIST="$TARGET/feature_list.json"
if [ ! -f "$FLIST" ]; then
    echo "Project not anchored — run /harness-anchor:anchor first"
    exit 0
fi

fmt_age() { # $1 = seconds
    if   [ "$1" -lt 7200 ];   then echo "$(( $1 / 60 )) minute(s) ago"
    elif [ "$1" -lt 172800 ]; then echo "$(( $1 / 3600 )) hour(s) ago"
    else                           echo "$(( $1 / 86400 )) day(s) ago"; fi
}
NOW=$(date +%s)

ARCHIVE="$TARGET/feature_archive.json"
[ -f "$ARCHIVE" ] || ARCHIVE=""
facts=$(ha_flist_facts "$FLIST" "$ARCHIVE")
fact() { sed -n "s/^$1=//p" <<< "$facts"; }
unknown="(unknown: $(ha_flist_trouble))"

echo "## Status — $([ -n "$facts" ] && fact project || basename "$TARGET")"
echo ""
echo "### Active feature"
if [ -z "$facts" ]; then
    echo "$unknown"
elif [ -n "$(fact active)" ]; then
    fact active | sed 's/^\([^:]*\):/- **\1**:/'
else
    echo "(no in-progress feature)"
fi
echo ""
echo "### Feature counts"
if [ -z "$facts" ]; then
    echo "$unknown"
else
    echo "- planned: $(fact planned)"
    echo "- in-progress: $(fact in-progress)"
    case "$(fact archived)" in
        "") archived="" ;;
        -1) archived=" (archive unreadable)" ;;
        *)  archived=" (+$(fact archived) archived)" ;;
    esac
    echo "- pass: $(fact pass)$archived"
    echo "- blocked: $(fact blocked)"
fi
echo ""
echo "### Evidence"
ha_evidence "$TARGET" 2>/dev/null || echo "(unknown)"
if ledger=$(node "$SCRIPT_DIR/feature-list-validate.mjs" "$FLIST" 2>/dev/null) || [ -n "$ledger" ]; then
    [ -z "$ledger" ] || printf '%s\n' "$ledger" | sed 's/^/- /'
fi
echo ""
echo "### Git working tree"
if git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1; then
    # quotePath=false: print a name that is not ASCII as it is, not escaped.
    tree=$(git -C "$TARGET" -c core.quotePath=false status --porcelain 2>/dev/null || true)
    if [ -n "$tree" ]; then ha_first 50 "$tree"; else echo "(clean)"; fi
else
    echo "(not a git repo)"
fi
echo ""
echo "### Session handoff (head)"
if [ -f "$TARGET/session-handoff.md" ]; then
    head -15 "$TARGET/session-handoff.md"
else
    echo "(no session-handoff.md — run /harness-anchor:session-end after work)"
fi
echo ""
echo "### Harness health"
if [ -f "$TARGET/golden-rules.md" ] && [ -x "$SCRIPT_DIR/golden-rules-check.sh" ]; then
    gc_counts=$(bash "$SCRIPT_DIR/golden-rules-check.sh" --target "$TARGET" --count 2>/dev/null || echo "0 0")
    echo "- golden rules: ${gc_counts%% *} rule(s) (${gc_counts##* } mechanical)"
else
    echo "- golden rules: (none — seed via capturing-golden-rules)"
fi
newest_drift=$(ls -t "$TARGET/.harness-anchor"/drift-*.md 2>/dev/null | head -1 || true)
if [ -n "$newest_drift" ] && [ -f "$newest_drift" ]; then
    dm=$(ha_mtime "$newest_drift"); dm="${dm:-$NOW}"
    dv=$(awk '/^### Verdict/{f=1; next} f && /^- /{print; exit}' "$newest_drift" 2>/dev/null || true)
    case "$dv" in
        *"DRIFT FOUND"*) dverdict="DRIFT FOUND" ;;
        *CLEAN*)         dverdict="CLEAN" ;;
        *)               dverdict="(verdict unparsed)" ;;
    esac
    echo "- last gc scan: $(fmt_age $((NOW - dm))) — $dverdict"
else
    echo "- last gc scan: never — run /harness-anchor:gc"
fi
if [ -f "$TARGET/session-handoff.md" ]; then
    # Of a file that git has as it is, git knows the age. Its own time is that of the checkout.
    hm=""
    if git -C "$TARGET" ls-files --error-unmatch -- session-handoff.md >/dev/null 2>&1 && git -C "$TARGET" diff --quiet HEAD -- session-handoff.md 2>/dev/null; then
        hm=$(git -C "$TARGET" log -1 --format=%ct -- session-handoff.md 2>/dev/null)
    fi
    hm="${hm:-$(ha_mtime "$TARGET/session-handoff.md")}"; hm="${hm:-$NOW}"
    behind=$(ha_commits_behind "$TARGET" session-handoff.md)
    echo "- handoff age: $(fmt_age $((NOW - hm)))$([ "${behind:-0}" -eq 0 ] || echo ", $behind commit(s) behind")"
else
    echo "- handoff age: (no handoff)"
fi
# AGENTS.md is not among them: nothing in this plugin makes it longer, or could make it shorter.
budgets=""
for spec in "progress.md:65536" "feature_list.json:32768" "golden-rules.md:8192" "session-handoff.md:4096"; do
    bf="${spec%%:*}"; bcap="${spec##*:}"
    bp="$TARGET/$bf"
    [ -f "$bp" ] || continue
    bs=$(wc -c < "$bp" 2>/dev/null | tr -cd '0-9'); bs="${bs:-0}"
    entry="$bf $(( (bs + 1023) / 1024 ))KB/$((bcap / 1024))KB"
    [ "$bs" -gt "$bcap" ] && entry="$entry OVER — /harness-anchor:session-end offers archival/trim"
    if [ -z "$budgets" ]; then budgets="$entry"; else budgets="$budgets · $entry"; fi
done
echo "- state budgets: ${budgets:-"(no budgeted state files present)"}"
if goal=$(cd "$TARGET" && node "$SCRIPT_DIR/evidence.mjs" goal 2>/dev/null); then
    echo ""
    echo "### Until it is done"
    echo "Type this line, and Claude Code goes on by itself until a second model finds that the feature is done:"
    echo ""
    printf '%s\n' "$goal"
fi
exit 0
