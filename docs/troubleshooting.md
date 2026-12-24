# Troubleshooting

<!-- doc-align: e0058e4ee7dbd0b36de647f1dd9b7298051e2646 · 2026-12-23 · harness-anchor v0.20.0 -->
> **Aligned with commit** [`e0058e4`](https://github.com/Redtropig/harness-anchor/commit/e0058e4ee7dbd0b36de647f1dd9b7298051e2646) (harness-anchor v0.20.0, 2026-12-23).
> What the hooks do was checked against the code and in real sessions (`tests/platform/`). The Windows
> entries were checked on CI and not on a desktop.

- [The start-up text is missing](#the-start-up-text-is-missing)
- [A hook has gone silent](#a-hook-has-gone-silent)
- [The agent does not know AGENTS.md or golden-rules.md](#the-agent-does-not-know-agentsmd-or-golden-rulesmd)
- [The agent does not hear of clang-tidy's findings](#the-agent-does-not-hear-of-clang-tidys-findings)
- [A tool is "not found", and you know it is there](#a-tool-is-not-found-and-you-know-it-is-there)
- [What a message means](#what-a-message-means)
- [init.sh fails](#initsh-fails)
- [The drift report says that its scan is incomplete](#the-drift-report-says-that-its-scan-is-incomplete)
- [Windows](#windows)
- [After updating from an earlier version](#after-updating-from-an-earlier-version)

---

## The start-up text is missing

Ask the agent to quote what harness-anchor told it at the start. In a project that is set up, that is a
block called `<harness-anchor-state>`. In any other project it is one line that names
`/harness-anchor:anchor`.

If there is nothing:

1. `claude plugin list` shows whether the plugin is installed and enabled.
2. Start a new session. A plugin that was just installed is not loaded into one that is running.
3. Run the hook by hand. `claude plugin list --json` prints the plugin's folder as `installPath`.

   ```bash
   echo '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$PWD" bash "/path/to/harness-anchor/hooks/session-start"
   ```

   If this prints JSON, the hook works, and the session does not run it. If it prints nothing, read the
   next entry.

---

## A hook has gone silent

Most of the time a hook is silent because there is nothing to say. It is also silent when it cannot do
its work:

- **It took longer than 5 seconds.** Then it is stopped and prints nothing, because half a message would
  be worse. Measure it:

  ```bash
  time (echo '{"session_id":"t","cwd":"'"$PWD"'"}' | bash "/path/to/harness-anchor/hooks/stop")
  ```

  Five seconds mean that it was stopped. The usual reason is a Python or Node that hangs when it starts:
  a virus scanner, a folder in `PATH` on a network drive that is not there, the Python stub of the
  Microsoft Store. `time python3 -c 'print(1)'` shows it. One of Python and Node is enough, so removing
  the slow one from `PATH` helps. In a very large repository, git itself may take that long.
- **It cannot read `feature_list.json`.** The start-up text then says "Active feature: unknown" and why:
  there is neither Python nor Node, or the file is not valid JSON.
- **There is no `feature_list.json`** here or in a folder above, up to the top of the git repository. Every
  hook but the one at the start needs it. A session that starts in a submodule is not in the project around
  it.

`bash tests/platform/run.sh` in a clone of this repository runs every hook in a real session, without a
login.

---

## The agent does not know AGENTS.md or golden-rules.md

Claude Code reads `AGENTS.md` by itself only if there is no `CLAUDE.md`, `.claude/CLAUDE.md` or
`CLAUDE.local.md` in the project or in a folder above it. Where one of these exists, it is read
*instead*. `golden-rules.md` is never read by itself. `/memory` lists what was loaded.

Two lines settle it, outside backticks. `/harness-anchor:anchor` offers the first and points out the
second:

- `@AGENTS.md` in the `CLAUDE.md` next to `AGENTS.md`. Create that file if the one in the way is
  elsewhere. If `CLAUDE.md` is a link to a shared file, put `@../AGENTS.md` into `.claude/CLAUDE.md`
  instead; Claude Code reads both.
- `@golden-rules.md` in `AGENTS.md`. New projects have it.

---

## The agent does not hear of clang-tidy's findings

Until v0.19.0 a hook ran clang-tidy after each edit. Claude Code does that better now, with a plugin of
Anthropic's: `/plugin install clangd-lsp@claude-plugins-official`. After each edit it passes on what clangd
finds new in the file: compiler errors, and many of the checks in `.clang-tidy`. The static analyzer,
`clang-analyzer-*`, and `bugprone-use-after-move` are not among them (tried with clangd 21 and 23 on
2026-12-23), so `scripts/lint.sh` can still find something in a file that it says nothing about.

It needs `clangd` on `PATH` and a `compile_commands.json` in the project's folder or in `build/`. With CMake,
`-DCMAKE_EXPORT_COMPILE_COMMANDS=ON` writes that file. The Visual Studio generators do not; use Ninja.

If `scripts/lint.sh` reports that a header was not found, its other findings are unreliable. Usually the
build directory is out of date: configure again.

---

## A tool is "not found", and you know it is there

`scripts/cpp-tool-discovery.sh` looks on `PATH`, where installers put tools without adding them to it
(Visual Studio, Homebrew's LLVM, Xcode, `/usr/lib/llvm-*`), and for names with a version such as
`clang-tidy-21`. The line it prints says where it has looked. A copy you have unpacked elsewhere is not
among those places. Put its folder on `PATH`, on Windows by running `vcvars64.bat` first, and ask again:

```bash
bash "/path/to/harness-anchor/scripts/cpp-tool-discovery.sh" clang-tidy clang-format
```

If `AGENTS.md` says that a tool was not found, that was true on the date it names. Correct it.

---

## What a message means

| Message | Meaning |
|---|---|
| `session-handoff.md is N commits behind` | You see this once per session, when the handoff is three or more commits old. `/harness-anchor:session-end` rewrites it. If you do not use it, delete the file and take it out of the list in `init.sh` |
| `This … call has failed 3 times with the same input, and the files git can see were in the same state each time` | For the agent, once, until a file changes. Nothing is said outside git, with more than 10,000 files, or with another repository inside, such as a submodule, because then the state of the files is not known |
| `… is evidence for '…', which has the status pass` | The agent has edited a file that a passed feature names as its evidence |
| `'…' is marked pass, but: …` | For the agent, right after it has marked a feature: a criterion has no evidence, the code has changed since the check, or a file it names is not there. `evidence.mjs pass` marks a feature only if all of that is in order |
| `'…': criterion N has changed, and what shows it was a check of the old one` | Evidence is for what the criterion said, and no longer counts. Run a check for what it says now |
| `Duplicate feature id(s): …`, or without Node `… has more than one feature with the id '…'` | Status and evidence are looked up by id. If a merge has left one feature twice, delete the entry that is wrong. If they are two features, the newer one gets another id |
| `Blocked, and nothing says what for: …` | The entry has the status `blocked` and no `blockedReason`. Whoever reads it has to know what it waits for |
| `Unknown status: …` | It is one of `planned`, `in-progress`, `blocked` and `pass`. With any other, the feature is neither open nor finished |
| `feature_list.json is not valid JSON after this edit`, `… has no list of features …` | The agent has just broken it. `git diff feature_list.json` shows how |
| `… is outside the scope_paths of '…'` | The active feature has said where it lives, and the agent has edited something else. Once per session and file |
| `State files: too long: …` | `progress.md` is over 64 KB, `feature_list.json` over 32, `golden-rules.md` or `AGENTS.md` over 8, or `session-handoff.md` over 4. `/harness-anchor:session-end` helps to shorten them |

Every message is a hint. Nothing is ever blocked.

---

## init.sh fails

It names what is missing. A state file: `/harness-anchor:anchor` writes it. A tool: `init.sh` looks on
`PATH` only, so check the entry above before you install a second copy. For CMake, the reason is in
`.harness-anchor/init-configure.log` or `.harness-anchor/init-build.log`. In an `init.sh` from before v0.20.0
they are `.build-configure.log` and `.build-build.log`.

---

## The drift report says that its scan is incomplete

For `/harness-anchor:gc`, `scripts/doc-drift-scan.sh` looks for sentences about functions that have changed. On stderr it says what
it has covered, and the report passes that on:

| Line | Meaning |
|---|---|
| `skipped — <reason>` | Nothing was searched: no git, no commit to compare with, no documents, or no changed file in a language it knows |
| `not searched — <names>` | Names under three characters. They would match everywhere |
| `… PARTIAL` | Only the first names, or the first lines, were looked at |
| `per-symbol cap 12 hit by <name(count)>` | Of these names, only 12 lines are shown |
| `scanned N symbol(s) x M doc(s), K candidate(s), S shown` | All of it, if `K` and `S` are equal |

The lines are candidates and not errors. A function called `read` or `get` matches a lot of ordinary
prose. The constants at the top of the script set the limits and the list of languages.

It knows functions only, so a sentence about a renamed option or macro goes unnoticed here.

---

## Windows

The hooks need Git Bash, which comes with [Git for Windows](https://git-scm.com/downloads/win).
`hooks/run-hook.cmd` finds it. It skips the bash of WSL, which cannot open Windows paths. If there is no
Git Bash, the hooks do nothing.

- **`$'\r': command not found`** when you run a script by hand: the file was checked out with Windows line
  endings. Delete it and run `git checkout -- .`; `.gitattributes` sets the right ones.
- **`timeout`, `find` or `sort` misbehave** in your own scripts: Windows has programs of the same names in
  `System32`. Put Git's `/usr/bin` first on `PATH`. The hooks do that for themselves.

---

## After updating from an earlier version

[CHANGELOG.md](../CHANGELOG.md) says what was removed and why. Nothing in your projects changes by itself.
These leftovers can go:

- `.harness-anchor/pulse-*`, `flush-warned-*`, `reset-advised-*` and `last-compact.meta`: no hook writes or
  reads them any more.
- `context-budget.md`.
- `PROJECT-TOC.md`. Nothing writes or reads it any more, so it goes out of date. Take it out of the list in
  `init.sh` as well, if it is there, and the line `@PROJECT-TOC.md` out of `AGENTS.md`.
- In `AGENTS.md`, the section "Startup Rules" with its six steps. The file is loaded into every session,
  and shorter is better. `/harness-anchor:anchor` shows the new template: choose "show the difference".

If the plugin's logs were committed before `.harness-anchor/` was ignored:
`git rm -r --cached .harness-anchor`.
