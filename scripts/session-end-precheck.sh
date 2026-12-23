#!/usr/bin/env bash
# session-end-precheck.sh — One-call fact gathering for /session-end.
# Replaces the ritual's scattered mechanical steps (active feature, init.sh
# run, archival dry-run, ledger validation, evidence for each criterion, files and
# commands that AGENTS.md names and that are gone, whole-tree scan, secrets scan,
# state hygiene, TOC structural hint) with a single deterministic block.
# FACTS ONLY — the judgment half of
# /session-end (handoff/progress composition, status flips, archival consent,
# commits) stays with the calling agent.
#
# Usage: session-end-precheck.sh [--target <dir>] [--skip-init]     any folder of the project
# Exit 0 always (facts reported); 2 = usage error.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# Platform layer (v0.13.0): engine discovery (python3→python→py→node).
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/portable.sh" 2>/dev/null || true
command -v ha_platform_init >/dev/null 2>&1 && ha_platform_init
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
if command -v ha_project_dir >/dev/null 2>&1; then TARGET=$(ha_project_dir "$TARGET"); fi

echo "## Session-end pre-check — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
[ "$TARGET" = "$given" ] || echo "Project folder: $TARGET"
echo ""

# ---- 1. Active feature + counts (python3→node engine, key=value protocol) ----
echo "### Active feature"
FLIST="$TARGET/feature_list.json"
if [ ! -f "$FLIST" ]; then
    echo "(no feature_list.json — un-anchored; suggest /harness-anchor:anchor)"
else
    facts=""
    HA_PY="${HA_PY:-}"
    command -v ha_python >/dev/null 2>&1 && HA_PY=$(ha_python || true)
    if [ -n "$HA_PY" ] && [ "${HA_JSON_ENGINE:-}" != "node" ]; then
        # shellcheck disable=SC2086
        facts=$($HA_PY - "$FLIST" <<'PY' 2>/dev/null || true
import json, sys
def clean(s): return str(s).replace("\n", " ").replace("\t", " ")
try:
    d = json.load(open(sys.argv[1], encoding="utf-8-sig"))
    features = d.get("features", [])
    assert isinstance(features, list)
except Exception:
    sys.exit(3)
counts = {}
active = None
for f in features:
    if not isinstance(f, dict):
        continue
    s = f.get("status", "unknown")
    counts[s] = counts.get(s, 0) + 1
    if s == "in-progress" and active is None:
        active = f
if active is not None:
    print("active=%s: %s" % (clean(active.get("id", "?")), clean(active.get("name", ""))))
print("counts=planned %d / in-progress %d / pass %d / blocked %d" % (
    counts.get("planned", 0), counts.get("in-progress", 0),
    counts.get("pass", 0), counts.get("blocked", 0)))
PY
)
    fi
    if [ -z "$facts" ] && command -v node >/dev/null 2>&1; then
        facts=$(node -e '
const fs = require("fs");
const clean = s => String(s).replace(/[\n\t]/g, " ");
let d; try { d = JSON.parse(fs.readFileSync(process.argv[1], "utf8").replace(/^\uFEFF/, "")); } catch (e) { process.exit(3); }
if (!Array.isArray(d.features === undefined ? [] : d.features)) process.exit(3);
const counts = {}; let active = null;
for (const f of (d.features || []).filter((f) => f && typeof f === "object")) {
    const s = f.status || "unknown";
    counts[s] = (counts[s] || 0) + 1;
    if (s === "in-progress" && active === null) active = f;
}
if (active !== null) console.log("active=" + clean(active.id || "?") + ": " + clean(active.name || ""));
console.log("counts=planned " + (counts["planned"]||0) + " / in-progress " + (counts["in-progress"]||0)
    + " / pass " + (counts["pass"]||0) + " / blocked " + (counts["blocked"]||0));
' "$FLIST" 2>/dev/null || true)
    fi
    # Windows python/node emit \r\n; strip stray CR from the multi-line facts. (v0.13.0)
    facts="${facts//$'\r'/}"
    if [ -z "$facts" ]; then
        echo "(unknown: $(ha_flist_trouble 2>/dev/null || echo "feature_list.json could not be read"))"
    else
        av=$(printf '%s\n' "$facts" | sed -n 's/^active=//p')
        cv=$(printf '%s\n' "$facts" | sed -n 's/^counts=//p')
        if [ -n "$av" ]; then echo "- **${av%%:*}**:${av#*:}"; else echo "- (no in-progress feature)"; fi
        echo "- counts: $cv"
    fi
fi
echo ""

# ---- 2. init.sh under a 60s SIGKILL watchdog ----
echo "### init.sh"
if [ "$SKIP_INIT" -eq 1 ]; then
    echo "- init.sh: SKIPPED (--skip-init)"
elif [ ! -f "$TARGET/init.sh" ]; then
    echo "- init.sh: (no init.sh)"
else
    of=$(mktemp); rf=$(mktemp)
    ( cd "$TARGET" && bash init.sh > "$of" 2>&1; echo $? > "$rf" ) &
    ip=$!
    ( sleep 60; kill -9 "$ip" 2>/dev/null ) >/dev/null 2>&1 &
    wd=$!
    wait "$ip" 2>/dev/null
    kill -9 "$wd" 2>/dev/null; wait "$wd" 2>/dev/null
    if [ ! -s "$rf" ]; then
        echo "- init.sh: TIMEOUT (>60s)"
        tail -5 "$of" 2>/dev/null | sed 's/^/    /'
    else
        irc=$(tr -cd '0-9' < "$rf"); irc="${irc:-1}"
        if [ "$irc" -eq 0 ]; then
            echo "- init.sh: PASS (exit 0)"
        else
            echo "- init.sh: FAIL (exit $irc)"
            tail -5 "$of" 2>/dev/null | sed 's/^/    /'
        fi
    fi
    rm -f "$of" "$rf"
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
if [ ! -f "$FLIST" ]; then
    echo "- (no feature_list.json)"
elif command -v node >/dev/null 2>&1 && [ -f "$SCRIPT_DIR/feature-list-validate.mjs" ]; then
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
    if [ -n "$wrong" ]; then printf '%s\n' "$wrong" | sed 's/^/- /'; else echo "- (nothing that is not there)"; fi
else
    echo "- (needs Node)"
fi
echo ""

# The whole repository except the plugin's own runtime files, wherever a project
# in it keeps them: those are neither state nor source, and index-builder.mjs never
# indexes them. Listing them made a project that does not ignore the directory
# report uncommitted source every time.
NOT_RUNTIME=(':(top)' ':(top,exclude,glob)**/.harness-anchor/**')

# Paths are shown to a reader, so they are printed as they are, not escaped. git
# still puts quotes around one with a space.
GIT=(git -C "$TARGET" -c core.quotePath=false)

# ---- 5. Working tree, two columns (state files vs source) ----
echo "### Working tree"
if git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1; then
    porcelain=$("${GIT[@]}" status --short -- "${NOT_RUNTIME[@]}" 2>/dev/null || true)
    state_lines=""; source_lines=""
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        path="${line#???}"
        path="${path#* -> }"
        base=$(basename "${path%\"}")
        case "$base" in
            AGENTS.md|feature_list.json|feature_list.schema.json|progress.md|progress-archive.md|session-handoff.md|PROJECT-TOC.md|golden-rules.md|feature_archive.json|context-budget.md|init.sh)
                state_lines="${state_lines}    ${line}
