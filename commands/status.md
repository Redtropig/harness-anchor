---
description: Show where the project stands, with the active feature, counts, git status and handoff. Read-only.
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/status-report.sh")
---

# /harness-anchor:status

Show where the project stands. This changes nothing.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/status-report.sh"
```

Print the output as it is. Below it, add at most one line, if one of these applies:

- "not anchored": `/harness-anchor:anchor` sets the project up
- a file marked `OVER`: `/harness-anchor:session-end` archives or trims it

If the script fails, show its error, then the first entries of `feature_list.json` and `git status --short`, and say that this is only a part of the report.
