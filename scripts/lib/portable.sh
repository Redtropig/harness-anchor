#!/usr/bin/env bash
# portable.sh — platform portability layer for harness-anchor (v0.13.0).
# Sourced by every hook and by the scripts that commands run. bash 3.2 compatible.
#
# JSON engine chain: python3 → python → py -3 → node → narrow pure-bash.
# Detection VALIDATES BY RUNNING a one-liner and checking its output — a tool
# that exists on PATH but cannot run (e.g. the Windows Store python.exe stub)
# is skipped automatically. The pure-bash tier only handles the narrow scalar
# fields hooks need and the plugin's own controlled JSON formats; anything it
# cannot extract yields empty, which callers treat as "check unavailable"
# (warn-only: silent skip, never an infra error in agent context).
#
# Functions: ha_platform_init, ha_hook, ha_temp, ha_normalize_path, ha_find_project_root,
#   ha_session_project, ha_unused, ha_project_dir, ha_build_dir, ha_above, ha_json_engine_init, ha_json_field, ha_json_fields, ha_json_escape,
#   ha_json_valid, ha_flist_facts, ha_flist_active, ha_flist_trouble, ha_mtime, ha_python, ha_code_state,
#   ha_commits_behind, ha_next_action, ha_cut, ha_first, ha_within, ha_limited, ha_evidence.

# ---- platform ----
# HA_OS taxonomy: windows | darwin | linux. validate-anchor's HA_OS_TAXONOMY
# mirrors this list — keep both in sync when adding a platform.
# A pre-set HA_OS is RESPECTED (v0.14.0): tests inject platform states, and a
# user may override classification (containers / WSL / trying a new platform).
# The PATH shield keys on the REAL uname regardless — environment fact and
# taxonomy classification are deliberately decoupled.
ha_platform_init() {
    case "$(uname -s 2>/dev/null)" in
        MINGW*|MSYS*|CYGWIN*)
            # System32 ships incompatible find.exe / sort.exe / timeout.exe.
            # /usr/bin first makes GNU coreutils win for this process tree.
            case ":$PATH:" in
                *":/usr/bin:"*) : ;;
                *) PATH="/usr/bin:$PATH" ;;
            esac
            : "${HA_OS:=windows}"
            ;;
        Darwin) : "${HA_OS:=darwin}" ;;
        *)      : "${HA_OS:=linux}" ;;
    esac
    export HA_OS
    # A hook ($1 = hook) looks at the user's repository, it does not work in it: no lock
    # that a git command of the user's could run into, and no fetching of objects that a
    # partial clone has left out. A script may run a program of the user's, which must
    # not get such settings from us.
    [ "${1:-}" != hook ] || export GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1
}

# ---- the frame every hook runs in ----
ha_hook() {
    # $1 = the function that does the work. It finds what Claude Code sent in HOOK_STDIN.
    # What it prints comes out only if it ends well and within 5 seconds; whatever it has
    # started is stopped then. A hook never fails the event it runs on, so this ends the
    # script with 0 in every case.
    # Claude Code closes the input right away. A caller that leaves it open is waited for
    # no longer than a second. With an edit comes all that was in the file before, and `read -d`
    # takes a pipe byte by byte: in Git Bash 20 to 30 KB in that second, and the rest is lost.
    # `read -N` takes blocks, there about a hundred times as fast. Before bash 5 it garbles
    # what is not ASCII (seen with 4.3 and 4.4), and in the 3.2 of macOS -d is fast enough.
    local work="" guard="" how=(-d '')
    ha_platform_init hook
    HOOK_STDIN=""
    [ "${BASH_VERSINFO[0]}" -lt 5 ] || how=(-N 100000000)
    # shellcheck disable=SC2034  # the hook's own function reads it
    [ -t 0 ] || IFS= read -r "${how[@]}" -t 1 HOOK_STDIN || true
    HA_TEMP=""
    HA_TEMP=$(ha_temp -d) || exit 0
    # With job control, each job has a process group of its own, and a signal to the group
    # reaches the children too. SIGKILL, because a shell that waits for a child puts off
    # SIGTERM until that child is done. The input and output of the guard are closed, or a
    # caller that reads this hook through a pipe would wait for the guard.
    set -m
    {   # What bash 3.2 itself says now and then ("child setpgid: Operation not permitted") goes away here.
        "$1" > "$HA_TEMP/out" < /dev/null &
        work=$!
        { sleep 5; kill -9 -- "-$work"; } > /dev/null < /dev/null &
        guard=$!
    } 2>/dev/null
    set +m
    # Claude Code stops its hooks when the user presses Esc.
    trap 'kill -9 -- "-$work" "-$guard" 2>/dev/null; rm -rf "$HA_TEMP" 2>/dev/null; exit 0' TERM INT HUP
    if wait "$work" 2>/dev/null; then cat "$HA_TEMP/out"; fi
    kill -9 -- "-$guard" 2>/dev/null
    kill -9 -- "-$work" 2>/dev/null
    wait "$guard" 2>/dev/null
    rm -rf "$HA_TEMP" 2>/dev/null   # Windows refuses while a program still has a file open
    exit 0
}

