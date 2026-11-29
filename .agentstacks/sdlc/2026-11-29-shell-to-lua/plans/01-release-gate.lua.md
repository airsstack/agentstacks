---
status: done
created: 2026-11-29
built-on: f8342a312de6
---

# Release Gate Lua Port Implementation Plan
**Goal:** Replace `scripts/release-gate.sh` with a parity-proven Lua module.
**Architecture:** one self-contained module plus its test file in `scripts/release/`, no shared library.
**Tech Stack:** Lua 5.4 under airsl 0.1.5 (`airsl run --policy trusted`, `airsl test`, `airsl check`).
**Content authority:** spec §§1–3, 5–6; gate bullets of §4.

```
## Files that change
Create scripts/release/release-gate.lua, scripts/release/release-gate_test.lua
Modify Makefile.toml, .github/workflows/ci.yml,
  .github/workflows/release-artifact.yml
Delete scripts/release-gate.sh
```

### Task 1 — Port gate pure logic with unit tests
**Files:** Create `scripts/release/release-gate.lua` — version compare, `**/`-prefix glob matcher, range verdicts. Test `scripts/release/release-gate_test.lua` — no-bump/named-artifacts, clean bump pass, paperwork-only pass, excluded-only pass, exclude-edit refusal, vanity-bump refusal, missing-entry refusal.
**Change:** New functions `version_of`, `excluded`, `check_range` with the shell semantics from spec §4; refusal strings byte-identical.
**Proof:** written first, seen failing, then passing — `release-gate_test.lua` — each fixture diff yields the shell verdict word for word.
**Done when:** `airsl check scripts/release` and `airsl test scripts/release` pass. Commit `feat(scripts): port release gate logic to Lua`.

### Task 2 — Port gate CLI, self-test, and cut over callers
**Files:** Modify `scripts/release/release-gate.lua` — `--self-test` and `--repo DIR BASE HEAD` entry; Test `scripts/release/release-gate_test.lua` — fixture-repo end-to-end cases; Modify `Makefile.toml` — `lua` task gains packs-style grants for `scripts/release`, `release-gate` task calls `airsl run`; Modify `.github/workflows/release-artifact.yml` and `release-readiness` job — gate call prefix; Delete `scripts/release-gate.sh`.
**Change:** New `main` mapping exit codes (0 clean, 1 violation, 2 usage) and `self_test` building the ten fixture repos from spec §4; gate caller lines switch interpreter prefix only — `Makefile.toml:320,322`, `ci.yml:115,118,126`, `release-artifact.yml:85`. The artifact lines in those same files (`Makefile.toml:321,323`, `ci.yml:116,119`) belong to plan 02 and are not touched here.
**Proof:** written first, seen failing, then passing — `gate_self_test_parity` — Lua `--self-test` passes 10/10 and names the same artifacts as the shell run.
**Done when:** `airsl test` with the new grants passes, `cargo make release-gate` passes, and the shell file is gone. Commit `feat(scripts): cut release gate over to Lua`.

## Risks

- GlobMatcher parity: the shell `case` shapes vs Lua patterns could differ on odd `exclude` values; the excluded-only and exclude-edit fixtures pin it.
- The `lua` task grant change widens `airsl test` scope for `scripts/release`; packs tests are untouched.
- Caller enumeration verified by `grep -rn "release-gate\.sh\|release-artifact\.sh\|release-crate\.sh\|corpus-fetch\.sh" Makefile.toml .github/workflows/ RELEASING.md` (2026-11-29): gate callers are `Makefile.toml:320,322`, `ci.yml:115,118,126`, `release-artifact.yml:85`; nothing else references the gate script.

## Proof

Plan-wide: `cargo make lua` (check + test + fingerprint + text gates) green, `cargo make release-gate` green, `sh scripts/release-gate.sh` no longer exists.

## Review findings

- PASS, no blocking findings (reviewer report `/tmp/shell-to-lua-01-review.md`): file sets match plan exactly; plan-02 artifact lines untouched; exit-code contract verified live (self-test 0, no-args/extra-arg 2); refusal bodies byte-identical to shell.
- Verified by orchestrator: `cargo make lua` green (28 passed, 0 failed; fingerprint/text/api/pin gates passed), `cargo make release-gate` green (gate 10/10, artifact 9/9), `scripts/release-gate.sh` gone, no `release-gate.sh` references remain.

## Deviations

- 2026-11-29: one `sdlc-task-briefer` spawn's wait returned `target_missing`, but its result arrived via runtime context; brief content used, no work lost. No spec/intent claim contradicted; no `disproves` set.
