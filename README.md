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
brainstorm, plan, TDD, review. harness-anchor gives it *environment and state
discipline*: where am I, which feature is active, what counts as "done", and
what to do when stuck. It is built to work alongside superpowers and does not
require it.

harness-anchor never blocks a tool call. It keeps state in files tracked by git,
reads them back when a session starts, and asks the agent for evidence before it
calls anything done.

## The failure modes it's built around

**"Done." — with nothing run.** Every criterion starts out unmet. A feature with
`status: pass` and `evidence: null` is invalid under the scaffolded
`feature_list.schema.json`, and `/session-end` refuses to record it. Evidence
means a path you can open: a build log, test output, a lint report.

**"That's not installed." — after checking one place.** The same rule runs in
reverse. Saying that something is absent requires the scope searched and the
date checked: `searched PATH + VS-bundled LLVM, not found (as of 2026-07-31)`.
An empty `command -v` only shows that a tool is not on `PATH`: VS-bundled LLVM
needs `vcvars`, and Homebrew's is keg-only.

**State that lived in the chat, and a compaction ate it.** Feature status,
progress and handoff live in files. The plugin speaks up when that memory is most
at risk: as context fills up, when compaction is about to run, right after it,
and when the handoff has fallen behind your commits.

**The change that quietly grew.** One active feature at a time. Scope growth is
flagged in your prompts ("while you're at it, …") and in the agent's own
actions, such as writing a new module while a feature is still in progress.

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/lifecycle-dark.svg">
  <img src=".github/assets/lifecycle-light.svg" width="100%" alt="Five moments in one session. SessionStart, UserPromptSubmit, PostToolUse and PostToolUseFailure add context for the agent. PreCompact tells the compaction summary what to keep. Stop shows a message to you. Skills and commands write the state files, which are tracked in git, and the next SessionStart reads them back.">
</picture>

A session then opens with this in the agent's context. It is real output from an
anchored project, with only the path shortened:

```text
<harness-anchor-state>
Plugin:           harness-anchor v0.18.0
Project root:     /Users/you/invoice-service
Active feature:   feat-3: PDF export pipeline
Project type:     generic
Platform:         darwin
TOC freshness:    fresh (3f3989cc3e66)
Golden rules:     3 rule(s) — /gc scans changed code against them
Last session handoff (first 10 lines):
# Session Handoff
Last updated: 2026-07-30
Active feature: feat-3
Next action: wire the renderer into the CLI, then run scripts/lint.sh
</harness-anchor-state>
```

## Install

