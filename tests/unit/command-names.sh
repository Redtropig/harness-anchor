#!/usr/bin/env bash
# command-names.sh — Text the plugin ships names its own commands in full.
#
# Typed as they are, /verify and /status run Claude Code's own commands, and a
# non-interactive session (`claude -p`) recognises none of our short names: it
# passes them to the model as plain text. /harness-anchor:<name> works in every
# client, and harness-anchor:<name> is also what the model passes to the Skill
# tool. So whatever a person or the model reads has to use the full name.
#
# Checked: skills/, agents/, commands/ and templates/ below the YAML frontmatter,
# and every line of hooks/ and scripts/ that is not a comment.
# Left out on purpose:
#   - frontmatter descriptions: trigger text, not to be edited without evals
#     (CLAUDE.md, "If You Are an AI Agent Editing This Plugin" #2);
#   - code comments: they address maintainers;
#   - README.md and docs/commands.md: they use the short names and say so.
# docs/troubleshooting.md is checked too, because it tells people what to type.
# A line about Claude Code's version of a command is fine if it says
# "Claude Code's own".
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$PLUGIN_ROOT" || exit 1

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

# The names come from commands/, so a new command is covered without an edit here.
names=""
for f in commands/*.md; do
    n=$(basename "$f" .md)
    names="${names:+$names|}$n"
done

# bare_names <prose|code> <file>: print "<line>:<text>" for each short name used.
bare_names() {
    awk -v mode="$1" -v names="$names" '
        BEGIN { re = "(^|[^A-Za-z0-9_/.:-])/(" names ")([^A-Za-z0-9_-]|$)" }
        { sub(/\r$/, "") }
        mode == "prose" && NR == 1 && /^---$/ { fm = 1; next }
        fm && /^---$/                         { fm = 0; next }
        fm                                    { next }
        mode == "code" && /^[ \t]*(#|\/\/|\/?\*)/ { next }
        /Claude Code.s own/                   { next }
        $0 ~ re                               { print NR ":" $0 }
    ' "$2"
}

# ---- 1. the scanner itself: what it must catch, and what it must leave alone ----
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
expect() { # $1 label, $2 mode, $3 expected number of hits, stdin = file content
    cat > "$T/f"
    local got; got=$(bare_names "$2" "$T/f" | grep -c .)
    if [ "$got" -eq "$3" ]; then ok "$1"; else bad "$1 (expected $3 hit(s), got $got)"; fi
}
expect "catches a short name in prose" prose 1 <<'EOF'
Suggest the user run `/verify` now.
EOF
expect "catches one at the end of a line and in a list" prose 2 <<'EOF'
Afterwards, run /session-end
/anchor scaffolds the files.
EOF
expect "accepts the full name" prose 0 <<'EOF'
Suggest `/harness-anchor:verify`, then `/harness-anchor:session-end`.
EOF
expect "ignores paths and longer words" prose 0 <<'EOF'
See commands/verify.md, ./status, https://example.com/status and /status-page.
EOF
expect "ignores the frontmatter, not the body" prose 1 <<'EOF'
---
description: Use when /gc runs.
---
Run `/gc`.
EOF
expect "ignores comments in code, not strings" code 1 <<'EOF'
# /verify is described here
    // so is /status
 * and /gc
echo "run /anchor first"
EOF
expect "allows naming Claude Code's own command" prose 0 <<'EOF'
Claude Code's own `/verify` builds and runs the app.
EOF

# ---- 2. the shipped text ----
hits=""; scanned=0
scan() { # $1 mode, $2 file
    local out; out=$(bare_names "$1" "$2")
    scanned=$((scanned+1))
    [ -n "$out" ] || return 0
    hits="${hits}$(printf '%s\n' "$out" | sed "s|^|$2:|")
"
}
while IFS= read -r f; do scan prose "$f"; done < <(find skills agents commands -type f -name '*.md' | sort)
while IFS= read -r f; do scan prose "$f"; done < <(find templates -type f | sort)
scan prose docs/troubleshooting.md
while IFS= read -r f; do scan code "$f"; done < <(find hooks scripts -type f ! -name '*.json' | sort)

if [ "$scanned" -lt 60 ]; then bad "only $scanned files scanned — the file lists above are broken"; else ok "$scanned shipped files scanned"; fi
if [ -z "$hits" ]; then ok "every command is named in full"
else bad "short command names in shipped text:"; printf '%s' "$hits" | cut -c1-170; fi

echo ""
echo "command-names: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
