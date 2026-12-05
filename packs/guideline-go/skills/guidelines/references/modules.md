# Go — Modules

One module per repo by default. Layout follows the code's shape, not a template.

Primary source: the `go help work` model (workspaces hold `use` dirs, never code) and the
`./...` behavior probed 2026-12-05. The one-module default is a design decision, not a
tool fact.

## Rules

- **One module per repository.** A second `go.mod` needs a reason (independent versioning,
  a hard dependency boundary). Review rejects a second module without one.
- **Package-per-concept layout.** Packages split where responsibilities split; a package
  name says what lives inside it. No package named after the standard library, no
  catch-all `util` / `common` / `helpers` that collects unrelated code.
- **`vendor/` is untouched by `./...`.** Probed: `go list ./...` omits it, so every
  `./...` gate step skips it. Committing `vendor/` is a project-local decision; the gate
  neither requires nor forbids it.
- **`go.work` holds `use` dirs only, no code.** A workspace file points at modules; it
  never carries packages itself. Every `use` target is a module the repo owns or pins.
- **Generated-file patterns.** A file is generated when it carries a `Code generated …
  DO NOT EDIT` marker or matches `*.pb.go`, `mock_*.go`, `*_generated.go`, or
  `zz_generated*`. Generated files need no header: the marker or pattern is the header.
  Both this file and `doc-discipline.md` read the scope identically with spec §5.

## Gate-vs-review split

The gate skips `vendor/` by construction of `./...` and ignores `GOOS`-foreign files on
the host platform. Everything else on this page — module count, layout, workspace shape,
generated-file identification — is review-held.

## Reviewer checklist

- One module unless a reason names the second; packages named for concepts, none
  stdlib-shadowed, no `util` sink.
- `go.work` (if present) lists `use` dirs only.
- Generated files match the marker or the four patterns; hand-written files match neither
  (see `strict-quality.md` for the dodge rule).
