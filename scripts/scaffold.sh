#!/usr/bin/env bash
# scaffold.sh — Deterministic template placement for /anchor (generic mode)
# and /cpp-init (--cpp mode).
#
# Safety property (the point of this script): the DEFAULT path has NO
# overwrite branch. An existing non-empty target is physically untouchable
# unless it is named in an explicit --overwrite allowlist — "never silently
# overwrite" enforced as interface shape, not prompt discipline.
# An existing file is "kept" if it is as the template or holds work: the ledger, the
# rules, the log, the handoff, a manual or an init.sh that somebody has written.
# Replacing those with an empty form is no offer. What is left is reported under
# "conflicts (need decision)" for the caller to resolve via AskUserQuestion → a
# follow-up --overwrite call: files that an older version of the plugin has written,
# and lines to add.
# .gitignore, CLAUDE.md and a manual that is not ours are only ever APPENDED to:
# --render prints the user's file with the addition, and --overwrite appends it.
# One file is replaced without a question: --cpp writes its init.sh over the one from
# /anchor, if that is still the template byte for byte.
# .gitignore is a target only while git does not ignore .harness-anchor/, and
# CLAUDE.md only where Claude Code would otherwise never read AGENTS.md.
#
# Usage:
#   scaffold.sh [--target <dir>] [--nested]          generic scaffold
#   scaffold.sh [--target <dir>] --cpp               C/C++ layer (needs anchor)
#   scaffold.sh [--target <dir>] [--cpp] --overwrite f1,f2   write ONLY these
#   scaffold.sh [--target <dir>] [--cpp] --render <target>   print rendered tpl
#
# Exit: 0 facts reported · 1 a target could not be rendered or written (listed
#       under "failed") · 2 usage error · 3 --cpp on non-C/C++ project ·
#       4 --cpp on un-anchored project (no feature_list.json) · 5 the folder belongs to a
#       project that is set up already, and --nested was not given.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TPL_DIR="$PLUGIN_ROOT/templates"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/lib/portable.sh" || exit 1

TARGET="."; CPP=0; NESTED=0; OVERWRITE=""; RENDER=""
while [ $# -gt 0 ]; do
    case "$1" in
        --target)
            shift
            [ $# -gt 0 ] && [ -d "${1:-}" ] || { echo "scaffold: --target requires an existing directory" >&2; exit 2; }
            TARGET="$1" ;;
        --cpp) CPP=1 ;;
        --nested) NESTED=1 ;;
        --overwrite)
            shift
            [ $# -gt 0 ] && [ -n "${1:-}" ] || { echo "scaffold: --overwrite requires a comma-separated file list" >&2; exit 2; }
            OVERWRITE="${1// /}" ;;   # "a, b" is what the report prints
        --render)
            shift
            [ $# -gt 0 ] && [ -n "${1:-}" ] || { echo "scaffold: --render requires a target filename" >&2; exit 2; }
            RENDER="$1" ;;
        *) echo "scaffold: unknown argument '$1'" >&2; exit 2 ;;
    esac
    shift
done
if [ -n "$OVERWRITE" ] && [ -n "$RENDER" ]; then
    echo "scaffold: --overwrite and --render are mutually exclusive" >&2; exit 2
fi

# ---- Which folder ----
# A session can start in any folder of a project. The C/C++ files go next to the build file,
# which need not be at the top. State files of its own for a folder of a project would hide
# those of the project from every session that starts there, so that takes a decision.
given=$(cd "$TARGET" && pwd)
project=$(ha_project_dir "$TARGET")
if [ "$CPP" -eq 1 ]; then
    TARGET=$(ha_build_dir "$given")
elif [ "$project" != "$given" ] && [ "$NESTED" -eq 0 ]; then
    echo "scaffold: this folder belongs to a project that is set up already: $project. To give it state files of its own, add --nested" >&2
    exit 5
fi

# ---- Substitution facts ----
PROJECT_NAME=$(basename "$(cd "$TARGET" && pwd)")
NAME_ESC=$(printf '%s' "$PROJECT_NAME" | ha_json_escape | sed 's/[&/\]/\\&/g')   # it goes into a JSON string
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
IS_GIT=0
if git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1; then
    IS_GIT=1
fi

