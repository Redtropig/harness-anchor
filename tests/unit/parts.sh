#!/usr/bin/env bash
# parts.sh — What the text names exists, and what exists has a reason that is written down.
#
#   1. Nothing that ships refers to a part of this plugin that is gone. An instruction that
#      names a skill which no longer exists sends the agent looking for it. What is gone is
#      read from git, so nobody has to keep a list: every skill, subagent, command, hook and
#      template that was once in the repository and is not there now. CHANGELOG.md may name
#      them. A hook goes by the name of its event as well.
#   2. Every harness-anchor:<name> exists.
#   3. Every part is in the table of docs/design.md that says what it makes up for
#      (CLAUDE.md, invariant #12).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/../.." || exit 1

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

shipped=(README.md CLAUDE.md docs .github skills agents commands hooks scripts templates
         tests/README.md tests/evals/README.md tests/platform/README.md)

# ---- 1. what is gone ----
# <kind>/<name>.md, skills/<name>/SKILL.md and hooks/<name>; a name that lives on as
# something else is not gone.
name_of() { sed -nE 's#^(agents|commands)/([a-z0-9-]+)\.md$#\2#p; s#^skills/([a-z0-9-]+)/SKILL\.md$#\1#p; s#^hooks/([a-z0-9-]+)$#\1#p'; }
if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" != "false" ]; then
    echo "  SKIP what is gone: this needs the whole history (git fetch --unshallow)"
else
    lost() { # <folder>...: files that git has seen there, and that are not there now
        comm -23 <(git log --no-renames --diff-filter=D --name-only --format= -- "$@" | sort -u) <(git ls-files -- "$@" | sort -u)
    }
    gone=$(comm -23 <(lost skills agents commands hooks | name_of | sort -u) <(git ls-files -- skills agents commands hooks | name_of | sort -u))
    # hooks/user-prompt-submit ran on UserPromptSubmit.
    gone="$gone
$(lost hooks | name_of | awk -F- '{ for (i = 1; i <= NF; i++) printf "%s%s", toupper(substr($i, 1, 1)), substr($i, 2); print "" }' |
        while IFS= read -r event; do grep -q "\"$event\"" hooks/hooks.json || echo "$event"; done)
$(lost templates | sed 's#.*/##')"
    gone=$(grep . <<< "$gone")
    if [ -n "$gone" ]; then ok "gone, says git: $(paste -sd ' ' - <<< "$gone")"; else bad "git knows of nothing that was removed, so this checks nothing"; fi
    hits=""
    for name in $gone; do
        hits="$hits$(grep -rnE "(^|[^A-Za-z0-9_-])${name//./\\.}([^A-Za-z0-9_-]|\$)" "${shipped[@]}" | cut -c1-170 | sed "s|^|       $name: |")
"
    done
    hits=$(grep . <<< "$hits")
    if [ -z "$hits" ]; then ok "nothing refers to them"; else bad "still referred to:"; printf '%s\n' "$hits"; fi
fi

# ---- 2. what is named in full exists ----
known=$(git ls-files --cached --others --exclude-standard -- skills agents commands | name_of | sort -u)
unknown=$(grep -rhoE 'harness-anchor:[a-z][a-z-]+' "${shipped[@]}" | sed 's/^harness-anchor://' | sort -u | comm -23 - <(echo "$known"))
if [ -z "$unknown" ]; then ok "every harness-anchor:<name> exists"; else bad "no such part: $(paste -sd ' ' - <<< "$unknown")"; fi

# ---- 3. what exists is accounted for ----
table=$(sed -n '/^## What each part makes up for/,/^## /p' docs/design.md | grep '^|')
unexplained=""
for name in $(git ls-files --cached --others --exclude-standard -- skills agents commands | name_of | sort -u); do
    grep -qE "\`/?$name\`" <<< "$table" || unexplained="$unexplained $name"
done
for hook in $(sed -nE 's#^    "([A-Za-z]+)": \[$#\1#p' hooks/hooks.json); do
    grep -q "\`$hook\`" <<< "$table" || unexplained="$unexplained $hook"
done
if [ -z "$unexplained" ]; then ok "every part says in docs/design.md what it makes up for"; else bad "not in the table of docs/design.md:$unexplained"; fi

echo ""
echo "parts: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
