# harness-anchor tests

Test layers, in order of cost:

| Layer | What it tests | Speed | Requires Claude session? |
|---|---|---|---|
| `scripts/validate-anchor.sh` | Plugin self-consistency: file structure, JSON validity, skill/agent/command frontmatter (incl. `allowed-tools` shape), hook output shape | <1s | No |
| `tests/unit/` | **Script unit tests**: `index-builder` summary extraction (every comment marker + truncation + `## Decisions` preservation + binary/lockfile skip) and **`## Directory map`**, `toc-freshness` status branches, `feature_list.schema.json` enforcement + **fixture id-uniqueness**, **`feature-list-sort` actionable-first reorder** (idempotent + lossless), **`feature-list-validate` id-uniqueness** (default + `--check` + read-only), **`progress-prepend` newest-first insert**, **C/C++ tool discovery**, **doc-drift symbol scan**, **mandated negative-capability phrasing**, **full command names in shipped text**, **`doc-align` marker integrity** (sha resolves, is an ancestor of HEAD, agrees with the abbreviated form), **eval cases** (complete, one per skill, their projects build) | About a minute | No |
| `tests/hook-contracts/` | Hook **contract**: given synthetic stdin, hook produces expected JSON | <5s each, except the two watchdog tests that deliberately wait one out (`session-start-timeout` and `stop-prompt-timeout`, ~6s each) | No |
| `tests/bench/` | Hook **timing**: wall-clock per hook vs. the 5s budget (invariant #7), plus a coverage guard that fails if a hook on disk is not benchmarked | <20s | No |
| `tests/cpp-detection/` | **Build system detection**: `cpp-detect.sh` identifies CMake/Meson/Make/Bazel, plus a negative `non-cpp-fixture` → `is_cpp_project:false` (invariant #5) | <1s | No |
| `tests/platform/` | **Real sessions** with a scripted model: what the model and the user actually receive from the hooks, commands and subagents ([details](platform/README.md)) | ~1s per session | The Claude Code program, but no login and no paid call |
| `tests/evals/` | **Outcome**: does a session with the plugin end better than one without, and does a change make it worse ([details](evals/README.md)) | Minutes, and it costs money or plan usage | **Yes**, signed in |

## Quick test (no Claude required)

```bash
bash scripts/validate-anchor.sh
# Glob, not an enumeration — CI does the same, for the reason its own comment
# gives: enumeration rots. This list had already gone stale, silently omitting
# the two unit tests v0.16.0 added.
for t in tests/unit/*.sh; do bash "$t"; done
# Same reason: this list used to name five hook-contract tests while sixteen
# shipped. </dev/null matters — a hook that reads stdin must not inherit yours.
for t in tests/hook-contracts/*.sh; do bash "$t" </dev/null; done
bash tests/bench/hook-timing.sh
for fix in cmake meson make bazel; do
  bash scripts/cpp-detect.sh --target "tests/cpp-detection/$fix-fixture"
done
```

All should report PASSED with zero failures.

## Hook contract tests

Given synthetic stdin, each script asserts one hook's output shape. **Indexed by
hook, not by file** — the previous per-file table named five tests while sixteen
shipped, and every release that added one made it staler. File names carry the
hook as a prefix, so the current set for any hook is
`ls tests/hook-contracts/<hook>-*.sh`.

| Hook | Covered behaviour |
|---|---|
| SessionStart | Valid JSON with the state block, and valid JSON even in a non-anchored dir; the compact-caution line; meta-skill slimming (frontmatter stripped, cpp-only / os-region gating); the state-budget sentinel; honest degradation with no JSON engine; the R1 watchdog capping at ~5s with no truncated output |
| PostToolUse | Regression warning on a pass-feature edit and silence in a non-anchored dir; the pulse fast lane (duplicate-call, cooldown); the action-side scope-expansion warn; the durable-memory flush sentinel; clang-tidy parse fidelity; Windows path normalization |
| PostToolUseFailure | The third identical failure with the files in the same state is pointed out once; a change to them by any tool starts the count again; the same result with Python, Node and neither; interrupted calls, subagents, and projects outside git |
| UserPromptSubmit | Scope-jump keyword plus an active feature triggers the warning; so does "also" as the opening word, but not lookalikes such as `alsoft.conf`; a benign prompt stays silent; the R1 watchdog under a wedged JSON engine |
| Stop | The reminder that the handoff is behind, once per session and with nothing but a `systemMessage`; silence while background work runs, for a handoff just rewritten, and without git; the R1 watchdog under a wedged JSON engine |
| PreCompact | The instructions added to the summary, as plain text with the active feature named; the marker written with every field and overwritten on a second compaction; trigger recorded verbatim; the uncommitted count leaving out the plugin's own files |

Two of these deliberately take longer than the rest: `session-start-timeout.sh`
and `stop-prompt-timeout.sh` each wedge a dependency and wait out the 5s
watchdog, so they cost ~6s each. That is the measurement, not a slow test.

## Fixtures

- `tests/cpp-detection/{cmake,meson,make,bazel}-fixture/` — minimal projects for verifying `cpp-detect.sh` build-system detection; `non-cpp-fixture/` covers the detect-**false** path (invariant #5)
- `tests/e2e-cpp-fixture/` — slightly fuller minimal CMake project for `/anchor` + `/cpp-init` + `/verify` end-to-end flow
- `tests/manifest-fixtures/` — negative JSON fixtures for validating `validate-manifests.sh` error paths
- `tests/command-fixtures/` — `good-*`/`bad-*` command files for validating `check-allowed-tools.sh` (R4) accept/reject paths

## CI

`.github/workflows/validate.yml` runs the **fast** layers on every push (matrix: ubuntu + macOS + Windows — several steps are gated `if: runner.os != 'Windows'`, so the Windows leg runs a curated core subset by design): validate-anchor, manifest + command negative fixtures, all hook contracts, POSIX-compat, e2e structural, context-budget + hook-timing budgets, cpp-detect (positive ×4 + negative), and the `tests/unit/` script tests, one of which checks that the eval cases are fit to run. A separate `shellcheck` job lints all shell — the suite is shellcheck-clean at `warning`, so the job **gates at `--severity=warning`** (notes/style surfaced informationally). The evals need an account and cost money, so they run by hand before a release ([when](evals/README.md#when-they-are-due)).
