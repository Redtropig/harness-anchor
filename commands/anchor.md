---
description: Set this project up with AGENTS.md, feature_list.json, golden-rules.md, init.sh, progress.md and session-handoff.md. Asks before it changes a file you have.
disable-model-invocation: true
---

# /harness-anchor:anchor

Give this project its state files. `scripts/scaffold.sh` writes them and never replaces a file that exists. What it leaves open is for the user to decide, and for you to ask.

1. If this is not a git repository, ask whether to run `git init` first. Without git the files still work, but nothing can tell how old the handoff or a piece of evidence is.

2. ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh"
   ```

   | Line in the report | What to do |
   |---|---|
   | `written:` | Nothing |
   | `kept:` | Say so. They are as the template already, or hold work |
   | `conflicts (need decision):` | Ask for each file, see below |
   | `note:` | Pass it on |
   | `failed (not written):`, exit 1 | Pass on the error and stop. Do not write by hand what the script could not |
   | exit 5 | This folder is part of a project that is set up, and sessions here use the files of that project. Ask whether it should have files of its own. If so, add `--nested` |

3. For each conflict ask: overwrite, skip, or show the difference first?

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/scaffold.sh" --render "<file>" | diff "<file>" -
   ```

   Write the approved ones in one call, with `--overwrite <file>,<file>` added to the command in step 2.

   Three files are only ever added to, and the question is whether to add the line. Say why:
   - `.gitignore` gets `.harness-anchor/`, where the plugin keeps its logs.
   - `CLAUDE.md` gets `@AGENTS.md`. Claude Code reads `CLAUDE.md` *instead of* `AGENTS.md`, so without that line the new manual never loads.
   - `AGENTS.md`, if the user has one already, gets `@golden-rules.md`, so that the rules load in every session.

4. Print the "Next:" part of the report. Say that the rules and the state reach an agent when a session starts, so a new one, or `/clear`, has to come before the first feature. Leave committing to the user, who will want to see the files first.

5. For a C/C++ project without `.clang-format` or `.clang-tidy`, end with a recommendation to run `/harness-anchor:cpp-init`, and say what it adds. `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-detect.sh"` prints `is_cpp_project`, `has_clang_format` and `has_clang_tidy`. The last two are about the config files, not about the tools.
