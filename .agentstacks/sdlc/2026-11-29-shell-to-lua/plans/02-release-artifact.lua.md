---
status: done
created: 2026-11-29
depends-on: [01]
built-on: f8342a312de6
---

# Release Artifact Lua Port Implementation Plan
**Goal:** Replace `scripts/release-artifact.sh` with a parity-proven Lua module.
**Architecture:** one self-contained module plus its test file in `scripts/release/`, requiring the `agreement` and `suggest` tables.
**Tech Stack:** Lua 5.4 under airsl 0.1.5 (`airsl run --policy trusted`, `airsl test`, `airsl check`).
**Content authority:** spec §§1–3, 5–6; artifact bullets of §4.

```
## Files that change
Create scripts/release/release-artifact.lua,
  scripts/release/release-artifact_test.lua
Modify Makefile.toml, .github/workflows/ci.yml, RELEASING.md
Delete scripts/release-artifact.sh
```

### Task 1 — Port artifact preflight with unit tests
**Files:** Create `scripts/release/release-artifact.lua` — manifest/changelog agreement via required tables, tag-newness checks, offline warning. Test `scripts/release/release-artifact_test.lua` — dirty-tree, version-mismatch, existing-tag, missing-entry, clean-dry-run refusals and verdicts.
**Change:** New functions `manifest_for`, `changelog_for`, `preflight` reusing `agreement.check` and `agreement.has_entry` by require instead of subprocess; refusal strings byte-identical; `AIRSL_BIN`/`DRY_RUN` honored per spec §3.
**Proof:** written first, seen failing, then passing — `artifact_preflight_parity` — each refusal fires before any side effect with the shell text.
**Done when:** `airsl check scripts/release` and `airsl test scripts/release` pass. Commit `feat(scripts): port release artifact preflight to Lua`.

### Task 2 — Port dispatch-watch flow, self-test, and cut over callers
**Files:** Modify `scripts/release/release-artifact.lua` — workflow dispatch, 20-attempt `sleep 3` poll via `proc.run`, run-watch; Test `scripts/release/release-artifact_test.lua` — stub-`gh` dispatch refusal, failed-dispatch stop, successful watch-by-id; Modify `Makefile.toml` — artifact lane calls `airsl run`; Modify `.github/workflows/release-artifact.yml` and `RELEASING.md` — wrapper call prefix; Delete `scripts/release-artifact.sh`.
**Change:** New `dispatch` and `watch` using `proc.run` with the `headBranch == "main"` run filter; `self_test` covering all nine shell cases with stub executables on `PATH`. Artifact caller lines switch prefix only — `Makefile.toml:321,323` (inside the `release-gate` task; there is no artifact lane), `ci.yml:116,119`, `RELEASING.md` wrapper command — plus the 20-attempt `sleep 3` poll via `proc.run({"sleep","3"})` in the same budget shape.
**Proof:** written first, seen failing, then passing — `artifact_self_test_parity` — Lua `--self-test` passes 9/9 with no network except through stubs.
**Done when:** `airsl test` passes, `git diff -- .github/workflows/` shows only wrapper-call lines changed, and the shell file is gone. Commit `feat(scripts): cut release artifact over to Lua`.

## Risks

- The stub-`gh` `--jq` emulation moves from shell+jq to Lua pattern matching on `run list` JSON; the watch-path fixture pins the `databaseId` extraction.
- `RELEASING.md` manual-equivalent header block stays accurate because the Lua module keeps the same operands.
- Riskiest step: poll-loop parity (attempt budget, `started_at` comparison); covered by the successful-watch fixture with a future-dated run.

## Proof

Plan-wide: `cargo make lua` green, a dry run against a fixture repo prints `dry run: verified`, `sh scripts/release-artifact.sh` no longer exists.

## Review findings

- PASS, no blockers (reviewer report `/tmp/shell-to-lua-02-review.md`, scope `835db11^..aba24b5`): file sets match tasks 1-2; refusals byte-identical and unit-pinned; dispatch/watch keeps 20-attempt sleep-3 poll with verbatim `headBranch == "main"` filter; self-test 9/9 trusted run; artifact-only caller lines.
- Verified by orchestrator: confined `airsl test scripts/release` 32 passed / 0 failed; `cargo make lua` green; `scripts/release-artifact.sh` gone with no remaining references; plan-01 gate work committed separately as `9ba9068`.
- Minor notes (non-blocking, recorded open): shell-vs-Lua version-shape regex diverges only on non-versions (`1x2y3`, `1.2.3abc`, `1.2.`); real `MAJOR.MINOR.PATCH` versions behave identically. Task 2 file list omits `release-artifact.yml` while Change cites it — implementation retargets both correctly. Machine runs airsl 0.3.1, plan cites 0.1.5; all gates observed green on 0.3.1.

## Deviations

- None. No spec/intent claim contradicted; no `disproves` set.
