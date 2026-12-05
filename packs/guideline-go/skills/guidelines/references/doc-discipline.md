# Go — Doc Discipline

Every exported name carries a doc comment. Comments explain why, never leak the process.

Primary source: Effective Go — doc comments "are the primary documentation for a given Go
package or command" — and its corollary: "a helpful doc comment can often be more valuable
than an extra long name". (Sibling precedent: Rust's doc-comment-discipline.)

## Rules

- **Every exported name has a doc comment**: package, type, function, method, constant,
  variable. `//` comments on unexported code explain the non-obvious; the obvious needs
  no comment restating the code.
- **Name-first phrasing is review-held convention**, not a tool rule: the comment opens
  with the name it documents (`// Parse reads …`). No gate step checks the first word;
  review does.
- **Comments explain why, not what.** The code says what happens; the comment carries the
  reason, the invariant, the caller-visible contract. A comment that paraphrases the next
  line fails review — delete it or say why.
- **No leakage.** No internal process paths, plan identifiers, workflow vocabulary, or AI
  / agent names in source or comments (sibling precedent: Rust doc-comment-discipline).
  The shipped tree reads as if the process that produced it never existed.
- **Generated files share the exemption scope** in `modules.md`: the marker or pattern is
  the header, and the wording matches spec §5 word-for-word in scope.

## Gate-vs-review split

Doc discipline is entirely review-held — `gofmt`, `go vet`, and the lint baseline parse
comments but never judge them. Review applies every rule on this page.

## Reviewer checklist

- New exported name → new doc comment; unexported comment explains why or is absent.
- Comments open with the documented name; no what-paraphrase; no process leakage.
