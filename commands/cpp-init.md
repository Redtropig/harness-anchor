---
description: Add the C/C++ files to a project that is set up. Writes .clang-format, .clang-tidy, a lint script, a sanitizer build, and an init.sh for CMake or Meson.
allowed-tools: Read, Write, Edit, Bash, AskUserQuestion
disable-model-invocation: true
---

# /harness-anchor:cpp-init

Add the C/C++ files to a project that has been set up with `/harness-anchor:anchor`: `.clang-format`, `.clang-tidy`, `scripts/lint.sh`, an `init.sh` for CMake or Meson, and for CMake `scripts/sanitizer-build.sh`.

1. Find the tools:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-tool-discovery.sh" clang-format clang-tidy
   ```

   A `FOUND` line has the path and, in the last column, how it was found. The files are worth adding even if a tool is missing, since they belong to the project and the tool to the machine. Say then where was searched: "searched PATH and …, not found (as of 2026-12-23)".

2. Write the files:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh" --target "$(pwd)" --cpp
   ```

   The report reads like that of `/harness-anchor:anchor`, and conflicts are settled in the same way, with `--cpp` in each call. An existing `init.sh` or `.clang-tidy` holds somebody's decisions, so ask. Exit 4 means that the project has no state files yet, exit 3 that it is no C/C++ project; pass that on and stop.

3. Print the "Next:" part of the report, and any `note:`.

4. Make the lint command work here and elsewhere. `scripts/lint.sh` and `AGENTS.md` are shared, so a path from this machine must not be the only way.
   - Found on PATH (`path`): leave the plain name.
   - Found anywhere else: in `scripts/lint.sh`, look on PATH first and fall back to the path you found, and use the variable in the `exec` line at the end, or it changes nothing:

     ```bash
     CLANG_TIDY="${CLANG_TIDY:-$(command -v clang-tidy || echo '<path found in step 1>')}"
     ...
     exec "$CLANG_TIDY" -p "$CC_DIR" ...
     ```

   Put the lint command into `AGENTS.md`. If nothing was found, write what was searched and when, as in step 1, and not that there is no linter.
