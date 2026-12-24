#!/usr/bin/env bash
# validate-anchor.sh — Self-consistency check for the harness-anchor plugin.
# Run inside the plugin root, or pass the plugin root as the first positional
# argument (validate-anchor.sh [plugin-root]); it defaults to the repo root.
#
# Checks (labelled [1/12]..[12/12] in the output):
#   [1/12]   Required top-level files exist (.claude-plugin/plugin.json, hooks/hooks.json, etc.)
#   [2/12]   JSON files parse; scripts/*.mjs pass node --check
#   [3-4/12] Every SKILL.md has name + description frontmatter (one line of at most 250 characters); every skills/cpp-* scopes itself to C/C++ within the first 80 chars (invariant #5, skill half); non-vacuity guarded
#   [5/12]   Every agent has name + description frontmatter, a list of tools that lets it neither start others nor edit files, + ends with the single-level constraint line (invariant #3); every evidence-writing agent mkdir -p .harness-anchor before writing (fresh-dir contract — .harness-anchor/ is gitignored, invariant #4)
#   [6/12]   Every command has a description, and lets nothing run without a question but one named script
#   [7/12]   hooks/run-hook.cmd can be started, and the SessionStart hook produces valid JSON
#   [8/12]   Commands directory consistency (each commands/*.md is a usable /command)
#   [9/12]   Every template referenced from commands/anchor.md + cpp-init.md AND from scaffold.sh's template map exists
#   [10/12]  Command↔script wiring: the four mechanism scripts exist + executable + bash -n; every ${CLAUDE_PLUGIN_ROOT}/scripts/* referenced by a command, agent or skill resolves
#   [11/12]  Platform layer (v0.13.0): scripts/lib/portable.sh exists + bash -n; the hook list is DERIVED from hooks/hooks.json (registry → disk: every registered hook exists, sources the lib, and runs inside ha_hook, which sets up the platform and stops it after 5s, invariant #7). tests/windows-compat.sh [5/5] runs the other direction (disk → wiring, globbing hooks/)
#   [12/12]  Platform sidecars (v0.14.0): skills/*/platform/<os>.md ↔ SKILL.md pointer integrity (bidirectional, same-skill relative); os names in taxonomy

set -uo pipefail   # no -e so we report all failures, not abort on first

PLUGIN_ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$PLUGIN_ROOT" || { echo "FATAL: cannot cd to $PLUGIN_ROOT"; exit 2; }

# Interpreter discovery (v0.13.0): python3 → python → py -3 via the shared lib.
# cwd is $PLUGIN_ROOT here (stable), so the relative lib path resolves. Dev-surface
# scripts REQUIRE an engine; a python-less machine gets a loud NOTE and the
# python-backed checks below fail visibly (intended — CI always has an engine).
HA_LIB_DIR="scripts/lib"
# shellcheck disable=SC1091
. "${HA_LIB_DIR}/portable.sh" 2>/dev/null || true
PYBIN=""
command -v ha_python >/dev/null 2>&1 && PYBIN=$(ha_python || true)
if [ -z "$PYBIN" ]; then
    echo "NOTE: no python interpreter (python3/python/py) found — python-backed checks will fail; install Python or rely on CI." >&2
fi

# HA_OS taxonomy — MUST mirror scripts/lib/portable.sh ha_platform_init.
HA_OS_TAXONOMY="windows darwin linux"

FAIL=0
PASS_COUNT=0
FAIL_COUNT=0

