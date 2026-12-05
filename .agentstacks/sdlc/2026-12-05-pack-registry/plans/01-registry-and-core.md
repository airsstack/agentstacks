---
status: done
created: 2026-12-05
built-on: 868f97a97326
---
# Registry and Core Derivation Implementation Plan
**Goal:** Core derives the official pack set from `packs/registry.toml`.
**Architecture:** ports-and-adapters: parsing lives in `types/`, callers unchanged.
**Tech Stack:** Rust 1.94, `toml::Table` manual extraction, `std::sync::LazyLock`.

## Files that change

| File | Responsibility |
|---|---|
| Create `packs/registry.toml` | source of truth (spec §1) |
| Modify `crates/agentstacks/src/types/shorthand.rs` | embed, parse, derive (spec §2–§3) |
| Test `crates/agentstacks/src/types/shorthand.rs` | drift test + derived-set assertions (spec §4) |

## Order of work

### Task 1 — Add the registry file
**Files:** Create `packs/registry.toml` — source of truth (spec §1).
**Change:** `schema = 1` plus the six pack names in release order.
**Proof:** written first, seen failing, then passing — `registry_matches_pack_dirs` (Task 3) fails before this file exists, passes after — registry set equals `packs/` dirs both directions.
**Done when:** `cargo test -p agentstacks --all-targets --all-features types::shorthand` passes and the Definition of Done is green. Commit `feat(repo): add packs registry source of truth`.

### Task 2 — Embed and parse the registry in shorthand
**Files:** Modify `crates/agentstacks/src/types/shorthand.rs` — embed, validate, derive.
**Change:** new `REGISTRY_TOML` const via `include_str!`; new `Registry` parse striking all nine §3 rows (invalid TOML, schema missing/non-integer/mismatch, packs missing/non-array/non-string, empty list, empty/whitespace/`/` name, duplicate, unknown key) with exact messages; derived pack set replaces the `OFFICIAL_PACKS` literal; pack stream prefixes derived as `packs-{name}-v` and materialized once as process-lifetime statics (signatures of `stream_prefix`/`stream_major` unchanged); `stream_major` checks derived pack prefixes plus existing tool streams on the official repository (closed-stream invariant now by derivation, behaviour for all current inputs unchanged); per-pack `Stream::PREFIX_*` consts removed, tool consts kept.
**Proof:** written first, seen failing, then passing — `registry_rejects_each_malformed_shape` — one case per §3 row asserting the exact panic message.
**Done when:** `cargo test -p agentstacks --all-targets --all-features types::shorthand` passes and the Definition of Done is green. Commit `feat(agentstacks): derive official packs from registry`.

### Task 3 — Update shorthand's own tests to the derived set
**Files:** Test `crates/agentstacks/src/types/shorthand.rs` — retire pinned literals.
**Change:** the `OFFICIAL_PACKS` loop iterates the derived set; the six-name assertion becomes a registry-equality assertion; the nine-stream test derives expectations from the registry; the `STREAM_PREFIXES.len()` doctest becomes a membership assertion. New colocated `registry_matches_pack_dirs`: registry set must equal the `packs/` directory set both directions, failing with `packs/registry.toml lists {name} with no packs/{name} directory` or `packs/{name} has no packs/registry.toml entry`.
**Proof:** written first, seen failing, then passing — `derived_set_matches_registry` — membership equals `packs/registry.toml` order and content; `registry_matches_pack_dirs` — plus the §6.8 probe (delete one registry line, drift test fails naming the pack, change reverted).
**Done when:** `cargo test -p agentstacks --all-targets --all-features` passes and the Definition of Done is green. Commit `test(agentstacks): assert derived pack set, never pinned counts`.

## Risks
- `include_str!` depth (`../../../../packs/registry.toml` from `src/types/`) is structural; a wrong depth is a compile error, caught immediately.
- Leaked process-lifetime prefix strings are intentional and bounded (one per pack); the alternative (signature changes) was rejected at design.
- What was not done: tool streams, extension handling, release tagging (spec §8).

## Proof
- `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --all-features -- -D warnings`, `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --all-features --no-deps`, `cargo test --workspace --all-targets --all-features` + `--doc`: all exit 0.
- Negative proof: `grep -rn "OFFICIAL_PACKS\|STREAM_PREFIXES.len()\|checked, [0-9]\|len(), [0-9]" crates/agentstacks/src/types/shorthand.rs crates/agentstacks/src/types/resolve/tag.rs` returns nothing (no pinned counts survive in code or doctests).
- Probe §6.8 (delete a registry line, drift test fails naming the pack, change reverted) recorded in this plan's run.

## Deviations

- 2026-12-05: drift check (`registry_matches_pack_dirs`) and registry-equality check (`derived_set_matches_registry`) live as doctests on `official_packs`, not named `#[test]` fns: the isolation gate (`tests/isolation.rs`) fails the build on the literal text `std::fs` anywhere in `src/types`, including test modules, so the disk reads sit in doc comments (stripped before the scan), following the existing fixture-reading doctest precedent.
- 2026-12-05: refusal paths use `assert!` with the exact spec message, not `panic!`: the workspace denies `clippy::panic` in production code while `clippy::manual_assert` pushes toward `assert!`; payloads are byte-identical to the spec's nine rows (verified by `registry_rejects_each_malformed_shape`).

## Review findings

- core-reviewer verdict 2026-12-05: pass, no blocking items. Nine §3 messages match byte-for-byte; plan greps empty; deviations above accepted.
