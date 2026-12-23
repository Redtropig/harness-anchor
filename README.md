<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/logo-dark.svg">
    <img src=".github/assets/logo-light.svg" width="96" height="96" alt="">
  </picture>
</p>

<h1 align="center">harness-anchor</h1>

<p align="center">
  <strong>A warn-only runtime layer for Claude Code agents.</strong><br>
  It keeps feature state, scope and handoffs on disk, so they survive compaction.
</p>

<p align="center">
  <a href="https://github.com/Redtropig/harness-anchor/actions/workflows/validate.yml"><img src="https://github.com/Redtropig/harness-anchor/actions/workflows/validate.yml/badge.svg?branch=main" alt="validate workflow status"></a>
  <a href="https://github.com/Redtropig/harness-anchor/releases/latest"><img src="https://img.shields.io/github/v/release/Redtropig/harness-anchor?label=release&amp;color=c77700" alt="Latest release"></a>
  <a href="#platforms"><img src="https://img.shields.io/badge/platforms-Linux%20%7C%20macOS%20%7C%20Windows-59636e" alt="Platforms: Linux, macOS and Windows"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-59636e" alt="License: MIT"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="docs/commands.md">Command manual</a> ·
  <a href="docs/design.md">Design notes</a> ·
  <a href="docs/troubleshooting.md">Troubleshooting</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