ok()   { echo "  OK    $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "  FAIL  $*"; FAIL_COUNT=$((FAIL_COUNT+1)); FAIL=1; }
warn() { echo "  WARN  $*"; }

# Every session carries the descriptions, so each is short; scripts/measure-context.sh has
# the limit for all of them together. They are written without quotes, and ": " would make
# that invalid YAML.
MAX_DESCRIPTION=250
check_description() { # <file> <description>
    if [ -z "$2" ]; then fail "$1: description missing"
    elif [[ "$2" == [\>\|]* ]]; then fail "$1: a folded description, which nothing here can measure. Write it on one line"
    elif [ "${#2}" -gt "$MAX_DESCRIPTION" ]; then fail "$1: description of ${#2} characters, more than $MAX_DESCRIPTION"
    elif [[ "$2" == *": "* ]]; then fail "$1: ': ' in the description, which needs quotes in YAML"
    else ok "$1: description of ${#2} characters"; fi
}

echo "=== harness-anchor validate ==="
echo "Root: $PLUGIN_ROOT"
echo ""

# ---- 1. Required files ----
echo "[1/12] Required files..."
for f in \
    .claude-plugin/plugin.json \
    .claude-plugin/marketplace.json \
    hooks/hooks.json \
    hooks/run-hook.cmd \
    hooks/pre-compact \
    hooks/session-start \
    hooks/rules.md \
    README.md \
    CLAUDE.md \
    LICENSE \
    .gitignore
do
    if [ -f "$f" ]; then ok "$f"; else fail "missing $f"; fi
done
echo ""

# ---- 2. JSON validity ----
echo "[2/12] JSON parse + scripts/*.mjs syntax..."
while IFS= read -r f; do
    # shellcheck disable=SC2086
    if [ -n "$PYBIN" ] && $PYBIN -c "import json; json.load(open('$f'))" 2>/dev/null; then
        ok "parse $f"
    else
        fail "invalid JSON: $f"
    fi
done < <(find . -name '*.json' -not -path './node_modules/*' -not -path './.harness-anchor/*' -not -path './tests/manifest-fixtures/*' 2>/dev/null)
# 2b: Node tools must at least parse (glob, not an enumerated list — enumeration rots).
if command -v node >/dev/null 2>&1; then
    while IFS= read -r mjs; do
        if node --check "$mjs" >/dev/null 2>&1; then
            ok "node --check $mjs"
        else
            fail "syntax error: $mjs (node --check)"
        fi
    done < <(find scripts -name '*.mjs' 2>/dev/null | sort)
else
    warn "node not found — skipping scripts/*.mjs syntax checks"
fi
echo ""

# ---- 3 & 4. SKILL.md frontmatter ----
echo "[3-4/12] SKILL.md frontmatter (name, description, invariant #5 C/C++ scoping)..."
# Initialised before the loop, not inside it: this file runs under `set -u`, where
# reading an unset name aborts the script (CLAUDE.md, "Shell hazards", #1).
CPP_SKILLS_SEEN=0
while IFS= read -r skill; do
    if [ "$(head -1 "$skill")" != "---" ]; then
        fail "$skill: missing frontmatter opener"
        continue
    fi
    name=$(awk '/^---$/{c++; next} c==1 && /^name:/{sub(/^name:[[:space:]]*/,""); print; exit}' "$skill")
    desc=$(awk '/^---$/{c++; next} c==1 && /^description:/{sub(/^description:[[:space:]]*/,""); print; exit}' "$skill")
    if [ -z "$name" ]; then
        fail "$skill: name missing"
    else
        ok "$skill name=$name"
    fi
    check_description "$skill" "$desc"

    # Invariant #5, skill half (v0.18.0): a C/C++ skill must scope itself to C/C++
    # inside the first 80 chars — the window invariant #6 says carries the trigger
    # load. cpp-detect.sh gates the two C/C++ commands, but NOT skill
    # loading: skills are chosen by description matching,
    # so this string is the whole gate. Nothing checked it before, and the
    # invariant's old wording asked for something else entirely (a build-system
    # reference), which three of the four skills correctly do not have.
    case "$skill" in
        skills/cpp-*)
            CPP_SKILLS_SEEN=$((CPP_SKILLS_SEEN+1))
            head80=$(printf '%s' "$desc" | cut -c1-80)
            if grep -qF 'C/C++' <<< "$head80"; then
                ok "$skill scopes to C/C++ in its first 80 chars"
            else
                fail "$skill: no 'C/C++' in the first 80 chars of the description — it can trigger in a non-C/C++ project (invariant #5)"
            fi
            ;;
    esac
