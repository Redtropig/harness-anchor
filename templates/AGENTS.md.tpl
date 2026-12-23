# AGENTS.md

<!-- Every session and every subagent loads this file, so a line has to earn its place: keep
what an agent cannot find out from the code. Comments like this one are not loaded. -->

## Commands

<!-- Exactly as they are typed. -->

- Build:
- Test:
- Lint:
- Run:

## About this project

<!-- One to three sentences: what it is, who uses it, what is unusual about it. -->

## Conventions

<!-- What differs from the usual way. An example says more than a rule. -->

- Commit and push only when asked.

@golden-rules.md

## How work is tracked

- `feature_list.json` holds the features, their `done_criteria` and their evidence. One feature is `in-progress` at a time, and it becomes `pass` when every criterion has evidence.
- `session-handoff.md` says where things stand and what comes next. `progress.md` is the history.
- `bash init.sh` checks that the project is ready to work on.
- A note that something is missing says where was searched, and when: "searched PATH, not found (as of 2026-12-23)".
