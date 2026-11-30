-- Release-gate tests: pure-logic ports of the shell self-test cases in
-- `scripts/release-gate.sh:148-288` (cases 1, 2, 3, 4, 5, vanity, missing)
-- plus the glob edge shapes from `release-gate.sh:13-18`, then
-- fixture-repo end-to-end cases driving `check_repo` over live `git`
-- fixture repos built like the shell `fixture_repo`/`fixture_commit`
-- helpers (`release-gate.sh:133-146`).
--
-- `check_range` takes injected inputs (changed paths plus per-artifact
-- data) so the verdict logic is covered without fixture repos; every
-- expected string is byte-identical to the shell `violation` argument
-- (`release-gate.sh:119,122,125` — the text after `release gate: `).
-- The end-to-end cases need git and a writable temp dir:
--
--   airsl test --policy confined --allow-read / --allow-write "${TMPDIR:-/tmp}" --allow-exec git scripts/release

local release_gate = require("release-gate")
local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc

--- One artifact's injected inputs for `check_range`.
---@param old_version string version at base ("" when absent)
---@param new_version string version at head ("" when absent)
---@param changelog_added integer count of `^+[^+]` lines in the CHANGELOG diff
---@param manifest_content string manifest text at head
---@param exclude_touched boolean manifest diff has a `^[+-].*exclude` line
local function artifact(old_version, new_version, changelog_added, manifest_content, exclude_touched)
  return {
    old_version = old_version,
    new_version = new_version,
    changelog_added = changelog_added,
    manifest_content = manifest_content,
    exclude_touched = exclude_touched,
  }
end

local sdlc_manifest = '[pack]\nname = "sdlc"\nversion = "1.0.0"\napi = 1\ndescription = "d"\n'
local core_manifest = '[pack]\nname = "core"\nversion = "1.0.0"\napi = 1\ndescription = "d"\n'

