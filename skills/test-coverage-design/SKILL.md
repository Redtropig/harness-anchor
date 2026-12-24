---
name: test-coverage-design
description: Use when deciding what to test, or when the tests pass and you are not sure that they cover the real risks. Finds behaviour the spec promises and no test checks, and tests that exist and never run.
---

# What the tests miss

A green suite shows that its tests pass. It does not show that they ask what the feature promises, or that they go where the code is fragile. This is for the time after the code is written. Before it, test-driven development applies, for example with superpowers.

Two kinds of gaps matter:

1. **Nothing tests it.** The spec promises something, or the code does something risky, and no test goes there: nobody tried the checksum on more than a few bytes.
2. **Something would test it, and never runs.** A test file whose name the runner does not match, a binary with `add_executable` and no `add_test`. The suite is green, and coverage tools do not notice.

## How to find them

- **From the spec:** the description and `done_criteria` in `feature_list.json`, `AGENTS.md`, design documents. Include the empty, malformed and extreme input they imply.
- **From the code:** go through the list of risky constructs in `coverage-reference.md`. These are the cases no spec mentions.
- **For each one:** which test covers it, and does the runner run that test? Ask the runner (`ctest -N`, `pytest --collect-only`, `python3 -m unittest -v`) instead of trusting the folder.

Then propose the fewest tests that close the gaps, the riskiest first.

## Tests that do not share the author's blind spot

Whoever wrote the code, or a model like it, will overlook the same case when writing the test. So prefer tests whose answer comes from a relation and not from a number somebody worked out:

- compute it a second way and compare, for example in a wider type
- compare with a slow and obviously correct version
- check a property: what was written can be read back, sorting twice changes nothing

If you cannot tell what the right answer is, ask the user. A guessed expectation turns the mistake into the standard.

## In a fresh context

`/harness-anchor:test-plan` does this in a fresh context. Suggest it to the user where a mistake would be expensive, and run it when they agree or have asked whether the tests are enough. It has the subagent `harness-anchor:coverage-analyst` read the code without knowing how it came about, and saves its report as `.harness-anchor/coverage-<time>.md`. It changes nothing. You write the tests, and `/harness-anchor:verify` runs them. A gap that stays open belongs in the feature's notes, and the feature is not `pass` as long as it concerns one of its criteria.
