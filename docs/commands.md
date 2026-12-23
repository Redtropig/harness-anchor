# Command Manual — harness-anchor

<!-- doc-align: d0574fa1000872b4f70c216bdc43de0f9551b2dd · 2026-07-31 · harness-anchor v0.18.0 -->
> **Aligned with commit** [`d0574fa1000872b4f70c216bdc43de0f9551b2dd`](https://github.com/Redtropig/harness-anchor/commit/d0574fa1000872b4f70c216bdc43de0f9551b2dd) (harness-anchor v0.18.0, 2026-07-31). Re-verify and bump this marker if the command set changes.
>
> **Scope of that verification.** Every one of the nine commands was re-read against its
> own file under `commands/`, and each claim below that names a number, an exit code, a
> report section, or a file list was checked against the implementation rather than the
> command prose: `scripts/scaffold.sh` (the nine `/anchor` targets; `--cpp` exit 4 = not
> anchored, exit 3 = not C/C++), `scripts/index-builder.mjs` (100 KB skip, ≤80-char
> summary), `scripts/status-report.sh` (section set, `N rule(s) (K mechanical)`),
> `scripts/session-end-precheck.sh` (60 s init watchdog), `scripts/lib/portable.sh` (the
> engine chain), `scripts/doc-drift-scan.sh` (the 3-character floor and row caps),
> `agents/verification-runner.md` (the nine report sections), and `hooks/hooks.json`
> (matchers). Not covered: no command was executed end-to-end for this pass, so the prose
> describing *interaction* — what each `AskUserQuestion` offers, the exact wording of a
> recommendation — is verified as written in `commands/`, not as observed at runtime.
>
> The previous marker stood at `74a06eb` (v0.12.0, 2026-07-14) through six releases. What
> that staleness had hidden, found on this pass: the `/verify` report was described with
> five sections when the agent emits nine and had gained `### Integrity`; `/status` was
> documented as parsing JSON with `python3→node` when the chain has been
> python3 → python → py -3 → node → pure-bash since v0.13.0; `/session-end`'s fact-gathering
> omitted the secrets scan and state-hygiene facts, and its numbered steps omitted the
> consent-gated golden-rules consolidation and the secrets-before-commit gate; `/gc` did not
> mention that doc-drift scanning is bounded and can return PARTIAL; the discoverability
> table still described PostToolUse as firing only on `Edit`/`Write`.

Reference for every slash command shipped by harness-anchor: what it does, **when to
reach for it**, its arguments, prerequisites, outputs, and how the harness reminds you to
use it.

> **All commands are manual.** In Claude Code, slash commands are **user-invoked and never
> auto-trigger** — only *skills* auto-load (the model pulls them by `description`). So every
> command below runs only when you type it. The harness can't run them for you; what it
> *can* do is **recommend** the right one at the right moment (via hooks and the
> session-start meta-skill). The "How it surfaces" line on each command tells you where that
> nudge comes from.
>
> **Type the plugin prefix.** Claude Code namespaces plugin commands, so the full name of
> `/verify` is `/harness-anchor:verify`. This manual uses the short names. The prefix matters
> most for `/status` and `/verify`: on their own, those names run Claude Code's own commands.

---

## Conventions shared by all commands

- **Never silent-overwrite.** A command that would write a file that already exists and is
  non-empty asks first via `AskUserQuestion` `[Overwrite / Skip / Show diff]` — this applies
  to the scaffolding commands `/anchor` and `/cpp-init`. Since v0.11.0 this is enforced
  **structurally**: `scaffold.sh`'s default path physically has no overwrite branch — approved
  files are written only via an explicit `--overwrite <allowlist>` follow-up call.
  (`/session-end` deliberately *overwrites* `session-handoff.md` each session — it is a living
  snapshot, not user content.)
- **Mechanical halves are scripts (v0.11.0).** `/status`, `/anchor`, `/cpp-init`, and
  `/session-end` are thin wrappers: a deterministic `scripts/*` helper does the gathering /
  template placement (single source of truth, unit-tested, byte-stable output); the command
  markdown keeps only judgment and interaction. If the script fails, the command reports the
  error and stops — **only read-only `/status` may degrade to a manual snapshot**.
- **Never auto-commit.** Commands stage or *suggest* a commit but leave the decision to you;
  source-code changes are always your call. `/session-end` and `/index-project` offer a
  commit of *state files only*, never your source.
- **Never silent-archive.** `/session-end`'s budget step moves cold history (old `progress.md`
  sections; long-completed `pass` features) to git-tracked archive files only after you
  confirm, via the deterministic `state-archive.mjs` (idempotent; refuses malformed JSON).
