#!/usr/bin/env bash
# Unit test for scripts/scaffold.sh — fresh write + substitution, rerun
# conflict inertness (byte-identical), --overwrite allowlist, --render,
# --cpp drops (incl. dotfiles), refusal exit codes, not-git fact, a repo with
# no commits yet, failed renders (visible, target untouched) and failed writes
# (visible), the .gitignore rule for .harness-anchor/ (created, offered, appended,
# never replaced), and the CLAUDE.md import that lets Claude Code read AGENTS.md.
# Cases share fixtures where they can: every scaffold run is dozens of processes,
# and the Windows CI leg pays several times over for each.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SC="$PLUGIN_ROOT/scripts/scaffold.sh"

PASS=0; FAIL=0
expect_contains() {
  case "$3" in
    *"$2"*) echo "  OK   $1"; PASS=$((PASS+1));;
    *)      echo "  FAIL $1 → missing '$2'"; echo "---"; printf '%s\n' "$3" | head -25; echo "---"; FAIL=$((FAIL+1));;
  esac
}
expect_true() { if eval "$2"; then echo "  OK   $1"; PASS=$((PASS+1)); else echo "  FAIL $1"; FAIL=$((FAIL+1)); fi; }
expect_eq() { # <label> <a> <b>
  if [ "$2" = "$3" ]; then echo "  OK   $1"; PASS=$((PASS+1)); else echo "  FAIL $1 → values differ"; FAIL=$((FAIL+1)); fi
}

ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
GENERIC_TARGETS="AGENTS.md golden-rules.md feature_list.json feature_list.schema.json init.sh progress.md session-handoff.md"
line_of() { printf '%s\n' "$1" | grep "^$2"; } # one line of a report, by its label
# Neither helper lets a developer's global ignore file decide these cases.
mkrepo() { mkdir -p "$1"; git -C "$1" init -q; git -C "$1" config core.excludesFile "$ROOT/no-global-ignores"; } # no commits
mkgit() { mkdir -p "$1"; ( cd "$1" || exit 1; git init -q; git config user.email t@e.com; git config user.name t; git config core.excludesFile "$ROOT/no-global-ignores"; echo seed > seed.txt; git add -A; git commit -qm init; ); }

# ---- 1. fresh generic scaffold ----
mkgit "$ROOT/fresh-proj"
out=$(bash "$SC" --target "$ROOT/fresh-proj")
expect_contains "report header"   "## Scaffold report" "$out"
expect_contains "git yes"         "git repo: yes" "$out"
expect_contains "written lists AGENTS" "AGENTS.md" "$out"
for f in $GENERIC_TARGETS; do
  expect_true "wrote $f" "[ -s '$ROOT/fresh-proj/$f' ]"
done
expect_true "init.sh executable"  "[ -x '$ROOT/fresh-proj/init.sh' ]"
# New files follow the umask. Moving a mktemp file into place would leave them 0600.
: > "$ROOT/umask-ref"
expect_eq "state files follow the umask" "$(ls -l "$ROOT/umask-ref" | cut -c1-10)" "$(ls -l "$ROOT/fresh-proj/AGENTS.md" | cut -c1-10)"
# There was no .gitignore, so one is created, and git sees none of the runtime files.
expect_contains "gitignore: created" ".gitignore" "$(line_of "$out" written)"
mkdir "$ROOT/fresh-proj/.harness-anchor"; echo 1 > "$ROOT/fresh-proj/.harness-anchor/fail-s1.tsv"
expect_eq "gitignore: runtime files invisible" "" "$(git -C "$ROOT/fresh-proj" status --porcelain | grep -F .harness-anchor)"
expect_true "no name placeholder" "! grep -rq 'PROJECT_NAME_PLACEHOLDER' '$ROOT/fresh-proj/feature_list.json' '$ROOT/fresh-proj/golden-rules.md'"
expect_contains "name substituted" '"project": "fresh-proj"' "$(cat "$ROOT/fresh-proj/feature_list.json")"
expect_true "createdAt substituted" "! grep -q '2026-05-28T00:00:00Z' '$ROOT/fresh-proj/feature_list.json'"
# AGENTS.md is loaded into every session and every subagent, so it stays short.
expect_true "AGENTS.md: at most 40 lines"  "[ \"\$(wc -l < '$ROOT/fresh-proj/AGENTS.md')\" -le 40 ]"
# The index is for those who ask for it, and a page about context budgets helped nobody.
expect_true "nothing the project has to maintain for no reason" "[ ! -e '$ROOT/fresh-proj/PROJECT-TOC.md' ] && [ ! -e '$ROOT/fresh-proj/context-budget.md' ]"
expect_true "init.sh is content with a fresh scaffold" "(cd '$ROOT/fresh-proj' && bash init.sh >/dev/null)"
rm "$ROOT/fresh-proj/session-handoff.md"
expect_contains "init.sh names what is missing" "session-handoff.md" "$(cd "$ROOT/fresh-proj" && bash init.sh)"
expect_true "and fails then"               "! (cd '$ROOT/fresh-proj' && bash init.sh >/dev/null)"
bash "$SC" --target "$ROOT/fresh-proj" >/dev/null

