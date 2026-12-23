---
description: (Re)build PROJECT-TOC.md — one-line index of every git-tracked source file, with git-commit freshness anchor.
allowed-tools: Bash, Read, Write
---

# /harness-anchor:index-project

Rebuild the project's PROJECT-TOC.md index by scanning git-tracked files and extracting a one-line summary per file.

## Steps

1. **Verify git repo.** If not in a git working tree, error out: *"PROJECT-TOC.md requires a git repository. Run `git init` first."* The repository also needs at least one commit; the script says so if there is none.

2. **Run index-builder.**

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/scripts/index-builder.mjs" --target "$(pwd)"
   ```

   The script:
   - Reads `git ls-files` for tracked text files
   - Skips binaries (magic-byte heuristic) and files >100KB
   - Skips `PROJECT-TOC.md` itself, `.harness-anchor/`, common build dirs
   - Extracts a one-line summary per file (first non-empty comment/docstring/first line of content, truncated to 80 chars)
   - Emits a **`## Directory map`** (one line per directory — direct-file + subdir counts) above `## Files`: the "forest" view the SessionStart hook injects for large repos
   - Preserves the existing `## Decisions` section (human-edited)
   - Writes header `<!-- generated-at-commit: <current HEAD SHA> -->`

3. **Report diff.** Run `git diff PROJECT-TOC.md` and summarize: N files added / M removed / K summaries updated.

4. **Suggest commit.** Tell the user: *"Run `git add PROJECT-TOC.md && git commit -m 'chore: refresh project index'` when ready."* Do not auto-commit.

## When PROJECT-TOC.md doesn't exist yet

The script creates it. `/harness-anchor:anchor` is not needed first.

## Performance

Fast even on a repository of 10,000 files. If it takes long, generated files are probably committed that belong in `.gitignore`.

## When NOT to run

- Mid-feature, when you've only changed 1-2 files (the SessionStart hook will surface the stale-TOC warning; you can ignore it for short sessions and regenerate at `/harness-anchor:session-end`).
- In CI (use a dedicated CI workflow if needed).
