# Contributing to harness-anchor

This plugin shapes how agents behave in other people's repositories, so a small
change here can reach a long way. Keep changes small, and expect a careful
review.

[CLAUDE.md](../CLAUDE.md) holds the full rules. They apply to people and agents
alike. This page covers the practical steps.

## Before you open an issue

- Read [docs/troubleshooting.md](../docs/troubleshooting.md). It covers the
  common cases, including a hook that goes silent.
- Report a vulnerability [privately](SECURITY.md), not in an issue.

## Set up

You need git, bash, Python 3 and Node.js. ShellCheck is worth installing too:
CI fails on anything it reports at warning level or above.

```bash
git clone https://github.com/Redtropig/harness-anchor.git
```

To try your working copy, load it for one session instead of installing it:

```bash
claude --plugin-dir /path/to/harness-anchor
```

## Check your change

None of these need a Claude session:

```bash
bash scripts/validate-anchor.sh
bash scripts/validate-manifests.sh
bash tests/run.sh
```

The last one runs the unit tests, the hook contracts and the checks for other systems
(`tests/*-compat.sh`), several at a time. If your
test measures how long something takes, give it a line `# Runs alone: <why>`, or it
will fail on a busy machine with nothing wrong in the code. If a case needs something
that is not there, print `  SKIP <which case, and why>`: the runner counts these.

If you touched a hook, a command, a subagent or a template, also run the platform
tests. They start real sessions with a scripted model, so they need Claude Code but
no login, and they cost nothing:

```bash
bash tests/platform/run.sh
```

[tests/README.md](../tests/README.md) describes every test layer.

## What each kind of change needs

| If you change | Also |
|---|---|
| A hook | Add or extend a contract test in `tests/hook-contracts/`, and a case in `tests/platform/cases/` that runs it in a real session. State in the hook's header what it observes and what it cannot see |
| A skill or its description | Keep the description to one line of at most 250 characters. A new skill needs a case in `tests/evals/` whose prompt never names it. Changing a description needs a run of the evals before and after ([how](../tests/evals/README.md)) |
| A subagent | Its `tools` leave out `Agent`, `Write` and `Edit`, so that it can neither start others nor change the work, and its text says so. `validate-anchor.sh` checks for both |
| A command | No `allowed-tools`, unless for one script that only reads. That line does not limit a command: it lets the agent run these tools without asking the user |
| Anything a user would notice | Add an entry under `[Unreleased]` in [CHANGELOG.md](../CHANGELOG.md) |

## What won't be merged

- A hook that blocks. Every hook is warn-only.
- An MCP server or a package dependency.
- Text for every session beyond the limits in `scripts/measure-context.sh`.
- A claim that something passes, or is missing, with no evidence behind it.

The reasons are in the design invariants in [CLAUDE.md](../CLAUDE.md) and in
[docs/design.md](../docs/design.md).

## Pull requests

- Branch from `main` and open the pull request against `main`.
- Keep each commit to one layer: hooks, skills, commands, docs.
- Say how you checked the change, and paste the output.
- Leave the version number alone. It changes in a separate release commit.

By contributing, you agree that your work is released under the
[MIT license](../LICENSE).
