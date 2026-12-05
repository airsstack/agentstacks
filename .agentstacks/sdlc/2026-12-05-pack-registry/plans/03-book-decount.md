---
status: done
created: 2026-12-05
built-on: 868f97a97326
---
# Count-Free Book Prose Implementation Plan
**Goal:** Book prose never pins a pack count again.
**Architecture:** prose fix only, no code.
**Tech Stack:** mdBook, `grep` verification.

## Files that change

| File | Responsibility |
|---|---|
| Modify `book/src/introduction.md`, `ch02-00-packs.md`, `ch06-03-opencode.md`, `ch06-07-musecode.md` | de-counted prose (spec §5) |

## Order of work

### Task 1 — De-count the six spots
**Files:** Modify `book/src/introduction.md`, `book/src/ch02-00-packs.md`, `book/src/ch06-03-opencode.md`, `book/src/ch06-07-musecode.md` — "six official packs" becomes "the official packs"; verify `book/src/ch04-00-cli.md:65` stays number-free; the `ch02-00` pack table keeps one row per pack.
**Change:** wording only, per spec §5's table; no sentence gains or loses pack names.
**Proof:** written first, seen failing, then passing — `grep -rn "six official\|five official\|six packs\|five packs" book/src/` — returns the six spots before, nothing after.
**Done when:** `cargo make book-build` exits 0 and the Definition of Done is green (book carries no Rust/Lua gate; the build is the bar). Commit `docs(repo): de-count official pack prose`.

## Risks
- A future pack still adds a `ch02-00` table row by hand; that is per-pack truth, not a count, and stays manual by design.
- What was not done: restructuring the packs chapter (out of scope).

## Proof
- `cargo make book-build` exit 0; the grep above empty; rendered chapter spot-checked.

## Deviations

- None.

## Review findings

- core-reviewer verdict 2026-12-05: pass, no blocking items. Four files de-counted; `ch02-00` keeps six rows; `ch04-00-cli.md:65` verified number-free.
