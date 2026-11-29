-- Corpus-fetch guard parity: Lua ports of every `crates/claudevs/tests/fetch.rs`
-- guard, mirroring each 1:1. No network: every origin that would fetch is an
-- unreachable `file://` URL that was never created, and `git` is an injected
-- fake whose fetch always fails — the same shape the Rust tests use.
--
-- Pure tests, no grants needed; the canonical gate still runs them as:
--
--   airsl test --policy confined --allow-read / --allow-write "${TMPDIR:-/tmp}" --allow-exec git scripts/release

local corpus = require("corpus")

--- Forty decimal digits: non-empty and sha-shaped, unique per index.
---@param index integer
---@return string
local function sha(index)
  return string.format("%040d", index)
end

--- An origin that can never answer: a `file://` URL never created.
---@param index integer
---@return string
local function unreachable(index)
  return "file:///no-such-origin-" .. tostring(index) .. ".git"
end

--- One well-formed `[[repo]]` table, like the shell's generator shape.
---@param index integer
---@return string
local function record(index)
  return '[[repo]]\nname = "owner/repo-'
    .. tostring(index)
    .. '"\nurl = "'
    .. unreachable(index)
    .. '"\nsha = "'
    .. sha(index)
    .. '"\n'
end

--- The same table with indented keys: valid TOML the anchored extraction
--- misses, like `fetch.rs:record_the_extraction_misses`.
---@param index integer
---@return string
local function missed_record(index)
  local table_text = "[[repo]]\n"
  for line in (record(index) .. "\n"):gmatch("([^\n]*)\n") do
    if line ~= "[[repo]]" and line ~= "" then
      table_text = table_text .. "  " .. line .. "\n"
    end
  end
  return table_text
end

