---
name: cpp-static-analysis
description: Use in C/C++ projects when reviewing changes or hunting bugs. Runs clang-tidy/cppcheck/IWYU. Needs compile_commands.json. Changed lines only.
---

# Static analysis for C/C++

| Tool | Good at | Needs |
|---|---|---|
| clang-tidy | bugs, performance, modernising, style; includes the Clang Static Analyzer as `clang-analyzer-*` | `compile_commands.json` |
| cppcheck | a second opinion from another engine, quick | nothing |
| include-what-you-use | includes; expect false positives | `compile_commands.json` |
| `gcc -fanalyzer` | paths through C code. GCC 16 copes with simple C++ and not with production code | the compiler you have |

Look at what you have changed, not at the whole code base:

```bash
clang-tidy -p .build --quiet src/changed.cpp
bash scripts/lint.sh src/changed.cpp          # if /harness-anchor:cpp-init has added it
git diff -U0 main | clang-tidy-diff.py -p1 -path .build   # not on PATH: share/clang/ in Homebrew's LLVM, clang-tidy-diff-<version>.py on Debian
```

clang-tidy itself ends with 0 also when it has warnings to show. `scripts/lint.sh` ends with 1 then.

After each edit, Claude Code can pass on what clangd says about the file: compiler errors, and many of the checks in `.clang-tidy`. Not `clang-analyzer-*` and not `bugprone-use-after-move` (tried with clangd 21 and 23, 2026-12-23), so if it says nothing, that does not replace the commands above. It takes `clangd` on PATH, a `compile_commands.json`, and Anthropic's plugin `clangd-lsp`, which only the user can install: `/plugin install clangd-lsp@claude-plugins-official`.

## When the output cannot be trusted

If a header is "not found", or any line says `clang-diagnostic-error`, the file was only half parsed, and every other finding from it is suspect. Fix that first.

- **macOS with Homebrew's clang-tidy:** it does not know the SDK that Apple's compiler takes for granted. Add `--extra-arg=-isysroot --extra-arg="$(xcrun --show-sdk-path)"`. `scripts/lint.sh` does this by itself.
- **No `compile_commands.json`:** see the `cpp-build-systems` skill. On Windows, use CMake with Ninja, because the Visual Studio generators do not write it.

## What to do with a finding

Decide for each one whether it is right. If it is, fix the cause. If it is not, say so in the code, for this check and this line: `// NOLINT(bugprone-…): reason`. Do not turn a check off for the project to get rid of one warning. Findings in code you did not change go into your report and not into this change.

## If a tool seems to be missing

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-tool-discovery.sh" clang-tidy cppcheck include-what-you-use
```

It also looks where installers put tools without adding them to PATH. A `FOUND` line has the full path, and that is enough to run it. If it says `NOT_FOUND`, report the places it lists: "searched PATH, …, not found (as of 2026-12-23)". Do not write "not installed" into `AGENTS.md`: later sessions would believe it and skip the check for good.

If nothing can run, say which check did not happen. Reading the code is not a substitute you can report as one.
