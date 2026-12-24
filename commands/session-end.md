---
description: Use at the end of a session. Writes the handoff and the progress entry, updates the features, and offers to commit the state files.
allowed-tools: Read, Write, Edit, Bash, AskUserQuestion
---

# /harness-anchor:session-end

Leave the project so that the next session, which knows nothing of this one, can go on. This is for a pause. Finishing a branch with a review and a pull request is another matter, for which superpowers has a skill.

1. **Get the facts.**

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/session-end-precheck.sh" --target "$(pwd)"
   ```

   It prints the active feature, the result of `init.sh`, old entries that could be archived, problems in the ledger, what has shown each criterion, what `AGENTS.md` names and is gone, what is uncommitted, and possible secrets in the state files. If it says `un-anchored`, the project does not use these files: say so and stop. If it fails, pass on the error and stop: what follows writes files, and should not rest on guesses.

   A line `Project folder:` means that you are in a folder below the project. The files in the next steps are in the folder it names.

2. **Mark what is finished.** If nothing is left to do or to wait for in the active feature, enter a check for each criterion that has none, or none since the last change, and mark it:

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" run --criterion <n> -- <command>
   node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" pass
   ```

   If it can only wait for somebody, it becomes `blocked`, with a `blockedReason`. Otherwise it stays `in-progress`, and its evidence can wait.

3. **Write `session-handoff.md`.** The `feature-state-keeper` skill has the format. `## Next action` comes first, because the next session is shown that paragraph. What was checked goes under `## Checked`, with the command, the result and the time. What nobody has checked goes under `## Said, not checked`, also if it is probably right: whoever reads this cannot ask, and takes it as it stands.

4. **Add an entry to `progress.md`** for the work that is not in it yet: what was achieved, the evidence, what is open, what was decided and why. It starts with one heading, `## <date and time> — <feature>`. Headings inside it are `###`, because every `##` counts as an entry.

   ```bash
   node "${CLAUDE_PLUGIN_ROOT}/scripts/progress-prepend.mjs" progress.md <file with the entry>
   ```

5. **Update `feature_list.json`**, if a status has changed. If the user asks for `pass` and a criterion has no evidence, say which, and leave the feature `in-progress`.

   Two problems the facts may show:
   - Two entries with one id. If a merge has left one feature twice, keep the entry that is right. If they are two features, the newer one gets another id.
   - A `pass` without evidence, with evidence that was not found, or whose own code has changed since (a log that is only in another checkout is fine): name the feature and ask whether to run the check now or to take the `pass` back. Taken back, it becomes `in-progress`, or `planned` while another feature is active. Never change it without asking.

6. **Ask about the rest**, in one question, and only about what applies:
   - *Archive old entries?* `node "${CLAUDE_PLUGIN_ROOT}/scripts/state-archive.mjs" --target "$(pwd)"` moves them, unchanged, into files that git tracks. `AGENTS.md` and `golden-rules.md` are not archived; if one is too long, propose what to cut. Rules marked `[user]` stay as they are.
   - *Anything learned that is not in a file yet?* A mistake that came back becomes a golden rule, a fact goes into `AGENTS.md`.
   - *Correct `AGENTS.md`?* Look at each line under `### Instructions`: does the text send its reader to something that is gone? Then propose the new line. The next session would follow the old one.
   - *Commit the state files?* Only these, with a message such as `chore: handoff for <feature>`. Code is not part of it. If code is uncommitted, say so: a feature that is `pass` while its code is not committed cannot be built from the repository. Do not call a change old or unrelated without having read its diff.

   Before any commit, run the script of step 1 again, with `--skip-init`, because these files have changed since. Name each line marked `SECRET?` and recommend to remove the value.

The `.mjs` scripts need Node. Without it, write the entry and the status by hand, and leave the archiving.
