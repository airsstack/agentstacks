---
status: approved
created: 2026-12-05
built-on: 23810c48af93
---

# Spec: single-source pack registry

One `packs/registry.toml` names the official packs; core embeds it, derives
`packs-<name>-v` streams by rule, and tests enforce the rest. A new pack
becomes one directory plus one registry line. Every behaviour and external
fact below carries its proof beside it; sibling paths are `file:line` opened
in this task, tool claims are the command and its real output.

## 1. Registry file

`packs/registry.toml` (new file, the only per-pack edit):

```toml
schema = 1
packs = ["core", "sdlc", "journal", "guideline-rust", "guideline-python", "guideline-go"]
```

- `schema` is an integer, `1` today; `packs` is an array of strings in release
  order. Unknown top-level keys are rejected (typo guard; safe because the
  file ships embedded in the binary — §2 — so a binary never meets a newer
  registry than the one it was built with).
- Order is the packs' canonical order (table, docs, install output).

## 2. Core consumption

`types/shorthand.rs` embeds the file at compile time (the `include_str!`
precedent is `types/protocol/runtime.rs:33`; the crate has no `build.rs` —
`ls crates/agentstacks/build.rs` fails while `ls crates/agentstacks/` shows
`assets Cargo.toml CHANGELOG.md README.md src tests`, so codegen would add
the crate's first build script):

```rust
const REGISTRY_TOML: &str = include_str!("../../../../packs/registry.toml");
```

(The depth is structural: from `src/types/`, four `..` reach the repo root;
`find crates/agentstacks -maxdepth 3 -name runtime.lua` shows the mirrored
three-level `assets/` precedent from one directory deeper.) A missing file is
a compile error, which is the correct failure — a release without a registry
must not build.

Parsing follows the codebase's manual-extraction style (`types/lock/entry/locked.rs:329`
parses to `toml::Table`; `types/project/upgrade.rs:52` reads with
`as_integer` in production code; `toml` is already a dependency —
`crates/agentstacks/Cargo.toml:33`), not a serde struct: parse to
`toml::Table`, extract `schema` (`as_integer`) and `packs`
(array of `as_str`), once, into process-lifetime statics (`std::sync::LazyLock`;
toolchain is Rust 1.94, edition 2024 — `Cargo.toml:6-7`).

Public behaviour contracts (exact shapes are the plan's choice; `status: free`
per the approved intent):

- Membership: the official pack set equals the registry, in registry order.
  `OFFICIAL_TOOLS` and the tool streams are untouched (registry covers packs only).
- `stream_prefix(Flag::Pack, name)` returns `Some("packs-{name}-v")` iff `name`
  is registered; tool-flag and unknown-name behaviour is byte-for-byte what it
  is today (`types/resolve/update.rs:208`, `src/app/init.rs:224`,
  `src/app/ext/add.rs:95` are the only non-test callers, all through these
  functions — the only other references outside `types/shorthand.rs` are the
  re-exports at `types/mod.rs:287` (`STREAM_PREFIXES`) and `types/mod.rs:297`
  (`stream_prefix`)).
- `stream_major` returns `Some(API_MAJOR)` for derived pack prefixes and
  existing tool streams on the official repository, else `None` — the
  closed-stream invariant is preserved, now enforced by derivation instead of
  a closed table.
- Derived prefix strings are materialized once as process-lifetime statics, so
  `stream_prefix` keeps returning `Option<&'static str>` and no caller
  signature changes.
- The per-pack `Stream::PREFIX_*` constants go away (no external users —
  the grep for all eight names outside `types/shorthand.rs` finds nothing);
  tool `PREFIX_*` constants stay. The `OFFICIAL_PACKS` array literal itself
  also goes away, replaced by the derived static; its two test uses go with
  it — the `for name in OFFICIAL_PACKS` loop (`shorthand.rs:468`) iterates the
  derived set, and the six-name literal assertion (`shorthand.rs:475`) becomes
  a registry-equality assertion.

## 3. Error handling

All malformed-registry failures panic at first use with an exact message
starting `packs/registry.toml: ` (approved intent decision; only a bad
release can trigger one, and §4 guards every release). "First use" means the
first call through any registry-backed query — pack-membership, `stream_prefix`,
or `stream_major` — whichever the process reaches first; every entry point
initializes the same `LazyLock` and panics identically. Cases:

