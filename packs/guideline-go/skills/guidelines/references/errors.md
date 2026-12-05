# Go — Errors

Return errors as values. Never use `panic` for control flow.

Primary source: the 2013 best-practices talk — "Avoid nesting by handling errors first".
The talk sets the shape (early return on error); this file sets the mechanics.

## Rules

- **Sentinel errors are package-level `ErrX` vars**, created once from a static string.
  Dynamic construction at an error site (`errors.New("literal")`,
  `fmt.Errorf("cannot open: %v", err)`) is forbidden — gate: `err113` (probed: both forms
  report `err113: do not define dynamic errors…`).
- **Wrap with `%w`**, never `%v`, when adding context to an error you return:
  `fmt.Errorf("cannot open %s: %w", name, err)`. `%v` flattens the chain and defeats
  inspection — gate: `err113`.
- **Inspect with `errors.Is` / `errors.As`**, never `==` / type assertion on the error
  itself. `==` fails on wrapped errors — gate: `errorlint` (probed: `return err == io.EOF`
  reports `errorlint: comparing with == will fail on wrapped errors…`).
- **Check every returned error.** Unchecked `defer f.Close()` and bare `os.Remove("y")`
  fail the gate: `errcheck` (probed: each reports `errcheck: Error return value … is not
  checked`). Handle the error or explicitly assign it to `_` with a comment saying why
  it is safe to drop — review judges the reason.
- **`panic` is for unrecoverable programmer errors only** (nil dereference that cannot
  happen, invariant violation). Any `panic` on a path reachable by input data fails review.
  No gate step detects it; review holds this rule.

## `errorlint` / `err113` are each other's backstop

Observed 2026-12-05: where `err113` fires (dynamic construction), `errorlint` is silent;
where `errorlint` fires (`==` comparison), `err113` is silent. Document both findings when
a line draws one of them — do not promise both fire on one line, and do not dismiss a
single-linter hit as a false positive because the other stayed quiet.

## Gate-vs-review split

The gate enforces construction, wrapping, comparison, and checked returns. Review holds:
whether the sentinel set covers the package's failure modes, whether `%w` context names
the operation, whether an ignored error's excuse is sound, and the no-`panic`-for-control-flow
rule.

## Reviewer checklist

- No dynamic error construction; every `fmt.Errorf` that wraps uses `%w`.
- No `==` / bare type assertion on errors; `errors.Is` / `errors.As` throughout.
- No unchecked error return without a reasoned `_` + comment.
- No `panic` reachable by input data.
