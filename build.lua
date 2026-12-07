-- Sidecar (option A): mirrors of cargo-make dod steps. cargo-make stays canonical.
-- lua task: gates (fingerprint, text, api-0, pin) plus the airsl check/test
-- lanes, all as Lua under airsl. Next: the CI parity job.
local b = buildl

local cargo_env = { HOME = "unkeyed", PATH = "unkeyed" }
-- The workspace manifest references members via `crates/*`: cargo metadata
-- reads every member manifest, so each one is an input. The sandbox holds
-- only what is declared; one missing manifest fails the action loudly.
local cargo_files = { "Cargo.toml", "Cargo.lock", "rust-toolchain.toml", "rustfmt.toml" }
local member_manifests = b.sources("crates/*/Cargo.toml")
local rs_files = b.sources("crates/**/*.rs")
-- `airsl check` reads the whole directory: code, manifests, and tests.
local ext_lua = b.sources("extensions/**/*.lua")
local ext_manifests = b.sources("extensions/**/extension.toml")
-- Files the Rust code embeds at compile time via include_str!/include_bytes!.
-- Clippy (and later test/doc) compiles that code, so the sandbox needs them.
local embedded_assets = b.sources("crates/agentstacks/assets/**/*")
-- Shared walks: one sources() call walks once, so targets with identical
-- input trees reuse the same value instead of walking the tree again.
local book_src = b.sources("book/src/**/*")
local packs_all = b.sources("packs/**/*")
local packs_lua = b.sources("packs/**/*.lua")
local extensions_all = b.sources("extensions/**/*")
local crates_all = b.sources("crates/**/*")
local crates_fixtures = b.sources("crates/**/tests/fixtures/**/*")
local crates_corpus = b.sources("crates/**/tests/corpus/**/*")
local crates_opencode = b.sources("crates/**/tests/opencode-check/**/*")
local crates_musecode = b.sources("crates/**/tests/musecode-check/**/*")
local claudevs_examples = b.sources("crates/claudevs/examples/**/*")
local conformance_all = b.sources("crates/agentstacks/assets/conformance/**/*")
local conformance_lua = b.sources("crates/agentstacks/assets/conformance/**/*.lua")
local release_all = b.sources("scripts/release/**/*")
local release_lua = b.sources("scripts/release/**/*.lua")
local opencode_lua = b.sources("crates/agentstacks-cli/tests/opencode-check/**/*.lua")
local musecode_lua = b.sources("crates/agentstacks-cli/tests/musecode-check/**/*.lua")

b.test("fmt-check", {
  inputs = { cargo_files, member_manifests, rs_files },
  run = { "cargo", "fmt", "--all", "--", "--check" },
  env = cargo_env,
})

b.test("clippy", {
  inputs = { cargo_files, member_manifests, rs_files, embedded_assets, "packs/registry.toml" },
  run = { "cargo", "clippy", "--workspace", "--all-targets", "--all-features", "--", "-D", "warnings" },
  env = cargo_env,
})

-- The first real build: the book site packed into one archive. buildl outputs
-- are files under out/, so a whole site tree becomes a single tarball.
b.target("book.tgz", {
  inputs = {
    "book/book.toml",
    "book/mermaid-init.js",
    "book/mermaid.min.js",
    book_src,
    -- Chapters include pack READMEs and the Lua runtime verbatim.
    b.sources("packs/*/README.md"),
    "crates/agentstacks/assets/runtime.lua",
  },
  run = { "sh", "-c", "mdbook build book && tar -czf $out -C book book" },
  env = cargo_env,
})

b.test("lua-check-extensions", {
  inputs = { ext_lua, ext_manifests },
  run = { "airsl", "check", "extensions" },
  env = cargo_env,
})

-- The fingerprint gate: packs/sdlc/scripts/fingerprint.sh must print exactly
-- what lib/fingerprint.lua computes. Same 8 literals as the `lua` task in
-- Makefile.toml. The gate itself is Lua under airsl; fixtures go in a fixed
-- sandbox-relative directory, removed with the action's directory.
b.test("fingerprint", {
  inputs = {
    "packs/sdlc/scripts/fingerprint.sh",
    "packs/sdlc/scripts/fingerprint_gate.lua",
  },
  run = {
    "airsl", "run", "--policy", "confined",
    "--allow-read", ".", "--allow-write", ".",
    "--allow-exec", "sh", "--allow-exec", "ln",
    "--allow-exec", "awk", "--allow-exec", "cut",
    "--allow-exec", "sha256sum", "--allow-exec", "shasum",
    "--allow-env", "PATH",
    "packs/sdlc/scripts/fingerprint_gate.lua",
    "packs/sdlc/scripts/fingerprint.sh", "fp-fixtures",
  },
  env = cargo_env,
})

-- The pack text gates: plain-text packs hold no plugin syntax, no
-- plugin-qualified names, and no bare or tool-specific names. A Lua scan of
-- packs/; same 4 verdicts as the `lua` task in Makefile.toml.
b.test("text-gates", {
  inputs = { "scripts/gates/text_gates.lua", packs_all },
  run = { "airsl", "run", "--policy", "confined", "--allow-read", ".", "--allow-exec", "grep", "scripts/gates/text_gates.lua" },
  env = cargo_env,
})

