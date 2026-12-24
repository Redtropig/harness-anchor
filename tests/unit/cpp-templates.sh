#!/usr/bin/env bash
# The scripts that /cpp-init writes, run in a real project: templates/cpp/cmake-init.sh.tpl,
# meson-init.sh.tpl and sanitizer-build.sh.tpl. A sanitizer build that is green although
# nothing was sanitized is worse than none.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: '$2', expected '$3'${4:+: $(tail -4 <<< "$4" | tr '\n' '|' | cut -c1-400)}"; fi; }

# With no number, make starts a compiler for every file at once.
if grep -nE -- ' (-j|--parallel)( *$| +[^"0-9])' "$ROOT"/templates/cpp/*.tpl; then bad "a build without a limit"; else ok "every build has a limit on how much runs at once"; fi

case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) echo "  SKIP the builds: they take minutes here"; exit "$FAIL" ;; esac
if ! command -v cmake >/dev/null 2>&1 || ! command -v c++ >/dev/null 2>&1; then echo "  SKIP the builds: they need cmake and a compiler"; exit "$FAIL"; fi

T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
unset CMAKE_GENERATOR CC CXX ASAN_OPTIONS UBSAN_OPTIONS
project() { # <folder> <line for CMakeLists.txt> <body of main>
    mkdir -p "$T/$1"; git -C "$T/$1" init -q
    printf 'cmake_minimum_required(VERSION 3.20)\nproject(x CXX)\n%s\nadd_executable(app app.cpp)\n' "$2" > "$T/$1/CMakeLists.txt"
    [ "$1" = untested ] || printf 'enable_testing()\nadd_test(NAME app COMMAND app)\n' >> "$T/$1/CMakeLists.txt"
    printf 'int main(int argc, char**) { %s }\n' "$3" > "$T/$1/app.cpp"
    echo '{ "features": [] }' > "$T/$1/feature_list.json"
    bash "$ROOT/scripts/scaffold.sh" --target "$T/$1" --cpp > /dev/null
    git -C "$T/$1" add -A
}
UAF='int* p = new int(argc); delete p; return *p == 0 ? 1 : 0;'
build() { (cd "$T/$1" && bash scripts/sanitizer-build.sh "${@:2}" 2>&1); }
in_background() { local name="$1"; shift; { "$@" > "$T/$name.out"; echo $? > "$T/$name.rc"; } & }

project "a clean one" "" 'return argc > 9;'
project uaf "" "$UAF"
project ub "" 'int x = 2147483647; x += argc; return x == 0;'
project lost 'set(CMAKE_CXX_FLAGS "-Wall")' "$UAF"
project untested "" 'return argc > 9;'
project other 'set(CMAKE_CXX_FLAGS "-fsanitize=undefined")' "$UAF"
project broken "" 'return nothing;'
project race 'find_package(Threads REQUIRED)' 'return argc > 9;'
cat > "$T/race/app.cpp" <<'CPP'
#include <thread>
int shared = 0;
int main() { std::thread a([] { for (int i = 0; i < 1000; i++) shared++; }), b([] { for (int i = 0; i < 1000; i++) shared++; }); a.join(); b.join(); return 0; }
CPP
echo 'target_link_libraries(app Threads::Threads)' >> "$T/race/CMakeLists.txt"

in_background clean build "a clean one"; in_background uaf build uaf; in_background ub build ub; in_background lost build lost; in_background untested build untested; in_background race build race thread; in_background other build other; in_background broken build broken; wait
of() { cat "$T/$1.rc"; }
is "nothing wrong: exit 0" "$(of clean)" 0 "$(cat "$T/clean.out")"
is "a use after free fails its test" "$([ "$(of uaf)" -ne 0 ] && grep -c 'heap-use-after-free' "$T/uaf.out" | sed 's/^[1-9].*/found/')" found "$(cat "$T/uaf.out")"
is "a signed overflow, too, which UBSan by itself only prints" "$([ "$(of ub)" -ne 0 ] && grep -c 'signed integer overflow' "$T/ub.out" | sed 's/^[1-9].*/found/')" found "$(cat "$T/ub.out")"
is "a project that sets the flags itself loses ours: exit 2, not green" "$(of lost)" 2 "$(cat "$T/lost.out")"
is "nor is it enough that the project turns on another sanitizer" "$(of other)" 2 "$(cat "$T/other.out")"
is "no test: exit 2, not green" "$(of untested)" 2 "$(cat "$T/untested.out")"
is "a build that fails says something about the code: not 2, which make would end with" "$(of broken)" 1 "$(cat "$T/broken.out")"
if grep -q 'unsupported option\|cannot find.*tsan' "$T/race.out"; then echo "  SKIP a data race: this compiler has no TSan"
else is "a data race, with TSan" "$([ "$(of race)" -ne 0 ] && grep -c 'data race' "$T/race.out" | sed 's/^[1-9].*/found/')" found "$(cat "$T/race.out")"; fi

