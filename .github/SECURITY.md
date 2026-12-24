# Security policy

## Supported versions

Fixes go into the latest release. Older versions are not patched separately.

## Reporting a vulnerability

Report it [privately on GitHub](https://github.com/Redtropig/harness-anchor/security/advisories/new)
instead of opening a public issue. Include the plugin version, your platform and
the steps that reproduce the problem.

## What runs on your machine

The hooks run automatically, so here is what they do:

- **Network.** The hooks make no network calls. The scripts make none either,
  except that git may fetch what a partial clone has left out.
- **Reads.** The event data Claude Code passes to a hook, the project's state
  and build files, and `git` output. After a failed tool call, also the names,
  sizes and modification times of the repository's files, to tell whether
  anything changed since the last failure. When a feature is marked as passed,
  also the contents of the files that are not committed, to tell whether they
  changed since the checks.
- **Writes.** Temporary files, plus `.harness-anchor/` inside a project that has
  a `feature_list.json`.
- **Programs.** `git`, standard Unix tools, and a Python or Node interpreter for
  reading JSON. If your git configuration has a filter for a file, such as Git
  LFS, `git` runs it to compare the file with the repository, as it does for
  `git status`. A repository that you clone cannot bring such a filter along.

No hook runs code from your project. Some commands and skills do, because that
is their job:

- `/harness-anchor:verify` and `/harness-anchor:sanitize` run the project's build and tests.
- `/harness-anchor:session-end` and `/harness-anchor:verify` run `init.sh`. The
  first also runs the checks for a feature that is finished.
- `/harness-anchor:test-plan` has the project's test runner list its tests. For Python,
  that loads the test files.
- `/harness-anchor:gc` runs the check commands written in `golden-rules.md`.
- `scripts/evidence.mjs recheck --run` runs the commands in `feature_list.json`,
  which comes with the repository. It lists them first, and runs nothing without
  the key that this list ends with. Claude Code's question does not show the
  commands, so read the list before you say yes.
- `scripts/evidence.mjs run` runs the command it is given, which is how a check
  gets into `feature_list.json`. Claude Code asks before the agent runs it, as
  for any command. If you tell it not to ask for this script any more, you allow
  every command that is passed through it. The command line goes into that file
  as it is, and git tracks the file. `/harness-anchor:session-end` looks for
  secrets in it before it offers a commit.

Claude Code asks before each of these commands is run, as for any other, unless
your own settings allow it. No command of this plugin lifts that, apart from
`/harness-anchor:status`, whose script only reads. Until v0.20.0 this was not so:
after any command of the plugin, the agent could run shell commands without a
question until your next message.

In a repository you don't trust, read `init.sh`, `golden-rules.md` and the
commands in `feature_list.json` before using these, as you would any build script.
