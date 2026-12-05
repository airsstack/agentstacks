---
status: approved
created: 2026-12-05
built-on: 214f25732ef7
---

# Spec: guideline-go pack

A third guideline pack beside `guideline-rust` and `guideline-python`, giving
Go work the same treatment: one skill carrying a Definition-of-Done gate and
nine rule references, fired by the unchanged `core` enforcement hook, with a
book chapter that includes the pack README. Every behaviour and external fact
below carries its proof beside it; sibling paths are `file:line` opened in
this task, tool claims are the command and its real output, web claims are
artifacts fetched 2026-12-05 to `/tmp/godesign/` and quoted inline.

## 1. Pack shape

The pack mirrors the siblings file for file
(`packs/guideline-rust/skills/guidelines/SKILL.md:1-11` states the same
"gate and map" split; `packs/guideline-python/enforcement.json:1-7` shows the
manifest shape):

```
packs/guideline-go/
├── pack.toml              # name = "guideline-go", version = "1.0.0", api = 1
├── enforcement.json       # below
├── README.md              # pack intro (book chapter includes it whole)
├── CHANGELOG.md
└── skills/guidelines/
    ├── SKILL.md           # gate command block + 9-entry reference index
    └── references/        # strict-quality errors generics interfaces
                           # naming testing modules doc-discipline
                           # google-style-guide (each one rule)
```

`enforcement.json`:

```json
{
  "stack": "go",
  "detect": ["go.mod", "go.work"],
  "match": ["**/*.go", "**/go.mod", "**/go.work"],
  "skill": "{{skill guidelines}}",
  "phase": ["code", "design"]
}
```

`detect` ascends from the touched file's own directory
(`packs/core/hooks/lib/enforce.lua:220-230`), so a file in a module nested
under a `go.work` root still matches. `match` is pure OR with no negation
(`packs/core/hooks/lib/globs.lua:88-96`); `!` is only a character-class
operator inside `[...]` (`packs/core/hooks/lib/globs.lua:50-72`), so
generated files cannot be excluded here — they are exempted by
rule text instead (§5). The hook needs no change: it loads every
`enforcement.json` beside the core pack
(`packs/core/hooks/lib/enforce.lua:375-384`).

Book wiring mirrors the siblings: `book/src/ch02-06-guideline-go.md`
containing one line `{{#include ../../packs/guideline-go/README.md}}` (as
`book/src/ch02-04-guideline-rust.md:1` does), one row in the
`book/src/ch02-00-packs.md` table, one line in `book/src/SUMMARY.md` after
line 15 (`guideline-python`).

`SKILL.md` holds the gate and the index only, never restating rule policy —
the split the Rust gate documents
(`packs/guideline-rust/skills/guidelines/SKILL.md:6-11`).

## 2. Definition of Done

The gate, all steps exit `0` on a clean checkout:

```bash
gofmt -l .                  # must print nothing
go vet ./...
golangci-lint run ./...     # pinned v2.15.0, baseline .golangci.yml (§2.1)
go test -race ./...
```

Observed 2026-12-05 with go1.27.4 darwin/arm64 and golangci-lint 2.15.0:
a dirty file makes `gofmt -l` print its name (exit stays `0` either way, so
output-emptiness, not the exit code, is the bar); `golangci-lint fmt` exits
`1` on a diff; `go vet` reports `fmt.Printf format %d has arg "not an int"
of wrong type string`; `go test -race` runs `Example` output tests to green.

- **No separate build step.** `go vet` type-checks and `go test` compiles
  every package, same argument the Rust gate makes for clippy+test.
- **No separate doctest step.** `Example` functions with `// Output:` run
  inside `go test` (probed above) — unlike Rust/Python, which need explicit
  `--doc` / `--doctest-modules` flags.
- **`-race` stays on the command line but guards only where cgo exists.**
  Probed: `CGO_ENABLED=0 go test -race -count=1` exits `0` without engaging
  the detector and without warning. Review holds race-safety on cgo-less
  hosts; the flag is kept so cgo-capable hosts always check.
- **Scope:** repo root. Per-package scoping (`go test ./api/...`) is allowed
  during development; the release form is `./...`.

### 2.1 Required `.golangci.yml` baseline

