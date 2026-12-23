---
name: cpp-formatting
description: Use in C/C++ projects for clang-format. Changed-lines-only; never reformat unchanged code mid-feature. .clang-format from root or LLVM baseline.
---

# clang-format

Format the lines you have changed, and only those. A reformatted file hides the change from its reviewer and from `git blame`.

```bash
# changed lines; it refuses files with unstaged changes. Without the list it takes .json files too, such as feature_list.json.
# Add what else this project has C++ in, such as cu or cppm
git add -u && git clang-format --extensions c,cc,cpp,cxx,h,hh,hpp,hxx,inc
clang-format -i --lines=40:62 a.cpp  # a range of lines, staged or not
clang-format -i new.cpp              # a file you have just created
```

The style comes from `.clang-format` in the project. If there is none, follow the code around you and mention it: `/harness-anchor:cpp-init` adds a baseline (LLVM, 4 spaces, 100 columns), and that is the user's decision. Do not change the style to make one place look better.

- Look at `git diff` afterwards. If lines have changed that you did not touch, your clang-format is probably another version than the one the project uses. Versions differ in their output, so projects pin it.
- Leave generated and vendored code alone; `.clang-format-ignore` lists it.
- `clang-format --dry-run --Werror <file>` checks without changing anything.

## If it seems to be missing

`bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-tool-discovery.sh" clang-format` also looks where installers put it without adding it to PATH: Visual Studio's LLVM, Homebrew's keg-only LLVM, versioned names such as `clang-format-21`. A `FOUND` line has the full path, and that is enough to run it. If it says `NOT_FOUND`, report the places it lists: "searched PATH and …, not found (as of 2026-12-23)".
