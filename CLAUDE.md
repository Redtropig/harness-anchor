# harness-anchor — Contributor & AI Collaborator Guidelines

## If You Are an AI Agent Editing This Plugin

Stop. Read this before doing anything.

`harness-anchor` is **behaviour-shaping infrastructure** — its skills and hooks govern how OTHER agents behave in OTHER repositories. Edits here have outsized impact. A poorly tuned SKILL.md description will fail to trigger in real sessions; a too-fat SessionStart injection wastes context budget on every conversation; an over-eager PostToolUse hook blocks productive work.

**Your job is to protect the user from your own enthusiasm.** Do not:

1. Add features that aren't in the maintainer's approved plan (kept locally under `~/.claude/plans/`)
2. Rewrite skill descriptions to "comply with Anthropic best practices" without evals proving improvement
3. Add MCP server dependencies — this plugin is zero-dependency by design (bash + git)
4. Add `block` behavior to hooks — the entire design is warn-only (see plan §"决策")
5. Bundle changes to unrelated layers in one commit

## Design Invariants (do not break)

1. **Warn-only hooks.** No hook may block: no `"permissionDecision": "deny"`, no `"decision": "block"`, no `"continue": false`. Each event has its own channel. SessionStart, PostToolUse and PostToolUseFailure add `additionalContext`, which the agent can act on. **PreCompact**'s plain stdout becomes part of the instructions for the summary; its `systemMessage` is discarded. **Stop** uses `systemMessage`, which only the user sees. It could also return `additionalContext`, but that makes the agent go on working, so this plugin does not.
2. **What every session carries stays small.** The start-up text and the list of skills,
   commands and subagents are sent with every request, whether the session uses them or not.
   The limits, in characters: 1,800 for the start-up text of an anchored project in good
   order, 2,900 whatever its files contain, 200 for any other project, 3,600 for the list.
   `scripts/measure-context.sh` and `tests/hook-contracts/session-start.sh` hold them, and CI
   fails above them. A line of the start-up text is a fact about this project that Claude
   Code does not supply itself. A way of working belongs in a skill, which costs nothing
   until it is loaded, or nowhere. (The hard limit is Claude Code's: of more than 10,000
   characters from a hook, the model gets a preview.)
3. **Subagents are single-level and change nothing.** Their `tools` list leaves out `Agent`, which is what keeps them from starting others, and `Write` and `Edit`. `validate-anchor` [5/12] fails without that. Every subagent prompt also says so: *"Do not invoke other subagents from this one."*
4. **State files are git-tracked by default.** `.harness-anchor/` (error log dir) is the only gitignored runtime path.
5. **C/C++ parts stay out of other projects, through two gates.** `scripts/cpp-detect.sh`
   decides whether the start-up text mentions C/C++, and makes `/cpp-init` (exit 3) and
   `/sanitize` refuse. It does not decide which skills load: Claude picks those by their
   description. So every `skills/cpp-*` names C/C++ within its first 80 characters, which is
   all that stands between a clang-tidy skill and a Python project. `validate-anchor`
   [3-4/12] checks that.
6. **A description changes only on the evidence of an eval.** It decides whether Claude
   loads the skill, and its first ~80 characters should carry the words that set it apart.
   Whether they do is a property of what Claude does with them, not of the text: a grep would
   pass descriptions that never fire and fail ones that do. So `tests/evals/` has a case for
   every skill the model can load, with a prompt that never names it, and
   `tests/unit/evals.sh` checks on every push that the cases exist and their projects work.
   The evals themselves need an account and cost money, so they are a duty owed to a release
   and not a gate that will stop you. The release notes give the model, the runs, and the
   scores before and after, or say that the evals were not run.
7. **A hook is over after 5 seconds at most**, leaves nothing running, and is silent when a
   tool is missing. Its last line is `ha_hook main` (`scripts/lib/portable.sh`), which sees
   to the first two.
8. **Default-FAIL evaluation contracts, both directions.** No skill or agent should
   mark anything "done" without an evidence path — **and** none should assert that
   something is **absent** (not installed / not available / no such symbol) without
   stating the search scope it actually covered and when it looked. A scope-less
   negative is wrong about *where* someone looked; a date-less one is wrong about
   *when*. This is the anti-hallucination invariant — do not soften it.
   Judgement-shaped negatives ("this is impossible", "that won't work") are
   deliberately **out of scope**: they carry no evidence path, and admitting them
   would turn the contract into unverifiable moralising.
9. **What a tool, a library or Claude Code does is looked up or tried out, never recalled.**
   Text here that relies on such a fact names its source or a test, and the date where it can
   change. Rule 5 in `hooks/rules.md` asks the same of the agent. How to search is the
   model's own craft: do not write a procedure for it.
10. **Windows/Git-Bash is a supported surface.** `tests/windows-compat.sh` must pass:
    no direct `python3` invocation in hooks (JSON goes through `scripts/lib/portable.sh`'s
    engine chain: python3 → python → py -3 → node → narrow bash); externally supplied
    paths are normalized at hook entry (`ha_normalize_path`); walk-up loops terminate
    by fixed point (`ha_find_project_root`), never by comparing against `"/"`; bash-consumed
    files carry `eol=lf` gitattributes (`run-hook.cmd` deliberately excluded — polyglot).
