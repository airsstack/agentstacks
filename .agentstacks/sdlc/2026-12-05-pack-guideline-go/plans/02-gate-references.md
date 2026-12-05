---
status: approved
created: 2026-12-05
depends-on: [01]
built-on: bf527da1ff3f
---

# Gate-Adjacent References Implementation Plan

**Goal:** Write the four references the gate enforces directly.
**Architecture:** One file per rule in `references/`; each names its primary source first, states its bar, the gate-vs-review split, and a reviewer checklist, with the spec's recorded probe output as evidence.
**Tech Stack:** Markdown; Go 1.27 toolchain and pinned golangci-lint for re-verification.

---

## Files that change

```
packs/guideline-go/skills/guidelines/references/strict-quality.md — create, gate policy + baseline
packs/guideline-go/skills/guidelines/references/errors.md         — create, error values and wrapping
packs/guideline-go/skills/guidelines/references/generics.md      — create, §3 method rules and bans
packs/guideline-go/skills/guidelines/references/testing.md       — create, colocated tests and Examples
```

## Order of work

### Task 1 — Write strict-quality with the lint baseline

**Files:** Create `references/strict-quality.md` — gate policy, the required `.golangci.yml` baseline (linter + formatter sets), pin `v2.15.0` with deliberate-bump policy, `//nolint` + reason rule.

**Change:** The policy behind the gate: what each step enforces, why `gofmt` needs no config while `golangci-lint` needs the baseline file, suppression shape — and the owner of every spec §5 edge behavior: empty module, malformed `go.mod`, GOPATH/no-marker silence, `GOOS` host-only coverage, `vendor` exclusion, marker-ascends/GATE-2 mechanism, dodge rejection — plus the §2 nuances: `-race` guards only where cgo exists, repo-root scope with per-package dev scoping.

**Proof:** written first, seen failing, then passing — `baseline flags each class` — the spec §6 defect rows re-run against the documented baseline produce the recorded outputs; `edge behaviors stated` — each §5 behavior appears in the file with its recorded probe output or code citation.
**Done when:** every §6 golangci row reproduces and the Definition of Done is green. Commit `feat(packs): add guideline-go strict-quality reference`.

### Task 2 — Write errors and generics

**Files:** Create `references/errors.md` — sentinel `ErrX`, `%w` wrapping, `errors.Is/As`, no panic control flow. Create `references/generics.md` — §3 content: method type parameters, the two interface bans with observed messages, standard constraints.

**Change:** The two rules with compiler-observed behavior: error style enforced by errcheck/err113/errorlint; generics bans enforced by the toolchain on `go 1.27`, including the `go.mod`/`go.work` `≥ 1.27` floor and the `stdversion` stdlib-honesty check, which generics.md owns.

**Proof:** written first, seen failing, then passing — `defect rows reproduce` — each §6 row for these files yields its recorded message on go1.27.4.
**Done when:** all errors/generics §6 rows reproduce and the Definition of Done is green. Commit `feat(packs): add guideline-go errors and generics references`.

### Task 3 — Write testing mandate

**Files:** Create `references/testing.md` — colocated `foo_test.go`, table-driven shape (checked example ran green), `Example` + `// Output:`, generated-file exemption pointer, `// Exempt` deferral form.

**Change:** Where tests live and what they cover; Examples run inside the gate so no separate step exists.

**Proof:** written first, seen failing, then passing — `example runs in gate` — a sample `Example` with wrong output fails `go test -race`, fixed output passes.
**Done when:** the Example pass/fail pair demonstrates the gate coverage and the Definition of Done is green. Commit `feat(packs): add guideline-go testing reference`.

---

## Risks

- Re-verification must run the pinned `v2.15.0`, not whatever is newest — re-resolve only to confirm the pin, per spec §2.1.
- `errorlint`/`err113` overlap: document the observed backstop relation (§6), don't promise both fire on one line.

## Proof

- Every spec §6 row touching these four files re-verified on go1.27.4 + pinned binary.
- If `/tmp/godesign/` does not survive to execute time, the spec's pinned quotes are authoritative; re-fetch from the cited URLs only to resolve a mismatch.
- No file outside `packs/guideline-go/` touched.
