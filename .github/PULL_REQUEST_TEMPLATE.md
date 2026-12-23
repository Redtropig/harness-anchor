## What changes, and why

## How it was checked

<!-- Paste the commands you ran and what they printed. -->

## Checklist

- [ ] `bash scripts/validate-anchor.sh` passes
- [ ] The tests for the layer I changed pass, and new behaviour has a test
- [ ] No hook can block: no `deny`, no `stopReason`, no `decision: "block"`
- [ ] Each commit covers one layer
- [ ] `CHANGELOG.md` has an entry under `[Unreleased]`, if a user would notice the change