# Does git ignore everything the plugin keeps in .harness-anchor/? Asked of git, as
# the rule may live in a parent directory, .git/info/exclude or a global file, and
# asked for each kind of name written there, as an allow-list ("*" then "!*.md") can
# ignore some and not others. --no-index: logs committed earlier are tracked, and
# git would report those as not ignored whatever the rules say.
runtime_ignored() {
    local name=""
    for name in fail-x.tsv stop-x verify-x.log drift-x.md jest-x.json; do
        git -C "$TARGET" check-ignore --no-index -q ".harness-anchor/$name" 2>/dev/null || return 1
    done
}

render_tpl() { # $1 = template path, $2 = mode (subst|verbatim|append), $3 = target relpath
    if [ "$2" = "verbatim" ]; then
        cat "$1"
    elif [ "$2" = "append" ]; then
        # Only what gets appended. After a last line with no newline the addition would
        # merge with it and break both, so that line is ended first.
        if [ -s "$TARGET/$3" ]; then
            [ -z "$(tail -c 1 "$TARGET/$3")" ] || echo
            echo
        fi
        case "$3" in
            .gitignore) printf '%s\n' '# harness-anchor runtime files (hook state, evidence logs)' '.harness-anchor/' ;;
            CLAUDE.md)  printf '%s\n' '@AGENTS.md' ;;
            AGENTS.md)  printf '%s\n' '@golden-rules.md' ;;
        esac
    else
        sed -e "s/PROJECT_NAME_PLACEHOLDER/${NAME_ESC}/g" \
            -e "s/2026-05-28T00:00:00Z/${NOW}/g" "$1"
    fi
}

