-- Cut a crates.io release, prepare half: branch, bump, lock, date, commit,
-- push, PR — ported from `scripts/release-crate.sh:34-175`.
--
-- `crate_of`/`manifest_of`/`changelog_of`/`tag_of` are pure path mappings
-- with no subprocess, mirroring the shell `crate_of`/`manifest_of`/
-- `changelog_of`/`tag_of` cases; `manifest_version` reads the first
-- `version = "..."` line only (a workspace-inherited `version.workspace`
-- key never matches, like the shell `sed` at `:75`); `has_unreleased_entry`
-- ports the `awk` state machine at `:81`; `crates_for` lists the release
-- set lib-first. `require_clean_tree`/`require_main_uptodate` run the
-- shell's preflight checks in shell order; `bump_manifest` rewrites only
-- the first `version = "..."` line, `date_changelog` reheads the first
-- `## [Unreleased]` line, and `sync_workspace_dep` repoints the workspace
-- `agentstacks` requirement — all through `airsstack.fs.atomic_write`,
-- all other bytes preserved. `cmd_prepare` runs the shell's fourteen steps
-- in shell order and returns its verdict instead of printing, so
-- `release-crate_test.lua` pins the exact bytes: refusal bodies are
-- byte-identical to the shell `$1` text (the part after the
-- `release-crate: ` prefix the shell `fail` helper prepends,
-- `release-crate.sh:29-32`); `main` reattaches the prefix, the streams and
-- the exit codes (refusals stderr/1, usage stderr/1). `require` callers get
-- the table without running the entry (the guard below).
--
-- Ship (`cmd_ship`, the tag pushes, the workflow watch, `PUBLISH`) is
-- Task 2 and is deliberately absent here.

local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc
local stdio = airsstack.stdio
local env = airsstack.env

local release_crate = {}

local LIB = "agentstacks"
local CLI = "agentstacks-cli"

--- The unknown-target body (`release-crate.sh:146`).
---@param target string rejected target
---@return string
local function unknown_target(target)
  return "unknown target '" .. target .. "' (want: agentstacks, agentstacks-cli, all)"
end

--- The crate dir for a target (`release-crate.sh:47-53`).
---@param target string crate name
---@return string|nil dir, plus the unknown-target body when rejected
function release_crate.crate_of(target)
  if target == LIB then
    return "crates/agentstacks"
  end
  if target == CLI then
    return "crates/agentstacks-cli"
  end
  return nil, unknown_target(target)
end

--- The manifest path for a crate name (`release-crate.sh:55-57`).
---@param crate string crate name
---@return string|nil
function release_crate.manifest_of(crate)
  local dir, err = release_crate.crate_of(crate)
  if dir == nil then
    return nil, err
  end
  return dir .. "/Cargo.toml"
end

--- The changelog path for a crate name (`release-crate.sh:59-61`).
---@param crate string crate name
---@return string|nil
function release_crate.changelog_of(crate)
  local dir, err = release_crate.crate_of(crate)
  if dir == nil then
    return nil, err
  end
  return dir .. "/CHANGELOG.md"
end

--- The release tag for a crate version (`release-crate.sh:63-69`).
---@param crate string crate name
---@param version string release version
---@return string|nil tag, plus the unknown-target body when rejected
function release_crate.tag_of(crate, version)
  if crate == LIB then
    return "agentstacks-v" .. version
  end
  if crate == CLI then
    return "agentstacks-cli-v" .. version
  end
  return nil, unknown_target(crate)
end

--- The first `version = "..."` value in manifest text, or nil when absent.
--- Ports `manifest_version` (`release-crate.sh:71-76`): the shell
--- `sed -n 's/^version *= *"\([^"]*\)" *$/\1/p | head -1` anchors at column
--- zero and requires the closing quote to end the line, so a
--- workspace-inherited `version.workspace` key or a leading-space line
--- never matches here either.
---@param content string manifest text
---@return string|nil
function release_crate.manifest_version(content)
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    local version = line:match('^version *= *"([^"]*)" *$')
    if version ~= nil then
      return version
    end
  end
  return nil
end

