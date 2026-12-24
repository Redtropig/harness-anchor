#!/usr/bin/env bash
# Unit test for scripts/lib/portable.sh — engine chain (incl. degradation via
# PATH shims), path normalization, fixed-point project-root walk, escaping.
# Runs alone: it gives processes a few seconds to start or to end.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LIB="$PLUGIN_ROOT/scripts/lib/portable.sh"

PASS=0; FAIL=0
ok()  { echo "  OK   $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $1${2:+ → got '$2'}"; FAIL=$((FAIL+1)); }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2 (want $3)"; fi; }

[ -f "$LIB" ] || { echo "  FAIL lib missing: $LIB"; echo " STATUS: FAILED"; exit 1; }
# shellcheck disable=SC1090
. "$LIB"

# ---- normalization ----
expect_eq "backslashes"        "$(ha_normalize_path 'C:\Users\x\proj\a.cpp')" "C:/Users/x/proj/a.cpp"
expect_eq "already forward"    "$(ha_normalize_path '/tmp/x/y')" "/tmp/x/y"
expect_eq "mixed"              "$(ha_normalize_path 'C:/Users\x')" "C:/Users/x"

# ---- the frame of a hook ----
# A `sleep` that notes its process id, so that the guard of the time limit can be found.
F=$(mktemp -d); mkdir "$F/bin"
printf '#!/bin/sh\necho $$ >> "%s/pids"\nexec /bin/sleep "$@"\n' "$F" > "$F/bin/sleep"; chmod +x "$F/bin/sleep"
hook() { # <body of main>, input on stdin
    printf '. "%s"\nmain() {\n%s\n}\nha_hook main\n' "$LIB" "$1" > "$F/hook"
    PATH="$F/bin:$PATH" bash "$F/hook" 2>"$F/err"
}
# On a busy machine it takes a moment until a process that was killed is off the list. What
# these tests start would go on for longer than three seconds.
remaining() { # <process id>...
    local pid="" i=0 left=""
    for pid; do
        i=0; while [ "$i" -lt 30 ] && kill -0 "$pid" 2>/dev/null; do /bin/sleep 0.1; i=$((i + 1)); done
        ! kill -0 "$pid" 2>/dev/null || left="$left $pid"
    done
    echo "$left"
}
expect_eq "hook: what it prints comes out"         "$(hook 'echo "got $HOOK_STDIN"' <<< '{"a":1}')" 'got {"a":1}'
# With an edit comes all that was in the file before. Through a pipe, as from Claude Code: a long <<< is a file.
long=$(printf '%0200000d' 0)
expect_eq "hook: a long input arrives in full"     "$(printf '%s' "$long" | hook 'echo "${#HOOK_STDIN} characters"')" "200000 characters"
odd=' {"a": "C:\\x \"é\" 中文 😀"}	'
expect_eq "hook: and each character as it was"     "$(printf '%s' "$odd" | hook 'printf "%s" "$HOOK_STDIN"')" "$odd"
expect_eq "hook: nothing comes out if it fails"    "$(hook 'echo half a sentence; return 3' <<< x; echo "exit $?")" "exit 0"
expect_eq "hook: an error message stays inside"    "$(hook 'echo oops >&2; echo fine' <<< x; cat "$F/err")" "fine"
expect_eq "hook: git is told to keep its hands off" "$(hook 'echo "$GIT_OPTIONAL_LOCKS $GIT_NO_LAZY_FETCH"' <<< x)" "0 1"
expect_eq "hook: a child does not outlive it"      "$(hook "sh -c 'echo \$\$ > \"$F/child\"; exec /bin/sleep 30' & /bin/sleep 0.3; echo done" <<< x; remaining "$(cat "$F/child")")" "done"
: > "$F/pids"; hook 'echo x' <<< x > /dev/null   # its guard sleeps for five seconds
expect_eq "hook: nor does the guard of its limit"  "$(remaining "$(tail -1 "$F/pids")")" ""
hook "ha_within 30 sh -c 'trap : TERM; echo \$\$ > \"$F/limited\"; while :; do /bin/sleep 1; done' & /bin/sleep 0.5; echo done" <<< x > /dev/null
expect_eq "hook: nor does a command that has a limit of its own" "$(remaining "$(cat "$F/limited")")" ""
# Like the mktemp of Linux, which does not look anywhere else if TMPDIR is not there.
printf '#!/bin/sh\ncase "$*" in *XXXX*) exec /usr/bin/mktemp "$@" ;; esac\n[ -d "${TMPDIR:-/tmp}" ] && exec /usr/bin/mktemp "$@" "${TMPDIR:-/tmp}/t.XXXXXXXX"\n' > "$F/mktemp"; chmod +x "$F/mktemp"
mkdir "$F/tmp"; PATH="$F:$PATH" TMPDIR="$F/tmp" hook 'ha_within 9 /bin/sleep 9 & ha_temp > /dev/null; ha_temp -d > /dev/null; /bin/sleep 0.3; echo done' <<< x > /dev/null
expect_eq "hook: no temporary file is left, whatever was going on" "$(ls "$F/tmp" | wc -l | tr -d ' ')" "0"
expect_eq "hook: a TMPDIR that is not there" "$(PATH="$F:$PATH" TMPDIR=/no/such/place hook 'echo fine' <<< x)" "fine"
start=$(date +%s); { /bin/sleep 4 & } | hook 'echo in time' > "$F/out"; expect_eq "hook: input that stays open is waited for a second" "$(cat "$F/out") $([ $(( $(date +%s) - start )) -le 3 ] && echo quickly)" "in time quickly"
rm -rf "$F"

# ---- a command with a limit ----
expect_eq "within: what the command prints" "$(ha_within 5 sh -c 'echo "$1 and $2"' x "a b" c)" "a b and c"
start=$(date +%s); out=$(ha_within 1 sh -c 'echo early; sleep 4; echo late')
expect_eq "within: a slow one is stopped"   "$out $([ $(( $(date +%s) - start )) -le 3 ] && echo quickly)" "early quickly"
expect_eq "within: and passes on the result" "$(ha_within 5 sh -c 'exit 3'; echo $?)" "3"
start=$(date +%s); ha_within 5 true; expect_eq "within: a quick one is not waited for" "$([ $(( $(date +%s) - start )) -le 2 ] && echo quickly)" "quickly"

# ---- fixed-point walk-up ----
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$ROOT/proj/src/deep"
: > "$ROOT/proj/feature_list.json"
expect_eq "walk finds root"    "$(ha_find_project_root "$ROOT/proj/src/deep")" "$ROOT/proj"
if ha_find_project_root "/nonexistent-hf-$$/a/b" >/dev/null; then
    bad "walk no-match should fail"
else
    ok "walk no-match exits 1"
fi
# A project ends where its repository does.
mkdir -p "$ROOT/proj/engine/src" "$ROOT/proj/.git" "$ROOT/plain/a/b"; : > "$ROOT/proj/engine/.git"   # a submodule has a file there
if got=$(ha_find_project_root "$ROOT/proj/engine/src"); then bad "a repository inside the project is one of its own" "$got"; else ok "a repository inside the project is one of its own"; fi
expect_eq "the project of a folder inside it"  "$(ha_project_dir "$ROOT/proj/src/deep")" "$ROOT/proj"
expect_eq "the project's own folder"           "$(cd "$ROOT/proj" && ha_project_dir .)" "$(cd "$ROOT/proj" && pwd)"
expect_eq "a folder without a project"         "$(ha_project_dir "$ROOT/plain/a/b")" "$ROOT/plain/a/b"
# Windows-shaped path on any platform: must TERMINATE fast (fixed point), no match.
start=$(date +%s)
ha_find_project_root 'C:/no-such-drive-path/x/y' >/dev/null 2>&1 || true
ha_find_project_root 'C:\no-such\win\path' >/dev/null 2>&1 || true
end=$(date +%s)
if [ $((end - start)) -le 2 ]; then ok "windows-shaped walk terminates fast"; else bad "windows-shaped walk too slow ($((end-start))s)"; fi

# ---- engine chain: whatever engine this machine has ----
ha_json_engine_init
echo "  (engine on this machine: $HA_JSON_ENGINE)"
if [ "$HA_JSON_ENGINE" != "none" ]; then
    expect_eq "field string"   "$(printf '{"a":{"b":"v1"},"source":"compact"}' | ha_json_field a.b)" "v1"
    expect_eq "field top"      "$(printf '{"a":{"b":"v1"},"source":"compact"}' | ha_json_field source)" "compact"
    expect_eq "field bool"     "$(printf '{"is_cpp_project": true}' | ha_json_field is_cpp_project)" "true"
    expect_eq "field missing"  "$(printf '{"a":1}' | ha_json_field nope)" ""
    expect_eq "escape"         "$(printf 'a"b\\c' | ha_json_escape)" 'a\"b\\c'
    printf '{"x":1}' | ha_json_valid && ok "valid json" || bad "valid json"
    if printf 'not json' | ha_json_valid; then bad "invalid json accepted"; else ok "invalid json rejected"; fi
    multi=$(printf '{"tool_name":"Write","transcript_path":"/t/p.jsonl","session_id":"s-1"}' | ha_json_fields tool_name transcript_path session_id)
    expect_eq "fields line1"   "$(printf '%s\n' "$multi" | sed -n 1p)" "Write"
    expect_eq "fields line2"   "$(printf '%s\n' "$multi" | sed -n 2p)" "/t/p.jsonl"
    expect_eq "fields line3"   "$(printf '%s\n' "$multi" | sed -n 3p)" "s-1"
fi

# ---- windows-path payload through the field extractor (backslash unescape) ----
if [ "$HA_JSON_ENGINE" != "none" ]; then
    win=$(printf '{"tool_input":{"file_path":"C:\\\\Users\\\\x\\\\a.cpp"}}' | ha_json_field tool_input.file_path)
    expect_eq "win path extract" "$(ha_normalize_path "$win")" "C:/Users/x/a.cpp"
fi

# ---- degradation lanes via PATH shims ----
make_shims() { # $1=dir, then names... — each shim fails (simulates broken/missing tool)
    local d="$1"; shift
    local n; for n in "$@"; do printf '#!/bin/sh\nexit 127\n' > "$d/$n"; chmod +x "$d/$n"; done
}
SHIM=$(mktemp -d)
make_shims "$SHIM" python3 python py
( # subshell: engine re-detection under shimmed PATH
  PATH="$SHIM:$PATH"; unset HA_JSON_ENGINE HA_PY
  # shellcheck disable=SC1090
  . "$LIB"; ha_json_engine_init
  if command -v node >/dev/null 2>&1 && node -e 'console.log(1)' >/dev/null 2>&1; then
      [ "$HA_JSON_ENGINE" = "node" ] && echo "  OK   chain falls to node" || { echo "  FAIL chain expected node, got $HA_JSON_ENGINE"; exit 9; }
      v=$(printf '{"version":"9.9.9"}' | ha_json_field version)
      [ "$v" = "9.9.9" ] && echo "  OK   node-tier field" || { echo "  FAIL node-tier field → '$v'"; exit 9; }
  fi
) || FAIL=$((FAIL+1))
ALLSHIM=$(mktemp -d)
make_shims "$ALLSHIM" python3 python py node
( PATH="$ALLSHIM:$PATH"; unset HA_JSON_ENGINE HA_PY
  # shellcheck disable=SC1090
  . "$LIB"; ha_json_engine_init
  [ "$HA_JSON_ENGINE" = "none" ] && echo "  OK   chain exhausts to none" || { echo "  FAIL expected none, got $HA_JSON_ENGINE"; exit 9; }
  # bash tier still extracts our controlled formats:
  v=$(printf '{"version":"0.13.0"}' | ha_json_field version)
  [ "$v" = "0.13.0" ] && echo "  OK   bash-tier version" || { echo "  FAIL bash-tier version → '$v'"; exit 9; }
  c=$(printf '{"is_cpp_project": true,"build_system":"cmake"}' | ha_json_field build_system)
  [ "$c" = "cmake" ] && echo "  OK   bash-tier string" || { echo "  FAIL bash-tier string → '$c'"; exit 9; }
  b=$(printf '{"is_cpp_project": true,"build_system":"cmake"}' | ha_json_field is_cpp_project)
  [ "$b" = "true" ] && echo "  OK   bash-tier bool" || { echo "  FAIL bash-tier bool → '$b'"; exit 9; }
  e=$(printf 'x"y' | ha_json_escape)
  [ "$e" = 'x\"y' ] && echo "  OK   bash-tier escape" || { echo "  FAIL bash-tier escape → '$e'"; exit 9; }
  a=$(ha_flist_active /dev/null 2>/dev/null || true)
  [ -z "$a" ] && echo "  OK   flist degrades empty (no engine)" || { echo "  FAIL flist should be empty, got '$a'"; exit 9; }
  printf '{"x":1}' | ha_json_valid; rc=$?
  [ "$rc" -eq 2 ] && echo "  OK   ha_json_valid returns 2 (no engine)" || { echo "  FAIL ha_json_valid rc=$rc (want 2)"; exit 9; }
) || FAIL=$((FAIL+1))
rm -rf "$SHIM" "$ALLSHIM"

# ---- settings: what our commands need must not reach a program of the user's ----
settings() { env -i PATH="$PATH" bash -c '. "$1"; ha_platform_init $2; env | grep -E "^(PYTHON|GIT_)" | sort | tr "\n" " "' _ "$LIB" "$1"; }
expect_eq "a script leaves the environment alone" "$(settings '')" ""
expect_eq "a hook takes no lock and fetches nothing" "$(settings hook)" "GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 "

# ---- text outside ASCII: whole characters, whatever the locale ----
# In a C locale bash counts bytes, and "结" is three of them. That is the default of Git
# Bash, and of sessions that the desktop app starts.
for loc in C en_US.UTF-8 C.UTF-8; do
    cut=$(LC_ALL=$loc bash -c '. "$1"; ha_cut "$2" 5' _ "$LIB" 'a结算结算结算' 2>/dev/null)
    expect_eq "ha_cut counts characters ($loc)" "$cut" "a结算结算"
done
expect_eq "ha_cut leaves short text alone" "$(ha_cut 'a结算' 3)" "a结算"
if [ "$HA_JSON_ENGINE" != "none" ]; then
    # PYTHONIOENCODING stands in for the code page that Python uses on Windows.
    for enc in utf-8 cp1252 gbk; do
        expect_eq "escape reads UTF-8 ($enc)" "$(printf '"%s"' "$(printf '结—' | PYTHONIOENCODING=$enc ha_json_escape)" | node -p 'JSON.parse(require("fs").readFileSync(0,"utf8"))' 2>/dev/null)" "结—"
        expect_eq "field reads and writes UTF-8 ($enc)" "$(printf '{"a":{"b":"结—"}}' | PYTHONIOENCODING=$enc ha_json_field a.b)" "结—"
        expect_eq "fields read and write UTF-8 ($enc)" "$(printf '{"a":"x","b":"结—"}' | PYTHONIOENCODING=$enc ha_json_fields a b | tail -1)" "结—"
    done
    [ -z "$HA_PY" ] || expect_eq "inline Python reads files as UTF-8, too" "$($HA_PY -c 'import sys; print(sys.flags.utf8_mode)')" "1"
    printf '{ "features": [ {"id":"f","name":"结—","status":"in-progress"} ] }' > "$ROOT/zh.json"
    printf '{"features":["a note",{"id":"a","name":"A","status":"in-progress"}]}' > "$ROOT/odd.json"
    expect_eq "what is no feature is passed over" "$(ha_flist_active "$ROOT/odd.json")" "a: A"
    printf '{"features":[{"id":"a","name":"A","status":"in-progress"},{"id":"b","name":"B","status":"in-progress"},{"id":"c","status":"pass"}]}' > "$ROOT/two.json"
    for engine in "" node; do   # both answer the same
        [ -z "$engine" ] || command -v node >/dev/null 2>&1 || continue
        expect_eq "two at a time are both named${engine:+, with Node}" "$(HA_JSON_ENGINE=$engine ha_flist_active "$ROOT/two.json")" "2 at a time: a, b"
        for shape in '[{"id":"a","status":"in-progress"}]' '{"features":null}' '{}' '"text"'; do
            printf '%s' "$shape" > "$ROOT/shape.json"
            expect_eq "no list of features, no answer${engine:+, with Node}: $shape" "$(HA_JSON_ENGINE=$engine ha_flist_facts "$ROOT/shape.json")" ""
        done
    done
    printf '\357\273\277{"features":[{"id":"a","name":"A","status":"in-progress"}]}' > "$ROOT/odd.json"
    expect_eq "nor does the mark some Windows programs put first matter" "$(ha_flist_active "$ROOT/odd.json")" "a: A"
    ! command -v node >/dev/null 2>&1 || expect_eq "nor to Node" "$(HA_JSON_ENGINE=node ha_flist_active "$ROOT/odd.json")" "a: A"
    for broken in '{"features":[],}' '<<<<<<< HEAD' '' '{"features":{"a":1}}'; do
        printf '%s' "$broken" > "$ROOT/broken.json"
        expect_eq "a broken ledger has no answer: '$broken'" "$(ha_flist_active "$ROOT/broken.json")" ""
    done
    expect_eq "the active feature's name is read as UTF-8" "$(PYTHONIOENCODING=cp1252 ha_flist_active "$ROOT/zh.json")" "f: 结—"
    # Python would keep it as a lone surrogate, which is not valid Unicode.
    broken=$(printf 'x\346\227' | LC_ALL=C ha_json_escape)
    case "$broken" in *'\ud'[c-f]*) bad "half a character becomes a lone surrogate" "$broken" ;; *) ok "half a character does not become a lone surrogate" ;; esac
