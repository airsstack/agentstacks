---
status: done
created: 2026-12-05
depends-on: [01]
built-on: 868f97a97326
---
# Pinned-Count Test Migration Implementation Plan
**Goal:** No test pins a pack count ever again.
**Architecture:** tests read the same source of truth as core.
**Tech Stack:** Rust 1.94, existing `repo_dirs` helper, `toml::Table` in test code.

## Files that change

| File | Responsibility |
|---|---|
| Modify `crates/agentstacks-cli/tests/packs.rs` | registry-driven installs (spec §4) |
| Test `crates/agentstacks/src/types/resolve/tag.rs` | registry-looped shape test (spec §4) |

## Order of work

### Task 1 — Derive the install list and count assertion
**Files:** Modify `crates/agentstacks-cli/tests/packs.rs` — registry-driven installs.
**Change:** `init_tools` pack list read from `packs/registry.toml` at test time; `checked == registry.len() + 3` with message `"official packs and three extensions"` ("three extensions" stays literal — extensions are out of scope). `five_packs_install` becomes `all_official_packs_install` and `five_packs_install_on_both_tools` becomes `all_official_packs_install_on_both_tools`; four "all six packs" comments become "all official packs".
**Proof:** written first, seen failing, then passing — `every_official_pack_and_extension_is_at_version_one_or_later` — passes with the count derived, and a probe (temporarily remove one registry line, install test fails on the missing pack, revert) proves the install list is live, not hardcoded. (The naming-the-pack drift probe lives in plan 01 Task 3.)
**Done when:** `cargo test -p agentstacks-cli --test packs every_official_pack_and_extension_is_at_version_one_or_later` passes and the Definition of Done is green. Commit `test(agentstacks-cli): install packs from registry, not literals`.

### Task 2 — Parametrize the tag-shape test over the registry
**Files:** Test `crates/agentstacks/src/types/resolve/tag.rs` — one case per registered pack.
**Change:** `splits_every_stream_shape` (`tag.rs:166`) loops registry names asserting `packs-{name}-v1.0.0` splits into prefix + version, keeping the existing tool rows (`tag.rs:181-183`) and retired-prefix row (`tag.rs:184`).
**Proof:** written first, seen failing, then passing — `splits_every_stream_shape` — covers the `guideline-go` row the registry adds without a hand-written case.
**Done when:** `cargo test -p agentstacks --all-targets --all-features resolve::tag` passes and the Definition of Done is green. Commit `test(agentstacks): parametrize tag shapes over registry`.

## Risks
- The full `packs` integration file is heavy (real `init` runs); only the count test re-runs here, the rest is covered by the workspace gate in plan 01's Proof.
- What was not done: extension counts (out of scope, stay literal `+ 3`).

## Proof
- `cargo test -p agentstacks-cli --test packs every_official_pack_and_extension_is_at_version_one_or_later` passes; `grep -rn "five_packs\|six packs" crates/agentstacks-cli/tests/packs.rs` returns nothing.
- Full Definition of Done green per plan 01's Proof block.

## Deviations

- 2026-12-05: `all_official_packs_install` skills total 28 → 29 and `guideline-go-guidelines` added to the named-skills loop. Pre-existing rot, proven by stash: the committed `five_packs_install` fails 29-vs-28 without these changes (the guideline-go addition updated the count test but not the install totals). Required for the workspace gate.

## Review findings

- core-reviewer verdict 2026-12-05: pass, no blocking items. Install list reads the registry at test time; tag test loops `official_packs()`; rot fix accepted.
