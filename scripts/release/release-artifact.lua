-- Release one artifact stream: local preflight, workflow dispatch and
-- run-watch, ported from `scripts/release-artifact.sh`.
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
    or artifact == "guideline-go"
end

--- The manifest path for an artifact, or nil when unknown
--- (`release-artifact.sh:34-46`).
---@param artifact string artifact name
---@return string|nil
function release_artifact.manifest_for(artifact)
  if artifact == "core" or artifact == "sdlc" or artifact == "journal" or artifact == "guideline-rust" or artifact == "guideline-python" or artifact == "guideline-go" then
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
--- otherwise (message goes to stdout; empty on the non-dry-run path, where
--- `release` plugs dispatch and watch in). `out` holds stdout note lines
--- (suggestion), `err` stderr note lines (dry-run note, offline warning),
--- each already carrying its `release-artifact: ` prefix, in shell print
--- order.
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
  -- Non-dry-run success carries the empty message `release` keys the
  -- dispatch and run-watch flow off (shell: falls through to the `gh`
  -- section, `release-artifact.sh:252-264`).
  return done("")
end

--- The exact `run list` selector the shell passes
--- (`release-artifact.sh:260`). Kept verbatim, with `started_at`
--- interpolated, so a faithful `gh` — or the self-test stub, which applies
--- it with the real `jq` exactly like `gh` would — selects the fresh `main`
--- run; the id is then read back out of the output in Lua.
---@param started_at string UTC instant the dispatch started
---@return string
local function run_list_filter(started_at)
  return '[.[] | select(.headBranch == "main" and .createdAt >= "'
    .. started_at
    .. '")] | first | .databaseId // empty'
end

--- The first run id in `run list` output: the `databaseId` field of the
--- selected row, or — when the caller already applied the `--jq` filter, as
--- `gh` and the faithful stub do — the bare id the output holds. Empty when
--- there is nothing to watch yet.
---@param output string stdout of `gh run list`
---@return string
local function extract_run_id(output)
  return output:match('"databaseId"%s*:%s*(%d+)') or output:match("(%d+)") or ""
end

--- Triggers the release workflow for one artifact. Returns the preflight
--- result shape (`ok`, `message`, `out`, `err`; no notes of its own).
--- `opts.gh_bin` defaults to `gh`; `opts.run` defaults to `proc.run` and,
--- when injected (the unit harness standing in for the binary), the PATH
--- check is the harness's business and is skipped — the refusal case covers
--- the check through the real resolver without spawning anything.
---@param artifact string artifact name
---@param version string release version
---@param opts table|nil {gh_bin: string, run: function}
---@return {ok:boolean, message:string, out:string[], err:string[]}
function release_artifact.dispatch(artifact, version, opts)
  opts = opts or {}
  local gh_bin = opts.gh_bin or "gh"
  local run = opts.run
  if run == nil then
    if not have_binary(gh_bin) then
      return { ok = false, message = "release-artifact: gh not found on PATH (install it to trigger the workflow)", out = {}, err = {} }
    end
    run = proc.run
  end
  local argv = {
    gh_bin,
    "workflow",
    "run",
    "release-artifact.yml",
    "--ref",
    "main",
    "-f",
    "artifact=" .. artifact,
    "-f",
    "version=" .. version,
  }
  local ok, result = pcall(run, argv)
  if not ok or result == nil or result.status ~= 0 then
    return { ok = false, message = "release-artifact: gh workflow run failed", out = {}, err = {} }
  end
  return { ok = true, message = "", out = {}, err = {} }
end

--- Waits for the run the dispatch created and watches it to green. Polls
--- `run list` with the shell's budget — up to 20 attempts, one `sleep 3`
--- per attempt through the same runner — then `run watch --exit-status`.
--- A failed poll (or spawn) reads as "not yet", exactly like the shell's
--- `2>/dev/null` capture feeding the empty retry. The `watching run` note
--- lands in `out` even when the watch itself fails, because the shell echoes
--- it before running the watch.
---@param opts table|nil {gh_bin: string, run: function, started_at: string}
---@return {ok:boolean, message:string, out:string[], err:string[]}
function release_artifact.watch(opts)
  opts = opts or {}
  local gh_bin = opts.gh_bin or "gh"
  local run = opts.run or proc.run
  local started_at = opts.started_at
  if started_at == nil then
    started_at = os.date("!%Y-%m-%dT%H:%M:%SZ")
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
      "release-artifact.yml",
      "--branch",
      "main",
      "--limit",
      "5",
      "--json",
      "databaseId,createdAt,headBranch",
      "--jq",
      run_list_filter(started_at),
    })
    if ok and result ~= nil and result.status == 0 then
      run_id = extract_run_id(result.stdout or "")
    end
  end
  if run_id == "" then
    return { ok = false, message = "release-artifact: no workflow run found after dispatch", out = {}, err = {} }
  end
  local note = "release-artifact: watching run " .. run_id
  local wok, wresult = pcall(run, { gh_bin, "run", "watch", run_id, "--exit-status" })
  if not wok or wresult == nil or wresult.status ~= 0 then
    return { ok = false, message = "release-artifact: release workflow failed", out = { note }, err = {} }
  end
  return { ok = true, message = "", out = { note }, err = {} }
