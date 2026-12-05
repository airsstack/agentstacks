# Go — Interfaces

Small, single-purpose, consumer-owned interfaces. Accept interfaces, return structs.

Primary source: the Google best-practices guide (implicit satisfaction keeps coupling low).
Counterparts: Rust's static-dispatch and Python's protocols-and-composition, with Go's
reason — satisfaction is implicit, so a small interface costs nothing to adopt and nothing
to shed.

## Rules

- **Few methods, one purpose.** An interface describes one capability (read, write, close,
  fetch). If the method set splits into independently useful halves, split the interface.
  No method count is fixed: that number would need its own source, and the guides state
  none — review judges size by purpose, not by number.
- **Owned by the consumer.** Declare the interface where it is used, shaped to what the
  consumer needs — not where it is implemented, shaped to what the provider offers.
  Providers stay concrete; they gain no knowledge of their callers.
- **Accept interfaces, return structs.** Parameters take the smallest interface that works;
  return values are concrete types, keeping construction and evolution on the provider side.
- **No generic methods on interfaces** — the toolchain rejects them (see `generics.md`).
  An interface that needs parameterization takes type parameters on the interface itself
  or stays concrete.

## Gate-vs-review split

Nothing here is gate-enforced: the compiler accepts a wide interface and a concrete
parameter alike. Review holds every rule on this page.

## Reviewer checklist

- Each interface has one purpose and the smallest method set that serves it.
- Each interface is declared by its consumer; providers return concrete types.
- No interface method declares type parameters.
