---
name: feature-state-keeper
description: Use when starting, advancing, finishing, or blocking a feature. Manages feature_list.json + progress.md + session-handoff.md. Default-FAIL enforced.
---

# Feature state

Three files carry the work from one session to the next. Git tracks them.

| File | Holds |
|---|---|
| `feature_list.json` | Every feature with its `done_criteria`, status and evidence. If another file says something else, this one is right |
| `session-handoff.md` | Where things stand now, and the next action. Rewritten each time |
| `progress.md` | What each session did, newest first |

To pick up the work, read the handoff and the top of `feature_list.json`, where the open features are. `progress.md` answers questions about the past.

## The active feature

One feature is `in-progress` at a time, unless AGENTS.md says that this project works on several.

- **The user asks for something else.** Say what is open and in what state before you start. If the new request goes first, the active feature goes back to `planned`, or to `blocked` with a `blockedReason`, and its unfinished changes do not end up in the same commit. If it can wait, it becomes `planned`.
- **You find more work yourself.** Add it as `planned` and tell the user. Do not start it.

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
- `out_of_scope` is optional, for what the user has ruled out.
- `id` is lower case with dashes, never changes, and is used once: status and evidence are looked up by it. `node "${CLAUDE_PLUGIN_ROOT}/scripts/feature-list-validate.mjs" --check <id>` tells whether it is free, archived features included, and suggests another if not.

`feature_list.schema.json` describes the format.

## Finishing one

A feature becomes `pass` when each of its criteria has evidence. The `anti-hallucination-gates` skill says what counts and shows the entry. If one criterion has none, the feature stays `in-progress`, and you say which one and what would settle it.

## The other two files

- **progress.md** gets a short entry when something is achieved, not only at the end: a compaction may come first. `node "${CLAUDE_PLUGIN_ROOT}/scripts/progress-prepend.mjs" progress.md <file with the entry>` puts it on top without loading the file. Earlier entries stay as they are.
- **session-handoff.md** starts with `## Next action`: the one concrete thing to do first. The next session is shown that paragraph. After it: what is half done, the state of build and tests with the time, open questions, and what not to touch. 300 words are enough.

`/harness-anchor:session-end` writes both at the end of a session. It also sorts the features and, if the user agrees, moves old ones to `feature_archive.json` and old sessions to `progress-archive.md`, unchanged. Search the archives instead of loading them, and do not edit them.

## With subagents, worktrees and superpowers

- Subagents that work side by side do not write these files. The session that started them does, once, when they are back.
- A worktree has the state files, because they are tracked. It has no logs, because `.harness-anchor/` is not. That is not a sign that something is missing.
- Plans and task lists of superpowers hold the steps of the active feature. `feature_list.json` holds the outcome. Do not copy steps into it. Change its status when the plan is done.