# ---- Build the active map: "template-relpath|target-relpath|mode" ----
MODE_NAME="generic"
NOTE=""
note() { NOTE="${NOTE:+$NOTE
}note: $1"; }
# The folder that an import in file $1 is relative to: for a link, that of the file behind it.
folder_of() {
    local file="$1" path=""
    while [ -L "$file" ]; do
        path=$(readlink "$file")
        case "$path" in /*) file="$path" ;; *) file="$(dirname "$file")/$path" ;; esac
    done
    cd "$(dirname "$file")" 2>/dev/null && pwd -P
}
# Does file $1 import file $2, an absolute path? In code or a comment it does not.
imports() {
    local file="$1" dir="" path=""
    dir=$(folder_of "$file") || return 1
    while IFS= read -r path; do
        case "$path" in /*) : ;; *) path="$dir/$path" ;; esac
        [ "$(cd "$(dirname "$path")" 2>/dev/null && pwd -P)/$(basename "$path")" != "$2" ] || return 0
    done < <(awk '
        /^[ \t]*(```|~~~)/ { code = !code; next }
        code { next }
        { gsub(/`[^`]*`|<!--[^>]*-->/, "") }
        /<!--/ { comment = 1 }
        !comment
        /-->/ { comment = 0 }' "$file" 2>/dev/null | tr -s '[:space:]' '\n' | sed -n 's/^@//p')
    return 1
}
# Up to v0.18.1 the generated AGENTS.md and init.sh had these words near the top.
is_old() { grep -qF 'Generated by harness-anchor' <<< "$(head -5 "$1" 2>/dev/null)"; }
if [ "$CPP" -eq 0 ]; then
    here=$(cd "$TARGET" && pwd -P)
    # The rules load through AGENTS.md. One that somebody has written gets the line, no more.
    manual="AGENTS.md.tpl|AGENTS.md|subst"
    if [ -s "$TARGET/AGENTS.md" ] && ! is_old "$TARGET/AGENTS.md" && ! imports "$TARGET/AGENTS.md" "$here/golden-rules.md"; then
        if [ "$(folder_of "$TARGET/AGENTS.md")" = "$here" ]; then manual="(no template)|AGENTS.md|append"
        else
            manual=""
            note "AGENTS.md is a link to $(readlink "$TARGET/AGENTS.md"), where the line @golden-rules.md would mean a file next to that one, so the rules of this project do not load"
        fi
    fi
    MAP="$manual
golden-rules.md.tpl|golden-rules.md|subst
feature_list.json.tpl|feature_list.json|subst
feature_list.schema.json|feature_list.schema.json|verbatim
init.sh.tpl|init.sh|subst
progress.md.tpl|progress.md|subst
session-handoff.md.tpl|session-handoff.md|subst"
    if [ "$IS_GIT" -eq 1 ] && ! runtime_ignored; then
        if [ -L "$TARGET/.gitignore" ]; then
            # Git does not read a symlinked .gitignore, so a rule there would do
            # nothing, and writing it would change a file outside the project.
            note "git does not ignore .harness-anchor/, and it does not read a symlinked .gitignore — add the rule to .git/info/exclude"
        else
            MAP="${MAP}
(no template)|.gitignore|append"
        fi
    fi

    # Claude Code reads AGENTS.md by itself only if none of these three exists here or in
    # a directory above; the personal ~/.claude/CLAUDE.md does not count
    # (https://code.claude.com/docs/en/memory#agents-md). Otherwise it reads that file
    # INSTEAD, and AGENTS.md is seen only through an import.
    instead=""
    dir=$(cd "$TARGET" && pwd)
    while :; do
        for f in CLAUDE.md .claude/CLAUDE.md CLAUDE.local.md; do
            [ -f "$dir/$f" ] && [ "$dir/$f" != "${HOME:-}/.claude/CLAUDE.md" ] || continue
            if [ "$dir/$f" -ef "$TARGET/AGENTS.md" ] || imports "$dir/$f" "$here/AGENTS.md"; then instead=""; break 2; fi
            [ -n "$instead" ] || instead="$dir/$f"
        done
        parent=$(dirname "$dir")
        [ "$parent" != "$dir" ] || break
        dir="$parent"
    done
    if [ -n "$instead" ] && [ -L "$TARGET/CLAUDE.md" ]; then
        # Writing through the link would change a file outside the project. A file that
        # imports what the link points to is no way out: Claude Code reads nothing from
        # outside the project until the user has approved it.
        note "Claude Code reads CLAUDE.md, a link, instead of AGENTS.md — put the line @../AGENTS.md into .claude/CLAUDE.md, which it reads as well"
    elif [ -n "$instead" ]; then
        MAP="${MAP}
(no template)|CLAUDE.md|append"
        [ -s "$TARGET/CLAUDE.md" ] || note "Claude Code reads $instead instead of AGENTS.md, so a CLAUDE.md that imports AGENTS.md goes next to it"
    fi
    if [ -s "$TARGET/init.sh" ] && ! grep -q 'harness-anchor' "$TARGET/init.sh"; then
        note "init.sh is your own. /harness-anchor:session-end and /harness-anchor:verify run it, so it has to be one that may run at any time and ends within a minute"
    fi
    if [ -s "$TARGET/feature_list.json" ] && [ -z "$(ha_flist_facts "$TARGET/feature_list.json")" ]; then
        ha_json_engine_init
        [ "$HA_JSON_ENGINE" = none ] || note "feature_list.json has no list of features, or is not valid JSON, so nothing can be tracked in it. If it belongs to another tool, this plugin cannot be used next to that"
    fi
else
    MODE_NAME="cpp"
    [ -f "$project/feature_list.json" ] || { echo "scaffold: --cpp needs an anchored project (no feature_list.json — run /harness-anchor:anchor first)" >&2; exit 4; }
    # cpp-detect emits pretty-printed OR compact JSON depending on its engine
    # path — strip whitespace before matching so both forms parse identically.
    detect=$(bash "$SCRIPT_DIR/cpp-detect.sh" --target "$TARGET" 2>/dev/null | tr -d ' \n\t' || true)
    case "$detect" in
        *'"is_cpp_project":true'*) : ;;
        *) echo "scaffold: --cpp on a non-C/C++ project (cpp-detect: is_cpp_project false)" >&2; exit 3 ;;
    esac
    build_system=$(printf '%s' "$detect" | sed -n 's/.*"build_system":"\([a-z]*\)".*/\1/p')
    MAP="cpp/lint.sh.tpl|scripts/lint.sh|verbatim"
    for line in "cpp/.clang-tidy.tpl|.clang-tidy|verbatim" "cpp/.clang-format.tpl|.clang-format|verbatim"; do
        # The tools take the nearest one. A baseline here would override the project's own.
        f="${line%|*}"; f="${f#*|}"
        above=$(cd "$TARGET" && ha_above "$f")
        if [ -n "$above" ] && [ ! "$above" -ef "$TARGET/$f" ]; then note "$above holds here as well, so there is none of its own"
        else MAP="$line
$MAP"; fi
    done
    case "$build_system" in
        cmake)
            MAP="cpp/cmake-init.sh.tpl|init.sh|verbatim
