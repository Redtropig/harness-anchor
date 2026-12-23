---
description: On-demand code-drift / entropy scan (garbage collection) via a fresh-context drift-analyst subagent. Checks changed/active code against golden-rules.md + generic drift heuristics (dead code, duplication, doc-drift) and reports findings with an evidence path. Read-only — recommends, never auto-refactors. Not `git gc`.
allowed-tools: Task, Read, Bash
---

# /harness-anchor:gc

Check whether the recent changes still fit the project: rules broken, helpers written twice, code nobody uses, documents that no longer match. This has nothing to do with `git gc`. It reports and changes nothing.

1. Start the subagent `harness-anchor:drift-analyst` with the Agent tool. It has not seen this conversation, and that is why it is used. Tell it what to look at: the uncommitted changes, or else those of the active feature, or what the user named. Do not tell it what you expect.

2. Show its report as it is.

3. Check each finding against the code before you act on it: the analyst does not know what was intended. Then offer, and wait for an answer:
   - fix findings that belong to the active feature, the worst first, showing each change. A larger clean-up is separate work;
   - turn a finding that is not the first of its kind into a rule (the `capturing-golden-rules` skill), so that this command finds it next time;
   - leave it, and note it in `session-handoff.md`.

A clean report covers what was looked at and the rules there are. It does not say that there is nothing to improve.
