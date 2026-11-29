---
status: approved
created: 2026-11-29
depends-on: [03]
built-on: f8342a312de6
---

# Corpus Fetch Lua Port Implementation Plan
**Goal:** Replace the corpus fetch wrapper with a parity-proven Lua module.
**Architecture:** one self-contained module plus its test file in `scripts/release/`; the `fetch.rs` guard tests migrate to Lua and the Rust file is deleted.
**Tech Stack:** Lua 5.4 under airsl 0.1.5 (`airsl run --policy trusted`, `airsl test`, `airsl check`).
**Content authority:** spec §§1–3, 5–6; corpus bullets of §4.

```
## Files that change
Create scripts/release/corpus.lua, scripts/release/corpus_test.lua
Modify Makefile.toml
Delete scripts/corpus-fetch.sh, crates/claudevs/tests/fetch.rs
```

### Task 1 — Port corpus fetch with guard tests
**Files:** Create `scripts/release/corpus.lua` — manifest parsing, per-record clone, malformed-record guard, fetch-log accounting. Test `scripts/release/corpus_test.lua` — empty-field rejection before removal, accounting-drift detection, no-clone-no-dir, duplicate-slug shell parity.
**Change:** New functions `parse_manifest`, `fetch_record`, `run` reading the fetch log with `airsstack.fs.read` instead of a pipeline counter; honors `[manifest] [dest]` defaults and stale-marker cleanup; network failures name the row and never repin.
**Proof:** written first, seen failing, then passing — `corpus_guard_parity` — every `fetch.rs` guard scenario rejects or accounts identically without network (unreachable origins only).
**Done when:** `airsl check scripts/release` and `airsl test scripts/release` pass. Commit `feat(scripts): port corpus fetch to Lua`.

### Task 2 — Retire fetch.rs, cut over lanes, delete shell
**Files:** Delete `crates/claudevs/tests/fetch.rs` — guards now live in `corpus_test.lua`; Modify `Makefile.toml` — the `corpus-fetch` lane (`:528`) calls `airsl run` (the `corpus-check` lane uses cargo and is untouched); Delete `scripts/corpus-fetch.sh`.
**Change:** No Rust source changes; the `fetch` harness and its `script()`/`fetch()` helpers go away with the file.
**Proof:** written first, seen failing, then passing — `claudevs_suite_still_green` — `cargo test -p claudevs` passes with the file removed and no other test referencing it.
**Done when:** `cargo test -p claudevs` passes, `cargo make lua` passes, and both the shell file and `fetch.rs` are gone. Commit `feat(scripts): cut corpus fetch over to Lua, retire fetch.rs`.

## Risks

- Deleting a passing Rust test file looks like coverage loss; the Task 1 guard tests are its named replacement, mapped one guard to one test.
- `cargo test --workspace` must not regress from the deletion; Task 2 proves the crate suite green.
- Corpus lanes stay out of `dod` and CI, so a broken fetch would surface only before a release — the migrated guard tests are the backstop.

## Proof

Plan-wide: `cargo test -p claudevs` green, `cargo make lua` green, neither `scripts/corpus-fetch.sh` nor `crates/claudevs/tests/fetch.rs` exists.
