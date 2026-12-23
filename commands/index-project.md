---
description: (Re)build PROJECT-TOC.md — one-line index of every git-tracked source file, with git-commit freshness anchor.
allowed-tools: Bash, Read, Write
disable-model-invocation: true
---

# /harness-anchor:index-project

Write `PROJECT-TOC.md`: a line per folder, and a line per file that git tracks with the first sentence of the file.

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/index-builder.mjs" --target "$(pwd)"
```

It needs a git repository with at least one commit, and says so otherwise. Files over 100 KB, binaries and build folders are left out. The `## Decisions` section is yours and stays.

Say how many files were added and removed (`git diff --stat PROJECT-TOC.md` and the diff itself show it), and leave committing to the user.

An agent finds its way through most projects without this file. It helps in large ones, and with small models. Do not edit the file list by hand; run this again.
