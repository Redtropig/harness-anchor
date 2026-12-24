#!/usr/bin/env bash
# cpp-detect.sh — Detect C/C++ project type and emit JSON to stdout.
#
# Usage:
#   bash cpp-detect.sh [--target <dir>]     any folder of the project
#
# Output: JSON with the folder of the build file, build_system, build_file, compile_commands
# path, config files, etc.
# Exit code: always 0 (this is detection, not validation).

set -uo pipefail

# shellcheck disable=SC1091
. "$(dirname "$0")/lib/portable.sh" || exit 0
TARGET="${1:-}"
if [ "$TARGET" = "--target" ] && [ -n "${2:-}" ]; then
    TARGET="$2"
fi
if [ -z "$TARGET" ]; then
    TARGET="$(pwd)"
fi

TARGET=$(ha_build_dir "$TARGET" || printf '%s' "$TARGET")
cd "$TARGET" 2>/dev/null || { echo '{"error":"cannot cd to target","is_cpp_project":false}'; exit 0; }

# ---- detect build system ----
build_system="unknown"
build_file=""
if   [ -f CMakeLists.txt ]; then build_system="cmake";  build_file="CMakeLists.txt"
elif [ -f meson.build ];    then build_system="meson";  build_file="meson.build"
elif [ -f BUILD.bazel ] || [ -f BUILD ] || [ -f WORKSPACE ] || [ -f MODULE.bazel ]; then
    build_system="bazel"
    for f in BUILD.bazel BUILD MODULE.bazel WORKSPACE; do
        if [ -f "$f" ]; then build_file="$f"; break; fi
    done
elif [ -f Makefile ] || [ -f makefile ] || [ -f GNUmakefile ]; then
    build_system="make"
    for f in Makefile makefile GNUmakefile; do
        if [ -f "$f" ]; then build_file="$f"; break; fi
    done
fi

# ---- is it C or C++ that is built here? ----
# CMake and Meson name the languages in the call of project(). Without any, CMake takes C and
# C++. Meson takes none, but can add them later, and Make and Bazel say nothing. So there a
# source has to be there: one that git does not ignore, and that is not test data, an example, or
# somebody else's. A .h alone can belong to Swift or Objective-C.
own_sources() {
    if git rev-parse --git-dir >/dev/null 2>&1; then git ls-files --cached --others --exclude-standard
    else find . -maxdepth 6 -type f 2>/dev/null | sed 's,^\./,,'; fi |
        grep -vE '(^|/)(node_modules|vendor|third_party|external|testdata|fixtures|examples?|docs?)/' |
        grep -iE '\.(c|cc|cpp|cxx|c\+\+|cppm|ixx|cu|hpp|hh|hxx|inl)$'
}
languages() { # of the first project() in $1, on one line
    tr '\n' ' ' < "$1" | grep -oiE 'project[[:space:]]*\([^)]*\)' | head -1
}
has_cpp_sources=false
[ -z "$(own_sources | head -1)" ] || has_cpp_sources=true
is_cpp="$has_cpp_sources"
case "$build_system" in
    cmake)
        named=$(languages CMakeLists.txt)
        if grep -qE '[[:space:]](C|CXX|CUDA|HIP|OBJC|OBJCXX)[[:space:])]' <<< "$named" ||
           ! grep -qE '[[:space:]](Fortran|Swift|CSharp|Java|NONE)[[:space:])]' <<< "$named"; then is_cpp=true; fi ;;
    meson)
        if grep -qE "['\"](c|cpp|cuda|objc|objcpp)['\"]" <<< "$(languages meson.build)"; then is_cpp=true; fi ;;
    unknown)
        is_cpp=false ;;
esac
if [ "$is_cpp" = false ]; then
    printf '{"is_cpp_project":false,"build_system":"%s","build_file":null,"has_cpp_sources":%s}\n' "$build_system" "$has_cpp_sources"
    exit 0
fi

# ---- find compile_commands.json ----
compile_commands_path="null"
for candidate in compile_commands.json .build/compile_commands.json build/compile_commands.json builddir/compile_commands.json out/compile_commands.json; do
    if [ -f "$candidate" ]; then
        compile_commands_path="\"$candidate\""
        break
    fi
done

# ---- detect config files ----
# The tools take the nearest one going up, so one at the top of the repository holds here as well.
has_clang_format=false; [ -z "$(ha_above .clang-format)" ] || has_clang_format=true
has_clang_tidy=false;   [ -z "$(ha_above .clang-tidy)" ]   || has_clang_tidy=true

# ---- guess C++ standard (CMake-only heuristic) ----
standard="unknown"
if [ "$build_system" = "cmake" ] && [ -f CMakeLists.txt ]; then
    std_match=$(grep -oE 'CXX_STANDARD[[:space:]]+(11|14|17|20|23|26)' CMakeLists.txt 2>/dev/null | head -1 | awk '{print $NF}')
    if [ -n "$std_match" ]; then
        standard="c++$std_match"
    fi
fi

# ---- emit JSON ----
[ -z "$build_file" ] && build_file_json="null" || build_file_json="\"$build_file\""

cat <<EOF
{
  "is_cpp_project": true,
  "folder": "$(pwd | sed 's/[\\"]/\\&/g')",
  "build_system": "$build_system",
  "build_file": $build_file_json,
  "compile_commands": $compile_commands_path,
  "has_clang_format": $has_clang_format,
  "has_clang_tidy": $has_clang_tidy,
  "has_cpp_sources": $has_cpp_sources,
  "standard": "$standard"
}
EOF

exit 0
