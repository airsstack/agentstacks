---
status: approved
created: 2026-12-05
---

# Intent: guideline-go pack

## Problem

Agents working in Go repositories get no engineering rules and no Definition of
Done. The `core` pack's enforcement hook points Rust files at
`guideline-rust` and Python files at `guideline-python`, but a `.go` file
under a `go.mod` project matches nothing, so Go work runs without a gate.
Go is the third language the project committed to support, with primary
references named (Effective Go, the Google Go style guide's best-practices,
and the 2013 best-practices talk) and a minimum version of `1.27.x` so the
guideline can use the latest generic-method feature.

## Affected systems

- `packs/` — a new `guideline-go` pack beside `guideline-rust` and
  `guideline-python` (same shape: `pack.toml`, `enforcement.json`,
  `skills/guidelines/SKILL.md`, `references/`).
- `book/src/` — one include chapter (`ch02-06-guideline-go.md`), one row in
  the `ch02-00-packs.md` table, one line in `SUMMARY.md`, mirroring how the
  Rust and Python packs are documented.
- The `core` pack's enforcement hook needs no change: it already loads every
  `enforcement.json` beside it, so a new pack is picked up by adding files.

## Desired outcome

A `guideline-go` pack that gives Go work the same treatment the Rust and
Python packs give theirs: one skill with a Definition of Done gate
(`gofmt`, `go vet`, a pinned `golangci-lint`, `go test`) and a set of
references covering errors, generics (including the Go 1.27 method rules),
interfaces, naming, testing, module layout, and doc discipline, plus an index
of the Google Go style guide. The book lists it alongside the other packs.

## Constraints

- Same pack anatomy as its siblings: `SKILL.md` holds the gate and the rule
  index, detail lives in `references/`, one file per rule.
- Go floor is `1.27.x` (`go.mod` says `go 1.27`); the toolchain itself
  enforces this for generic methods.
- `golangci-lint` is pinned to an exact version resolved at spec time and
  re-proved at execute time; upgrades are deliberate one-line bumps, never
  drift.
- Sources follow the sibling approach: the three named primaries first, the
  normative Google Go guide where they defer to it, and tool-behavior probes
  for every gate claim.
- No solution content beyond a one-line direction: the spec settles the gate
  commands, the reference list, and the gate-vs-review split.

## Non-goals

- Dogfooding the pack on a Go module in this repo: the project is Rust, so
  there is nothing to apply it to; probes stand in for a trial run.
- Changing the `core` pack, the enforcement hook mechanism, or any existing
  pack.
- A weaker tier or partial adoption path: like its siblings, the gate is
  pass/fail with no advisory level.
