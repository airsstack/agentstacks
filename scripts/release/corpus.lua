-- Corpus fetch: clones the pinned third-party plugin corpus into a
-- destination directory, ported from `scripts/corpus-fetch.sh`.
--
-- The verdict core (`parse_manifest`, `fetch_record`) is pure logic over
-- injected inputs plus an injected `io` facade, so `corpus_test.lua` covers
-- every guard with fakes and no network. `run` gathers those same inputs
-- from live disk through the `airsstack` adapter and reuses `fetch_record`
-- unchanged; `main` maps the CLI to exit codes (0 clean, 1 failure,
-- 2 usage). `require` callers get the table without running the entry (the
-- `suggest.lua:46-61` guard below).
--
-- Like the shell, the only network touch is the per-record `git fetch`
-- against the manifest's pinned SHAs; a row that fails it is reported
-- unfetchable, never repinned.

local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc
local stdio = airsstack.stdio

local corpus = {}

--- The repository count the shell hardcodes as `total`, and the same count
--- `crates/claudevs/tests/corpus.rs` asserts the real manifest carries.
--- Ports `total=13` (`corpus-fetch.sh:120`): derived from the manifest is
--- forbidden — it would let a drift shrink both sides and pass at 0 == 0.
corpus.MANIFEST_TOTAL = 13

--- Marks an unused-but-reserved parameter as intentionally kept (the
--- `manifest_path` error-context slot of `parse_manifest`).
---@param ... any
local function void(...)
  return ...
end

--- The value between the first pair of `"` on `line`, or nil when the line
--- holds none. Mirrors `awk -F'"'`: `$2` is the text between the first and
--- second quote, or the tail when the closing quote is missing.
---@param line string one manifest line
---@return string|nil
local function field_value(line)
  local first = line:find('"', 1, true)
  if first == nil then
    return nil
  end
  local second = line:find('"', first + 1, true)
  if second == nil then
    return line:sub(first + 1)
  end
  return line:sub(first + 1, second - 1)
end

