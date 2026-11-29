---
status: approved
created: 2026-11-29
built-on: c4d6cd624a2e
---

# Spec: Port release shell wrappers to Lua under airsl

Ports the four release scripts to self-contained Lua modules run with
`airsl run --policy trusted`, keeping the exact CLI surface and refusal-first
behavior. Each script lands beside its shell version, proves parity through
equivalent fixture self-tests, then replaces it, in flag order
gate → artifact → crate → corpus. Direct `airsl run` invocation everywhere; no
`.sh` shims.

## 1. Layout

One self-contained module per script in `scripts/release/`, mirroring the
current one-file-per-script shape (`scripts/release-crate.sh:1-26`,
`scripts/release-gate.sh:1-21`, `scripts/release-artifact.sh:1-17`,
`scripts/corpus-fetch.sh:1-30`):

| Lua module | Replaces | Test file |
|---|---|---|
| `scripts/release/release-gate.lua` | `scripts/release-gate.sh` | `release-gate_test.lua` |
| `scripts/release/release-artifact.lua` | `scripts/release-artifact.sh` | `release-artifact_test.lua` |
| `scripts/release/release-crate.lua` | `scripts/release-crate.sh` | `release-crate_test.lua` |
| `scripts/release/corpus.lua` | `scripts/corpus-fetch.sh` | `corpus_test.lua` |

Each module holds its pure helpers, `main`, and self-test entry; each test
file covers it through sibling `require` (proven: `require("suggest")` in
`scripts/release/suggest_test.lua:4` resolves under `airsl test`). Existing
`scripts/release/suggest.lua` and `agreement.lua` are required as tables where
needed instead of being shelled out to (`scripts/release/suggest.lua:63`,
`agreement.lua:88` both `return` their table). At each flag-day the `.sh` file
is deleted and every caller moves in the same change. `crates/claudevs/tests/fetch.rs`
is retired when the corpus flag-day lands: its guard pins migrate to
`corpus_test.lua`, because the Rust harness drives the script binary directly
(`crates/claudevs/tests/fetch.rs:44-50`) and keeping it would make `airsl` a
cargo-test dependency of the dod gate.

## 2. Invocation and callers

Every caller switches from `sh scripts/<name>.sh` to
`airsl run --policy trusted scripts/release/<name>.lua` with unchanged
arguments. The user-typed surface (`prepare`/`ship`, `--dry-run`,
`--self-test`, artifact/version/manifest/destination operands) is unchanged;
only the interpreter prefix changes. Callers to move, per flag-day:

- `Makefile.toml` `lua` task: `airsl test scripts/release` gains the
  packs-style grants (`Makefile.toml:119` shows the pattern:
  `--policy confined --allow-read / --allow-write "${TMPDIR:-/tmp}" --allow-exec git`),
  because wrapper self-tests build fixture repos with git under temp dirs.
- `Makefile.toml` `release-gate` task (`:310-324`), `release-crate` task
  (`:326-334`), and the `corpus-fetch`/`corpus-check` lanes (`:504-535`).
- `.github/workflows/release-artifact.yml` (today `sh` gate call at `:85`,
  `airsl run` agreement/suggest calls at `:61`,`:101`) and the
  `release-readiness` CI job calling the same scripts.
- `RELEASING.md` runbook commands (`:45-46`,`:56-58`, ship/publish commands).

Leading-hyphen operands reach the script verbatim (probe 2026-11-29:
`airsl run --policy trusted /tmp/p3.lua --dry-run --self-test` printed
`arg[1]=--dry-run`, `arg[2]=--self-test`, exit 0). airsl is 0.1.5 / Lua 5.4
(`airsl --version` → `airsl 0.1.5`; `airsl doctor` → `lua: Lua 5.4`,
`root table: airsstack`; same session; behaviors re-verified on 0.3.1).

## 3. Shared mechanics

- **Processes.** `airsstack.proc.run({"prog","arg",...}[,opts])` returns
  `{status, stdout, stderr}` (probe 2026-11-29:
  `airsstack.proc.run({"echo","hi"})` → `type=table stderr= stdout=hi\
 status=0`; a `{prog=...,args=...}` table is rejected with
  `proc.run denied: the argv array is empty`). All git/gh/cargo/curl/jq
  driving goes through it; `airsstack.proc.which` guards the `command -v`
  checks (probe: `which("git")` → `/usr/bin/git`). No `io.popen`, no
  pipelines: the corpus accounting check reads the fetch log with
  `airsstack.fs.read` instead of relying on subshell-counter behavior.
- **Refusals.** Fail closed before any side effect, message on stderr,
  non-zero exit via `os.exit(n)` — proven under trusted (probe 2026-11-29:
  script writing `refusal text` to stderr then `os.exit(3)` exited `3` with
  the text preserved). Refusal **text stays byte-identical** to the shell
  versions (self-tests grep it, e.g. `release-artifact.sh:102-107` airsl
  pointer, `:111-116` changelog entry).
