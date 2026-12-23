---
description: Build a C/C++ project under runtime sanitizers (ASan+UBSan by default; TSan separately) and run its tests, reporting findings in fixed sections. Use for crashes, leaks, use-after-free, undefined behavior, or data races — or before merging C/C++ changes. Heavy build, so it is a command, never a hook.
allowed-tools: Read, Write, Bash, AskUserQuestion
---

# /harness-anchor:sanitize

Build with sanitizers, run the tests, and report what they found, with the log. The `cpp-sanitizers` skill says what each sanitizer finds, where it does not exist, and how to read a report.

1. `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-detect.sh" --target "$(pwd)"` tells whether this is a C/C++ project and what builds it. If it is none, say so and stop.

2. Choose: ASan and UBSan together, unless the symptom points to threads. Then TSan, in a build directory of its own.

3. Run it, and save everything it prints to `.harness-anchor/sanitize-<which>-<time>.log`.
   - `scripts/sanitizer-build.sh` does it for ASan and UBSan with CMake.
   - Without that script, build with the flags from the skill. Offer to add the script (`/harness-anchor:cpp-init`); do not add files on your own.

4. Report:

   ```
   ## Sanitizers — <which> (<build system>)

   - Build: <command>, exit <n>
   - Tests: <command>, <n> passed, <m> failed
   - Log: .harness-anchor/sanitize-<which>-<time>.log

   ### Findings
   - <kind> at <file:line>, with where the memory was allocated, freed and used
   - or: none

   ### Result
   CLEAN, DIRTY or NOT RUN
   ```

   - **CLEAN** covers the paths the tests took. Name the sanitizers that did not run, and binaries the runner never starts.
   - **DIRTY**: propose a fix for the cause. A suppression is only for third-party code, and only if the user agrees.
   - **NOT RUN**: the tools failed before a test ran, for example over a missing runtime or an option this system does not know. That says nothing about the code. Say what is missing.