# ---- 2. rerun → conflicts, byte-inert ----
sum_before=$(cd "$ROOT/fresh-proj" && cksum AGENTS.md init.sh progress.md)
out=$(bash "$SC" --target "$ROOT/fresh-proj")
sum_after=$(cd "$ROOT/fresh-proj" && cksum AGENTS.md init.sh progress.md)
expect_contains "kept-by-default"  "kept (skip-by-default): golden-rules.md, feature_list.json" "$out"
expect_contains "conflicts listed" "conflicts (need decision):" "$out"
expect_contains "AGENTS in conflicts" "AGENTS.md" "$out"
expect_eq "rerun byte-inert"       "$sum_before" "$sum_after"
expect_contains "written none"     "written: (none)" "$out"
expect_true "gitignore: not asked for again" "! grep -q gitignore <<< \"\$(line_of \"\$out\" conflicts)\""

# ---- 3. --overwrite allowlist only ----
echo custom > "$ROOT/fresh-proj/AGENTS.md"
sum_init=$(cksum < "$ROOT/fresh-proj/init.sh")
out=$(bash "$SC" --target "$ROOT/fresh-proj" --overwrite AGENTS.md)
expect_contains "overwrite written" "written: AGENTS.md" "$out"
expect_true "AGENTS re-templated"  "grep -q 'How work is tracked' '$ROOT/fresh-proj/AGENTS.md'"
expect_eq "init untouched"         "$sum_init" "$(cksum < "$ROOT/fresh-proj/init.sh")"

# ---- 4. --render matches on-disk fresh content ----
r=$(bash "$SC" --target "$ROOT/fresh-proj" --render golden-rules.md)
expect_eq "render = disk"          "$r" "$(cat "$ROOT/fresh-proj/golden-rules.md")"

# ---- 5. not-git target ----
mkdir -p "$ROOT/nogit"
out=$(bash "$SC" --target "$ROOT/nogit")
expect_contains "not-git fact"     "git repo: not-git" "$out"
expect_true "gitignore: none without git" "[ ! -e '$ROOT/nogit/.gitignore' ]"

# ---- 5b. git repo with no commits yet — the state `git init` leaves behind ----
mkrepo "$ROOT/unborn"
mkdir -p "$ROOT/unborn/.git/info"; echo '.harness-anchor/' >> "$ROOT/unborn/.git/info/exclude" # for the last check
bash "$SC" --target "$ROOT/unborn" > "$ROOT/unborn.out" 2> "$ROOT/unborn.err"; rc=$?
expect_true "unborn: exit 0"       "[ $rc -eq 0 ]"
expect_eq "unborn: stderr silent"  "" "$(cat "$ROOT/unborn.err")"
for f in $GENERIC_TARGETS; do
  expect_true "unborn: wrote $f"   "[ -s '$ROOT/unborn/$f' ]"
done
expect_true "gitignore: none if ignored elsewhere" "[ ! -e '$ROOT/unborn/.gitignore' ]"

