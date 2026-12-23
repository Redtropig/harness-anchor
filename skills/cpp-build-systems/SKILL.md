---
name: cpp-build-systems
description: Use in C/C++ projects for build configure/errors, compile_commands.json generation, or selecting CMake/Meson/Make/Bazel commands.
---

# C/C++ builds

## compile_commands.json

clang-tidy, clangd and include-what-you-use need this file to know how each source is compiled. Without it they guess and report nonsense. So every C/C++ project should produce it:

| Build system | How |
|---|---|
| CMake | `set(CMAKE_EXPORT_COMPILE_COMMANDS ON)`, or `-DCMAKE_EXPORT_COMPILE_COMMANDS=ON`. Only the Makefile and Ninja generators write it; Visual Studio's do not |
| Meson | Writes it into the build directory by itself |
| Make | `bear -- make`, or `compiledb make` |
| Bazel | Needs a rule in the workspace, such as hedron_compile_commands. Propose it, do not add it unasked |

- The plugin and its scripts look for it in the project root, `.build/`, `build/` and `builddir/`. A link in the root serves the tools that look nowhere else.
- A source file added after the last configure step is not in it. Configure again.
- Headers are never in it. The tools borrow the flags of a related source.

`bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-detect.sh" --target .` prints the build system, the standard and which of these files exist.

## When a build breaks

- Start with the first error. The later ones are often its consequences.
- Read what the linker is missing and look for its definition. Common causes: the source is not in the target, the library is not linked, or the definition differs from the declaration in a type or in `const`, which compiles and never links.
- A build that worked yesterday: compare with `git log` and `git diff` before you theorise, and suspect a stale build directory.
- A missing system header is a package to install and not a path to invent.
- Say that it is fixed when a build from the state you hand over has succeeded.
- If two attempts at the same error have failed, your idea of the cause is probably wrong. Read the log again from the top without it, or give the log to a subagent that does not know it.

## Several configurations

Debug, release and each sanitizer get their own directory, such as `.build/debug` and `.build/asan`. Flags that change within one directory leave objects of both kinds behind.
