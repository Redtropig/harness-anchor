---
description: Check whether recent changes still fit the project. Finds broken golden rules, helpers written twice, dead code and outdated documents. Reports only. Not git gc.
---

# /harness-anchor:gc

Check whether the recent changes still fit the project: rules broken, helpers written twice, code nobody uses, documents that no longer match. This has nothing to do with `git gc`. It reports and changes nothing.

1. Start the subagent `harness-anchor:drift-analyst` with the Agent tool. It has not seen this conversation, and that is why it is used. Tell it what to look at: the uncommitted changes, or else those of the active feature, or what the user named. Name the project's folder too, if you are in one below it. Do not tell it what you expect.

2. Show its report as it is.

3. Check each finding against the code before you act on it: the analyst does not know what was intended. Then offer, and wait for an answer:
   - fix findings that belong to the active feature, the worst first, showing each change. A larger clean-up is separate work;
   - turn a finding that is not the first of its kind into a rule (the `capturing-golden-rules` skill), so that this command finds it next time;
   - leave it, and note it in `session-handoff.md`;
   - for an old rule, find out whether it is still needed. That takes a new session of the user's in a worktree in which the rule is deleted, with the work that the rule came from. A subagent will not do: it is given the rules of this project whatever folder it works in. If the mistake does not come back, propose to remove the rule.

A clean report covers what was looked at and the rules there are. It does not say that there is nothing to improve.
