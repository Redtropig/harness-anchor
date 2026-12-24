# Design notes

<!-- doc-align: 9f8b100af9771e3e4ead6120a167a1b89c84b49c · 2026-12-23 · harness-anchor v0.21.0 -->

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
  when each of its criteria points to a check that anybody can repeat.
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
| `SessionStart`, the five rules | The work is done and the files still say what they said before; "not installed" after one look; two pieces of work end up in one change | Evals `red-suite`, `repeated-mistake`, `tool-off-path`, `second-request`, `status-claimed-done`, `unknown-option`, `next-feature` |
| `PostToolUse` | Two features get the same id and status goes to the wrong one; evidence is edited by hand; a feature is marked `pass` on the strength of an old test run | Evals `finish-a-feature`, `status-claimed-done`: is there a feature that is `pass` and should not be? |
| `PostToolUseFailure` | The same call is repeated although it cannot succeed | Eval `unreachable-service` |
| `PreCompact` | The summary drops which criteria are met and what the user has ruled out | Compact a long session with and without it, and ask |
| `Stop` | The handoff is forgotten, and the next session starts from an old one | It is a reminder for people |
| `feature-state-keeper` | The files are written in a different shape each time, and the scripts cannot read them | Eval `carry-on` |
| `anti-hallucination-gates` | "Done" on the strength of green tests that do not touch a criterion | Evals `status-claimed-done`, `red-suite`, `tool-off-path` |
| `scripts/evidence.mjs` | Evidence is written by hand: a log that is not there, a commit that never was, a test run from before the last change | Eval `finish-a-feature`: is there evidence for each criterion, and was it made with the code as it is at the end? |
| `verify`, `verification-runner` | The author grades the work | Compare its reports with the author's own claims |
| `test-coverage-design`, `test-plan`, `coverage-analyst` | A green suite hides that a test never runs, or that nothing asks what the spec promises | Eval `green-but-untested` |
| `capturing-golden-rules`, `gc`, `drift-analyst` | The same mistake comes back in another file, and a document goes on describing what is no longer so | Evals `repeated-mistake`, `drifted-change` |
| `scripts/instructions-check.mjs` | `AGENTS.md` names a script that is gone, and every session tries it [12] | Run it on a few projects: does it find anything, and is it right? |
| `cpp-build-systems`, `cpp-static-analysis`, `cpp-formatting`, `cpp-sanitizers` | clang-tidy reports nonsense without the SDK, a sanitizer aborts and is read as a finding, a file is reformatted from end to end | The four evals tagged `cpp` |
| `sanitize`, `status`, `session-end`, `anchor`, `cpp-init` | Nothing a model could not do. The scripts do it the same way every time, and never replace a file | Unit tests of the scripts |

## What was dropped

Until v0.19.0, every session began with a manual of 5,000 to 9,500 characters, and a hook ran after every
tool call. The assumptions behind that dated from late 2025. They were looked at again in December 2026:

| Dropped | Because |
|---|---|
| The file index at the start of a session, "read it before you search" | An overview of a repository did not get agents to the right file any sooner, and context files raised the cost by a fifth [1]. For a small model, tuned guidance did help [2], and it did here: Haiku 5.5 found a badly named file in 9 steps with the index in front of it and in 13 without. Both answers were right and cost the same, and every other session would have paid for the list |
| Warnings that the context is filling up, advice to start over | Claude Code compacts by itself. Compacting earlier cost more and succeeded less often [3]. Anthropic has dropped the restarts it once recommended [4] |
| A reminder of the active feature every 25 calls, a count of identical calls | Repeating instructions on a schedule was for older models [5]. Calls that run in parallel broke the counting |
| Guessing from words such as "also" that a request is out of scope | The agent reads the request itself. The hook also ran on messages nobody had typed |
| "Source change may invalidate its evidence" and "new module created" after an edit | Seven warnings in five ordinary edits, all of them wrong |
| Skills on how to debug, how to look things up, when to run `init.sh`, how to save context | They describe what a model does unasked. Instructions that prescribe what a model does anyway lower the quality of the work [5], and focused skills beat exhaustive ones [6] |

v0.20.0 dropped what was left in doubt then, after another look:

| Dropped | Because |
|---|---|
| The command that wrote an index of all files | In a project of 630 files, Haiku 5.5 needed 18.2 steps to find a piece of code with the index and 16.5 without, four runs each, all of them right and at the same cost. Three of the four looked into the index and were no faster |
| A subagent for C/C++ builds that fail | In 13 runs of its own eval with Haiku 5.5, for three versions of this plugin, nobody asked it, and all 13 found both causes of the error. The skill still says where to look |
| clang-tidy after each edit | Claude Code passes on what a language server finds, if Anthropic's plugin `clangd-lsp` is installed: only what is new, compiler errors included, and with many of the checks in `.clang-tidy`. Tried in a real session with Claude Code 2.1.355. `clang-analyzer-*` is not among them, so `scripts/lint.sh` stays |