- **Environment.** Overrides read via `airsstack.env.get` with the same names
  and defaults as today, pinned per script (verified by grep 2026-11-29, no
  other `*_BIN`/`DRY_RUN`/`PUBLISH` sites in gate or corpus): crate honors
  `GH_BIN`/`CURL_BIN`/`CARGO_BIN` (`scripts/release-crate.sh:34-36`),
  `REGISTRY_API` (`:37`), and `PUBLISH` (`:243-246`), with `--dry-run` as a
  flag only (`:382`); artifact honors `AIRSL_BIN` (`scripts/release-artifact.sh:26`)
  and `DRY_RUN` (`:199`); gate and corpus honor no environment overrides.
- **Waiting.** `airsstack.time` has no sleep (probe: `time.sleep` is nil, same
  session); the 20-attempt `sleep 3` polls (`release-artifact.sh:256-261`,
  `release-crate.sh:180-192`) become `proc.run({"sleep","3"})` in the same
  attempt/budget shape.
- **Files.** Atomic rewrites (`bump_manifest`, `date_changelog`,
  the first-`version =`-line and `## [Unreleased]`-heading semantics of the
  awk/sed originals (`scripts/release-crate.sh:108-127`).

## 4. Per-script behavior and edge cases

Each Lua module reproduces its shell original's full refusal inventory and
happy paths; the existing `--self-test` case lists are the acceptance
checklists (gate: `scripts/release-gate.sh:148-288`, ten cases; artifact:
`scripts/release-artifact.sh:59-188`, nine cases; crate: the check sites in
`scripts/release-crate.sh:266-379`; corpus: the two guards pinned in
`crates/claudevs/tests/fetch.rs:1-30`). Notable mappings:

- **gate**: version compare across `BASE...HEAD`, `**/`-prefix glob matcher,
  paperwork/excluded/vanity-bump/missing-entry verdicts, exit `2` on usage,
  `release gate: range clean` on pass.
- **artifact**: dirty-tree/version/tag/airsl refusals first; agreement +
  suggestion via required tables; remote-tag check skipped with a warning when
  offline (`scripts/release-artifact.sh:239-247`); dispatch-then-watch with
  the `headBranch == "main"` run filter.
- **crate**: `prepare` (clean tree, up-to-date main, gh present, semver,
  branch/PR flow) and `ship` (merged-release re-verify, one-at-a-time tag
  pushes, release-workflow watch only for the CLI tag, `PUBLISH=1` split flow,
  version-API index check that never touches `/download` —
  `scripts/release-crate.sh:250-259`).
- **corpus**: `[manifest] [dest]` defaults, stale-marker cleanup, no directory
  created when nothing clones, malformed-record rejection before any removal,
  fetch-log accounting vs declared repo count; failures name the row, never
  repin silently (`scripts/corpus-fetch.sh` header; `Makefile.toml:504-528`).
  Two well-formed records sharing a slug keep shell behavior (second removes
  and re-clones; accounting still balances) — parity, no new error.

Bad/empty input settled: empty or whitespace version → version refusal; unknown
target/artifact → usage refusal naming the want-list; malformed manifest
record → corpus rejection before removal; unreadable manifest/changelog →
agreement FAIL naming the file. No retries beyond the specified polls; no
logging beyond the current stdout/stderr lines.

## 5. Testing

- `airsl test scripts/release` covers all six modules — `suggest`,
  `agreement`, and the four new wrappers — each with its `_test.lua` file
  (12 files total), under the grants in §2.
- Each `--self-test` covers every refusal plus the happy paths against
  fixture repos and stub executables on `PATH`, never touching the network
  except through stubs — the same bar as today.
- Parity per flag-day: the Lua self-test passes **and** the mapped shell
  self-test case list in §4 is fully covered. The `lua` Makefile task stays
  green throughout; `cargo test --workspace` must not regress when `fetch.rs`
  is retired (its coverage moves, not vanishes).
- `airsl check scripts/release` covers the new modules from the first commit.

## 6. Rollout

Flag order gate → artifact → crate → corpus (simplest and most-called first,
network-dependent last). Per flag-day, in one change: land the Lua module +
test beside the shell file, prove parity (§5), update that script's callers
(§2), delete the shell file. Corpus flag-day additionally retires `fetch.rs`.
No tagging, publishing, or workflow behavior changes in this chain
(intent Non-goals hold).

## 7. Non-goals

- `packs/sdlc/scripts/fingerprint.sh` stays shell: fallback mirror of
  `lib/fingerprint.lua` for machines without airsl; the `lua` task's
  fingerprint gate (`Makefile.toml:123-161`) keeps proving the pair agree.
- `packs/sdlc/scripts/status.sh` stays shell: it is the airsl launcher.
- Installer behavior unchanged: `install/install.sh:53-64` already ensures
  airsl; cargo-install users keep getting the plan refusal for a missing
  binary (`crates/agentstacks/src/types/op/airsl.rs:7`, `airsl_not_found`).
- No change to tag shapes, publish flow, or workflow definitions beyond the
  interpreter prefix.