fi

# ---- mtime ----
t=$(ha_mtime "$LIB")
case "$t" in (*[!0-9]*|'') bad "ha_mtime numeric" "$t" ;; (*) ok "ha_mtime numeric" ;; esac

# ---- ha_code_state: has any file changed since the last look? ----
# A stand-in for mktemp shows what is created: the one of macOS ignores TMPDIR.
mkdir "$ROOT/tmp" "$ROOT/bin"
printf '#!/bin/sh\nexec "%s" -d "%s/tmp/XXXXXX"\n' "$(command -v mktemp)" "$ROOT" > "$ROOT/bin/mktemp"; chmod +x "$ROOT/bin/mktemp"
G="$ROOT/tree"; mkdir -p "$G/src"
g() { git -C "$G" -c user.name=t -c user.email=t@e.com "$@"; }
state() { PATH="$ROOT/bin:$PATH" ha_code_state "$G"; }
prev=""
differs() { local now; now=$(state); if [ -n "$now" ] && [ "$now" != "$prev" ]; then ok "$1"; else bad "$1" "$now"; fi; prev=$now; }
same()    { local now; now=$(state); if [ -n "$now" ] && [ "$now" = "$prev" ]; then ok "$1"; else bad "$1" "$now"; fi; prev=$now; }
g init -q; printf 'one\n' > "$G/src/a.c"; printf '*.log\n' > "$G/.gitignore"
differs "before the first commit"
g add -A; same "staging changes no file"; g commit -qm base; same "nor does committing"
printf 'two\n' > "$G/src/a.c";    differs "an edit"
printf 'six\n' > "$G/src/a.c";    differs "an edit that keeps the size"
printf 'new\n' > "$G/src/b 新.c"; differs "a new file"
printf 'nEw\n' > "$G/src/b 新.c"; differs "an edit of a file git does not track yet"
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) : ;; *) chmod +x "$G/src/b 新.c"; differs "a change of permissions" ;; esac
chmod 000 "$G/src/b 新.c"; prev=$(state); printf 'ten\n' > "$G/src/a.c"; differs "an edit next to a file that cannot be read"; chmod 644 "$G/src/b 新.c"
rm "$G/src/b 新.c"; prev=$(state); rm "$G/src/a.c"; differs "a deletion"
g checkout -q -- src/a.c; g add -A; prev=$(state)
printf 'x\n' > "$G/debug.log"; mkdir -p "$G/.harness-anchor" "$G/sub/.harness-anchor"
printf 'x\n' > "$G/.harness-anchor/fail-1.tsv"; printf 'x\n' > "$G/sub/.harness-anchor/fail-1.tsv"
same "ignored files and our own logs"
printf 'x\n' > "$G/src/c.c"; prev=$(state)
if [ "$(ha_code_state "$G/src")" = "$prev" ]; then ok "asked from a subdirectory"; else bad "asked from a subdirectory"; fi
if ln -s . "$G/self" 2>/dev/null && [ -L "$G/self" ]; then differs "a link back to the repository itself"; rm "$G/self"; else rm -rf "$G/self"; fi

