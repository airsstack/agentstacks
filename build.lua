-- Canonical gate (option C): the Definition of Done. `cargo make dod` mirrors
-- these targets as the non-blocking watcher.
-- lua task: gates (fingerprint, text, api-0, pin) plus the airsl check/test
-- lanes, all as Lua under airsl. Lanes share helpers and input lists; gates
-- stay explicit, one block each.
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
local gates_lua = b.sources("scripts/gates/**/*.lua")

-- Shared input lists: targets with identical input trees reuse one value.
local cargo_inputs = { cargo_files, member_manifests, rs_files, embedded_assets, "packs/registry.toml" }

-- Integration tests read extensions/ and packs/ at runtime, keep their own
-- fixture trees under crates/**/tests/fixtures, and read the gate definition
-- itself (Makefile.toml). One flat list: buildl splices one nested level.
local integration_inputs = {
  cargo_files,
  member_manifests,
  rs_files,
  embedded_assets,
  "packs/registry.toml",
  "Makefile.toml",
  -- packs.rs reads the gate-4 pattern from the shared Lua gate at runtime.
  "scripts/gates/text_gates.lua",
  extensions_all,
  packs_all,
  crates_fixtures,
  crates_corpus,
  crates_opencode,
  crates_musecode,
  claudevs_examples,
}

-- Packs and release Lua tests write fixtures to the system temp folder and
-- try real git through pcall(proc.run). TMPDIR is pinned to /tmp so the
-- granted folder is the same on every machine (the Makefile lane grants
-- $TMPDIR); sh only pins the variable, all logic stays in Lua.
local test_airsl = "airsl test --policy confined --allow-read . --allow-read /tmp --allow-write /tmp --allow-exec git"

-- Lane helpers: each row declares the same label, inputs, run and env as the
-- block it replaces, in table order. Adding a lane means adding a row.
local function check_lane(name, inputs, dir)
  b.test(name, {
    inputs = inputs,
    run = { "airsl", "check", dir },
    env = cargo_env,
  })
end

local function test_lane(name, inputs, dir, needs_tmp)
  local run
  if needs_tmp then
    run = { "sh", "-c", "TMPDIR=/tmp exec " .. test_airsl .. " " .. dir }
  else
    run = { "airsl", "test", dir }
  end
  b.test(name, { inputs = inputs, run = run, env = cargo_env })
end

b.test("fmt-check", {
  inputs = { cargo_files, member_manifests, rs_files },
  run = { "cargo", "fmt", "--all", "--", "--check" },
  env = cargo_env,
})

b.test("clippy", {
  inputs = cargo_inputs,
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

-- The airsl check lanes, one row each: compile every Lua file under the path.
-- Read-only. `lua-check-extensions` also takes the manifests: the check reads
-- the whole directory, code and manifests alike.
for _, lane in ipairs({
  { "lua-check-extensions", { ext_lua, ext_manifests }, "extensions" },
  { "lua-check-packs", { packs_lua }, "packs" },
  { "lua-check-conformance", { conformance_lua }, "crates/agentstacks/assets/conformance" },
  { "lua-check-release", { release_lua }, "scripts/release" },
  { "lua-check-opencode", { opencode_lua }, "crates/agentstacks-cli/tests/opencode-check/pack" },
  { "lua-check-musecode", { musecode_lua }, "crates/agentstacks-cli/tests/musecode-check/pack" },
  { "lua-check-gates", { gates_lua }, "scripts/gates" },
}) do
  check_lane(lane[1], lane[2], lane[3])
end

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

-- The airsl test lanes, one row each: run the Lua tests. The `true` rows are
-- the packs and release suites, which keep the Makefile's temp-folder grants.
for _, lane in ipairs({
  { "lua-test-extensions", { ext_lua, ext_manifests }, "extensions", false },
  { "lua-test-packs", { packs_all }, "packs", true },
  { "lua-test-conformance", { conformance_all }, "crates/agentstacks/assets/conformance", false },
  { "lua-test-release", { release_all }, "scripts/release", true },
}) do
  test_lane(lane[1], lane[2], lane[3], lane[4])
end

b.test("doc", {
  inputs = cargo_inputs,
  run = { "cargo", "doc", "--workspace", "--all-features", "--no-deps" },
  env = { HOME = "unkeyed", PATH = "unkeyed", RUSTDOCFLAGS = "key" },
})

-- Doctests run the same library code as the unit tests: one shared list.
b.test("test", {
  inputs = integration_inputs,
  run = { "cargo", "test", "--workspace", "--all-targets", "--all-features" },
  env = cargo_env,
})

b.test("test-doc", {
  inputs = integration_inputs,
  run = { "cargo", "test", "--workspace", "--all-features", "--doc" },
  env = cargo_env,
})

-- Release binaries: the shipped artifacts, built with the same profile dist
-- archives (`dist build` passes --profile dist). One tarball per triple from
-- dist-workspace.toml; cross triples need their std installed
-- (rustup target add <triple>). dist keeps plan, publish and attestations
-- until these prove byte-identical against its archives.
-- `packs/registry.toml` is embedded at compile time (shorthand.rs), like the
-- assets: leave it out and the sandbox compile fails on include_str!.
local release_inputs = { cargo_files, member_manifests, rs_files, embedded_assets, "packs/registry.toml" }

for _, triple in ipairs({
  "aarch64-apple-darwin",
  "aarch64-unknown-linux-gnu",
  "aarch64-unknown-linux-musl",
  "x86_64-apple-darwin",
  "x86_64-unknown-linux-gnu",
  "x86_64-unknown-linux-musl",
}) do
  b.target("release-" .. triple .. ".tar.gz", {
    inputs = release_inputs,
    run = {
      "sh", "-c",
      "cargo build --profile dist --target " .. triple .. " -p agentstacks-cli -p claudevs-cli --bins"
        .. " && tar -czf $out -C target/" .. triple .. "/dist agentstacks claudevs",
    },
    env = cargo_env,
  })
end
