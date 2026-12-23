# Golden rules

<!--
Mistakes that have happened twice, as rules. AGENTS.md imports this file, so the rules are there
in every session, and /harness-anchor:gc checks new code against them. A rule looks like this:

### GR-<number> — Money is counted in whole cents and converted only in src/money.py
- **Why / origin:** src/discount.py used floats and lost a cent (a1b2c3d, 2026-12-23, Opus 5.6), the second time after the monthly report
- **Check:** `grep -rnw --include='*.py' float src/`

Why / origin says what went wrong, when, and with which model. Without it, nobody can tell later
whether the rule still applies: a newer model may do without it.
[user] in that line marks a rule somebody has asked for; it is not changed without asking.

Check is one command in backticks that prints violations, and prints nothing if there are none. It
runs in this folder, for 5 seconds at most. If no command can tell, write: manual review.

Facts and commands go into AGENTS.md. Remove a rule whose reason is gone: thirty are about as many
as anybody follows.
-->
