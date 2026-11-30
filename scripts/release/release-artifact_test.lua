-- Release-artifact preflight parity: ports the shell self-test refusal
-- inventory (`scripts/release-artifact.sh:59-188`, cases 1-6) to `preflight`
-- over live git fixture repos. Each case pins the byte-identical shell
-- refusal (or verdict) text and asserts the refusal fired before any side
-- effect — no tag minted, no write, no network. The confined run needs git
-- and a writable temp dir, like `release-gate_test.lua`:
--
--   airsl test --policy confined --allow-read / --allow-write "${TMPDIR:-/tmp}" --allow-exec git scripts/release
--
-- `AIRSL_BIN` stands in as `git` below: the confined grant list holds git
-- only, so the presence check runs against a binary the sandbox may query,
-- exactly like the shell self-test's `BINPATH` setup; the missing-binary
-- case still proves the refusal shape.

local release_artifact = require("release-artifact")
local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc

--- Runs git in `dir`; returns trimmed stdout, raising on any failure.
---@param dir string fixture repo
---@return string
local function git(dir, ...)
  local argv = { "git", "-C", dir }
  for _, value in ipairs({ ... }) do
    argv[#argv + 1] = value
  end
  local ok, result = pcall(proc.run, argv)
  assert(ok, "git failed to run in " .. dir)
  assert(result.status == 0, "git exit " .. tostring(result.status) .. " in " .. dir)
  return (result.stdout or ""):gsub("%s+$", "")
end

--- Whether `refs/tags/<tag>` resolves in `dir`.
---@param dir string fixture repo
---@param tag string tag name
---@return boolean
local function has_tag(dir, tag)
  local argv = { "git", "-C", dir, "rev-parse", "-q", "--verify", "refs/tags/" .. tag }
  local ok, result = pcall(proc.run, argv)
  return ok and result.status == 0
end

--- A fresh repo with user configured, like the shell `fixture_repo`.
---@return string
local function fixture_repo()
  local dir = fs.tempdir()
  git(dir, "init", "-q", "-b", "main")
  git(dir, "config", "user.email", "gate@test")
  git(dir, "config", "user.name", "gate")
  return dir
end

--- Stages everything and commits; returns the new HEAD sha.
---@param dir string fixture repo
---@param message string commit message
---@return string
local function fixture_commit(dir, message)
  git(dir, "add", "-A")
  git(dir, "-c", "user.email=gate@test", "-c", "user.name=gate", "commit", "-qm", message)
  return git(dir, "rev-parse", "HEAD")
end

--- Writes `content` to `rel` under `dir`, creating parent dirs.
---@param dir string fixture repo
---@param rel string repo-relative path
---@param content string file bytes
local function put(dir, rel, content)
  local full = path.join(dir, rel)
  fs.mkdir(path.dirname(full))
  fs.write(full, content)
end

local CORE_PACK_101 = '[pack]\nname = "core"\nversion = "1.0.1"\napi = 1\ndescription = "d"\n'
local CORE_LOG_101 = "# Changelog\n\n## 1.0.1\n\n- Fixed.\n"

--- A clean one-pack repo at core 1.0.1, like the shell self-test seed.
---@return string
local function seed_core_101()
  local dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK_101)
  put(dir, "packs/core/CHANGELOG.md", CORE_LOG_101)
  fixture_commit(dir, "seed")
  return dir
end

--- Preflight options with a present stand-in release binary.
---@param dry_run boolean
---@return table
local function opts(dry_run)
  return { dry_run = dry_run, airsl_bin = "git" }
end

local function manifest_changelog_tag_shapes()
  assert(release_artifact.manifest_for("core") == "packs/core/pack.toml")
  assert(release_artifact.manifest_for("guideline-rust") == "packs/guideline-rust/pack.toml")
  assert(release_artifact.manifest_for("claude") == "extensions/claude/extension.toml")
  assert(release_artifact.manifest_for("opencode") == "extensions/opencode/extension.toml")
  assert(release_artifact.manifest_for("nope") == nil)
  assert(release_artifact.changelog_for("core") == "packs/core/CHANGELOG.md")
  assert(release_artifact.changelog_for("claude") == "extensions/claude/CHANGELOG.md")
  assert(release_artifact.tag_for("core", "1.0.1") == "packs-core-v1.0.1")
  assert(release_artifact.tag_for("claude", "1.1.0") == "ext-claude-v1.1.0")
end

