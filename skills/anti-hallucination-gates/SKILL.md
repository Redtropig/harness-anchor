---
name: anti-hallucination-gates
description: Use before saying that something is done, fixed or passing, and before saying that something is not installed, does not exist or was not found. Says what counts as evidence, and what to say without it.
---

# Evidence for what you claim

A claim that something works, or that something does not exist, is worth as much as what you looked at. Look first, and say what you saw.

## "Done", "fixed", "passing"

Name what shows it: the command, its result, and where the output is.

> Fixed in `a1b2c3d`. `npm test` passes, 47 of 47 (`.harness-anchor/npm-test-20261223T140200Z.log`).

This runs a command, shows and saves what it prints, and notes the exit code and the state of the code:

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" run -- npm test
```

A command line with `|` or `&&` goes into quotes: `run -- 'make && ./demo | grep total'`. If any part of a pipe fails, the check has failed.

Four things make evidence worthless, so check them before you rely on it:

- **It is about something else.** Go through `done_criteria` one by one. A green suite is evidence for what its tests cover and for nothing else. If you are not sure what they cover, `/harness-anchor:test-plan` finds out.
- **It is older than the code.** Output from before the last change shows nothing. `evidence.mjs show` says which checks that is true of.
- **The question was changed.** When a test fails, the code changes, not the test. If the test really is wrong, that is a finding for the user. When tests and code change together, say why each test did.
- **It is about your working tree, and you say "committed" or "delivered".** Look at the whole `git status`. Uncommitted files are not "old" or "unrelated" until you have read their diff.

Without evidence, say that, and name the command that would give it: "I have not run the tests; `npm test` would show it." In `feature_list.json` the feature stays `in-progress`.

## "Not installed", "no such function", "nothing tests this"

An empty result says that one search found nothing. Say which one: where you looked and for what, and in a file also when.

> searched PATH, ~/.local/bin and Homebrew's LLVM, not found (as of 2026-12-23)

- **Tools** are often installed and not on PATH: in `~/.local/bin` or `node_modules/.bin`, in Visual Studio before `vcvars64.bat` has run, in Homebrew's keg-only LLVM. For C/C++ tools, `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-tool-discovery.sh" <tool>` knows these places and lists the ones it has searched.
- **Code** may have another name than the one you expect. Search for what it does, ignore case, and include ignored files if they matter.
- **An old note** that something was not found is not evidence today. Look again before you rely on it, and correct the note if it is wrong. Nobody updates such a note when the tool is installed later.

This is about things one can look for. "That approach will not work" is a judgement: give your reasons.

## In feature_list.json

Evidence belongs to a criterion, which you name by its number in `done_criteria`. If its text is changed, the evidence no longer counts. The script enters it, and marks the feature. Do this last, when the feature is finished, because the next change outdates it:

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" run --criterion 1,2 -- npm test
node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" note --criterion 3 "opened docs/export.md in the browser: both tables are there"
node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" pass
```

- This is about the active feature, or the one you name with `--feature <id>`.
- The ledger keeps the exit code, and not what was printed. So a command shows a criterion only if it fails when the criterion does not hold: a test does, and a program that prints a total does not. Compare what it prints, all of it: `run --criterion 1 -- 'python3 -m shop total | grep -x 360'`. If only reading the output can tell, run it without `--criterion`, read it, and enter what you saw as a `note`.
- The ledger keeps the command as you give it, and git tracks that file. So no secret in it: in single quotes, `'$TOKEN'` stays a name.
- `pass` marks the feature if every criterion has a check or a note and the code is still the same. Otherwise it says what is missing.
- What the checks do not say goes into `evidence.notes`: skipped tests, warnings left for later.

Without Node, save the output with `mkdir -p .harness-anchor; set -o pipefail; npm test 2>&1 | tee .harness-anchor/tests-<time>.log`, and write `timestamp`, `commit`, `artifacts`, `notes` and the status by hand. Without `pipefail` the exit code is that of `tee`.

`/harness-anchor:verify` collects all this in a fresh context, and one such run is enough.
