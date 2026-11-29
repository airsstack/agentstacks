-- Release one artifact stream: local preflight, ported from
-- `scripts/release-artifact.sh` (Task 1: refusal-first preflight only; the
-- workflow dispatch and run-watch flow lands in Task 2).
--
-- `manifest_for`/`changelog_for`/`tag_for` are pure path mappings with no
-- subprocess, mirroring the shell `manifest_for`/`changelog_for` cases plus
-- the `tag=` shape. `preflight` runs the shell's refusal inventory in shell
-- order — version shape, unknown artifact, dirty tree, release binary,
-- manifest/changelog agreement (via the required `agreement` tables, never
-- a subprocess), suggestion note (via the required `suggest` table over the
-- whitespace-split subjects, like the shell `set -- $subjects`), local tag,
-- then the remote-tag check or its dry-run skip — and returns its verdict
-- instead of printing, so `release-artifact_test.lua` pins the exact bytes.
-- Refusal bodies are byte-identical to the shell `$1` text (the part after
-- the `release-artifact: ` prefix the shell `fail` helper prepends,
-- `release-artifact.sh:21-24`); `main` reattaches the streams and exit
-- codes (refusals stderr/1, usage stderr/2, verdict stdout/0). `require`
-- callers get the table without running the entry (the guard below).

local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc
local stdio = airsstack.stdio
local env = airsstack.env

-- Sibling requires (`agreement`, `suggest`) resolve beside this script no
-- matter which directory `airsl run` starts from: the runner searches the
-- working directory only, so prepend this file's own directory (from
-- `arg[0]`, like the shell `SCRIPT_DIR`). A no-op when the directory is
-- bare (already covered) or the package table is unavailable.
local function extend_search_path()
  if arg == nil or arg[0] == nil then
    return
  end
  local dir = arg[0]:match("^(.*)/[^/]+$")
  if dir == nil or dir == "" then
    return
  end
  local ok, pkg = pcall(function()
    return package
  end)
  if not ok or type(pkg) ~= "table" or type(pkg.path) ~= "string" then
    return
  end
  local entry = dir .. "/?.lua"
  if (";" .. pkg.path .. ";"):find(";" .. entry .. ";", 1, true) == nil then
    pcall(function()
      pkg.path = entry .. ";" .. pkg.path
    end)
  end
end

extend_search_path()

local agreement = require("agreement")
local suggest = require("suggest")

local release_artifact = {}

--- Artifacts shipped as packs; every other name ships as an extension
--- (`release-artifact.sh:36-44,216-219`).
---@param artifact string artifact name
---@return boolean
local function is_pack(artifact)
  return artifact == "core"
    or artifact == "sdlc"
    or artifact == "journal"
    or artifact == "guideline-rust"
    or artifact == "guideline-python"
end

--- The manifest path for an artifact, or nil when unknown
--- (`release-artifact.sh:34-46`).
---@param artifact string artifact name
---@return string|nil
function release_artifact.manifest_for(artifact)
  if artifact == "core" or artifact == "sdlc" or artifact == "journal" or artifact == "guideline-rust" or artifact == "guideline-python" then
    return "packs/" .. artifact .. "/pack.toml"
  end
  if artifact == "claude" or artifact == "musecode" or artifact == "opencode" then
    return "extensions/" .. artifact .. "/extension.toml"
  end
  return nil
end

--- The changelog path for an artifact (`release-artifact.sh:48-57`).
---@param artifact string artifact name
---@return string
function release_artifact.changelog_for(artifact)
  if is_pack(artifact) then
    return "packs/" .. artifact .. "/CHANGELOG.md"
  end
  return "extensions/" .. artifact .. "/CHANGELOG.md"
end

--- The release tag for an artifact version (`release-artifact.sh:215-219`).
---@param artifact string artifact name
---@param version string release version
---@return string
function release_artifact.tag_for(artifact, version)
  if is_pack(artifact) then
    return "packs-" .. artifact .. "-v" .. version
  end
  return "ext-" .. artifact .. "-v" .. version