--- Injected `io` facade over in-memory files plus a fake `git`: `fetch`
--- always fails (unreachable origins), `rev-parse` answers from `heads`.
---@return table io, table state
local function fake_io()
  local state = { files = {}, dirs = {}, out = {}, err = {}, git_calls = {}, heads = {} }
  local io = {}
  function io.read(path)
    local content = state.files[path]
    if content == nil then
      error("corpus test: no such file: " .. path, 0)
    end
    return content
  end
  function io.write(path, content)
    state.files[path] = content
  end
  function io.append(path, content)
    state.files[path] = (state.files[path] or "") .. content
  end
  function io.exists(path)
    return state.files[path] ~= nil or state.dirs[path] ~= nil
  end
  function io.mkdir_p(path)
    state.dirs[path] = true
  end
  function io.rm_rf(path)
    state.files[path] = nil
    state.dirs[path] = nil
    local prefix = path .. "/"
    for name, _ in pairs(state.files) do
      if name:sub(1, #prefix) == prefix then
        state.files[name] = nil
      end
    end
    for name, _ in pairs(state.dirs) do
      if name:sub(1, #prefix) == prefix then
        state.dirs[name] = nil
      end
    end
  end
  function io.git(argv)
    state.git_calls[#state.git_calls + 1] = argv
    local repo = argv[3]
    local verb = argv[4]
    if verb == "rev-parse" then
      local head = state.heads[repo]
      if head ~= nil then
        return { status = 0, stdout = head .. "\n", stderr = "" }
      end
      return { status = 128, stdout = "", stderr = "" }
    end
    if verb == "fetch" then
      return { status = 128, stdout = "", stderr = "" }
    end
    return { status = 0, stdout = "", stderr = "" }
  end
  function io.emit_out(line)
    state.out[#state.out + 1] = line
  end
  function io.emit_err(line)
    state.err[#state.err + 1] = line
  end
  return io, state
end

--- Whether any recorded `git` call ran `verb`.
---@param state table
---@param verb string
---@return boolean
local function git_ran(state, verb)
  for _, argv in ipairs(state.git_calls) do
    if argv[4] == verb then
      return true
    end
  end
  return false
end

-- fetch.rs: `a_record_with_empty_fields_is_rejected_before_the_destination_is_removed`.
local function empty_field_rejection_before_removal()
  local io, state = fake_io()
  local manifest_path = "/scratch/corpus.toml"
  local dest = "/scratch/corpus"
  -- A blank `sha` ahead of `name` and `url`: the awk pass emits its record
  -- the moment it sees `sha`, so this carries three empty fields.
  state.files[manifest_path] = '[[repo]]\nsha = ""\nname = "owner/repo"\nurl = "https://example.invalid/owner/repo"\n'
  -- A stand-in for the clones a real destination already holds.
  local bystander = dest .. "/owner_other-repo"
  state.files[bystander] = "a previous run's clone"

  local code = corpus.run(manifest_path, dest, io)
  local err = table.concat(state.err)

  assert(
    state.files[bystander] == "a previous run's clone",
    "1: the destination was emptied by a record that should have been rejected"
  )
  assert(code ~= 0, "1: a malformed record must fail the run, got exit " .. tostring(code))
  assert(
    err:find("malformed manifest record", 1, true) ~= nil,
    "1: expected the guard to name what it rejected, got:\n" .. err
  )
  assert(
    err:find("name= url= sha= slug=", 1, true) ~= nil,
    "1: expected the empty fields named in the message, got:\n" .. err
  )
  assert(state.files[dest .. "/.malformed"] ~= nil, "1: the rejection must leave the .malformed marker")
end

-- fetch.rs: `a_well_formed_record_reaches_the_fetch`.
local function well_formed_record_reaches_the_fetch()
  local io, state = fake_io()
  local manifest_path = "/scratch/corpus.toml"
  local dest = "/scratch/corpus"
  state.files[manifest_path] = record(0)

  local code = corpus.run(manifest_path, dest, io)
  local err = table.concat(state.err)

  assert(
    err:find("malformed manifest record", 1, true) == nil,
    "2: the guard rejected a record carrying a name, url and sha, got:\n" .. err
  )
  -- Pin where the record actually got to: reaching the unfetchable branch
  -- proves the guard passed it through and the clone was attempted.
  assert(
    err:find("UNFETCHABLE owner/repo-0", 1, true) ~= nil,
    "2: expected the record to reach the fetch and be reported unfetchable, got:\n" .. err
  )
  assert(#state.out == 0, "2: an unfetchable record prints nothing to stdout")
  assert(
    state.files[dest .. "/.fetch-log"] == "owner/repo-0\n",
    "2: the unfetchable record must still reach the log, got: "
      .. tostring(state.files[dest .. "/.fetch-log"])
  )
  assert(code ~= 0, "2: a one-record run fails the 13-row accounting, got exit 0")
end

-- fetch.rs: `a_manifest_whose_every_table_is_extracted_satisfies_the_accounting_check`.
local function full_manifest_satisfies_accounting()
  local io, state = fake_io()
  local manifest_path = "/scratch/corpus.toml"
  local dest = "/scratch/corpus"
  local body = {}
  for index = 0, corpus.MANIFEST_TOTAL - 1 do
    body[#body + 1] = record(index)
  end
  state.files[manifest_path] = table.concat(body)

  local code = corpus.run(manifest_path, dest, io)
  local log = state.files[dest .. "/.fetch-log"] or ""
  local accounted = 0
  for _ in log:gmatch("\n") do
    accounted = accounted + 1
  end

  assert(
    accounted == corpus.MANIFEST_TOTAL,
    "3: every table should have reached the log, got " .. tostring(accounted)
  )
  assert(code == 0, "3: a fully accounted-for run must exit 0, got exit " .. tostring(code))
end

-- fetch.rs: `a_declared_table_the_extraction_misses_fails_the_accounting_check`.
local function missed_table_fails_accounting()
  local io, state = fake_io()
  local manifest_path = "/scratch/corpus.toml"
  local dest = "/scratch/corpus"
  local body = {}
  for index = 0, corpus.MANIFEST_TOTAL - 2 do
    body[#body + 1] = record(index)
  end
  body[#body + 1] = missed_record(corpus.MANIFEST_TOTAL - 1)
  local text = table.concat(body)
  state.files[manifest_path] = text

  -- The extraction emits one record per `sha` line it anchors on; the
  -- indented table's keys match nothing, so it is never emitted — yet its
  -- `[[repo]]` line still declares a repository.
  local parsed, declared = corpus.parse_manifest(text, manifest_path)
  assert(#parsed == corpus.MANIFEST_TOTAL - 1, "4: want 12 emitted records, got " .. tostring(#parsed))
  assert(declared == corpus.MANIFEST_TOTAL, "4: want 13 declared tables, got " .. tostring(declared))

  local code = corpus.run(manifest_path, dest, io)
  local err = table.concat(state.err)
  local log = state.files[dest .. "/.fetch-log"] or ""
  local accounted = 0
  for _ in log:gmatch("\n") do
    accounted = accounted + 1
  end

  assert(
    accounted == corpus.MANIFEST_TOTAL - 1,
    "4: the indented table should have been missed, not logged; got " .. tostring(accounted)
  )
  assert(
    err:find("malformed manifest record", 1, true) == nil,
    "4: a table the extraction never emitted cannot reach the loop's guard:\n" .. err
  )
  assert(code ~= 0, "4: a short run must fail, got exit 0")
  assert(
    err:find("manifest names 13 repositories, accounted for 12", 1, true) ~= nil,
    "4: expected the accounting check to name both counts, got:\n" .. err
  )
end

-- A manifest with zero `[[repo]]` tables must leave no directory behind
-- (shell `:34-37`; `corpus_root()` depends on this).
local function no_clone_no_dir()
  local io, state = fake_io()
  local code = corpus.run("/scratch/corpus.toml", "/scratch/corpus", io)

  assert(next(state.dirs) == nil, "5: a run that clones nothing must not create the destination")
  assert(next(state.files) == nil, "5: a run that clones nothing must not write marker or log files")
  assert(code ~= 0, "5: an empty run fails the 13-row accounting, got exit 0")
end

-- Two tables mapping to the same slug (`a/b` and `a_b`): the second record's
-- behavior must match the shell exactly. Pinned by driving the same fixture
-- through `scripts/corpus-fetch.sh` once during development: both records
-- unfetchable, `.fetch-log` carrying both names, `.unfetchable` carrying the
-- slug twice, then the accounting failure.
local function duplicate_slug_shell_parity()
  local io, state = fake_io()
  local manifest_path = "/scratch/corpus.toml"
  local dest = "/scratch/corpus"
  state.files[manifest_path] = '[[repo]]\nname = "a/b"\nurl = "'
    .. unreachable(1)
    .. '"\nsha = "'
    .. sha(1)
    .. '"\n[[repo]]\nname = "a_b"\nurl = "'
    .. unreachable(2)
    .. '"\nsha = "'
    .. sha(2)
    .. '"\n'

  local code = corpus.run(manifest_path, dest, io)

  assert(
    state.files[dest .. "/.fetch-log"] == "a/b\na_b\n",
    "6: fetch-log mismatch, got: " .. tostring(state.files[dest .. "/.fetch-log"])
  )
  assert(
    state.files[dest .. "/.unfetchable"] == "a_b\na_b\n",
    "6: unfetchable mismatch, got: " .. tostring(state.files[dest .. "/.unfetchable"])
  )
  local want_err = "UNFETCHABLE a/b @ "
    .. sha(1)
    .. " (deleted, private, or force-pushed)\n"
    .. "UNFETCHABLE a_b @ "
    .. sha(2)
    .. " (deleted, private, or force-pushed)\n"
    .. "corpus-fetch: manifest names 13 repositories, accounted for 2"
  assert(
    table.concat(state.err):find(want_err, 1, true) ~= nil,
    "6: stderr sequence mismatch, got:\n" .. table.concat(state.err)
  )
  assert(#state.out == 0, "6: unfetchable records print nothing to stdout")
  assert(code ~= 0, "6: a two-record run fails the 13-row accounting, got exit 0")

  -- The other half of the parity: a second record whose checkout already
  -- matches is a cache hit (`ok`), not a re-clone.
  local hit_io, hit_state = fake_io()
  local slug = dest .. "/a_b"
  hit_state.dirs[slug .. "/.git"] = true
  hit_state.heads[slug] = sha(1)
  local status = corpus.fetch_record({ name = "a/b", url = unreachable(1), sha = sha(1) }, dest, hit_io)
  assert(status == "ok", "6: a checkout already at the sha must be a cache hit, got " .. tostring(status))
  assert(
    hit_state.out[1] == "ok    a/b @ " .. sha(1) .. "\n",
    "6: cache-hit line mismatch, got: " .. tostring(hit_state.out[1])
  )
  assert(not git_ran(hit_state, "fetch"), "6: a cache hit must not attempt a fetch")
end

-- Stale markers from a previous run must not vouch for this one: a
-- pre-created 13-line `.fetch-log` is cleaned first, so a 1-record manifest
-- accounts for exactly 1.
local function stale_markers_do_not_vouch()
  local io, state = fake_io()
  local manifest_path = "/scratch/corpus.toml"
  local dest = "/scratch/corpus"
  state.files[manifest_path] = record(0)
  state.files[dest .. "/.fetch-log"] = string.rep("old-name\n", corpus.MANIFEST_TOTAL)
  state.files[dest .. "/.unfetchable"] = "old-slug\n"
  state.files[dest .. "/.malformed"] = ""

  local code = corpus.run(manifest_path, dest, io)
  local err = table.concat(state.err)

  assert(
    state.files[dest .. "/.fetch-log"] == "owner/repo-0\n",
    "7: accounted must reflect only this run, got: " .. tostring(state.files[dest .. "/.fetch-log"])
  )
  assert(
    err:find("accounted for 1", 1, true) ~= nil,
    "7: expected the accounting check to report 1, got:\n" .. err
  )
  assert(code ~= 0, "7: a one-record run fails the 13-row accounting, got exit 0")
end

local function corpus_guard_parity()
  empty_field_rejection_before_removal()
  well_formed_record_reaches_the_fetch()
  full_manifest_satisfies_accounting()
  missed_table_fails_accounting()
  no_clone_no_dir()
  duplicate_slug_shell_parity()
  stale_markers_do_not_vouch()
end

return {
  corpus_guard_parity = corpus_guard_parity,
}
