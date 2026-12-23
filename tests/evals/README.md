# Evals

Each case is a real Claude Code session with a real model: a small project, a request as a person
would type it, and checks of what came out. They answer two questions that no other test here can.
Does the plugin make the result better, compared with a session without it? And does a change to the
plugin make it worse?

They cost money, or count against your plan, and take minutes. CI does not run them.
`tests/unit/evals.sh` checks on every push that the cases are complete, that every skill has one, and
that every project still builds and has the fault its case is about.

## Running them

```bash
claude plugin eval . --eval-dir tests/evals --scaffold --allow-tools Bash Write Edit \
  --no-publish --max-cost-usd 5
```

`--scaffold` lets each case build its project, and `--allow-tools` lets the model work in it. Claude
Code confines the model's shell commands to that folder, which needs macOS, Linux or WSL2. The cases
use Python 3 and, for C++, CMake and a compiler. Useful additions:

| Option | For |
|---|---|
| `--case carry-on --runs 1 --ablation none` | Trying one case once, only with the plugin |
| `--tag cpp` | One group of cases |
| `--model haiku` | A cheap model. The weakest one is also the first to miss what you removed |
| `-j 4` | Four sessions at once |
| `--keep-temp` | Keeping the transcripts, to see which tools and skills were used |

A run writes its report to `tests/evals/results/`, which git ignores.

## When they are due

Before a release that adds or removes a skill, command, subagent or hook, or changes a description.
Run them on the version before and the version after, with the same model, and put the result into the
release notes: model, runs, and both scores. If you did not run them, say that there instead. A
description only changes when the runs show that it is no worse.

Three runs of a case can tell broken from working. They cannot tell 80% from 90%, so look at all cases
together, and at the turns and the cost as well.

## Writing a case

A case is a folder with two files.

- `project.sh` builds the project in an empty folder. `lib.sh` has two to start from: a Python tool
  with state files, and a C++ program without.
- `case.yaml` has the prompt and the checks, in the
  [format of `claude plugin eval`](https://code.claude.com/docs/en/plugin-evals).

The prompt says what a user wants and never names a skill, a command or a file it is meant to find.
Check the result first: what is in the file, what the reply says. `regex` and `tool_used` cost nothing
and always judge the same way. Use `llm` only for a short reply with no fixed wording. A check that a
certain skill was loaded does not count towards the score. It tells you why a score changed.