ha_temp() {
    # mktemp, with or without -d. In a hook it goes into a folder that ha_hook removes, so
    # that nothing is left when the hook is stopped. Elsewhere also with a TMPDIR that is not
    # there: the mktemp of Linux gives up then.
    if [ -n "${HA_TEMP:-}" ]; then mktemp "$@" "$HA_TEMP/XXXXXX" 2>/dev/null
    else mktemp "$@" 2>/dev/null || TMPDIR=/tmp mktemp "$@" 2>/dev/null; fi
}

ha_normalize_path() {
    printf '%s' "${1//\\//}"
}

ha_find_project_root() {
    # The nearest folder at or above $1 with a feature_list.json. It has to be in the same
    # repository: a submodule or a clone inside a project is a project of its own.
    # Fixed-point walk-up. Terminates on /, drive roots (C:/), '.', and UNC roots alike —
    # dirname(x)==x is the stop.
    local dir parent i=0
    dir="$(ha_normalize_path "${1:-}")"
    while [ -n "$dir" ] && [ "$i" -lt 64 ]; do
        if [ -f "$dir/feature_list.json" ]; then
            printf '%s' "$dir"
            return 0
        fi
        [ ! -e "$dir/.git" ] || break
        parent="$(dirname "$dir")"
        [ "$parent" = "$dir" ] && break
        dir="$parent"
        i=$((i + 1))
    done
    return 1
}

ha_session_project() {
    # The project a hook is about: the one around $1, where the agent is at work, or else the
    # one the session was started in. The agent may have gone into a repository inside it.
    ha_find_project_root "${1:-}" || ha_find_project_root "${CLAUDE_PROJECT_DIR:-}"
}

