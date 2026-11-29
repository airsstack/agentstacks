---
status: done
created: 2026-11-29
depends-on: [02]
built-on: f8342a312de6
---

# Release Crate Lua Port Implementation Plan
**Goal:** Replace `scripts/release-crate.sh` with a parity-proven Lua module.
**Architecture:** one self-contained module plus its test file in `scripts/release/`, no shared library.
**Tech Stack:** Lua 5.4 under airsl 0.1.5 (`airsl run --policy trusted`, `airsl test`, `airsl check`).
**Content authority:** spec §§1–3, 5–6; crate bullets of §4.

```
## Files that change
Create scripts/release/release-crate.lua,
  scripts/release/release-crate_test.lua
Modify Makefile.toml, .github/workflows/ci.yml, RELEASING.md
Delete scripts/release-crate.sh
```

### Task 1 — Port crate prepare flow with tests
**Files:** Create `scripts/release/release-crate.lua` — crate/tag mapping, manifest bump, workspace-dep sync, changelog dating, branch/commit/push/PR. Test `scripts/release/release-crate_test.lua` — semver refusal, dirty-tree refusal, existing-branch refusal, missing-Unreleased refusal, happy-path file states.
**Change:** New functions `crate_of`, `tag_of`, `bump_manifest`, `date_changelog`, `sync_workspace_dep`, `cmd_prepare` using `airsstack.fs.atomic_write`; `GH_BIN`/`CURL_BIN`/`CARGO_BIN` honored, `--dry-run` flag only, no `DRY_RUN` env.
**Proof:** written first, seen failing, then passing — `crate_prepare_parity` — fixture workspace ends on `release/<target>-<version>` with bumped manifests, synced dep, dated changelog, PR opened via stub `gh`; refusals named: semver, dirty tree, existing branch, missing Unreleased entries, main-not-up-to-date, gh absent.
**Done when:** `airsl check scripts/release` and `airsl test scripts/release` pass. Commit `feat(scripts): port release crate prepare to Lua`.

### Task 2 — Port crate ship flow, self-test, and cut over callers
**Files:** Modify `scripts/release/release-crate.lua` — merged-release re-verify, solo tag pushes, CLI-tag workflow watch, `PUBLISH=1` split flow, version-API index check; Test `scripts/release/release-crate_test.lua` — stub-gh/curl/cargo full-matrix checks; Modify `Makefile.toml` — `release-crate` task calls `airsl run`; Modify `RELEASING.md` — prepare/ship/publish commands; Delete `scripts/release-crate.sh`.
**Change:** New `cmd_ship` and `wait_release` with the 20-attempt `sleep 3` poll via `proc.run({"sleep","3"})` in the same budget shape; the index check hits `${REGISTRY_API}/crates/<crate>/<version>` and never a `/download` URL; re-ship without `PUBLISH=1` refused. Crate caller lines switch prefix only — `Makefile.toml:335,336`, `ci.yml:117,120`, `RELEASING.md` prepare/ship/publish commands.
**Proof:** written first, seen failing, then passing — `crate_ship_parity` — every check site in `scripts/release-crate.sh:266-379` has a passing Lua counterpart, including split-flow publish and the `/download` avoidance.
**Done when:** `airsl test` passes, `cargo make release-crate` passes, and the shell file is gone. Commit `feat(scripts): cut release crate over to Lua`.

## Risks

- Largest choreography of the four scripts (branching, tagging, polling, publishing); the stub matrix in Task 2 is the parity anchor.
- `RELEASING.md` step 3/5 commands must match the Lua operands exactly; the runbook is only text, so a careful diff of the changed lines is the check.
- Riskiest step: tag-push-then-watch sequencing against a local fixture remote; covered by the Task 2 happy-path test.

## Proof

Plan-wide: `cargo make lua` green, `cargo make release-crate` green, `sh scripts/release-crate.sh` no longer exists.

## Review findings

- PASS, no blockers (reviewer report `/tmp/shell-to-lua-03-review.md`, scope `a25038c^..85c2d43`): ship flow matches deleted shell `:177-263` step-for-step (20-attempt sleep-3 poll, solo tag pushes, CLI-tag watch gating, PUBLISH=1 split, index check with zero `/download`, re-ship refusal); crate-only caller lines; shell gone.
- Verified by orchestrator: confined `airsl test scripts/release` 38 passed / 0 failed; `cargo make release-crate` green; no `release-crate.sh` invocations remain.
- Minor notes (non-blocking, recorded open): semver gate slightly stricter than shell (fails safe; `N.N.N…` versions identical). `opts.publish` test-only key forced by confined `env.set/get` denial; production paths honor env rules. Self-test tally authority: 17 ok + `failures: 0` (handoff said 18/18).

## Deviations

- None. No spec/intent claim contradicted; no `disproves` set.
