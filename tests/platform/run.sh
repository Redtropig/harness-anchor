#!/usr/bin/env bash
# Runs the platform tests: real Claude Code sessions with a scripted model. See README.md here.
#
# Usage: run.sh [part-of-a-case-name]    for example: run.sh stop
# Exit:  0 all passed · 1 something failed · 2 nothing was checked
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export CLAUDE_BIN="${CLAUDE_BIN:-claude}"

if ! version=$("$CLAUDE_BIN" --version 2>/dev/null); then
    echo "platform tests: nothing was checked, '$CLAUDE_BIN' is not a working Claude Code. Install it or set CLAUDE_BIN." >&2
    exit 2
fi
if ! command -v node >/dev/null 2>&1; then
    echo "platform tests: nothing was checked, they need Node." >&2
    exit 2
fi

shopt -s nullglob
cases=("$HERE"/cases/*"${1:-}"*.test.mjs)
if [ "${#cases[@]}" -eq 0 ]; then
    echo "platform tests: nothing was checked, no case has '$1' in its file name." >&2
    exit 2
fi

echo "Claude Code $version"
node --test "${cases[@]}"