# It asks for names and facts and reads no file: a filter such as git-lfs must not run,
# also right after a checkout, and the repository stays as it was.
printf '*.bin filter=probe\n' > "$G/.gitattributes"; printf 'b\n' > "$G/d.bin"; g add -A; g commit -qm bin
g config filter.probe.clean "sh -c 'touch \"$ROOT/filter-ran\"; cat'"; rm "$G/d.bin"; g checkout -q -- d.bin
cp "$G/.git/index" "$ROOT/index-before"; objects=$(find "$G/.git" -type f | wc -l); prev=$(state)
printf 'changed\n' > "$G/d.bin"; differs "a file with a filter"
if [ -e "$ROOT/filter-ran" ]; then bad "the filter ran"; else ok "without running the filter"; fi
if cmp -s "$ROOT/index-before" "$G/.git/index"; then ok "the user's index is left alone"; else bad "the user's index is left alone"; fi
expect_eq "nothing is written to the repository" "$(find "$G/.git" -type f | wc -l)" "$objects"

# Where it cannot see everything, it says so by saying nothing.
expect_eq "no telling outside git" "$(ha_code_state "$ROOT/proj")" ""
expect_eq "no telling with too many files" "$(HA_MAX_FILES=3 ha_code_state "$G")" ""
expect_eq "no telling if the home directory is the repository" "$(HOME="$G" ha_code_state "$G/src")" ""
mkdir "$ROOT/lib"; echo l > "$ROOT/lib/l.c"
git -C "$ROOT/lib" init -q; git -C "$ROOT/lib" add -A; git -C "$ROOT/lib" -c user.name=t -c user.email=t@e.com commit -qm l
cp -R "$ROOT/lib" "$G/nested"; expect_eq "no telling with another repository inside" "$(state)" ""; rm -rf "$G/nested"
g -c protocol.file.allow=always submodule --quiet add "$ROOT/lib" vendored >/dev/null 2>&1; g commit -qm sub
expect_eq "nor with a submodule" "$(state)" ""
expect_eq "no temporary files stay behind" "$(ls "$ROOT/tmp")" ""