local function no_bump_names_artifacts()
  local changed = {
    "packs/sdlc/skills/plan/SKILL.md",
    "packs/sdlc/hooks/check.lua",
    "packs/core/skills/discuss/SKILL.md",
  }
  local artifacts = {
    ["packs/sdlc"] = artifact("1.0.0", "1.0.0", 0, sdlc_manifest, false),
    ["packs/core"] = artifact("1.0.1", "1.0.1", 0, core_manifest, false),
  }
  local got = release_gate.check_range(changed, artifacts)
  assert(#got == 2, "want 2 violations, got " .. #got)
  assert(
    got[1] == "packs/core changed without a version bump:skills/discuss/SKILL.md",
    "first violation mismatch: " .. tostring(got[1])
  )
  assert(
    got[2] == "packs/sdlc changed without a version bump:skills/plan/SKILL.md hooks/check.lua",
    "second violation mismatch: " .. tostring(got[2])
  )
end

local function clean_bump_passes()
  local changed = {
    "packs/core/pack.toml",
    "packs/core/skills/discuss/SKILL.md",
    "packs/core/CHANGELOG.md",
  }
  local manifest = 'exclude = ["README.md", "**/*_test.lua"]\n' .. core_manifest
  local artifacts = {
    ["packs/core"] = artifact("1.0.0", "1.0.1", 1, manifest, false),
  }
  local got = release_gate.check_range(changed, artifacts)
  assert(#got == 0, "want no violations, got: " .. table.concat(got, " | "))
end

local function paperwork_only_passes()
  local changed = { "packs/core/CHANGELOG.md" }
  local artifacts = {
    ["packs/core"] = artifact("1.0.0", "1.0.0", 1, core_manifest, false),
  }
  local got = release_gate.check_range(changed, artifacts)
  assert(#got == 0, "want no violations, got: " .. table.concat(got, " | "))
  -- A manifest-only touch with no bump is paperwork too.
  local got_manifest = release_gate.check_range({ "packs/core/pack.toml" }, {
    ["packs/core"] = artifact("1.0.0", "1.0.0", 0, core_manifest, false),
  })
  assert(#got_manifest == 0, "want no violations, got: " .. table.concat(got_manifest, " | "))
end

local function excluded_only_passes()
  local manifest = 'exclude = ["README.md", "**/*_test.lua"]\n' .. core_manifest
  local changed = { "packs/core/README.md", "packs/core/x_test.lua" }
  local artifacts = {
    ["packs/core"] = artifact("1.0.0", "1.0.0", 0, manifest, false),
  }
  local got = release_gate.check_range(changed, artifacts)
  assert(#got == 0, "want no violations, got: " .. table.concat(got, " | "))
end

local function exclude_edit_is_refused()
  local changed = { "packs/core/pack.toml" }
  local manifest = 'exclude = ["README.md", "**/*_test.lua"]\n' .. core_manifest
  local artifacts = {
    ["packs/core"] = artifact("1.0.0", "1.0.0", 0, manifest, true),
  }
  local got = release_gate.check_range(changed, artifacts)
  assert(#got == 1, "want 1 violation, got " .. #got)
  assert(
    got[1] == "packs/core changed without a version bump:packs/core/pack.toml#exclude",
    "exclude sentinel mismatch: " .. tostring(got[1])
  )
end

local function vanity_bump_is_refused()
  local changed = { "packs/core/pack.toml", "packs/core/CHANGELOG.md" }
  local artifacts = {
    ["packs/core"] = artifact("1.0.0", "1.0.1", 1, core_manifest, false),
  }
  local got = release_gate.check_range(changed, artifacts)
  assert(#got == 1, "want 1 violation, got " .. #got)
  assert(
    got[1] == "packs/core bumped to 1.0.1 with no shipped change",
    "vanity verdict mismatch: " .. tostring(got[1])
  )
end

local function missing_entry_is_refused()
  local changed = { "packs/core/pack.toml", "packs/core/skills/discuss/SKILL.md" }
  local artifacts = {
    ["packs/core"] = artifact("1.0.0", "1.0.1", 0, core_manifest, false),
  }
  local got = release_gate.check_range(changed, artifacts)
  assert(#got == 1, "want 1 violation, got " .. #got)
  assert(
    got[1] == "packs/core bumped to 1.0.1 with no CHANGELOG entry",
    "missing-entry verdict mismatch: " .. tostring(got[1])
  )
end

local function version_of_parses_first_match()
  assert(release_gate.version_of('[pack]\nversion = "1.2.3"\n') == "1.2.3")
  assert(release_gate.version_of('version="1.0"\n') == "1.0")
  assert(release_gate.version_of('version = "2.0"   \n') == "2.0")
  -- First matching line wins, like `sed ... | head -1`.
  assert(release_gate.version_of('version = "1.0"\nversion = "2.0"\n') == "1.0")
  -- Absent key yields the empty string, like an empty `git show | sed`.
  assert(release_gate.version_of('[pack]\nname = "x"\n') == "")
  assert(release_gate.version_of("") == "")
  -- The shell anchors `^version`: a leading-space line does not match.
  assert(release_gate.version_of('  version = "9.9"\n') == "")
end

local function excluded_glob_shapes()
  local manifest = 'exclude = ["README.md", "**/*_test.lua", "skills/*/SKILL.md"]\n' .. core_manifest
  -- Bare names match at the root only.
  assert(release_gate.excluded(manifest, "README.md") == true)
  assert(release_gate.excluded(manifest, "docs/README.md") == false)
  -- `**/` suffixes match at the root and nested.
  assert(release_gate.excluded(manifest, "x_test.lua") == true)
  assert(release_gate.excluded(manifest, "a/b_test.lua") == true)
  assert(release_gate.excluded(manifest, "x_test.md") == false)
  -- `*` crosses `/`, as in shell `case` patterns.
  assert(release_gate.excluded(manifest, "skills/plan/SKILL.md") == true)
  assert(release_gate.excluded(manifest, "skills/plan/deep/SKILL.md") == true)
  assert(release_gate.excluded(manifest, "other/plan/SKILL.md") == false)
  -- Empty globs are skipped: `exclude = [""]` excludes nothing.
  assert(release_gate.excluded('exclude = [""]\n' .. core_manifest, "anything.md") == false)
  assert(release_gate.excluded(core_manifest, "anything.md") == false)
  -- Shapes outside `*` are not classified as patterns: fail closed.
  assert(release_gate.excluded('exclude = ["READM?.md"]\n', "README.md") == false)
  assert(release_gate.excluded('exclude = ["*"]\n', "anything.md") == false)
end

-- End-to-end: the same ten fixture repos the shell self-test builds
-- (`release-gate.sh:148-289`), driven through `check_repo` over live git
-- state instead of injected tables.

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

--- A fresh two-commit-capable repo, like the shell `fixture_repo`.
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

--- Appends `extra` to the file at `rel` under `dir`.
---@param dir string fixture repo
---@param rel string repo-relative path
---@param extra string bytes to append
local function append(dir, rel, extra)
  local full = path.join(dir, rel)
  local ok, current = pcall(fs.read, full)
  fs.write(full, (ok and current or "") .. extra)
end

local CORE_PACK = '[pack]\nname = "core"\nversion = "1.0.0"\napi = 1\ndescription = "d"\n'
local SDLC_PACK = '[pack]\nname = "sdlc"\nversion = "1.0.0"\napi = 1\ndescription = "d"\n'

local function e2e_no_bump_names_both_artifacts()
  local dir = fixture_repo()
  put(dir, "packs/sdlc/pack.toml", SDLC_PACK)
  put(dir, "packs/sdlc/CHANGELOG.md", "# Changelog\n")
  put(dir, "packs/core/pack.toml", (SDLC_PACK:gsub('"sdlc"', '"core"'):gsub('"1.0.0"', '"1.0.1"', 1)))
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n\n## 1.0.1\n\n- x\n")
  put(dir, "packs/sdlc/skills/plan/SKILL.md", "body\n")
  put(dir, "packs/sdlc/hooks/check.lua", "check\n")
  put(dir, "packs/core/skills/discuss/SKILL.md", "body\n")
  local base = fixture_commit(dir, "base")
  append(dir, "packs/sdlc/skills/plan/SKILL.md", "changed\n")
  append(dir, "packs/sdlc/hooks/check.lua", "changed\n")
  append(dir, "packs/core/skills/discuss/SKILL.md", "changed\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 2, "want 2 violations, got: " .. table.concat(got, " | "))
  local names = table.concat(got, "\n")
  assert(names:find("packs/sdlc", 1, true) ~= nil, "sdlc unnamed: " .. names)
  assert(names:find("packs/core", 1, true) ~= nil, "core unnamed: " .. names)
end

local function e2e_clean_bump_passes()
  local dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK .. 'exclude = ["README.md", "**/*_test.lua"]\n')
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  put(dir, "packs/core/skills/discuss/SKILL.md", "body\n")
  local base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", CORE_PACK:gsub('"1.0.0"', '"1.0.1"', 1) .. 'exclude = ["README.md", "**/*_test.lua"]\n')
  append(dir, "packs/core/skills/discuss/SKILL.md", "body2\n")
  append(dir, "packs/core/CHANGELOG.md", "\n## 1.0.1\n\n- Fixed.\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 0, "want no violations, got: " .. table.concat(got, " | "))
end

local function e2e_paperwork_only_passes()
  local dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK)
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  local base = fixture_commit(dir, "base")
  append(dir, "packs/core/CHANGELOG.md", "notes\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 0, "want no violations, got: " .. table.concat(got, " | "))
end

local function e2e_excluded_only_passes()
  local dir = fixture_repo()
  put(dir, "packs/core/pack.toml", 'exclude = ["README.md", "**/*_test.lua"]\n' .. CORE_PACK)
  put(dir, "packs/core/README.md", "docs\n")
  put(dir, "packs/core/x_test.lua", "t\n")
  local base = fixture_commit(dir, "base")
  append(dir, "packs/core/README.md", "more docs\n")
  append(dir, "packs/core/x_test.lua", "t2\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 0, "want no violations, got: " .. table.concat(got, " | "))
end

local function e2e_exclude_edit_is_refused()
  local dir = fixture_repo()
  put(dir, "packs/core/pack.toml", 'exclude = ["README.md"]\n' .. CORE_PACK)
  local base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", 'exclude = ["README.md", "**/*_test.lua"]\n' .. CORE_PACK)
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 1, "want 1 violation, got: " .. table.concat(got, " | "))
  assert(
    got[1] == "packs/core changed without a version bump:packs/core/pack.toml#exclude",
    "exclude sentinel mismatch: " .. tostring(got[1])
  )
end

local function e2e_skill_change_is_refused()
  local dir = fixture_repo()
  put(dir, "packs/sdlc/pack.toml", SDLC_PACK)
  put(dir, "packs/sdlc/skills/plan/SKILL.md", "body\n")
  local base = fixture_commit(dir, "base")
  append(dir, "packs/sdlc/skills/plan/SKILL.md", "changed\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 1, "want 1 violation, got: " .. table.concat(got, " | "))
end

local function e2e_adapter_change_is_refused()
  local dir = fixture_repo()
  put(dir, "extensions/claude/extension.toml", '[extension]\nname = "claude"\nversion = "1.1.0"\napi = 1\ndescription = "d"\nentry = "adapter.lua"\n')
  put(dir, "extensions/claude/adapter.lua", "return {}\n")
  local base = fixture_commit(dir, "base")
  put(dir, "extensions/claude/adapter.lua", "return {1}\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 1, "want 1 violation, got: " .. table.concat(got, " | "))
end

local function e2e_hook_change_is_refused()
  local dir = fixture_repo()
  put(dir, "packs/sdlc/pack.toml", SDLC_PACK)
  put(dir, "packs/sdlc/hooks/check.lua", "check\n")
  local base = fixture_commit(dir, "base")
  append(dir, "packs/sdlc/hooks/check.lua", "changed\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 1, "want 1 violation, got: " .. table.concat(got, " | "))
end

local function e2e_vanity_bump_is_refused()
  local dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK)
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  local base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", CORE_PACK:gsub('"1.0.0"', '"1.0.1"', 1))
  append(dir, "packs/core/CHANGELOG.md", "\n## 1.0.1\n\n- Nothing.\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 1, "want 1 violation, got: " .. table.concat(got, " | "))
  assert(
    got[1] == "packs/core bumped to 1.0.1 with no shipped change",
    "vanity verdict mismatch: " .. tostring(got[1])
  )
end

local function e2e_missing_entry_is_refused()
  local dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK)
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  put(dir, "packs/core/skills/discuss/SKILL.md", "body\n")
  local base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", CORE_PACK:gsub('"1.0.0"', '"1.0.1"', 1))
  append(dir, "packs/core/skills/discuss/SKILL.md", "body2\n")
  local head = fixture_commit(dir, "head")
  local got = release_gate.check_repo(dir, base, head)
  assert(#got == 1, "want 1 violation, got: " .. table.concat(got, " | "))
  assert(
    got[1] == "packs/core bumped to 1.0.1 with no CHANGELOG entry",
    "missing-entry verdict mismatch: " .. tostring(got[1])
  )
end

local function e2e_self_test_passes_all()
  local passed, cases = release_gate.self_test()
  assert(passed == 10 and cases == 10, "want 10/10, got " .. tostring(passed) .. "/" .. tostring(cases))
end

return {
  no_bump_names_artifacts = no_bump_names_artifacts,
  clean_bump_passes = clean_bump_passes,
  paperwork_only_passes = paperwork_only_passes,
  excluded_only_passes = excluded_only_passes,
  exclude_edit_is_refused = exclude_edit_is_refused,
  vanity_bump_is_refused = vanity_bump_is_refused,
  missing_entry_is_refused = missing_entry_is_refused,
  version_of_parses_first_match = version_of_parses_first_match,
  excluded_glob_shapes = excluded_glob_shapes,
  e2e_no_bump_names_both_artifacts = e2e_no_bump_names_both_artifacts,
  e2e_clean_bump_passes = e2e_clean_bump_passes,
  e2e_paperwork_only_passes = e2e_paperwork_only_passes,
  e2e_excluded_only_passes = e2e_excluded_only_passes,
  e2e_exclude_edit_is_refused = e2e_exclude_edit_is_refused,
  e2e_skill_change_is_refused = e2e_skill_change_is_refused,
  e2e_adapter_change_is_refused = e2e_adapter_change_is_refused,
  e2e_hook_change_is_refused = e2e_hook_change_is_refused,
  e2e_vanity_bump_is_refused = e2e_vanity_bump_is_refused,
  e2e_missing_entry_is_refused = e2e_missing_entry_is_refused,
  e2e_self_test_passes_all = e2e_self_test_passes_all,
}
