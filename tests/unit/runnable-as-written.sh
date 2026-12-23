#!/usr/bin/env bash
# runnable-as-written.sh — What the plugin tells the model to run works as it is written.
#
#   1. ${CLAUDE_PLUGIN_ROOT} becomes the plain path, so in a command it needs double
#      quotes: a user name or "Application Support" puts a space into that path.
#   2. Files in templates/ end up in the user's project, where nothing replaces
#      ${CLAUDE_PLUGIN_ROOT} and no shell has it.
#   3. A subagent is dispatched under its full name. Claude Code answers a short one
#      with "Agent type 'verification-runner' not found".
#
# Checked: skills/, agents/ and commands/ below the YAML frontmatter, and templates/.
# tests/platform/cases/ has the real sessions behind 1 and 3.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/../.." || exit 1

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

agents=""
for f in agents/*.md; do n=$(basename "$f" .md); agents="${agents:+$agents|}$n"; done

# problems <file>: print "<line>: <what is wrong>" for each line that breaks 1 or 3.
problems() {
    awk -v agents="$agents" '
        BEGIN {
            unquoted = "(bash|node|sh|source|\\.) +[$][{]CLAUDE_PLUGIN_ROOT[}]|`[$][{]CLAUDE_PLUGIN_ROOT[}][^` ]*[.](sh|mjs)[` ]"
            short = "(^|[^A-Za-z0-9_:/-])(" agents ")([^A-Za-z0-9_-]|$)"
        }
        { sub(/\r$/, "") }
        NR == 1 && /^---$/ { fm = 1; next }
        fm && /^---$/      { fm = 0; next }
        fm                 { next }
        $0 ~ unquoted      { print NR ": path without quotes: " $0 }
        (/[Dd]ispatch/ || /subagent_type:/) && $0 ~ short { print NR ": short subagent name: " $0 }
    ' "$1"
}

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
expect() { # $1 = label, $2 = expected number of problems, stdin = file content
    cat > "$T/f"
    local got; got=$(problems "$T/f" | grep -c .)
    if [ "$got" -eq "$2" ]; then ok "$1"; else bad "$1 (expected $2, got $got)"; fi
}
expect "catches a path without quotes" 4 <<'MD'
Run `bash ${CLAUDE_PLUGIN_ROOT}/scripts/a.sh`.
   node ${CLAUDE_PLUGIN_ROOT}/scripts/b.mjs --target .
`${CLAUDE_PLUGIN_ROOT}/scripts/a.sh` measures it again.
`${CLAUDE_PLUGIN_ROOT}/scripts/a.sh --all` measures everything.
MD
expect "accepts quotes, and a path that is not run" 0 <<'MD'
Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/a.sh"` and read `${CLAUDE_PLUGIN_ROOT}/skills/x/y.md`.
MD
expect "catches a short subagent name" 3 <<'MD'
1. **Dispatch `verification-runner`** with the Agent tool:
     subagent_type: coverage-analyst
Then dispatch the drift-analyst.
MD
expect "accepts the full name, and a mention that dispatches nothing" 0 <<'MD'
     subagent_type: harness-anchor:coverage-analyst
Dispatch `harness-anchor:verification-runner`.
The `drift-analyst` reports, see agents/drift-analyst.md.
MD
expect "ignores the frontmatter" 0 <<'MD'
---
description: Dispatches the coverage-analyst subagent.
---
MD

found=""; scanned=0
while IFS= read -r f; do
    scanned=$((scanned+1)); p=$(problems "$f")
    [ -z "$p" ] || found="${found}$(printf '%s\n' "$p" | sed "s|^|$f:|")
"
done < <(find skills agents commands -type f -name '*.md' | sort)
if [ "$scanned" -lt 15 ]; then bad "only $scanned files scanned — the list above is broken"; else ok "$scanned files scanned"; fi
if [ -z "$found" ]; then ok "every script call is quoted and every dispatch uses the full name"
else bad "not runnable as written:"; printf '%s' "$found" | cut -c1-190; fi

in_templates=$(grep -rn 'CLAUDE_PLUGIN_ROOT' templates || true)
if [ -z "$in_templates" ]; then ok "templates do not use the plugin's path"
else bad "templates use a variable that no project has:"; printf '%s\n' "$in_templates" | cut -c1-190; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
