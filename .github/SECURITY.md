# Security policy

## Supported versions

Fixes go into the latest release. Older versions are not patched separately.

## Reporting a vulnerability

Report it [privately on GitHub](https://github.com/Redtropig/harness-anchor/security/advisories/new)
instead of opening a public issue. Include the plugin version, your platform and
the steps that reproduce the problem.

## What runs on your machine

The hooks run automatically, so here is what they do:

- **Network.** The hooks make no network calls. The scripts make none either,
  except that git may fetch what a partial clone has left out.
- **Reads.** The event data Claude Code passes to a hook, the project's state
  and build files, `git` output, and the size of the session transcript, not its
  contents. After a failed tool call, also the names, sizes and modification
  times of the repository's files, to tell whether anything changed since the
  last failure.
- **Writes.** Temporary files, plus `.harness-anchor/` inside a project that has
  a `feature_list.json`.
- **Programs.** `git`, standard Unix tools, a Python or Node interpreter for
  parsing JSON, and `clang-tidy` after a C/C++ edit when it is installed.

No hook runs code from your project. Some commands and skills do, because that
is their job:

- `/harness-anchor:verify` and `/harness-anchor:sanitize` run the project's build and tests.
- `/harness-anchor:session-end`, `/harness-anchor:verify` and the `init-verification` skill run `init.sh`.
- `/harness-anchor:gc` runs the check commands written in `golden-rules.md`.

In a repository you don't trust, read `init.sh` and `golden-rules.md` before
using these, as you would any build script.
