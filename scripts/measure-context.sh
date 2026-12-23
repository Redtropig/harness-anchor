#!/usr/bin/env bash
# measure-context.sh — What this plugin adds to every session, in characters, against the
# limits the project has set itself (CLAUDE.md, invariant #2).
#
# Every request of a session carries two things from us, used or not: the text of
# hooks/session-start, and a line per skill, command and subagent the model can choose.
# tests/platform/cases/always-on.test.mjs checks in a real session that this is all, and
# that it is counted right.
#
# Usage: measure-context.sh [--list]     --list prints every line that is counted
# Exit:  0 within the limits · 1 over one of them · 2 could not measure
set -uo pipefail

START=1800      # start-up text of an anchored project
UNUSED=200      # start-up text of a project that does not use the plugin
LISTED=3600     # skills, commands and subagents

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/scripts/lib/portable.sh"
PY=$(ha_python) || { echo "measure-context: needs Python" >&2; exit 2; }
T=$(mktemp -d); trap 'rm -rf "$T" "${PROJECT:-}"' EXIT

# Characters in the units Claude Code counts in, UTF-16. The text has the path of the plugin
# in it, which is counted as long as it usually is where a plugin is installed.
INSTALLED=/home/somebody/.claude/plugins/cache/harness-anchor-local/harness-anchor/0.20.0
length() { $PY -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8").replace("\r", "").replace(*sys.argv[1:]).encode("utf-16-le")) // 2)' "$ROOT" "$INSTALLED"; }

started_in() { # <project>: the text of the hook
    printf '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$1" bash "$ROOT/hooks/session-start" 2>/dev/null |
        ha_json_field hookSpecificOutput.additionalContext
}

listed() { # one line each, the way Claude Code writes them
    $PY - "$ROOT" <<'PY'
import glob, os, re, sys
os.chdir(sys.argv[1])
def field(text, name):
    found = re.search(rf"^{name}: *(.*)$", text.split("\n---", 1)[0], re.M)
    return found.group(1).strip() if found else ""
lines = []
for path in sorted(glob.glob("agents/*.md") + glob.glob("commands/*.md") + glob.glob("skills/*/SKILL.md")):
    path = path.replace(os.sep, "/")
    text = open(path, encoding="utf-8").read().replace("\r", "")
    if field(text, "disable-model-invocation") == "true":
        continue
    name = path.split("/")[1].removesuffix(".md")
    tools = f" (Tools: {field(text, 'tools')})" if path.startswith("agents/") else ""
    lines.append(f"- harness-anchor:{name}: {field(text, 'description')}{tools}\n")
sys.stdout.buffer.write("".join(lines).encode("utf-8"))
PY
}

failed=0
row() { # <what> <characters> <limit>
    local mark="ok  "
    [ "$2" -gt 0 ] || { echo "measure-context: nothing to measure for '$1'" >&2; exit 2; }
    [ "$2" -le "$3" ] || { mark="OVER"; failed=1; }
    printf '  %s %6d of %5d   %s\n' "$mark" "$2" "$3" "$1"
}

listed > "$T/listed"
if [ "${1:-}" = "--list" ]; then cat "$T/listed"; exit 0; fi
PROJECT=$(bash "$ROOT/tests/e2e-cpp-fixture/bootstrap.sh" 2>/dev/null)
mkdir "$T/unused"
started_in "$PROJECT" > "$T/anchored"
grep -q '^<harness-anchor-state>' "$T/anchored" || { echo "measure-context: tests/e2e-cpp-fixture/bootstrap.sh made no anchored project" >&2; exit 2; }
anchored=$(length < "$T/anchored"); unused=$(started_in "$T/unused" | length); lines=$(length < "$T/listed")

echo "What every session carries, in characters:"
row "start-up text, anchored project" "$anchored" "$START"
row "start-up text, any other project" "$unused" "$UNUSED"
row "$(grep -c . "$T/listed") skills, commands and subagents" "$lines" "$LISTED"
printf '       %6d            anchored project, all together\n' $((anchored + lines))
exit "$failed"