--- Whether changelog text holds a `## [Unreleased]` section with real
--- (non-blank) content. Ports `has_unreleased_entry`
--- (`release-crate.sh:78-83`): the `awk` state machine arms at the
--- `## [Unreleased]` heading, notes any non-blank line, and settles at the
--- next `## ` heading (or end of file) — content after a later heading
--- belongs to that heading, not to Unreleased.
---@param content string changelog text
---@return boolean
function release_crate.has_unreleased_entry(content)
  local armed = false
  local body = false
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    if line:match("^## %[Unreleased%]") then
      armed = true
    elseif armed then
      if line:match("^## ") then
        return body
      elseif line:match("%S") then
        body = true
      end
    end
  end
  return armed and body or false
end

--- The release set for a target, lib first (`release-crate.sh:84-91`).
---@param target string target name
---@return string[]|nil crates, plus the unknown-target body when rejected
function release_crate.crates_for(target)
  if target == "all" then
    return { LIB, CLI }
  end
  if target == LIB or target == CLI then
    return { target }
  end
  return nil, unknown_target(target)
end

--- Runs git in `repo`; returns success and the trimmed stdout. A git
--- failure yields `(false, "")`, mirroring the shell `$(...)` captures
--- whose empty output the callers treat as clean/absent
--- (`release-crate.sh:94,100,103,141,144`).
---@param repo string working-tree directory
---@param run function subprocess runner
---@param argv string[] arguments after `git -C <repo>`
---@return boolean, string
local function git(repo, run, argv)
  local full = { "git", "-C", repo }
  for _, value in ipairs(argv) do
    full[#full + 1] = value
  end
  local ok, result = pcall(run, full)
  if not ok or result == nil or result.status ~= 0 then
    return false, ""
  end
  return true, (result.stdout or ""):gsub("%s+$", "")
end

--- Whether `binary` resolves on PATH. A refusal from `proc.which` (an
--- ungranted name under a confined policy) counts as absent, like a failed
--- `command -v` (`release-crate.sh:135`).
---@param binary string executable name
---@return boolean
local function have_binary(binary)
  local ok, found = pcall(proc.which, binary)
  return ok and found ~= nil
end

--- Refuses unless the tree is clean (`release-crate.sh:93-97`).
---@param repo string working-tree directory
---@param run function subprocess runner
---@return boolean ok
---@return string|nil body refusal body when not ok
function release_crate.require_clean_tree(repo, run)
  local _, porcelain = git(repo, run, { "status", "--porcelain" })
  if porcelain ~= "" then
    return false, "dirty tree (commit or stash first)"
  end
  return true
end

--- Refuses unless on `main` and `main` matches `origin/main`
--- (`release-crate.sh:99-106`).
---@param repo string working-tree directory
---@param run function subprocess runner
---@return boolean ok
---@return string|nil body refusal body when not ok
function release_crate.require_main_uptodate(repo, run)
  local _, branch = git(repo, run, { "rev-parse", "--abbrev-ref", "HEAD" })
  if branch ~= "main" then
    return false, "not on main (on " .. branch .. "); release from a clean, up-to-date main"
  end
  local fetched, _ = git(repo, run, { "fetch", "-q", "origin", "main" })
  if not fetched then
    return false, "cannot fetch origin/main (check network)"
  end
  local _, head = git(repo, run, { "rev-parse", "HEAD" })
  local _, origin = git(repo, run, { "rev-parse", "origin/main" })
  if head ~= origin then
    return false, "main is not up to date with origin/main (pull or rebase first)"
  end
  return true
end

--- Sets the first `version = "..."` line to `version`, keeping every other
--- byte (`release-crate.sh:108-112`). The `awk` pattern anchors the key at
--- column zero but leaves the rest of the line intact, so a trailing
--- comment would survive here exactly like there.
---@param file string manifest path
---@param version string release version
local function rewrite_first_version_line(text, version)
  local done = false
  local out = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    if not done and line:match('^version *= *"') then
      line = line:gsub('"[^"]*"', function()
        return '"' .. version .. '"'
      end, 1)
      done = true
    end
    out[#out + 1] = line
  end
  return table.concat(out, "\n")
end

--- Bump the manifest at `file` to `version`
--- (`release-crate.sh:108-112`).
---@param file string manifest path
---@param version string release version
function release_crate.bump_manifest(file, version)
  local content = fs.read(file)
  fs.atomic_write(file, rewrite_first_version_line(content, version))
end

--- Reheads the first `## [Unreleased]` line to `## [<version>] - <today>`
--- with `today = date +%F`, keeping every other byte
--- (`release-crate.sh:114-120`).
---@param file string changelog path
---@param version string release version
function release_crate.date_changelog(file, version)
  local today = os.date("%F")
  local content = fs.read(file)
  local done = false
  local out = {}
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    if not done and line:match("^## %[Unreleased%]") then
      line = "## [" .. version .. "] - " .. today
      done = true
    end
    out[#out + 1] = line
  end
  fs.atomic_write(file, table.concat(out, "\n"))
end

--- Points the workspace `agentstacks` requirement at `version`, leaving no
--- `.bak` behind (`release-crate.sh:122-127`). The `sed` replacement keeps
--- the key prefix and swaps only the requirement, first match per line.
---@param repo string working-tree directory
---@param version string release version
function release_crate.sync_workspace_dep(repo, version)
  local file = path.join(repo, "Cargo.toml")
  local content = fs.read(file)
  local out = {}
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub(
      '^(agentstacks = { path = "crates/agentstacks", version = ")[^"]*',
      function(prefix)
        return prefix .. version
      end,
      1
    )
    out[#out + 1] = line
  end
  fs.atomic_write(file, table.concat(out, "\n"))
end

--- Reads one environment variable, defaulting to `default` when unset,
--- empty, or refused by the policy (confined `airsl run` without
--- `--allow-env`).
---@param name string variable name
---@param default string fallback value
---@return string
local function getenv(name, default)
  local ok, value = pcall(env.get, name)
  if ok and value ~= nil and value ~= "" then
    return value
  end
  return default
end

--- The prepare flow: branch, bump, lock, date, commit, push, PR — the shell
--- `cmd_prepare` steps in shell order (`release-crate.sh:129-175`).
--- `opts` carries `gh_bin` (default `GH_BIN` or `gh`), `cargo_bin`
--- (default `CARGO_BIN` or `cargo`), and `run` (default `proc.run`; an
--- injected runner stands in for the binaries under test, and then the
--- PATH presence check is the harness's business and is skipped — the
--- missing-`gh` refusal is covered through the real resolver). Like
--- `release_artifact.preflight`, returns the verdict instead of printing:
--- `ok` false carries the `release-crate: `-prefixed refusal; `ok` true
--- carries the empty message. The `gh pr create --body` keeps the
--- `scripts/release-crate.sh ship` mention byte-identical — the rename
--- lands in Task 2 with the callers.
---@param repo string working-tree directory
---@param target string release target
---@param version string release version
---@param opts table|nil {gh_bin: string, cargo_bin: string, run: function}
---@return {ok:boolean, message:string}
function release_crate.cmd_prepare(repo, target, version, opts)
  opts = opts or {}
  local gh_bin = opts.gh_bin or getenv("GH_BIN", "gh")
  local cargo_bin = opts.cargo_bin or getenv("CARGO_BIN", "cargo")
  local run = opts.run or proc.run
  local function refuse(body)
    return { ok = false, message = "release-crate: " .. body }
  end
  local clean, clean_err = release_crate.require_clean_tree(repo, run)
  if not clean then
    return refuse(clean_err)
  end
  local current, current_err = release_crate.require_main_uptodate(repo, run)
  if not current then
    return refuse(current_err)
  end
  if opts.run == nil and not have_binary(gh_bin) then
    return refuse("gh not found on PATH (install it to open the release PR)")
  end
  -- Shell `case [0-9]*.[0-9]*.[0-9]*` (`release-crate.sh:136-139`).
  if type(version) ~= "string" or version:match("^%d.*%.%d.*%.%d.*$") == nil then
    return refuse("'" .. tostring(version) .. "' is not a version (expected MAJOR.MINOR.PATCH)")
  end
  local branch = "release/" .. target .. "-" .. version
  local local_ok, _ = git(repo, run, { "rev-parse", "--verify", "--quiet", "refs/heads/" .. branch })
  if local_ok then
    return refuse("branch " .. branch .. " already exists locally (delete it or pick another version)")
  end
  local _, remote = git(repo, run, { "ls-remote", "--heads", "origin", branch })
  if remote ~= "" then
    return refuse("branch " .. branch .. " already exists on origin")
  end
  local crates, crates_err = release_crate.crates_for(target)
  if crates == nil then
    return refuse(crates_err)
  end
  for _, crate in ipairs(crates) do
    local changelog = path.join(repo, release_crate.changelog_of(crate))
    local read_ok, text = pcall(fs.read, changelog)
    if not read_ok or not release_crate.has_unreleased_entry(text) then
      return refuse(crate .. " has no Unreleased changelog entries; add them under '## [Unreleased]' first")
    end
  end
  for _, crate in ipairs(crates) do
    release_crate.bump_manifest(path.join(repo, release_crate.manifest_of(crate)), version)
  end
  if target ~= LIB then
    local lib_content = fs.read(path.join(repo, release_crate.manifest_of(LIB)))
    release_crate.sync_workspace_dep(repo, release_crate.manifest_version(lib_content))
  end
  local meta_ok, meta = pcall(run, { cargo_bin, "metadata", "--format-version=1" })
  if not meta_ok or meta == nil or meta.status ~= 0 then
    return refuse("cargo metadata failed to refresh Cargo.lock")
  end
  for _, crate in ipairs(crates) do
    release_crate.date_changelog(path.join(repo, release_crate.changelog_of(crate)), version)
  end
  -- Branch, commit, push, PR (`release-crate.sh:163-174`): the shell checks
  -- no step but the push and the PR create, and neither do we.
  pcall(run, { "git", "-C", repo, "checkout", "-qb", branch })
  pcall(run, { "git", "-C", repo, "add", "-A" })
  local subject = "chore(" .. target .. "): release " .. version
  if target == "all" then
    subject = "chore(repo): release " .. version
  end
  pcall(run, { "git", "-C", repo, "commit", "-qm", subject })
  local push_ok, pushed = pcall(run, { "git", "-C", repo, "push", "-q", "-u", "origin", branch })
  if not push_ok or pushed == nil or pushed.status ~= 0 then
    return refuse("git push failed")
  end
  local pr_ok, pr = pcall(run, {
    gh_bin,
    "pr",
    "create",
    "--base",
    "main",
    "--head",
    branch,
    "--title",
    subject,
    "--body",
    "Release "
      .. target
      .. " "
      .. version
      .. ". Checklist for the merger: `cargo make dod` green (runs in CI), changelog entries dated today, manifest versions match the tag that `scripts/release-crate.sh ship` will mint after merge.",
  })
  if not pr_ok or pr == nil or pr.status ~= 0 then
    return refuse("gh pr create failed")
  end
  return { ok = true, message = "" }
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
  error("release crate failed", 0)
end

--- The usage refusal body (`release-crate.sh:393`; the `.sh` name stays
--- for byte parity — the rename lands in Task 2 with the callers).
---@return string
local function usage()
  return "release-crate: usage: release-crate.sh [--dry-run] (prepare|ship) TARGET [VERSION] | --self-test"
end

--- The `--dry-run` / `prepare` entry. `--dry-run` is a flag only: it
--- prints `dry-run: <rest...>` and exits 0 with zero side effects
--- (`release-crate.sh:381-389`); there is no `DRY_RUN` env for this script.
--- Exit codes: 0 prepared (or dry run), 1 refusal or usage — the shell
--- `fail` defaults to 1 and the crate usage at `:393` passes no code.
--- `ship` and `--self-test` belong to Task 2 and are refused as usage
--- until then.
---@param args string[] arguments after the script name
local function main(args)
  local index = 1
  if args[1] == "--dry-run" then
    stdio.write("dry-run: " .. table.concat(args, " ", 2) .. "\n")
    quit(0)
    return
  end
  if args[index] == "prepare" then
    local target = args[index + 1]
    local version = args[index + 2]
    if target == nil or target == "" or version == nil or version == "" then
      stdio.error(usage() .. "\n")
      quit(1)
      return
    end
    local verdict = release_crate.cmd_prepare(".", target, version, {})
    if not verdict.ok then
      stdio.error(verdict.message .. "\n")
      quit(1)
      return
    end
    quit(0)
    return
  end
  stdio.error(usage() .. "\n")
  quit(1)
end

if arg ~= nil and arg[0] ~= nil and arg[0]:sub(-#"release-crate.lua") == "release-crate.lua" then
  local rest = {}
  for index = 1, #arg do
    rest[#rest + 1] = arg[index]
  end
  main(rest)
end

return release_crate
