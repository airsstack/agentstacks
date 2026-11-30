-- Manifest-discipline gate: pure verdict logic plus the `--repo` and
-- `--self-test` entry, ported from `scripts/release-gate.sh`.
--
-- The verdict core (`version_of`, `excluded`, `check_range`) is pure logic
-- with no IO, so `release-gate_test.lua` covers it with injected inputs
-- (file contents and diff facts). `check_repo` gathers those same inputs
-- from live git state and reuses `check_range` unchanged; `self_test`
-- rebuilds the ten shell fixture repos and asserts each verdict; `main`
-- maps the CLI to exit codes (0 clean, 1 violation, 2 usage).
-- `require` callers get the table without running the entry (the
-- `suggest.lua:46-61` guard below).

local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc
local stdio = airsstack.stdio

local release_gate = {}

--- The first `version = "..."` value in shown manifest contents, or the
--- empty string when absent. Ports `version_of` (`release-gate.sh:31-33`):
--- the shell `sed -n 's/^version *= *"\(.*\)" *$/\1/p | head -1` anchors at
--- column zero, so a leading-space line never matches here either.
---@param content string manifest text shown at one revision
---@return string
function release_gate.version_of(content)
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    local version = line:match('^version *= *"(.*)" *$')
    if version ~= nil then
      return version
    end
  end
  return ""
end

