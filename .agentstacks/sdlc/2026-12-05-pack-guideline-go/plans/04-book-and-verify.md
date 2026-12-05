---
status: approved
created: 2026-12-05
depends-on: [01]
built-on: bf527da1ff3f
---

# Book Wiring and Release Check Implementation Plan

**Goal:** List the pack in the book and verify the whole tree.
**Architecture:** One include-chapter plus two one-line index edits, mirroring the sibling chapters; verification re-runs the spec's proof set over the finished pack.
**Tech Stack:** Markdown, mdBook; Go 1.27 toolchain and pinned golangci-lint for the final gate pass.

---

## Files that change

```
book/src/ch02-06-guideline-go.md — create, one-line README include
book/src/ch02-00-packs.md        — modify, add guideline-go table row
book/src/SUMMARY.md              — modify, add chapter line after guideline-python
```

## Order of work

### Task 1 — Wire the book chapter and indexes

**Files:** Create `book/src/ch02-06-guideline-go.md` — the `{{#include}}` line. Modify `book/src/ch02-00-packs.md` — guideline-go row. Modify `book/src/SUMMARY.md` — chapter line.

**Change:** The pack appears in the book exactly where the siblings appear, with no prose duplication.

**Proof:** written first, seen failing, then passing — `book builds with new chapter` — `cargo make book-build` exits `0` and the output contains the Go chapter.
**Done when:** the built book lists guideline-go beside its siblings and the Definition of Done is green. Commit `feat(repo): wire guideline-go into the book`.

### Task 2 — Final verification pass over the pack

**Files:** Test no pack file — runs the spec §6 defect table and the §7 reviewer checklist against the finished `packs/guideline-go/` tree.

**Change:** Confirms every reference exists, the SKILL.md index names exactly the files on disk, the gate block matches spec §2, and each defect row still produces its recorded output.

**Proof:** written first, seen failing, then passing — `pack audit` — a file-by-file walk: index entries resolve, gate commands byte-match spec §2, defect rows re-verified.
**Done when:** the walk reports zero gaps and the Definition of Done is green. Commit `feat(packs): verify guideline-go pack against spec`.

---

## Risks

- mdBook include paths are relative to the chapter file; copy the sibling line exactly.
- Registry wiring (`OFFICIAL_PACKS`, streams, "five packs" counts) is explicitly out of this chain — Task 1 must not touch shorthand.rs, tag tests, or the migration chapters.

## Proof

- `cargo make book-build` green with the new chapter rendered.
- `git status` shows only `packs/guideline-go/`, `book/src/ch02-06-guideline-go.md`, and the two one-line index edits.
- No Rust, Lua, or registry file touched.
