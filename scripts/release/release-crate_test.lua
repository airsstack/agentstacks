-- Release-crate prepare parity: ports the shell `cmd_prepare` refusal
-- inventory (`scripts/release-crate.sh:129-175`) and the `prepare all`
-- happy path to `cmd_prepare` over live git fixture repos. Each case pins
-- the byte-identical shell refusal body (the text after the
-- `release-crate: ` prefix the shell `fail` helper prepends,
-- `release-crate.sh:29-32`) and asserts the refusal fired before any side
-- effect — no branch, no write, no gh/cargo call. The happy path proves
-- the file states: bumped manifests, synced workspace dep, dated
-- changelogs, release branch, and the `pr create` call. `crate_ship_parity`
-- ports the shell `cmd_ship` refusal inventory (`release-crate.sh:194-263`)
-- and `wait_release` (`:177-192`); the ship happy path and the split flow
-- prove the tag pushes, the CLI-tag workflow watch, the version-API index
-- check (never `/download`), and the PUBLISH=1 re-ship.
--
-- `gh`/`cargo`/`curl` never run as subprocesses: the confined gate grants
-- only `git`, so stub executables could not execute. Instead an injected
-- Lua `run` harness emulates them in-process (the same shape as
-- `release-artifact_test.lua`), while `git` calls delegate to the real
-- binary against a fixture repo with a local bare `origin`. Nothing leaves
-- the machine in any case. `PUBLISH` rides on `opts.publish`, not the
-- environment, because the confined policy grants no environment variable
-- at all — production (`main`) never passes it, so the environment rules
-- there. The confined run needs git and a writable temp dir:
--
--   airsl test --policy confined --allow-read / --allow-write "${TMPDIR:-/tmp}" --allow-exec git scripts/release

local release_crate = require("release-crate")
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

--- Whether `refs/heads/<branch>` resolves in `dir`.
---@param dir string fixture repo
---@param branch string branch name
---@return boolean
local function has_branch(dir, branch)
  local ok, result = pcall(proc.run, { "git", "-C", dir, "rev-parse", "-q", "--verify", "refs/heads/" .. branch })
  return ok and result.status == 0
end

--- A fresh repo with user configured, like the shell fixture setup.
---@return string
local function fixture_repo()
  local dir = fs.tempdir()
  git(dir, "init", "-q", "-b", "main")
  git(dir, "config", "user.email", "crate@test")
  git(dir, "config", "user.name", "crate")
  return dir
end

--- Stages everything and commits.
---@param dir string fixture repo
---@param message string commit message
local function fixture_commit(dir, message)
  git(dir, "add", "-A")
  git(dir, "-c", "user.email=crate@test", "-c", "user.name=crate", "commit", "-qm", message)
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

--- Reads `rel` under `dir`, raising on failure.
---@param dir string fixture repo
---@param rel string repo-relative path
---@return string
local function get(dir, rel)
  local ok, content = pcall(fs.read, path.join(dir, rel))
  assert(ok, "cannot read " .. rel)
  return content
end

local MANIFEST_120 = '[package]\nname = "%s"\nversion = "1.2.0"\n# first-only pin: this line must survive every bump byte-identical\nversion = "9.9.9"\n'
local CHANGELOG_UNRELEASED = "# Changelog\n\n## [Unreleased]\n\n### Added\n\n- Test entry.\n"
local ROOT_TOML_120 =
  '[workspace]\nmembers = ["crates/agentstacks", "crates/agentstacks-cli"]\n[workspace.dependencies]\nagentstacks = { path = "crates/agentstacks", version = "1.2.0" }\n'

--- A fixture workspace mirroring the shell self-test seed
--- (`release-crate.sh:306-321`): a bare `origin`, both crates at
--- `1.2.0` with a contentful `## [Unreleased]` section, main pushed.
---@return string
local function seed_all_120()
  local dir = fixture_repo()
  local upstream = fs.tempdir()
  local ok, result = pcall(proc.run, { "git", "init", "-q", "-b", "main", "--bare", upstream })
  assert(ok and result.status == 0, "bare upstream init failed")
  git(dir, "remote", "add", "origin", upstream)
  put(dir, "Cargo.toml", ROOT_TOML_120)
  for _, crate in ipairs({ "agentstacks", "agentstacks-cli" }) do
    put(dir, "crates/" .. crate .. "/Cargo.toml", MANIFEST_120:format(crate))
    put(dir, "crates/" .. crate .. "/CHANGELOG.md", CHANGELOG_UNRELEASED)
  end
  fixture_commit(dir, "seed")
  git(dir, "push", "-q", "origin", "main")
  return dir
