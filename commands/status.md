---
description: Show current project status — active feature, feature counts, git tree, TOC freshness, session handoff. Read-only overview. Distinct from /session-end (which writes).
allowed-tools: Bash, Read
---

# /harness-anchor:status

Show where the project stands. This reads and writes nothing.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/status-report.sh" --target "$(pwd)"
```

Print the output as it is. Below it, add at most one line, if one of these applies:

- "not anchored": `/harness-anchor:anchor` sets the project up
- a file marked `OVER`: `/harness-anchor:session-end` archives or trims it

If the script fails, show its error, then the first entries of `feature_list.json` and `git status --short`, and say that this is only a part of the report.
