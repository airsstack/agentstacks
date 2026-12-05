# Go — Google Go Style Guide Index

Apply the [Google Go Style Guide](https://google.github.io/styleguide/go/) when writing or
reviewing Go, with Effective Go as the baseline beneath it. Spirit over letter: understand
the motivation before deviating. The guide's order of principles is normative — Clarity,
Simplicity, Concision, Maintainability, Consistency, in that order — and this index keeps it.

Each item is identified by the guide's section anchor (`G-<anchor>`). Use these codes verbatim
in commit messages and review comments when a change is motivated by a specific section.

Where a `→` points at another reference, that file is the authority and states or enforces
the rule; the line here exists so the code stays citable. An entry marked **Departure**
records where this guideline, or the gate, differs from the guide, with the words of the
reference that governs.

**Source.** Codes and titles are those of the guide as fetched on 2026-12-05
(`go-guide.md`, 495 lines). Only the sections a reference or the gate applies are listed;
for a section missing below no reference applies it. The naming decisions live in the
[best-practices](https://google.github.io/styleguide/go/best-practices) companion and the
2013 talk; the entries that rest on them say so.

## Principles

- **G-principles (Clarity first)** — Clarity, Simplicity, Concision, Maintainability,
  Consistency, ranked in that order. Every reviewer checklist in this pack answers to
  Clarity first: a change that is consistent but unclear is still wrong.
  → every reference (each states its own bar)

## Core guidelines

- **G-formatting** — All Go source files must conform to `gofmt` output, enforced by a
  presubmit check. The gate is that presubmit: `gofmt -l` must print nothing, and
  `golangci-lint run` executes the `gofmt`/`goimports` formatters as checks.
  → `references/strict-quality.md`
- **G-mixed-caps** — `MixedCaps`/`mixedCaps`, never snake case — even for constants
  (`MaxLength`, not `MAX_LENGTH`). The guide exempts generated protobuf API and the
  stdlib OS interface ("Human-written code is held to a higher standard").
  **Departure, narrower.** This guideline keeps the MixedCaps rule and the handwritten-code
  standard; the protobuf exemption is absorbed into the generated-file exemption both
  `references/modules.md` and `references/doc-discipline.md` share.
  → `references/naming.md` (casing), `references/modules.md` (generated scope)
- **G-line-length** — No fixed line length: "If a line feels too long, prefer refactoring
  instead of splitting it." Never split before an indentation change or to break a long
  string. Adopted whole: no gate step measures line length, and review asks for a shorter
  function, not a wrapped line. → `references/strict-quality.md` (what the gate does not
  measure), `references/naming.md` (short names over wrapped lines)
- **G-naming** — Names should not feel repetitive, take context into account, and not
  repeat clear concepts — pointing at the decisions companion. The applying rules (no
  repetition, no `Get`, noun/verb, `…test` doubles) live in `references/naming.md`, whose
  primary source is that companion. → `references/naming.md`
- **G-local-consistency** — Where the guide is silent, local style rules unless it worsens
  a deviation. Two invalid examples are settled here, not locally: line-length restrictions
  for code (rejected — see G-line-length) and assertion-based testing libraries (rejected —
  tests are plain `go test` with `t.Run`, see `references/testing.md`).
  → `references/testing.md`, `references/strict-quality.md`

## Applied companions

- **Best-practices naming (decisions#repetition, #getters)** — the "Avoid repetition"
  rules and the `Get` avoidance that `references/naming.md` applies section by section.
  → `references/naming.md`
- **Best-practices test doubles (`creditcardtest`)** — the safe-choice `…test` package
  that `references/naming.md` adopts with the guide's soft wording kept.
  → `references/naming.md`
- **2013 talk: handle errors first** — "Avoid nesting by handling errors first", the shape
  behind the sentinel/`%w`/`errors.Is` mechanics. → `references/errors.md`
- **Effective Go doc comments** — doc comments "are the primary documentation for a given
  Go package or command"; "a helpful doc comment can often be more valuable than an extra
  long name". → `references/doc-discipline.md`
