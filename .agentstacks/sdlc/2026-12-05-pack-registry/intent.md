---
status: approved
created: 2026-12-05
---

# Intent: single-source pack registry

## Problem

The set of official packs is hardcoded in the core in at least three places
(`OFFICIAL_PACKS`, `STREAM_PREFIXES` plus one const per pack, and tests that
assert exact counts), with the same counts repeated in book prose. Adding
`guideline-go` proved the tax: one new pack directory required edits across
core, CLI tests, and five book files. Every future pack repeats this surgery,
and any missed site silently drifts (a red count test, stale "five packs"
wording) until someone trips over it.

## Affected systems

- `crates/agentstacks` (`types/shorthand.rs`: pack list, stream table, tag tests)
- `crates/agentstacks-cli` (`tests/packs.rs`: install list, count assertion)
- `book/` (prose that counts packs or enumerates them)

## Desired outcome

A new official pack is added by creating its directory plus exactly one
registry entry. Core, tests, and book derive everything else, so a pack can
never again land with a stale count or a missing stream.

## Constraints

- Registry holds pack names only; `packs-<name>-v` streams derive by rule,
  with a test enforcing the derivation.
- `OFFICIAL_PACKS` / `STREAM_PREFIXES` shapes are internal and may change
  (no external stability promise on their exact types).
- Book prose in this chain becomes count-free ("the official packs"), so
  wording never stales again.
- The closed-stream release invariant is preserved: an unknown name still
  resolves to no stream.

## Non-goals

- No change to the pack format, the extension API, or release tagging itself.
- No auto-discovery of third-party packs; the registry stays an explicit,
  reviewed list.
- No version pinning in the registry (versions live in each `pack.toml`).