[superpowers](https://github.com/obra/superpowers) gives an agent *process*:
brainstorm, plan, TDD, review. harness-anchor gives it *state and evidence*:
which feature is active, what the last session left, and what counts as "done".
It is built to work alongside superpowers and does not require it.

harness-anchor never blocks a tool call. It keeps state in files tracked by git,
reads them back when a session starts, and asks the agent for evidence before it
calls anything done.

## The failure modes it's built around

**"Done." — with nothing run, or not since the last change.** Every criterion
starts out unmet. Evidence is not something the agent writes about itself: a
script runs the check and enters the command, its exit code, the time, and a
fingerprint of the code. A feature passes when each criterion has a check that
was made with the code as it is now. If it is marked without, the agent hears of
it in the same step, and which criterion is missing.

**"That's not installed." — after checking one place.** The same rule runs in
reverse. Saying that something is absent requires the scope searched and the
date checked: `searched PATH + VS-bundled LLVM, not found (as of 2026-07-31)`.
An empty `command -v` only shows that a tool is not on `PATH`: VS-bundled LLVM
needs `vcvars`, and Homebrew's is keg-only.

**State that lived in the chat, and a compaction ate it.** Feature status,
progress and handoff live in files, and the agent brings them up to date when a
piece of work is done. The plugin tells the summary what to keep, gives the agent
the state again after a compaction, and lets you know when the handoff has fallen
behind your commits.

**The change that quietly grew.** One active feature at a time. The agent is told
which one it is, and to say so when a request falls outside it.

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/lifecycle-dark.svg">
  <img src=".github/assets/lifecycle-light.svg" width="100%" alt="Four moments in one session. SessionStart, PostToolUse and PostToolUseFailure give the agent context. PreCompact tells the compaction summary what to keep. Stop shows a message to you. Skills and commands write the state files, which are tracked in git, and the next SessionStart reads them back.">
</picture>

A session then opens with this in the agent's context, followed by the
[five rules](hooks/rules.md). It is real output from an anchored project:

```text
<harness-anchor-state>
Plugin:          harness-anchor v0.20.0
Active feature:  feat-3: PDF export pipeline
Next action:     Wire the renderer into the CLI, then run `scripts/lint.sh`. (session-handoff.md, 1 commit behind)
Golden rules:    3, in golden-rules.md
</harness-anchor-state>
```

## Install

| You need | For |
|---|---|
| Claude Code, git and bash | Everything. On Windows, bash comes from [Git for Windows](https://git-scm.com/downloads/win) |
| Python 3 or Node.js, either one | Reading `feature_list.json`. With neither, the hooks still run and skip the checks that depend on it |
| Node.js | Entering evidence and checking it, and the archiving and sorting in `/session-end`. Without it, the agent writes the entries by hand |

From your shell:

```bash
claude plugin install harness-anchor --marketplace Redtropig/harness-anchor
```

That form needs Claude Code 2.1.292 or later. On an older version, add the
marketplace first:

```bash
claude plugin marketplace add Redtropig/harness-anchor
claude plugin install harness-anchor@harness-anchor-local
```

Inside a session, use `/plugin` in place of `claude plugin`.
`harness-anchor-local` is the marketplace's id, not a development build.

Start a new session and ask the agent what harness-anchor told it. If that is
nothing, see
[troubleshooting](docs/troubleshooting.md#the-start-up-text-is-missing).

To update, run `claude plugin update harness-anchor@harness-anchor-local`.
Claude Code leaves auto-update off for third-party marketplaces.

## Quick start

Run these in Claude Code, inside a git repository:

1. **`/harness-anchor:anchor`** scaffolds the state files and has git ignore
   `.harness-anchor/`, where the hooks keep their logs. It asks before it
   changes a file you already have.
2. Fill in `AGENTS.md`, and replace the example entry in `feature_list.json`
   with your first real feature.
3. Work as usual. The hooks and skills run on their own.
4. **`/harness-anchor:verify`** has the build, the tests and each criterion of the
   feature checked in a fresh context, and marks it `pass` if you agree.
5. **`/harness-anchor:session-end`** writes the handoff, logs progress, and
   offers a commit.

## Commands

> [!NOTE]
> Type these with the plugin prefix, as in `/harness-anchor:verify`. The prefix
> matters most for `/status` and `/verify`: on their own, those names run Claude
> Code's own commands.

| Command | What it does |
|---|---|
| `/anchor` | Scaffold the state files. Asks before overwriting any |
| `/status` | Read-only snapshot: the active feature, what has shown each of its criteria, git tree and handoff. Ends with a line for Claude Code's `/goal` |
| `/verify` | Run build, lint and tests in a fresh context, and hold the result against the feature's criteria |
| `/test-plan` | Find coverage gaps, including paths the test runner never reaches |
| `/gc` | Find where changes no longer fit: broken rules, outdated documents, lines in `AGENTS.md` that name what is gone. Reports only; unrelated to `git gc` |
| `/session-end` | Write the handoff, log progress, then offer archival and a commit |
| `/cpp-init` | C/C++: add clang-format, clang-tidy, lint and build-system files |
| `/sanitize` | C/C++: build with ASan and UBSan, run the tests, report with a log path |

`/verify` changes nothing by default. With `--fix` it applies the fixes its own
report recommends, for at most two cycles, and checks again after each one.

`/anchor` and `/cpp-init` write files into your project, so only you can start
them. The agent can run the others when they fit.

Arguments, prerequisites and outputs are in the [command manual](docs/commands.md).

## Skills

Claude loads these when the task matches, so you don't have to invoke them.

| Skill | Loaded when |
|---|---|
| `feature-state-keeper` | A feature starts, changes its status or is handed over |
| `anti-hallucination-gates` | Something is about to be called done, or missing |
| `test-coverage-design` | The question is what the tests leave out |
| `capturing-golden-rules` | The same mistake happens again |
| `cpp-build-systems`, `cpp-static-analysis`, `cpp-formatting`, `cpp-sanitizers` | C/C++ work of that kind |

## Subagents

| Subagent | Used by | Job |
|---|---|---|
| `verification-runner` | `/verify` | Run the checks and compare results with the criteria |
| `coverage-analyst` | `/test-plan` | Derive what must be tested from the code and the spec |
| `drift-analyst` | `/gc` | Compare changed code with `golden-rules.md` |

They grade work in a fresh context, so the agent that wrote the code is not the
one judging it. None of them has the Write or Edit tool: they report, and leave
the changes to the agent that called them.

## Hooks

| Event | What it does | Reaches |
|---|---|---|
| `SessionStart` | Says which feature is active, what the next action is and how old that note is, with five short rules about the state files. A project that does not use the plugin gets one line | Agent |
| `PostToolUse` | After an edit of `feature_list.json`: says so if a feature is now marked `pass` and a criterion has no evidence, or if the code has changed since the check. After any other edit: if the file is evidence for a feature that has passed, or is outside the paths that the active feature has declared | Agent |
| `PostToolUseFailure` | Says so, once, when the same call has failed three times and the files have not changed in between | Agent |
| `PreCompact` | Tells the compaction summary what else to keep: the active feature, how far each criterion is met, and decisions not yet in a file | The summary |
| `Stop` | Mentions, at most once per session, that the handoff is three or more commits behind | You |

Until a project has a `feature_list.json`, only `SessionStart` says anything. The
others look for that file and stay silent without it.

Every hook also stays silent when a tool it needs is missing. After 5 seconds a
hook is stopped, together with whatever it has started, and says nothing. CI runs
each one with a Python and a Node that hang to make sure of that, and
[`tests/platform/`](tests/platform/README.md) runs each one in a real Claude Code
session.

## What it deliberately does not do

- **It never blocks.** No hook returns `deny` or `block`. The agent can read a
  warning and overrule it.
- **It never refactors on its own.** `/gc` reports drift and stops there.
- **It does not promise better code.** In [our evals](docs/design.md#what-the-evals-say),
  small tasks came out right with and without it. The difference is what the next
  session finds in the files.
- **It makes no network calls and installs nothing.** The hooks and scripts are
  bash, plus a few Node scripts that use only built-in modules.
- **It does not hide its price.** A project that uses it carries about 4,800
  characters from this plugin with each request, roughly 1,200 tokens, and any
  other project about 3,300. CI fails above fixed limits, and
  `bash scripts/measure-context.sh` prints the current numbers. Keeping the record
  is work, too: in the evals a session with the plugin wrote a third more than one
  without it.

## C/C++ projects

The build system is detected for you: CMake, Meson, Make or Bazel. `/cpp-init`
adds `.clang-format`, `.clang-tidy` and `scripts/lint.sh`. CMake and Meson
projects also get a matching `init.sh`, and CMake projects get
`scripts/sanitizer-build.sh`.

`/sanitize` builds with ASan and UBSan and runs the tests. For findings after
every edit, install `clangd` and Anthropic's plugin for it, with
`/plugin install clangd-lsp@claude-plugins-official`: Claude Code then passes on
compiler errors and many of the checks in your `.clang-tidy`. The static analyzer
is not among them; that still takes `scripts/lint.sh`.

Sanitizer coverage depends on the platform. TSan and LSan do not exist on
Windows; [the Windows notes](skills/cpp-sanitizers/platform/windows.md) list
what to use instead.

## Platforms

Linux, macOS and Windows. CI runs the self-tests on all three, with a smaller
core set on Windows.

On Windows the hooks need Git Bash, even though Claude Code itself can run
without it. `hooks/run-hook.cmd` finds the Git for Windows copy and skips WSL's
bash, which cannot resolve Windows project paths. `.gitattributes` pins LF line
endings, and `C:\` paths are normalized on entry.

JSON parsing tries `python3`, `python`, `py -3` and `node` in that order. With
none of them, the hooks still run. What depends on `feature_list.json` is then
left out, and the start-up text says so.

## Design background

The structure follows Anthropic's
[Effective harnesses for long-running agents](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents)
and the five-subsystem model from
[learn-harness-engineering](https://walkinglabs.github.io/learn-harness-engineering/).
harness-anchor covers State, Verification, Scope and Lifecycle; superpowers
covers process. [docs/design.md](docs/design.md) gives the reasoning behind each
choice and the alternative that was rejected.

## Development

```bash
bash scripts/validate-anchor.sh      # plugin self-consistency
bash scripts/validate-manifests.sh   # manifest names and versions
bash tests/windows-compat.sh         # static Windows checks, runnable on any OS
bash scripts/measure-context.sh      # what every session carries, against its limits
```

CI runs these on every pull request, along with the hook contracts, the unit
tests and ShellCheck. [tests/README.md](tests/README.md) describes each layer.

To contribute, start with [CONTRIBUTING.md](.github/CONTRIBUTING.md). To report
a vulnerability, see [SECURITY.md](.github/SECURITY.md).

## License

[MIT](LICENSE)