end

--- An injected `run` harness: `git` calls go to the real binary (granted),
-- everything else is emulated in-process with a logged success. `sleep`
-- returns instantly (a real 20-attempt poll would burn a minute per empty
-- query). `gh run list` answers the CLI-tag poll with a canned id, like
-- the shell self-test stub, and empty for anything else (so the caller
-- keeps polling, exactly like production). `gh run watch` exits with
-- `harness.watch_status` (0 by default). `curl` mimics crates.io: any argv
-- holding `/download` answers 302, the version API answers 200 (shell
-- `:288-297`). `calls` holds every argv joined by spaces.
---@return {calls: string[], watch_status: integer, run: function}
local function make_harness()
  local harness = { calls = {}, watch_status = 0 }
  local function run(argv)
    harness.calls[#harness.calls + 1] = table.concat(argv, " ")
    if argv[1] == "git" then
      local ok, result = pcall(proc.run, argv)
      assert(ok, "harness git failed to run: " .. table.concat(argv, " "))
      return result
    end
    if argv[1] == "gh-stub" and argv[2] == "run" and argv[3] == "list" then
      if table.concat(argv, " "):find("agentstacks-cli-v", 1, true) ~= nil then
        return { status = 0, stdout = "123\n", stderr = "" }
      end
      return { status = 0, stdout = "", stderr = "" }
    end
    if argv[1] == "gh-stub" and argv[2] == "run" and argv[3] == "watch" then
      return { status = harness.watch_status, stdout = "", stderr = "" }
    end
    if argv[1] == "curl-stub" then
      for _, word in ipairs(argv) do
        if word:find("/download", 1, true) ~= nil then
          return { status = 0, stdout = "302", stderr = "" }
        end
      end
      return { status = 0, stdout = "200", stderr = "" }
    end
    return { status = 0, stdout = "", stderr = "" }
  end
  harness.run = run
  return harness
end

--- Default prepare options over one harness with stub binary names.
---@param harness table harness from `make_harness`
---@return table
local function prepare_opts(harness)
  return { gh_bin = "gh-stub", cargo_bin = "cargo-stub", run = harness.run }
end

--- Default ship options over one harness with stub binary names.
--- `publish` is `"1"` for the publish path, nil for the tag-only path
--- (the confined policy grants no environment, so `PUBLISH` cannot ride
--- the environment here; production never passes this key).
---@param harness table harness from `make_harness`
---@param publish string|nil "1" to publish
---@return table
local function ship_opts(harness, publish)
  return {
    gh_bin = "gh-stub",
    cargo_bin = "cargo-stub",
    curl_bin = "curl-stub",
    run = harness.run,
    publish = publish,
  }
end

--- Whether `refs/tags/<tag>` resolves in `dir`.
---@param dir string fixture repo
---@param tag string tag name
---@return boolean
local function has_tag(dir, tag)
  local ok, result = pcall(proc.run, { "git", "-C", dir, "rev-parse", "-q", "--verify", "refs/tags/" .. tag })
  return ok and result.status == 0
end

--- Whether `origin` holds `tag`: the `ls-remote --tags` output is non-empty.
---@param dir string fixture repo
---@param tag string tag name
---@return boolean
local function has_origin_tag(dir, tag)
  return git(dir, "ls-remote", "--tags", "origin", tag) ~= ""
end

--- Checks out main, fast-forwards the release branch, and pushes main —
--- the shell self-test seam between prepare and ship (`:340`).
---@param dir string fixture repo
---@param branch string release branch to merge
local function merge_release(dir, branch)
  git(dir, "checkout", "-q", "main")
  git(dir, "merge", "-q", "--ff-only", branch)
  git(dir, "push", "-q", "origin", "main")
end

--- Snapshots the five files `prepare` may rewrite.
---@param dir string fixture repo
---@return table<string, string>
local function snapshot(dir)
  local files = {
    "Cargo.toml",
    "crates/agentstacks/Cargo.toml",
    "crates/agentstacks/CHANGELOG.md",
    "crates/agentstacks-cli/Cargo.toml",
    "crates/agentstacks-cli/CHANGELOG.md",
  }
  local before = {}
  for _, rel in ipairs(files) do
    before[rel] = get(dir, rel)
  end
  return before
end

--- Asserts a refusal left no trace: files untouched, HEAD unmoved, no
--- release branch minted by the refusal, and no non-git (gh/cargo) call in
--- the harness log. `branch_exists` covers the pre-created-branch cases,
--- where the branch is fixture state rather than refusal fallout.
---@param dir string fixture repo
---@param before table<string, string> `snapshot` taken before the call
---@param harness table harness from `make_harness`
---@param branch string release branch the refusal must not mint
---@param branch_exists boolean true when the fixture pre-created `branch`
local function assert_no_side_effects(dir, before, harness, branch, branch_exists)
  for rel, content in pairs(before) do
    assert(get(dir, rel) == content, "refusal rewrote " .. rel)
  end
  if not branch_exists then
    assert(not has_branch(dir, branch), "refusal created " .. branch)
  end
  assert(git(dir, "rev-parse", "--abbrev-ref", "HEAD") == "main", "refusal moved HEAD")
  for _, call in ipairs(harness.calls) do
    assert(call:sub(1, 4) == "git ", "refusal reached a stub: " .. call)
  end
end

--- Joins the harness log for substring assertions.
---@param harness table harness from `make_harness`
---@return string
local function logged(harness)
  return table.concat(harness.calls, "\n")
end

--- The `cmd_prepare` refusal inventory (shell `:133-151`) plus the happy
--- path: every refusal pins the byte-identical shell body and proves it
--- fired before any side effect; the happy path proves the end states.
local function crate_prepare_parity()
  -- Case 1: semver refusal, before anything else observable.
  local dir = seed_all_120()
  local harness = make_harness()
  local before = snapshot(dir)
  local got = release_crate.cmd_prepare(dir, "all", "not.a.version", prepare_opts(harness))
  assert(got.ok == false, "semver refusal passed")
  assert(
    got.message == "release-crate: 'not.a.version' is not a version (expected MAJOR.MINOR.PATCH)",
    "semver refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-not.a.version")
  -- Empty version is refused the same way (spec §4).
  harness = make_harness()
  got = release_crate.cmd_prepare(dir, "all", "", prepare_opts(harness))
  assert(got.ok == false, "empty version passed")
  assert(
    got.message == "release-crate: '' is not a version (expected MAJOR.MINOR.PATCH)",
    "empty-version refusal mismatch: " .. tostring(got.message)
  )
  -- Case 2: dirty-tree refusal (untracked file, nothing committed).
  dir = seed_all_120()
  put(dir, "untracked.txt", "x")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(harness))
  assert(got.ok == false, "dirty tree passed")
  assert(
    got.message == "release-crate: dirty tree (commit or stash first)",
    "dirty-tree refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0")
  assert(fs.exists(path.join(dir, "untracked.txt")), "refusal touched the tree")
  -- Case 3a: local release branch already exists.
  dir = seed_all_120()
  git(dir, "branch", "release/all-1.3.0")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(harness))
  assert(got.ok == false, "existing local branch passed")
  assert(
    got.message == "release-crate: branch release/all-1.3.0 already exists locally (delete it or pick another version)",
    "local-branch refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0", true)
  -- Case 3b: release branch exists on origin only.
  dir = seed_all_120()
  git(dir, "push", "-q", "origin", "main:refs/heads/release/all-1.3.0")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(harness))
  assert(got.ok == false, "existing origin branch passed")
  assert(
    got.message == "release-crate: branch release/all-1.3.0 already exists on origin",
    "origin-branch refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0")
  -- Case 4: no contentful `## [Unreleased]` section in the lib changelog.
  dir = seed_all_120()
  put(dir, "crates/agentstacks/CHANGELOG.md", "# Changelog\n")
  fixture_commit(dir, "drop unreleased")
  git(dir, "push", "-q", "origin", "main")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(harness))
  assert(got.ok == false, "missing Unreleased passed")
  assert(
    got.message == "release-crate: agentstacks has no Unreleased changelog entries; add them under '## [Unreleased]' first",
    "unreleased refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0")
  -- Case 5a: not on main.
  dir = seed_all_120()
  git(dir, "checkout", "-qb", "other")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(harness))
  assert(got.ok == false, "off-main passed")
  assert(
    got.message == "release-crate: not on main (on other); release from a clean, up-to-date main",
    "off-main refusal mismatch: " .. tostring(got.message)
  )
  for rel, content in pairs(before) do
    assert(get(dir, rel) == content, "refusal rewrote " .. rel)
  end
  assert(not has_branch(dir, "release/all-1.3.0"), "refusal created the branch")
  git(dir, "checkout", "-q", "main")
  -- Case 5b: main ahead of origin/main.
  dir = seed_all_120()
  put(dir, "ahead.txt", "x")
  fixture_commit(dir, "unpushed")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(harness))
  assert(got.ok == false, "stale main passed")
  assert(
    got.message == "release-crate: main is not up to date with origin/main (pull or rebase first)",
    "stale-main refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0")
  -- Case 6: gh absent. No harness: the real resolver must report it
  -- missing, exactly like the shell `command -v` check.
  dir = seed_all_120()
  before = snapshot(dir)
  got = release_crate.cmd_prepare(dir, "all", "1.3.0", { gh_bin = "no-such-gh-xyz", cargo_bin = "cargo-stub" })
  assert(got.ok == false, "missing gh passed")
  assert(
    got.message == "release-crate: gh not found on PATH (install it to open the release PR)",
    "gh refusal mismatch: " .. tostring(got.message)
  )
  for rel, content in pairs(before) do
    assert(get(dir, rel) == content, "refusal rewrote " .. rel)
  end
  assert(not has_branch(dir, "release/all-1.3.0"), "refusal created the branch")