# ---- ha_commits_behind: how far the work has moved past a file ----
R="$ROOT/behind"; mkdir -p "$R/web" "$R/api"
now=1700000000   # a minute passes with every command
r() { now=$((now + 60)); GIT_COMMITTER_DATE="@${at:-$now} +0000" git -C "$R" -c user.name=t -c user.email=t@e.com "$@"; }
work() { echo "$RANDOM$RANDOM" >> "$R/$1/work.c"; r add -A -- "$1/work.c"; r commit -qm "$1"; }
r init -q; echo h > "$R/web/h.md"; r add -A; r commit -qm handoff
expect_eq "just committed"                  "$(ha_commits_behind "$R/web" h.md)" "0"
work web; work web; expect_eq "two commits later" "$(ha_commits_behind "$R/web" h.md)" "2"
work api; work api; work api
expect_eq "commits to another project in the repository do not count" "$(ha_commits_behind "$R/web" h.md)" "2"
r config log.showSignature true; expect_eq "whatever git log is set to show" "$(ha_commits_behind "$R/web" h.md)" "2"
r checkout -q -b side; echo h1 > "$R/web/h.md"; r commit -qam handoff; work web; r checkout -q -; r merge -q --no-ff -m merge side
expect_eq "written on a branch, and merged with what came after it" "$(ha_commits_behind "$R/web" h.md)" "1"
work api; work api; work api
expect_eq "older than it looks back, so there is no telling" "$(HA_MAX_COMMITS=3 ha_commits_behind "$R/web" h.md)" ""
expect_eq "just within reach" "$(HA_MAX_COMMITS=6 ha_commits_behind "$R/web" h.md)" "1"
echo h2 > "$R/web/h.md";                      expect_eq "rewritten a moment ago, not committed" "$(ha_commits_behind "$R/web" h.md)" "0"
touch -t 202001010000 "$R/web/h.md";          expect_eq "rewritten long ago, never committed"   "$(ha_commits_behind "$R/web" h.md)" "5"
expect_eq "and that is out of reach, too"     "$(HA_MAX_COMMITS=3 ha_commits_behind "$R/web" h.md)" ""
echo ig.md > "$R/web/.gitignore"; echo x > "$R/web/ig.md"; touch -t 202001010000 "$R/web/ig.md"
expect_eq "a file git ignores, by its time"   "$(ha_commits_behind "$R/web" ig.md)" "5"
if ln -s ../h-real.md "$R/web/link.md" 2>/dev/null && [ -L "$R/web/link.md" ]; then
    echo x > "$R/h-real.md"; expect_eq "a link, by the time of its target" "$(ha_commits_behind "$R/web" link.md)" "0"
