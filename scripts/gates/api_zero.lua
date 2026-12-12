-- Api-0 gate: the supported API is 1, and version-0 text may stay only where
-- a file records the 0.x move or a legacy case on purpose. A mirror of the
-- api-0 gate in the lua task in Makefile.toml, without git: the buildl
-- sandbox holds no repository, so this gate walks its declared inputs and
-- skips the same ignored paths git would (build output and editor backups).
--
--   airsl run --policy confined --allow-read . scripts/gates/api_zero.lua
--
-- The allowlist below is exact: one path per line, the files that hold such
-- text today. A hit in any other file fails, so returning version-0 text is
-- caught, and a new legacy file is added here on purpose.

local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc
local regex = airsstack.regex

local source = 'api *= *0|api 0|speaks 0'
local matcher = regex.compile(source)

local keep = {
  ["README.md"] = true,
  ["book/src/ch03-01-from-0x.md"] = true,
  ["book/src/ch04-00-cli.md"] = true,
  ["book/src/ch05-00-plan-and-apply.md"] = true,
  ["book/src/ch06-04-pack-authoring.md"] = true,
  ["book/src/ch06-05-pack-format.md"] = true,
  ["book/src/ch06-06-stability.md"] = true,
  ["crates/agentstacks-cli/CHANGELOG.md"] = true,
  ["crates/agentstacks-cli/src/command/apply.rs"] = true,
  ["crates/agentstacks-cli/src/command/testing.rs"] = true,
  ["crates/agentstacks-cli/tests/commands.rs"] = true,
  ["crates/agentstacks-cli/tests/fixtures/legacy/agentstacks.lock"] = true,
  ["crates/agentstacks-cli/tests/fixtures/legacy/agentstacks.toml"] = true,
  ["crates/agentstacks/CHANGELOG.md"] = true,
  ["crates/agentstacks/src/app/doctor.rs"] = true,
  ["crates/agentstacks/src/app/ext/add.rs"] = true,
  ["crates/agentstacks/src/app/plan/flow.rs"] = true,
  ["crates/agentstacks/src/app/plan/read.rs"] = true,
  ["crates/agentstacks/src/app/update.rs"] = true,
  ["crates/agentstacks/src/types/api.rs"] = true,
  ["crates/agentstacks/src/types/extension/manifest.rs"] = true,
  ["crates/agentstacks/src/types/format/fields.rs"] = true,
  ["crates/agentstacks/src/types/lock/file.rs"] = true,
  ["crates/agentstacks/src/types/lock/write.rs"] = true,
  ["crates/agentstacks/src/types/manifest/error.rs"] = true,
  ["crates/agentstacks/src/types/manifest/pack/file.rs"] = true,
  ["crates/agentstacks/src/types/project/error.rs"] = true,
  ["crates/agentstacks/src/types/project/file.rs"] = true,
  ["crates/agentstacks/src/types/project/upgrade.rs"] = true,
  ["crates/agentstacks/src/types/report/phrase.rs"] = true,
  ["crates/agentstacks/tests/fixtures/extensions/invalid/api-zero/extension.toml"] = true,
  ["crates/agentstacks/tests/fixtures/packs/pack-api-legacy/pack.toml"] = true,
  ["crates/agentstacks/tests/pack.rs"] = true,
  ["packs/CHANGELOG.md"] = true,
}

-- Paths git would ignore: build output, editor backups, crash dumps.
local function ignored(file)
  if file:match("^book/book/") then
    return true
  end
  local base = file:match("([^/]+)$")
  return base:match("%.rs%.bk$") ~= nil
    or base:match("%.pdb$") ~= nil
    or base:match("^rustc%-ice%-.*%.txt$") ~= nil
    or base:match("^mutants%.out") ~= nil
end

local function lines_of(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    lines[#lines + 1] = line
  end
  if text:sub(-1) == "\n" then
    lines[#lines] = nil
  end
  return lines
end

local function files_under(root)
  local out = {}
  for _, rel in ipairs(fs.walk(root, "**/*")) do
    local full = path.join(root, rel)
    if fs.is_file(full) and not ignored(full) then
      out[#out + 1] = full
    end
  end
  return out
end

local files = { "README.md", "CLAUDE.md", "RELEASING.md", "book/book.toml", "book/mermaid-init.js", "book/mermaid.min.js" }
for _, root in ipairs({ "crates", "extensions", "packs", "book/src" }) do
  for _, file in ipairs(files_under(root)) do
    files[#files + 1] = file
  end
end

-- fs.read holds text only, so a file it rejects gets a byte scan through
-- grep instead: same match, reported without line numbers.
local function scan(file)
  local ok, text = pcall(fs.read, file)
  if ok then
    for _, line in ipairs(lines_of(text)) do
      if matcher.is_match(line) then
        return true
      end
    end
    return false
  end
  local found = proc.run({ "grep", "-qE", source, file })
  if found.status == 0 then
    print(file .. ": binary match")
    return true
  elseif found.status == 1 then
    return false
  else
    error("api-0 gate: byte scan failed on " .. file .. " (exit " .. found.status .. ")")
  end
end

local hits = {}
for _, file in ipairs(files) do
  if scan(file) then
    hits[file] = true
  end
end

local left = {}
for file, _ in pairs(hits) do
  if not keep[file] then
    left[#left + 1] = file
  end
end
table.sort(left)

if #left > 0 then
  for _, file in ipairs(left) do
    print(file)
  end
  error("api-0 gate: api 0 text outside the allowlist (see book/src/ch06-06-stability.md)")
end
print("api-0 gate: passed")