--- Parses the manifest into records plus the declared table count. Ports the
--- awk pass (`corpus-fetch.sh:44-47`): the `name`/`url`/`sha` patterns anchor
--- at column zero (an indented key matches nothing), a record is emitted the
--- moment a `sha` line is seen (a reordered table emits empty fields), and
--- `name`/`url` carry over between emits (no reset — a later table reuses
--- the earlier values, exactly as the awk variables do). This is
--- deliberately not a TOML parse.
---@param content string manifest text
---@param manifest_path string manifest path, reserved for error context
---@return {name:string, url:string, sha:string}[] records in emit order
---@return integer declared count of `[[repo]]` tables
function corpus.parse_manifest(content, manifest_path)
  void(manifest_path)
  local records = {}
  local declared = 0
  local name = ""
  local url = ""
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    if line == "[[repo]]" then
      declared = declared + 1
    elseif line:sub(1, 8) == 'name = "' then
      name = field_value(line) or ""
    elseif line:sub(1, 7) == 'url = "' then
      url = field_value(line) or ""
    elseif line:sub(1, 7) == 'sha = "' then
      records[#records + 1] = { name = name, url = url, sha = field_value(line) or "" }
    end
  end
  return records, declared
end

--- Runs one `git` argv through the injected runner, raising loudly when the
--- setup step itself fails. Ports `set -eu` (`corpus-fetch.sh:27`): an
--- `init`, `remote add` or `checkout` failure ends the run rather than
--- degrading into a silent mis-clone. Only the `fetch` outcome is a verdict
--- (fetched vs unfetchable), never an error.
---@param io table injected facade carrying `git`
---@param argv string[] command, executable first
---@param what string step name for the failure message
---@return table the `proc.run` result
local function git_setup(io, argv, what)
  local result = io.git(argv)
  if result == nil or result.status ~= 0 then
    error("corpus-fetch: " .. what .. " failed", 0)
  end
  return result
end

--- One manifest record: guard, cache check, clone/fetch/unfetchable.
--- Ports the loop body (`corpus-fetch.sh:49-103`): `mkdir -p` first, then
--- the malformed-record guard BEFORE any `rm -rf` (`corpus-fetch.sh:70-86`),
--- the `.git`-at-sha cache short-circuit (`corpus-fetch.sh:80-84`), else
--- remove, re-init, fetch (`corpus-fetch.sh:86-94`) — success checks out and
--- logs `fetched`, failure removes the dir and logs the row unfetchable
--- (`corpus-fetch.sh:98-102`), never repinning the manifest.
---@param record {name:string, url:string, sha:string} one emitted record
---@param dest string destination directory
---@param io table injected facade (`mkdir_p`, `exists`, `rm_rf`, `git`, `write`, `append`, `emit_out`, `emit_err`)
---@param manifest_path string|nil manifest path naming the rejection (run always supplies it)
---@return string "ok" | "fetched" | "unfetchable" | "malformed"
function corpus.fetch_record(record, dest, io, manifest_path)
  local name = record.name or ""
  local url = record.url or ""
  local sha = record.sha or ""
  local slug = name:gsub("/", "_")
  io.mkdir_p(dest)
  if name == "" or url == "" or sha == "" or slug == "" or slug == "." or slug == ".." then
    io.emit_err(
      string.format(
        "corpus-fetch: malformed manifest record (name=%s url=%s sha=%s slug=%s) in %s — every [[repo]] table must carry a non-empty name, url and sha, in that order\n",
        name,
        url,
        sha,
        slug,
        manifest_path or "?"
      )
    )
    io.write(dest .. "/.malformed", "")
    return "malformed"
  end
  local repo = dest .. "/" .. slug
  if io.exists(repo .. "/.git") then
    local ok, result = pcall(io.git, { "git", "-C", repo, "rev-parse", "HEAD" })
    if ok and result ~= nil and result.status == 0 and (result.stdout or ""):gsub("%s+$", "") == sha then
      io.emit_out("ok    " .. name .. " @ " .. sha .. "\n")
      io.append(dest .. "/.fetch-log", name .. "\n")
      return "ok"
    end
  end
  io.rm_rf(repo)
  io.mkdir_p(repo)
  git_setup(io, { "git", "-C", repo, "init", "-q" }, "git init")
  git_setup(io, { "git", "-C", repo, "remote", "add", "origin", url }, "git remote add")
  local fetched = io.git({ "git", "-C", repo, "fetch", "-q", "--depth", "1", "origin", sha })
  if fetched ~= nil and fetched.status == 0 then
    git_setup(io, { "git", "-C", repo, "checkout", "-q", "FETCH_HEAD" }, "git checkout")
    io.emit_out("fetched " .. name .. " @ " .. sha .. "\n")
    io.append(dest .. "/.fetch-log", name .. "\n")
    return "fetched"
  end
  io.emit_err("UNFETCHABLE " .. name .. " @ " .. sha .. " (deleted, private, or force-pushed)\n")
  io.rm_rf(repo)
  io.append(dest .. "/.fetch-log", name .. "\n")
  io.append(dest .. "/.unfetchable", slug .. "\n")
  return "unfetchable"
end

--- Counts newline-terminated lines, the Lua equivalent of the shell's
--- `wc -l < "$log"` (`corpus-fetch.sh:123`).
---@param text string log bytes
---@return integer
local function count_lines(text)
  local count = 0
  for _ in text:gmatch("\n") do
    count = count + 1
  end
  return count
end

--- Removes `target` whether it is a file, an empty dir, or a checkout tree.
--- `fs.remove_dir` recurses; `fs.remove` covers plain files; both refuse
--- nothing load-bearing, mirroring `rm -rf`/`rm -f`.
---@param target string path to remove
local function rm_rf(target)
  if pcall(fs.remove_dir, target) then
    return
  end
  pcall(fs.remove, target)
end

--- The live `io` facade over `airsstack`: disk through `fs`, git through
--- `proc`, verdict lines through `stdio`.
---@return table
local function live_io()
  return {
    read = function(target)
      return fs.read(target)
    end,
    write = function(target, content)
      fs.write(target, content)
    end,
    append = function(target, content)
      fs.append(target, content)
    end,
    exists = function(target)
      return fs.exists(target)
    end,
    mkdir_p = function(target)
      fs.mkdir(target)
    end,
    rm_rf = rm_rf,
    git = function(argv)
      return proc.run(argv)
    end,
    emit_out = function(line)
      stdio.write(line)
    end,
    emit_err = function(line)
      stdio.error(line)
    end,
  }
end

--- The whole fetch. Ports the driver (`corpus-fetch.sh:27-128`): stale
--- markers are removed FIRST (`corpus-fetch.sh:38`), the manifest is read
--- via `fs.read`, each record runs `fetch_record` (a malformed record stops
--- the loop but keeps prior log lines, like the shell's `exit 1` out of the
--- subshell), a left `.malformed` marker fails the run (`corpus-fetch.sh:108`),
--- and the fetch-log accounting compares the logged count against the
--- hardcoded total (`corpus-fetch.sh:120-127`).
---@param manifest_path string manifest path (default the repo corpus manifest)
---@param dest string destination directory (default `target/corpus`)
---@param io table|nil injected facade; the live `airsstack` adapter when omitted
---@return integer 0 fully-accounted run, 1 malformed record or accounting shortfall
function corpus.run(manifest_path, dest, io)
  io = io or live_io()
  local log_path = dest .. "/.fetch-log"
  local unfetchable_path = dest .. "/.unfetchable"
  local malformed_path = dest .. "/.malformed"
  io.rm_rf(log_path)
  io.rm_rf(unfetchable_path)
  io.rm_rf(malformed_path)
  local read_ok, content = pcall(io.read, manifest_path)
  if not read_ok then
    local reason = tostring(content):match("([^\n]*)") or ""
    io.emit_err("corpus-fetch: cannot read manifest " .. manifest_path .. ": " .. reason .. "\n")
    return 1
  end
  local records = corpus.parse_manifest(content, manifest_path)
  for _, record in ipairs(records) do
    if corpus.fetch_record(record, dest, io, manifest_path) == "malformed" then
      break
    end
  end
  if io.exists(malformed_path) then
    return 1
  end
  local logged = 0
  local log_ok, log_content = pcall(io.read, log_path)
  if log_ok and log_content ~= nil then
    logged = count_lines(log_content)
  end
  if logged ~= corpus.MANIFEST_TOTAL then
    io.emit_err(
      string.format(
        "corpus-fetch: manifest names %d repositories, accounted for %d — some entry was neither cloned, cached, nor recorded unfetchable\n",
        corpus.MANIFEST_TOTAL,
        logged
      )
    )
    return 1
  end
  return 0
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
  error("corpus fetch failed", 0)
end

--- The `[manifest] [dest]` entry. Exit codes: 0 fully-accounted run,
--- 1 malformed record, unreadable manifest, or accounting shortfall;
--- 2 usage.
---@param args string[] arguments after the script name
local function main(args)
  if #args > 2 then
    stdio.error("usage: corpus.lua [manifest] [dest]\n")
    quit(2)
    return
  end
  local code = corpus.run(
    args[1] or "crates/claudevs/tests/corpus/corpus.toml",
    args[2] or "target/corpus"
  )
  quit(code)
end

if arg ~= nil and arg[0] ~= nil and arg[0]:sub(-#"corpus.lua") == "corpus.lua" then
  local rest = {}
  for index = 1, #arg do
    rest[#rest + 1] = arg[index]
  end
  main(rest)
end

return corpus