# ---- 5c. a failed render is reported and leaves the target exactly as it was ----
# sed is the renderer; a stub that fails stands in for any reason it might.
P="$ROOT/renderfail"; mkrepo "$P"
STUB="$ROOT/stub"; mkdir -p "$STUB"; printf '#!/bin/sh\nexit 1\n' > "$STUB/sed"; chmod +x "$STUB/sed"
out=$(PATH="$STUB:$PATH" bash "$SC" --target "$P" 2>/dev/null); rc=$?
expect_true "failed render: exit 1"        "[ $rc -eq 1 ]"
expect_contains "failed render: listed"    "failed (not written): AGENTS.md, golden-rules.md, feature_list.json, init.sh" "$out"
expect_true "failed render: no file left"  "[ ! -e '$P/AGENTS.md' ]"
# The schema and .gitignore do not go through sed, so only they are honestly written.
expect_eq "failed render: written is only what was" "written: feature_list.schema.json, .gitignore" "$(line_of "$out" written)"
PATH="$STUB:$PATH" bash "$SC" --target "$P" --render AGENTS.md >/dev/null 2>&1; rc=$?
expect_true "failed --render: exit 1"      "[ $rc -eq 1 ]"

# --overwrite must not cost the user the old file. Three ways to fail: loudly, with
# exit 0 and no output, and with the template missing from the installed plugin.
echo hand-written > "$P/AGENTS.md"
mkdir -p "$ROOT/bare-plugin/scripts/lib" "$ROOT/bare-plugin/templates"; cp "$SC" "$ROOT/bare-plugin/scripts/"; cp "$PLUGIN_ROOT/scripts/lib/portable.sh" "$ROOT/bare-plugin/scripts/lib/"
for how in loud silent missing; do
  bin="$SC"; path="$PATH"
  case "$how" in
    loud)    path="$STUB:$PATH" ;;
    silent)  path="$STUB:$PATH"; printf '#!/bin/sh\nexit 0\n' > "$STUB/sed" ;;
    missing) bin="$ROOT/bare-plugin/scripts/scaffold.sh" ;;
  esac
  out=$(PATH="$path" bash "$bin" --target "$P" --overwrite AGENTS.md 2>/dev/null); rc=$?
  expect_true "failed overwrite ($how): exit 1" "[ $rc -eq 1 ]"
  expect_eq "failed overwrite ($how): reported" "failed (not written): AGENTS.md" "$(line_of "$out" failed)"
  expect_eq "failed overwrite ($how): old content survives" "hand-written" "$(cat "$P/AGENTS.md")"
done

# ---- 5d. an existing .gitignore: added to with consent, never replaced ----
# Its last line has no newline, which a plain append would merge with the new rule.
P="$ROOT/ign"; mkrepo "$P"; printf '*.log\nnode_modules' > "$P/.gitignore"; cp "$P/.gitignore" "$ROOT/ign-before"
out=$(bash "$SC" --target "$P")
expect_contains "gitignore: offered"        ".gitignore" "$(line_of "$out" conflicts)"
bash "$SC" --target "$P" --render .gitignore > "$ROOT/ign-render"
expect_true "gitignore: untouched so far"   "cmp -s '$ROOT/ign-before' '$P/.gitignore'"

# The approval is for adding a line, so not even a failed write may cost one. The
# stub reads .gitignore normally and fails on the final copy, as a full disk does.
FULL="$ROOT/full"; mkdir -p "$FULL"
printf '#!/bin/sh\ncase "$1" in */.gitignore) exec /bin/cat "$1" ;; esac\nexit 1\n' > "$FULL/cat"; chmod +x "$FULL/cat"
PATH="$FULL:$PATH" bash "$SC" --target "$P" --overwrite .gitignore >/dev/null 2>&1; rc=$?
expect_true "gitignore: failed write, exit 1" "[ $rc -eq 1 ]"
expect_true "gitignore: failed write costs no line" "cmp -s '$ROOT/ign-before' '$P/.gitignore'"

out=$(bash "$SC" --target "$P" --overwrite .gitignore)
expect_eq "gitignore: written on approval"  "written: .gitignore" "$(line_of "$out" written)"
expect_true "gitignore: as --render showed" "cmp -s '$ROOT/ign-render' '$P/.gitignore'"
# Ask git, not the file: a rule glued to its neighbour is present but does nothing.
expect_true "gitignore: rule works"         "git -C '$P' check-ignore -q .harness-anchor/fail.tsv"
expect_true "gitignore: old rules survive"  "git -C '$P' check-ignore -q node_modules/x && git -C '$P' check-ignore -q a.log"