done < <(find skills -name SKILL.md 2>/dev/null)

# Non-vacuity guard: if the glob stops matching, every C/C++ assertion above
# silently vanishes and this section reports all-pass having checked nothing.
if [ "$CPP_SKILLS_SEEN" -eq 0 ]; then
    fail "no skills/cpp-* SKILL.md matched — the invariant #5 check above ran zero times"
else
    ok "invariant #5 checked against $CPP_SKILLS_SEEN C/C++ skill(s)"
fi
echo ""

# ---- 5. Agent frontmatter (name + description) ----
echo "[5/12] Agent frontmatter + single-level constraint (invariant #3) + fresh-dir evidence contract (invariant #4)..."
if [ -d agents ]; then
    while IFS= read -r agent; do
        [ -e "$agent" ] || continue
        if [ "$(head -1 "$agent")" != "---" ]; then
            fail "$agent: missing frontmatter opener"
            continue
        fi
        name=$(awk '/^---$/{c++; next} c==1 && /^name:/{sub(/^name:[[:space:]]*/,""); print; exit}' "$agent")
        desc=$(awk '/^---$/{c++; next} c==1 && /^description:/{sub(/^description:[[:space:]]*/,""); print; exit}' "$agent")
        if [ -z "$name" ]; then
            fail "$agent: name missing"
        else
            ok "$agent name=$name"
        fi
        check_description "$agent" "$desc"
        # Invariant #3: every subagent prompt must end with the single-level constraint.
        if grep -q 'Do not invoke other subagents from this one' "$agent"; then
            ok "$agent single-level constraint"
        else
            fail "$agent: missing single-level constraint line (invariant #3)"
        fi
        # What holds it to that is the list of its tools. Without one it has them all.
        tools=$(awk '/^---$/{c++; next} c==1 && /^tools:/{sub(/^tools:[[:space:]]*/,""); print; exit}' "$agent")
        if [ -z "$tools" ]; then
            fail "$agent: no 'tools:' line, so it has every tool"
        elif grep -qE '(^|[ ,])(Agent|Task|Write|Edit|NotebookEdit)([ ,(]|$)' <<< "$tools"; then
            fail "$agent: its tools let it start other subagents or edit files: $tools"
        else
            ok "$agent can neither start other subagents nor edit files"
        fi
    done < <(find agents -name '*.md' 2>/dev/null)
else
    warn "no agents/ directory"
fi
# Fresh-dir contract: .harness-anchor/ is gitignored (invariant #4), and whoever writes there
# may be the first one in this clone or worktree. So a text that says "to `.harness-anchor/`"
# or shows a redirection into it also says to `mkdir -p` it.
writers=0
while IFS= read -r f; do
    writers=$((writers+1))
    if grep -q 'mkdir -p \.harness-anchor' "$f"; then
        ok "$f creates .harness-anchor before writing there"
    else
        fail "$f: writes to .harness-anchor/ without 'mkdir -p .harness-anchor' (fresh-dir contract)"
    fi
done < <(grep -rlE '(tee|>|to) `?\.harness-anchor/' agents commands skills --include='*.md')
[ "$writers" -gt 0 ] || fail "no text writes to .harness-anchor/ any more, so the fresh-dir contract checks nothing"
echo ""