-- The api-0 gate: version-0 text stays only on the exact allowlist. A Lua
-- walk of the same roots git grep covers; the sandbox holds no repository,
-- so ignored build output never becomes an input.
b.test("api-0-gate", {
  inputs = {
    "scripts/gates/api_zero.lua",
    "README.md",
    "CLAUDE.md",
    "RELEASING.md",
    "book/book.toml",
    "book/mermaid-init.js",
    "book/mermaid.min.js",
    book_src,
    crates_all,
    extensions_all,
    packs_all,
  },
  run = { "airsl", "run", "--policy", "confined", "--allow-read", ".", "--allow-exec", "grep", "scripts/gates/api_zero.lua" },
  env = cargo_env,
})

-- The airsl pin gate: every workflow job that installs airsl names one
-- version and one hash. A Lua scan of the two workflow files.
b.test("pin-gate", {
  inputs = {
    "scripts/gates/pin.lua",
    ".github/workflows/ci.yml",
    ".github/workflows/release-artifact.yml",
  },
  run = { "airsl", "run", "--policy", "confined", "--allow-read", ".", "scripts/gates/pin.lua" },
  env = cargo_env,
})

-- The airsl check lanes: compile every Lua file under each path. Read-only.
b.test("lua-check-packs", {
  inputs = { packs_lua },
  run = { "airsl", "check", "packs" },
  env = cargo_env,
})

b.test("lua-check-conformance", {
  inputs = { conformance_lua },
  run = { "airsl", "check", "crates/agentstacks/assets/conformance" },
  env = cargo_env,
})

b.test("lua-check-release", {
  inputs = { release_lua },
  run = { "airsl", "check", "scripts/release" },
  env = cargo_env,
})

b.test("lua-check-opencode", {
  inputs = { opencode_lua },
  run = { "airsl", "check", "crates/agentstacks-cli/tests/opencode-check/pack" },
  env = cargo_env,
})

b.test("lua-check-musecode", {
  inputs = { musecode_lua },
  run = { "airsl", "check", "crates/agentstacks-cli/tests/musecode-check/pack" },
  env = cargo_env,
})

-- The airsl test lanes: run the Lua tests. Packs and release tests keep the
-- Makefile's grants, scoped to the sandbox: they write fixtures to the
-- system temp folder and try real git through pcall(proc.run). TMPDIR is
-- pinned to /tmp so the granted folder is the same on every machine (the
-- Makefile lane grants $TMPDIR); sh only pins the variable, all logic stays
-- in Lua.
local test_airsl = "airsl test --policy confined --allow-read . --allow-read /tmp --allow-write /tmp --allow-exec git"

b.test("lua-test-extensions", {
  inputs = { ext_lua, ext_manifests },
  run = { "airsl", "test", "extensions" },
  env = cargo_env,
})

b.test("lua-test-packs", {
  inputs = { packs_all },
  run = { "sh", "-c", "TMPDIR=/tmp exec " .. test_airsl .. " packs" },
  env = cargo_env,
})

b.test("lua-test-conformance", {
  inputs = { conformance_all },
  run = { "airsl", "test", "crates/agentstacks/assets/conformance" },
  env = cargo_env,
})

b.test("lua-test-release", {
  inputs = { release_all },
  run = { "sh", "-c", "TMPDIR=/tmp exec " .. test_airsl .. " scripts/release" },
  env = cargo_env,
})

b.test("doc", {
  inputs = { cargo_files, member_manifests, rs_files, embedded_assets, "packs/registry.toml" },
  run = { "cargo", "doc", "--workspace", "--all-features", "--no-deps" },
  env = { HOME = "unkeyed", PATH = "unkeyed", RUSTDOCFLAGS = "key" },
})

-- Integration tests read extensions/ and packs/ at runtime and keep their own
-- fixture trees under crates/**/tests/fixtures. All three are inputs
-- (one level deep: buildl splices one nested list, not two).

b.test("test", {
  inputs = {
    cargo_files,
    member_manifests,
    rs_files,
    embedded_assets,
    "packs/registry.toml",
    -- Tests read the gate definition itself (Makefile.toml) at runtime.
    "Makefile.toml",
    extensions_all,
    packs_all,
    crates_fixtures,
    crates_corpus,
    crates_opencode,
    crates_musecode,
    claudevs_examples,
  },
  run = { "cargo", "test", "--workspace", "--all-targets", "--all-features" },
  env = cargo_env,
})

-- Doctests run the same library code as the unit tests, so they get the same inputs.
b.test("test-doc", {
  inputs = {
    cargo_files,
    member_manifests,
    rs_files,
    embedded_assets,
    "packs/registry.toml",
    "Makefile.toml",
    extensions_all,
    packs_all,
    crates_fixtures,
    crates_corpus,
    crates_opencode,
    crates_musecode,
    claudevs_examples,
  },
  run = { "cargo", "test", "--workspace", "--all-features", "--doc" },
  env = cargo_env,
})
