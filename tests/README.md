# Tests

| Layer | Question | Takes | Needs |
|---|---|---|---|
| `scripts/validate-anchor.sh` | Is the plugin complete and consistent? Files, JSON, frontmatter, hooks that cannot block | A second | |
| `tests/unit/` | Do the scripts do what they say? Is the shipped text free of names that no longer exist? | A minute | |
| `tests/hook-contracts/` | Does each hook give the right answer to input we have written? | Half a minute | |
| `tests/posix-compat.sh`, `tests/windows-compat.sh` | Is there anything that is known not to work on another system? | A second | |
| `tests/bench/` | Is each hook well below its limit of 5 seconds? | Seconds | |
| `scripts/measure-context.sh` | Does a session carry no more from this plugin than allowed? | Seconds | |
| [`tests/platform/`](platform/README.md) | Does Claude Code do what we rely on? Real sessions with a scripted model | A second per session | Claude Code, no login |
| [`tests/evals/`](evals/README.md) | Is a session with the plugin better than one without? Real sessions with a real model | Half an hour | Claude Code, an account, and money or plan usage |

Everything but the last two:

```bash
bash scripts/validate-anchor.sh
bash tests/run.sh                  # tests/unit, tests/hook-contracts and tests/*-compat.sh, several at a time
bash tests/bench/hook-timing.sh
bash scripts/measure-context.sh
```

`tests/run.sh` prints a line for each test and the whole output of one that fails. It also takes the names of
files or folders. A test that measures time would fail on a busy machine, so it says `# Runs alone:` and why, and
runs by itself at the end.

## Hook contracts

The files are named after the hook. A hook that is registered in `hooks/hooks.json` and missing from
`timeout.sh`, from `tests/bench/hook-timing.sh` or from `tests/platform/cases/` fails a test.

| Hook | What is checked |
|---|---|
| `session-start` | The facts and rules an anchored project gets, and what is left out when there is nothing to say. One line for any other project. The state without the rules after a resume. An upper limit, whatever the state files contain. The same with Node, and with no JSON engine |
| `post-tool-use` | After an edit of the ledger: a feature marked `pass` without evidence for a criterion, or whose code has changed since the check; two features with one id; a file that does not parse. Only what this edit has done, and not what was wrong before. Evidence of a passed feature that is edited, with Python and with Node. A file outside the declared paths, once per session. Silence about new files, ordinary edits, and projects that do not use the plugin. Windows paths |
| `post-tool-use-failure` | The third identical failure is pointed out once, if the files are in the same state. A change to them starts the count again. The same with Python, Node and neither. Interrupted calls, subagents, projects outside git |
| `stop` | The reminder that the handoff is behind, once per session and only for the user. Silence while background work runs, for a new handoff, and without git |
| `pre-compact` | The instructions for the summary, as plain text, with the active feature. Nothing written |

`timeout.sh` runs every hook with a Python and a Node that hang. Each has to end after 5 seconds without a
word, and leave nothing running. `nested-repository.sh` has the agent go into a repository inside the
project, such as a submodule: the hooks stay with the project the session was started in.

## Fixtures

- `e2e-cpp-fixture/`: a CMake project with state files. `bootstrap.sh` makes a repository of it.
- `manifest-fixtures/`: broken files that `scripts/validate-manifests.sh` has to reject.

## CI

`.github/workflows/validate.yml` runs the first six layers on every pull request, on Linux, macOS and Windows.
Windows runs a smaller set, because starting a process there takes many times as long. ShellCheck fails at the level
of a warning. `.github/workflows/platform.yml` runs the real sessions on pull requests that touch what they
cover, and every Monday, because Claude Code changes without us. The evals run by hand before a release
([when](evals/README.md#when-they-are-due)).

Tests are found by their folder, never by a list, because lists are forgotten.