" ;;
            *)
                source_lines="${source_lines}    ${line}
" ;;
        esac
    done <<EOF
$porcelain
EOF
    echo "state files:"
    if [ -n "$state_lines" ]; then printf '%s' "$state_lines"; else echo "    (clean)"; fi
    echo "source/other:"
    if [ -n "$source_lines" ]; then printf '%s' "$source_lines"; else echo "    (clean)"; fi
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
for sf in AGENTS.md feature_list.json feature_archive.json progress.md progress-archive.md session-handoff.md golden-rules.md context-budget.md PROJECT-TOC.md init.sh; do
    p="$TARGET/$sf"
    [ -f "$p" ] || continue
    while IFS= read -r pl; do
        [ -n "$pl" ] || continue
        pat="${pl%|*}"; label="${pl##*|}"
        lines=$(grep -nE "$pat" "$p" 2>/dev/null | head -5 | cut -d: -f1 | tr '\n' ' ')
        for ln in $lines; do
            echo "- SECRET? ${sf}:${ln} (${label}) — redact before committing"
            sec_hits=$((sec_hits + 1))
        done
    done <<'PATTERNS'
AKIA[0-9A-Z]{16}|aws-access-key
(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}|github-token
github_pat_[A-Za-z0-9_]{22,}|github-fine-grained-pat
sk-[A-Za-z0-9_-]{20,}|api-secret-key
xox[baprs]-[A-Za-z0-9-]{10,}|slack-token
-----BEGIN [A-Z ]*PRIVATE KEY-----|private-key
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
echo ""

# ---- 6. TOC structural changes since anchor (A/D + untracked, cap 20) ----
echo "### TOC structural changes since anchor"
toc="$TARGET/PROJECT-TOC.md"
anchor=""
if [ -f "$toc" ]; then
    # Same extraction pattern as toc-freshness.sh (kept in sync by tests there).
    anchor=$(grep -oE 'generated-at-commit:[[:space:]]*[A-Za-z0-9_]+' "$toc" 2>/dev/null | head -1 | awk '{print $NF}' || true)
fi
if [ -z "$anchor" ] || [ "$anchor" = "PLACEHOLDER_COMMIT_SHA" ] \
   || ! git -C "$TARGET" cat-file -t "$anchor" >/dev/null 2>&1; then
    echo "(no TOC anchor)"
else
    # Not the index itself: it is always committed after the commit it describes.
    INDEXED=("${NOT_RUNTIME[@]}" ':(top,exclude,glob)**/PROJECT-TOC.md')
    # A moved file shows as one gone and one new. Looking for renames would need old
    # contents, which a partial clone lacks.
    changes=$( { "${GIT[@]}" diff --name-status --no-renames "$anchor" HEAD -- "${INDEXED[@]}" 2>/dev/null | awk '$1 ~ /^(A|D)/'; \
                 "${GIT[@]}" status --porcelain -- "${INDEXED[@]}" 2>/dev/null | awk '/^\?\? / { p = substr($0, 4); gsub(/^"|"$/, "", p); printf "A(untracked)\t%s\n", p }'; } || true)
    if [ -z "$changes" ]; then
        echo "(none)"
    else
        total=$(printf '%s\n' "$changes" | grep -c .)
        printf '%s\n' "$changes" | head -20
        [ "$total" -gt 20 ] && echo "(+$((total - 20)) more)"
    fi
fi
exit 0