| You need | For |
|---|---|
| Claude Code, git and bash | Everything. On Windows, bash comes from [Git for Windows](https://git-scm.com/downloads/win) |
| Python 3 or Node.js, either one | Reading `feature_list.json`. With neither, the hooks still run and skip the checks that depend on it |
| Node.js | `/index-project`, and the archival and ledger checks in `/session-end` |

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

Start a new session and ask the agent to quote its `<harness-anchor-state>`
banner. If there isn't one, see
[troubleshooting](docs/troubleshooting.md#1-sessionstart-banner-missing-after-install).

To update, run `claude plugin update harness-anchor@harness-anchor-local`.
Claude Code leaves auto-update off for third-party marketplaces.

## Quick start

Run these in Claude Code, inside a git repository:

1. **`/harness-anchor:anchor`** scaffolds the state files and has git ignore
   `.harness-anchor/`, where the hooks keep their logs. It asks before it
   changes a file you already have.
2. Fill in `AGENTS.md`, and replace the example entry in `feature_list.json`
   with your first real feature.
3. **`/harness-anchor:index-project`** builds `PROJECT-TOC.md`, a one-line
   summary of every tracked file. It needs at least one commit.
4. Work as usual. The hooks and skills run on their own.
5. **`/harness-anchor:verify`** checks the build, lint and tests before you mark
   a feature `pass`.
6. **`/harness-anchor:session-end`** writes the handoff, logs progress, and
   offers a commit.

## Commands

> [!NOTE]
> Type these with the plugin prefix, as in `/harness-anchor:verify`. The prefix
> matters most for `/status` and `/verify`: on their own, those names run Claude
> Code's own commands.

| Command | What it does |
|---|---|
| `/anchor` | Scaffold the state files. Asks before overwriting any |
| `/index-project` | Build or rebuild `PROJECT-TOC.md` from the files git tracks |
| `/status` | Read-only snapshot of the active feature, git tree, index and handoff |
| `/verify` | Run build, lint and tests in a fresh context, and report evidence paths |
| `/test-plan` | Find coverage gaps, including paths the test runner never reaches |
| `/gc` | Scan changed code for drift. Reports only; unrelated to `git gc` |
| `/session-end` | Write the handoff, log progress, then offer archival and a commit |
| `/cpp-init` | C/C++: add clang-format, clang-tidy, lint and build-system files |
| `/sanitize` | C/C++: build with ASan and UBSan, run the tests, report with a log path |

`/verify` changes nothing by default. With `--fix` it applies the fixes its own
report recommends, for at most two cycles, and checks again after each one.

Arguments, prerequisites and outputs are in the [command manual](docs/commands.md).

## Skills

Claude loads these when the task matches, so you don't have to invoke them.

| Area | Skills |
|---|---|
| State | `project-indexing`, `feature-state-keeper`, `init-verification` |
| Evidence | `anti-hallucination-gates`, `self-correction-loop`, `test-coverage-design` |
| Governance | `capturing-golden-rules`, `context-budget-discipline`, `docs-lookup` |
| C/C++ | `cpp-build-systems`, `cpp-static-analysis`, `cpp-formatting`, `cpp-sanitizers` |
| Meta | `using-harness-anchor`, injected when a session starts |

`docs-lookup` tries a documentation MCP server first if you have one, such as
Context7 or Microsoft Learn, and falls back to web search.

## Subagents

| Subagent | Used by | Job |
|---|---|---|
| `verification-runner` | `/verify` | Run the checks and compare results with the criteria |
| `coverage-analyst` | `/test-plan` | Derive what must be tested from the code and the spec |
| `drift-analyst` | `/gc` | Compare changed code with `golden-rules.md` |
| `cpp-build-doctor` | Failed C/C++ builds | Find the root cause in the compiler output |
| `index-curator` | Index rebuilds | Rebuild `PROJECT-TOC.md` |

The first three grade work in a fresh context, so the agent that wrote the code
is not the one judging it. Only `index-curator` has the Write tool. The others
report, and leave the changes to the agent that called them.

## Hooks

| Event | What it does | Reaches |
|---|---|---|
| `SessionStart` | Injects the state banner, the file index and a slimmed set of working rules | Agent |
| `UserPromptSubmit` | Flags wording that widens the scope while a feature is in progress | Agent |
| `PostToolUse` | Flags repeated identical calls, a filling context, new modules mid-feature, and edits that put a passed feature's evidence in doubt. Runs clang-tidy on C/C++ edits when `compile_commands.json` exists | Agent |
| `PostToolUseFailure` | Says so, once, when the same call has failed three times and the files have not changed in between | Agent |
| `PreCompact` | Tells the compaction summary what else to keep: the active feature, how far each criterion is met, and decisions not yet in a file. Records the branch, uncommitted files and handoff age for the notice after compaction | The summary |
| `Stop` | Mentions, at most once per session, that the handoff is three or more commits behind | You |

Until a project has a `feature_list.json`, only `SessionStart` says anything. The
others look for that file and stay silent without it.

Every hook also stays silent when a tool it needs is missing. A hook that runs
longer than 5 seconds is stopped, emits nothing and exits 0.
`scripts/validate-anchor.sh` checks that every registered hook carries that
watchdog, and [`tests/platform/`](tests/platform/README.md) runs each one in a real
Claude Code session.

## What it deliberately does not do

- **It never blocks.** No hook returns `deny` or `block`. The agent can read a
  warning and overrule it.
- **It never refactors on its own.** `/gc` reports drift and stops there.
- **It makes no network calls and installs nothing.** The hooks and scripts are
  bash, plus a few Node scripts that use only built-in modules.
- **Its context cost is bounded.** SessionStart injects at most 9,500
  characters, about 2,400 tokens. The listing of skills, subagents and commands
  adds roughly 1,600 more to each session; `claude plugin details harness-anchor`
  prints the current estimate.

## C/C++ projects

The build system is detected for you: CMake, Meson, Make or Bazel. `/cpp-init`
adds `.clang-format`, `.clang-tidy` and `scripts/lint.sh`. CMake and Meson
projects also get a matching `init.sh`, and CMake projects get
`scripts/sanitizer-build.sh`.

When clang-tidy is on `PATH` and `compile_commands.json` exists, PostToolUse
checks each C/C++ file the agent edits. `/sanitize` builds with ASan and UBSan
and runs the tests. `cpp-build-doctor` reads the compiler output when a build
breaks.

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
none of them, the plugin version and project type still resolve in pure bash.
Checks that depend on the feature ledger are skipped rather than reported as
zero.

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
bash scripts/measure-context.sh      # SessionStart injection against its cap
```

CI runs these on every pull request, along with the hook contracts, the unit
tests and ShellCheck. [tests/README.md](tests/README.md) describes each layer.

To contribute, start with [CONTRIBUTING.md](.github/CONTRIBUTING.md). To report
a vulnerability, see [SECURITY.md](.github/SECURITY.md).

## License

[MIT](LICENSE)