end

--- The full non-interactive flow: preflight, then — unless the preflight
--- already refused or verified (dry run) — dispatch and watch. Notes merge
--- in shell print order (suggestion, then the watching-run line).
---@param repo string working-tree directory
---@param artifact string artifact name
---@param version string release version
---@param opts table|nil preflight/dispatch/watch options
---@return {ok:boolean, message:string, out:string[], err:string[]}
function release_artifact.release(repo, artifact, version, opts)
  opts = opts or {}
  local pre = release_artifact.preflight(repo, artifact, version, opts)
  if not pre.ok or pre.message ~= "" then
    return pre
  end
  local dis = release_artifact.dispatch(artifact, version, opts)
  if not dis.ok then
    return { ok = false, message = dis.message, out = pre.out, err = pre.err }
  end
  local seen = release_artifact.watch(opts)
  local out = {}
  for _, line in ipairs(pre.out) do
    out[#out + 1] = line
  end
  for _, line in ipairs(seen.out) do
    out[#out + 1] = line
  end
  local err = {}
  for _, line in ipairs(pre.err) do
    err[#err + 1] = line
  end
  for _, line in ipairs(seen.err) do
    err[#err + 1] = line
  end
  return { ok = seen.ok, message = seen.message, out = out, err = err }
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

--- Single-quotes one shell word (`'` becomes `'"'"'`), for the `sh -c`
--- driver `self_test` runs each case through.
---@param word string one argument
---@return string
local function shquote(word)
  return "'" .. word:gsub("'", "'\"'\"'") .. "'"
end

--- The nine shell cases (`release-artifact.sh:59-188`) against fixture repos
--- and stub `gh` executables, driven through this script as a subprocess —
--- like the shell's `(cd "$dir" && "$SELF" ...)` — so exit codes and output
--- bytes are the real `main` wiring, including the `GH_BIN`/`GH_LOG` env
--- handling. Only runs trusted: it spawns `airsl`, `git`, `chmod` and the
--- stubs, and rewrites `PATH` for its children like the shell's `BINPATH`
--- fixture setup. Returns `passed, cases`; the tally mirrors the shell's
--- final line, nonzero unless all pass.
---@return integer, integer
function release_artifact.self_test()
  local airsl_full = proc.which("airsl") or "airsl"
  local git_full = proc.which("git") or "git"
  local sh_full = proc.which("sh") or "sh"
  local chmod_full = proc.which("chmod") or "chmod"
  local outer_path = getenv("PATH")
  if outer_path == "" then
    outer_path = "/usr/bin:/bin"
  end
  local self_path = nil
  if arg ~= nil then
    self_path = arg[0]
  end
  assert(self_path ~= nil and self_path ~= "", "self-test needs its own script path")
  if self_path:sub(1, 1) ~= "/" then
    self_path = fs.canonicalize(self_path)
  end
  local function dirname_of(exe)
    return exe:match("^(.*)/[^/]+$") or "/usr/bin"
  end
  local binpath = dirname_of(git_full) .. ":" .. dirname_of(airsl_full)
  local cases = 0
  local passed = 0
  local function fail_case(message)
    stdio.error("release-artifact self-test: " .. message .. "\n")
  end
  --- Runs this script in `dir`. `envars` override the per-case baseline
  --- (`AIRSL_BIN`/`GH_BIN`/`GH_LOG`/`PATH`, the shell's per-command env
  --- prefixes); returns `status` plus the combined output for assertions.
  ---@param dir string fixture repo
  ---@param envars table<string,string> per-case env overrides
  ---@param args string[] arguments after the script path
  ---@return {status:integer, combined:string}
  local function run_self(dir, envars, args)
    env.set("AIRSL_BIN", "airsl")
    env.set("GH_BIN", "gh")
    env.set("GH_LOG", "")
    env.set("PATH", outer_path)
    for name, value in pairs(envars) do
      env.set(name, value)
    end
    local command = "cd " .. shquote(dir) .. " && exec"
    local argv = { airsl_full, "run", "--policy", "trusted", self_path }
    for _, value in ipairs(args) do
      argv[#argv + 1] = value
    end
    for _, value in ipairs(argv) do
      command = command .. " " .. shquote(value)
    end
    local ok, result = pcall(proc.run, { sh_full, "-c", command })
    if not ok or result == nil then
      return { status = 1, combined = tostring(result) }
    end
    return { status = result.status, combined = (result.stdout or "") .. (result.stderr or "") }
  end
  --- Runs `git -C dir ...`, raising on failure.
  ---@param dir string fixture repo
  ---@param args string[] arguments after `-C <dir>`
  ---@return string trimmed stdout
  local function git_here(dir, args)
    local full = { git_full, "-C", dir }
    for _, value in ipairs(args) do
      full[#full + 1] = value
    end
    local ok, result = pcall(proc.run, full)
    assert(ok and result ~= nil and result.status == 0, "self-test git failed in " .. dir)
    return (result.stdout or ""):gsub("%s+$", "")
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
  local pack_101 = '[pack]\nname = "core"\nversion = "1.0.1"\napi = 1\ndescription = "d"\n'
  local log_101 = "# Changelog\n\n## 1.0.1\n\n- Fixed.\n"
  -- Case 1: a dirty tree is refused before anything else. The shell seeds
  -- nothing here — one untracked file, no commit.
  local dir = fs.tempdir()
  git_here(dir, { "init", "-q", "-b", "main" })
  git_here(dir, { "config", "user.email", "gate@test" })
  git_here(dir, { "config", "user.name", "gate" })
  put(dir, "untracked.txt", "x")
  cases = cases + 1
  local got = run_self(dir, {}, { "--dry-run", "core", "9.9.9" })
  if got.status ~= 0 then
    passed = passed + 1
  else
    fail_case("dirty tree accepted")
  end
  -- The rest need the clean one-pack repo, like the shell self-test seed.
  fs.remove(path.join(dir, "untracked.txt"))
  put(dir, "packs/core/pack.toml", pack_101)
  put(dir, "packs/core/CHANGELOG.md", log_101)
  git_here(dir, { "add", "-A" })
  git_here(dir, { "commit", "-qm", "seed" })
  -- Case 2: version mismatch is refused.
  cases = cases + 1
  got = run_self(dir, {}, { "--dry-run", "core", "9.9.9" })
  if got.status ~= 0 then
    passed = passed + 1
  else
    fail_case("version mismatch accepted")
  end
  -- Case 3: the existing tag is refused (tag the seed first).
  git_here(dir, { "tag", "-a", "packs-core-v1.0.1", "-m", "packs-core-v1.0.1" })
  cases = cases + 1
  got = run_self(dir, {}, { "--dry-run", "core", "1.0.1" })
  if got.status ~= 0 then
    passed = passed + 1
  else
    fail_case("existing tag accepted")
  end
  -- Case 4: a missing airsl is refused with the pointer.
  cases = cases + 1
  got = run_self(dir, { AIRSL_BIN = "no-such-airsl" }, { "--dry-run", "core", "1.0.2" })
  if got.combined:find("not found on PATH (install it to run the release checks)", 1, true) ~= nil then
    passed = passed + 1
  else
    fail_case("airsl refusal missing: " .. got.combined)
  end
  -- Case 5: the version matches but the changelog has no entry.
  put(dir, "packs/core/pack.toml", pack_101:gsub('"1.0.1"', '"1.0.2"', 1))
  git_here(dir, { "add", "-A" })
  git_here(dir, { "commit", "-qm", "bump" })
  cases = cases + 1
  got = run_self(dir, {}, { "--dry-run", "core", "1.0.2" })
  if got.combined:find("no '## 1.0.2' entry", 1, true) ~= nil then
    passed = passed + 1
  else
    fail_case("refuses_missing_entry failed: " .. got.combined)
  end
  git_here(dir, { "reset", "-q", "--hard", "HEAD~1" })
  -- Case 6: a clean dry run verifies and stops before the workflow.
  git_here(dir, { "tag", "-d", "packs-core-v1.0.1" })
  cases = cases + 1
  got = run_self(dir, { GH_BIN = "false" }, { "--dry-run", "core", "1.0.1" })
  if got.combined:find("dry run: verified", 1, true) ~= nil then
    passed = passed + 1
  else
    fail_case("dry run failed: " .. got.combined)
  end
  --- Writes `content` as an executable stub, returns its path.
  ---@param content string stub body
  ---@return string, string stub path and its log path
  local function stub_gh(content)
    local stubdir = fs.tempdir()
    local stub = path.join(stubdir, "gh-stub")
    fs.write(stub, content)
    local ok, result = pcall(proc.run, { chmod_full, "+x", stub })
    assert(ok and result ~= nil and result.status == 0, "self-test chmod failed")
    return stub, path.join(stubdir, "gh.log")
  end
  local fixture_env = function(stub, log)
    return { GH_LOG = log, GH_BIN = stub, PATH = binpath .. ":/usr/bin:/bin" }
  end
  -- Case 7: a mismatched version never reaches gh (logging stub, no log).
  cases = cases + 1
  local stub, log = stub_gh('#!/bin/sh\necho "$@" >> "$GH_LOG"\nexit 0\n')
  got = run_self(dir, fixture_env(stub, log), { "core", "9.9.9" })
  if got.status ~= 0 and not fs.exists(log) then
    passed = passed + 1
  else
    fail_case("dispatch_rejects_version_mismatch failed: " .. got.combined)
  end
  -- Case 8: a failing dispatch stops before watching.
  cases = cases + 1
  stub, log = stub_gh('#!/bin/sh\necho "$@" >> "$GH_LOG"\ncase "$1 $2" in "workflow run") exit 1;; *) exit 0;; esac\n')
  got = run_self(dir, fixture_env(stub, log), { "core", "1.0.1" })
  local logged = ""
  local log_ok, log_text = pcall(fs.read, log)
  if log_ok and log_text ~= nil then
    logged = log_text
  end
  if got.status ~= 0 and logged:find("workflow run", 1, true) ~= nil and logged:find("run watch", 1, true) == nil then
    passed = passed + 1
  else
    fail_case("refuses_failed_dispatch failed: " .. got.combined)
  end
  -- Case 9: a successful dispatch resolves the run id and watches it. The
  -- stub emulates gh faithfully: `run list` applies the caller's `--jq`
  -- filter with the real jq, exactly like gh would.
  cases = cases + 1
  stub, log = stub_gh(([[
#!/bin/sh
echo "$@" >> "$GH_LOG"
if [ "$1 $2" = "workflow run" ]; then
  exit 0
fi
if [ "$1 $2" = "run list" ]; then
  runs='[{"createdAt": "2999-01-01T00:00:00Z", "databaseId": 123, "headBranch": "main"}]'
  expr=""
  prev=""
  for arg in "$@"; do
    if [ "$prev" = "--jq" ] || [ "$prev" = "-q" ]; then expr="$arg"; fi
    prev="$arg"
  done
  printf '%s' "$runs" | jq -r "$expr"
  exit $?
fi
if [ "$1 $2" = "run watch" ]; then
  test "$3" = "123"
  exit $?
fi
exit 0
]]):gsub("^\n", ""))
  got = run_self(dir, fixture_env(stub, log), { "core", "1.0.1" })
  log_ok, log_text = pcall(fs.read, log)
  if log_ok and log_text ~= nil then
    logged = log_text
  else
    logged = ""
  end
  if got.status == 0 and logged:find("run watch 123", 1, true) ~= nil then
    passed = passed + 1
  else
    fail_case("watch path failed: " .. got.combined)
  end
  stdio.write("release-artifact: " .. tostring(passed) .. "/" .. tostring(cases) .. " self-test cases passed\n")
  return passed, cases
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
--- `--self-test` runs the nine shell cases against fixture repos and stub
--- executables instead of releasing anything.
---@param args string[] arguments after the script name
local function main(args)
  local dry_run = false
  local index = 1
  if args[1] == "--dry-run" then
    dry_run = true
    index = 2
  end
  if args[index] == "--self-test" then
    local passed, cases = release_artifact.self_test()
    if passed ~= cases then
      quit(1)
      return
    end
    quit(0)
    return
  end
  if getenv("DRY_RUN") == "1" then
    dry_run = true
  end
  local airsl_bin = getenv("AIRSL_BIN")
  if airsl_bin == "" then
    airsl_bin = "airsl"
  end
  local gh_bin = getenv("GH_BIN")
  if gh_bin == "" then
    gh_bin = "gh"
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
  local result =
    release_artifact.release(".", rest[1], rest[2], { dry_run = dry_run, airsl_bin = airsl_bin, gh_bin = gh_bin })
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
