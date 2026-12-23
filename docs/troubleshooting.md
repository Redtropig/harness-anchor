# Troubleshooting — harness-anchor

<!-- doc-align: 420d7687a04177104daacf3509dcd4af37c1708f · 2026-07-31 · harness-anchor v0.18.0 -->
> **Aligned with commit** [`420d768`](https://github.com/Redtropig/harness-anchor/commit/420d7687a04177104daacf3509dcd4af37c1708f) (harness-anchor v0.18.0, 2026-07-31).
> **Scope of that verification:** entry **#16 is new** in this pass — every hook now
> carries the 5s watchdog, so "the hook went silent" became a diagnosable symptom with
> no entry covering it. Its claims were checked against the code, not written from
> memory: the engine-probe order and the fact that the probe *executes* each
> interpreter (`scripts/lib/portable.sh`), the emit-nothing-exit-0 timeout behaviour
> (`hooks/*` R1 blocks), and the bench's five-hook coverage guard
> (`tests/bench/hook-timing.sh`, run). Entries #1–#15 were verified at `230abfc`
> (v0.17.1) and are unchanged since; the hook edits in this release touched only the
> watchdog wrapper, which none of them describe. Prose advice that is not mechanically
> checkable — "choose skip for files you customized" — was read, not executed.
> Re-verify and bump this marker when the hooks or scripts change; it once sat at
> v0.9.0 through eight releases, including two that added entries to this very file.

Common failure modes with diagnosis and fix steps.

---

## 1. SessionStart banner missing after install

**Symptom:** Starting a new Claude session, no `<harness-anchor-state>` block appears in the agent's awareness.

**Cause:** The hook script isn't being invoked, or the plugin isn't installed/enabled.

**Diagnosis:**
1. Check `/plugin` output — is `harness-anchor` listed and enabled?
2. Check `hooks/hooks.json` exists and the SessionStart entry points to the right script.
3. Run manually: `CLAUDE_PLUGIN_ROOT=/path/to/harness-anchor bash hooks/session-start` — does it produce JSON?

**Fix:**
- Re-register the local marketplace: `claude plugin marketplace add /path/to/harness-anchor`
- Re-install: `claude plugin install harness-anchor@harness-anchor-local`
- Start a fresh session (`/clear` or new `claude` invocation)

---

## 2. PostToolUse silent on C/C++ edits

**Symptom:** Editing a `.cpp` file produces no clang-tidy warnings, even though clang-tidy is installed.

**Cause:** Missing `compile_commands.json`. The hook skips silently when the compilation database isn't found (warn-only design).

**Related symptom:** instead of warnings you get a single *"clang-tidy could not fully parse
`<file>` … diagnostics suppressed"* notice. That is the hook's signal-fidelity guard: the TU
failed to parse (typically a missing SDK sysroot — macOS + Homebrew clang-tidy), so its
diagnostics would be garbage and are withheld. Fix the toolchain, not the code: run
`bash scripts/lint.sh` (sysroot-aware, dropped by `/harness-anchor:cpp-init`), or add
`--extra-arg=-isysroot --extra-arg="$(xcrun --show-sdk-path)"` — see `cpp-static-analysis`
("macOS failure mode").

**Diagnosis:**
1. Check for `compile_commands.json` in project root, `.build/`, `build/`, or `builddir/`.
2. Check CMake was configured with `-DCMAKE_EXPORT_COMPILE_COMMANDS=ON`.

**Fix:**
- Re-configure CMake: `cmake -S . -B .build -DCMAKE_EXPORT_COMPILE_COMMANDS=ON`
- Or symlink: `ln -s .build/compile_commands.json compile_commands.json`
- Run `/harness-anchor:cpp-init` to tune `init.sh` for your build system.

---

## 3. PROJECT-TOC.md reports "stale"

**Symptom:** TOC freshness shows "stale (N file(s) changed since anchor <sha>)".

**Cause:** Tracked content really changed since the TOC was generated — commits past the anchor, or working-tree changes (untracked files count too: the TOC doesn't cover them). `PROJECT-TOC.md` itself is **excluded** from the count, so committing the regenerated TOC does *not* re-stale it — the canonical `/harness-anchor:index-project` → `git commit` loop converges to "fresh". (Older versions counted the TOC itself, producing a permanent false-stale; that was fixed.) The plugin's own `.harness-anchor/` is excluded as well, because the TOC never lists it. Before v0.18.1 it counted, so a project that did not ignore the directory read stale from the first tool call on, and `/harness-anchor:index-project` could not clear it.

**Diagnosis:**
1. Run `bash scripts/toc-freshness.sh <project-dir>` — check the anchor commit vs HEAD.
2. From the project root, list the files driving the staleness. Commits since the anchor: `git diff --name-only <anchor> HEAD -- . ':(exclude)PROJECT-TOC.md' ':(exclude,glob)**/.harness-anchor/**'`. The working tree: `git status --porcelain -- . ':(exclude)PROJECT-TOC.md' ':(exclude,glob)**/.harness-anchor/**'`.

**Fix:**
- Run `/harness-anchor:index-project` (re-anchors at current HEAD), then commit the TOC.
- Mid-feature with only 1–2 changed files, it's fine to ignore the warning until `/harness-anchor:session-end` — it's a warning, not a blocker.

---

## 4. `/harness-anchor:anchor` refuses to overwrite existing files

**Symptom:** Running `/harness-anchor:anchor` asks about overwriting files that already exist, and you're not sure what to do.

**Cause:** By design, `/harness-anchor:anchor` checks each target file and uses `AskUserQuestion` before overwriting. This prevents destructive overwrites of customized state files.

**Fix:**
- Choose "skip" for files you've customized (e.g., `feature_list.json` with your features).
- Choose "overwrite" only for files you want to reset to defaults (e.g., `init.sh`).
- For `.gitignore` the question is only whether to add the line `.harness-anchor/`. Nothing already in the file changes.
- To start completely fresh, delete the existing anchor files first, then run `/harness-anchor:anchor`.

---

## 5. `init.sh` exits non-zero

**Symptom:** Running `bash init.sh` produces errors and exits with a non-zero code.

**Cause:** `init.sh` checks for required state files and tools. A missing `feature_list.json`, absent CMake, or failed `cmake configure` will cause it to fail.

**Diagnosis:**
1. Read the stderr output — it tells you exactly which check failed.
2. Check that `feature_list.json` exists (run `/harness-anchor:anchor` if not).
3. If C++: check that `cmake` is installed and the CMakeLists.txt is valid.

**Fix:**
- Run `/harness-anchor:anchor` first to scaffold missing state files.
- Install missing build tools (cmake, clang-tidy, etc.) — but confirm they are
  actually missing first. `init.sh`'s tool checks are `command -v`, i.e. **PATH-only**,
  and the generated `WARN` line says `not on PATH` for exactly that reason: a tool can
  be installed and off PATH (VS-bundled LLVM before `vcvars64.bat`, keg-only Homebrew
  llvm). Resolve it properly before installing a second copy — see entry 15.
- Fix CMakeLists.txt errors before re-running `init.sh`.

---

## 6. Hook contract tests fail

**Symptom:** Running `bash tests/hook-contracts/<test>.sh` reports FAIL.

**Cause:** Most commonly, the hook script has been modified and produces unexpected
output. Less commonly, `git` is unavailable.

**A missing `python3` is not a cause.** Since v0.13.0 the JSON engine chain is
`python3` → `python` → `py -3` → `node` → a narrow pure-bash fallback, and a machine
with none of them gets an honest `SKIP json-validity (no JSON engine on this
machine)` rather than a FAIL. So a FAIL is never about the engine — chasing the
interpreter is the pre-0.13.0 reflex and will waste your time.

**Diagnosis:**
1. Run the failing test with verbose output to see what's expected vs actual.
2. Run `bash scripts/validate-anchor.sh` — does the SessionStart smoke test pass?
3. Check `git` is on PATH. Engine presence only changes SKIP vs OK, never OK vs FAIL.

**Fix:**
- If you modified a hook, re-run the contract test for that hook.
- If `validate-anchor.sh` also fails, fix the underlying issue first.
- Read the SKIP lines before concluding the suite passed: a run that is all-SKIP on
  the JSON assertions checked less than a run that is all-OK.

---

## 7. `validate-manifests.sh` reports version mismatch

**Symptom:** After bumping the version in `plugin.json`, `validate-manifests.sh` reports versions don't match.

**Cause:** Both `plugin.json` and `marketplace.json` must have the same version. Forgetting to update one is a common drift site.

**Fix:**
- Update both files simultaneously: `plugin.json` → `version` and `marketplace.json` → `plugins[0].version`.
- Run `bash scripts/validate-manifests.sh` to confirm sync.

---

## 8. Stop hook: "Hook JSON output validation failed"

**Symptom:** When the agent wraps up, Claude Code reports a Stop-hook JSON validation error (or the wrap-up reminder never appears), pointing at `hooks/stop`.

**Cause:** harness-anchor before v0.3.2 answered the Stop event with `hookSpecificOutput`, which Claude Code rejected at the time. (It has accepted `hookSpecificOutput.additionalContext` for Stop since 2.1.163, but that makes the agent go on working, so the plugin does not use it.)

**Fix:** Update the plugin. `hooks/stop` answers with a `systemMessage` only.

**No reminder is not an error.** The hook speaks at most once per session, and only when `session-handoff.md` is three or more commits behind and no background work is running. If you don't use the handoff, delete the file, and the reminder is gone for good.

## 9. Windows: banner shows `harness-anchor vunknown` (pre-0.13.0) or ledger lines degraded

**Symptom:** SessionStart banner reports `vunknown`, `Project type: generic` on a C++
project, or `Active feature: (needs python3 or node)`.

**Diagnosis:** No working JSON engine. Windows Python installs `python.exe`/`py.exe`
(no `python3`); the Store's `python.exe` stub exists but cannot run. From 0.13.0 the
engine chain tries python3 → python → py -3 → node, and plugin-controlled formats
(version, cpp-detect) parse even with zero engines — only feature-ledger parsing
still needs a real engine.

**Fix:** Install Python (any launcher name) or Node.js. Verify: `python -c "print(1)"`
or `node -e "console.log(1)"` in Git Bash.

## 10. Windows: `$'\r': command not found` when running scripts manually

**Symptom:** Running a repo script by hand fails with `\r` errors.

**Diagnosis:** The checkout predates the 0.13.0 `.gitattributes` eol rules (CRLF
working tree), or the file lost its attribute coverage.

**Fix:** One-time re-smudge: delete the affected files, then `git checkout -- .`.
Verify: `git ls-files --eol -- hooks/session-start` shows `w/lf`. `tests/windows-compat.sh`
guards the attribute coverage.

## 11. Windows: `timeout`/`find`/`sort` behave bizarrely in your own scripts

**Symptom:** `timeout 5 cmd` complains about arguments; `find -mmin` errors; sort
order is wrong — but the plugin's hooks are fine.

**Diagnosis:** `C:\Windows\System32` ships incompatible same-name binaries. Hooks
shield themselves (`ha_platform_init` prepends `/usr/bin`), but scripts you run
outside the hooks inherit your own PATH.

**Fix:** In your scripts, source `${CLAUDE_PLUGIN_ROOT}/scripts/lib/portable.sh` and
call `ha_platform_init`, or put Git's `/usr/bin` first on PATH yourself.

## 12. Platform content not injected / injected on the wrong platform

**Symptom:** An `<!-- os-<name> -->` region of the meta-skill never appears in the
SessionStart context, or appears on the wrong OS.

**Diagnosis:** A region is kept only when `<name>` equals the runtime `HA_OS`
(`windows` | `darwin` | `linux`). Everything else — typos, names outside the
taxonomy, a pre-set `HA_OS` override in the environment — is dropped silently
(fail-slim: an unknown name never fattens the injection).

**Fix:** Check the runtime value and overrides:
`bash -c '. scripts/lib/portable.sh; ha_platform_init; echo $HA_OS'` and
`env | grep '^HA_OS='`. `scripts/validate-anchor.sh` ([7/12]) rejects
malformed or off-taxonomy markers at authoring time.

## 13. Pulse nudges: what they mean, how to tune or silence them

Since v0.15.0 the PostToolUse hook watches every tool call (the "pulse"):
`Pulse: '<tool>' called 3x with identical input` / `Context is filling` /
`Context is heavily filled` / `Pulse checkpoint: ...`.
All warn-only additionalContext — nothing is ever blocked.

Failed calls are a separate event and have their own hook,
`hooks/post-tool-use-failure`: `This <tool> call has failed 3 times with the same
input, and the files git can see were in the same state each time.` It is said once
until a file changes. The hook compares names, sizes and times, and reads no file. It
says nothing where it cannot see everything: outside git, with more than 10,000 files,
or with another repository inside, such as a submodule. Before v0.18.2 the plugin
looked for failures in PostToolUse, which Claude Code fires for successful calls only,
so this warning never appeared.

State lives in `.harness-anchor/pulse-<session>[-<agent>].tsv` (+ one-shot
markers; subagent streams get their own window via `agent_id`) inside
the anchored project — runtime-only, gitignored. In a git repository `/harness-anchor:anchor`
adds that rule since v0.18.1. For a project anchored earlier, add
`.harness-anchor/` to its `.gitignore` yourself, and run
`git rm -r --cached .harness-anchor` if logs were already committed: a rule does
not untrack them. Silence is NOT proof of health:
only exact-input repeats, transcript byte watermarks and the cadence checkpoint are
observed, plus exact-input failures (`fail-<session>[-<agent>].tsv`). The full
blind-spot lists are in the two hook headers.

Tuning: constants at the top of `hooks/post-tool-use` — `PULSE_DUP_N`,
`PULSE_COOLDOWN`, `PULSE_SELFCHECK_EVERY` (env-overridable),
`FLUSH_THRESHOLD_BYTES`, `RESET_THRESHOLD_BYTES`. Reset a session's pulse state:
delete `.harness-anchor/pulse-<session>.*` and the session's
`flush-warned-*` / `reset-advised-*` markers. A misfire costs one context line;
a persistently misbehaving detector is a bug — report it rather than hand-patch
the window file.

## 14. `/harness-anchor:gc` doc-drift: empty, `PARTIAL`, or hundreds of rows about one word

**Symptom:** The drift report's doc-drift section says nothing at all; or it lists
dozens of rows keyed on a common word (`read`, `file`, `check`); or it says results
are `PARTIAL`.

**Diagnosis:** `scripts/doc-drift-scan.sh` puts the candidate list on **stdout** and
its *coverage* on **stderr**, because empty stdout has several meanings that must not
be confused. Read stderr first:

| stderr line | Meaning |
|---|---|
| `skipped — <reason>` | **No scan ran.** Unreadable target, not a git repo, no usable base ref, no tracked `*.md`, no changed file in a scanned language (`SCAN_PATHSPEC` is a whitelist — a language off it contributes zero symbols), no symbol extracted from the files that did change, or every extracted symbol below the length floor. |
| `not searched — <tokens>` | Those tokens were never looked for: under 3 characters, where case-insensitive prefix matching makes every row undecidable. |
| `symbol set truncated to N of M — results are PARTIAL` | Only `N` symbols were searched. |
| `per-symbol cap N hit by <sym(count)>…` | Those symbols show a first-`N` sample; the parenthesised number is the real total. |
| `candidate list truncated to N of M — results are PARTIAL` | stdout is the first `N` rows of `M`. |
| `scanned N symbol(s) x M doc(s), K candidate(s), S shown` | The coverage statement. `S < K` means you have a sample. |

Only a `scanned …` line with `S == K` and no `PARTIAL` / `not searched` line above
it means "searched, found nothing".

**Fix:** Nothing is broken in most of these cases. Rows are **candidates, not
violations** — matching is deliberately prefix-based (the symbol `cancel` has to
match the prose word "Cancellation"), so a common-word symbol floods by design;
discount its rows as a unit rather than reading each. Run the scan yourself to see
both streams:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/doc-drift-scan.sh" --base <ref> --target "$(pwd)"
```

Tuning lives in named constants in that script: `SCAN_PATHSPEC` (add your
language), `SYM_MINLEN`, `ROW_CAP_PER_SYM`, `ROW_CAP_TOTAL`. Widening `SCAN_PATHSPEC`
is the supported way to extend coverage. Note the standing blind spot: only
call/definition-shaped symbols are extracted, so a changed global, macro, enum
constant, struct field or typedef produces no symbol — and a claim naming no symbol
at all ("the pool is fast") has nothing to key on. A clean section is never "the docs
were verified".

## 15. A tool reports `NOT_FOUND` / "searched …, not found" but you know it is installed

**Symptom:** `/harness-anchor:cpp-init`, `cpp-static-analysis` or `cpp-formatting` reports
`NOT_FOUND<TAB>clang-tidy<TAB>searched:PATH,vs-llvm,vs-cmake,versioned` for a tool
that is definitely on the machine.

**Diagnosis:** This is `scripts/cpp-tool-discovery.sh`'s documented residual blind
spot, and the `searched:` list is there precisely so you can see where the search
stopped. It covers PATH, the platform's known install locations (VS-bundled LLVM and
Ninja on Windows, `xcrun` and keg-only Homebrew llvm on macOS, `/usr/lib/llvm-*` on
Linux) and glob-enumerated versioned variants (`clang-tidy-21`, …). A portable unzip
or a user-chosen prefix is in none of those.

**Fix:** Put the directory on PATH — on Windows that usually means running
`vcvars64.bat` in the shell first — then re-run discovery to confirm:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cpp-tool-discovery.sh" clang-tidy clang-format
```

A `FOUND` line's absolute path is usable directly; the tool does not need to be on
PATH for you to invoke it. If it stays `NOT_FOUND`, record that as
`searched <scope>, not found (as of <YYYY-MM-DD>)` — never "not installed" or "not on
this machine". The date is what lets the next session re-check it: `init-verification`
step 6 re-checks inherited negative conclusions at session start, but **only** ones
written in that exact form.

---

## 16. A hook goes completely silent (the 5s watchdog fired)

**Symptom:** A hook that used to say something says nothing at all — no banner, no
nudge, no error. Nothing appears in the transcript, and nothing looks broken.

**Diagnosis:** Every hook runs its whole body under a 5-second SIGKILL watchdog
(invariant #7). On timeout it emits **nothing** and exits 0, because a half-written
JSON object is worse than silence — the harness would reject it, and a hook must
never fail the event it observes. So a timeout and a legitimately quiet hook look
identical from the outside. That is deliberate, and it is also why silence is not
evidence the hook checked anything.

The usual cause is the JSON engine, not the hook. `ha_json_engine_init` probes by
actually running `python3 -c 'print(1)'`, then `python`, `py -3`, `node` — so a
wedged interpreter stalls the probe itself. On Windows the common culprits are
real-time antivirus scanning a first-run interpreter, a `python3` shim from the
Microsoft Store that blocks on a store lookup, and a PATH entry on a disconnected
network share.

**Confirm it:** time the hook by hand. Under 5s means the watchdog is not your
problem; a hard 5s means it is.

```bash
time ( cd /your/project && bash "${CLAUDE_PLUGIN_ROOT}/hooks/stop" </dev/null )
```

Then time the engine probe on its own — if this is slow, the hook was never the
issue:

```bash
time python3 -c 'print(1)'
time node -e 'console.log(1)'
```

**Fix:** remove the slow engine from the equation. Any *one* of python3 / python /
py -3 / node is enough, so excluding a wedged one is usually sufficient — add an
antivirus exclusion for the interpreter, uninstall the Store `python3` alias
(Settings → Apps → App execution aliases), or drop the unreachable share from PATH.
With no engine at all the hooks still run: the banner, project typing and version
stay real, and ledger-derived lines say `(needs python3 or node)` rather than
reporting a false zero.

**Not this entry:** if the hook emits *malformed* output rather than none, see #8.

`bash tests/bench/hook-timing.sh` measures all five hooks against the budget and
fails if any hook on disk is not benchmarked.

## 17. The agent doesn't know what AGENTS.md or golden-rules.md says

**Symptom:** A new session ignores the project's manual or its golden rules until it
opens the file itself.

**Cause:** Claude Code reads `AGENTS.md` by itself only if there is no `CLAUDE.md`,
`.claude/CLAUDE.md` or `CLAUDE.local.md` in the project or in a directory above it.
Your personal `~/.claude/CLAUDE.md` does not count. Where one of those exists, it is
read *instead*. `golden-rules.md` is never read by itself. Projects anchored before
v0.18.2 have neither import.

**Fix:** Add one line to each file, outside backticks:

- `@AGENTS.md` to the `CLAUDE.md` next to `AGENTS.md`. Create that file if the one in
  the way is somewhere else. If it is a link to a shared file, put `@../AGENTS.md` into
  `.claude/CLAUDE.md` instead. Claude Code reads both.
- `@golden-rules.md` to `AGENTS.md`.

`/harness-anchor:anchor` offers the first and points out the second. `/memory` lists
what was loaded.
