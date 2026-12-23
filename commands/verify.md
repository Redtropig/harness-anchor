---
description: Run the full verification suite (build, type-check, tests, lint) via a fresh-context verification-runner subagent; reports evidence paths. Read-only by default; opt-in '--fix' runs a bounded auto-fix loop (max 2 cycles). Use before marking feature_list.json status as 'pass'.
allowed-tools: Task, Read, Bash, Edit, Write
---

# /harness-anchor:verify

Have the project checked by somebody who has not written the code: build, types, tests and lint, compared with the `done_criteria` of the feature.

1. Start the subagent `harness-anchor:verification-runner` with the Agent tool. Name the feature: the active one in `feature_list.json`, or what the user named. Do not tell it what you expect to pass.

2. Show its report as it is.

3. If every criterion has evidence, ask whether to mark the feature as `pass`, and enter the evidence from the report.

4. If not, name the criteria that lack it. Offer to fix them, to leave it, or to run this with `--fix`.

## With --fix

Only if the user has written `--fix` or asked for it in other words. Without that, this command changes nothing.

- Check each finding against the code first. The runner does not know what was intended, and can be wrong.
- Fix what the report names and nothing else, and show every change. If the real cause lies elsewhere, stop and ask.
- Then start a new `harness-anchor:verification-runner`. Do not judge your own fix, and do not reuse the first one.
- After two rounds, stop, whatever the result. Say what was tried, what was changed, and what still fails.
