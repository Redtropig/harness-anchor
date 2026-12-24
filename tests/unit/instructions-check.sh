#!/usr/bin/env bash
# Unit test for scripts/instructions-check.mjs: what AGENTS.md and CLAUDE.md tell an agent to
# use, and is not there any more. An agent follows such a line, fails, and seldom corrects the
# file. Most of what stands in backticks is no path, so half of this is about keeping quiet.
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
printf 'node_modules/\ndist/\n' > "$P/.gitignore"; echo '{ "features": [] }' > "$P/feature_list.json"; echo x > "$P/docs/a page.md"; echo x > "$P/docs/b page.md"
printf '{ "scripts": { "test": "x", "build:web": "x" } }\n' > "$P/package.json"
printf 'CC := cc\nall: build\n\nbuild test:\n\techo x\n' > "$P/Makefile"
git -C "$P" add -A; git -C "$P" commit -qm start
git -C "$P" rm -q scripts/old-lint.sh; git -C "$P" commit -qm "remove the lint script"; removed=$(git -C "$P" rev-parse --short HEAD)
git -C "$P" mv docs/setup.md docs/install.md; git -C "$P" commit -qm "rename a page"
mkdir "$P/legacy"; for f in a b c; do echo "a page about $f, long enough to be recognised" > "$P/legacy/$f.md"; done; git -C "$P" add -A; git -C "$P" commit -qm legacy
git -C "$P" mv legacy archive; git -C "$P" commit -qm "rename a folder"
echo "a page that moves twice, long enough" > "$P/docs/one.md"; git -C "$P" add -A; git -C "$P" commit -qm one
git -C "$P" mv docs/one.md docs/two.md; git -C "$P" commit -qm two; git -C "$P" mv docs/two.md docs/three.md; git -C "$P" commit -qm three

