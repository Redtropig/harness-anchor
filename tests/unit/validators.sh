#!/usr/bin/env bash
# Unit test for scripts/validate-anchor.sh and scripts/validate-manifests.sh: do they fail when
# the thing they guard is broken? Each case breaks one thing in a copy of the repository.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) echo "SKIP: takes minutes here, and texts are the same on every system"; exit 0 ;; esac

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/repo"; (cd "$ROOT" && git ls-files -z | while IFS= read -r -d '' f; do [ ! -e "$f" ] || printf '%s\0' "$f"; done | xargs -0 tar cf - ) | tar xf - -C "$T/repo"
git -C "$T/repo" init -q; git -C "$T/repo" add -A; git -C "$T/repo" -c user.name=t -c user.email=t@e commit -qm copy

n=0
# breaks <validator> <what is broken> <command, run in the copy>. Each in a copy of its own, side by side.
breaks() {
    n=$((n+1)); local dir="$T/$n"
    {
        cp -R "$T/repo" "$dir"
        if ! (cd "$dir" && eval "$3") || [ -z "$(git -C "$dir" status --porcelain)" ]; then echo "bad the case itself changes nothing: $2"
        elif bash "$dir/scripts/validate-$1.sh" > "$dir.out" 2>&1; then echo "bad $1 passes: $2"
        else echo "ok $1 fails: $2"; fi > "$dir.result"
        rm -rf "$dir"
    } &
}
put() { sed -i.bak "$2" "$1" && rm "$1.bak"; }

for v in anchor manifests; do
    if out=$(bash "$T/repo/scripts/validate-$v.sh" 2>&1); then ok "$v passes as it is"; else bad "$v: $(grep FAIL <<< "$out" | head -3)"; fi
done
P=.claude-plugin/plugin.json; M=.claude-plugin/marketplace.json
breaks manifests "a version that is none, in both files"   "put $P 's/\"version\": \".*\"/\"version\": \"v0.20\"/'; put $M 's/\"version\": \".*\"/\"version\": \"v0.20\"/'"
breaks manifests "a name with capitals"                    "put $P 's/\"name\": \"harness-anchor\"/\"name\": \"Harness_Anchor\"/'"
breaks manifests "a marketplace without a name"            "put $M 's/\"harness-anchor-local\"/\"\"/'"
breaks manifests "a marketplace that offers another name"  "put $M 's/\"name\": \"harness-anchor\"/\"name\": \"harness-anchors\"/'"
breaks anchor "a subagent that can start others"           "put agents/verification-runner.md 's/^tools: .*/&, Agent/'"
breaks anchor "a subagent that can edit files"             "put agents/drift-analyst.md 's/^tools: .*/&, Write/'"
breaks anchor "a subagent without a list of tools"         "put agents/coverage-analyst.md '/^tools:/d'"
breaks anchor "a command that lets every shell command run" "put commands/verify.md 's/^description:.*/&\\
allowed-tools: Read, Bash/'"
breaks anchor "one that lets a script run with anything after it" "put commands/status.md 's/report.sh\")\$/report.sh\" *)/'"
breaks anchor "a launcher that cannot be started"          "chmod a-x hooks/run-hook.cmd; git update-index --chmod=-x hooks/run-hook.cmd"
breaks anchor "a skill that names a script that is not there" "put skills/cpp-static-analysis/SKILL.md 's/cpp-tool-discovery/cpp-tools/'"
wait
for i in $(seq 1 "$n"); do read -r verdict what < "$T/$i.result"; "$verdict" "$what"; done

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