${MAP}
cpp/sanitizer-build.sh.tpl|scripts/sanitizer-build.sh|verbatim" ;;
        meson)
            MAP="cpp/meson-init.sh.tpl|init.sh|verbatim
${MAP}" ;;
        *)
            note "build system '${build_system}' has no canned init.sh — existing init.sh kept; sanitizer setup is build-system-specific (see cpp-sanitizers skill)" ;;
    esac
fi

# ---- --render: print one rendered target and exit ----
if [ -n "$RENDER" ]; then
    while IFS='|' read -r tpl tgt mode; do
        [ -n "$tpl" ] || continue
        if [ "$tgt" = "$RENDER" ]; then
            # An addition is only readable after what it is added to.
            if [ "$mode" = "append" ] && [ -s "$TARGET/$tgt" ]; then cat "$TARGET/$tgt" || exit 1; fi
            render_tpl "$TPL_DIR/$tpl" "$mode" "$tgt" || { echo "scaffold: could not render '$RENDER'" >&2; exit 1; }
            exit 0
        fi
    done <<EOF
$MAP
EOF
    echo "scaffold: '$RENDER' is not a scaffold target in $MODE_NAME mode" >&2
    exit 2
fi

# ---- overwrite allowlist membership ----
in_overwrite() { # $1 = target relpath
    case ",$OVERWRITE," in *",$1,"*) return 0 ;; *) return 1 ;; esac
}
while IFS= read -r name; do
    case "$name" in ""|.gitignore|CLAUDE.md) continue ;; esac
    grep -qF "|$name|" <<< "$MAP" || { echo "scaffold: '$name' is not a scaffold target in $MODE_NAME mode, so nothing was written" >&2; exit 2; }
done <<< "${OVERWRITE//,/$'\n'}"

written=""; kept=""; conflicts=""; failed=""
append() { # $1=list-name $2=item — comma-space join without assoc arrays
    eval "cur=\$$1"
    if [ -z "$cur" ]; then eval "$1=\"\$2\""; else eval "$1=\"\$cur, \$2\""; fi
}