end

--- The happy path: `prepare all 1.3.0` ends on the release branch with
--- bumped manifests, a synced workspace dep, dated changelogs, and the
--- `pr create` call (shell `:129-175`, fixture `:327-339`).
local function crate_prepare_happy_path()
  local dir = seed_all_120()
  local harness = make_harness()
  local got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(harness))
  assert(got.ok == true, "happy path failed: " .. tostring(got and got.message))
  assert(got.message == "", "happy-path message mismatch: " .. tostring(got.message))
  assert(
    git(dir, "rev-parse", "--abbrev-ref", "HEAD") == "release/all-1.3.0",
    "happy path did not end on the release branch"
  )
  assert(
    git(dir, "log", "-1", "--format=%s") == "chore(repo): release 1.3.0",
    "happy-path subject mismatch"
  )
  for _, crate in ipairs({ "agentstacks", "agentstacks-cli" }) do
    local manifest = get(dir, "crates/" .. crate .. "/Cargo.toml")
    local seen = {}
    for line in (manifest .. "\n"):gmatch("([^\n]*)\n") do
      local version = line:match('^version *= *"([^"]*)"')
      if version ~= nil then
        seen[#seen + 1] = version
      end
    end
    assert(#seen == 2 and seen[1] == "1.3.0" and seen[2] == "9.9.9", "happy-path bump mismatch in " .. crate)
  end
  assert(
    get(dir, "Cargo.toml"):find('agentstacks = { path = "crates/agentstacks", version = "1.3.0" }', 1, true) ~= nil,
    "happy path did not sync the workspace dep"
  )
  local today = os.date("%F")
  for _, crate in ipairs({ "agentstacks", "agentstacks-cli" }) do
    local changelog = get(dir, "crates/" .. crate .. "/CHANGELOG.md")
    assert(
      changelog:find("## [1.3.0] - " .. today, 1, true) ~= nil,
      "happy path did not date " .. crate .. " today (" .. today .. ")"
    )
    assert(changelog:find("[Unreleased]", 1, true) == nil, "happy path left Unreleased in " .. crate)
    assert(changelog:find("- Test entry.", 1, true) ~= nil, "happy path dropped entries in " .. crate)
  end
  local log = logged(harness)
  assert(log:find("pr create", 1, true) ~= nil, "happy path opened no PR:\n" .. log)
  assert(
    log:find("--base main --head release/all-1.3.0", 1, true) ~= nil,
    "happy-path PR head mismatch:\n" .. log
  )
  assert(
    log:find("--title chore(repo): release 1.3.0", 1, true) ~= nil,
    "happy-path PR title mismatch:\n" .. log
  )
  assert(
    log:find("scripts/release/release-crate.lua ship", 1, true) ~= nil,
    "happy-path PR body mismatch:\n" .. log
  )
  assert(
    log:find("cargo-stub metadata --format-version=1", 1, true) ~= nil,
    "happy path refreshed no lockfile:\n" .. log
  )
  local ok, pushed = pcall(proc.run, { "git", "-C", dir, "ls-remote", "--heads", "origin", "release/all-1.3.0" })
  assert(ok and (pushed.stdout or "") ~= "", "happy path pushed no branch")
end

--- Unit pins: tag/crate mappings plus the unknown-target refusal, and the
--- pure version/changelog shapes (mirrors the shell `:322-325` probe).
local function tag_crate_shapes()
  assert(release_crate.tag_of("agentstacks", "1.2.0") == "agentstacks-v1.2.0")
  assert(release_crate.tag_of("agentstacks-cli", "1.2.0") == "agentstacks-cli-v1.2.0")
  local tag, tag_err = release_crate.tag_of("nope", "1.2.0")
  assert(tag == nil, "tag_of accepted an unknown crate")
  assert(
    tag_err == "unknown target 'nope' (want: agentstacks, agentstacks-cli, all)",
    "tag unknown-target mismatch: " .. tostring(tag_err)
  )
  assert(release_crate.crate_of("agentstacks") == "crates/agentstacks")
  assert(release_crate.crate_of("agentstacks-cli") == "crates/agentstacks-cli")
  local crate_dir, crate_err = release_crate.crate_of("nope")
  assert(crate_dir == nil, "crate_of accepted an unknown target")
  assert(
    crate_err == "unknown target 'nope' (want: agentstacks, agentstacks-cli, all)",
    "crate unknown-target mismatch: " .. tostring(crate_err)
  )
  assert(release_crate.manifest_of("agentstacks") == "crates/agentstacks/Cargo.toml")
  assert(release_crate.manifest_of("agentstacks-cli") == "crates/agentstacks-cli/Cargo.toml")
  assert(release_crate.changelog_of("agentstacks-cli") == "crates/agentstacks-cli/CHANGELOG.md")
  local crates = release_crate.crates_for("all")
  assert(#crates == 2 and crates[1] == "agentstacks" and crates[2] == "agentstacks-cli", "crates_for all order")
  local solo = release_crate.crates_for("agentstacks-cli")
  assert(#solo == 1 and solo[1] == "agentstacks-cli", "crates_for singleton")
  local none, none_err = release_crate.crates_for("nope")
  assert(none == nil, "crates_for accepted an unknown target")
  assert(
    none_err == "unknown target 'nope' (want: agentstacks, agentstacks-cli, all)",
    "crates unknown-target mismatch: " .. tostring(none_err)
  )
  -- First `version =` line only: a workspace-inherited key never matches.
  assert(release_crate.manifest_version('[package]\nname = "x"\nversion.workspace = true\nversion = "1.2.0"\n') == "1.2.0")
  assert(release_crate.manifest_version('[package]\nname = "x"\n') == nil)
  -- A leading-space line never matches (shell `sed` anchors at column 0).
  assert(release_crate.manifest_version(' version = "9.9.9"\nversion = "1.2.0"\n') == "1.2.0")
  -- Unreleased needs real (non-blank) content before the next heading.
  assert(release_crate.has_unreleased_entry(CHANGELOG_UNRELEASED) == true)
  assert(release_crate.has_unreleased_entry("# Changelog\n") == false)
  assert(release_crate.has_unreleased_entry("# Changelog\n\n## [Unreleased]\n\n") == false)
  assert(release_crate.has_unreleased_entry("# Changelog\n\n## [Unreleased]\n\n## [1.0.0]\n\n- Old.\n") == false)
  assert(release_crate.has_unreleased_entry("# Changelog\n\n## [Unreleased]\n\n- New.\n\n## [1.0.0]\n\n- Old.\n") == true)
end

--- Seeds, prepares `all 1.3.0`, and merges the release branch to main —
-- the shell self-test seam (`release-crate.sh:327-340`) every ship case
-- stands on.
---@return string fixture repo with the merged release on main
local function ship_setup()
  local dir = seed_all_120()
  local pre = make_harness()
  local got = release_crate.cmd_prepare(dir, "all", "1.3.0", prepare_opts(pre))
  assert(got.ok == true, "setup prepare failed: " .. tostring(got and got.message))
  merge_release(dir, "release/all-1.3.0")
  return dir
end

--- The `cmd_ship` refusal inventory (shell `:194-263`) plus the re-ship
-- refusal: every refusal pins the byte-identical shell body and proves it
-- fired before any side effect — no tags, HEAD on main, files untouched,
-- and no non-git harness call (the verify probes are git).
local function crate_ship_parity()
  -- Case 1: the manifest version is not a version.
  local dir = seed_all_120()
  put(dir, "crates/agentstacks/Cargo.toml", MANIFEST_120:format("agentstacks"):gsub('"1.2.0"', '"nope"', 1))
  fixture_commit(dir, "corrupt version")
  git(dir, "push", "-q", "origin", "main")
  local harness = make_harness()
  local before = snapshot(dir)
  local got = release_crate.cmd_ship(dir, "all", ship_opts(harness, nil))
  assert(got.ok == false, "bad manifest version passed")
  assert(
    got.message == "release-crate: crates/agentstacks/Cargo.toml version 'nope' is not a version (release via 'prepare' first)",
    "manifest-version refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0")
  -- Case 2: Unreleased entries are still present.
  dir = seed_all_120()
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_ship(dir, "all", ship_opts(harness, nil))
  assert(got.ok == false, "Unreleased entries passed")
  assert(
    got.message == "release-crate: crates/agentstacks/CHANGELOG.md still has Unreleased entries (release via 'prepare' first)",
    "unreleased refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0")
  -- Case 3: no dated section for the manifest version.
  dir = seed_all_120()
  put(dir, "crates/agentstacks/CHANGELOG.md", "# Changelog\n")
  fixture_commit(dir, "drop unreleased")
  git(dir, "push", "-q", "origin", "main")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_ship(dir, "all", ship_opts(harness, nil))
  assert(got.ok == false, "missing dated section passed")
  assert(
    got.message == "release-crate: crates/agentstacks/CHANGELOG.md has no '## [1.2.0]' section (release via 'prepare' first)",
    "dated-section refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0")
  -- Case 4: the local tag points at another commit.
  dir = ship_setup()
  git(dir, "tag", "-a", "-m", "agentstacks 1.3.0", "agentstacks-v1.3.0", "HEAD~1")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_ship(dir, "all", ship_opts(harness, nil))
  assert(got.ok == false, "foreign tag passed")
  assert(
    got.message == "release-crate: local tag agentstacks-v1.3.0 points at another commit (not this release)",
    "foreign-tag refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0", true)
  git(dir, "tag", "-d", "agentstacks-v1.3.0")
  -- Case 5: the local tag never reached origin.
  dir = ship_setup()
  git(dir, "tag", "-a", "-m", "agentstacks 1.3.0", "agentstacks-v1.3.0")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_ship(dir, "all", ship_opts(harness, nil))
  assert(got.ok == false, "unpushed tag passed")
  assert(
    got.message == "release-crate: tag agentstacks-v1.3.0 exists locally but not on origin at this commit",
    "local-only refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0", true)
  git(dir, "tag", "-d", "agentstacks-v1.3.0")
  -- Case 6: the tag already exists on origin.
  dir = ship_setup()
  git(dir, "tag", "-a", "-m", "agentstacks 1.3.0", "agentstacks-v1.3.0")
  git(dir, "push", "-q", "origin", "agentstacks-v1.3.0")
  git(dir, "tag", "-d", "agentstacks-v1.3.0")
  harness = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_ship(dir, "all", ship_opts(harness, nil))
  assert(got.ok == false, "origin tag passed")
  assert(
    got.message == "release-crate: tag agentstacks-v1.3.0 already exists on origin",
    "origin-tag refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, harness, "release/all-1.3.0", true)
  -- Case 7: every tag is pushed and PUBLISH is off — re-ship is refused.
  dir = ship_setup()
  harness = make_harness()
  got = release_crate.cmd_ship(dir, "all", ship_opts(harness, "1"))
  assert(got.ok == true, "setup ship failed: " .. tostring(got and got.message))
  local again = make_harness()
  before = snapshot(dir)
  got = release_crate.cmd_ship(dir, "all", ship_opts(again, nil))
  assert(got.ok == false, "re-ship without PUBLISH passed")
  assert(
    got.message == "release-crate: every tag is already pushed; re-run with PUBLISH=1 to publish to crates.io",
    "re-ship refusal mismatch: " .. tostring(got.message)
  )
  assert_no_side_effects(dir, before, again, "release/all-1.3.0", true)
end

--- The happy path: `PUBLISH=1 ship all` after the merged prepare mints
-- both tags locally and on origin, publishes each crate, checks the
-- version-API URL (never `/download`), and watches the CLI-tag workflow
-- (shell `:327-375`).
local function crate_ship_happy_path()
  local dir = ship_setup()
  local harness = make_harness()
  local got = release_crate.cmd_ship(dir, "all", ship_opts(harness, "1"))
  assert(got.ok == true, "ship failed: " .. tostring(got and got.message))
  assert(
    (got.message or ""):find("release-crate: watching run 123", 1, true) ~= nil,
    "ship message misses the watch line: " .. tostring(got.message)
  )
  for _, tag in ipairs({ "agentstacks-v1.3.0", "agentstacks-cli-v1.3.0" }) do
    assert(has_tag(dir, tag), "ship minted no local " .. tag)
    assert(has_origin_tag(dir, tag), "ship pushed no " .. tag .. " to origin")
  end
  local log = logged(harness)
  assert(
    log:find("cargo-stub publish -p agentstacks ", 1, true) ~= nil
      or log:find("cargo-stub publish -p agentstacks\n", 1, true) ~= nil,
    "ship published no lib:\n" .. log
  )
  assert(
    log:find("cargo-stub publish -p agentstacks-cli", 1, true) ~= nil,
    "ship published no cli:\n" .. log
  )
  assert(
    log:find("/crates/agentstacks/1.3.0", 1, true) ~= nil,
    "ship index check misses the version API:\n" .. log
  )
  assert(log:find("/download", 1, true) == nil, "ship index check uses /download:\n" .. log)
  assert(log:find("run watch", 1, true) ~= nil, "ship watched no workflow:\n" .. log)
  local sleeps = 0
  for _, call in ipairs(harness.calls) do
    if call == "sleep 3" then
      sleeps = sleeps + 1
    end
  end
  assert(sleeps >= 1, "ship polled nothing:\n" .. log)
end

--- The split flow: a second `PUBLISH=1 ship all` skips the mint and the
-- wait (the CLI tag pre-exists) and publishes again (shell `:367-375`).
local function crate_ship_split_flow()
  local dir = ship_setup()
  local first = make_harness()
  local got = release_crate.cmd_ship(dir, "all", ship_opts(first, "1"))
  assert(got.ok == true, "setup ship failed: " .. tostring(got and got.message))
  assert(logged(first):find("run watch", 1, true) ~= nil, "setup ship watched nothing")
  local second = make_harness()
  got = release_crate.cmd_ship(dir, "all", ship_opts(second, "1"))
  assert(got.ok == true, "split-flow ship failed: " .. tostring(got and got.message))
  local log = logged(second)
  assert(log:find("run watch", 1, true) == nil, "split flow waited again:\n" .. log)
  assert(
    log:find("cargo-stub publish -p agentstacks", 1, true) ~= nil,
    "split flow published nothing:\n" .. log
  )
  assert(
    log:find("sleep 3", 1, true) == nil,
    "split flow polled without pushing:\n" .. log
  )
end

return {
  crate_prepare_parity = crate_prepare_parity,
  crate_prepare_happy_path = crate_prepare_happy_path,
  crate_ship_parity = crate_ship_parity,
  crate_ship_happy_path = crate_ship_happy_path,
  crate_ship_split_flow = crate_ship_split_flow,
  tag_crate_shapes = tag_crate_shapes,
}