# ---- init.sh ----
P="$T/a clean one"
init() { out=$(cd "$P" && bash init.sh 2>&1); rc=$?; }
init; is "init.sh: ready" "$rc" 0 "$out"; is "it configures, and does not build" "$(find "$P/.build" -name app -type f -not -path '*/asan/*' | wc -l | tr -d ' ')" 0
if [ -L "$P/compile_commands.json" ] && grep -q app.cpp "$P/compile_commands.json"; then ok "with a link to compile_commands.json"; else bad "no compile_commands.json"; fi
is "git does not see the build folder" "$(git -C "$P" status --porcelain | grep -c '\.build')" 0
init; is "a second time" "$rc" 0 "$out"
rm "$P/compile_commands.json"; echo '["mine"]' > "$P/compile_commands.json"; init
is "a compile_commands.json of the user's own stays" "$(cat "$P/compile_commands.json")" '["mine"]'
echo 'find_package(NoSuchThing REQUIRED)' >> "$P/CMakeLists.txt"; init
is "a dependency that is missing" "$rc" 1; if [[ "$out" == *MISSING*init.log* ]]; then ok "with the place of the log"; else bad "$out"; fi
# Below the folder with the state files, where a C/C++ part of a larger project is.
mkdir -p "$T/mono/native"; git -C "$T/mono" init -q; echo '{ "features": [] }' > "$T/mono/feature_list.json"; cp "$T/untested/CMakeLists.txt" "$T/untested/app.cpp" "$T/mono/native/"; echo 'BasedOnStyle: Google' > "$T/mono/.clang-format"
bash "$ROOT/scripts/scaffold.sh" --target "$T/mono/native" --cpp > "$T/mono.out"; P="$T/mono/native"; init
is "below the project's folder init.sh can pass, too" "$rc" 0 "$out"
is "nor does git see its build folder" "$(git -C "$T/mono" status --porcelain --untracked-files=all | grep -c '\.build/')" 0
if [ ! -e "$P/.clang-format" ] && grep -q '^note: .*/.clang-format' "$T/mono.out"; then ok "and the project's own style is not overridden"; else bad "$(cat "$T/mono.out")"; fi
# Meson is seldom installed. A stand-in shows what the script makes of its answers.
mkdir "$T/bin" "$T/meson"; printf '#!/bin/sh\n' > "$T/bin/ninja"; chmod +x "$T/bin/ninja"
printf '#!/bin/sh\n[ "$*" = "setup builddir" ] && [ ! -e missing ] || { echo "ERROR: a dependency is missing"; exit 1; }\nmkdir -p builddir && echo "[]" > builddir/compile_commands.json\n' > "$T/bin/meson"; chmod +x "$T/bin/meson"
P="$T/meson"; git -C "$P" init -q; echo "project('m', 'cpp')" > "$P/meson.build"; echo '{ "features": [] }' > "$P/feature_list.json"; bash "$ROOT/scripts/scaffold.sh" --target "$P" --cpp > /dev/null
PATH="$T/bin:$PATH" init; is "Meson: init.sh sets the build folder up and makes the link" "$rc $(readlink "$P/compile_commands.json")" "0 builddir/compile_commands.json" "$out"
touch "$P/missing"; PATH="$T/bin:$PATH" init; is "and says so if that fails" "$rc $(grep -c 'MISSING: a project that can be set up' <<< "$out")" "1 1" "$out"

# ---- what the .clang-tidy lets through: findings in the project's own headers ----
# Not one of the static analyzer. Those are shown whatever HeaderFilterRegex says, if their path goes through the source.
if command -v clang-tidy >/dev/null 2>&1; then
    printf '#include "h.hpp"\nint main() { return f(); }\n' > "$T/uaf/app.cpp"; printf '#pragma once\ninline int f(int v = 1) { if (v) return 1; else return 2; }\n' > "$T/uaf/h.hpp"
    (cd "$T/uaf" && bash init.sh > /dev/null; bash scripts/lint.sh app.cpp) > "$T/tidy.out" 2>&1; is "a finding in a header is shown, and lint.sh fails" "$? $(grep -c 'h\.hpp:.*readability-else-after-return' "$T/tidy.out" | sed 's/^[1-9].*/shown/')" "1 shown" "$(cat "$T/tidy.out")"
else echo "  SKIP findings in headers: clang-tidy not on PATH"; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
