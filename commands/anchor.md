---
description: Set this project up with AGENTS.md, feature_list.json, golden-rules.md, init.sh, progress.md and session-handoff.md. Asks before it changes a file you have.
allowed-tools: Read, Write, Edit, Bash, AskUserQuestion, Glob
disable-model-invocation: true
---

# /harness-anchor:anchor

Give this project its state files. `scripts/scaffold.sh` writes them and never replaces a file that exists. What it leaves open is for the user to decide, and for you to ask.

1. If this is not a git repository, ask whether to run `git init` first. Without git the files still work, but nothing can tell how old the handoff, the index or a piece of evidence is.

2. ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh" --target "$(pwd)"
   ```

   | Line in the report | What to do |
   |---|---|
   | `written:` | Nothing |
   | `kept (skip-by-default):` | Say so. `feature_list.json` and `golden-rules.md` hold work; replace them only if the user asks for that |
   | `conflicts (need decision):` | Ask for each file, see below |
   | `note:` | Pass it on |
   | `failed (not written):`, exit 1 | Pass on the error and stop. Do not write by hand what the script could not |
   | exit 5 | This folder is part of a project that is set up, and sessions here use the files of that project. Ask whether it should have files of its own. If so, add `--nested` |

3. For each conflict ask: overwrite, skip, or show the difference first?

   ```bash
   diff "<file>" <(bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh" --target "$(pwd)" --render "<file>")
   ```

   Write the approved ones in one call, with `--overwrite <file>,<file>` added to the command in step 2.

   Two files are only ever added to, and the question is whether to add the line. Say why:
   - `.gitignore` gets `.harness-anchor/`, where the plugin keeps its logs.
   - `CLAUDE.md` gets `@AGENTS.md`. Claude Code reads `CLAUDE.md` *instead of* `AGENTS.md`, so without that line the new manual never loads.

4. Print the "Next:" part of the report. Leave committing to the user, who will want to see the files first.

5. For a C/C++ project without `.clang-format` or `.clang-tidy`, end with a recommendation to run `/harness-anchor:cpp-init`, and say what it adds. `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-detect.sh" --target "$(pwd)"` prints `is_cpp_project`, `has_clang_format` and `has_clang_tidy`. The last two are about the config files, not about the tools.
