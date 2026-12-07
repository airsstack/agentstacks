-- Sidecar (option A): mirrors of cargo-make dod steps. cargo-make stays canonical.
-- lua gates (fingerprint, text, api-0, pin) run here as Lua under airsl; the
-- airsl check/test lanes still follow.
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
    b.sources("book/src/**/*"),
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
  inputs = { "scripts/gates/text_gates.lua", b.sources("packs/**/*") },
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
    b.sources("book/src/**/*"),
    b.sources("crates/**/*"),
    b.sources("extensions/**/*"),
    b.sources("packs/**/*"),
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
    b.sources("extensions/**/*"),
    b.sources("packs/**/*"),
    b.sources("crates/**/tests/fixtures/**/*"),
    b.sources("crates/**/tests/corpus/**/*"),
    b.sources("crates/**/tests/opencode-check/**/*"),
    b.sources("crates/**/tests/musecode-check/**/*"),
    b.sources("crates/claudevs/examples/**/*"),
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
    b.sources("extensions/**/*"),
    b.sources("packs/**/*"),
    b.sources("crates/**/tests/fixtures/**/*"),
    b.sources("crates/**/tests/corpus/**/*"),
    b.sources("crates/**/tests/opencode-check/**/*"),
    b.sources("crates/**/tests/musecode-check/**/*"),
    b.sources("crates/claudevs/examples/**/*"),
  },
  run = { "cargo", "test", "--workspace", "--all-features", "--doc" },
  env = cargo_env,
})
