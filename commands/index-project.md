---
description: Write PROJECT-TOC.md, a line for every file git tracks. For very large repositories.
allowed-tools: Bash, Read, Write
disable-model-invocation: true
---

# /harness-anchor:index-project

Write `PROJECT-TOC.md`: a line per folder, and a line per file that git tracks with the first sentence of the file.

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/index-builder.mjs" --target "$(pwd)"
```

It needs a git repository with at least one commit, and says so otherwise. Files over 100 KB, binaries and build folders are left out. The `## Decisions` section is yours and stays.

Pass on the line it prints, which names the file and the number of entries. If there was an index before, say what has changed (`git diff --stat` on that file). Leave committing to the user.

An agent finds its way through most projects without this file. It helps in large ones, and with small models. Do not edit the file list by hand; run this again.