fi
git clone -q --depth 1 "file://$R" "$ROOT/shallow" 2>/dev/null
expect_eq "a shallow clone cannot tell"       "$(ha_commits_behind "$ROOT/shallow/web" h.md)" ""
R="$ROOT/second"; mkdir "$R"; r init -q; echo h > "$R/h.md"
work_at() { echo "$1" >> "$R/work.c"; r add work.c; at=$1 r commit -qm work; }
work_at 1700000000; TZ=UTC0 touch -t 202311142213.20 "$R/h.md"
expect_eq "written in the same second as the last commit" "$(ha_commits_behind "$R" h.md)" "0"
work_at 1700000001; expect_eq "and a commit one second later" "$(ha_commits_behind "$R" h.md)" "1"
expect_eq "nor can a folder outside git"      "$(ha_commits_behind "$ROOT/proj" feature_list.json)" ""

# ---- ha_next_action: the one line of a handoff that matters ----
H="$ROOT/handoff.md"
next_is() { cat > "$H"; expect_eq "$1" "$(ha_next_action "$H")" "$2"; }
next_is "its own section, first" "Wire the renderer into the CLI." <<'MD'
# Session Handoff

**Last updated**: 2026-12-01

## Next action

<!-- The ONE concrete thing
to do first. -->

Wire the renderer into the CLI.

