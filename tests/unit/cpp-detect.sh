#!/usr/bin/env bash
# cpp-detect.sh — What scripts/cpp-detect.sh takes for a C/C++ project, and where it looks.
# And that compile_commands.json is found in the same folders everywhere: by that script and
# by the lint script that /cpp-init writes. What the skill says about it is what they do.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/p/scripts"
printf '#!/bin/sh\necho "x.cpp:1:1: warning: called with $* [stub]"\n' > "$T/bin/clang-tidy"; chmod +x "$T/bin/clang-tidy"
cp "$ROOT/templates/cpp/lint.sh.tpl" "$T/p/scripts/lint.sh"
printf 'cmake_minimum_required(VERSION 3.20)\nproject(x CXX)\n' > "$T/p/CMakeLists.txt"
echo 'int main() {}' > "$T/p/x.cpp"; echo '{"features":[]}' > "$T/p/feature_list.json"
git -C "$T/p" init -q; git -C "$T/p" add -A

# "in the project root, `.build/`, `build/` and `builddir/`"
folders=$(grep 'look for it in the project root' "$ROOT/skills/cpp-build-systems/SKILL.md" | sed 's/\. A link.*//' | grep -oE '`[^`]+/`' | tr -d '`/')
[ "$(grep -c . <<< "$folders")" -ge 3 ] && ok "the skill names $(paste -sd ' ' - <<< "$folders")" || bad "cannot read the folders from the skill: '$folders'"

for d in "" $folders; do
    at="$T/p${d:+/$d}"; mkdir -p "$at"; echo '[]' > "$at/compile_commands.json"
    name="${d:+$d/}compile_commands.json"
    out=$(bash "$ROOT/scripts/cpp-detect.sh" --target "$T/p")
    if grep -qF "\"compile_commands\": \"$name\"" <<< "$out"; then ok "cpp-detect.sh finds $name"; else bad "cpp-detect.sh does not find $name"; fi
    out=$(cd "$T/p" && PATH="$T/bin:$PATH" bash scripts/lint.sh x.cpp 2>&1)
    if grep -qE -- "-p ${d:-\.} " <<< "$out"; then ok "lint.sh finds $name"; else bad "lint.sh does not find $name"; fi
    rm "$at/compile_commands.json"
done

# ---- which folder ----
is() { # <what> <folder> <text in the answer>...
    local out="" what="$1" at="$2" t="" missing=""; shift 2
    out=$(bash "$ROOT/scripts/cpp-detect.sh" --target "$at" | tr -d ' \n')
    for t; do [[ "$out" == *"$t"* ]] || missing="$missing $t"; done
    if [ -z "$missing" ]; then ok "$what"; else bad "$what: no$missing in $out"; fi
}
W="$T/way"; mkdir -p "$W/docs/deep" "$W/web/src"; W=$(cd "$W" && pwd); git -C "$W" init -q
printf 'cmake_minimum_required(VERSION 3.20)\nproject(w CXX)\n' > "$W/CMakeLists.txt"
is "from a folder below, the build file above is found" "$W/docs/deep" '"is_cpp_project":true' '"build_system":"cmake"' "\"folder\":\"$W\""
echo '{}' > "$W/web/feature_list.json"
is "but not across the border of a project" "$W/web/src" '"is_cpp_project":false'
git init -q "$W/docs/theme"
is "nor of a repository" "$W/docs/theme" '"is_cpp_project":false'