ha_unused() {
    # $1 = the field of HOOK_STDIN that has a path in it → is it certain that no project there
    # uses this plugin? Then a hook has nothing to do. It runs after every edit and every turn in
    # all projects of the user, so this looks before Python or Node is started, which takes longer
    # than the rest together.
    local at=""
    [[ "$HOOK_STDIN" =~ \"$1\":\"(([^\"\\]|\\\\)+)\" ]] || return 1   # no plain answer
    at="${BASH_REMATCH[1]//\\\\//}"
    ! ha_session_project "$at" > /dev/null
}

ha_project_dir() {
    # $1 = a folder → the folder of the project it is in, or that folder itself if it is in
    # none. A script takes "the project" from here, because a session can start in any
    # folder of it. scripts/lib/project.mjs has the same for Node.
    local dir=""
    dir=$(cd "$1" 2>/dev/null && pwd) || return 1
    ha_find_project_root "$dir" || printf '%s' "$dir"
}

ha_build_dir() {
    # $1 = a folder → the folder of the C/C++ project it is in, or $1 itself if there is
    # none. That is the nearest one, going up, whose build file starts a project. Parts of a
    # CMake or Meson build have a file as well, and a build directory has a Makefile. Where
    # nothing says so, it is the topmost one with a build file: one Makefile calls the others.
    # Only within the project or the repository: what is above belongs to somebody else.
    local here="" dir="" found="" f=""
    here=$(cd "$1" 2>/dev/null && pwd) || return 1
    dir="$here"
    while :; do
        for f in "$dir/CMakeLists.txt" "$dir/meson.build"; do
            if grep -qiE '^[[:space:]]*project[[:space:]]*\(' "$f" 2>/dev/null; then printf '%s' "$dir"; return 0; fi
        done
        for f in CMakeLists.txt meson.build MODULE.bazel WORKSPACE BUILD.bazel BUILD Makefile makefile GNUmakefile; do
            [ ! -f "$dir/$f" ] || found="$dir"
        done
        if [ -f "$dir/feature_list.json" ] || [ -e "$dir/.git" ]; then break; fi
        [ "$(dirname "$dir")" != "$dir" ] || { found=""; break; }
        dir=$(dirname "$dir")
    done
    printf '%s' "${found:-$here}"
}

ha_above() {
    # $1 = the name of a settings file → where it is, in the current folder or one above, up
    # to the top of the repository.
    local dir="$PWD"
    while :; do
        [ ! -f "$dir/$1" ] || { printf '%s' "$dir/$1"; return 0; }
        [ ! -e "$dir/.git" ] && [ "$(dirname "$dir")" != "$dir" ] || return 0
        dir=$(dirname "$dir")
    done
}

# ---- engine detection (cached per process) ----
ha_json_engine_init() {
    # All our files are UTF-8, but on Windows Python reads and prints in the system's
    # code page unless told otherwise: -X utf8.
    [ -n "${HA_JSON_ENGINE:-}" ] && return 0
    local out
    if out=$(python3 -X utf8 -c 'print(1)' 2>/dev/null) && [ "$out" = "1" ]; then
        HA_JSON_ENGINE="python3"; HA_PY="python3 -X utf8"
    elif out=$(python -X utf8 -c 'print(1)' 2>/dev/null) && [ "$out" = "1" ]; then
        HA_JSON_ENGINE="python"; HA_PY="python -X utf8"
    elif out=$(py -3 -X utf8 -c 'print(1)' 2>/dev/null) && [ "$out" = "1" ]; then
        HA_JSON_ENGINE="py"; HA_PY="py -3 -X utf8"
    elif out=$(node -e 'console.log(1)' 2>/dev/null) && [ "$out" = "1" ]; then
        HA_JSON_ENGINE="node"; HA_PY=""
    else
        HA_JSON_ENGINE="none"; HA_PY=""
    fi
    export HA_JSON_ENGINE HA_PY
}

ha_python() {
    ha_json_engine_init
    [ -n "$HA_PY" ] || return 1
    printf '%s' "$HA_PY"
}

# ---- narrow pure-bash tier (last resort) ----
ha_json_field_bash() {
    # $1 = dotted path (leaf key used), $2 = JSON text. Handles unique keys with
    # string values (unescapes \\ \" \/) and unquoted scalars (true/false/nums).
    local leaf="${1##*.}" flat val
    flat=$(printf '%s' "$2" | tr -d '\n\r')
    val=$(printf '%s' "$flat" | sed -nE 's/.*"'"$leaf"'"[[:space:]]*:[[:space:]]*"((\\.|[^"\\])*)".*/\1/p' | head -1)
    if [ -n "$val" ]; then
        printf '%s' "$val" | sed -e 's/\\\//\//g' -e 's/\\"/"/g' -e 's/\\\\/\\/g'
        return 0
    fi
    printf '%s' "$flat" | sed -nE 's/.*"'"$leaf"'"[[:space:]]*:[[:space:]]*([A-Za-z0-9.+-]+).*/\1/p' | head -1
}

# ---- field extraction ----
ha_json_field() {
    # $1 = dotted field path; JSON on stdin; echoes scalar (bools → true/false).
    local field="$1" data out=""
    data=$(cat 2>/dev/null || true)
    [ -n "$data" ] || return 0
    ha_json_engine_init
    case "$HA_JSON_ENGINE" in
        python3|python|py)
            # shellcheck disable=SC2086
            out=$(printf '%s' "$data" | $HA_PY -c '
import json, sys
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    for part in sys.argv[1].split("."):
        d = d.get(part) if isinstance(d, dict) else None
    if isinstance(d, bool):
        d = "true" if d else "false"
    if isinstance(d, (str, int, float)):
        sys.stdout.buffer.write((str(d) + "\n").encode("utf-8", "replace"))
except Exception:
    pass' "$field" 2>/dev/null || true) ;;
        node)
            out=$(printf '%s' "$data" | node -e '
let d;
try { d = JSON.parse(require("fs").readFileSync(0, "utf8")); } catch (e) { process.exit(0); }
for (const p of process.argv[1].split(".")) d = (d && typeof d === "object") ? d[p] : undefined;
if (typeof d === "boolean") process.stdout.write(String(d));
else if (typeof d === "string" || typeof d === "number") process.stdout.write(String(d));
' "$field" 2>/dev/null || true) ;;
    esac
    # Windows python/node stdout is text-mode: print() emits \r\n. A single-line
    # value loses the trailing CR via $(...), but strip defensively regardless.
    out="${out//$'\r'/}"
    [ -n "$out" ] || out=$(ha_json_field_bash "$field" "$data")
    printf '%s' "$out"
}

ha_json_fields() {
    # $@ = field paths; JSON on stdin; one value per line in argument order.
    local data out="" f
    data=$(cat 2>/dev/null || true)
    [ -n "$data" ] || return 0
    ha_json_engine_init
    case "$HA_JSON_ENGINE" in
        python3|python|py)
            # shellcheck disable=SC2086
            out=$(printf '%s' "$data" | $HA_PY -c '
import json, sys
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    sys.exit(0)
for path in sys.argv[1:]:
    v = d
    for part in path.split("."):
        v = v.get(part) if isinstance(v, dict) else None
    if isinstance(v, bool):
        v = "true" if v else "false"
    elif not isinstance(v, (str, int, float)):
        v = ""
    sys.stdout.buffer.write((str(v) + "\n").encode("utf-8", "replace"))' "$@" 2>/dev/null || true) ;;
        node)
            out=$(printf '%s' "$data" | node -e '
let d;
try { d = JSON.parse(require("fs").readFileSync(0, "utf8")); } catch (e) { process.exit(0); }
const lines = [];
for (const path of process.argv.slice(1)) {
    let v = d;
    for (const p of path.split(".")) v = (v && typeof v === "object") ? v[p] : undefined;
    if (typeof v === "boolean") lines.push(String(v));
    else lines.push((typeof v === "string" || typeof v === "number") ? String(v) : "");
}
process.stdout.write(lines.join("\n") + "\n");
' "$@" 2>/dev/null || true) ;;
    esac
    # Windows python/node emit \r\n on EVERY line; $(...) only strips the final
    # trailing newline, so internal lines keep a stray CR. Strip all of them so
    # per-field `sed -n Np` extraction is clean without the double-$() dance.
    out="${out//$'\r'/}"
    if [ -z "$out" ]; then
        for f in "$@"; do
            ha_json_field_bash "$f" "$data"
            printf '\n'
        done
        return 0
    fi
    printf '%s\n' "$out"
}

ha_json_escape() {
    # Raw string on stdin → JSON-escaped (no outer quotes). O(n) via engine;
    # pure-bash fallback is the pre-v0.13 escaper (quadratic on huge payloads —
    # acceptable last resort, same as pre-v0.10 behavior). Bytes that are not UTF-8
    # become U+FFFD, so that the result is valid Unicode.
    local data out="" s
    data=$(cat 2>/dev/null || true)
    ha_json_engine_init
    case "$HA_JSON_ENGINE" in
        python3|python|py)
            # shellcheck disable=SC2086
            out=$(printf '%s' "$data" | $HA_PY -c 'import json,sys; sys.stdout.write(json.dumps(sys.stdin.buffer.read().decode("utf-8","replace"))[1:-1])' 2>/dev/null || true) ;;
        node)
            out=$(printf '%s' "$data" | node -e 'const s=require("fs").readFileSync(0,"utf8");process.stdout.write(JSON.stringify(s).slice(1,-1));' 2>/dev/null || true) ;;
    esac
    if [ -z "$out" ] && [ -n "$data" ]; then
        s="$data"
        s="${s//\\/\\\\}"
        s="${s//\"/\\\"}"
        s="${s//$'\n'/\\n}"
        s="${s//$'\r'/\\r}"
        s="${s//$'\t'/\\t}"
        out="$s"
    fi
    printf '%s' "$out"
}