11. **What a hook assumes about Claude Code is tested in a real session.** Every hook has
    a case in `tests/platform/cases/` that names the behaviour it relies on, where that is
    documented, and when it was last checked. A contract test feeds the hook input we wrote
    and never sees what Claude Code does with the answer: before v0.18.2, three of the five
    hooks did not do what we said they did, and every contract test passed.
    `tests/unit/platform-cases.sh` checks that the cases exist, and
    `.github/workflows/platform.yml` runs them every week and on pull requests that touch
    what they cover. Before relying on a doc page or on memory, try the behaviour there.
12. **Every part names what it makes up for.** A skill, a hook or a subagent is here because
    a model did something badly without it, and models change. `docs/design.md` lists for
    each part what that was, and how to see whether it is still so. Look again when a new
    generation of models is out. Take away one part at a time, with the evals before and
    after, because nobody can tell from a big cut which part of it mattered.

## Shell hazards no tool in this repo catches

These are conventions, deliberately **not** invariants: the list above is held by a test
wherever a test can, and says so where it cannot. For these there is none at all.

1. **Under `set -u`, a bare `local x` is UNSET, not empty.** Reading it —
   `[ -n "$x" ]`, `"$x"`, `${x}` — aborts the script with `x: unbound variable`.
   Initialise every `local` you might read before assigning: `local x=""`. The
   dangerous shape is narrow and easy to miss: a name whose assignments all sit
   inside a loop or `if`, read after that block. It fires only on the path where
   the block never runs — the least-exercised branch, which is usually the
   not-found / empty / error path.

   Shipped instance: `scripts/cpp-tool-discovery.sh`'s versioned-variant search
   aborted on its true-`NOT_FOUND` path, i.e. the path the script exists to
   report correctly.

   **Neither grep nor shellcheck finds this** — both were tried against the real
   instance. Deciding it needs to know whether an assignment happens on *every*
   path, which line order does not tell you: a line-order scanner reports clean on
   code that crashes. ShellCheck at `--severity=style` emitted SC2034 and SC2043
   for that function and nothing about the unbound read. **The only detector is
   executing the path**, so the real mitigation is a test that covers the
   not-found / empty case — which is what caught this one.

## Authoring a New Skill (when explicitly asked)

1. Decide if it's generic (language-agnostic) or C/C++ specific. The frontmatter description must make this clear.
2. No `allowed-tools`: in a skill or command that line limits nothing. It lets the agent use these tools without asking the user (`tests/platform/cases/permissions.test.mjs`).
3. Say what a good result is, and the facts the model cannot know or often gets wrong. Give steps only where the order matters. A skill that is loaded stays in the conversation, so keep it under 100 lines. No version history, no capitals for emphasis: the reason for a rule works better. What only one platform needs goes to `platform/<os>.md` (os ∈ the HA_OS taxonomy) behind "Windows: read …", with a path relative to the skill. Name another skill by its name, never by a path.
4. The description is one line of at most 250 characters without `: `, and starts with when to use the skill.
5. Add a case under `tests/evals/` (its README says how). The prompt is what a user would type, never names the skill, and the first check is about the result, not about whether the skill was loaded.
6. Add it to the table in `docs/design.md` (invariant #12).

## Authoring a New Hook (very rarely)

Hooks are the **most dangerous** component because they fire automatically. Before adding one:

1. State why this can't be a skill instead.
2. Provide a concrete failure mode being prevented.
3. Source `scripts/lib/portable.sh`, put the work into `main()`, and end with `ha_hook main`. Bound the output.
4. Add a contract test under `tests/hook-contracts/`, and a case under `tests/platform/cases/` (invariant #11).
5. **State the observation-point.** Name the failure's *manifestation surface* (Y — where the bad outcome actually appears) and the *signal the hook observes* (X). Assert **X ⊇ Y**; where it can't, **document the residual blind spot** in the hook header so a silent warn-only pass is not mistaken for coverage. A guardrail keyed on a proxy narrower than its target failure is silently blind — e.g. a scope check reading only the prompt misses agent-initiated scope creep (issue #6).

## Authoring a Subagent

- frontmatter: `tools: Read, Bash, Grep, Glob` is the read-only default. Add `Write/Edit` only with explicit justification.
- Last paragraph of system prompt MUST contain: *"Do not invoke other subagents from this one."*
- Output a fixed structure (e.g., diagnosis / evidence / recommendation) so the calling agent can parse reliably.

## Versioning

Bump `version` in `.claude-plugin/plugin.json` AND `.claude-plugin/marketplace.json` together. Semver: PATCH for fixes / content tweaks to existing components; MINOR for **any new backward-compatible capability** — new skill/agent/command/template/hook check, anything that belongs in a CHANGELOG `### Added` section; MAJOR for breaking hook contract. (The old "new skill/agent/command" wording was an incomplete enumeration and once caused an Added-bearing release to be mislabeled PATCH.)

## Tests

Before any commit that touches skills/hooks:

```bash
bash scripts/validate-anchor.sh
bash tests/run.sh                # unit tests, hook contracts, other systems: about a minute
bash tests/platform/run.sh       # real sessions with a scripted model: needs Claude Code, but no login
# Before a release: the evals, which need an account and cost money. See tests/evals/README.md
```

If validate-anchor fails, fix the failure or revert. Do not commit broken plugin metadata.
