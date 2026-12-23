# Design notes

<!-- doc-align: 058ff6a3e2949da0ead26fe9cc50b664a927e685 · 2026-12-23 · harness-anchor v0.19.0 -->

Why harness-anchor is built the way it is, and what was tried and dropped. [README.md](../README.md) says
what it does, the [command manual](commands.md) how to use it. What these notes say about Claude Code was
checked in real sessions (`tests/platform/`), and numbers about the plugin come from its own scripts. What
they cite from papers is what the papers report.

## What it is for

A better model writes better code. It still does not know what the last session decided, and it still
judges its own work kindly. harness-anchor covers what does not go away as models improve:

- **State.** What was decided, what is half done and what comes next is not in the code. It is written to
  files that git tracks.
- **Evidence.** A claim that rests on nothing reads like one that rests on a test run. So a feature is done
  when each of its criteria points to something anybody can open.
- **A second pair of eyes.** Whoever has written the code is not the one to judge it.
- **Lessons.** A mistake that has happened twice becomes a rule, with the reason next to it.
- **Facts about C/C++ tools** that differ between systems and are easy to get wrong.

[superpowers](https://github.com/obra/superpowers) covers the way of working: planning, test-driven
development, review. The two do not overlap by design, and neither needs the other.

## What each part makes up for

A part of a harness is a guess about what a model does badly, and models change. In one case study, three
of four old failures no longer happened on a newer model, with or without the fix that had been added for
them [10]. This table says what each guess is and how to look again. `tests/unit/parts.sh` fails if a part
is missing here.

| Part | Without it | How to look again |
|---|---|---|
| `SessionStart`, the state | A new session does not know what the last one left. No model can | Eval `carry-on` |
| `SessionStart`, the five rules | A feature is marked as done with a criterion unmet, two pieces of work end up in one change, "not installed" after one look | Evals `status-claimed-done`, `second-request`, `tool-off-path`, `unknown-option` |
| `PostToolUse` | Two features get the same id and status goes to the wrong one; evidence is edited by hand; a defect that clang-tidy sees stays until somebody runs it | Leave the hook out, and see whether `/session-end` and a lint run still catch it in time |
| `PostToolUseFailure` | The same call is repeated although it cannot succeed | Eval `unreachable-service` |
| `PreCompact` | The summary drops which criteria are met and what the user has ruled out | Compact a long session with and without it, and ask |
| `Stop` | The handoff is forgotten, and the next session starts from an old one | It is a reminder for people |
| `feature-state-keeper` | The files are written in a different shape each time, and the scripts cannot read them | Eval `carry-on` |
| `anti-hallucination-gates` | "Done" on the strength of green tests that do not touch a criterion | Evals `status-claimed-done`, `red-suite`, `tool-off-path` |
| `verify`, `verification-runner` | The author grades the work | Compare its reports with the author's own claims |
| `test-coverage-design`, `test-plan`, `coverage-analyst` | A green suite hides that a test never runs, or that nothing asks what the spec promises | Eval `green-but-untested` |
| `capturing-golden-rules`, `gc`, `drift-analyst` | The same mistake comes back in another file, and a document goes on describing what is no longer so | Evals `repeated-mistake`, `drifted-change` |
| `cpp-build-systems`, `cpp-static-analysis`, `cpp-formatting`, `cpp-sanitizers` | clang-tidy reports nonsense without the SDK, a sanitizer aborts and is read as a finding, a file is reformatted from end to end | The four evals tagged `cpp` |
| `cpp-build-doctor` | The third attempt at a build error repeats the idea of the first two | Eval `broken-cpp-build`: is it ever used, and does it help? |
| `sanitize`, `status`, `session-end`, `anchor`, `cpp-init`, `index-project` | Nothing a model could not do. The scripts do it the same way every time, and never replace a file | Unit tests of the scripts |

## What was dropped in v0.19.0

Until then, every session began with a manual of 5,000 to 9,500 characters, and a hook ran after every
tool call. The assumptions behind that dated from late 2025. They were looked at again in December 2026:

| Dropped | Because |
|---|---|
| The file index at the start of a session, "read it before you search" | An overview of a repository did not get agents to the right file any sooner, and context files raised the cost by a fifth [1]. For a small model, tuned guidance did help [2], so `/index-project` is still there for those who want it |
| Warnings that the context is filling up, advice to start over | Claude Code compacts by itself. Compacting earlier cost more and succeeded less often [3]. Anthropic has dropped the restarts it once recommended [4] |
| A reminder of the active feature every 25 calls, a count of identical calls | Repeating instructions on a schedule was for older models [5]. Calls that run in parallel broke the counting |
| Guessing from words such as "also" that a request is out of scope | The agent reads the request itself. The hook also ran on messages nobody had typed |
| "Source change may invalidate its evidence" and "new module created" after an edit | Seven warnings in five ordinary edits, all of them wrong |
| Skills on how to debug, how to look things up, when to run `init.sh`, how to save context | They describe what a model does unasked. Long instructions lower the quality of the work [5], and focused skills beat exhaustive ones [6] |

## Every line is paid for

Text that is always there is sent with every request. With the model held constant, the harness has little
effect on how often a task succeeds and a larger one on what it costs, and much of that is the system prompt,
the tool definitions and the conversation so far, sent again with every call [3].

So there are limits: 1,800 characters for the start-up text of a project that uses the plugin, 200 for any
other, and 3,600 for the list of skills, commands and subagents. `scripts/measure-context.sh` measures
them, CI fails above them, and a test compares the count with a real session. A line of the start-up text
has to be a fact that Claude Code does not supply. The rest waits in a skill until it is needed.

Three commands are for you alone: `/anchor`, `/cpp-init` and `/index-project`. They put files into your
project, so the agent is not offered them. That also takes them off the list.

## Hooks hint and never block

A hook sees a file path or a command, not an intention. If it could refuse, it would refuse right edits
along with wrong ones. In one small set of trials, hooks that kept an agent from stopping before it had
verified its work did not measurably reduce false claims of success, and one of them raised the cost by 44%
[7]. A hint that the agent can read and overrule costs a line.

Each event has its own channel. SessionStart, PostToolUse and PostToolUseFailure add context for the agent.
PreCompact's output goes into the instructions for the summary. Stop shows a line to you: it could also
make the agent go on working, but ending a turn is not a mistake to correct.

A hint has to be right, or nobody reads the next one. So a hook speaks about facts: two features *have* the
same id, a file *is* named as evidence. Where it cannot know, it is silent, and its header says what that
silence does not mean.

## Evidence, in both directions

`done` needs a path: a build log, test output, a lint report, and the commit it was made at. Two rules make
that more than a form. A green suite is evidence for what it tests, so `verification-runner` goes through the
criteria one by one and tries the program itself where no test does. And evidence is about a state of the
code: in one study, a small model working from outdated test output broke 34 of 135 correct programs, and
4 of 135 with current output [8].

The same holds for "there is none". An empty `command -v` says that a tool is not on `PATH`, not that it is
missing. A claim that something is absent names where one has looked, and in a file also when, because
nobody updates the note when the tool arrives later.

Judgements ("that will not work") are left out on purpose. They have reasons, not evidence.

## A second pair of eyes

`/verify`, `/test-plan` and `/gc` each start a subagent that has not seen the conversation. None of them has
a tool to edit files: a reviewer who can change the work is tempted to make a finding go away. They keep the
shell, because they have to run things, so the rest of that line is drawn by their instructions. Nor can they
start subagents of their own.

Their findings are checked against the code before anybody acts on them. The reviewer does not know what was
intended, and can be wrong.

A fresh context does not cure what two models have in common. Whoever writes `int` for a sum may not think of
an overflow when testing it either. So `/test-plan` prefers tests that need no worked-out answer: compute it
another way and compare, or check a property.

## Rules that remember why

A rule in `golden-rules.md` names the mistake behind it. The instruction files of 1,867 repositories more than
tripled over time, because a rule is easy to add and hard to delete once nobody remembers what it was for. In
controlled experiments, writing the reason next to each rule removed 99.3% of the excess [9]. Where a test or a
lint rule can do the job, it is better: it stops the mistake every time, while a written rule only asks [10].

`/gc` runs the checks of the rules on new code and reports. It never cleans up by itself.

## State that stays readable

The files are plain text in the repository. `feature_list.json` keeps the open features first and the ten newest
passed ones, `progress.md` the twenty newest sessions. `/session-end` moves the rest to archive files, unchanged,
if you agree. A ledger that does not parse is left alone: one that a script has guessed back together would be
worth nothing as a record.

## Scripts for what needs no judgement

Writing templates, collecting facts, sorting, archiving and checking the ledger are done by scripts with unit tests.
The commands add the questions and the decisions. That is cheaper than a model doing it, and it makes promises
that instructions cannot: `scripts/scaffold.sh` has no way to replace a file unless the file is named in
`--overwrite`.

## C/C++

Two gates keep these parts out of other projects. `scripts/cpp-detect.sh` makes `/cpp-init` and `/sanitize` refuse,
and decides whether the start-up text mentions C/C++. The skills are chosen by their descriptions, so each names
C/C++ in its first words.

Builds with sanitizers take minutes and are a command. clang-tidy on one edited file usually fits into the 5 seconds
of a hook.

## How it is tested

| Layer | Question |
|---|---|
| `tests/unit/`, `tests/hook-contracts/` | Does a script or hook do what we say, given input we have written? |
| `tests/platform/` | Does Claude Code do what we rely on? Real sessions, with a scripted model |
| `tests/evals/` | Is a session with the plugin better than one without? Real sessions, with a real model |

The second layer exists because three of five hooks once did not work in a real session, while every contract
test passed. The third exists because a part that works can still be of no use.

## Sources

1. Gloaguen et al., *Evaluating AGENTS.md*, [arXiv 2602.11988](https://arxiv.org/abs/2602.11988)
2. Shepard, Albrecht, *Probe-and-Refine Tuning*, [arXiv 2606.20512](https://arxiv.org/abs/2606.20512)
3. Pan et al., *HarnessTax*, [arXiv 2612.05657](https://arxiv.org/abs/2612.05657)
4. Anthropic, [*Harness design for long-running application development*](https://www.anthropic.com/engineering/harness-design-long-running-apps), 2026-03-24
5. Anthropic, guides for auditing prompts and harnesses, in the `claude-api` skill that comes with Claude Code 2.1.355
6. *SkillsBench*, [arXiv 2602.12670](https://arxiv.org/abs/2602.12670)
7. h-a-forster, [*overclaim*](https://github.com/h-a-forster/overclaim), 472 trials by one author
8. Gao et al., *Looping Is Not Reliability*, [arXiv 2607.24604](https://arxiv.org/abs/2607.24604)
9. Chakrabarti, *Why Does CLAUDE.md Keep Growing?*, [arXiv 2608.11095](https://arxiv.org/abs/2608.11095)
10. Aliabadi, *Lessons Outlive Their Failures*, [arXiv 2610.32578](https://arxiv.org/abs/2610.32578), one repository