- **Default-FAIL evidence.** Nothing is reported "passing" without a concrete artifact
  (a build/test log, a `.harness-anchor/*.log` path). Missing evidence ⇒ the status stays
  `in-progress` and the command says so.
- **`${CLAUDE_PLUGIN_ROOT}`** is the installed plugin path; commands call their helper
  scripts (`cpp-detect.sh`, `index-builder.mjs`, …) from there.

---

## Quick reference

| Command | One-line purpose | When | Writes? | Scope |
|---|---|---|---|---|
| [`/anchor`](#anchor) | Scaffold harness state files into a project | Project is un-anchored (no `feature_list.json`) | ✍️ creates files | any |
| [`/cpp-init`](#cpp-init) | Add C/C++ config + sanitizer build | Right after `/anchor` in a C/C++ project | ✍️ creates files | C/C++ |
| [`/index-project`](#index-project) | (Re)build `PROJECT-TOC.md` file index | TOC missing/stale, or before a broad file search | ✍️ writes TOC | any (git) |
| [`/verify`](#verify) | Fresh-context build/test/lint evaluation | Before marking a feature `pass` / claiming "done" | 🔒 read-only (`--fix` writes) | any |
| [`/test-plan`](#test-plan) | Fresh-context coverage-gap analysis | After implementing, before marking a feature `pass` | 🔒 read-only | any |
| [`/gc`](#gc) | Fresh-context code-drift / entropy scan | After a batch of generated code, before `/session-end` | 🔒 read-only | any |
| [`/sanitize`](#sanitize) | Run tests under ASan+UBSan (TSan separately) | After a C/C++ change, or before merging C/C++ | ✍️ build + log only | C/C++ |
| [`/status`](#status) | Read-only "where am I" snapshot | Anytime you want the current state | 🔒 read-only | any |
| [`/session-end`](#session-end) | Write handoff + progress, offer archival + commit | At a stopping point / before ending | ✍️ writes state files | any |

---

## Typical lifecycle

```
New project       /anchor ──▶ /cpp-init (C/C++ only) ──▶ /index-project ──▶ bash init.sh
                     │
During work        edit ──▶ /verify    (before flipping a feature to "pass")
                        ├─▶ /test-plan (coverage gaps: untested paths / outside the run scope)
                        ├─▶ /gc        (drift / entropy: dead code, duplication, doc-drift, golden-rule violations)
                        └─▶ /sanitize  (C/C++ runtime check: crashes / leaks / UB / races)
Check state        /status            (anytime, read-only, writes nothing)
End of session     /session-end ──▶ offers TOC refresh + commit of state files
```

---

## `/anchor`

**Purpose.** Initialize harness-anchor's state files in the current project (the
"Initializer Agent" pattern from Anthropic's harness guidance).

**When to use.** The very first time you bring a project under harness-anchor — i.e. there's
no `feature_list.json` yet. Run it once per project.

**What it does.** Runs `scripts/scaffold.sh --target "$(pwd)"` — the single source of truth
for the template map, placeholder substitution (project name, ISO-8601 timestamp, git SHA),
writes, and chmod. Targets: `AGENTS.md`, `golden-rules.md`, `feature_list.json`,
`feature_list.schema.json`, `init.sh` (+x), `progress.md`, `session-handoff.md`,
`PROJECT-TOC.md`, `context-budget.md`. The script writes only **missing/empty** targets and
reports the rest as `kept (skip-by-default)` (feature_list.json, golden-rules.md — accumulated
value) or `conflicts (need decision)`. The agent's job is the interaction: AskUserQuestion per
conflict (`Show diff` uses `--render <file>`), then ONE `--overwrite <f1,f2>` call for the
approved set. While git does not ignore `.harness-anchor/`, `.gitignore` is a target too: a
missing one is created with that rule, and an existing one is offered as a conflict that
appends the rule and changes nothing else. `CLAUDE.md` becomes a target where Claude Code
would read it, or one like it in a parent directory, instead of `AGENTS.md`: the line
`@AGENTS.md` is offered for an existing one, or a new one is created with just that line.
If the script fails, or lists a target under
`failed (not written)` and exits 1, the error is reported verbatim — templates are never
hand-copied as a substitute. Finally, it runs `scripts/cpp-detect.sh` and, if the project is
C/C++ with `.clang-format`/`.clang-tidy` still absent, closes the reply with a concrete
`/cpp-init` recommendation — at the moment of maximum relevance, rather than relying on the
agent to recall it later from the SessionStart command list.

**Arguments.** None.

**Prerequisites.** Best run inside a git repo — if not, it asks whether to `git init` first
(recommended) or continue (TOC freshness then can't be verified — reports `not-git`). A
repository with no commits yet is fine; `PROJECT-TOC.md` gets its commit anchor from
`/index-project`, after the first commit.

**Writes / side effects.** Creates the files above. Existing non-empty files trigger the
overwrite prompt. Does **not** commit (review the diff yourself first).

**How it surfaces.** The SessionStart banner shows
`Active feature: none (run /harness-anchor:anchor to scaffold)` when the project isn't
anchored.

**Refuses / asks when.** Not a git repo (asks); `feature_list.json` already valid (skips it,
tells you); state files over their hot-window budgets (points at `/session-end`'s archival
step instead of archiving during scaffolding).

**Related.** `/cpp-init` (C/C++ layer on top) · `/index-project` (fills the TOC) ·
`using-harness-anchor` skill.

---

## `/cpp-init`

**Purpose.** Add C/C++-specific harness files on top of a generic `/anchor` scaffold.

**When to use.** Right **after `/anchor`** in a C/C++ project — especially when the project
has no `.clang-format` / `.clang-tidy` yet.

**What it does.** First resolves the C/C++ toolchain via
`scripts/cpp-tool-discovery.sh clang-format clang-tidy` (PATH *and* the platform's known
install locations — VS-bundled LLVM on Windows, keg-only Homebrew llvm on macOS, ...). Then
runs `scripts/scaffold.sh --target "$(pwd)" --cpp`, which confirms the prerequisites itself
(exit 4 = not anchored → run `/anchor` first; exit 3 = not a C/C++ project), detects the build
system via `cpp-detect.sh`, and places the C/C++ map:

- `init.sh` from the build-system template (`cmake` / `meson`; `make`/`bazel` keep the
  generic one — the report carries a `note:` line).
- `.clang-format` (LLVM base, 4-space indent, 100-col) and `.clang-tidy`
  (bugprone / cert / clang-analyzer / cppcoreguidelines baseline).
- `scripts/lint.sh` — the sysroot-correct clang-tidy entry point (macOS Homebrew
  clang-tidy fails to parse without the SDK sysroot; see `cpp-static-analysis`).
- `scripts/sanitizer-build.sh` (CMake projects).

Same conflict protocol as `/anchor`: existing non-empty files (a customized `init.sh`,
`.clang-format`, `.clang-tidy`) land in `conflicts (need decision)` — resolved interactively,
applied via `--cpp --overwrite <list>`. Finally, it records the resolved tools in the generated
`scripts/lint.sh` and in `AGENTS.md`'s `# Lint:` line (an in-place edit of the file `/anchor`
created) so later sessions never re-discover — and mis-conclude — them. What it records depends
on how the tool was found: a tool already on `PATH` keeps its **bare name** (both files are
git-tracked, so hardcoding a machine-local path there would break the next machine and CI),
while a tool found off `PATH` gets a `PATH`-first lookup with the resolved path as fallback.
If every tool was `NOT_FOUND`, it writes an honest "searched PATH + listed locations,
not found (as of \<YYYY-MM-DD\>)" placeholder instead of asserting the tool isn't installed —
the date is what keeps it honest a month later, once the tool may have arrived.

**Arguments.** None.

**Prerequisites.** `/anchor` already run (`feature_list.json` present) **and** a C/C++ project
(`cpp-detect.sh` → `is_cpp_project: true`). Refuses otherwise.

**Writes / side effects.** Creates the config files above; existing non-empty ones trigger
the overwrite prompt. Also **edits `AGENTS.md`** in place — its `# Lint:` line is rewritten
with the lint command implied by step 1's discovery result (bare tool name when it is already
on `PATH`; a `PATH`-first lookup with the resolved path as fallback when it is not). Does
**not** commit.

**How it surfaces.** The SessionStart banner shows
`C/C++ setup: not initialized (no .clang-format/.clang-tidy) — run /harness-anchor:cpp-init` when
the project is detected as C/C++, is anchored, but has no clang config.

**Refuses when.** Not C/C++; build system `unknown` with no C/C++ sources (suggests picking
a build system first).

**Related.** `/anchor` · `/sanitize` (uses the sanitizer build this drops) ·
`cpp-static-analysis` / `cpp-formatting` skills.

---

## `/index-project`

**Purpose.** (Re)build `PROJECT-TOC.md` — a `## Directory map` (per-directory file/subdir
counts) over a one-line-per-file `## Files` index of every git-tracked source file, with a
git-commit freshness anchor.

**When to use.** When `PROJECT-TOC.md` is absent or **stale** (its commit anchor no longer
matches `HEAD`), or before a broad file-finding sweep so the agent consults the index instead
of `Glob`.

**What it does.** Runs `scripts/index-builder.mjs`, which reads `git ls-files`, skips
binaries / files > 100 KB / build dirs, extracts a ≤ 80-char summary per file, **emits a
`## Directory map`** (per-directory counts) above `## Files`, **preserves the human-edited
`## Decisions` section**, and stamps
`<!-- generated-at-commit: <HEAD SHA> -->`. Then reports the diff (N added / M removed / K
updated) and suggests `git commit -m 'chore: refresh project index'`.

**Arguments.** None.

**Prerequisites.** A git repository (errors out otherwise) and **Node.js** (for
`index-builder.mjs`). `/session-end` also uses Node for archival, ledger validation and
sorting, and reports or skips those steps without it. Everything else is bash + git, plus a
JSON engine: python3/python/py or node.

**Writes / side effects.** Writes `PROJECT-TOC.md`. Bootstraps it from the template if
missing. Does **not** commit.

**How it surfaces.** The SessionStart banner shows
`TOC freshness: absent … run /harness-anchor:index-project` or
`stale … run /harness-anchor:index-project`.

**When not to run.** Mid-feature after changing only 1–2 files (ignore the stale-TOC warning
and regenerate at `/session-end`); in CI.

**Related.** `/anchor` (cleaner first scaffold) · `index-curator` agent (the sole TOC
writer) · `project-indexing` skill.

---

## `/verify`

**Purpose.** Run the project's full verification suite (build / type-check / tests / lint) in
a **fresh-context** subagent and produce an evidence-based report. This is the Anthropic
three-agent architecture's "evaluator" role, kept independent from the code-writing agent to
minimize leniency bias.

**When to use.** Before you mark a feature `pass` in `feature_list.json`, or before claiming
anything is "done / fixed / passing".

**What it does.** Dispatches the `verification-runner` subagent (read-only), which runs the
documented verification commands (from `AGENTS.md`, else inferred from project type) and
returns a fixed nine-section report: `### Environment`, `### Build`, `### Type-check`,
`### Tests`, `### Static analysis`, `### Deliverable state` (clean tree → evidence reflects
the committed `HEAD`; dirty tree → evidence reflects only the working tree, so `HEAD` isn't
proven buildable), `### Integrity`, `### Verdict`, `### Recommendation` — the authoritative
list is `agents/verification-runner.md`. The command surfaces that report **verbatim**. On a `READY` verdict it offers to update
`feature_list.json` with the evidence; on `NOT READY` it surfaces the failing criteria.

**Arguments.**

- *(none)* — read-only verification.
- **`--fix`** — opt into a **bounded auto-fix loop**. Only on an explicit `/verify --fix`
  (or a direct "verify and fix" request), never on a bare `/verify`.

**`--fix` mode (hard limits).** On a `NOT READY` verdict it applies only the report's
`### Recommendation`-scoped fixes (every change shown), then **re-verifies with a fresh
`verification-runner`** — repeating at most **2 cycles**, stopping on pass or budget
exhaustion. It never self-grades, never widens scope without asking, and never claims pass
without a fresh PASS (invariant #8). Triage each finding with `superpowers:receiving-code-review`
rigor — verify it against the code before applying, never blind-application (see
`self-correction-loop`).

**Prerequisites.** Some code written for the active feature. Not callable from inside a
subagent (subagents are single-level).

**Writes / side effects.** **Read-only by default.** Only `--fix` edits files (transparently,
recommendation-scoped). Updating `feature_list.json` happens only with your confirmation.

**How it surfaces.** PostToolUse warns "consider re-running /verify" after you edit source
that a passed feature depends on; the `anti-hallucination-gates` skill points here before any
"done" claim.

**Output budget.** Report ≤ 500 lines; beyond that the verifier writes `verify-summary.md`
and hands back the path.

**Related.** `verification-runner` agent · `anti-hallucination-gates` skill ·
`feature-state-keeper` skill · `/sanitize` (runtime-instrumented deepening).

---

## `/test-plan`

**Purpose.** Produce a **coverage plan** for the active feature in a **fresh-context** subagent:
what *must* be tested, what the suite already covers, what's missing — including paths the test
runner never executes — and the minimal set of tests to close the gaps. The post-implementation,
code-aware counterpart to superpowers' (deliberately code-blind) TDD.

**When to use.** After implementing a feature, before flipping it to `pass`; or whenever tests
pass but you're unsure they exercise the real risks (numeric / large-data / no-oracle code).

**What it does.** Dispatches the `coverage-analyst` subagent (read-only), which (1) scans the code
against a risk-construct checklist, (2) derives the spec's behavioural obligations, (3) diffs both
against the suite **and the verified run scope** — flagging the run-scope pattern of a binary built but
never registered with the test runner (so `/verify` + `/sanitize` silently skip it) — and (4)
recommends a minimal **oracle-independent-first** test set (metamorphic / differential / property —
correctness from a relation, not a guessed expected value). Returns a fixed report
(`### Obligations derived` · `### Run-scope gaps` · `### Recommended tests` · `### Coverage verdict`
· `### Uncertainties`) and persists it to `.harness-anchor/coverage-<ts>.md`.

**Arguments.** *(optional)* a feature id or path; else the active feature from `feature_list.json`.

**Prerequisites.** Code written for the active feature (it reads the implementation). Not callable
from inside a subagent (single-level).

**Writes / side effects.** **Read-only** — it recommends; you write the tests. The only file it
creates is the evidence report under `.harness-anchor/` (the gitignored runtime path).

**How it surfaces.** The `test-coverage-design` skill points here when deciding what to test or
before a "done" claim; `anti-hallucination-gates`'s "Coverage obligations" criterion takes the
`coverage-<ts>.md` report as evidence; `verification-runner` recommends it when it spots a built
binary the runner never runs.

**Reliability note.** Because code and tests are both LLM-generated, a "different agent" only
decorrelates context bias, not shared model priors — so the analyst prefers oracle-independent
tests and a deterministic risk checklist, and **escalates** ambiguous oracles to you rather than
fabricating an expected value.

**Related.** `coverage-analyst` agent · `test-coverage-design` skill · `anti-hallucination-gates`
skill · `/verify` (runs the registered suite; pair them) · superpowers `test-driven-development`
(the pre-implementation counterpart).

---

## `/gc`

**Purpose.** Scan recent work for **drift / entropy / AI slop** — code that compiles and passes
tests but has rotted from the project's conventions (duplicated helpers, dead code, inconsistent
error handling, stale docs, golden-rule violations). The garbage-collection sensor of
harness-engineering's Concept ⑥ — **not** `git gc`.

**When to use.** After a batch of generated code, before `/session-end`; before merging; or when
`golden-rules.md` has grown and you want recent changes checked against it.

**What it does.** Dispatches the `drift-analyst` subagent (read-only, fresh-context), which loads
`golden-rules.md`, bounds the scope to **changed files** (`git diff` vs `HEAD`) or the active
feature — with one deliberate exception: an unchanged `*.md` file still enters scope when it
mentions a symbol the change touched, so a stale doc claim about code that changed elsewhere
stays reachable — runs the rules' **mechanical tier via `golden-rules-check.sh`** (three-state:
CLEAN / FINDINGS / CHECK-ERROR — a broken or timed-out Check is surfaced, never counted clean;
FINDINGS lines are candidates the analyst adjudicates) and hand-reviews the `[MANUAL]` tier,
applies generic drift heuristics (duplication, dead code, oversized
files, TODO pileup, **doc-drift**), grades findings **must / should / nice**, and persists
`.harness-anchor/drift-<ts>.md`. Returns a fixed report (`### Golden-rule violations` ·
`### Generic drift findings` · `### Recommended actions` · `### Verdict` CLEAN / DRIFT FOUND ·
`### Uncertainties`), surfaced **verbatim**.

**Doc-drift scanning is bounded, and says so (v0.17.1).** `scripts/doc-drift-scan.sh` drops
symbols under 3 characters (prefix matching makes their rows undecidable), caps candidate
rows at 12 per symbol and 400 overall, and announces each of those on **stderr** — `not
searched`, `per-symbol cap`, `candidate list truncated`, plus a closing `scanned … shown`
line. Empty output therefore means "no candidates" **only** when that closing line reports
every symbol searched and no `PARTIAL` or `not searched` note precedes it. A `/gc` verdict of
CLEAN on a truncated scan is a CLEAN over the part that was scanned — the analyst is required
to say which.

**Arguments.** *(optional)* a path or feature id; else changed files / the active feature.

**Prerequisites.** Code written or changed to scan. Not callable from inside a subagent
(single-level).

**Writes / side effects.** **Read-only** — it recommends; you decide. The only file it creates is
the evidence report under `.harness-anchor/` (the gitignored runtime path). On DRIFT FOUND it
*offers* (never auto-applies) scoped fixes, a golden-rule capture, or a handoff note — it never
bulk-refactors.

**How it surfaces.** No hook nudge by design (like `/status`) — the `capturing-golden-rules` skill
and the `using-harness-anchor` meta-skill recommend it (after a batch of generated code, before
wrapping up). One of three read-only sensors: `/verify` (build/test/lint pass), `/test-plan`
(coverage / run-scope), `/gc` (drift / maintainability).

**Distinct from.** `/verify` and `/test-plan` answer "does it pass?" and "is it tested?"; `/gc`
answers "has it drifted?" — different sensors, pair them.

**Related.** `drift-analyst` agent · `capturing-golden-rules` skill (turn a finding into a rule) ·
`/verify` · `/test-plan` · `golden-rules.md` state file.

---

## `/sanitize`

**Purpose.** Build a C/C++ project under runtime sanitizers and run its tests, reporting in
fixed sections. Catches what static analysis can't: use-after-free, leaks, undefined
behavior, data races.

**When to use.** After a C/C++ source change, before merging C/C++ work, or to chase a
crash / leak / hang / intermittent failure.

**What it does.** Confirms C/C++ (`cpp-detect.sh`), locates or materializes
`scripts/sanitizer-build.sh`, then builds + tests under the chosen config and tees output to
`.harness-anchor/sanitize-<config>-<ts>.log`. Reports:
`### Build` · `### Tests` · `### Sanitizer findings` · `### Verdict` (CLEAN / DIRTY /
INFRA-FAIL) · `### Recommendation`. An abort of the sanitizer tooling *itself* (e.g. an
`ASAN_OPTIONS` flag unsupported on this OS) is reported as **INFRA-FAIL** — not a code
finding, and never CLEAN; the fix path is `cpp-sanitizers` platform notes / `docs-lookup`.
The named case is Windows: TSan does not exist there, so a TSan request is INFRA-FAIL with a
pointer to WSL2 / Linux CI / Intel Inspector; ASan+UBSan run normally under clang or MinGW,
while pure MSVC offers ASan only — UBSan flags fail at configure, which is also INFRA-FAIL
rather than CLEAN.

**Arguments.** None (it asks which config when the symptom is ambiguous).

**Configuration.** **ASan + UBSan by default** (combinable, widest coverage). **TSan runs in
a separate build** (mutually exclusive with ASan) — reach for it on a suspected data race or
hang.

**Prerequisites.** A C/C++ project **with tests** (sanitizers instrument *test execution* —
no tests, nothing to exercise). A clang/gcc toolchain; missing tools are reported as
`MISSING TOOLCHAIN`, never silently skipped.

**Writes / side effects.** A sanitizer build dir + the evidence log under `.harness-anchor/`
(the one gitignored runtime path). No source changes. **Never auto-suppresses** a finding —
third-party noise gets a suppression *suggestion* for you to approve.

**How it surfaces.** PostToolUse appends a one-line "consider /sanitize" suggestion to an
existing warning after a C/C++ source edit — it never runs the sanitizer inline (a
build+test cycle far exceeds the ≤ 5 s warn-only hook budget; that's why this is a command,
not a hook).

**Refuses when.** Not C/C++; no tests; called from inside a hook.

**Related.** `cpp-sanitizers` skill (what each catches, reading output, suppressions) ·
`/verify` (general gate) · `templates/cpp/sanitizer-build.sh.tpl`.

---

## `/status`

**Purpose.** A read-only "where am I?" snapshot of the project. Everything at a glance,
nothing written.

**When to use.** Anytime you want the current state — mid-session re-orientation, or when a
fresh agent asks "what's going on here?". It's the on-demand, read-only sibling of the
SessionStart banner.

**What it does.** Runs `scripts/status-report.sh --target "$(pwd)"` and prints its output
**verbatim** — the script is the single source of truth for all 7 sections, in fixed order:
`## Status — <project>`, `### Active feature`, `### Feature counts`
(planned / in-progress / pass / blocked), `### Git working tree` (`git status --porcelain`),
`### TOC freshness` (`toc-freshness.sh`), `### Session handoff (head)` (first 15 lines), and
`### Harness health` (golden-rules count as `N rule(s) (K mechanical)` via
`golden-rules-check.sh --count`, last `/gc` scan age + verdict, active-feature + handoff
staleness, and a state-budget line using the SessionStart sentinel's thresholds — a few
signals, not a dashboard). Feature counts show archived `pass` entries as
`pass: N (+M archived)`. The agent appends at most ONE suggestion line (`/anchor` when
un-anchored; `/session-end` on an `OVER` budget entry; `/index-project` on a stale/absent
TOC). JSON parsing goes through `scripts/lib/portable.sh`'s engine chain —
python3 → python → py -3 → node → a narrow pure-bash tier — and only the JSON-derived
lines degrade to `(needs python3 or node)` when none of them is available; the other
sections still report. If the script itself fails,
the error is reported first; being read-only, `/status` may then fall back to a minimal
manual snapshot (the only thin-wrapper command allowed to).

**Arguments.** None.

**Prerequisites.** An anchored project — if `feature_list.json` is missing it reports
"Project not anchored — run `/anchor` first" and stops.

**Writes / side effects.** **None.** It never touches `feature_list.json`, `progress.md`, or
`session-handoff.md`. Use it freely.

**How it surfaces.** By design it has **no hook nudge** — it would duplicate the SessionStart
banner and create noise. Instead the `using-harness-anchor` meta-skill recommends it
whenever you ask "where am I / what's the state".

**Related.** `/session-end` (the *writing* sibling) · `feature-state-keeper` skill.

---

## `/session-end`

**Purpose.** End the session cleanly: write a structured handoff, log progress, and optionally
refresh the TOC and commit state files (the "clean restart path").

**When to use.** At a meaningful stopping point or before you end work — so the next session
can resume from disk, not from chat memory.

**What it does (in order).**

1. **Gathers all facts in ONE call** — `scripts/session-end-precheck.sh --target "$(pwd)"`
   reports: active feature + counts · init.sh result (60 s watchdog; `--skip-init` only on
   explicit request) · archival backlog (`state-archive.mjs --dry-run` relay) · ledger
   validation (`feature-list-validate.mjs` relay) · the working tree in two columns
   (state files / source) · **a secrets scan over the state files** · **state hygiene**
   (golden-rules count and size) · TOC structural changes since the anchor. If the script
   fails the ritual stops and reports — the gathering is never hand-replayed (writes follow it).
2. Identifies the active feature from the facts (asks if none).
3. **Overwrites** `session-handoff.md` (timestamp, active feature, the ONE next action,
   what's in flight, build/test/lint state, risks; ≤ 300 words). The next session's banner
   shows the next action, and how many commits the file is behind.
4. **Prepends** a dated entry to `progress.md` (append-only history) — via
   `progress-prepend.mjs`, which inserts after the header without loading the whole file.
5. Updates `feature_list.json` status if warranted (`pass` only with evidence; else
   `blocked` / stays `in-progress`), keeps it **actionable-first** via `feature-list-sort.mjs`;
   a duplicate-id fact from step 1 is resolved by renaming the newer entry before committing.
   For a `pass` with no evidence, or whose evidence was not found, it asks you whether to
   run the check now or to take the `pass` back. Logs that belong to another checkout and
   commits lost in a squash are only mentioned.
6. **Archival (consent-gated)** — step 1's dry-run fact is the backlog; on a backlog
   (progress.md beyond its newest 20 sections / `pass` features beyond the 10 most recent) it
   **offers** archival to `progress-archive.md` / `feature_archive.json` (verbatim move,
   evidence intact, explicit confirmation; archives join the state-file commit).
7. **Flywheel reflection** — the safety net for the write-at-realization contract: lessons
   should already be on disk (`capturing-golden-rules` writes in the turn a signal appears);
   this step catches anything still chat-only. Usually nothing, a few-seconds reflex.
   **Golden-rules consolidation (consent-gated)**: when step 1's state-hygiene fact shows the
   file over budget (>30 rules or >8 KB) it *offers* a guided merge of near-duplicate rules and
   pruning of ones whose origin no longer applies — showing the diff first. Rules whose
   `Why / origin` line carries `[user]` are protected: never merged, reworded, or deleted.
8. Offers a `PROJECT-TOC.md` refresh if step 1's structural-change fact is non-empty.
9. **Surfaces any secrets finding first.** If step 1's secrets scan is not `(clean)`, every
   `SECRET?` line is shown **before** the commit offer, with a recommendation to redact
   (replace the value with `[REDACTED]`). Your state files are never auto-edited; if you
   knowingly choose to commit anyway, it proceeds — warn-only, like everything else here.
10. **Surfaces uncommitted source** (step 1's two-column tree fact) with a HEAD-buildability
   caveat — a `pass` whose source isn't committed leaves the committed HEAD unbuildable —
   then offers to commit **state files only** (`chore(harness): session N handoff —
   <feature id>`); it still never auto-commits your source.

**Arguments.** None.

**Prerequisites.** An anchored project (suggests `/anchor` if `feature_list.json` is missing).

**Writes / side effects.** Writes the state files above; archival (opt-in) writes the two
archive files. The verification-before-handoff order means the handoff reflects reality, not
optimism. Commits **only** state files, only if you say yes — never your source changes.

**How it surfaces.** The Stop hook mentions it, at most once per session, when
`session-handoff.md` is three or more commits behind.

**Refuses when.** You ask to mark `pass` but evidence is incomplete — it refuses and names the
missing evidence (Default-FAIL contract).

**Related.** `/status` (read-only snapshot) · `/index-project` (the TOC refresh it offers) ·
`feature-state-keeper` skill.

---

## How commands get recommended (discoverability)

Because commands never fire on their own, harness-anchor surfaces them at the right moment
through two channels:

| Channel | Timing | Recommends |
|---|---|---|
| **SessionStart** banner | Session start, on missing artifacts | `/anchor` (no state), `/cpp-init` (C/C++, no clang config), `/index-project` (TOC absent/stale) |
| **PostToolUse** hook | After **any** tool call since v0.15.0; these two nudges stay `Edit`/`Write`-gated | `/verify` (edited a passed feature's files), `/sanitize` (C/C++ source change) |
| **Stop** hook | After a turn, at most once per session | `/session-end` (the handoff is three or more commits behind) |
| **`using-harness-anchor`** meta-skill | Injected every session (model-facing) | All commands, each with a *when-to-recommend* trigger — including `/status` and `/gc`, which have no hook nudge by design |

Hooks are **warn-only**: they inject a suggestion, never block and never run the command for
you.

---

## See also

- [`README.md`](../README.md) — install, quick start, the command/hook/skill tables.
- [`docs/troubleshooting.md`](troubleshooting.md) — when a hook or command misbehaves.
- [`CHANGELOG.md`](../CHANGELOG.md) — what changed in each release.
- The canonical source for each command is its own file under
  [`commands/`](../commands/) — this manual is derived from those and should match them.
