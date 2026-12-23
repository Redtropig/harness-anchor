---
name: anti-hallucination-gates
description: Use before saying that something is done, fixed or passing, and before saying that something is not installed, does not exist or was not found. Says what counts as evidence, and what to say without it.
---

# Evidence for what you claim

A claim that something works, or that something does not exist, is worth as much as what you looked at. Look first, and say what you saw.

## "Done", "fixed", "passing"

Name what shows it: the command, its result, and where the output is.

> Fixed in `a1b2c3d`. `npm test` passes, 47 of 47 (`.harness-anchor/tests-20261223T1402.log`).

Output that has to outlast the session goes to `.harness-anchor/`, which git ignores:

```bash
mkdir -p .harness-anchor; set -o pipefail; npm test 2>&1 | tee .harness-anchor/tests-<time>.log
```

Without `pipefail` the exit code is that of `tee`, and a run that failed looks like one that passed.

Four things make evidence worthless, so check them before you rely on it:

- **It is about something else.** Go through `done_criteria` one by one. A green suite is evidence for what its tests cover and for nothing else. If you are not sure what they cover, `/harness-anchor:test-plan` finds out.
- **It is older than the code.** Output from before the last change shows nothing.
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

```json
"status": "pass",
"evidence": {
  "timestamp": "2026-12-23T14:02:00Z",
  "commit": "a1b2c3d",
  "artifacts": [".harness-anchor/build-20261223T1401.log", ".harness-anchor/tests-20261223T1402.log"],
  "notes": "47 passed, 2 skipped (they need a database). Criterion 3 checked by hand: docs/export.md."
},
"completedAt": "2026-12-23T14:02:00Z"
```

`notes` is the place for what the files do not say: skipped tests, warnings left for later, what was checked by hand and how. `/harness-anchor:verify` collects all this in a fresh context, and one such run is enough: it also satisfies the verification skill of superpowers.