says() { out=$(node "$CHECK" --target "${1:-$P}" 2>&1); rc=$?; }
manual() { printf '%s\n' "$@" > "$P/AGENTS.md"; says; }
is()   { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2', expected '$3'"; fi; }
hasnt() { if [[ "$out" == *"$2"* ]]; then bad "$1: '$2' is in: $out"; else ok "$1"; fi; }
has()  { if [[ "$out" == *"$2"* ]]; then ok "$1"; else bad "$1: no '$2' in: $out"; fi; }
quiet() { if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "quiet: $1"; else bad "should be quiet: $1 — $out"; fi; }

# ---- what is gone ----
manual '# Shop' '' 'Run `bash scripts/old-lint.sh src` first.'
has "a script that was removed, with file and line" "AGENTS.md:3 names scripts/old-lint.sh"; has "since when" "removed in $removed"
manual 'See `docs/setup.md`.';                     has "a page that was renamed, with its new name" "docs/install.md"
manual 'Old pages: `legacy/`';                     has "a folder that was renamed" "names legacy, renamed to archive"
mkdir "$P/oldpkg"; : > "$P/oldpkg/__init__.py"; for f in x y z; do echo "some code of $f that is only here" > "$P/oldpkg/$f.py"; done; git -C "$P" add -A; git -C "$P" commit -qm oldpkg
git -C "$P" mv oldpkg/x.py src/x.py; git -C "$P" rm -qr oldpkg; mkdir "$P/billing"; : > "$P/billing/__init__.py"; git -C "$P" add -A; git -C "$P" commit -qm "one file of it is left"
manual 'Old code: `oldpkg/`';                      has "a folder that was removed, but for one file" "names oldpkg, removed in"
mkdir "$P/apart"; for f in x y; do echo "a part of $f that is only here" > "$P/apart/$f.py"; done; git -C "$P" add -A; git -C "$P" commit -qm apart; git -C "$P" rm -q apart/x.py; git -C "$P" commit -qm "one less"
git -C "$P" mv apart/y.py src/y.py; git -C "$P" commit -qm "and the last one moved"; manual 'Parts: `apart/`'; has "or that went in several steps, the last file to a folder that was there" "names apart, removed in"
git -C "$P" rm -q "docs/a page.md"; git -C "$P" commit -qm "remove a page"
manual 'See `docs/a page.md`.';                    has "a name with a space in it" "names docs/a page.md, removed in"
manual '`cat "docs/a page.md" | head`, `open '"'docs/a page.md'"'`'; is "also as part of a command" "$(grep -c 'names docs/a page.md, removed in' <<< "$out")" 1
manual 'See `docs/one.md`.';                       has "a page that was renamed twice" "docs/one.md, renamed in"; hasnt "without a name that is gone as well" "docs/two.md"
manual '- Test: `npm run lint`';                   has "a script that package.json lacks" 'package.json has no script "lint"'
manual '- Check: `make lint`';                     has "a target that the Makefile lacks" 'the Makefile has no target "lint"'
manual '`npm run build:web && npm run typecheck`'; has "the second command of a line" 'no script "typecheck"'
manual '`npm run --silent lint -- --fix`';         has "a script behind an option" 'no script "lint"'
manual '`make build && make gone`';                has "a second target" 'no target "gone"'
manual '`make -j 4 build gone`';                   has "a target behind another one" 'no target "gone"'
manual '@docs/style.md' '@golden-rules.md';        has "an import that loads nothing" "AGENTS.md:1 imports docs/style.md, which is not there"; has "also without a folder" "AGENTS.md:2 imports golden-rules.md"
manual '[the plan](docs/gone.md "The plan")';      has "a link with a title" "links to docs/gone.md"
manual '[the plan](PLAN.md#next) and [a page](docs/setup.md)'; has "a link that leads nowhere" "links to PLAN.md, which is not there"; has "or led somewhere once" "links to docs/setup.md, renamed to docs/install.md"
manual '```bash' 'npm run deploy   # to staging' '```'; has "a line of a code block" '"deploy"'
printf 'Use `scripts/old-lint.sh`.\n' > "$P/CLAUDE.md"; echo '# Shop' > "$P/AGENTS.md"; says; has "CLAUDE.md as well" "CLAUDE.md:1"; rm "$P/CLAUDE.md"

# ---- what is there, or no path at all ----
manual '- `bash scripts/build.sh`, `./scripts/build.sh --fast`, `src/pay/card.py:12`, `src/pay/`, `card.py`, `Makefile`, `docs/b page.md`, `"src/pay/card.py",`' '@docs/install.md' '[page](docs/install.md#step-2)'; quiet "what is there"
manual '- `npm test`, `npm run build:web`, `npm run build:web -- --watch`, `make build`, `make test`, `make`, `make CC=clang all`'; quiet "scripts and targets that are there"
manual '`origin/main`, `application/json`, `owner/repo`, `@types/node`, `/usr/local/bin/x.sh`, `~/.config/x.json`, `https://example.com/a.html`'; quiet "slashes that are no path of this project"
manual '`src/**/*.py`, `src/<name>.py`, `$HOME/x.sh`, `{a,b}/c.py`, `path/to/file.py`, `feature/x`, `a/b`, `1/2`, `and/or`'; quiet "patterns and placeholders"
manual '`go test ./internal/...`, `pytest tests/...`, `git diff origin/main...HEAD`, `src/pay/rates.json`, `docs/NNNN-title.md`, `docs/short-name`, `vercel/next.js`, `docs/install.md/part`'; quiet "examples, and files that this project never had"
manual '`pay/card.py`, `#include "pay/card.h"`' '```ts' "import Button from '../components/Button'" "import { api } from '../src/api.ts'" '```'; quiet "paths below a folder for source, and those of code"
manual '`dist/index.js`, `node_modules/.bin/eslint`, `.harness-anchor/tests.log`'; quiet "what a build makes"
manual '<!-- see `scripts/old-lint.sh` -->' 'fine' '<!--' '`scripts/old-lint.sh`' '-->'; quiet "comments, which are not loaded"
manual '`npm run test:*`, `npm run test:<kind>`, `npm run $TASK`, `make $(BIN)`, `make <target>`'; quiet "scripts and targets with a gap in them"
manual '`pnpm run eslint .`, `yarn run tsc`, `bun run src/x.ts`, `yarn run gone`'; quiet "programs that other package managers find by themselves"
mkdir -p "$P/node_modules/.bin"; echo x > "$P/node_modules/.bin/eslint"; says; has "unless the programs are there to look at" 'no script "tsc"'; hasnt "and this one is" '"eslint"'; rm -r "$P/node_modules"
manual '```bash' 'cd web' 'npm run dev' 'make dev' '```'; quiet "commands after a cd, until the end of the block"
manual '```bash' 'cd web' '```' '`npm run dev`'; has "and not any longer" 'no script "dev"'
echo '{ "scripts": { "storybook": "x" } }' > "$P/web/package.json"; git -C "$P" add web/package.json; manual 'In `web/`: `npm run storybook`'; quiet "a script that another package has"; git -C "$P" rm -qf --cached web/package.json; rm "$P/web/package.json"
mkdir "$P/firmware"; printf 'flash:\n\techo x\n' > "$P/firmware/Makefile"; git -C "$P" add firmware; manual 'In `firmware/`: `make flash`'; quiet "a target that another Makefile has"; git -C "$P" rm -qrf --cached firmware; rm -r "$P/firmware"
printf 'html:\n\techo x\n%%%%: Makefile\n\techo x\n' > "$P/docs/Makefile"; git -C "$P" add docs; manual '`make lint`'; has "a Makefile somewhere else that takes any name is no reason to keep quiet" 'no target "lint"'
manual 'In `docs/`: `make lint`'; quiet "unless the line names its folder"; git -C "$P" rm -qf docs/Makefile
manual '```' 'make sure that all tests pass' '```'; quiet "a sentence in a block"
mkdir -p "$P/web/legacy"; echo x > "$P/web/legacy/a.txt"; git -C "$P" add web/legacy; manual 'Old pages go to `legacy/`.'; quiet "a folder that is somewhere else now, under the same name"; git -C "$P" rm -qrf --cached web/legacy; rm -r "$P/web/legacy"
manual '`make -f build.mk release`, `make -j4 build`, `make -j 4 build`'; quiet "options of make"
manual '`cd web && npm run dev`, `npm --prefix web run dev`, `make -C web dev`, `pnpm --filter web run dev`'; quiet "commands for another folder"
manual 'ask ann@example.com about @people and `user.name`, version `1.2.3`, `e.g.`, `Object.keys`, `foo.bar()`'; quiet "dots and ats"
printf 'include other.mk\nbuild:\n\techo x\n' > "$P/Makefile"; manual '`make lint`'; quiet "a Makefile that includes another"
printf '%%.o: %%.c\n\techo x\n' > "$P/Makefile"; manual '`make lint.o`'; quiet "or has rules for any name"
printf 'BIN = shop\n$(BIN): x.c\n\techo x\n' > "$P/Makefile"; manual '`make shop`'; quiet "or names a target with a variable"
rm "$P/AGENTS.md"; says; quiet "no such file"

mkdir -p "$P/test/fixtures"; echo '{ "scripts": "none" }' > "$P/test/fixtures/package.json"; git -C "$P" add test; manual '`npm run lint`'; has "a broken package.json somewhere is no obstacle" 'no script "lint"'; git -C "$P" rm -qrf test; rm -f "$P/AGENTS.md"

# ---- what this session has removed, and nobody has committed yet ----
echo x > "$P/scripts/lint.sh"; mkdir "$P/old"; echo x > "$P/old/a.py"; echo "a page that is about to move, long enough" > "$P/docs/four.md"; git -C "$P" add -A; git -C "$P" commit -qm "before it"
manual 'Run `scripts/lint.sh`. See `docs/four.md`, `old/`, [it](scripts/lint.sh).'; quiet "as long as it is there"
rm -r "$P/scripts/lint.sh" "$P/old"; mv "$P/docs/four.md" "$P/docs/five.md"; says
has   "a file that is gone and still in git's index" "AGENTS.md:1 names scripts/lint.sh, removed, not committed yet"; has "a folder" "names old, removed, not committed yet"; has "a link" "links to scripts/lint.sh, removed, not committed yet"
git -C "$P" add -A; says
has   "the same once it is staged" "AGENTS.md:1 names scripts/lint.sh, removed, not committed yet"; has "and git can tell the new name of a page" "names docs/four.md, renamed to docs/five.md, not committed yet"
git -C "$P" commit -qm "after it"; says; has "and once it is committed" "names scripts/lint.sh, removed in $(git -C "$P" rev-parse --short HEAD)"; hasnt "it no longer says that it is not" "not committed yet"
rm "$P/AGENTS.md"

# ---- what git ignores is made by a build, and is not there for a reason ----
echo x > "$P/scripts/made.txt"; git -C "$P" add -A; git -C "$P" commit -qm "a file that was tracked once"; git -C "$P" rm -q scripts/made.txt; echo 'scripts/made.txt' >> "$P/.gitignore"; git -C "$P" add -A; git -C "$P" commit -qm "it is made now"
manual 'The build writes `scripts/made.txt`.'; quiet "a file that git ignores now"
rm "$P/AGENTS.md"

# ---- where it is asked ----
manual 'Run `scripts/old-lint.sh`.'; says "$P/web/deep"; has "from any folder of the project" "AGENTS.md:1"
echo old > "$P/web/old.md"; git -C "$P" add -A; git -C "$P" commit -qm old; git -C "$P" mv web/old.md web/new.md; git -C "$P" commit -qm new
echo '{ "features": [] }' > "$P/web/feature_list.json"; echo 'See `old.md`, `../scripts/old-lint.sh`.' > "$P/web/AGENTS.md"; says "$P/web"
has   "in a project below the top of its repository" "names old.md, renamed to new.md"; rm "$P/web/feature_list.json" "$P/web/AGENTS.md"
git clone -q --depth 1 "file://$P" "$T/shallow"; echo 'See `docs/setup.md`.' > "$T/shallow/AGENTS.md"; says "$T/shallow"; hasnt "a clone without the history, where nobody can tell" "docs/setup.md"; has "and it says so" "history"
echo 'See `docs/install.md`.' > "$T/shallow/AGENTS.md"; says "$T/shallow"; quiet "but not if everything is there"
git clone -q "$P" "$T/sparse"
if git -C "$T/sparse" sparse-checkout set scripts 2>/dev/null && [ ! -e "$T/sparse/docs" ]; then echo 'See `docs/install.md`.' > "$T/sparse/AGENTS.md"; says "$T/sparse"; quiet "a file that is not checked out here"
else echo "  SKIP a file that is not checked out here: this git has no sparse checkout"; fi
mkdir "$T/plain"; printf 'Run `scripts/x.sh`.\n\n[setup](SETUP.md)\n' > "$T/plain/AGENTS.md"; mkdir "$T/plain/scripts"; says "$T/plain"; has "without git there is no history, but still a link" "SETUP.md"; hasnt "and nothing else" "x.sh"; has "and it says why" "history"
seq 1 60 | sed 's/.*/[page](docs\/none&.md)/' > "$P/AGENTS.md"; says
if [ "$(grep -c 'links to' <<< "$out")" -le 20 ]; then ok "never more than 20 lines"; else bad "$(grep -c 'links to' <<< "$out") lines"; fi; has "and it says how many there are" "40 more"
node "$CHECK" --target "$T/no/such/place" >/dev/null 2>&1; rc=$?; if [ "$rc" -eq 2 ]; then ok "a folder that is not there: exit 2"; else bad "a folder that is not there: exit $rc"; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
