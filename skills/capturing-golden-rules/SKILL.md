---
name: capturing-golden-rules
description: Use when the same mistake happens again, when a review comment is really a convention, or when the user says it must not happen again. Turns the lesson into a rule in golden-rules.md, which every later session reads.
---

# Golden rules

A fix repairs one place. A rule in `golden-rules.md` keeps the mistake from coming back in another: `AGENTS.md` imports the file, so it is there in every session, and `/harness-anchor:gc` checks new code against it.

## When

- The same kind of mistake happens a second time.
- A review comment turns out to be a convention and not a remark about one line.
- The user says that this must not happen again.

One slip is not enough, and neither is a preference nobody has agreed to.

Ask first whether a check can do the job: a test, a lint rule, a type. It stops the mistake every time, while a rule only asks. If you add one, a rule that names it is still worth a line, because it says why the check is there.

Write the rule in the same turn, while the evidence is in front of you. A rough one now is better than a good one remembered wrongly later.

## How

Add it to `golden-rules.md` with the next free number:

```
### GR-4 — Money is counted in whole cents and converted only in `src/money.py`
- **Why / origin:** `src/discount.py:6` used floats, 25% off 9.02 came out a cent short (a1b2c3d, 2026-12-23, Opus 5.6). Second time after the monthly report.
- **Check:** `grep -rnw --include='*.py' float src/`
```

- **Why / origin** says what went wrong: the error, file and line, and in brackets the commit, the date and the model you are. It lets a later reader decide that the rule has had its day. Without it, nobody dares to delete it.
- **Check** is one command in backticks that prints violations and prints nothing if there are none. `/harness-anchor:gc` runs it in the project's folder, for 5 seconds at most. If no command can tell, write "manual review"; with these words anywhere in the line, nothing is run.
- **[user]** in the origin line marks a rule the user has asked for. Do not reword, merge or remove it without asking.

A fact without a mistake behind it, such as a version, a command or a naming scheme, goes into `AGENTS.md`. A next step goes into the handoff.

## Keeping them few

Thirty rules are about as many as anybody follows. When one misfires, contradicts another, or its cause is gone, propose to remove it. `/harness-anchor:gc` lists those that are older than half a year. The way to find out whether a newer model still needs one is to have it do the work that the rule came from without the rule.