# Logs tracked before the rule existed do not make /anchor ask again: git reports a
# tracked file as not ignored, whatever the rules say.
mkdir "$P/.harness-anchor"; echo 1 > "$P/.harness-anchor/stop-s1"; git -C "$P" add -f .harness-anchor
expect_true "gitignore: tracked logs, not asked again" "! grep -q '^conflicts.*gitignore' <<< \"\$(bash '$SC' --target '$P')\""

# An allow-list can ignore some of the plugin's files and re-include others, so one
# made-up name says nothing about the rest.
P="$ROOT/ign-allow"; mkrepo "$P"; printf '*\n!*/\n!.gitignore\n!*.md\n!*.json\n' > "$P/.gitignore"
bash "$SC" --target "$P" --overwrite .gitignore >/dev/null
mkdir "$P/.harness-anchor"; echo 1 > "$P/.harness-anchor/drift-1.md"; echo 1 > "$P/.harness-anchor/fail-s1.tsv"
expect_eq "gitignore: covers all runtime files" "" "$(git -C "$P" add -A -n | grep -F .harness-anchor)"

# Git does not read a symlinked .gitignore. A rule there would do nothing, and
# writing it would change a file outside the project. (Git Bash may copy instead.)
P="$ROOT/ign-link"; mkrepo "$P"; echo '*.tmp' > "$ROOT/shared-ignore"
if ln -s ../shared-ignore "$P/.gitignore" 2>/dev/null && [ -L "$P/.gitignore" ]; then
  out=$(bash "$SC" --target "$P" --overwrite .gitignore 2>/dev/null)
  expect_contains "gitignore: symlink, says why" "note: git does not ignore .harness-anchor/" "$out"
  expect_eq "gitignore: symlink target untouched" "*.tmp" "$(cat "$ROOT/shared-ignore")"
else
  echo "  SKIP gitignore symlink (no symlinks on this filesystem)"
fi

# ---- 5e. CLAUDE.md: Claude Code reads it INSTEAD of AGENTS.md, unless it imports that ----
# None of the projects so far has one, so nothing may have been made up for them.
expect_true "claude.md: none without need" "[ ! -e '$ROOT/fresh-proj/CLAUDE.md' ] && [ ! -e '$ROOT/unborn/CLAUDE.md' ]"
P="$ROOT/cl"; mkrepo "$P"; printf '# House rules\n\nSee `@AGENTS.md`.' > "$P/CLAUDE.md"   # in backticks it is no import
out=$(bash "$SC" --target "$P")
expect_contains "claude.md: offered" "CLAUDE.md (would add the line @AGENTS.md)" "$(line_of "$out" conflicts)"
expect_eq "claude.md: untouched so far" "$(printf '# House rules\n\nSee `@AGENTS.md`.')" "$(cat "$P/CLAUDE.md")"
bash "$SC" --target "$P" --render CLAUDE.md > "$ROOT/cl-render"
expect_eq "claude.md: written on approval" "written: CLAUDE.md" "$(line_of "$(bash "$SC" --target "$P" --overwrite CLAUDE.md)" written)"
expect_eq "claude.md: the line is added, the rest stays" "$(printf '# House rules\n\nSee `@AGENTS.md`.\n\n@AGENTS.md')" "$(cat "$P/CLAUDE.md")"
expect_true "claude.md: as --render showed" "cmp -s '$ROOT/cl-render' '$P/CLAUDE.md'"
expect_true "claude.md: not offered again" "! grep -q '^conflicts.*CLAUDE' <<< \"\$(bash '$SC' --target '$P')\""