| Registry content | Message |
|---|---|
| not valid TOML | `packs/registry.toml: invalid TOML: {toml error}` |
| `schema` missing / not integer | `packs/registry.toml: schema must be an integer` |
| `schema != 1` | `packs/registry.toml: unsupported schema {n}, expected 1` |
| `packs` missing / not array of strings | `packs/registry.toml: packs must be an array of strings` |
| empty list | `packs/registry.toml: no packs listed` |
| empty / whitespace-only name | `packs/registry.toml: invalid pack name {name:?}` |
| name containing `/` or whitespace | `packs/registry.toml: invalid pack name {name:?}` |
| duplicate name | `packs/registry.toml: duplicate pack {name:?}` |
| unknown top-level key | `packs/registry.toml: unknown key {key:?}` |

No `Result` plumbing: every fallible caller today returns `Option` or a
narrow error, and threading a release-impossible failure through
`classify`/`stream_prefix`/`init`/`update` buys nothing (§4 makes it
unreachable).

## 4. Drift enforcement (tests fail the build)

- New colocated test `registry_matches_pack_dirs`: the registry set must
  equal the `packs/` directory set in both directions. Failure names both
  sides: `packs/registry.toml lists {name} with no packs/{name} directory`
  / `packs/{name} has no packs/registry.toml entry`. (Precedent for reading
  the directory: `repo_dirs` at `crates/agentstacks-cli/tests/packs.rs:1034`.)
- `tests/packs.rs` stops pinning counts: the install list is read from
  `packs/registry.toml` at test time and the version assertion becomes
  `checked == registry.len() + 3` ("three extensions" stays literal —
  extensions are out of scope), with its message reworded to match
  (`:1061` today reads `"six packs and three extensions"`). The stale test-fn
  names `five_packs_install` (`:357`) and `five_packs_install_on_both_tools`
  (`:405`) are renamed to count-free names, and the four "all six packs"
  comments become "all official packs".
- `types/resolve/tag.rs::splits_every_stream_shape` loops the registry:
  for each name, `packs-{name}-v1.0.0` must split into prefix + version.
- No test or doctest may assert a pack count or a stream-table length again:
  the `STREAM_PREFIXES.len()` doctest and the shorthand count assertions
  become membership assertions (`contains`, `any`).

## 5. Book de-counting

Six spots become count-free (all opened in the prior task):

| File | Current | New |
|---|---|---|
| `book/src/introduction.md:19` | "six official packs: `core`, …" | "the official packs: `core`, …" (keep the name list; drop the number) |
| `book/src/ch02-00-packs.md:4` | "The six official packs come with agentstacks:" | "The official packs come with agentstacks:" |
| `book/src/ch04-00-cli.md:65` | "- Official packs: `core`, …, `guideline-go`." | unchanged names, no number (already number-free; verify only) |
| `book/src/ch06-03-opencode.md:125` | "With the six official packs, …" | "With the official packs, …" |
| `book/src/ch06-07-musecode.md:197` | "With the six official packs, …" | "With the official packs, …" |
| `tests/packs.rs` comments | "all six packs" (×4) | "all official packs" |

The `ch02-00` pack table keeps one row per pack (rows are per-pack truth,
not counts — the next pack still adds a row, which is correct and local).

## 6. Verification (what plan must prove)

| # | Behaviour | Proof |
|---|---|---|
| 1 | `cargo fmt --all -- --check` clean | command output |
| 2 | `cargo clippy --workspace --all-targets --all-features -- -D warnings` clean (full gate; `-p` scoping is for iteration only) | command output |
| 3 | `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --all-features --no-deps` clean (updated doctests) | command output |
| 4 | shorthand suite green incl. new drift test | `cargo test --workspace --all-targets --all-features` + `--doc` outputs |
| 5 | every panic row in §3 fires with its exact message | one probe per row (unit tests asserting the message) |
| 6 | count test passes with no pinned pack number | `cargo test -p agentstacks-cli --test packs` (targeted; full file is heavy) |
| 7 | `cargo make book-build` exit 0, no "five/six official packs" remains | `grep -rn "six official\|five official" book/src/` empty |
| 8 | deleting a registry line (probe, reverted) fails the drift test naming the pack | probe output, change reverted |

## 7. Reviewer checklist

- No caller outside `shorthand.rs` changed behaviour for existing inputs.
- No new public type or wrapper beside the registry constant and its parse.
- No pinned counts in code, doctests, tests, or prose.
- Panic messages match §3 byte for byte.

## 8. Non-goals (from the approved intent)

No pack-format, extension-API, or release-tagging change; no third-party
discovery (explicit reviewed list stays); no versions in the registry.
