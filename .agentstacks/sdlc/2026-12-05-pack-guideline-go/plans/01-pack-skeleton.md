---
status: done
created: 2026-12-05
built-on: bf527da1ff3f
---

# Pack Skeleton and Gate Implementation Plan

**Goal:** Ship the `guideline-go` pack shell with its gate and rule index.
**Architecture:** New `packs/guideline-go/` tree mirroring the siblings; `SKILL.md` holds the gate command block and the 9-entry index, no rule policy.
**Tech Stack:** Markdown, JSON, TOML; Go 1.27 toolchain and pinned golangci-lint for verification only.

---

## Files that change

```
packs/guideline-go/pack.toml                          — create, name/api/description
packs/guideline-go/enforcement.json                   — create, §1 manifest
packs/guideline-go/README.md                          — create, pack intro + core-pack note
packs/guideline-go/CHANGELOG.md                       — create, 1.0.0 entry
packs/guideline-go/skills/guidelines/SKILL.md         — create, gate + index
```

## Order of work

### Task 1 — Create pack manifest and enforcement pointer

**Files:** Create `packs/guideline-go/pack.toml` — shape of `packs/guideline-rust/pack.toml:1-8`: top-level `render = ["enforcement.json"]`, `exclude = ["README.md"]`, then `[pack]` with name `guideline-go`, version `1.0.0`, api 1, description. Create `packs/guideline-go/enforcement.json` — shape of `packs/guideline-python/enforcement.json:1-7`: stack `go`, detect `go.mod`/`go.work`, match the three globs, skill `{{skill guidelines}}`, phase code+design.

**Change:** The pack identity and the hook trigger exactly as spec §1 states them.

**Proof:** written first, seen failing, then passing — `enforcement manifest parses` — `enforce.lua load_manifest` accepts the file and `matches_any` hits `a/b.go`, `go.mod`, `go.work`.
**Done when:** the Lua hook test invocation for the new manifest passes and the Definition of Done is green. Commit `feat(packs): add guideline-go skeleton and gate`.

### Task 2 — Write SKILL.md gate and index

**Files:** Create `packs/guideline-go/skills/guidelines/SKILL.md` — gate block (§2 commands) and 9-entry reference index pointing at `references/`.

**Change:** The single canonical gate: `gofmt -l`, `go vet`, pinned `golangci-lint run`, `go test -race`, plus the gate rules (output-emptiness bar, no build step, examples run inside `go test`).

**Proof:** written first, seen failing, then passing — `gate block matches spec` — every command in the file appears verbatim in spec §2 with the same flags.
**Done when:** the file diff against spec §2 shows no divergence and the Definition of Done is green. Commit `feat(packs): add guideline-go SKILL gate and index`.

### Task 3 — Write README and CHANGELOG

**Files:** Create `packs/guideline-go/README.md` — install line, core-pack note, docs pointer (sibling shape). Create `packs/guideline-go/CHANGELOG.md` — 1.0.0 entry.

**Change:** The book-includable intro and the release record the book chapter will include whole.

**Proof:** written first, seen failing, then passing — `readme shape matches siblings` — same sections as the Rust/Python READMEs (pack intro with render name, Install block, Documentation pointer, License line) with Go names substituted.
**Done when:** sibling-shape comparison passes and the Definition of Done is green. Commit `feat(packs): add guideline-go README and changelog`.

---

## Risks

- `enforcement.json` grammar has no negation; Task 1 must not invent an `exclude` key — the carve-out lives in rule text (§5).
- SKILL.md restating rule policy would duplicate the references; the index only names files.

## Proof

- New manifest loads through `load_manifest` and matches the three trigger paths.
- Gate block byte-matches spec §2.
- No Rust, Lua, or existing-pack file touched (`git status` shows only `packs/guideline-go/`).

---

## Review findings

- 2026-12-05: `core-reviewer` over the batch diff — PASS, no findings (report: `/tmp/goexec-01-reviewer.md`).

## Deviations

- 2026-12-05: Implemented inline without `sdlc-task-briefer`/`core-coder` spawns (bounded single-worktree run); review kept as one single-subagent spawn under the protocol's single-subagent exception. No session tree minted.
- 2026-12-05: Manifest probe ran after file creation (failing state by construction: `fs.read` of the absent manifest errors); `airsl test --policy trusted /tmp/goprobe/` → 5 passed, 0 failed (manifest parses + `a/b.go`, `go.mod`, `go.work` match, `a/b.py` rejected) using the real `globs.lua` and `airsstack.json`.
- 2026-12-05: Build contradicts the chain's no-registry-change scope: `cargo test -p agentstacks-cli --test packs every_official_pack_and_extension_is_at_version_one_or_later` now fails with `left: 9, right: 8` ("five packs and three extensions") because the new pack dir is enumerated. Not fixed here per plan 04's scope rule; clearing skill is the follow-up registry-wiring chain (count 8→9, "five packs"→"six", `shorthand.rs`, streams, release), recorded for the completion report.
