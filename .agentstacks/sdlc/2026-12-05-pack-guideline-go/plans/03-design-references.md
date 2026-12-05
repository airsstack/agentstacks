---
status: done
created: 2026-12-05
depends-on: [01]
built-on: bf527da1ff3f
---

# Design References Implementation Plan

**Goal:** Write the five review-held design references.
**Architecture:** One file per rule in `references/`; each names its primary source first, states what the gate sees versus what review holds, and closes with a reviewer checklist.
**Tech Stack:** Markdown; fetched Google guide sources for citation accuracy.

---

## Files that change

```
packs/guideline-go/skills/guidelines/references/interfaces.md          — create, small consumer-owned interfaces
packs/guideline-go/skills/guidelines/references/naming.md              — create, Google naming decisions
packs/guideline-go/skills/guidelines/references/modules.md            — create, layout and go.work
packs/guideline-go/skills/guidelines/references/doc-discipline.md     — create, exported-name docs
packs/guideline-go/skills/guidelines/references/google-style-guide.md — create, G-code index and departures
```

## Order of work

### Task 1 — Write interfaces and naming

**Files:** Create `references/interfaces.md` — few-method single-purpose consumer-owned interfaces, accept-interfaces-return-structs. Create `references/naming.md` — no repetition, no `Get`, noun/verb names, `…test` double packages with the guide's section pointers.

**Change:** The two design rules whose authority is the Google best-practices, cited by section.

**Proof:** written first, seen failing, then passing — `citations resolve` — every `go-best-practices.md` line pointer in the files opens the quoted sentence in the fetched artifact.
**Done when:** all pointers resolve and the Definition of Done is green. Commit `feat(packs): add guideline-go interfaces and naming references`.

### Task 2 — Write modules and doc discipline

**Files:** Create `references/modules.md` — one-module default, package layout, `vendor` exclusion, `go.work` use-dirs, generated-file patterns. Create `references/doc-discipline.md` — doc comment on every exported name, name-first as review-held convention, leakage rule.

**Change:** Layout and documentation rules with the generated-file exemption both files share.

**Proof:** written first, seen failing, then passing — `exemption is consistent` — the marker and the four patterns read identically in both files and in spec §5.
**Done when:** the exemption text matches spec §5 word-for-word in scope and the Definition of Done is green. Commit `feat(packs): add guideline-go modules and doc-discipline references`.

### Task 3 — Write the Google style guide index

**Files:** Create `references/google-style-guide.md` — G-code entries over the normative guide (principles order first), each pointing at the applying reference, departures named.

**Change:** The citable index mirroring Python's `google-style-guide.md`, with no uncited counts.

**Proof:** written first, seen failing, then passing — `every G-code resolves` — each entry's section pointer opens in `go-guide.md` or `go-best-practices.md`, the two sources the spec names.
**Done when:** no entry points at an unopened section and the Definition of Done is green. Commit `feat(packs): add guideline-go style-guide index`.

---

## Risks

- Inventing a method-count limit or a doc-name rule the sources don't state — spec §4 settled these as decision/convention; keep the wording.
- The `…test` package guidance is the guide's safe choice, not a mandate — keep the softened wording.

## Proof

- All section pointers resolve in the fetched guide artifacts.
- If `/tmp/godesign/` does not survive to execute time, the spec's pinned quotes are authoritative; re-fetch from the cited URLs only to resolve a mismatch.
- No file outside `packs/guideline-go/` touched.

---

## Review findings

- 2026-12-05: `core-reviewer` over the batch diff — PASS, no findings (report: `/tmp/goexec-03-reviewer.md`).

## Deviations

- 2026-12-05: Implemented inline without `sdlc-task-briefer`/`core-coder` spawns (bounded single-worktree run); review kept as one single-subagent spawn. No session tree minted.
- 2026-12-05: `/tmp/godesign/` survived; every cited line pointer re-opened in the fetched artifacts (naming §§, guide principles :29-35, Effective Go doc-comment lines, talk error-first line) before writing — no re-fetch needed.
