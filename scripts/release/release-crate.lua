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
-- Ship (`cmd_ship`, `wait_release`, the tag pushes, the CLI-tag workflow
-- watch, `PUBLISH=1`, the version-API index check) runs the shell
-- `cmd_ship` steps in shell order (`release-crate.sh:194-263`) with the
-- `wait_release` poll (`:177-192`): twenty `sleep 3` attempts through the
-- same runner, then the `run watch`. The index check hits
-- `${REGISTRY_API}/crates/<crate>/<version>` and never a `/download` URL
-- (the shell comment at `:250-252` explains why). Like `cmd_prepare`,
-- `cmd_ship`/`wait_release` return their verdict instead of printing:
-- refusals carry the `release-crate: `-prefixed body, success carries the
-- shell's informational lines (`watching run`, the tags-pushed note) or
-- `""` when silent, and `main` writes a non-empty success message to
-- stdout.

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
--- carries the empty message. The `gh pr create --body` names the Lua ship
--- entry (`scripts/release/release-crate.lua ship`), as the shell did its
--- own path before the rename.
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
      .. ". Checklist for the merger: `cargo make dod` green (runs in CI), changelog entries dated today, manifest versions match the tag that `scripts/release/release-crate.lua ship` will mint after merge.",
  })
  if not pr_ok or pr == nil or pr.status ~= 0 then
    return refuse("gh pr create failed")
  end
  return { ok = true, message = "" }
end

--- Waits for the `release.yml` run the CLI-tag push starts and watches it
--- to green — the shell `wait_release` (`release-crate.sh:177-192`). Each
--- of the up-to-20 attempts starts with `run({"sleep","3"})` through the
--- same runner (instant under the test harness; real sleep in production),
--- then the exact `run list` argv the shell passes (workflow, limit, json
--- fields, the `--jq` filter with the tag and `started_at` interpolated).
--- The trimmed stdout is the `run_id`; empty after 20 attempts is refused.
--- The `watching run` line is shell stdout (`:190`), so success carries it
--- as the message; the watch failure carries the tag-and-Release refusal.
---@param tag string CLI tag the push started the workflow for
---@param started_at string UTC instant captured before the tag pushes
---@param opts table|nil {gh_bin: string, run: function}
---@return {ok:boolean, message:string}
function release_crate.wait_release(tag, started_at, opts)
  opts = opts or {}
  local gh_bin = opts.gh_bin or getenv("GH_BIN", "gh")
  local run = opts.run or proc.run
  local function refuse(body)
    return { ok = false, message = "release-crate: " .. body }
  end
  local run_id = ""
  local attempts = 0
  while run_id == "" and attempts < 20 do
    pcall(run, { "sleep", "3" })
    attempts = attempts + 1
    local ok, result = pcall(run, {
      gh_bin,
      "run",
      "list",
      "--workflow",
      "release.yml",
      "--limit",
      "10",
      "--json",
      "databaseId,createdAt,headBranch",
      "--jq",
      '[.[] | select(.headBranch == "'
        .. tag
        .. '" and .createdAt >= "'
        .. started_at
        .. '")] | first | .databaseId // empty',
    })
    if ok and result ~= nil and result.status == 0 then
      run_id = (result.stdout or ""):gsub("%s+$", ""):gsub("^%s+", "")
    end
  end
  if run_id == "" then
    return refuse("no release.yml run found for " .. tag .. " after the tag push")
  end
  local note = "release-crate: watching run " .. run_id
  local watch_ok, watched = pcall(run, { gh_bin, "run", "watch", run_id, "--exit-status" })
  if not watch_ok or watched == nil or watched.status ~= 0 then
    return refuse(
      "release workflow failed for "
        .. tag
        .. " (delete the tag and the GitHub Release it left, fix it in a pull request, and tag again)"
    )
  end
  return { ok = true, message = note }
end

--- Trims leading and trailing whitespace, like the shell `$(...)` capture
--- feeding the `code` comparison (`release-crate.sh:254-258`).
---@param output string|nil command stdout
---@return string
local function trimmed(output)
  return ((output or ""):gsub("%s+$", "")):gsub("^%s+", "")
