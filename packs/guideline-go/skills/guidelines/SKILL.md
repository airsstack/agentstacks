---
name: guidelines
description: Use when writing or editing Go code or go.mod/go.work — supplies the Go Definition-of-Done (the exact gofmt, go vet, golangci-lint and go test command gate every change must pass) and an index of engineering rules (strict quality, errors, generics, interfaces, naming, testing, modules, doc discipline, and the Google Go Style Guide). Read the matching reference before applying a rule.
---

# Go Guidelines

Engineering rules and the Definition-of-Done for Go work. `SKILL.md` is the gate and the map;
the detail lives in `references/` and is read on demand.

## Definition of Done (the gate)

This block is the gate — the single canonical command set. Every command must exit `0` on a clean
checkout before a change is complete. `references/strict-quality.md` explains the policy behind it;
it does not restate the commands.

```bash
gofmt -l .
go vet ./...
golangci-lint run ./...     # pinned v2.15.0, baseline .golangci.yml
go test -race ./...
```

Rules of the gate:

- **`gofmt -l` must print nothing.** The command exits `0` whether or not a file is badly
  formatted, so output-emptiness, not the exit code, is the bar.
- **Pinned `golangci-lint v2.15.0` with the required `.golangci.yml` baseline.** Upgrades are
  one-line deliberate bumps with a re-probe recorded; see `references/strict-quality.md`.
- **There is deliberately no separate build step.** `go vet` type-checks and `go test` compiles
  every package, the same argument the Rust gate makes for clippy+test.
- **There is deliberately no separate doctest step.** `Example` functions with `// Output:` run
  inside `go test`.
- **`-race` stays on the command line but guards only where cgo exists.** With `CGO_ENABLED=0`
  the flag exits `0` without engaging the detector and without warning; review holds race-safety
  on cgo-less hosts.
- **Scope is the repo root.** Per-package scoping (`go test ./api/...`) is allowed during
  development; the release form is `./...`.

## Reference index

Read the one that matches your task:

- `references/strict-quality.md` — the policy behind the gate above: what each step enforces,
  the required `.golangci.yml` baseline, suppression rules, and the reviewer checklist.
- `references/errors.md` — return errors as values, never `panic` for control flow; sentinel
  `ErrX` vars, wrap with `%w`, inspect with `errors.Is`/`As`.
- `references/generics.md` — method type parameters, the two interface bans, standard
  constraints over hand-rolled ones; the `go 1.27` floor.
- `references/interfaces.md` — few-method, single-purpose, consumer-owned interfaces; accept
  interfaces, return structs.
- `references/naming.md` — Google naming decisions: no repetition, no `Get`, noun/verb names,
  `…test` double packages.
- `references/testing.md` — colocated `foo_test.go`, table-driven shape, `Example` + `// Output:`,
  the generated-file exemption and the `// Exempt` deferral form.
- `references/modules.md` — one module per repo by default, package-per-concept layout,
  `vendor/` exclusion, `go.work` use-dirs, generated-file patterns.
- `references/doc-discipline.md` — a doc comment on every exported name, name-first as
  review-held convention, comments explain why, no leakage.
- `references/google-style-guide.md` — the G-code index over the normative Google Go Style Guide,
  each entry pointing at the reference that applies it, departures named.

When a reference cross-mentions another rule, read that reference too if it bears on your change.