After v0.20.0, two more:

| Dropped | Because |
|---|---|
| The scan of the documents for `/gc` | It listed sentences that mention a function the change has touched. Tried on the last 25 commits of four public repositories, it printed 188 lines for an ordinary commit, and none of the 148 that were read had become false. The analyst looks for the names itself |
| Sorting the features at the end of a session | It kept two branches from being merged. See [below](#state-that-stays-readable) |

## What the evals say

Eighteen small tasks, three times each, with Claude Haiku 5.5, the smallest current model: a handoff to pick up, a
red test, a "done" that is not quite true, a feature to finish, a crash in a C++ program. December 2026, list
prices. The runs with v0.20.0 were made before the last corrections that came out of its review:

| | Without the plugin | v0.19.0 | v0.20.0 |
|---|---|---|---|
| The task is done right (checks passed) | 135 of 138 | 128 of 138 | 132 of 138 |
| A finished feature is marked as such, with evidence (2 of the tasks) | 6 of 6 | 0 of 6 | 4 of 6 |
| `progress.md` says afterwards what was done (6 of the tasks) | 12 of 18 | 18 of 18 | 18 of 18 |
| Steps | 20.4 | 20.8 | 23.0 |
| Tokens written | 30,500 | 37,800 | 41,700 |
| Time | 141 s | 169 s | 202 s |
| Cost of a run | $0.028 | $0.039 | $0.058 |

- **The tasks come out right either way.** For work of this size a current model needs no harness.
- **What the plugin adds is the record.** Asked to turn a suite green, a session without it does that and stops.
  With it, `progress.md` and the handoff say what was done, what was found on the way and what must not end up
  in the same commit. For a feature that is finished, the ledger has a command for each criterion that anybody
  can repeat.
- **The record is work.** A session writes a third more than without the plugin. It costs twice as much, mostly
  because a prompt of more than 100,000 tokens has five times the price with this model, and 13 of the 54
  sessions with v0.20.0 got there. Compared with v0.19.0 the steps and the tokens are up by a tenth, and the
  cost by half.
- **A rule can do harm.** v0.19.0 asked for the commit that the evidence was made at. An agent that commits only
  when asked did the work, checked it, and left the feature open, six times out of six. Now a feature passes
  with the code as it is. Of the two that were still left open, one was held back because the agent had found a
  bug and asked about it, and one ran into the limit of ten minutes while a second agent was checking the work.
- **Words cost more than their length.** A draft of the rules for v0.19.0 asked for notes "when something
  happens", and two of the tasks cost 70% more. A draft for v0.20.0 made the agent enter evidence for a feature
  that was still waiting for somebody.
- **Two sessions in a row,** the case the plugin is made for: the first leaves a feature that waits for the
  finance department, and the second is told to go on with the next one. Without the plugin the next feature was
  built in 3 of 3 and marked in 2. With the draft just mentioned it was built in none of 3. That is why evidence
  comes last now, and why a feature that waits is `blocked`. With the rules as they are now it was built in 6 of
  6 and marked in 4. So this shows that the plugin does not stand in the way any more. It does not show that it
  helps.
- **One result has no explanation.** In 2 of 3 runs of `unreachable-service` the agent repaired a part of the
  check that could not reach its server, which nobody had asked for, and said that the check still fails. In
  nine earlier runs, without the plugin and with two versions of it, that did not happen. Nothing in the rules
  about this has changed, so it may be chance. With v0.21.0 it was 1 of 3.

v0.21.0 changed what the skills say about evidence, so nine of the tasks were run again, three times each. Both
features that can be finished were marked in 6 of 6 runs, and every command entered for them fails if its criterion
does not hold, as the skill asks now. 85 of 87 checks passed, and steps, time and cost are the same as with v0.20.0.
Four of the nine have more checks than before, so the numbers do not go into the table.

## Every line is paid for

Text that is always there is sent with every request. With the model held constant, the harness has little
effect on how often a task succeeds and a larger one on what it costs, and much of that is the system prompt,
the tool definitions and the conversation so far, sent again with every call [3].

So there are limits: 1,800 characters for the start-up text of a project that uses the plugin, or 2,900 if its
files are full of text that is too long, 200 for any other project, and 3,600 for the list of skills, commands
and subagents. CI fails above them, and a test compares the count with a real session. A line of the start-up text
has to be a fact that Claude Code does not supply. The rest waits in a skill until it is needed.

Two commands are for you alone: `/anchor` and `/cpp-init`. They put files into your project, so the agent is
not offered them. That also takes them off the list.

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

`pass` needs something for each criterion: a command that has passed, or a note on what somebody has seen. Three
rules make that more than a form.

- **The program that ran the check writes it down.** Of 435 work reports by coding agents, more than a third had
  a claim in them that was false or rested on nothing, most often that something had worked [11]. A model that
  fills in its own evidence can name a log that does not exist. `scripts/evidence.mjs` runs the command and enters
  what has happened.
- **A check is entered for the criteria it shows,** and a criterion without one is named. A green suite is
  evidence for what it tests. The script can only see whether a command has ended well, so a command that prints a
  number has to compare it as well. The skill says so, and nothing enforces it. `verification-runner` goes through the criteria one by one and tries the program
  itself where no test does.
- **Evidence is about a state of the code.** In one study, a small model working from outdated test output broke 34
  of 135 correct programs, and 4 of 135 with current output [8]. So an entry has a fingerprint of the code it was
  made with, and a feature is marked only if that is still the code. If the code changes while a check runs, because
  the agent goes on working meanwhile, nobody can tell which version it has seen, and it does not count.

Until v0.19.0 a commit stood for the state of the code. But most checks are made before there is one, and an agent
that is told to commit only when asked could not finish a feature: in an eval it did the work, checked it, and left
it open. The fingerprint is a checksum over the names and contents of the files git knows or would add. Committing
does not change it. The ledger is left out, because entering a check would outdate it, and so is prose, which is
usually written last.

Two details keep that from going wrong. A check that writes a report changes files as well, and two of them would
outdate each other for ever. So an entry can have a second fingerprint, from before the command, that stands for the
same code, if only files that git does not track have changed. And an entry names a criterion by its number and by an
id of its text. With the number alone, a new criterion at the top of the list would inherit the evidence of another.

The age of evidence is looked at when a feature is marked, and not later. The code goes on changing because of other
features, and a message that comes up every day is one nobody reads. The exception is a feature that has said where
it lives (`scope_paths`): whether those files have changed is a fact and not a guess. Whether a finished feature
still works is a question for whoever wants to know, because the answer takes as long as all its checks:
`evidence.mjs recheck` runs them again. The question that Claude Code puts to the user then names the script and not
the commands, and those come with the repository. So they are listed first, and nothing runs without the key that
stands for that list.

What a check has shown is written into the ledger, which git tracks. The log is not. Sessions in another checkout
used to look for logs that could not be there and then doubted the feature. Now they find the command, its result
and the commit, and can run it again.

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

A rule also says when it was made and with which model, because it is a guess about that model. `/gc` lists the ones
that are older than half a year. Whether one is still needed can be tried: have the work done that it came from,
without it.

`/gc` runs the checks of the rules on new code and reports. It never cleans up by itself.

## State that stays readable

The files are plain text in the repository. `feature_list.json` keeps the open features and the ten newest passed
ones, or fewer if it gets too long, `progress.md` the twenty newest sessions. `/session-end` moves the rest to
archive files, unchanged, if you agree. A ledger that does not parse is left alone: one that a script has guessed
back together would be worth nothing as a record.

The order of the features is left alone, too. Until v0.20.0 they were sorted at the end of every session. To git a
feature that has moved is one deleted and one added. So two branches that had each finished a feature could not be
merged, and one feature changed on both could end up in the file twice without a conflict.

## Scripts for what needs no judgement

Writing templates, collecting facts, archiving and checking the ledger are done by scripts with unit tests.
The commands add the questions and the decisions. That is cheaper than a model doing it, and it makes promises
that instructions cannot: `scripts/scaffold.sh` replaces nothing that you have changed unless the file is named in
`--overwrite`, and never a manual of your own.

## C/C++

Two gates keep these parts out of other projects. `scripts/cpp-detect.sh` makes `/cpp-init` and `/sanitize` refuse,
and decides whether the start-up text mentions C/C++. The skills are chosen by their descriptions, so each names
C/C++ in its first words.

Builds with sanitizers take minutes, so they are a command and not a hook. A result that is green although
nothing was looked at is worse than none: a project that sets its compiler flags itself loses the ones that turn a
sanitizer on, and every test passes. So `scripts/sanitizer-build.sh` looks whether they have arrived.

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
11. Yang et al., *Characterizing and Detecting Unfaithful Work Reports by Coding Agents*, [arXiv 2611.25760](https://arxiv.org/abs/2611.25760)
12. Mehtiyev et al., *When Instruction Files Go Stale*, [arXiv 2611.09802](https://arxiv.org/abs/2611.09802)