ha_json_valid() {
    # JSON on stdin → exit 0 valid / 1 invalid / 2 no engine (caller may SKIP).
    local data
    data=$(cat 2>/dev/null || true)
    ha_json_engine_init
    case "$HA_JSON_ENGINE" in
        python3|python|py)
            # shellcheck disable=SC2086
            printf '%s' "$data" | $HA_PY -c 'import json,sys; json.loads(sys.stdin.buffer.read())' 2>/dev/null ;;
        node)
            printf '%s' "$data" | node -e 'JSON.parse(require("fs").readFileSync(0,"utf8"))' 2>/dev/null ;;
        *)  return 2 ;;
    esac
}

ha_flist_facts() {
    # $1 = feature_list.json, $2 = feature_archive.json or nothing → what they say, one
    # key=value per line: project, planned, in-progress, blocked, pass, archived (-1 if that
    # file cannot be read), and "active=<id>: <name>" for each feature that is in-progress.
    # Nothing without an engine, and nothing if the file has no list of features (engines
    # only: arbitrary user JSON is beyond the bash tier by design). ha_flist_trouble says
    # which of the two it is.
    local facts=""
    [ -f "${1:-}" ] || return 0
    ha_json_engine_init
    case "$HA_JSON_ENGINE" in
        python3|python|py)
            # shellcheck disable=SC2086
            facts=$($HA_PY - "$1" "${2:-}" <<'PY' 2>/dev/null || true
import json, sys
def load(path):
    with open(path, encoding="utf-8-sig") as f:
        d = json.load(f)
    if not isinstance(d["features"], list):
        raise ValueError
    return d
def line(key, value):
    return "%s=%s" % (key, " ".join(str(value).split()))
d = load(sys.argv[1])
features = [f for f in d["features"] if isinstance(f, dict)]
out = [line("project", d.get("project") or "(unnamed)")]
out += [line("active", "%s: %s" % (f.get("id", "?"), f.get("name") or "")) for f in features if f.get("status") == "in-progress"]
out += [line(k, sum(1 for f in features if f.get("status") == k)) for k in ("planned", "in-progress", "blocked", "pass")]
if sys.argv[2]:
    try:
        out.append(line("archived", len(load(sys.argv[2])["features"])))
    except Exception:
        out.append("archived=-1")
sys.stdout.buffer.write(("\n".join(out) + "\n").encode("utf-8", "replace"))
PY
) ;;
        node)
            facts=$(node -e '
const load = (path) => {
    const d = JSON.parse(require("fs").readFileSync(path, "utf8").replace(/^\uFEFF/, ""));
    if (!Array.isArray(d.features)) throw new Error();
    return d;
};
const line = (key, value) => key + "=" + String(value).trim().replace(/\s+/g, " ");
const d = load(process.argv[1]);
const features = d.features.filter((f) => f && typeof f === "object" && !Array.isArray(f));
const out = [line("project", d.project || "(unnamed)")];
for (const f of features) if (f.status === "in-progress") out.push(line("active", (f.id === undefined ? "?" : f.id) + ": " + (f.name || "")));
for (const k of ["planned", "in-progress", "blocked", "pass"]) out.push(line(k, features.filter((f) => f.status === k).length));
if (process.argv[2]) {
    try { out.push(line("archived", load(process.argv[2]).features.length)); } catch (e) { out.push("archived=-1"); }
}
console.log(out.join("\n"));' "$1" "${2:-}" 2>/dev/null || true) ;;
    esac
    # Windows programs end a line with \r\n.
    [ -z "$facts" ] || printf '%s\n' "${facts//$'\r'/}"
}