--- Translates one shell `case` pattern to a Lua pattern. Only `*`
--- (any string, slashes included) is special — the one wildcard shape the
--- official manifests use (`release-gate.sh:13-18`). Every other byte is
--- literal, so a shape outside `*` (`?`, `[...]`, `|`) can never match:
--- the path counts as shipped, and the gate fails closed, never silent.
---@param pattern string shell `case` pattern
---@return string lua pattern anchored full-match
local function case_pattern(pattern)
  local out = { "^" }
  for index = 1, #pattern do
    local byte = pattern:sub(index, index)
    if byte == "*" then
      out[#out + 1] = ".*"
    else
      out[#out + 1] = (byte:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%1"))
    end
  end
  out[#out + 1] = "$"
  return table.concat(out)
end

--- Whether `text` matches the shell `case` pattern `pattern` in full.
---@param text string candidate path
---@param pattern string shell `case` pattern with `*` wildcards
---@return boolean
local function case_match(text, pattern)
  return text:match(case_pattern(pattern)) ~= nil
end

--- Splits the `exclude = [...]` value into raw globs. Ports the shell
--- pipeline (`release-gate.sh:64`): `sed` keeps the bracket contents of
--- every `exclude = [...]` line, `tr` splits on commas, and the second
--- `sed` strips one leading/trailing `"` plus surrounding spaces.
---@param manifest_content string manifest text at head
---@return string[] globs, empty entries dropped like `[ -z "$glob" ]`
local function parse_excludes(manifest_content)
  local globs = {}
  for line in (manifest_content .. "\n"):gmatch("([^\n]*)\n") do
    local inner = line:match("^exclude *= *%[(.*)%] *$")
    if inner ~= nil then
      for piece in (inner .. ","):gmatch("([^,]*),") do
        local glob = piece:gsub('^ *"', ""):gsub('" *$', "")
        if glob ~= "" then
          globs[#globs + 1] = glob
        end
      end
    end
  end
  return globs
end

--- Whether an artifact-relative path is an excluded non-shipped file.
--- Ports `excluded` (`release-gate.sh:41-67`): `**/`-prefixed globs match
--- the suffix at the root or under any directory (`case "$file" in
--- $suffix | */$suffix)`), globs containing `/` match as whole-path shell
--- `case` patterns, and bare names compare literally at the root only.
---@param manifest_content string manifest text at head
---@param rel string artifact-relative path
---@return boolean
function release_gate.excluded(manifest_content, rel)
  for _, glob in ipairs(parse_excludes(manifest_content)) do
    if glob:sub(1, 3) == "**/" then
      local suffix = glob:sub(4)
      if case_match(rel, suffix) or case_match(rel, "*/" .. suffix) then
        return true
      end
    elseif glob:find("/", 1, true) ~= nil then
      if case_match(rel, glob) then
        return true
      end
    else
      if rel == glob then
        return true
      end
    end
  end
  return false
end

--- The manifest path for an artifact dir. Ports the `case` in
--- `check_range` (`release-gate.sh:79-83`).
---@param artifact string `packs/<name>` or `extensions/<name>`
---@return string
local function manifest_path(artifact)
  if artifact:sub(1, #"packs/") == "packs/" then
    return artifact .. "/pack.toml"
  end
  return artifact .. "/extension.toml"
end

--- The artifact dir a changed path belongs to, if any. Ports the
--- `sed -n 's|^\(packs/[^/]*\)/.*|\1|p; ...'` enumeration
--- (`release-gate.sh:77`): top-level dir only, paths outside both trees
--- (or naming the tree root itself) belong nowhere.
---@param path string repo-relative changed path
---@return string|nil
local function artifact_of(path)
  return path:match("^(packs/[^/]+)/") or path:match("^(extensions/[^/]+)/")
end

--- Per-artifact injected inputs for `check_range`.
---@class ArtifactData
---@field old_version string version at base ("" when absent)
---@field new_version string version at head ("" when absent)
---@field changelog_added integer count of `^+[^+]` lines in the artifact CHANGELOG diff
---@field manifest_content string manifest text at head, for `exclude` globs
---@field exclude_touched boolean manifest diff has a `^[+-].*exclude` line

--- The gate verdict over one diff. Ports `check_range`
--- (`release-gate.sh:69-129`) as a pure function: the artifact set is the
--- sorted unique top-level `packs/<name>` / `extensions/<name>` dirs in
--- `changed` (shell `sort -u`); artifacts missing from `artifacts` are
--- skipped like a manifest absent at head (`release-gate.sh:84-86`); the
--- `pack.toml` / `extension.toml` / `CHANGELOG.md` paperwork never counts
--- as shipped; an `exclude` edit appends the `<manifest>#exclude`
--- sentinel (`release-gate.sh:114-117`); `bumped` is any version difference
--- (`release-gate.sh:89-93`), including empty-to-nonempty.
---
--- Returns the violation message bodies — the text after the
--- `release gate: ` prefix the shell `violation` helper prepends
--- (`release-gate.sh:27`) — byte-identical to the shell `$1`:
--- `<artifact> changed without a version bump:<shipped>` (no space after
--- the colon: `shipped` is leading-space-trimmed, `release-gate.sh:113`),
--- `<artifact> bumped to <new_version> with no shipped change`,
--- `<artifact> bumped to <new_version> with no CHANGELOG entry`.
---@param changed string[] repo-relative changed paths in diff order
---@param artifacts table<string, ArtifactData> per-artifact data by dir
---@return string[] violations, in artifact then rule order
function release_gate.check_range(changed, artifacts)
  local seen = {}
  local order = {}
  for _, path in ipairs(changed) do
    local artifact = artifact_of(path)
    if artifact ~= nil and not seen[artifact] then
      seen[artifact] = true
      order[#order + 1] = artifact
    end
  end
  table.sort(order)
  local violations = {}
  for _, artifact in ipairs(order) do
    local data = artifacts[artifact]
    if data ~= nil then
      local manifest = manifest_path(artifact)
      local old_version = data.old_version or ""
      local new_version = data.new_version or ""
      local bumped = old_version ~= new_version
      local changelog_added = data.changelog_added or 0
      local manifest_content = data.manifest_content or ""
      local shipped_list = {}
      local prefix = artifact .. "/"
      for _, path in ipairs(changed) do
        if path:sub(1, #prefix) == prefix then
          local rel = path:sub(#prefix + 1)
          if rel ~= "pack.toml" and rel ~= "extension.toml" and rel ~= "CHANGELOG.md" then
            if not release_gate.excluded(manifest_content, rel) then
              shipped_list[#shipped_list + 1] = rel
            end
          end
        end
      end
      local shipped = table.concat(shipped_list, " ")
      if data.exclude_touched then
        if shipped == "" then
          shipped = manifest .. "#exclude"
        else
          shipped = shipped .. " " .. manifest .. "#exclude"
        end
      end
      if shipped ~= "" and not bumped then
        violations[#violations + 1] = artifact .. " changed without a version bump:" .. shipped
      end
      if bumped and shipped == "" then
        violations[#violations + 1] = artifact .. " bumped to " .. new_version .. " with no shipped change"
      end
      if bumped and changelog_added == 0 then
        violations[#violations + 1] = artifact .. " bumped to " .. new_version .. " with no CHANGELOG entry"
      end
    end
  end
  return violations
end

--- Runs git in `repo`; returns trimmed stdout, or nil on any failure.
--- Ports the `git -C` calls of `check_range`/`version_of`
--- (`release-gate.sh:32,75`): argv elements, never a shell string.
---@param repo string working-tree directory
---@return string|nil
local function git(repo, ...)
  local argv = { "git", "-C", repo }
  for _, value in ipairs({ ... }) do
    argv[#argv + 1] = value
  end
  local ok, result = pcall(proc.run, argv)
  if not ok or result.status ~= 0 then
    return nil
  end
  return (result.stdout or ""):gsub("%s+$", "")
end

--- Whether `target` exists, answering false where the question itself is
--- refused — the grant may not cover `repo`.
---@param target string path to probe
---@return boolean
local function exists(target)
  local ok, found = pcall(fs.exists, target)
  return ok and found or false
end

--- The gate verdict over one live diff. Ports `check_range`
--- (`release-gate.sh:70-129`): gathers the `check_range` inputs from git
--- state in `repo` — the `git diff BASE...HEAD` changed paths, each
--- artifact's versions at both ends, the `^+[^+]` changelog count, the
--- working-tree manifest (which the shell `excluded` reads,
--- `release-gate.sh:102`), and whether the manifest range-diff touches
--- `exclude` — then reuses `check_range` unchanged. Artifacts whose
--- manifest is absent are skipped (`release-gate.sh:84-86`); a missing
--- manifest at either end (or a failed diff) counts as no version there,
--- like an empty `git show | sed`. Raises on a failed range diff.
---@param repo string working-tree directory (default `.` at the CLI)
---@param base string base revision
---@param head string head revision
---@return string[] violations, the `check_range` bodies in artifact order
function release_gate.check_repo(repo, base, head)
  local range = base .. "..." .. head
  local names = git(repo, "diff", "--name-only", range, "--", ".")
  if names == nil then
    error("release gate: git diff failed in " .. repo, 0)
  end
  local changed = {}
  for line in (names .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then
      changed[#changed + 1] = line
    end
  end
  local seen = {}
  local order = {}
  for _, item in ipairs(changed) do
    local artifact = artifact_of(item)
    if artifact ~= nil and not seen[artifact] then
      seen[artifact] = true
      order[#order + 1] = artifact
    end
  end
  table.sort(order)
  local artifacts = {}
  for _, artifact in ipairs(order) do
    local manifest = manifest_path(artifact)
    if exists(path.join(repo, manifest)) then
      local old_shown = git(repo, "show", base .. ":" .. manifest) or ""
      local new_shown = git(repo, "show", head .. ":" .. manifest) or ""
      local changelog_diff = git(repo, "diff", range, "--", artifact .. "/CHANGELOG.md") or ""
      local changelog_added = 0
      for line in (changelog_diff .. "\n"):gmatch("([^\n]*)\n") do
        if line:match("^%+[^+]") ~= nil then
          changelog_added = changelog_added + 1
        end
      end
      local manifest_diff = git(repo, "diff", range, "--", manifest) or ""
      local exclude_touched = false
      for line in (manifest_diff .. "\n"):gmatch("([^\n]*)\n") do
        if line:match("^[+-].*exclude") ~= nil then
          exclude_touched = true
          break
        end
      end
      local ok, manifest_content = pcall(fs.read, path.join(repo, manifest))
      artifacts[artifact] = {
        old_version = release_gate.version_of(old_shown),
        new_version = release_gate.version_of(new_shown),
        changelog_added = changelog_added,
        manifest_content = (ok and manifest_content or ""),
        exclude_touched = exclude_touched,
      }
    end
  end
  return release_gate.check_range(changed, artifacts)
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

--- A fresh two-commit-capable repo, like the shell `fixture_repo`
--- (`release-gate.sh:133-140`).
---@return string
local function fixture_repo()
  local dir = fs.tempdir()
  assert(git(dir, "init", "-q", "-b", "main") ~= nil, "git init failed")
  assert(git(dir, "config", "user.email", "gate@test") ~= nil, "git config failed")
  assert(git(dir, "config", "user.name", "gate") ~= nil, "git config failed")
  return dir
end

--- Stages everything and commits; returns the new HEAD sha, like the
--- shell `fixture_commit` (`release-gate.sh:142-146`).
---@param dir string fixture repo
---@param message string commit message
---@return string
local function fixture_commit(dir, message)
  assert(git(dir, "add", "-A") ~= nil, "git add failed")
  assert(
    git(dir, "-c", "user.email=gate@test", "-c", "user.name=gate", "commit", "-qm", message) ~= nil,
    "git commit failed"
  )
  local sha = git(dir, "rev-parse", "HEAD")
  assert(sha ~= nil and sha ~= "", "git rev-parse failed")
  return sha
end

local CORE_PACK = '[pack]\nname = "core"\nversion = "1.0.0"\napi = 1\ndescription = "d"\n'
local CORE_BUMPED = '[pack]\nname = "core"\nversion = "1.0.1"\napi = 1\ndescription = "d"\n'
local SDLC_PACK = '[pack]\nname = "sdlc"\nversion = "1.0.0"\napi = 1\ndescription = "d"\n'

--- Rebuilds the ten shell fixture repos (`release-gate.sh:148-289`) and
--- asserts each verdict. Prints per-case failure notes to stderr, like the
--- shell `say` lines, and `release gate: <passed>/<cases> self-test
--- cases passed` to stdout. Returns the counts; the CLI maps them to the
--- exit code, and `release-gate_test.lua` pins them at 10/10.
---@return integer passed
---@return integer cases
function release_gate.self_test()
  local passed = 0
  local cases = 0
  -- Case 1: shipped SKILL plus adapter plus hook changes across two
  -- artifacts, no bump, no entry -> fail naming both artifacts.
  local dir = fixture_repo()
  put(dir, "packs/sdlc/pack.toml", SDLC_PACK)
  put(dir, "packs/sdlc/CHANGELOG.md", "# Changelog\n")
  put(dir, "packs/core/pack.toml", CORE_BUMPED)
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n\n## 1.0.1\n\n- x\n")
  put(dir, "packs/sdlc/skills/plan/SKILL.md", "body\n")
  put(dir, "packs/sdlc/hooks/check.lua", "check\n")
  put(dir, "packs/core/skills/discuss/SKILL.md", "body\n")
  local base = fixture_commit(dir, "base")
  append(dir, "packs/sdlc/skills/plan/SKILL.md", "changed\n")
  append(dir, "packs/sdlc/hooks/check.lua", "changed\n")
  append(dir, "packs/core/skills/discuss/SKILL.md", "changed\n")
  local head = fixture_commit(dir, "head")
  cases = cases + 1
  local out = release_gate.check_repo(dir, base, head)
  local names = table.concat(out, "\n")
  if names:find("packs/sdlc", 1, true) ~= nil and names:find("packs/core", 1, true) ~= nil then
    passed = passed + 1
  elseif #out == 0 then
    stdio.error("release gate self-test: gate_rejects_82d7561_shape passed, want failure\n")
  else
    stdio.error("release gate self-test: gate_rejects_82d7561_shape failed without naming both artifacts: " .. names .. "\n")
  end
  -- Case 2: shipped change with bump and entry -> pass.
  dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK .. 'exclude = ["README.md", "**/*_test.lua"]\n')
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  put(dir, "packs/core/skills/discuss/SKILL.md", "body\n")
  base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", CORE_BUMPED .. 'exclude = ["README.md", "**/*_test.lua"]\n')
  append(dir, "packs/core/skills/discuss/SKILL.md", "body2\n")
  append(dir, "packs/core/CHANGELOG.md", "\n## 1.0.1\n\n- Fixed.\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    passed = passed + 1
  else
    stdio.error("release gate self-test: clean bump failed\n")
  end
  -- Case 3: changelog-only change, no bump -> pass.
  dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK)
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  base = fixture_commit(dir, "base")
  append(dir, "packs/core/CHANGELOG.md", "notes\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    passed = passed + 1
  else
    stdio.error("release gate self-test: gate_accepts_paperwork_only failed\n")
  end
  -- Case 4: README plus test change, no bump, no entry -> pass.
  dir = fixture_repo()
  put(dir, "packs/core/pack.toml", 'exclude = ["README.md", "**/*_test.lua"]\n' .. CORE_PACK)
  put(dir, "packs/core/README.md", "docs\n")
  put(dir, "packs/core/x_test.lua", "t\n")
  base = fixture_commit(dir, "base")
  append(dir, "packs/core/README.md", "more docs\n")
  append(dir, "packs/core/x_test.lua", "t2\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    passed = passed + 1
  else
    stdio.error("release gate self-test: gate_accepts_excluded_only failed\n")
  end
  -- Case 5: exclude edit, no bump -> fail.
  dir = fixture_repo()
  put(dir, "packs/core/pack.toml", 'exclude = ["README.md"]\n' .. CORE_PACK)
  base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", 'exclude = ["README.md", "**/*_test.lua"]\n' .. CORE_PACK)
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    stdio.error("release gate self-test: gate_rejects_exclude_edit_without_bump passed, want failure\n")
  else
    passed = passed + 1
  end
  -- Cases 6-8: a SKILL change, an adapter change, and a hook change
  -- each fail without a bump.
  dir = fixture_repo()
  put(dir, "packs/sdlc/pack.toml", SDLC_PACK)
  put(dir, "packs/sdlc/skills/plan/SKILL.md", "body\n")
  base = fixture_commit(dir, "base")
  append(dir, "packs/sdlc/skills/plan/SKILL.md", "changed\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    stdio.error("release gate self-test: skill change passed, want failure\n")
  else
    passed = passed + 1
  end
  dir = fixture_repo()
  put(dir, "extensions/claude/extension.toml", '[extension]\nname = "claude"\nversion = "1.1.0"\napi = 1\ndescription = "d"\nentry = "adapter.lua"\n')
  put(dir, "extensions/claude/adapter.lua", "return {}\n")
  base = fixture_commit(dir, "base")
  put(dir, "extensions/claude/adapter.lua", "return {1}\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    stdio.error("release gate self-test: adapter change passed, want failure\n")
  else
    passed = passed + 1
  end
  dir = fixture_repo()
  put(dir, "packs/sdlc/pack.toml", SDLC_PACK)
  put(dir, "packs/sdlc/hooks/check.lua", "check\n")
  base = fixture_commit(dir, "base")
  append(dir, "packs/sdlc/hooks/check.lua", "changed\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    stdio.error("release gate self-test: hook change passed, want failure\n")
  else
    passed = passed + 1
  end
  -- Case 9: version plus entry but no shipped change -> fail.
  dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK)
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", CORE_BUMPED)
  append(dir, "packs/core/CHANGELOG.md", "\n## 1.0.1\n\n- Nothing.\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    stdio.error("release gate self-test: vanity bump passed, want failure\n")
  else
    passed = passed + 1
  end
  -- Case 10: shipped change plus bump but no changelog entry -> fail.
  dir = fixture_repo()
  put(dir, "packs/core/pack.toml", CORE_PACK)
  put(dir, "packs/core/CHANGELOG.md", "# Changelog\n")
  put(dir, "packs/core/skills/discuss/SKILL.md", "body\n")
  base = fixture_commit(dir, "base")
  put(dir, "packs/core/pack.toml", CORE_BUMPED)
  append(dir, "packs/core/skills/discuss/SKILL.md", "body2\n")
  head = fixture_commit(dir, "head")
  cases = cases + 1
  if #release_gate.check_repo(dir, base, head) == 0 then
    stdio.error("release gate self-test: missing entry passed, want failure\n")
  else
    passed = passed + 1
  end
  stdio.write("release gate: " .. passed .. "/" .. cases .. " self-test cases passed\n")
  return passed, cases
end

--- Exits with `code` (0 returns; the confined policy has no `os.exit`,
--- so a failing assert ends the run there instead — the callers below
--- always run trusted, where `os.exit` sets the code).
---@param code integer process exit code
local function quit(code)
  if code == 0 then
    return
  end
  if type(os.exit) == "function" then
    os.exit(code)
  end
  error("release gate failed", 0)
end

--- Prints the usage to stderr, like the shell `say` (`release-gate.sh:308`).
local function usage()
  stdio.error("usage: release-gate.lua [--self-test] [--repo DIR] BASE HEAD\n")
  quit(2)
end

--- The `--self-test` / `--repo` entry. Exit codes: 0 clean, 1 violation
--- or self-test failure, 2 usage.
---@param args string[] arguments after the script name
local function main(args)
  if args[1] == "--self-test" then
    if #args ~= 1 then
      usage()
      return
    end
    local passed, cases = release_gate.self_test()
    if passed == cases then
      quit(0)
    else
      quit(1)
    end
    return
  end
  local repo = "."
  local index = 1
  while index <= #args and args[index] == "--repo" do
    local dir = args[index + 1]
    if dir == nil or dir == "" or dir:sub(1, 2) == "--" then
      usage()
      return
    end
    repo = dir
    index = index + 2
  end
  local rest = {}
  for position = index, #args do
    rest[#rest + 1] = args[position]
  end
  if #rest ~= 2 then
    usage()
    return
  end
  local violations = release_gate.check_repo(repo, rest[1], rest[2])
  if #violations > 0 then
    for _, body in ipairs(violations) do
      stdio.error("release gate: " .. body .. "\n")
    end
    quit(1)
    return
  end
  stdio.write("release gate: range clean\n")
  quit(0)
end

if arg ~= nil and arg[0] ~= nil and arg[0]:sub(-#"release-gate.lua") == "release-gate.lua" then
  local rest = {}
  for index = 1, #arg do
    rest[#rest + 1] = arg[index]
  end
  main(rest)
end

return release_gate