## In flight
- something else
MD
next_is "the section name used until v0.18.1" "Run the migration, then drop the old table." <<'MD'
# Session Handoff

> Single-page "what's the state of work right now" for the next agent.

**Active feature**: db

## What's in flight
- the migration

## Open question / next-session first action
<!-- The ONE concrete thing the next session should do first -->
- Run the migration, then drop
  the old table.
- A second item that is not the next action.
MD
next_is "the title does not count" "Add the cart page." <<'MD'
# Session Handoff — Next.js shop

**Active feature**: cart

## Next action
Add the cart page.
MD
next_is "nor does a heading that only mentions the next agent" "Finish the parser." <<'MD'
# Session Handoff

## What the next agent must NOT touch
- the payments table

## Next steps
1. Finish the parser.
2. Write the docs.
MD
next_is "a heading that opens with the words goes first" "Wire the cart." <<'MD'
## Risks for the next step
Never touch payments.

## Status and next steps
Nothing is broken.

## ➡️ 1. Next action
Wire the cart.
MD
next_is "a heading that ends with them, if there is no better one" "Write the docs." <<'MD'
## Risks for the next step
Never touch payments.

## Status / next steps
Write the docs.
MD
next_is "a Chinese heading for what not to do" "把渲染器接入命令行。" <<'MD'
## 接下来不要动的文件
- payments.py