# A file that hides AGENTS.md from somewhere else is not ours to edit: the import then
# goes into a CLAUDE.md of its own, next to AGENTS.md.
P="$ROOT/cl-dir"; mkrepo "$P"; mkdir "$P/.claude"; echo '# Team' > "$P/.claude/CLAUDE.md"
out=$(bash "$SC" --target "$P")
expect_contains "claude.md: created next to AGENTS.md" "CLAUDE.md" "$(line_of "$out" written)"
expect_eq "claude.md: with the import only" "@AGENTS.md" "$(cat "$P/CLAUDE.md")"
expect_contains "claude.md: says which file made it necessary" "note: Claude Code reads $(cd "$P" && pwd)/.claude/CLAUDE.md instead of AGENTS.md" "$out"
P="$ROOT/cl-imp"; mkrepo "$P"; mkdir "$P/.claude"; echo '@../AGENTS.md' > "$P/.claude/CLAUDE.md"
bash "$SC" --target "$P" >/dev/null; expect_true "claude.md: not needed if that file has the import" "[ ! -e '$P/CLAUDE.md' ]"
mkdir -p "$ROOT/up/inner"; echo '# Everything below' > "$ROOT/up/CLAUDE.md"
bash "$SC" --target "$ROOT/up/inner" >/dev/null; expect_eq "claude.md: a file in a directory above counts" "@AGENTS.md" "$(cat "$ROOT/up/inner/CLAUDE.md")"
# An import is relative to the file it stands in, so the same line can mean another file.
needs_own() { # $1 = label, $2 = file with the import, $3 = the import, $4 = project
  mkdir -p "$(dirname "$ROOT/$2")" "$ROOT/$4"; echo "$3" > "$ROOT/$2"; bash "$SC" --target "$ROOT/$4" >/dev/null
  expect_eq "claude.md: $1" "@AGENTS.md" "$(cat "$ROOT/$4/CLAUDE.md" 2>/dev/null)"
}
needs_own "the root of a monorepo imports its own manual" "mono1/CLAUDE.md" "@AGENTS.md" "mono1/packages/web"
needs_own ".claude/CLAUDE.md means a file next to itself"  "mono2/.claude/CLAUDE.md" "@AGENTS.md" "mono2"
needs_own "in a code block it is only shown"               "mono3/.claude/CLAUDE.md" "$(printf '```\n@../AGENTS.md\n```')" "mono3"
needs_own "in a comment it does not count"                 "mono5/.claude/CLAUDE.md" "$(printf '<!-- @../AGENTS.md -->\n<!--\n@../AGENTS.md\n-->')" "mono5"
mkdir -p "$ROOT/mono4/web"; echo "See @web/AGENTS.md for the web part" > "$ROOT/mono4/CLAUDE.md"; bash "$SC" --target "$ROOT/mono4/web" >/dev/null
expect_true "claude.md: not needed if the one above imports this manual" "[ ! -e '$ROOT/mono4/web/CLAUDE.md' ]"
mkdir -p "$ROOT/home/.claude" "$ROOT/home/work"; echo '# Mine, everywhere' > "$ROOT/home/.claude/CLAUDE.md"
HOME="$ROOT/home" bash "$SC" --target "$ROOT/home/work" >/dev/null; expect_true "claude.md: the personal one in ~/.claude does not" "[ ! -e '$ROOT/home/work/CLAUDE.md' ]"

P="$ROOT/cl-link"; mkrepo "$P"; echo '# Shared' > "$ROOT/shared-claude.md"
if ln -s AGENTS.md "$P/CLAUDE.md" 2>/dev/null && [ -L "$P/CLAUDE.md" ]; then
  out=$(bash "$SC" --target "$P")
  expect_true "claude.md: a link to AGENTS.md is fine" "! grep -q CLAUDE.md <<< \"\$out\""
  rm "$P/CLAUDE.md"; ln -s ../shared-claude.md "$P/CLAUDE.md"
  out=$(bash "$SC" --target "$P" --overwrite CLAUDE.md; bash "$SC" --target "$P")
  expect_eq "claude.md: a link to elsewhere is not written through" "# Shared" "$(cat "$ROOT/shared-claude.md")"
  expect_contains "claude.md: but the way out is shown" "put the line @../AGENTS.md into .claude/CLAUDE.md" "$out"
else
  echo "  SKIP claude.md links (no symlinks on this filesystem)"
fi

# The rules load through AGENTS.md. One that was there before does not import them.
expect_true "rules: imported by the template" "grep -qx '@golden-rules.md' '$ROOT/unborn/AGENTS.md'"
P="$ROOT/old-agents"; mkrepo "$P"; echo '# Ours' > "$P/AGENTS.md"
expect_contains "rules: an existing AGENTS.md is told how" "note: AGENTS.md does not import the rules" "$(bash "$SC" --target "$P")"

