# Go — Generics

Methods may declare their own type parameters. Interfaces never do, and are never satisfied
by a generic method.

Primary source: the Go 1.27 release notes — "a method declaration may declare its own type
parameters … methods of interfaces may not declare type parameters nor can interface methods
be implemented by generic methods" — and proposal #77273: "a generic concrete method does not
match against an interface method with the same name and signature because the interface
method syntactically cannot have matching type parameters". Every ban below carries its
observed compiler message (probed 2026-12-05 on go1.27.4).

## Floor

The `go.mod` / `go.work` `go` directive stays at `≥ 1.27` (review-held; the toolchain enforces
it on use):

```text
generic method requires go1.27 or later (-lang was set to go1.26; check go.mod)
```

`go test` invokes the `stdversion` vet check by default, which "reports the use of standard
library symbols that are too new for the Go version in force in the referring file" — so a
symbol newer than the floor fails the gate even when the directive satisfies it. This file
owns the `stdversion` honesty check.

## Rules

- **Methods may add type parameters independent of the receiver's.** Probed — compiles:

  ```go
  func (b Box) Map[T any](f func(int) T) T { … }  // ✔
  ```

- **Interfaces never declare type parameters.** Probed — rejected:

  ```go
  type D interface{ Do[T any](v T) T }  // ✘ "interface method must have no type parameters"
  ```

- **Interfaces are never satisfied by a generic method.** Probed — rejected:

  ```go
  var _ Stringer2 = G{}  // with func (g G) S[T any]() T
                         // ✘ "does not implement … (wrong type for method S)"
  ```

- **Prefer standard constraints** (`any`, `cmp.Ordered`, `slices` / `maps`) over
  hand-rolled ones. A custom constraint needs a comment explaining what the standard set
  lacks; review rejects novelty without one.

## Gate-vs-review split

The toolchain enforces both bans and the floor the moment the code is built, vetted, or
tested — the gate runs all three. Review holds: the floor directive itself (`go 1.27`
or later in every `go.mod` / `go.work`), the standard-constraints preference, and whether
a generic method is the right tool rather than a plain function or an interface.

## Reviewer checklist

- Every `go` directive reads `1.27` or later.
- No interface method declares type parameters; no satisfaction relies on a generic method.
- Constraints come from the standard set unless a comment justifies the custom one.