ha_flist_active() {
    # $1 = feature_list.json → "id: name" of the feature that is in-progress, "2 at a time:
    # a, b" if there are several, "(no in-progress feature)", or nothing if that is unknown.
    local facts="" active="" ids=""
    facts=$(ha_flist_facts "${1:-}")
    [ -n "$facts" ] || return 0
    active=$(sed -n 's/^active=//p' <<< "$facts")
    case "$active" in
        "")     echo "(no in-progress feature)" ;;
        *$'\n'*) ids=$(sed 's/: .*//' <<< "$active"); echo "$(grep -c . <<< "$ids") at a time: ${ids//$'\n'/, }" ;;
        *)      printf '%s\n' "$active" ;;
    esac
}

ha_flist_trouble() {
    ha_json_engine_init
    if [ "$HA_JSON_ENGINE" = "none" ]; then
        printf 'reading feature_list.json takes Python or Node'
    else
        printf 'feature_list.json is not valid JSON, or has no list of features'
    fi
}

ha_mtime() {
    stat -L -c %Y "$1" 2>/dev/null || stat -L -f %m "$1" 2>/dev/null
}

ha_code_state() {
    # $1 = a directory in a repository → a checksum that changes whenever a file git can
    # see has changed, tracked or not, whoever changed it: the name, permissions, size
    # and time of each. No file is read, so neither its size nor a filter such as git-lfs
    # matters, and the repository stays as it was. The price: a file rewritten with the
    # same content counts as changed. Files git ignores do not count, nor do this
    # plugin's runtime files.
    # Empty when there is no telling: outside git, with more than 10,000 files, or with
    # another repository inside this one, such as a submodule, because git does not look
    # into that. (The worktrees Claude Code makes in .claude/worktrees are left out: what happens
    # there does not concern this one.) Nor is a home directory that is a repository worth the walk.
    local top=""
    top=$(git -C "${1:-.}" rev-parse --show-toplevel 2>/dev/null) || return 0
    [ ! "$top" -ef "${HOME:-}" ] || return 0
    (
        cd "$top" || exit 0
        tmp=$(ha_temp -d) || exit 0
        trap 'rm -rf "$tmp"' EXIT
        git -c core.fsmonitor=false ls-files -z --cached --others --exclude-standard \
            -- ':(top)' ':(top,exclude,glob)**/.harness-anchor/**' ':(top,exclude).claude/worktrees' > "$tmp/names" || exit 0
        [ "$(tr -dc '\0' < "$tmp/names" | wc -c)" -le "${HA_MAX_FILES:-10000}" ] || exit 0
        if stat -c %s . >/dev/null; then stat=(stat -c '%f %s %y %n'); else stat=(stat -f '%p %z %Fm %N'); fi
        xargs -0 "${stat[@]}" -- < "$tmp/names" > "$tmp/facts" 2>&1   # an error for a deleted file
        # The first number tells what it is. One that starts with 4 is a directory, and
        # git lists a directory only if it is a repository of its own.
        ! grep -q '^4' "$tmp/facts" || exit 0
        state=$(LC_ALL=C sort "$tmp/facts" | cksum)
        rm -rf "$tmp"
        printf '%s\n' "$state"
    ) 2>/dev/null
}

