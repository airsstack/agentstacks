# Go — Naming

Names carry the package, not repeat it.

Primary source: the Google best-practices guide, cited by section below. Every decision
here is the guide's; where the guide offers a safe choice rather than a mandate, the
wording stays soft.

## Rules

- **Do not repeat the package, receiver, or parameter names in the function name**
  (guide: "Avoid repetition"). `yamlconfig.Parse`, not `yamlconfig.ParseYAMLConfig`;
  a method on `Config` does not restate `Config`. Omit input/output types and pointer
  markers when there is no collision.
- **Avoid the `Get` prefix** (guide: getters). `c.JobName(key)`, not `c.GetJobName(key)`.
  `Get` adds no information: the call already reads as a retrieval.
- **Noun names for accessors, verb names for actions** (guide: naming). Something that
  answers reads as a thing (`size`, `name`); something that does reads as a deed
  (`WriteDetail`, `Parse`). A name that does both is two functions sharing a helper.
- **Test doubles live in a `…test` package** (guide: `creditcardtest`) — the guide's safe
  choice, not a mandate. Appending `test` to the package name keeps doubles importable
  without cycles and marks them unusable by construction outside tests.

## Gate-vs-review split

Naming is entirely review-held: no gate step reads a name. Review applies the four rules
against the guide sections above.

## Reviewer checklist

- No package, receiver, or parameter name repeated in the function name.
- No `Get` prefix; accessors are nouns, actions are verbs.
- Test doubles sit in a `…test` package (or a comment explains the exception).