# ---- 6. --cpp: refusals then drops ----
mkgit "$ROOT/cppless"
( cd "$ROOT/cppless" && printf '{ "project": "x", "features": [] }\n' > feature_list.json )
bash "$SC" --target "$ROOT/cppless" --cpp >/dev/null 2>&1; rc=$?
expect_true "--cpp non-cpp exit 3" "[ $rc -eq 3 ]"

mkgit "$ROOT/cpp-proj"
( cd "$ROOT/cpp-proj" && printf 'cmake_minimum_required(VERSION 3.20)\nproject(x)\n' > CMakeLists.txt && printf 'int main(){}\n' > main.cpp && git add -A && git commit -qm cpp )
bash "$SC" --target "$ROOT/cpp-proj" --cpp >/dev/null 2>&1; rc=$?
expect_true "--cpp unanchored exit 4" "[ $rc -eq 4 ]"

printf '{ "project": "x", "features": [] }\n' > "$ROOT/cpp-proj/feature_list.json"
out=$(bash "$SC" --target "$ROOT/cpp-proj" --cpp)
expect_contains "cpp mode header"  "(cpp)" "$out"
for f in .clang-format .clang-tidy init.sh scripts/lint.sh scripts/sanitizer-build.sh; do
  expect_true "cpp wrote $f" "[ -s '$ROOT/cpp-proj/$f' ]"
done
expect_true "lint.sh executable"   "[ -x '$ROOT/cpp-proj/scripts/lint.sh' ]"
# rerun cpp → init.sh now a conflict, dotfiles conflicts too, nothing rewritten
sum_cf=$(cksum < "$ROOT/cpp-proj/.clang-format")
out=$(bash "$SC" --target "$ROOT/cpp-proj" --cpp)
expect_contains "cpp rerun conflicts" "conflicts (need decision):" "$out"
expect_eq "cpp rerun inert"        "$sum_cf" "$(cksum < "$ROOT/cpp-proj/.clang-format")"
expect_true "gitignore: --cpp leaves it alone" "[ ! -e '$ROOT/cpp-proj/.gitignore' ]"
# The step that previews the formatting, in a project where git tracks no such file yet:
# clang-format without a file reads what is typed, and waits.
step=$(printf '%s\n' "$out" | sed -nE 's/^  4\. Run `(.*)` to preview\.$/\1/p')
printf '#!/bin/sh\nfor a; do case "$a" in -*) ;; *) echo "looked at $a"; seen=1 ;; esac; done\n[ -n "$seen" ] || { read -r typed && echo "waits for input"; }\n' > "$STUB/clang-format"; chmod +x "$STUB/clang-format"
mkgit "$ROOT/nofiles"
expect_contains "the preview step is there" "clang-format" "$step"
expect_eq "with no file to look at, it does not wait" "" "$(cd "$ROOT/nofiles" && PATH="$STUB:$PATH" bash -c "$step" <<< typed 2>&1)"
mkdir "$ROOT/nofiles/a b"; echo 'int x;' > "$ROOT/nofiles/a b/x.cpp"; git -C "$ROOT/nofiles" add -A
expect_eq "a path with a space is one file" "looked at a b/x.cpp" "$(cd "$ROOT/nofiles" && PATH="$STUB:$PATH" bash -c "$step" <<< typed 2>&1)"
# A failed write is not "written" either: here scripts is a file, not a directory.
rm -rf "$ROOT/cpp-proj/scripts"; echo occupied > "$ROOT/cpp-proj/scripts"
out=$(bash "$SC" --target "$ROOT/cpp-proj" --cpp --overwrite .clang-tidy,scripts/lint.sh 2>/dev/null); rc=$?
expect_true "failed write: exit 1"  "[ $rc -eq 1 ]"
expect_eq "failed write: reported"  "failed (not written): scripts/lint.sh" "$(line_of "$out" failed)"
expect_eq "failed write: the rest is written" "written: .clang-tidy" "$(line_of "$out" written)"

echo ""; echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