local function refuses_missing_airsl_bin()
  local dir = seed_core_101()
  local got = release_artifact.preflight(dir, "core", "1.0.1", { dry_run = true, airsl_bin = "no-such-airsl" })
  assert(got.ok == false, "missing airsl binary passed preflight")
  assert(
    got.message == "release-artifact: no-such-airsl not found on PATH (install it to run the release checks)",
    "airsl refusal mismatch: " .. tostring(got.message)
  )
  assert(not has_tag(dir, "packs-core-v1.0.1"), "refusal minted a tag")
end

--- The shell self-test refusal inventory (cases 1-4, 6): each refusal fires
-- before any side effect with the byte-identical shell text, and the clean
-- dry run verifies with the shell verdict.
local function artifact_preflight_parity()
  -- Case 1: dirty tree is refused before anything else.
  local dir = seed_core_101()
  put(dir, "untracked.txt", "x")
  local got = release_artifact.preflight(dir, "core", "1.0.1", opts(true))
  assert(got.ok == false, "dirty tree passed preflight")
  assert(
    got.message == "release-artifact: dirty tree (commit or stash first)",
    "dirty-tree refusal mismatch: " .. tostring(got.message)
  )
  assert(fs.exists(path.join(dir, "untracked.txt")), "refusal touched the tree")
  assert(not has_tag(dir, "packs-core-v1.0.1"), "refusal minted a tag")
  -- Case 2: version mismatch is refused (`agreement.check` detail).
  dir = seed_core_101()
  got = release_artifact.preflight(dir, "core", "9.9.9", opts(true))
  assert(got.ok == false, "version mismatch passed preflight")
  assert(
    got.message == "release-artifact: agreement: FAIL manifest declares 1.0.1, want 9.9.9",
    "version-mismatch refusal mismatch: " .. tostring(got.message)
  )
  assert(not has_tag(dir, "packs-core-v9.9.9"), "refusal minted a tag")
  -- Case 4 (shell numbering): existing tag is refused.
  dir = seed_core_101()
  git(dir, "tag", "-a", "packs-core-v1.0.1", "-m", "packs-core-v1.0.1")
  got = release_artifact.preflight(dir, "core", "1.0.1", opts(true))
  assert(got.ok == false, "existing tag passed preflight")
  assert(
    got.message == "release-artifact: packs-core-v1.0.1 already exists locally",
    "existing-tag refusal mismatch: " .. tostring(got.message)
  )
  -- Case 3 (shell numbering): missing changelog entry is refused.
  dir = seed_core_101()
  put(dir, "packs/core/pack.toml", CORE_PACK_101:gsub('"1.0.1"', '"1.0.2"', 1))
  fixture_commit(dir, "bump")
  got = release_artifact.preflight(dir, "core", "1.0.2", opts(true))
  assert(got.ok == false, "missing entry passed preflight")
  assert(
    got.message == "release-artifact: agreement: FAIL no '## 1.0.2' entry in changelog",
    "missing-entry refusal mismatch: " .. tostring(got.message)
  )
  assert(not has_tag(dir, "packs-core-v1.0.2"), "refusal minted a tag")
  -- Case 6: a clean dry run verifies and stops before any side effect.
  dir = seed_core_101()
  got = release_artifact.preflight(dir, "core", "1.0.1", opts(true))
  assert(got.ok == true, "clean dry run failed: " .. tostring(got.message))
  assert(
    got.message == "release-artifact: dry run: verified core 1.0.1",
    "dry-run verdict mismatch: " .. tostring(got.message)
  )
  assert(
    got.err[1] == "release-artifact: note: remote tag check skipped (dry run)",
    "dry-run note mismatch: " .. tostring(got.err[1])
  )
  assert(
    got.out[1] == "release-artifact: suggestion: none",
    "suggestion note mismatch: " .. tostring(got.out[1])
  )
  assert(git(dir, "status", "--porcelain") == "", "dry run dirtied the tree")
  assert(not has_tag(dir, "packs-core-v1.0.1"), "dry run minted a tag")
end

