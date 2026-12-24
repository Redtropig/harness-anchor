---
name: cpp-sanitizers
description: Use in C/C++ projects for crashes, hangs, UB, data races, memory errors. ASan/UBSan/TSan runtime checks. Build sanitizer config separately.
---

# Sanitizers

A sanitizer build finds what reading and static analysis miss, but only on the paths the tests really take.

| | Finds | Not there with |
|---|---|---|
| ASan | use after free, overflows on heap and stack | |
| LSan, part of ASan | leaks | Apple's Clang, Windows |
| UBSan | signed overflow, bad shifts, null and misaligned access | MSVC |
| TSan | data races, lock order | Windows |
| MSan | reads of uninitialised memory | anything but Clang on Linux |

ASan and UBSan go together in one build. TSan needs a build of its own.

`/harness-anchor:sanitize` builds with ASan and UBSan, runs the tests and saves the log. For a single program:

```bash
c++ -std=c++17 -g -O1 -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=all src/*.cpp -o /tmp/asan-run
```

Without `-fno-sanitize-recover=all`, UBSan prints what it has found and goes on. The program ends with 0, and a test runner calls that passed.

For TSan the flag is `-fsanitize=thread`, for MSan `-fsanitize=memory`. MSVC has ASan alone, as `/fsanitize=address`.

Which one: a crash or a wild address, ASan. Nonsense results, UBSan and then MSan. A failure that comes and goes, or a hang, TSan if there are threads and ASan if there are not.

## What a result means

- **The run did not start.** An unsupported option or a missing runtime says nothing about the code. The common case: `ASAN_OPTIONS=detect_leaks=1` makes every binary of Apple's Clang, and every one on Windows, abort at start-up ("detect_leaks is not supported on this platform"). `scripts/sanitizer-build.sh` from `/harness-anchor:cpp-init` sets it per system.
- **No report.** Clean, for the paths that ran, if the flags have arrived. A `CMakeLists.txt` that sets `CMAKE_CXX_FLAGS` without its old value drops what came with `-D`: look for `-fsanitize` in `compile_commands.json`. Check that the suspicious one did: a binary that was built and never registered with `add_test` is skipped without a word. `/harness-anchor:test-plan` looks for that. Name the sanitizers you did not run.
- **A report.** For ASan, read where the memory was allocated, where it was freed and where it was used; these three usually are the bug. Fix the cause. A suppression is for third-party code you cannot change, and for the user to approve.

## Without one

- **An uninitialised read, outside Linux:** no sanitizer finds it. `clang-analyzer-core.uninitialized.*` does for simple cases (`bash scripts/lint.sh`).
- **Leaks on macOS:** `leaks --atExit -- ./program`. Or build with Homebrew's LLVM, whose ASan does find leaks there, with `ASAN_OPTIONS=detect_leaks=1`.
- **Windows:** read [platform/windows.md](platform/windows.md) before you choose. It lists what to use for each missing sanitizer.
- **A binary you cannot rebuild, on Linux:** `valgrind --leak-check=full ./program`.
