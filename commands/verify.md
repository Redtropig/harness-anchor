---
description: Check a feature in a fresh context, with evidence for each done criterion. Runs build, types, tests and lint. Use before a feature becomes pass. --fix repairs what it finds, in at most two rounds.
---

# /harness-anchor:verify

Have the project checked by somebody who has not written the code: build, types, tests and lint, compared with the `done_criteria` of the feature.

1. Start the subagent `harness-anchor:verification-runner` with the Agent tool. Name the feature: the active one in `feature_list.json`, or what the user named. Name the project's folder too, if you are in one below it. Do not tell it what you expect to pass.

2. Show its report as it is.

3. If every criterion is met, ask whether to mark the feature as `pass`. If so, enter the logs that the report names, all in one call, and mark it:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" add <log> <log>
   node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" pass --feature <id>
   ```

   They hold what the runner has run and what it has seen, each with the state of the code at that moment. If something is missing, or the code has changed since, `pass` says so. Do not write a `note` yourself for what only the runner has seen: that would tie it to the code as it is now. Without Node, enter it by hand, the way the `anti-hallucination-gates` skill says.

   This shows that the tests pass, and not that they are the right ones. If a mistake in this feature is expensive and nobody has run `/harness-anchor:test-plan` for it, say that when you ask.

4. If not, name the criteria that are not met or not shown. If the ledger has an earlier success of a check that failed now, offer to take it out: `add` with the new log does that. Offer to fix the criteria, to leave it, or to run this with `--fix`.

## What has passed earlier

If the user wants to know whether everything still works, for example after a large change or before a release, no subagent is needed. The ledger has the commands that have shown the finished features.

1. List them. This runs none of them:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" recheck
   ```

2. Show the list, say if a command does more than check something, and ask whether to run them. Wait for the answer, even if they look harmless to you: they come with the repository, and the question that Claude Code itself asks names only the script.

3. After a yes, run the line at the end of the list, with a `timeout` of up to 10 minutes (600000). It leaves the ledger alone, and writes nothing but a log for each command that fails.

4. Say what fails now and what nobody has looked at, and ask what to do about it.

## With --fix

Only if the user has written `--fix` or asked for it in other words. Without that, this command changes nothing.

- Check each finding against the code first. The runner does not know what was intended, and can be wrong.
- Fix what the report names and nothing else, and show every change. If the real cause lies elsewhere, stop and ask.
- Then start a new `harness-anchor:verification-runner`. Do not judge your own fix, and do not reuse the first one.
- After two rounds, stop, whatever the result. Say what was tried, what was changed, and what still fails.