# The folder of the project() call, not that of a part of the build, or of what a build has made.
mkdir -p "$W/src/net" "$W/build"; echo 'add_library(n n.cpp)' | tee "$W/src/CMakeLists.txt" > "$W/src/net/CMakeLists.txt"; echo 'all:' > "$W/build/Makefile"
for at in src/net build; do is "CMake: from $at/ the project is found" "$W/$at" '"is_cpp_project":true' "\"folder\":\"$W\""; done
N="$T/meson"; mkdir -p "$N/src"; N=$(cd "$N" && pwd); git init -q "$N"; echo "project('n', 'cpp')" > "$N/meson.build"; echo "lib = library('n', 'n.cpp')" > "$N/src/meson.build"
is "Meson: from src/ as well" "$N/src" '"build_system":"meson"' "\"folder\":\"$N\""
B="$T/bazel"; mkdir -p "$B/services/auth/server/impl"; B=$(cd "$B" && pwd); git init -q "$B"; echo 'module(name = "b")' > "$B/MODULE.bazel"; echo 'cc_library(name = "a")' > "$B/services/auth/BUILD.bazel"
echo 'int main() {}' > "$B/services/auth/server/impl/main.cc"; git -C "$B" add -A
is "Bazel: from a package, and with sources far down" "$B/services/auth" '"is_cpp_project":true' "\"folder\":\"$B\""
K="$T/make"; mkdir -p "$K/src"; K=$(cd "$K" && pwd); git init -q "$K"; echo 'all:' | tee "$K/Makefile" > "$K/src/Makefile"; echo 'int main() {}' > "$K/src/x.c"
is "Make: the topmost, because one Makefile calls the others" "$K/src" '"build_system":"make"' "\"folder\":\"$K\""

mkdir -p "$T/home/notes"; echo 'all:' > "$T/home/Makefile"; echo 'int main() {}' > "$T/home/x.c"
is "outside a repository and a project, nothing above counts" "$T/home/notes" '"is_cpp_project":false'

# ---- a build file that other languages use as well ----
for f in Makefile BUILD.bazel; do
    mkdir "$T/$f"; echo 'all:' > "$T/$f/$f"; echo 'print(1)' > "$T/$f/main.py"
    is "a $f alone does not make a C/C++ project" "$T/$f" '"is_cpp_project":false'
    echo 'int main() {}' > "$T/$f/main.c"
    is "a $f and a C file do" "$T/$f" '"is_cpp_project":true'
done

# ---- C files that are not the project's own ----
J="$T/js"; mkdir -p "$J/node_modules/nan" "$J/ios"; git init -q "$J"; echo node_modules/ > "$J/.gitignore"; echo 'test:' > "$J/Makefile"
echo '//' | tee "$J/node_modules/nan/nan.h" "$J/node_modules/nan/nan.c" > "$J/ios/App-Bridging-Header.h"
is "what git ignores does not count, nor does a header alone" "$J" '"is_cpp_project":false'
mkdir "$J/.deps"; echo x > "$J/.deps/a.c"; echo .deps/ >> "$J/.gitignore"; is "whatever the folder is called" "$J" '"is_cpp_project":false'
mkdir -p "$J/testdata" "$J/third_party/zlib"; echo x | tee "$J/testdata/a.c" > "$J/third_party/zlib/zlib.c"
is "nor do test data and what others have written" "$J" '"is_cpp_project":false'
echo x > "$J/calc.hpp"; is "a header of C++ does" "$J" '"is_cpp_project":true'
echo "project('notes', version: '1.0')" > "$J/meson.build"; rm "$J/calc.hpp"; is "a Meson project without a compiler" "$J" '"is_cpp_project":false'
echo "project('notes', ['c', 'cython'])" > "$J/meson.build"; is "and one with C" "$J" '"is_cpp_project":true'
printf "project('notes (2)')\nadd_languages('cpp')\n" > "$J/meson.build"; echo x > "$J/app.cc"; is "or with a source, wherever it names the language" "$J" '"is_cpp_project":true'; rm "$J/meson.build" "$J/app.cc"
printf 'project(sim\n  VERSION 1.0\n  LANGUAGES Fortran)\n' > "$J/CMakeLists.txt"; is "CMake for Fortran" "$J" '"is_cpp_project":false'
printf 'project(sim Fortran CXX)\n' > "$J/CMakeLists.txt"; is "and for both" "$J" '"is_cpp_project":true'
printf 'project(sim)\n' > "$J/CMakeLists.txt"; is "by itself CMake takes C and C++, also before there is a source" "$J" '"is_cpp_project":true'

# ---- a style that is above the build file ----
mkdir "$J/native"; mv "$J/CMakeLists.txt" "$J/native/"; touch "$J/.clang-format"
is "a .clang-format above holds here as well" "$J/native" '"has_clang_format":true' '"has_clang_tidy":false'

echo ""
echo "cpp-detect: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
