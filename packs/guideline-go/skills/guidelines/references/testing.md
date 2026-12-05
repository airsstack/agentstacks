# Go — Testing Mandate

Every logic-bearing file ships a colocated test. `Example` output tests carry public
behavior, and they run inside the gate — no separate doctest step exists.

Primary source: the 2013 best-practices talk (table-driven shape) and the `go test`
behavior probed 2026-12-05.

## Rules

- **Colocated `foo_test.go` for `foo.go`.** Tests live beside the code they cover, in the
  same directory — never in a separate test tree.
- **Table-driven tests are the expected shape.** A map (or slice) of named cases plus
  `t.Run` per case; a checked example ran green at spec time. One assertion per case,
  case names that read as specifications.
- **`Example` + `// Output:` for public behavior.** Examples are real tests: a wrong
  `// Output:` comment fails `go test -race` (probed: `want: … FAIL`). Keep the example
  output exact — it is documentation the gate executes.
- **Generated files are exempt** (marker or pattern — see `modules.md`), but they still
  trigger the hook; the exemption is review-held.
- **Deferral form.** A non-generated file that omits tests anyway carries
  `// Exempt: <reason>. Tracked: <ref>.` (mirrors the Rust deferral block). Review rejects
  omissions without both halves: a reason and a tracking reference.

## Gate-vs-review split

The gate compiles every test and runs them with `-race`; `Example` mismatches fail it.
Review holds: coverage of the failure modes (not just the happy path), case names that
specify, exact example output, the generated-file exemption, and the `// Exempt` deferral.

## Reviewer checklist

- New logic has a colocated test; table-driven where cases multiply.
- Public behavior has an `Example` with exact `// Output:`.
- No missing test without `// Exempt: <reason>. Tracked: <ref>.`.
- No generated marker or pattern used to dodge the mandate (see `strict-quality.md`).