# ---- 6. Command frontmatter (description, no name required) ----
echo "[6/12] Command frontmatter (description, and what runs without a question)..."
if [ -d commands ]; then
    while IFS= read -r cmd; do
        [ -e "$cmd" ] || continue
        if [ "$(head -1 "$cmd")" != "---" ]; then
            fail "$cmd: missing frontmatter opener"
            continue
        fi
        # Commands do NOT have a `name` field — the filename IS the name.
        desc=$(awk '/^---$/{c++; next} c==1 && /^description:/{sub(/^description:[[:space:]]*/,""); print; exit}' "$cmd")
        check_description "$cmd" "$desc"
        # This line does not limit a command. It lets the agent use these tools without a question
        # until the user writes again (tests/platform/cases/permissions.test.mjs). So it may name
        # one of our own scripts, as it is called, and nothing after it.
        grant=$(awk '/^---$/{c++; next} c==1 && /^allowed-tools:/{sub(/^allowed-tools:[[:space:]]*/,""); print; exit}' "$cmd")
        if [ -z "$grant" ]; then
            ok "$cmd lets nothing run without a question"
        elif [[ "$grant" =~ ^Bash\(bash\ \"\$\{CLAUDE_PLUGIN_ROOT\}/scripts/[a-z-]+\.sh\"\)$ ]]; then
            ok "$cmd lets one script run without a question: $grant"
        else
            fail "$cmd: 'allowed-tools: $grant' lets more run without a question than one of our own scripts"
        fi
    done < <(find commands -name '*.md' 2>/dev/null)
else
    warn "no commands/ directory"
fi
echo ""

# ---- 7. SessionStart hook smoke test ----
echo "[7/12] Launcher and SessionStart hook smoke test..."
# Claude Code starts this file itself, and all others through it. Ask git first: it has the bit
# also on Windows, where the file system has none.
bit=$(git ls-files -s hooks/run-hook.cmd 2>/dev/null)
if [[ "$bit" == 100755* ]] || { [ -z "$bit" ] && [ -x hooks/run-hook.cmd ]; }; then
    ok "hooks/run-hook.cmd can be started"
else
    fail "hooks/run-hook.cmd is not executable, so no hook runs on Linux and macOS"
fi
if [ -f hooks/session-start ]; then
    # shellcheck disable=SC2086
    if out=$(CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT" bash hooks/session-start 2>/dev/null) && [ -n "$PYBIN" ] && \
       echo "$out" | $PYBIN -c "import sys,json; d=json.load(sys.stdin); assert 'hookSpecificOutput' in d, 'missing hookSpecificOutput'; assert d['hookSpecificOutput'].get('hookEventName')=='SessionStart'" 2>/dev/null; then
        ok "session-start produces valid SessionStart JSON"
    else
        fail "session-start invalid output: $(echo "$out" | head -c 200)"
    fi
else
    fail "hooks/session-start is missing"
fi
echo ""

# ---- 8. Commands referenced ----
echo "[8/12] Commands directory consistency..."
if [ -d commands ]; then
    for cmd in commands/*.md; do
        [ -e "$cmd" ] || continue
        cmd_name=$(basename "$cmd" .md)
        if grep -qx "# /harness-anchor:$cmd_name" "$cmd"; then
            ok "$cmd opens with the name it is typed by"
        else
            fail "$cmd: no heading '# /harness-anchor:$cmd_name'"
        fi
    done
else
    warn "no commands/ directory (Phase 1 only — OK)"
fi
echo ""

# ---- 9. Templates referenced in /anchor + /cpp-init exist ----
echo "[9/12] Templates referenced by the anchor and cpp-init commands..."
found_any_cmd=0
for src in commands/anchor.md commands/cpp-init.md; do
    [ -f "$src" ] || continue
    found_any_cmd=1
    while IFS= read -r tpl; do
        # Skip directory references (trailing slash) and empty matches
        case "$tpl" in
            */) continue ;;
            "") continue ;;
        esac
        if [ -f "$tpl" ]; then
            ok "$tpl ($src)"
        elif [ -d "$tpl" ]; then
            ok "$tpl (dir, $src)"
        else
            fail "missing template: $tpl (referenced by $src)"
        fi
    done < <(grep -oE 'templates/[A-Za-z0-9._/-]+' "$src" | sort -u)
done
if [ "$found_any_cmd" -eq 0 ]; then
    warn "commands/anchor.md and commands/cpp-init.md not present yet — skipping template cross-check"
fi
# 9b: templates referenced by scaffold.sh's map — the thin /anchor + /cpp-init
# no longer name template paths (the map moved into the script), so the
# existence cross-check follows the map or it checks nothing.
if [ -f scripts/scaffold.sh ]; then
    while IFS= read -r tpl; do
        [ -n "$tpl" ] || continue
        if [ -f "templates/$tpl" ]; then
            ok "templates/$tpl (scaffold.sh map)"
        else
            fail "missing template: templates/$tpl (scaffold.sh map)"
        fi
    done < <(grep -oE '[A-Za-z0-9._/-]+\.tpl\|' scripts/scaffold.sh | sed 's/|$//' | sort -u)
    if grep -q 'feature_list\.schema\.json|' scripts/scaffold.sh; then
        if [ -f templates/feature_list.schema.json ]; then
            ok "templates/feature_list.schema.json (scaffold.sh map)"
        else
            fail "missing template: templates/feature_list.schema.json (scaffold.sh map)"
        fi
    fi
fi
echo ""

# ---- 10. Command↔script wiring (thin-wrapper single point) ----
echo "[10/12] Command↔script wiring..."
for s in \
    scripts/golden-rules-check.sh \
    scripts/status-report.sh \
    scripts/scaffold.sh \
    scripts/session-end-precheck.sh \
    scripts/cpp-tool-discovery.sh \
    scripts/doc-drift-scan.sh
do
    if [ -x "$s" ]; then ok "$s executable"; else fail "$s missing or not executable"; fi
    if [ -f "$s" ] && bash -n "$s" 2>/dev/null; then ok "$s bash -n"; else fail "$s fails bash -n"; fi
done
# Every scripts/* path referenced from commands/, agents/ or skills/ must exist —
# a thin wrapper whose script reference rots is a dead command.
while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    if [ -f "$ref" ]; then ok "referenced $ref"; else fail "dangling script reference: $ref (from commands/, agents/ or skills/)"; fi
done < <(grep -rhoE '\{CLAUDE_PLUGIN_ROOT\}/scripts/[A-Za-z0-9._-]+' commands/ agents/ skills/ 2>/dev/null | sed 's|.*{CLAUDE_PLUGIN_ROOT}/||' | sort -u)
echo ""

# ---- 11. Platform layer wiring (v0.13.0 Windows compatibility) ----
echo "[11/12] Platform layer (scripts/lib/portable.sh) wiring..."
LIB="scripts/lib/portable.sh"
if [ -f "$LIB" ]; then
    ok "$LIB present"
    if bash -n "$LIB" 2>/dev/null; then ok "$LIB bash -n"; else fail "$LIB fails bash -n"; fi
    # portable.sh is the SINGLE source of the engine chain (python3→python→py→node), of
    # the platform set-up and of the time limit. A hook that does not go through it
    # reverts to bare `python3`, which fails where only `python`/`py`/`node` exist.
    # The hook list is DERIVED from hooks/hooks.json — the file Claude Code
    # actually executes — never enumerated here. An enumeration rots: the same
    # one in tests/windows-compat.sh silently stopped covering hooks/pre-compact
    # for two releases. Deriving it also closes a hole no check in this repo
    # covered: a hook REGISTERED in hooks.json whose file is missing. [1/12]
    # lists only two of the five hooks, and hooks.json itself is validated for
    # JSON syntax alone, so a dangling registration was invisible.
    #
    # Complementary, not redundant, with windows-compat's [5/5]: that one globs
    # hooks/ (present on disk -> must be wired); this one starts from the
    # registry (registered -> must exist AND be wired). Neither direction alone
    # catches both failures.
    n_cmd=$(grep -c '"type"[[:space:]]*:[[:space:]]*"command"' hooks/hooks.json 2>/dev/null || true)
    hook_cmds=$(sed -n 's|.*run-hook\.cmd[^ ]*[[:space:]]\([a-z][a-z0-9-]*\).*|\1|p' hooks/hooks.json 2>/dev/null)
    n_parsed=$(printf '%s\n' "$hook_cmds" | grep -c . || true)
    # Non-vacuity guard: a parse that returns nothing (or misses a registration
    # written in an unrecognized shape) would make the loop below a no-op and
    # report all-pass having checked nothing.
    if [ "$n_parsed" -eq 0 ]; then
        fail "no hook command parsed from hooks/hooks.json — the wiring loop would pass vacuously"
    elif [ "$n_parsed" -ne "$n_cmd" ]; then
        fail "hooks.json declares $n_cmd command hook(s), only $n_parsed parsed — an unrecognized command shape is unchecked"
    else
        ok "hooks.json: all $n_parsed registered hook command(s) parsed"
    fi
    for name in $(printf '%s\n' "$hook_cmds" | sort -u); do
        h="hooks/$name"
        if [ ! -f "$h" ]; then
            fail "hooks.json registers '$name' but $h does not exist"
            continue
        fi
        if grep -q 'scripts/lib/portable\.sh' "$h"; then ok "$h sources portable.sh"; else fail "$h does not source portable.sh (engine chain unwired)"; fi
        # ha_hook sets up the platform and stops the hook after 5 seconds (invariant #7). It
        # has to be the last line: nothing after it runs, and nothing before it is covered.
        # That the limit works is tested in tests/hook-contracts/timeout.sh.
        if [ "$(tail -1 "$h")" = "ha_hook main" ]; then ok "$h runs inside ha_hook"; else fail "$h does not end with the line 'ha_hook main', so nothing stops it after 5s (invariant #7)"; fi
        # CLAUDE.md invariant #1: hooks warn, they never block. A comment may name the
        # fields that block; code may not, and exit 2 blocks as well.
        if grep -qE 'permissionDecision|stopReason|"decision|continue\\*"[[:space:]]*:|exit 2' <<< "$(grep -vE '^[[:space:]]*#' "$h")"; then
            fail "$h can block (invariant #1: hooks are warn-only)"
        else
            ok "$h cannot block"
        fi
    done
else
    fail "$LIB missing — the v0.13.0 platform layer is not installed"
fi
echo ""

# ---- 12. Platform sidecars (v0.14.0 cross-platform modularization) ----
echo "[12/12] Platform sidecars (skills/*/platform/<os>.md <-> SKILL.md pointers)..."
found_platform=0
for pdir in skills/*/platform; do
    [ -d "$pdir" ] || continue
    found_platform=1
    sk="${pdir%/platform}/SKILL.md"
    for pf in "$pdir"/*.md; do
        [ -e "$pf" ] || continue
        base=$(basename "$pf" .md)
        case " $HA_OS_TAXONOMY " in
            *" $base "*) ok "$pf name in taxonomy" ;;
            *) fail "$pf: os name '$base' not in taxonomy ($HA_OS_TAXONOMY)" ;;
        esac
        # Forward integrity: an unreferenced sidecar is an orphan the agent is
        # never pointed at — dead weight pretending to be coverage.
        if [ -f "$sk" ] && grep -q "platform/${base}\.md" "$sk"; then
            ok "$pf referenced from $sk"
        else
            fail "$pf: orphan — no platform/${base}.md pointer in $sk"
        fi
    done
done
[ "$found_platform" -eq 0 ] && warn "no skills/*/platform directories (fine until a skill grows platform depth)"
# Reverse integrity: every platform/<os>.md literal in a SKILL.md must resolve
# in THAT skill's own directory (pointers are same-skill relative by rule;
# cross-skill mentions name the skill, never a path).
while IFS= read -r line; do
    [ -n "$line" ] || continue
    f="${line%%:*}"; ref="${line#*:}"
    d=$(dirname "$f")
    if [ -f "$d/$ref" ]; then ok "$f -> $ref resolves"; else fail "dangling platform pointer: $ref (from $f)"; fi
done < <(grep -oE 'platform/[a-z0-9]+\.md' skills/*/SKILL.md 2>/dev/null | sort -u)
echo ""

# ---- Summary ----
echo "==================================="
echo " Pass: $PASS_COUNT    Fail: $FAIL_COUNT"
if [ "$FAIL" -eq 0 ]; then
    echo " STATUS: PASSED"
    exit 0
else
    echo " STATUS: FAILED"
    exit 1
fi