## 二、下一步
- 把渲染器接入命令行。
MD
next_is "steps as headings of their own" "Wire the cart" <<'MD'
# Session Handoff

## Next steps

### 1. Wire the cart
Start with the button.

### 2. Test it
MD
next_is "what's next" "Ship it." <<'MD'
## What's next?
Ship it.
MD
next_is "a Chinese heading" "把渲染器接入命令行。" <<'MD'
# 交接

## 下一步
- 把渲染器接入命令行。
MD
next_is "a line instead of a section" "implement the parser" <<'MD'
# Session Handoff
Active feature: feat-1
**Next action:** implement the parser
MD
next_is "a template nobody filled in" "" <<'MD'
# Session Handoff

## Next action

<!-- The ONE concrete thing to do first. -->

## In flight
MD
next_is "no word about what is next" "" <<'MD'
# Session Handoff
Everything works.
MD
{ printf '## Next action\n'; printf 'w%.0s' $(seq 1 900); echo; } > "$H"
expect_eq "cut to 300 characters" "$(ha_next_action "$H" | wc -c | tr -d ' ')" "300"
{ printf '## Next action\n'; printf '结%.0s' $(seq 1 900); echo; } > "$H"
expect_eq "characters, not bytes, in any locale" "$(LC_ALL=C ha_next_action "$H" | wc -c | tr -d ' ')" "900"
expect_eq "no such file" "$(ha_next_action "$ROOT/none.md")" ""

echo ""; echo " Pass: $PASS  Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