# Render into a scratch file and touch the target only once that has succeeded.
# `render > "$dst"` truncates the target before the renderer runs, so a failing
# render leaves a 0-byte file, or destroys the one --overwrite named. Copied with
# cat, not mv: mv would carry over mktemp's 0600 mode and replace a symlink.
SCRATCH=$(mktemp)
trap 'rm -f "$SCRATCH"' EXIT
copy_out() { # $1 = mode, $2 = destination
    # Appending never truncates: the user agreed to one more line, so not even a
    # full disk may cost them an existing one.
    if [ "$1" = "append" ]; then cat "$SCRATCH" >> "$2"; else cat "$SCRATCH" > "$2"; fi
}
place() { # $1 = template path, $2 = mode, $3 = target relpath
    case "$3" in */*) mkdir -p "$TARGET/$(dirname "$3")" ;; esac
    if render_tpl "$1" "$2" "$3" > "$SCRATCH" && [ -s "$SCRATCH" ] && copy_out "$2" "$TARGET/$3"; then
        case "$3" in *.sh) chmod +x "$TARGET/$3" ;; esac
        append written "$3"
    else
        append failed "$3"
    fi
}

while IFS='|' read -r tpl tgt mode; do
    [ -n "$tpl" ] || continue
    src="$TPL_DIR/$tpl"
    dst="$TARGET/$tgt"
    link=""; [ ! -L "$dst" ] || link=$(readlink "$dst")
    if [ -n "$link" ] && [ ! -e "$dst" ]; then
        # Writing would make a file somewhere else, and nobody has been asked.
        note "$tgt is a link to $link, which is not there, so it was left alone"
        continue
    fi
    if [ -n "$OVERWRITE" ]; then
        # Overwrite mode: ONLY the allowlisted targets are touched.
        in_overwrite "$tgt" || continue
        # When the same call comes a second time, the user's own manual has the line already.
        if [ "$mode:$tgt" = subst:AGENTS.md ] && [ -s "$dst" ] && ! is_old "$dst"; then note "AGENTS.md imports the rules already, so it was left alone"
        else place "$src" "$mode" "$tgt"; fi
        continue
    fi
    if [ ! -s "$dst" ]; then place "$src" "$mode" "$tgt"; continue; fi
    why=""
    case "$mode:$tgt" in
        append:.gitignore) why="would add the line .harness-anchor/" ;;
        append:CLAUDE.md)  why="would add the line @AGENTS.md" ;;
        append:AGENTS.md)  why="would add the line @golden-rules.md" ;;
        *:feature_list.json|*:golden-rules.md|*:progress.md|*:session-handoff.md) append kept "$tgt"; continue ;;
        *)
            if render_tpl "$src" "$mode" "$tgt" 2>/dev/null | cmp -s - "$dst"; then append kept "$tgt"; continue; fi
            if is_old "$dst"; then why="from an older version of the plugin"
            elif [ "$tgt" = AGENTS.md ] || { [ "$tgt" = init.sh ] && [ "$CPP" -eq 0 ]; }; then append kept "$tgt"; continue
            fi ;;
    esac
    # /anchor has written it, and nobody has touched it since.
    if [ "$CPP" -eq 1 ] && [ "$tgt" = init.sh ] && cmp -s "$TPL_DIR/init.sh.tpl" "$dst"; then place "$src" "$mode" "$tgt"; continue; fi
    [ -z "$link" ] || why="${why:+$why, }a link to $link"
    append conflicts "$tgt${why:+ ($why)}"
done <<EOF
$MAP
EOF

echo "## Scaffold report — $PROJECT_NAME ($MODE_NAME)"
[ "$TARGET" -ef "$given" ] || echo "folder: $TARGET"
if [ "$IS_GIT" -eq 1 ]; then echo "git repo: yes"; else echo "git repo: not-git"; fi
echo "written: ${written:-(none)}"
if [ -n "$OVERWRITE" ]; then
    echo "(overwrite mode: only the allowlisted targets were touched)"
else
    echo "kept: ${kept:-(none)}"
    echo "conflicts (need decision): ${conflicts:-(none)}"
fi
[ -n "$NOTE" ] && echo "$NOTE"
if [ -n "$failed" ]; then
    # No next-steps block: it assumes every target exists.
    echo "failed (not written): $failed"
    exit 1
fi
echo ""
echo "Next:"
if [ "$CPP" -eq 0 ]; then
    cat <<'NEXT'
  1. Fill in AGENTS.md: the commands, and a sentence or two about the project.
  2. Replace the example in feature_list.json with your first feature.
  3. Add the tools your project needs to init.sh, and run it: bash init.sh
  4. C/C++: /harness-anchor:cpp-init adds .clang-format, .clang-tidy and a lint script.
  5. Start a new session, or type /clear. Claude Code reads AGENTS.md, and this plugin gives
     the agent its rules and the state, when a session starts. This one has neither.
NEXT
else
    folder=""
    case "$build_system" in cmake) folder=.build/ ;; meson) folder=builddir/ ;; esac
    if [ -n "$folder" ]; then
        echo "  1. Run \`bash init.sh\`. It configures into $folder, which git does not see, and makes the link"
        echo "     compile_commands.json if there is none. That one goes into your .gitignore."
    else
        echo "  1. Get a compile_commands.json, which clang-tidy needs. With Make: \`bear -- make\`."
    fi
    cat <<'NEXT'
  2. Review .clang-tidy and disable any checks too noisy for this codebase.
  3. Run `bash scripts/lint.sh` for a sysroot-correct clang-tidy pass.
  4. Run `git ls-files -z '*.c' '*.cc' '*.cpp' '*.h' '*.hpp' | xargs -0 clang-format --dry-run -Werror` to preview.
  5. (CMake) scripts/sanitizer-build.sh runs the tests with ASan and UBSan, or with TSan: see /harness-anchor:sanitize.
  6. For findings after every edit: /plugin install clangd-lsp@claude-plugins-official. It needs clangd on PATH.
NEXT
fi
exit 0
