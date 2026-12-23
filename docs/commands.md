# Command manual

<!-- doc-align: 058ff6a3e2949da0ead26fe9cc50b664a927e685 · 2026-12-23 · harness-anchor v0.19.0 -->
> **Aligned with commit** [`058ff6a`](https://github.com/Redtropig/harness-anchor/commit/058ff6a3e2949da0ead26fe9cc50b664a927e685) (harness-anchor v0.19.0, 2026-12-23).
> Each command was read against its file under `commands/` and the script behind it. Which
> commands the agent can run, and that the others work when typed, is tested in real sessions
> (`tests/platform/cases/commands.test.mjs`). How the agent words its questions is up to the model.

The nine commands: what each one is for, what it writes, and when it refuses.

**Type the plugin prefix**, as in `/harness-anchor:verify`. This manual uses the short names. The
prefix matters most for `/status` and `/verify`: on their own, those run Claude Code's own commands.

| Command | What for | Who can start it | Writes |
|---|---|---|---|
| [`/anchor`](#anchor) | Set a project up | You | The state files |
| [`/cpp-init`](#cpp-init) | Add the C/C++ files | You | Configuration and scripts |
| [`/index-project`](#index-project) | List every file in one place | You | `PROJECT-TOC.md` |
| [`/verify`](#verify) | Is it done? | You and the agent | Logs; code only with `--fix` |
| [`/test-plan`](#test-plan) | What do the tests miss? | You and the agent | A report |
| [`/gc`](#gc) | Does the change fit the project? | You and the agent | A report |
| [`/sanitize`](#sanitize) | C/C++: is memory handled correctly? | You and the agent | A build and a log |
| [`/status`](#status) | Where do things stand? | You and the agent | Nothing |
| [`/session-end`](#session-end) | Leave the project for the next session | You and the agent | The state files |

"The agent" means that Claude can start the command with its Skill tool when it fits. Claude Code asks
you first, unless you have allowed it. No hook starts a command.

Three things hold for all of them:

- **A file you have is never replaced without a question.** `scripts/scaffold.sh` has no way to do it
  except by naming the file in `--overwrite`.
- **You commit.** `/session-end` offers a commit of the state files. No command commits your code.
- **Logs and reports go to `.harness-anchor/`**, which git ignores.

It does not matter in which folder of the project you are. The project is the nearest folder above with a
`feature_list.json`, in the same git repository. `/cpp-init` and `/sanitize` look for the nearest build file
in the same way, so the C/C++ part of a larger project can be a folder of its own.

---

## `/anchor`

Sets a project up. Run it once, at the start; it is safe to run again.

It writes the files that are missing: `AGENTS.md`, `golden-rules.md`, `feature_list.json` with its
schema, `init.sh`, `progress.md` and `session-handoff.md`. For a file that exists it asks: overwrite,
skip, or show the difference. `feature_list.json` and `golden-rules.md` are kept without a question,
because they hold work.

Two files are only added to, if you agree:

- `.gitignore` gets `.harness-anchor/`.
- `CLAUDE.md` gets the line `@AGENTS.md`. Claude Code reads that file *instead of* `AGENTS.md`, so the
  manual would never load without it. If the file in the way is in another folder, a `CLAUDE.md` with
  just that line is created.

Outside a git repository it asks whether to run `git init` first. For a C/C++ project without
`.clang-format` or `.clang-tidy`, it ends by recommending `/cpp-init`. If a file cannot be written, it
reports that and stops.

---

## `/cpp-init`

Adds what a C/C++ project needs, after `/anchor`:

| File | |
|---|---|
| `.clang-format`, `.clang-tidy` | A baseline to change: LLVM style with 4 spaces and 100 columns; bugprone, cert, analyzer and core guidelines checks |
| `scripts/lint.sh` | Runs clang-tidy with the right build directory and, on macOS, the SDK it needs |
| `init.sh` | For CMake and Meson: checks the tools, configures, builds |
| `scripts/sanitizer-build.sh` | For CMake: build and tests with ASan and UBSan |

It looks for the tools first, also where installers put them without adding them to `PATH`. If one was
found off `PATH`, `scripts/lint.sh` looks on `PATH` first and falls back to that place, so that the file
still works for others. If none was found, `AGENTS.md` gets a note of what was searched and when.

It refuses without a `feature_list.json`, and in a project that is not C/C++.

---

## `/index-project`

Writes `PROJECT-TOC.md`: the folders with their number of files, and a line per file that git tracks,
taken from the first comment or sentence in it. Files over 100 KB, binaries and build folders are left
out. The `## Decisions` section is yours and stays.

Most projects do without it: agents find their way by searching. It can help in a very large
repository, and with small models. The start-up text says that the file is there and how many files
have changed since; it does not copy the list into the session.

If the agent keeps looking in the wrong places, add the line `@PROJECT-TOC.md` to `AGENTS.md`. The
list is then there from the start. It is also sent with every request, so it has to be worth its length.

It needs Node.js and a git repository with at least one commit.

---

## `/verify`

Has a feature checked by a subagent that has not seen how the code was written.
`verification-runner` runs `init.sh`, the build, the type check, the tests and the linter, as
`AGENTS.md` says or as the project suggests. Then it goes through the `done_criteria`: met, not met, or
not shown. Where the tests do not touch a criterion, it tries the program itself. It also says whether
the evidence holds for a commit or only for the working tree, and which tests changed together with
the code.

The report is shown as it is. If every criterion is met, you are asked whether to mark the feature as
`pass`, and the evidence goes into `feature_list.json`.

**`--fix`** repairs what the report names, shows every change, and has a new subagent check again. After
two rounds it stops, whatever the result. Without `--fix`, nothing in your project changes.

---

## `/test-plan`

`/verify` runs your tests. This asks whether they are the right ones. The subagent `coverage-analyst`
lists what the spec promises and where the code is fragile, and looks for a test of each. It also finds
tests that exist and never run, such as a file whose name the runner does not match, or a binary that
was never registered with `add_test`.

It recommends the fewest tests that would close the gaps. Where it cannot tell what the right answer
is, it asks you instead of making one up. The report is saved as `.harness-anchor/coverage-<time>.md`.
Offered, not done: writing the tests.

You can name a feature or a path.

---

## `/gc`

Asks whether recent changes still fit the project. It has nothing to do with `git gc`. The subagent
`drift-analyst` looks at what is not committed, or at what the branch has changed:

- **Rules:** it runs the check of every rule in `golden-rules.md` and reads the change for the rest. A
  check that is broken is reported as broken, not as passed.
- **Documents:** sentences about functions the change has touched, and commands or files it has renamed.
- **Code:** something written a second time, code nobody uses, a second way of handling errors.

The report is saved as `.harness-anchor/drift-<time>.md`. You are offered to fix a finding, to turn it
into a rule, or to leave it. Nothing changes without your answer.

The scan of the documents has limits and names them: it knows functions and not variables, skips names
under three characters, and shows at most 12 lines per name and 400 in all. If one of the limits was
reached, the report says that this part is incomplete.

You can name a feature or a path.

---

## `/sanitize`

Builds a C/C++ project with sanitizers and runs its tests: ASan and UBSan together, or TSan if the
symptom points to threads. It uses `scripts/sanitizer-build.sh` if there is one. The output is saved as
`.harness-anchor/sanitize-<which>-<time>.log`, and the result is one of three:

| Result | Meaning |
|---|---|
| CLEAN | Nothing was found on the paths the tests took |
| DIRTY | Something was found: what, where, and a proposal |
| NOT RUN | The tools failed before a test ran. That says nothing about the code |

TSan does not exist on Windows, and MSVC has no UBSan. The `cpp-sanitizers` skill has the alternatives.
The command refuses in a project that is not C/C++.

---

## `/status`

Prints the active feature, the number of features by status, the git status, the age
of the index, the first lines of the handoff, and whether a state file has grown too long. The text
comes from `scripts/status-report.sh` and is always laid out the same. It changes nothing.

---

## `/session-end`

Leaves the project so that a session that knows nothing of this one can go on:

1. `scripts/session-end-precheck.sh` collects the facts: the active feature, the result of `init.sh`
   (60 seconds at most), problems in the ledger, what is not committed, possible secrets in the state
   files. If that fails, the command stops, because everything after it writes files.
2. `session-handoff.md` is rewritten, the next action first. The next session is shown that paragraph,
   and how many commits old it is.
3. `progress.md` gets an entry at the top, for the work that is not in it yet.
4. `feature_list.json` is updated and sorted, open features first. `pass` needs evidence for every
   criterion, and the command refuses without it. If an older `pass` has none, or its files are gone,
   you are asked whether to run the check or to take the `pass` back.
5. One question covers the rest, as far as it applies: archive old entries, write down a lesson that is
   only in the chat, rebuild the index, commit the state files.

**Archiving** keeps the newest 20 sessions in `progress.md` and the newest 10 passed features in
`feature_list.json`, and moves the others, unchanged, to `progress-archive.md` and
`feature_archive.json`. It refuses to touch a ledger that does not parse.

A line that looks like a password or a key is named before any commit. Your code is never committed.

---

[README](../README.md) · [Design notes](design.md) · [Troubleshooting](troubleshooting.md) ·
[Changelog](../CHANGELOG.md)