end

--- Runs git in `repo`; returns success and the trimmed stdout. A git
--- failure yields `(false, "")`, mirroring the shell `$(...)` captures
--- whose empty output the callers treat as clean/absent
--- (`release-artifact.sh:221,230,236,240`).
---@param repo string working-tree directory
---@param argv string[] arguments after `git -C <repo>`
---@return boolean, string
local function git(repo, argv)
  local full = { "git", "-C", repo }
  for _, value in ipairs(argv) do
    full[#full + 1] = value
  end
  local ok, result = pcall(proc.run, full)
  if not ok or result.status ~= 0 then
    return false, ""
  end
  return true, (result.stdout or ""):gsub("%s+$", "")
end

--- Whether `binary` resolves on PATH. A refusal from `proc.which` (an
--- ungranted name under a confined policy) counts as absent, like a failed
--- `command -v` (`release-artifact.sh:222`).
---@param binary string executable name
---@return boolean
local function have_binary(binary)
  local ok, found = pcall(proc.which, binary)
  return ok and found ~= nil
end

--- The preflight verdict over one live repo. Returns a result table:
--- `ok` is false for a refusal (message goes to stderr, exit 1) and true
--- otherwise (message goes to stdout; empty until Task 2 plugs dispatch
--- into the non-dry-run path). `out` holds stdout note lines (suggestion),
--- `err` stderr note lines (dry-run note, offline warning), each already
--- carrying its `release-artifact: ` prefix, in shell print order.
---@param repo string working-tree directory
---@param artifact string artifact name
---@param version string release version
---@param opts table|nil {dry_run: boolean, airsl_bin: string}
---@return {ok:boolean, message:string, out:string[], err:string[]}
function release_artifact.preflight(repo, artifact, version, opts)
  opts = opts or {}
  local dry_run = opts.dry_run or false
  local airsl_bin = opts.airsl_bin or "airsl"
  local out_notes = {}
  local err_notes = {}
  local function refuse(body)
    return { ok = false, message = "release-artifact: " .. body, out = out_notes, err = err_notes }
  end
  local function done(body)
    return { ok = true, message = body, out = out_notes, err = err_notes }
  end
  -- Shell `case [0-9]*.[0-9]*.[0-9]*` (`release-artifact.sh:208-211`).
  if type(version) ~= "string" or version:match("^%d.*%.%d.*%.%d.*$") == nil then
    return refuse("'" .. tostring(version) .. "' is not a version (expected MAJOR.MINOR.PATCH)")
  end
  local manifest = release_artifact.manifest_for(artifact)
  if manifest == nil then
    return refuse("unknown artifact '" .. artifact .. "'")
  end
  local changelog = release_artifact.changelog_for(artifact)
  local tag = release_artifact.tag_for(artifact, version)
  local _, porcelain = git(repo, { "status", "--porcelain" })
  if porcelain ~= "" then
    return refuse("dirty tree (commit or stash first)")
  end
  if not have_binary(airsl_bin) then
    return refuse(airsl_bin .. " not found on PATH (install it to run the release checks)")
  end
  local manifest_ok, manifest_text = pcall(fs.read, path.join(repo, manifest))
  if not manifest_ok then
    return refuse("agreement: FAIL cannot read manifest: " .. tostring(manifest_text))
  end
  local checked, detail = agreement.check(manifest_text, version)
  if not checked then
    return refuse("agreement: FAIL " .. detail)
  end
  local changelog_ok, changelog_text = pcall(fs.read, path.join(repo, changelog))
  if not changelog_ok then
    return refuse("agreement: FAIL cannot read changelog: " .. tostring(changelog_text))
  end
  if not agreement.has_entry(changelog_text, version) then
    return refuse("agreement: FAIL no '## " .. version .. "' entry in changelog")
  end
  local subdir = "extensions/" .. artifact
  if is_pack(artifact) then
    subdir = "packs/" .. artifact
  end
  -- `git log | head -50`, then `set -- $subjects`: word-split, like the
  -- shell (`release-artifact.sh:230-235`). A failed log yields no words and
  -- the same `suggestion: none` line the shell prints for empty output.
  local _, log = git(repo, { "log", "--format=%s", "HEAD", "--", subdir })
  local words = {}
  local lines = 0
  for line in (log .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "" then
      lines = lines + 1
      if lines <= 50 then
        for word in line:gmatch("%S+") do
          words[#words + 1] = word
        end
      end
    end
  end
  out_notes[#out_notes + 1] = "release-artifact: suggestion: " .. (suggest.from_subjects(words) or "none")
  local tag_ok, _ = git(repo, { "rev-parse", "-q", "--verify", "refs/tags/" .. tag })
  if tag_ok then
    return refuse(tag .. " already exists locally")
  end
  if dry_run then
    err_notes[#err_notes + 1] = "release-artifact: note: remote tag check skipped (dry run)"
    return done("release-artifact: dry run: verified " .. artifact .. " " .. version)
  end
  local remote_ok, remote = git(repo, { "ls-remote", "--tags", "origin", tag })
  if not remote_ok then
    err_notes[#err_notes + 1] = "release-artifact: warning: could not list origin tags (offline?); the workflow re-verifies before pushing"
  elseif remote ~= "" then
    return refuse(tag .. " already exists on origin")
  end
  -- Task 2 plugs the workflow dispatch and run-watch flow in here.
  return done("")
end

--- Reads one environment variable, defaulting to "" when unset or when the
--- policy grants no environment (confined `airsl run` without `--allow-env`).
---@param name string variable name
---@return string
local function getenv(name)
  local ok, value = pcall(env.get, name)
  if ok and value ~= nil then
    return value
  end
  return ""
end

--- Exits with `code` (0 returns; without `os.exit` a failing assert ends
--- the run instead — the callers below always run trusted, where `os.exit`
--- sets the code).
---@param code integer process exit code
local function quit(code)
  if code == 0 then
    return
  end
  if type(os.exit) == "function" then
    os.exit(code)
  end
  error("release artifact failed", 0)
end

--- The `--dry-run` entry. Exit codes: 0 verified, 1 refusal, 2 usage.
---@param args string[] arguments after the script name
local function main(args)
  local dry_run = false
  local index = 1
  if args[1] == "--dry-run" then
    dry_run = true
    index = 2
  end
  if getenv("DRY_RUN") == "1" then
    dry_run = true
  end
  local airsl_bin = getenv("AIRSL_BIN")
  if airsl_bin == "" then
    airsl_bin = "airsl"
  end
  local rest = {}
  for position = index, #args do
    rest[#rest + 1] = args[position]
  end
  if #rest ~= 2 then
    local self = "scripts/release/release-artifact.lua"
    if arg ~= nil and arg[0] ~= nil and arg[0] ~= "" then
      self = arg[0]
    end
    stdio.error("release-artifact: usage: " .. self .. " [--dry-run] <artifact> <version>\n")
    quit(2)
    return
  end
  local result = release_artifact.preflight(".", rest[1], rest[2], { dry_run = dry_run, airsl_bin = airsl_bin })
  for _, line in ipairs(result.out) do
    stdio.write(line .. "\n")
  end
  for _, line in ipairs(result.err) do
    stdio.error(line .. "\n")
  end
  if not result.ok then
    stdio.error(result.message .. "\n")
    quit(1)
    return
  end
  if result.message ~= "" then
    stdio.write(result.message .. "\n")
  end
  quit(0)
end

if arg ~= nil and arg[0] ~= nil and arg[0]:sub(-#"release-artifact.lua") == "release-artifact.lua" then
  local rest = {}
  for index = 1, #arg do
    rest[#rest + 1] = arg[index]
  end
  main(rest)
end

return release_artifact
