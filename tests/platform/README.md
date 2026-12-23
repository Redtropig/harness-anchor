# Platform tests

These run real Claude Code sessions with the plugin loaded and check what the model and the user
actually get. Only the model is replaced: a small server on localhost answers with replies written in
the test. Hooks, tools, commands, subagents and the assembled context are the real ones, so a change
in Claude Code shows up here. The tests in `tests/hook-contracts/` cannot see such a change, because
they feed the hooks input we wrote ourselves.

No login is needed and no paid call is made.

## Running them

```bash
bash tests/platform/run.sh          # all cases
bash tests/platform/run.sh stop     # cases with "stop" in the file name
```

They need Node and Claude Code. If `claude` is not on your `PATH`, set `CLAUDE_BIN` to the program.
Exit code 2 means that nothing was checked. Set `KEEP_TEMP=1` to keep the temporary projects and
Claude Code's own logs of each session.

CI runs them every Monday, on pull requests that touch what they cover, and on demand
(`.github/workflows/platform.yml`), always with the newest Claude Code. They are not a required check:
they can fail because Claude Code changed, with nothing wrong in the pull request.

## Writing a case

Each file in `cases/` opens with four lines:

| Line | Meaning |
|---|---|
| `Fact` | The Claude Code behaviour the plugin relies on |
| `Source` | Where that behaviour is documented |
| `Checked` | When it was last confirmed, and with which version |
| `Guards` | The part of the plugin that depends on it |

When a case fails, find out first whether the fact still holds. If Claude Code changed, change the
plugin and the four lines. If it did not, the plugin broke.

`lib.mjs` has the helpers. `newProject` makes a committed git project, `plays` turns a list of replies
into a model, and `session` returns every request the model received, every hook that ran, and every
notice the user was shown.