ha_commits_behind() {
    # $1 = project root, $2 = a file in it → how many commits have changed the project
    # since the file was last written. Commits elsewhere in the repository do not count.
    # Empty when there is no telling: no git, no such file, a shallow clone, or a file
    # older than the newest 20,000 commits, which is as far as this looks back.
    local edge="" last="" written=""
    [ -f "$1/$2" ] || return 0
    {
        [ "$(git -C "$1" rev-parse --is-shallow-repository)" = "false" ] || return 0
        edge=$(git -C "$1" rev-list -1 --skip="${HA_MAX_COMMITS:-20000}" --format=%ct HEAD | tail -1)
        if git -C "$1" ls-files --error-unmatch -- "$2" >/dev/null && git -C "$1" diff --quiet HEAD -- "$2"; then
            last=$(git -C "$1" rev-list -1 ${edge:+"--since=@$((edge + 1))"} HEAD -- "$2")
            [ -n "$last" ] || return 0
            git -C "$1" rev-list --count HEAD "^$last" -- .
        else
            # Not committed the way it is now, so its time says when it was written. A
            # commit in that same second does not count, though --since would include it.
            written=$(ha_mtime "$1/$2")
            [ "${edge:-0}" -le "$written" ] || return 0
            git -C "$1" rev-list --count --since="@$((written + 1))" HEAD -- .
        fi
    } 2>/dev/null
}