--- Dispatch/watch parity against stub `gh` harnesses: dispatch refuses when
--- the binary is missing, a failed dispatch stops before any watch, and a
--- successful dispatch resolves the run id and watches it. Unit-level: the
--- `gh` side is an injected Lua `run` harness (the confined gate grants only
--- `git`), except the refusal case, which resolves the real PATH and spawns
--- nothing. No network in any case.
local function artifact_self_test_parity()
  -- (a) dispatch refuses when gh is missing, before spawning anything.
  local got = release_artifact.dispatch("core", "1.0.1", { gh_bin = "no-such-gh-xyz" })
  assert(got.ok == false, "missing gh passed dispatch")
  assert(
    got.message == "release-artifact: gh not found on PATH (install it to trigger the workflow)",
    "gh refusal mismatch: " .. tostring(got.message)
  )
  -- (b) a failed dispatch stops before watching: exactly one spawn, the
  -- workflow dispatch itself; no `run list`, no `run watch`.
  local dir = seed_core_101()
  local calls = {}
  local function failing(argv)
    calls[#calls + 1] = table.concat(argv, " ")
    return { status = 1, stdout = "", stderr = "boom" }
  end
  got = release_artifact.release(dir, "core", "1.0.1", {
    dry_run = false,
    airsl_bin = "git",
    gh_bin = "gh-stub",
    run = failing,
  })
  assert(got.ok == false, "failed dispatch passed release")
  assert(
    got.message == "release-artifact: gh workflow run failed",
    "failed-dispatch refusal mismatch: " .. tostring(got.message)
  )
  assert(#calls == 1, "failed dispatch spawned " .. tostring(#calls) .. " commands, want exactly the dispatch")
  assert(calls[1]:find("workflow run", 1, true) ~= nil, "dispatch not logged: " .. tostring(calls[1]))
  assert(
    calls[1]:find("release-artifact.yml --ref main -f artifact=core -f version=1.0.1", 1, true) ~= nil,
    "dispatch argv mismatch: " .. tostring(calls[1])
  )
  assert(not has_tag(dir, "packs-core-v1.0.1"), "failed dispatch minted a tag")
  -- (c) a successful dispatch resolves the run id and watches it. The
  -- harness returns the same future-dated `runs` row the shell self-test
  -- stub feeds through `--jq`; the id comes back out of the JSON in Lua.
  dir = seed_core_101()
  calls = {}
  local started_at = "2026-01-01T00:00:00Z"
  local function faithful(argv)
    calls[#calls + 1] = table.concat(argv, " ")
    if argv[1] == "sleep" then
      return { status = 0, stdout = "", stderr = "" }
    end
    if argv[2] == "workflow" and argv[3] == "run" then
      return { status = 0, stdout = "", stderr = "" }
    end
    if argv[2] == "run" and argv[3] == "list" then
      return {
        status = 0,
        stdout = '[{"createdAt":"2999-01-01T00:00:00Z","databaseId":123,"headBranch":"main"}]',
        stderr = "",
      }
    end
    if argv[2] == "run" and argv[3] == "watch" then
      assert(argv[4] == "123", "watch got id " .. tostring(argv[4]))
      return { status = 0, stdout = "", stderr = "" }
    end
    error("unexpected gh call: " .. table.concat(argv, " "), 0)
  end
  got = release_artifact.release(dir, "core", "1.0.1", {
    dry_run = false,
    airsl_bin = "git",
    gh_bin = "gh-stub",
    run = faithful,
    started_at = started_at,
  })
  assert(got.ok == true, "watch path failed: " .. tostring(got.message))
  assert(got.message == "", "watch path message mismatch: " .. tostring(got.message))
  assert(
    got.out[#got.out] == "release-artifact: watching run 123",
    "watching-run note mismatch: " .. tostring(got.out[#got.out])
  )
  local want_jq = '[.[] | select(.headBranch == "main" and .createdAt >= "'
    .. started_at
    .. '")] | first | .databaseId // empty'
  local seen_jq = false
  local seen_watch = false
  local sleeps = 0
  for _, call in ipairs(calls) do
    if call:find(want_jq, 1, true) ~= nil then
      seen_jq = true
    end
    if call:find("run watch 123", 1, true) ~= nil then
      seen_watch = true
    end
    if call == "sleep 3" then
      sleeps = sleeps + 1
    end
  end
  assert(seen_jq, "--jq filter not passed verbatim; calls:\n" .. table.concat(calls, "\n"))
  assert(seen_watch, "run watch 123 not logged; calls:\n" .. table.concat(calls, "\n"))
  assert(sleeps == 1, "want exactly one sleep before the first hit, got " .. tostring(sleeps))
  assert(git(dir, "status", "--porcelain") == "", "watch path dirtied the tree")
  assert(not has_tag(dir, "packs-core-v1.0.1"), "watch path minted a tag")
end

return {
  manifest_changelog_tag_shapes = manifest_changelog_tag_shapes,
  refuses_missing_airsl_bin = refuses_missing_airsl_bin,
  artifact_preflight_parity = artifact_preflight_parity,
  artifact_self_test_parity = artifact_self_test_parity,
}
