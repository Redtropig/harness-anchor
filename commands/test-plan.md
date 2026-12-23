---
description: Post-implementation coverage-gap analysis via a fresh-context coverage-analyst subagent. Derives test obligations from code + spec, flags paths/binaries outside the test runner's scope, and recommends a minimal, oracle-independent-first test set. Read-only — run before marking a feature 'pass'; complements /verify.
allowed-tools: Task, Read, Bash
---

# /harness-anchor:test-plan

Find out what should be tested and is not: behaviour the spec promises, risky code, and tests that exist but never run. `/harness-anchor:verify` runs the suite; this asks whether it is the right one.

1. Start the subagent `harness-anchor:coverage-analyst` with the Agent tool. It has not seen how the code came about, and that is why it is used. Name the feature: the active one in `feature_list.json`, or what the user named.

2. Show its report as it is. It is also saved as `.harness-anchor/coverage-<time>.md`.

3. If the report lists questions, put them to the user first. The analyst asks where it could not tell what the right answer is, and a guess would turn into the standard.

4. For the gaps, offer to write the tests it recommends, or to register a test that never runs. Check each against the code first. Then run `/harness-anchor:verify`.

As long as a gap concerns one of the feature's criteria, the feature is not `pass`.