ha_next_action() {
    # $1 = session-handoff.md → its next action on one line, at most 300 characters.
    # That is the first paragraph, list item or subheading below a heading that opens
    # with words such as "Next action", "Next steps", "What's next" or 下一步. Failing
    # that, a line "Next action: ...", and failing that, a heading with those words after
    # a slash or an "and". Empty if there is none: comments do not count, so a template
    # nobody filled in has no next action.
    local text=""
    [ -f "${1:-}" ] || return 0
    text=$(LC_ALL=C awk '
        function plain(t) { sub(/^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/, "", t); gsub(/^[ \t]+|[ \t]+$/, "", t); return t }
        function rank(h,   n, i, part) {    # 1: it opens with the words, 2: a part of it does
            h = tolower(h)
            if (h ~ /(下一步|接下来)[^ ]*(不|勿|别)/) return 0
            if (h ~ /^[ \t0-9.)*_]*(下一步|接下来)/) return 1
            if (h ~ /( |、)(下一步|接下来)/) return 2
            n = split(h, part, /[\/|&]| and |—|–| - /)
            for (i = 1; i <= n; i++) {
                sub(/^[^a-z]+/, "", part[i]); sub(/^((the|my|our|your|immediate|recommended|suggested|proposed) )+/, "", part[i])
                if (part[i] ~ /^(next|first)[- ]?(session)?(.s)?[- ]*(first )?(concrete )?(action|step)/ ||
                    part[i] ~ /^(what.?.?.s|up) next|^next( up| session)?[ \t:?]*$/) return i == 1 ? 1 : 2
            }
            return 0
        }
        function done() {                   # this section has given its answer
            if (found == "") return
            if (inside == 1) { first = found; exit }
            if (second == "") second = found
            found = ""; inside = 0
        }
        {
            sub(/\r$/, ""); rest = $0; line = ""
            while (rest != "") {            # cut out comments, also over several lines
                if (comment) {
                    i = index(rest, "-->"); if (i == 0) break
                    rest = substr(rest, i + 3); comment = 0
                } else {
                    i = index(rest, "<!--"); if (i == 0) { line = line rest; break }
                    line = line substr(rest, 1, i - 1); rest = substr(rest, i + 4); comment = 1
                }
            }
        }
        line ~ /^#+[ \t]/ {
            match(line, /^#+/); level = RLENGTH; h = substr(line, level + 1)
            done()
            if (inside && level > depth) { found = plain(h); done(); next }
            inside = level > 1 ? rank(h) : 0; depth = level
            next
        }
        !inside {
            if (other == "" && tolower(line) ~ /^[ \t*_-]*next[^:]*action[^:]*:/) {
                other = line; sub(/^[^:]*:[ \t*_]*/, "", other)
            }
            next
        }
        line ~ /^[ \t]*$/ { done(); next }
        {
            if (line ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/) done()   # the next item
            if (inside) found = (found == "" ? "" : found " ") plain(line)
        }
        END { if (first == "" && inside == 1) first = found
              if (second == "" && inside == 2) second = found
              print (first != "" ? first : other != "" ? other : second) }' "$1" 2>/dev/null)
    ha_cut "$text" 300
}

