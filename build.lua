-- Sidecar (option A): mirrors of cargo-make dod steps. cargo-make stays canonical.
-- Pilot: fmt-check, clippy, lua-check-extensions. Full lua task (fingerprint,
-- text gates, pin gate) and doc/test/test-doc follow once the pilot is green.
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
