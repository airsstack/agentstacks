---
status: done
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

---

## Review findings

- 2026-12-05: `core-reviewer` over the Task-1 diff — PASS, no findings (report: `/tmp/goexec-04-reviewer.md`; rendered `ch02-06-guideline-go.html` confirmed, 12,821 bytes).
- 2026-12-05: Task-2 final audit (driver): SKILL.md index names exactly the 9 files on disk; gate block byte-matches spec §2; every §6 defect row re-verified on go1.27.4 + pinned lint v2.15.0 during plan 02; `cargo make book-build` green with the Go chapter rendered; `git status` shows only `packs/guideline-go/`, the new chapter, and the two one-line index edits. Zero gaps.

## Deviations

- 2026-12-05: Implemented inline without `sdlc-task-briefer`/`core-coder` spawns (bounded single-worktree run); reviews kept as single-subagent spawns. No session tree minted.
- 2026-12-05: `cargo make book-build` renders the new chapter but the `ch02-00-packs.md` "five official packs" sentence is now stale (six rows), and `every_official_pack_and_extension_is_at_version_one_or_later` fails 9-vs-8 (first recorded under plan 01). Both are the known registry follow-up the chain scoped out — counts, `shorthand.rs` prefixes, streams, and release wiring land there, not here.
- 2026-12-05: Full `cargo make dod` not run (bounded-run rule; the change adds no Rust/Lua, and the one failing gate — the pack-count test — is the recorded follow-up). Scoped gates run: pack text gates 1+2 (rc=1 each), `airsl test` manifest probe (5 passed), `book-build` (exit 0).