The guideline requires this baseline in the Go project (sibling precedent:
Python's required `[tool.*]` tables). Linter set D3c plus the formatters:

```yaml
version: "2"
linters:
  enable: [errcheck, govet, ineffassign, staticcheck, unused, errorlint, err113]
formatters:
  enable: [gofmt, goimports]
```

Each member earns its place — defaults plus `errorlint` and `err113` as
linters, `gofmt` and `goimports` as formatters (all probed 2026-12-05, full
defect table §6):
`errcheck` catches unchecked `f.Close`/`os.Remove`; `err113` catches dynamic
`errors.New`/`fmt.Errorf("…%v…")`; `errorlint` catches `err == io.EOF`
(err113 is silent there, and errorlint is silent where err113 fires — each is
the other's backstop); `goimports` merges split import blocks that `gofmt`
passes; `govet`/`ineffassign`/`staticcheck`/`unused` are the stdlib-adjacent
hygiene floor. `golangci-lint run` also executes the formatters as checks
(`Active 9 linters: [err113 errcheck errorlint gofmt goimports govet
ineffassign staticcheck unused]`).

- **Pin:** `golangci-lint v2.15.0`, the latest release at spec time
  (`tag_name: "v2.15.0"`, published 2026-10-16; local binary reports the
  same). Re-prove at execute; upgrades are one-line deliberate bumps.
- **No weakening:** removing an entry, or a `default:` change that drops one,
  fails review. Additions are allowed.
- **Suppressions** name the linter with a reason:
  `//nolint:errcheck // reason: …`. Blanket `//nolint` fails review (sibling
  precedent: Python's `PGH` blanket-suppression rule).

## 3. Language floor and generics

Floor: `go.mod` says `go 1.27` (review-held; the toolchain enforces it on
use: `generic method requires go1.27 or later (-lang was set to go1.26;
check go.mod)`).
Go 1.27's language change (`/tmp/godesign/go1.27.txt:75-85`, fetched
2026-12-05; line numbers are extraction-dependent, the quote is pinned): "a
method declaration may declare its own type parameters … methods of
interfaces may not declare type parameters nor can interface methods be
implemented by generic methods."

Probed on go1.27.4:

```go
func (b Box) Map[T any](f func(int) T) T { … }   // ✔ compiles
type D interface{ Do[T any](v T) T }             // ✘ "interface method must have no type parameters"
var _ Stringer2 = G{}  // with func (g G) S[T any]() T
                                                 // ✘ "does not implement … (wrong type for method S)"
```

Guideline rules: methods may add type parameters independent of the
receiver's; interfaces never declare type parameters and are never satisfied
by generic methods (proposal #77273, `/tmp/godesign/issue-77273.json` body,
fetched 2026-12-05: "a generic concrete method does not match against an
interface method with the same name and signature because the interface
method syntactically cannot have matching type parameters"). This §3 is the
draft of `references/generics.md` — §4 lists it as a file, this section
states its content.
Prefer standard constraints (`any`, `cmp.Ordered`, `slices`/`maps`) over
hand-rolled ones. The `go.work`/`go.mod` `go` directives stay at `≥ 1.27`;
`go test` invokes the `stdversion` vet check by default, which "reports the
use of standard library symbols that are too new for the Go version in force
in the referring file" (`/tmp/godesign/go1.27.txt:110-113).

## 4. Rule files

Each file states its bar, what the gate enforces vs what review holds, and a
reviewer checklist. Each bullet names its primary source first — that order
is the intent's primaries-first rule applied per file.

- **`errors.md`** — return errors as values, never `panic` for control flow
  (2013 talk: "Avoid nesting by handling errors first",
  `/tmp/godesign/bestpractices.txt:39`); sentinel `ErrX` vars, wrap with
  `%w`, inspect with `errors.Is/As`. Gate: `errcheck` + `err113` +
  `errorlint` (§6).
- **`generics.md`** — the §3 rules as the file: method type parameters,
  the two interface bans with their observed compiler messages, standard
  constraints over hand-rolled ones.
- **`interfaces.md`** — few-method, single-purpose, consumer-owned; accept
  interfaces, return structs. Counterpart of Rust's static-dispatch and
  Python's protocols-and-composition, with Go's reason: implicit satisfaction
  keeps coupling low. (No method count is fixed: that number would need its
  own source.)
- **`naming.md`** — Google best-practices: do not repeat the package,
  receiver, or parameter names in the function name
  (`/tmp/godesign/go-best-practices.md:43-74`); avoid the `Get` prefix
  (`go-best-practices.md:142` in the same file); noun names for accessors,
  verb names for actions (`go-best-practices.md:133,150` in the same file).
  Test doubles live in a `…test` package — the guide's safe choice
  (`creditcardtest`, same file :232-270).
- **`testing.md`** — colocated `foo_test.go` for `foo.go`; table-driven tests
  are the expected shape (a map-of-cases + `t.Run` example ran green
  2026-12-05); `Example` + `// Output:` for public behaviour (runs in the
  gate, §2). Generated files exempt (§5).
- **`modules.md`** — one module per repo is the default (design decision,
  not a tool fact); package-per-concept layout; `vendor/` is untouched by
  `./...` (probed: `go list ./...` omits it, §6); `go.work` holds `use` dirs
  only, no code (`go help work`: "Work provides access to operations on
  workspaces").
- **`doc-discipline.md`** — every exported name carries a doc comment:
  doc comments "are the primary documentation for a given Go package or
  command" (`/tmp/godesign/effective_go.txt:174`), and "a helpful doc comment
  can often be more valuable than an extra long name" (same file :228).
  Name-first phrasing is review-held convention. Comments explain why, never
  leak internal process paths, plan identifiers, or workflow vocabulary
  (sibling precedent: Rust doc-comment-discipline).
- **`strict-quality.md`** — gate policy: zero-warning bar, what each flag
  enforces, suppression rules, reviewer checklist.
- **`google-style-guide.md`** — G-code index over the normative guide, whose
  principles rank Clarity, Simplicity, Concision, Maintainability,
  Consistency in that order (go-guide.md:29-35); entries point at the
  reference that applies each section, departures named as Python's does.

## 5. Detection and generated files

The hook fires on `.go`/`go.mod`/`go.work` under a `go.mod`/`go.work` project
(§1: marker ascends from the file's dir). Generated files still trigger the
hook but are exempt from the style and test rules — review-held, because the
manifest grammar cannot exclude them (§1). A file is generated when it
carries a `Code generated … DO NOT EDIT` marker or matches `*.pb.go`,
`mock_*.go`, `*_generated.go`, `zz_generated*`. Generated files need no
header: the marker or pattern is the header. A non-generated file that omits
tests anyway carries `// Exempt: <reason>. Tracked: <ref>.` (mirrors the Rust
deferral block); review rejects omissions without both. Hand-written files
must not match generated patterns or carry the marker to dodge the rules;
review rejects the dodge.

Edge cases settled (all probed 2026-12-05 unless noted): empty module (gate
passes vacuously — `? [no test files]`, exit `0`; review asks why it
exists); malformed `go.mod` (gate red: `go: errors parsing go.mod` +
`syntax error (unterminated block…)`); GOPATH/no-module mode (no marker in
any ancestor → `marker_active_in` returns false at the filesystem root,
`packs/core/hooks/lib/enforce.lua:201-218`, so GATE 2 notes no detect marker
and emits nothing — code reading, stated as mechanism not behaviour);
`GOOS`-tagged files (a `//go:build windows` file is ignored by `go vet` and
`go test` on linux, exit `0` — gate covers the host platform only,
cross-compile is not a gate step); `vendor/` (`go list ./...` omits it, so
every `./...` gate step skips it).

## 6. Verification (defect table)

Each row was probed 2026-12-05 on throwaway modules (deleted after; outputs
kept in this spec):

| Defect | Failing step | Observed output |
|---|---|---|
| `fmt.Errorf("cannot open: %v", err)` | `golangci-lint run` | `err113: do not define dynamic errors…` |
| `return errors.New("literal")` | `golangci-lint run` | `err113: do not define dynamic errors…` |
| `return err == io.EOF` | `golangci-lint run` | `errorlint: comparing with == will fail on wrapped errors…` |
| unchecked `defer f.Close()` / `os.Remove("y")` | `golangci-lint run` | `errcheck: Error return value … is not checked` (×2) |
| `fmt.Println(  "x" )` spacing | `gofmt -l` | prints `fmtbad.go` |
| unsorted imports `"os"` before `"fmt"` | `gofmt -l` + `golangci-lint fmt` | both flag |
| two single-line `import` blocks | `golangci-lint fmt` only | merges into one block (`gofmt` passes) |
| `fmt.Printf("%d", "not an int")` | `go vet` | `wrong type string` |
| `Example` expecting wrong output | `go test -race` | `want: … FAIL` |
| interface method with type params | `go build`/`vet` | `must have no type parameters` |
| generic method as interface impl | `go vet` | `does not implement … (wrong type for method S)` |
| `go 1.26` directive + generic method | `go build` | `requires go1.27 or later … ; check go.mod` |
| `CGO_ENABLED=0 go test -race` | `go test` | exit `0` without detector, no warning (review holds race-safety) |
| `go.mod` with unterminated block | `go build` | `errors parsing go.mod … syntax error (unterminated block…)` |
| package under `vendor/` | `go list ./...` | omitted (all `./...` steps skip it) |
| stale `.golangci.yml` baseline weakened | review | no gate step detects absence |

The last row mirrors the Python pack's known gap (its gate also cannot see a
missing baseline): review holds baseline presence.

## 7. Reviewer checklist

Reject the change if: any gate command fails or `gofmt` would print a file
(`golangci-lint fmt` would rewrite one); the `.golangci.yml` baseline is
absent or weakened; a suppression is blanket or reason-less; a new exported
name lacks a doc comment; logic lacks a colocated test and carries no
`// Exempt: <reason>. Tracked: <ref>.`; the `go` directive is below `1.27`;
an interface declares type parameters or relies on a generic method for
satisfaction; a generated-file pattern/marker is used to dodge rules; the CI
binary differs from the spec's pinned `v2.15.0` without a re-probe recorded.

## 8. Non-goals

No trial application on a Go module in this repo (Rust project; probes stand
in). No changes to `core`, the hook, or existing packs. No weaker tier or
advisory level. No `local-prefixes` grouping standard (the baseline's
`goimports` merges blocks without one; anything stricter is a project-local
decision outside this spec). No cross-`GOOS` gate builds. No new lint families
beyond §2.1 without recorded evidence of a conflict, mirroring the Python
baseline-change rule. Official-registry wiring (`OFFICIAL_PACKS`,
`Stream::PREFIX_*`, release stream, book pack counts) is a follow-up after
the pack lands — deliberately not in this spec.
