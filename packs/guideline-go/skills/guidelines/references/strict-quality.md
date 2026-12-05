# Go — Strict Quality Bar

Non-negotiable quality gates for every Go change. A change is **not done** until every command in
the gate exits `0` — and `gofmt -l` prints nothing — on a clean checkout.

Primary source: the gate itself (`../SKILL.md` § Definition of Done). This file states the policy
behind it: what each step enforces, the baseline it needs, what review holds, and the edge cases
where the gate is silent. It never restates the commands.

## What each step enforces

- `gofmt -l` catches whitespace, indentation, and import-sorting drift. The command exits `0`
  either way, so **output-emptiness, not the exit code, is the bar**: any printed path fails
  the gate. Probed: a spaced `fmt.Println(  "x"  )` makes `gofmt -l` print the file.
- `go vet` type-checks every package and runs the stdlib-adjacent checks (`printf`, `govet`
  analyzers). Probed: `fmt.Sprintf("%d", "not an int")` reports `wrong type string`.
- `golangci-lint run` executes the required baseline below as checks — linters and formatters
  alike (`Active 9 linters: [err113 errcheck errorlint gofmt goimports govet ineffassign
  staticcheck unused]`). Probed: a defect file draws one finding per class in a single run.
- `go test -race` compiles every package and runs unit tests plus `Example` output tests.
  There is deliberately no separate build or doctest step: `go vet` type-checks, `go test`
  compiles, and `Example` functions with `// Output:` run inside `go test`.

## Required `.golangci.yml` baseline

The guideline requires this baseline in the Go project (sibling precedent: Python's required
`[tool.*]` tables). Linter set D3c plus the formatters:

```yaml
version: "2"
linters:
  enable: [errcheck, govet, ineffassign, staticcheck, unused, errorlint, err113]
formatters:
  enable: [gofmt, goimports]
```

Each member earns its place — defaults plus `errorlint` and `err113` as linters, `gofmt` and
`goimports` as formatters (every defect-table row re-verified 2026-12-05 on go1.27.4 with the
pinned binary): `errcheck` catches unchecked `f.Close`/`os.Remove`; `err113` catches dynamic
`errors.New`/`fmt.Errorf("…%v…")`; `errorlint` catches `err == io.EOF` (each is the other's
backstop — see `errors.md`); `goimports` merges split import blocks that `gofmt` passes;
`govet`/`ineffassign`/`staticcheck`/`unused` are the hygiene floor. `gofmt` needs no config;
`golangci-lint` needs this file, which is why review holds its presence: no gate step detects
a missing or weakened baseline (the same known gap the Python pack documents).

- **Pin:** `golangci-lint v2.15.0`, the latest release at spec time. Re-prove at execute;
  upgrades are one-line deliberate bumps with a recorded re-probe. The CI binary must match
  the pin, or review fails the change.
- **No weakening:** removing an entry, or a `default:` change that drops one, fails review.
  Additions are allowed.

### Suppressions

Suppressions name the linter with a reason: `//nolint:errcheck // reason: …`. Blanket
`//nolint` fails review (sibling precedent: Python's blanket-suppression rule).

## Gate-vs-review split

The gate cannot see everything; review holds the rest:

- **`-race` guards only where cgo exists.** Probed: `CGO_ENABLED=0 go test -race -count=1`
  exits `0` without engaging the detector and without warning. The flag stays on the command
  line so cgo-capable hosts always check; review holds race-safety on cgo-less hosts.
- **Scope is the repo root.** Per-package scoping (`go test ./api/...`) is allowed during
  development; the release form is `./...`.
- **Generated files are exempt from style and test rules** (see `modules.md`), but they still
  trigger the hook — review enforces the exemption, not the manifest.

## Edge behaviors (all probed 2026-12-05 unless noted)

- **Empty module:** the gate passes vacuously (`? [no test files]`, exit `0`); review asks
  why the module exists.
- **Malformed `go.mod`:** gate red — `go: errors parsing go.mod` + `syntax error
  (unterminated block…)`; fix the manifest before anything else.
- **GOPATH / no-module mode:** no `go.mod`/`go.work` marker in any ancestor means the hook
  finds no detect marker and emits nothing (code reading:
  `packs/core/hooks/lib/enforce.lua:201-218`). Stated as mechanism, not behavior.
- **`GOOS`-tagged files:** a `//go:build windows` file is ignored by `go vet` and `go test`
  on linux (exit `0`). The gate covers the host platform only; cross-`GOOS` builds are not
  a gate step.
- **`vendor/`:** `go list ./...` omits it, so every `./...` gate step skips it.
- **Marker ascends:** `detect` ascends from the touched file's own directory
  (`packs/core/hooks/lib/enforce.lua:220-230`), so a file in a module nested under a
  `go.work` root still matches (GATE 2).
- **Dodge rejection:** a hand-written file must not match generated patterns or carry the
  generated marker to dodge the rules; review rejects the dodge.

## Reviewer checklist

- Every gate command exits `0` and `gofmt -l` prints nothing; `golangci-lint fmt` would
  rewrite nothing.
- The `.golangci.yml` baseline is present, unweakened, and the binary is the pinned
  `v2.15.0` (or a re-probed deliberate bump).
- Every suppression names its linter with a reason; no blanket `//nolint`.
- The `go` directive is `≥ 1.27` (see `generics.md`); no generated-pattern dodge; no
  unexempted missing test (see `testing.md`).