end

--- The ship flow: re-verify the merged release, mint and push its tags one
--- at a time, wait for the binary's release workflow when the CLI tag went
--- out, then publish to crates.io (only with `PUBLISH=1`, split across
--- runs) and verify each publish landed in the index — the shell
--- `cmd_ship` steps in shell order (`release-crate.sh:194-263`).
--- `opts` carries `gh_bin` (default `GH_BIN` or `gh`), `cargo_bin`
--- (default `CARGO_BIN` or `cargo`), `curl_bin` (default `CURL_BIN` or
--- `curl`), `publish` (default `PUBLISH` or `"0"` — an explicit key
--- because the confined test policy grants no environment at all, while
--- production never passes it so the environment rules there), and `run`
--- (default `proc.run`; an injected runner stands in for the binaries
--- under test, and then the PATH presence check is the harness's business
--- and is skipped — the missing-`gh` refusal is covered through the real
--- resolver). `PUBLISH`/`REGISTRY_API` come from the environment; never
--- `DRY_RUN`. Paths in refusal bodies are repo-relative (`manifest_of`/
--- `changelog_of` return values), like the shell running from the repo
--- root. Success carries the shell's informational lines (`watching run`,
--- the tags-pushed note) or `""` when silent.
---@param repo string working-tree directory
---@param target string release target
---@param opts table|nil {gh_bin: string, cargo_bin: string, curl_bin: string, publish: string, run: function}
---@return {ok:boolean, message:string}
function release_crate.cmd_ship(repo, target, opts)
  opts = opts or {}
  local gh_bin = opts.gh_bin or getenv("GH_BIN", "gh")
  local cargo_bin = opts.cargo_bin or getenv("CARGO_BIN", "cargo")
  local curl_bin = opts.curl_bin or getenv("CURL_BIN", "curl")
  local publish = opts.publish or getenv("PUBLISH", "0")
  local registry = getenv("REGISTRY_API", "https://crates.io/api/v1")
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
    return refuse("gh not found on PATH (ship opens no PR but still needs gh)")
  end
  local crates, crates_err = release_crate.crates_for(target)
  if crates == nil then
    return refuse(crates_err)
  end
  local to_tag = {}
  for _, crate in ipairs(crates) do
    local manifest = release_crate.manifest_of(crate)
    local changelog = release_crate.changelog_of(crate)
    local manifest_ok, manifest_text = pcall(fs.read, path.join(repo, manifest))
    local version = nil
    if manifest_ok then
      version = release_crate.manifest_version(manifest_text)
    end
    if version == nil or version:match("^%d.*%.%d.*%.%d.*$") == nil then
      return refuse(manifest .. " version '" .. tostring(version or "") .. "' is not a version (release via 'prepare' first)")
    end
    local changelog_ok, changelog_text = pcall(fs.read, path.join(repo, changelog))
    if changelog_ok and release_crate.has_unreleased_entry(changelog_text) then
      return refuse(changelog .. " still has Unreleased entries (release via 'prepare' first)")
    end
    if not changelog_ok or changelog_text:find("## [" .. version .. "]", 1, true) == nil then
      return refuse(changelog .. " has no '## [" .. version .. "]' section (release via 'prepare' first)")
    end
    local tag = release_crate.tag_of(crate, version)
    local local_ok, _ = git(repo, run, { "rev-parse", "--verify", "--quiet", "refs/tags/" .. tag })
    if local_ok then
      -- A previous ship may have pushed this tag and stopped before
      -- publish: accept it only when it names this commit, locally and on
      -- origin. Anything else is someone else's tag on this name.
      local _, at_tag = git(repo, run, { "rev-list", "-n", "1", tag })
      local _, head = git(repo, run, { "rev-parse", "HEAD" })
      if at_tag ~= head then
        return refuse("local tag " .. tag .. " points at another commit (not this release)")
      end
      local _, origin_out = git(repo, run, { "ls-remote", "--tags", "origin", tag })
      local _, local_hash = git(repo, run, { "rev-parse", "--verify", "--quiet", "refs/tags/" .. tag })
      if (origin_out:match("^(%S+)") or "") ~= local_hash then
        return refuse("tag " .. tag .. " exists locally but not on origin at this commit")
      end
    else
      local _, remote = git(repo, run, { "ls-remote", "--tags", "origin", tag })
      if remote ~= "" then
        return refuse("tag " .. tag .. " already exists on origin")
      end
      to_tag[#to_tag + 1] = crate
    end
  end
  local started_at = os.date("!%Y-%m-%dT%H:%M:%SZ")
  local pushed_cli = false
  for _, crate in ipairs(to_tag) do
    local version = release_crate.manifest_version(fs.read(path.join(repo, release_crate.manifest_of(crate))))
    local tag = release_crate.tag_of(crate, version)
    pcall(run, { "git", "-C", repo, "tag", "-a", tag, "-m", crate .. " " .. version })
    local push_ok, pushed = pcall(run, { "git", "-C", repo, "push", "-q", "origin", tag })
    if not push_ok or pushed == nil or pushed.status ~= 0 then
      return refuse("git push of " .. tag .. " failed (push tags one at a time; GitHub creates no event when more than three tags are pushed at once)")
    end
    if crate == CLI then
      pushed_cli = true
    end
  end
  local notes = {}
  if pushed_cli then
    local cli_version = release_crate.manifest_version(fs.read(path.join(repo, release_crate.manifest_of(CLI))))
    local waited = release_crate.wait_release(release_crate.tag_of(CLI, cli_version), started_at, {
      gh_bin = gh_bin,
      run = run,
    })
    if not waited.ok then
      return waited
    end
    notes[#notes + 1] = waited.message
  end
  if #to_tag == 0 and publish ~= "1" then
    return refuse("every tag is already pushed; re-run with PUBLISH=1 to publish to crates.io")
  end
  if publish == "1" then
    for _, crate in ipairs(crates) do
      local version = release_crate.manifest_version(fs.read(path.join(repo, release_crate.manifest_of(crate))))
      local pub_ok, published = pcall(run, { cargo_bin, "publish", "-p", crate })
      if not pub_ok or published == nil or published.status ~= 0 then
        return refuse("cargo publish -p " .. crate .. " " .. version .. " failed")
      end
      -- The version API answers 200 with a stable JSON body. The /download
      -- URL 302-redirects to the CDN (and the API 403s clients with no
      -- user-agent), so checking either without -L/-A fails on a live crate.
      local url = registry .. "/crates/" .. crate .. "/" .. version
      local curl_ok, checked = pcall(run, {
        curl_bin,
        "-s",
        "-A",
        "agentstacks-release-check",
        "-o",
        "/dev/null",
        "-w",
        "%{http_code}",
        url,
      })
      local code = ""
      if curl_ok and checked ~= nil then
        code = trimmed(checked.stdout)
      end
      if code ~= "200" then
        return refuse(crate .. " " .. version .. " not visible on crates.io yet (HTTP " .. code .. "); re-run ship after it settles")
      end
    end
  else
    notes[#notes + 1] = "Tags pushed; publish skipped. Re-run with PUBLISH=1 to cargo publish + verify."
  end
  return { ok = true, message = table.concat(notes, "\n") }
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

--- The usage refusal body (`release-crate.sh:393` before the rename).
---@return string
local function usage()
  return "release-crate: usage: release-crate.lua [--dry-run] (prepare|ship) TARGET [VERSION] | --self-test"
end

--- The `--self-test` flow: the shell `run_self_test` cases
--- (`release-crate.sh:266-379`) against throwaway fixture repos, with an
--- injected `run` harness standing in for `gh`/`cargo`/`curl`/`sleep`
--- (the confined test policy grants no subprocess beyond `git`, so stub
--- executables could not run — the same harness-not-stubs shape the unit
--- tests use). `git` calls go to the real binary against a fixture repo
--- with a local bare `origin`; `PUBLISH` rides the real environment, like
--- production. Prints one `ok:`/`FAIL:` line per case plus the
--- `self-test failures: <n>` tally, and returns the failure count.
--- The `--self-test-tag` probe has no counterpart: the tests call `tag_of`
--- directly. Only runs trusted: it spawns `git` and rewrites `PUBLISH`.
---@return integer failure count
function release_crate.self_test()
  local fails = 0
  local function check(name, passed)
    if passed then
      stdio.write("ok: " .. name .. "\n")
    else
      stdio.write("FAIL: " .. name .. "\n")
      fails = fails + 1
    end
  end
  check("tag_of lib", release_crate.tag_of("agentstacks", "1.2.0") == "agentstacks-v1.2.0")
  check("tag_of cli", release_crate.tag_of("agentstacks-cli", "1.2.0") == "agentstacks-cli-v1.2.0")
  -- Fixture workspace mirroring the shell self-test seed (`:306-321`):
  -- a bare `origin`, both crates at `1.2.0` with a contentful
  -- `## [Unreleased]` section, main pushed.
  local dir = fs.tempdir()
  local upstream = fs.tempdir()
  local calls = {}
  local function run(argv)
    calls[#calls + 1] = table.concat(argv, " ")
    if argv[1] == "git" then
      local ok, result = pcall(proc.run, argv)
      assert(ok, "self-test git failed to run: " .. table.concat(argv, " "))
      return result
    end
    if argv[2] == "run" and argv[3] == "list" then
      if table.concat(argv, " "):find("agentstacks-cli-v", 1, true) ~= nil then
        return { status = 0, stdout = '[{"databaseId": 123}]', stderr = "" }
      end
      return { status = 0, stdout = "", stderr = "" }
    end
    if argv[2] == "run" and argv[3] == "watch" then
      return { status = 0, stdout = "", stderr = "" }
    end
    if argv[1] == "curl" then
      for _, word in ipairs(argv) do
        if word:find("/download", 1, true) ~= nil then
          return { status = 0, stdout = "302", stderr = "" }
        end
      end
      return { status = 0, stdout = "200", stderr = "" }
    end
    return { status = 0, stdout = "", stderr = "" }
  end
  local function git_here(args)
    local full = { "git", "-C", dir }
    for _, value in ipairs(args) do
      full[#full + 1] = value
    end
    local ok, result = pcall(proc.run, full)
    assert(ok and result ~= nil and result.status == 0, "self-test git failed in " .. dir)
    return (result.stdout or ""):gsub("%s+$", "")
  end
  local function put(rel, content)
    local full = path.join(dir, rel)
    fs.mkdir(path.dirname(full))
    fs.write(full, content)
  end
  local function logged()
    return table.concat(calls, "\n")
  end
  git_here({ "init", "-q", "-b", "main" })
  git_here({ "config", "user.email", "crate@test" })
  git_here({ "config", "user.name", "crate" })
  do
    local ok, result = pcall(proc.run, { "git", "init", "-q", "-b", "main", "--bare", upstream })
    assert(ok and result.status == 0, "self-test bare upstream init failed")
  end
  git_here({ "remote", "add", "origin", upstream })
  put("Cargo.toml", '[workspace]\nmembers = ["crates/agentstacks", "crates/agentstacks-cli"]\n[workspace.dependencies]\nagentstacks = { path = "crates/agentstacks", version = "1.2.0" }\n')
  for _, crate in ipairs({ "agentstacks", "agentstacks-cli" }) do
    put("crates/" .. crate .. "/Cargo.toml", '[package]\nname = "' .. crate .. '"\nversion = "1.2.0"\n')
    put("crates/" .. crate .. "/CHANGELOG.md", "# Changelog\n\n## [Unreleased]\n\n### Added\n\n- Test entry.\n")
  end
  git_here({ "add", "-A" })
  git_here({ "-c", "user.email=crate@test", "-c", "user.name=crate", "commit", "-qm", "init" })
  git_here({ "push", "-q", "origin", "main" })
  local opts = { gh_bin = "gh", cargo_bin = "cargo", curl_bin = "curl", run = run }
  -- Prepare ships the PR via the harness gh; then ship tags via the local
  -- remote (shell `:327-340`).
  local prepared = release_crate.cmd_prepare(dir, "all", "1.3.0", opts)
  check("prepare all", prepared.ok == true)
  check("prepare opened PR", logged():find("pr create", 1, true) ~= nil)
  check("prepare branch", git_here({ "rev-parse", "--abbrev-ref", "HEAD" }) == "release/all-1.3.0")
  local lib_manifest_ok, lib_manifest = pcall(fs.read, path.join(dir, "crates/agentstacks/Cargo.toml"))
  check(
    "lib bumped",
    lib_manifest_ok and release_crate.manifest_version(lib_manifest) == "1.3.0"
  )
  local root_ok, root = pcall(fs.read, path.join(dir, "Cargo.toml"))
  check(
    "workspace dep synced",
    root_ok and root:find('agentstacks = { path = "crates/agentstacks", version = "1.3.0" }', 1, true) ~= nil
  )
  local log_ok, cli_log = pcall(fs.read, path.join(dir, "crates/agentstacks-cli/CHANGELOG.md"))
  check(
    "changelog dated",
    log_ok and cli_log:find("## [1.3.0] - " .. os.date("%F"), 1, true) ~= nil
  )
  git_here({ "checkout", "-q", "main" })
  git_here({ "merge", "-q", "--ff-only", "release/all-1.3.0" })
  git_here({ "push", "-q", "origin", "main" })
  local publish_was = getenv("PUBLISH", "0")
  env.set("PUBLISH", "1")
  local shipped = release_crate.cmd_ship(dir, "all", opts)
  check("ship all", shipped.ok == true)
  local function tag_here(tag)
    local ok, result = pcall(proc.run, { "git", "-C", dir, "rev-parse", "-q", "--verify", "refs/tags/" .. tag })
    return ok and result.status == 0
  end
  check("lib tag", tag_here("agentstacks-v1.3.0"))
  check("cli tag", tag_here("agentstacks-cli-v1.3.0"))
  check("cargo publish called", logged():find("cargo publish", 1, true) ~= nil)
  check("index check hits version API", logged():find("/crates/agentstacks/1.3.0", 1, true) ~= nil)
  check("index check avoids /download URL", logged():find("/download", 1, true) == nil)
  check("release workflow watched", logged():find("run watch", 1, true) ~= nil)
  env.set("PUBLISH", "0")
  local reshipped = release_crate.cmd_ship(dir, "all", opts)
  check("re-ship refused", reshipped.ok == false)
  -- Split flow: tags went out in the earlier ship; a later PUBLISH=1 ship
  -- skips the mint and the wait and publishes (shell `:367-375`).
  env.set("PUBLISH", "1")
  local split = release_crate.cmd_ship(dir, "all", opts)
  check("split-flow publish", split.ok == true)
  env.set("PUBLISH", publish_was)
  stdio.write("self-test failures: " .. tostring(fails) .. "\n")
  return fails
end

--- The `--dry-run` / `prepare` / `ship` / `--self-test` entry. `--dry-run`
--- is a flag only: it prints `dry-run: <rest...>` and exits 0 with zero
--- side effects (`release-crate.sh:381-389`); there is no `DRY_RUN` env for
--- this script. Exit codes: 0 prepared/shipped (or dry run), 1 refusal or
--- usage — the shell `fail` defaults to 1 and the crate usage at `:393`
--- passes no code.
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
  if args[index] == "ship" then
    local target = args[index + 1]
    if target == nil or target == "" then
      stdio.error(usage() .. "\n")
      quit(1)
      return
    end
    local verdict = release_crate.cmd_ship(".", target, {})
    if not verdict.ok then
      stdio.error(verdict.message .. "\n")
      quit(1)
      return
    end
    if verdict.message ~= "" then
      stdio.write(verdict.message .. "\n")
    end
    quit(0)
    return
  end
  if args[index] == "--self-test" then
    local fails = release_crate.self_test()
    if fails ~= 0 then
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
