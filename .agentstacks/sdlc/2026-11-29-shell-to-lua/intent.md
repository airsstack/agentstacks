---
status: approved
created: 2026-11-29
---

# Intent: Port release shell wrappers to Lua under airsl

## Problem

The repo invariant is that Lua is the only scripting language, always run under
airsl — but `scripts/` is still shell. The 1.3.0 release already paid for that
exception with shell-specific portability pain (BSD vs GNU awk/curl flag
behavior). Every release runs these wrappers, so every release re-inherits that
class of bug. Issue airsstack/agentstacks#35 tracked the port but was deferred
by agreement; it is being picked up now.

## Affected systems

- `scripts/release-crate.sh` (prepare/ship for the binary crate release)
- `scripts/release-gate.sh` (manifest-discipline gate)
- `scripts/release-artifact.sh` (per-artifact preflight + workflow dispatch)
- `scripts/corpus-fetch.sh` (pinned third-party corpus fetcher; Rust test
  `crates/claudevs/tests/fetch.rs` pins its guard behavior and must keep
  passing)
- `scripts/release/` Lua helpers (`suggest.lua`, `agreement.lua`) — already Lua,
  reused by the port
- `Makefile.toml` (`lua`, `release-gate`, `release-crate` tasks)
- `RELEASING.md` runbook and `release-artifact.yml` workflow (callers of the
  current CLI surface)

## Desired outcome

The four wrappers rewritten in Lua and executed with airsl like the existing
helpers, keeping the exact same CLI surface (`prepare`/`ship`, `--dry-run`,
`--self-test`, corpus manifest/destination args) and the same refusal-first
behavior, so the runbook and the make tasks keep working unchanged. Each script
lands beside its shell version, proves parity, then replaces it (flag-day per
script).

## Constraints

- Same CLI surface and refusal-first behavior; irreversible steps stay gated
  (`PUBLISH=1`, solo tag pushes).
- Lua versions need fixture-based self-tests equivalent to today's
  `--self-test` before they replace anything.
- No change to tagging, publishing, or workflow behavior in this chain.

## Non-goals

- `packs/sdlc/scripts/fingerprint.sh` stays shell (fallback mirror of
  `lib/fingerprint.lua` for machines without airsl; porting it deletes its
  reason to exist).
- `packs/sdlc/scripts/status.sh` stays shell (it is the airsl launcher
  itself).
- Tagging, publishing, and workflow changes of any kind.
