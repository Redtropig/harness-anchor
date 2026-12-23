#!/usr/bin/env bash
# Unit test for scripts/instructions-check.mjs: what AGENTS.md and CLAUDE.md tell an agent to
# use, and is not there. An agent follows such a line, fails, and seldom corrects the file.
# Most of what stands in backticks is no path, so half of this is about keeping quiet.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CHECK="$SCRIPT_DIR/../../scripts/instructions-check.mjs"
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
P="$T/shop"; mkdir -p "$P/src/pay" "$P/scripts" "$P/docs" "$P/web/deep"
git init -q -b main "$P"
echo x > "$P/src/pay/card.py"; echo x > "$P/scripts/build.sh"; echo x > "$P/scripts/old-lint.sh"; echo long enough to be recognised > "$P/docs/setup.md"
printf 'node_modules/\ndist/\n' > "$P/.gitignore"; echo '{ "features": [] }' > "$P/feature_list.json"; echo x > "$P/docs/a page.md"
printf '{ "scripts": { "test": "x", "build:web": "x" } }\n' > "$P/package.json"
printf 'CC := cc\nall: build\n\nbuild test:\n\techo x\n' > "$P/Makefile"
git -C "$P" add -A; git -C "$P" commit -qm start
git -C "$P" rm -q scripts/old-lint.sh; git -C "$P" commit -qm "remove the lint script"; removed=$(git -C "$P" rev-parse --short HEAD)
git -C "$P" mv docs/setup.md docs/install.md; git -C "$P" commit -qm "rename a page"

says() { out=$(node "$CHECK" --target "${1:-$P}" 2>&1); rc=$?; }
manual() { printf '%s\n' "$@" > "$P/AGENTS.md"; says; }
has()  { if [[ "$out" == *"$2"* ]]; then ok "$1"; else bad "$1: no '$2' in: $out"; fi; }
quiet() { if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "quiet: $1"; else bad "should be quiet: $1 — $out"; fi; }

# ---- what is gone ----
manual '# Shop' '' 'Run `bash scripts/old-lint.sh src` first.'
has "a script that was removed, with file and line" "AGENTS.md:3 names scripts/old-lint.sh"; has "since when" "removed in $removed"
manual 'See `docs/setup.md`.';                     has "a page that was renamed, with its new name" "docs/install.md"
manual 'The rates are in `src/pay/rates.json`.';   has "a file that never was, in a folder that is there" "src/pay/rates.json"; has "and it says that" "never"
manual '- Test: `npm run lint`';                   has "a script that package.json lacks" 'package.json has no script "lint"'
manual '- Check: `make lint`';                     has "a target that the Makefile lacks" 'the Makefile has no target "lint"'
manual '@docs/style.md';                           has "an import that loads nothing" "docs/style.md"
manual '[the plan](docs/plan.md)';                 has "a link that leads nowhere" "docs/plan.md"
manual '```bash' 'npm run deploy   # to staging' '```'; has "a line of a code block" '"deploy"'
printf 'Use `scripts/old-lint.sh`.\n' > "$P/CLAUDE.md"; echo '# Shop' > "$P/AGENTS.md"; says; has "CLAUDE.md as well" "CLAUDE.md:1"; rm "$P/CLAUDE.md"

# ---- what is there, or no path at all ----
manual '- `bash scripts/build.sh`, `./scripts/build.sh --fast`, `src/pay/card.py:12`, `src/pay/`, `card.py`, `Makefile`, `docs/a page.md`, `"src/pay/card.py",`' '@docs/install.md' '[page](docs/install.md#step-2)'; quiet "what is there"
manual '- `npm test`, `npm run build:web`, `npm run build:web -- --watch`, `make build`, `make test`, `make`, `make CC=clang all`'; quiet "scripts and targets that are there"
manual '`origin/main`, `application/json`, `owner/repo`, `@types/node`, `/usr/local/bin/x.sh`, `~/.config/x.json`, `https://example.com/a.html`'; quiet "slashes that are no path of this project"
manual '`src/**/*.py`, `src/<name>.py`, `$HOME/x.sh`, `{a,b}/c.py`, `path/to/file.py`, `feature/x`, `a/b`, `1/2`, `and/or`'; quiet "patterns and placeholders"
manual '`dist/index.js`, `node_modules/.bin/eslint`, `.harness-anchor/tests.log`'; quiet "what a build makes"
manual '<!-- see `scripts/old-lint.sh` -->' 'fine' '<!--' '`scripts/old-lint.sh`' '-->'; quiet "comments, which are not loaded"
manual '`cd web && npm run dev`, `npm --prefix web run dev`, `make -C web dev`, `pnpm --filter web run dev`'; quiet "commands for another folder"
manual 'ask ann@example.com about @people and `user.name`, version `1.2.3`, `e.g.`, `Object.keys`, `foo.bar()`'; quiet "dots and ats"
printf 'include other.mk\nbuild:\n\techo x\n' > "$P/Makefile"; manual '`make lint`'; quiet "a Makefile that includes another"
printf '%%.o: %%.c\n\techo x\n' > "$P/Makefile"; manual '`make lint.o`'; quiet "or has rules for any name"
rm "$P/AGENTS.md"; says; quiet "no such file"

# ---- where it is asked ----
manual 'Run `scripts/old-lint.sh`.'; says "$P/web/deep"; has "from any folder of the project" "AGENTS.md:1"
mkdir "$T/plain"; echo 'Run `scripts/x.sh`.' > "$T/plain/AGENTS.md"; mkdir "$T/plain/scripts"; says "$T/plain"; has "without git there is no history, but still a missing file" "scripts/x.sh"
seq 1 60 | sed 's/.*/`src\/pay\/none&.py`/' > "$P/AGENTS.md"; says
if [ "$(grep -c names <<< "$out")" -le 20 ]; then ok "never more than 20 lines"; else bad "$(grep -c names <<< "$out") lines"; fi; has "and it says how many there are" "40 more"
node "$CHECK" --target "$T/no/such/place" >/dev/null 2>&1; rc=$?; if [ "$rc" -eq 2 ]; then ok "a folder that is not there: exit 2"; else bad "a folder that is not there: exit $rc"; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
