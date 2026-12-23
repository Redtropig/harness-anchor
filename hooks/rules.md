How this project tracks its work:

1. `feature_list.json` names the active feature and when it is done. A feature becomes `pass` when each of its `done_criteria` has been shown with the code as it is now, committed or not. Green tests are evidence for what they test and for nothing else.
   Evidence comes last, when nothing is left to do or to wait for: `node "${CLAUDE_PLUGIN_ROOT}/scripts/evidence.mjs" run --criterion 1,2 -- <command>` enters a check, and `pass` marks the feature or says what is missing. `--help` says more.
2. One feature is active at a time. One that can only wait for somebody becomes `blocked`, with a `blockedReason`, and makes room for the next. A request outside it is separate work: say so before you start on it, and keep it out of the active feature's changes. A small fix needs no entry in `feature_list.json`, anything larger does.
3. The files are the memory between sessions: status in `feature_list.json`, history in `progress.md`, the next action in `session-handoff.md`. Bring them up to date once, when a piece of work is done or has to stop.
4. "Not installed" or "there is no such thing" comes with the places you searched, in a file also with the date.
5. What a tool or library does comes from its documentation or from trying it, and you say which. Otherwise say that it is unverified.
