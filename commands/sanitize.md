---
description: Build a C/C++ project with sanitizers (ASan and UBSan, or TSan) and run its tests. For crashes, leaks, undefined behaviour and data races.
---

# /harness-anchor:sanitize

Build with sanitizers, run the tests, and report what they found, with the log. The `cpp-sanitizers` skill says what each sanitizer finds, where it does not exist, and how to read a report.

1. `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-detect.sh"` tells whether this is a C/C++ project, what builds it, and in which `folder`. Work in that one. If it is no C/C++ project, say so and stop.

2. Choose: ASan and UBSan together, unless the symptom points to threads. Then TSan, in a build directory of its own.

3. Run it, and save everything it prints to `.harness-anchor/sanitize-<which>-<time>.log`; `mkdir -p .harness-anchor` first. A project without a `feature_list.json` does not have git ignore that folder, so there the log goes to a temporary file.
   - With CMake, `scripts/sanitizer-build.sh` does it for ASan and UBSan, and `scripts/sanitizer-build.sh thread` for TSan. If it ends with 2, it says why nothing was checked. One from before v0.21.0 takes no argument, and is also green if the flags never reached the compiler: look for `-fsanitize` in `.build/asan/compile_commands.json`.
   - Without that script, build with the flags from the skill, all of them, and see that they arrive. The user can add the script by typing `/harness-anchor:cpp-init`; do not add files on your own.

4. Report:

   ```
   ## Sanitizers — <which> (<build system>)

   - Build: <command>, exit <n>
   - Tests: <command>, <n> passed, <m> failed
   - Log: <where it is>

   ### Findings
   - <kind> at <file:line>, with where the memory was allocated, freed and used
   - or: none

   ### Result
   CLEAN, DIRTY or NOT RUN
   ```

   - **CLEAN** covers the paths the tests took. Name the sanitizers that did not run, and binaries the runner never starts.
   - **DIRTY**: propose a fix for the cause. A suppression is only for third-party code, and only if the user agrees.
   - **NOT RUN**: no test ran, or none was built with a sanitizer. The tools failed, for example over a missing runtime, or there is no test. That says nothing about the code. Say what is missing.