ha_cut() {
    # $1 = text, $2 = length → at most that many characters of it. In a C locale bash
    # counts and cuts bytes, and that is the default of Git Bash and of sessions that the
    # desktop app starts, so look for a UTF-8 locale first. Without one, iconv -c removes
    # what the cut has left of its last character.
    (
        probe="结" cut="" whole=""
        for l in "${LC_ALL:-}" C.UTF-8 en_US.UTF-8; do
            LC_ALL="$l"
            [ "${#probe}" -ne 1 ] || break
        done
        cut="${1:0:$2}"
        if [ "${#probe}" -ne 1 ] && [ "${#cut}" -lt "${#1}" ]; then
            whole=$(printf '%s' "$cut" | iconv -c -f UTF-8 -t UTF-8)
        fi
        printf '%s' "${whole:-$cut}"
    ) 2>/dev/null
}

ha_first() {
    # $1 = how many, $2 = lines → the first ones, and how many more there are.
    local all=""
    all=$(grep -c . <<< "$2")
    head -n "$1" <<< "$2"
    [ "$all" -le "$1" ] || echo "… and $((all - $1)) more"
}

ha_within() {
    # $1 = seconds, then a command, which is stopped after that time. For hooks: whatever
    # the command has started goes on until the hook ends, and is stopped with it. That is
    # why this does without timeout(1), which would put the command into a process group
    # that ha_hook knows nothing of. Its output goes through a file, or a child that is
    # left over would keep the caller's $(...) waiting.
    local limit="$1" out="" work="" guard="" result=0
    shift
    out=$(ha_temp) || return 1
    "$@" > "$out" 2>/dev/null < /dev/null &
    work=$!
    { sleep "$limit"; kill -9 "$work"; } > /dev/null 2>&1 < /dev/null &
    guard=$!
    wait "$work" 2>/dev/null; result=$?
    kill -9 "$guard" 2>/dev/null
    wait "$guard" 2>/dev/null
    cat "$out"
    rm -f "$out"
    return "$result"
}

ha_limited() {
    # $1 = seconds, $2 = a file for the output, then a command → its result, or 124 if it was
    # stopped, together with whatever it had started. For a script that runs a program of the
    # user's. (In a hook, ha_within: there everything ends with the hook.) What the command
    # leaves running when it ends by itself, such as a server, goes on.
    local limit="$1" out="$2" work="" guard="" result=0
    shift 2
    set -m   # each job in a process group of its own, as in ha_hook
    {
        "$@" > "$out" 2>&1 < /dev/null &
        work=$!
        { sleep "$limit"; : > "$out.late"; kill -9 -- "-$work"; } > /dev/null 2>&1 < /dev/null &
        guard=$!
    } 2>/dev/null
    set +m
    wait "$work" 2>/dev/null; result=$?
    kill -9 -- "-$guard" 2>/dev/null
    wait "$guard" 2>/dev/null
    [ ! -e "$out.late" ] || { rm -f "$out.late"; result=124; }
    return "$result"
}

ha_evidence() {
    # $1 = project folder → what shows each criterion of the features that are being worked on
    # (scripts/evidence.mjs), or why that cannot be said.
    local found="" result=0
    found=$(cd "$1" && node "$(dirname "${BASH_SOURCE[0]}")/../evidence.mjs" show 2>&1); result=$?
    case "$result" in
        0) printf '%s\n' "$found" ;;
        2) echo "(unknown: ${found#evidence: })" ;;
        *) echo "(unknown: this takes Node)" ;;
    esac
}
