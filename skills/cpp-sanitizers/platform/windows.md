# Sanitizers on Windows

ASan works: `/fsanitize=address` with MSVC on x86 and x64, `-fsanitize=address` with Clang. MSVC's does not go together with `/RTC`, incremental linking or edit-and-continue, and debug configurations often turn these on ([Microsoft](https://learn.microsoft.com/cpp/sanitizers/asan-known-issues), looked up 2026-12-23).

| Missing | Use instead, best first |
|---|---|
| TSan, for data races | The same tests under WSL2 or on Linux CI. No native tool is left to recommend: Intel has discontinued Inspector |
| LSan, for leaks | MSVC's debug heap: `_CrtSetDbgFlag(_CRTDBG_ALLOC_MEM_DF \| _CRTDBG_LEAK_CHECK_DF)`. For a program you cannot change, UMDH from the Windows SDK. LSan under WSL2 or on Linux CI |
| UBSan, with MSVC | Clang or clang-cl with `-fsanitize=undefined`. `/RTC1` finds a little of it: uninitialised locals, a damaged stack |
| Valgrind | ASan. For a program you cannot rebuild, Application Verifier with page heap (`gflags /p`). Dr. Memory has [trouble on Windows 11](https://github.com/DynamoRIO/drmemory/issues/2573), as of December 2026 |

If none of these ran, say that the check did not happen. That is not a clean result.
