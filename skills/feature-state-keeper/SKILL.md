---
name: feature-state-keeper
description: Use when starting, advancing, finishing, or blocking a feature. Manages feature_list.json + progress.md + session-handoff.md. Default-FAIL enforced.
---

# Feature state

Three files carry the work from one session to the next. Git tracks them.

| File | Holds |
|---|---|
| `feature_list.json` | Every feature with its `done_criteria`, status and evidence. If another file says something else, this one is right |
| `session-handoff.md` | Where things stand now, and the next action |
| `progress.md` | What each session did, newest first |

To pick up the work, read the handoff and the open features in `feature_list.json`. `progress.md` answers questions about the past.

## The active feature

One feature is `in-progress` at a time, unless AGENTS.md says that this project works on several.

- **The user asks for something else.** Say what is open and in what state before you start, and keep the two apart: the unfinished changes of the active feature do not end up in the same commit. A small fix needs no entry in `feature_list.json` and does not change the active feature. Anything larger becomes a feature: `planned` if it can wait. If it goes first, the active one goes back to `planned`, or to `blocked` with a `blockedReason`.
- **You find more work yourself.** If one of the active feature's criteria needs it, it is part of the feature. If not, mention it, enter what is more than a small fix as a `planned` feature, and go on with the active one.

## Adding a feature

```json
{
  "id": "pdf-export",
  "name": "PDF export",
  "description": "One or two sentences.",
  "status": "planned",
  "done_criteria": ["An invoice of 3 pages opens in Preview and Acrobat", "Unit tests pass"],
  "out_of_scope": ["Styling"],
  "evidence": null,
  "createdAt": "2026-12-23T14:02:00Z",
  "completedAt": null
}
```

- `status` is `planned`, `in-progress`, `blocked` or `pass`.
- `done_criteria` are statements somebody can check. "Works well" is not one.
- `out_of_scope` is optional, for what the user has ruled out. So is `scope_paths`, for a feature that lives in one place: `["src/pay", "migrations/*pay*"]`. You are then told when you edit something else, but not about tests, documents and files that begin with a dot, and later whether its code has changed since it passed.
- `id` is lower case with dashes, never changes, and is used once: status and evidence are looked up by it. `node "${CLAUDE_PLUGIN_ROOT}/scripts/feature-list-validate.mjs" --check <id>` tells whether it is free, archived features included, and suggests another if not.

`feature_list.schema.json` describes the format.

## Finishing one

A feature becomes `pass` when each of its criteria has evidence, made with the code as it is now. So enter it last: the next change outdates it. The `anti-hallucination-gates` skill says what counts: a command has to fail if the criterion does not hold. This enters it and marks the feature:

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" run --criterion 2 -- npm test
node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" note --criterion 1 "opened an invoice in Preview and Acrobat: 3 pages"
node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" pass
```

If one criterion has no evidence, the feature stays `in-progress`, and you say which one and what would settle it.

If one criterion waits for somebody else, such as a comparison that only the user can make, the feature is `blocked`, with the reason in `blockedReason`. The evidence for its other criteria can wait as well. That makes room for the next feature, if the user wants it. When the answer is there, name the feature, or the script takes the active one: `note --feature <id> --criterion <n> "…"`, a check for each of the others, and `pass --feature <id>`.

Most features that are called done and are not have a green suite that never asks for what was promised. Where a mistake would be expensive, tell the user that `/harness-anchor:test-plan` looks for that.

## The other two files

Bring both up to date once per piece of work, when it is done or has to stop. Earlier there is nothing to say yet. If you wait for the end of the session, a compaction may come first.

- **progress.md** gets one short entry: a heading `## <date> — <feature>`, and `###` for headings inside it, because every `##` counts as an entry. `node "${CLAUDE_PLUGIN_ROOT}/scripts/progress-prepend.mjs" progress.md - <<'ENTRY'` reads it from the lines that follow, up to `ENTRY`, and puts it on top without loading the file. Earlier entries stay as they are.
- **session-handoff.md** is rewritten. It starts with `## Next action`: the one concrete thing to do first. The next session is shown that paragraph. After it: what is half done, what was checked (the command, the result, the time), what is only believed, open questions, and what not to touch. 300 words are enough.

`/harness-anchor:session-end` writes both at the end of a session. If the user agrees, it moves old features to `feature_archive.json` and old sessions to `progress-archive.md`, unchanged. Search the archives instead of loading them, and do not edit them.

## With subagents, worktrees and superpowers

- Subagents that work side by side do not write these files. The session that started them does, once, when they are back. They run their checks with `evidence.mjs run --log-only --criterion <n>`, and write down what they have seen with `evidence.mjs note --log-only`. `evidence.mjs add <log>` enters both.
- A worktree has the state files, because they are tracked. It has no logs, because `.harness-anchor/` is not. That is not a sign that something is missing.
- Plans and task lists of superpowers, and its own `progress.md` below `.superpowers/`, hold the steps of the active feature. `feature_list.json` holds the outcome. Do not copy steps into it. Change its status when the plan is done.
