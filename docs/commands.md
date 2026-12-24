# Command manual

<!-- doc-align: 9f8b100af9771e3e4ead6120a167a1b89c84b49c · 2026-12-23 · harness-anchor v0.21.0 -->
> **Aligned with commit** [`9f8b100`](https://github.com/Redtropig/harness-anchor/commit/9f8b100af9771e3e4ead6120a167a1b89c84b49c) (harness-anchor v0.21.0, 2026-12-23).
> Each command was read against its file under `commands/` and the script behind it. Which
> commands the agent can run, and that the others work when typed, is tested in real sessions
> (`tests/platform/cases/commands.test.mjs`). How the agent words its questions is up to the model.

The eight commands: what each one is for, what it writes, and when it refuses.

**Type the plugin prefix**, as in `/harness-anchor:verify`. This manual uses the short names. The
prefix matters most for `/status` and `/verify`: on their own, those run Claude Code's own commands.

| Command | What for | Who can start it | Writes |
|---|---|---|---|
| [`/anchor`](#anchor) | Set a project up | You | The state files |
| [`/cpp-init`](#cpp-init) | Add the C/C++ files | You | Configuration and scripts |
| [`/verify`](#verify) | Is it done? | You and the agent | Logs; code only with `--fix` |
| [`/test-plan`](#test-plan) | What do the tests miss? | You and the agent | A report |
| [`/gc`](#gc) | Does the change fit the project? | You and the agent | A report |
| [`/sanitize`](#sanitize) | C/C++: is memory handled correctly? | You and the agent | A build and a log |
| [`/status`](#status) | Where do things stand? | You and the agent | Nothing |
| [`/session-end`](#session-end) | Leave the project for the next session | You and the agent | The state files |

"The agent" means that Claude can start the command with its Skill tool when it fits. Claude Code asks
you first, unless you have allowed it. No hook starts a command. Nor does a command change what you are
asked about: each program and each edit it needs goes by your own permissions. Only the script behind
`/status`, which reads and prints, runs without a question.

Three things hold for all of them:

- **A file you have is never replaced without a question.** `scripts/scaffold.sh` replaces only what is
  named in `--overwrite`, and an `init.sh` from `/anchor` that nobody has changed since.
- **You commit.** `/session-end` offers a commit of the state files. No command commits your code.
- **Logs and reports go to `.harness-anchor/`**, which git ignores.

What counts as evidence, and the script that enters it, is [at the end](#evidence).

It does not matter in which folder of the project you are. The project is the nearest folder above with a
`feature_list.json`, in the same git repository. `/cpp-init` and `/sanitize` find the C/C++ project in the
same way, by its build file, so it can be a folder of its own in a larger project.

---

## `/anchor`

Sets a project up. Run it once, at the start; it is safe to run again.

It writes the files that are missing: `AGENTS.md`, `golden-rules.md`, `feature_list.json` with its
schema, `init.sh`, `progress.md` and `session-handoff.md`. A file you have is kept: none of them is
offered to be replaced by an empty form. Only for what an older version of the plugin has written it
asks: overwrite, skip, or show the difference.

Three files are only added to, if you agree:

- `.gitignore` gets `.harness-anchor/`.
- `CLAUDE.md` gets the line `@AGENTS.md`. Claude Code reads that file *instead of* `AGENTS.md`, so the
  manual would never load without it. If the file in the way is in another folder, a `CLAUDE.md` with
  just that line is created.
- An `AGENTS.md` of your own gets the line `@golden-rules.md`, so that the rules load with it.

If you have an `init.sh` of your own, it says that `/session-end` and `/verify` are going to run it.

Start a new session afterwards, or type `/clear`. Claude Code reads `AGENTS.md`, and the hook gives the
agent the rules and the state, when a session starts.

Outside a git repository it asks whether to run `git init` first. For a C/C++ project without
`.clang-format` or `.clang-tidy`, it ends by recommending `/cpp-init`. If a file cannot be written, it
reports that and stops.

---

## `/cpp-init`

Adds what a C/C++ project needs, after `/anchor`:

| File | |
|---|---|
| `.clang-format`, `.clang-tidy` | A baseline to change: LLVM style with 4 spaces and 100 columns; bugprone, cert, analyzer and core guidelines checks |
| `scripts/lint.sh` | Runs clang-tidy with the right build directory and, on macOS, the SDK it needs. It ends with 1 if there are findings |
| `init.sh` | For CMake and Meson: looks for the tools and configures. It does not build |
| `scripts/sanitizer-build.sh` | For CMake: build and tests with ASan and UBSan, or with TSan |

They build in `.build/`, or with Meson in `builddir/`. Git does not see either. `init.sh` makes a link
`compile_commands.json` to the one in there, unless you have one. A `.clang-format` or `.clang-tidy` further up
in the repository holds for a folder below it, so none is written next to it.

It looks for the tools first, also where installers put them without adding them to `PATH`. If one was
found off `PATH`, `scripts/lint.sh` looks on `PATH` first and falls back to that place, so that the file
still works for others. If none was found, `AGENTS.md` gets a note of what was searched and when.

It refuses without a `feature_list.json`, and in a project that is not C/C++.

---

## `/verify`

Has a feature checked by a subagent that has not seen how the code was written.
`verification-runner` runs `init.sh`, the build, the type check, the tests and the linter, as
`AGENTS.md` says or as the project suggests. Then it goes through the `done_criteria`: met, not met, or
not shown. Where the tests do not touch a criterion, it tries the program itself. It also says whether
the evidence holds for a commit or only for the working tree, and which tests changed together with
the code.

The report is shown as it is. If every criterion is met, you are asked whether to mark the feature as
`pass`. The checks then go into `feature_list.json`, [each with the criteria it is for](#evidence). If
the code has changed since the subagent looked, the feature is not marked.

A green report says that the tests pass, and not that they are the right ones. Where a mistake would be
expensive, run [`/test-plan`](#test-plan) first.

If you ask whether everything still works, it does not need the subagent: it runs the commands again that have
shown the finished features, after you have seen [the list](#evidence).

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
- **Documents:** sentences about what the change has renamed, removed or made behave in another way.
- **Instructions:** files, links, imports, npm scripts and make targets that `AGENTS.md` or `CLAUDE.md` names
  and that are not there any more, with the commit that removed them, if there is one yet. A path in backticks
  that git has never had is taken for an example. Not noticed are a script or a target that another folder of
  the project has, and scripts that pnpm, yarn or bun start without `run`.
- **Code:** something written a second time, code nobody uses, a second way of handling errors.

The report is saved as `.harness-anchor/drift-<time>.md`. You are offered to fix a finding, to turn it
into a rule, or to leave it. Nothing changes without your answer.

It also names rules that are older than half a year. A rule is there because a model made a mistake, and a
newer one may not make it. The date and the model are in the rule's "Why / origin" line, or else the date
is that of the commit that brought it. Rules marked `[user]` are left out.

You can name a feature or a path.

---

## `/sanitize`

Builds a C/C++ project with sanitizers and runs its tests: ASan and UBSan together, or TSan if the
symptom points to threads. It uses `scripts/sanitizer-build.sh` if there is one, which refuses to call a run
green in which no test ran or the flags never reached the compiler. The output is saved as
`.harness-anchor/sanitize-<which>-<time>.log`, and the result is one of three:

| Result | Meaning |
|---|---|
| CLEAN | Nothing was found on the paths the tests took |
| DIRTY | Something was found: what, where, and a proposal |
| NOT RUN | No test ran, or none was built with a sanitizer. That says nothing about the code |

TSan does not exist on Windows, and MSVC has no UBSan. The `cpp-sanitizers` skill has the alternatives.
The command refuses in a project that is not C/C++.

---

## `/status`

Prints the active feature, the number of features by status, what has shown each criterion and whether
the code has changed since, the git status, the first lines of the handoff, and whether a state file has
grown too long. The text comes from `scripts/status-report.sh` and is always laid out the same. It changes
nothing.

The last line is for Claude Code's own [`/goal`](https://code.claude.com/docs/en/goal). If you paste it,
the session goes on by itself until a second model finds that the feature has passed, for at most 20
turns.

---

## `/session-end`

Leaves the project so that a session that knows nothing of this one can go on:

1. `scripts/session-end-precheck.sh` collects the facts: the active feature, the result of `init.sh`
   (60 seconds at most), problems in the ledger, what has shown each criterion, lines of `AGENTS.md` that
   name what is gone, what is not committed, possible secrets in the state files. If that fails, the
   command stops, because everything after it writes files.
2. If the active feature is finished, a check is [entered](#evidence) for every criterion that has none since
   the last change, and it is marked.
   If it only waits for somebody, it becomes `blocked`, with the reason.
3. `session-handoff.md` is rewritten, the next action first. The next session is shown that paragraph,
   and how many commits old it is. What was checked stands apart from what is only said, because the next
   session cannot ask and takes both for true.
4. `progress.md` gets an entry at the top, for the work that is not in it yet.
5. `feature_list.json` is updated. `pass` needs evidence for every criterion, and the command refuses
   without it. If an older `pass` has none, or its files are gone,
   you are asked whether to run the check or to take the `pass` back.
6. One question covers the rest, as far as it applies: archive old entries, write down a lesson that is
   only in the chat, correct `AGENTS.md`, commit the state files.

**Archiving** keeps the newest 20 sessions in `progress.md` and the newest 10 passed features in
`feature_list.json`, or fewer if the file is longer than 32 KB, and moves the others, unchanged, to
`progress-archive.md` and `feature_archive.json`. It refuses to touch a ledger that does not parse.

Before any commit the state files are searched once more, and a line that looks like a password or a key is
named. Your code is never committed.

---

## Evidence

Not a command, but what several of them rest on. `scripts/evidence.mjs` enters into `feature_list.json`
what a check has shown. The agent runs it, and so can you, in any folder of the project:
`node /path/to/harness-anchor/scripts/evidence.mjs`, followed by one of these. `claude plugin list --json`
prints the plugin's folder as `installPath`.

| | |
|---|---|
| `run --criterion 1 -- npm test` | Runs the command, shows and saves what it prints, and enters it for the first criterion if it passes. `--criterion` can be repeated |
| `note --criterion 2 "opened it in Preview: 3 pages"` | For what no command can tell. It is tied to the code as it is when you enter it. A second note for the same criteria replaces the first |
| `add <log>` | Enters what a reviewer has checked or noted with `--log-only`, which leaves the ledger alone. A check that failed takes the earlier success of the same command out, so give it all logs of the review at once |
| `pass` | Marks the feature, if every criterion has a check or a note and the code has not changed since. Otherwise it says what is missing |
| `show` | What there is for each criterion, and what the blocked features wait for |
| `recheck` | Lists the commands that have shown the features that are `pass`, each once. The line at its end, `recheck --run <key>`, runs them and says which ones fail now. The ledger stays as it is |
| `goal` | The line for `/goal` that `/status` ends with |

`recheck` is about every feature that is `pass`, the others are about the active one. With `--feature`, each is
about the one you name. An entry looks like this:

```json
{
  "criteria": [1, 2],
  "asked": ["5f0c1a97", "e21b7d04"],
  "command": "npm test",
  "exit": 0,
  "at": "2026-12-23T14:02:00.512Z",
  "commit": "a1b2c3d4e5f6",
  "fingerprint": "9c1f3a62d07be845",
  "log": ".harness-anchor/npm-test-20261223T140200Z.log"
}
```

- **The criteria** are named by their numbers, and `asked` has a short id for the text of each. If you put the
  list into another order, the evidence goes along. If you change what a criterion says, it has none any more.
- **The fingerprint** stands for the code: a checksum over the names and contents of the files that git
  knows or would add. It is the same before and after a commit, and in every checkout. `README.md` and other
  prose, the state files and what a build leaves behind do not count. Outside git and during a merge conflict
  there is no fingerprint, and `pass` then says that it cannot tell whether the code has changed.
- **Checks that write files.** If a check only writes files that git does not track, such as a report, nothing
  is out of date after that, nor after they are deleted. Its entry then has a second fingerprint, `before`,
  from before it ran. `run` names these files, and `pass` says so if it has relied on that.
- **Code that changes while a check runs.** Nobody can tell then which version the check has seen, so it is not
  entered, whoever has changed the code: run it again. A command that formats the code and then tests it counts
  the second time, when there is nothing left to format. One that changes a file git tracks every time has to
  put it back at its end, or work on a copy.
- **The log** stays on the machine where the check ran. In another checkout the command says how to get
  the same again.
- **Later changes.** Once a feature has passed, the code goes on changing for other reasons, so nobody
  complains about its age. If a feature lives in one place, say so with
  `"scope_paths": ["src/pay", "migrations/*pay*"]`. `/status` and `/session-end` then tell when the files
  there are no longer the ones that were checked, and the agent hears, once per file, when it edits another
  one while the feature is active. Tests and documents are left out of that.
- **Does it still hold?** Nobody looks at a feature again once it has passed, and a later change can break it.
  `recheck` runs its commands with the code as it is now. A command that changes the code while it runs shows
  nothing, even if it ends well. What somebody has only looked at is named, because no command can do that again,
  and so is `feature_archive.json`, whose features are left out. If a check has left a server running, stop it
  before the next time, or the old one may answer.
- **Whose commands are they?** The ledger comes with the repository, so in one that you have cloned, somebody else
  has written them, and when they are run, Claude Code's question names only the script. That is why they are
  listed first, in full, and why `--run` takes a key that stands for that list. If the ledger has been written
  since, you get the list again. A list of more than 20,000 characters has no key, because an agent would see
  only its beginning: take the features one by one.
- **By hand** is for a computer without Node: `timestamp`, `commit`, `artifacts` with files, `notes`, and the
  status. That does not say which criterion it is for, so where there is Node, neither `pass` nor the hook
  takes it for enough. A feature that has passed on such evidence before stays as it is.

`run` runs what it is given, and `recheck --run` what is in the ledger. Claude Code asks you before the agent
does that, as for any command. If you tell it not to ask for this script any more, you allow every command
that goes through it. The command is
entered as it was given, into a file that git tracks, so keep secrets out of it: in single quotes, `'$TOKEN'`
stays a name.

---

[README](../README.md) · [Design notes](design.md) · [Troubleshooting](troubleshooting.md) ·
[Changelog](../CHANGELOG.md)
