-- Pack text gates 1-4: a pack is plain text rendered per tool, so the source
-- must hold no tool-plugin syntax, no plugin-qualified names, and no bare
-- skill, agent or command names a rendered prefix would break. A mirror of
-- the text gates in the lua task in Makefile.toml.
--
--   airsl run --policy confined --allow-read . scripts/gates/text_gates.lua
--
-- with packs/ as a cwd-relative input.

local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc
local regex = airsstack.regex

local failures = 0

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
    if fs.is_file(full) then
      out[#out + 1] = full
    end
  end
  return out
end

local function basename(file)
  return file:match("([^/]+)$")
end

-- Prints file:lineno:line for every matching line; returns the hit count.
-- fs.read holds text only, so a file it rejects gets a byte scan through
-- grep instead: same match, reported without line numbers.
local function scan(file, source, matcher)
  local ok, text = pcall(fs.read, file)
  if not ok then
    local found = proc.run({ "grep", "-qE", source, file })
    if found.status == 0 then
      print(file .. ": binary match")
      return 1
    elseif found.status == 1 then
      return 0
    else
      error("pack text gate: byte scan failed on " .. file .. " (exit " .. found.status .. ")")
    end
  end
  local hits = 0
  local lineno = 0
  for _, line in ipairs(lines_of(text)) do
    lineno = lineno + 1
    if matcher.is_match(line) then
      hits = hits + 1
      print(file .. ":" .. lineno .. ":" .. line)
    end
  end
  return hits
end

-- Gate 1: no plugin syntax or plugin-qualified names in packs/.
local gate1_source = 'CLAUDE_PLUGIN_(ROOT|OPTION)|user_config|claudestacks(-[a-z]+)*:[a-z]'
local gate1 = regex.compile(gate1_source)
local hits1 = 0
for _, file in ipairs(files_under("packs")) do
  local base = basename(file)
  if base ~= "README.md" and not file:match("_test%.lua$") then
    hits1 = hits1 + scan(file, gate1_source, gate1)
  end
end
if hits1 > 0 then
  print("pack text gate 1: plugin syntax or plugin-qualified names in packs/")
  failures = failures + 1
end

-- Gate 2: no unprefixed skill, agent or command names in packs/*.md. It skips
-- the two guideline reference documents that list workflow words as examples
-- of vocabulary to keep out of source comments, not as pack items.
local gate2_source = [[(^|[ `"(])/(snapshot-(load|save)|journal-[a-z]+)\b|subagent_type: [a-z]|Namespaced as|`(coder|explorer|reviewer|task-briefer|chain-reader|artifact-reviewer|journal-[a-z]+|context-handoff|enforce-doctor|orchestrate|process-guidelines|snapshot-load|snapshot-save|statusline)`]]
local gate2 = regex.compile(gate2_source)
local hits2 = 0
for _, file in ipairs(files_under("packs")) do
  local base = basename(file)
  if file:match("%.md$") and base ~= "README.md" and base ~= "doc-comment-discipline.md" and base ~= "docstring-discipline.md" then
    hits2 = hits2 + scan(file, gate2_source, gate2)
  end
end
if hits2 > 0 then
  print("pack text gate 2: unprefixed skill, agent or command names in packs/*.md")
  failures = failures + 1
end

-- Gate 3: no unprefixed journal names in packs/journal/*.md. Matches inside a
-- "# " comment line or in journal-curator-review.md are quoted references,
-- not pack items, so they are filtered before the verdict.
local gate3_source = 'journal-(capture|curator|note|recall|helped|link|review|setup)'
local gate3 = regex.compile(gate3_source)
local gate3_filter = regex.compile([[:[0-9]+:# |journal-curator-review\.md]])
local left3 = {}
for _, file in ipairs(files_under("packs/journal")) do
  local base = basename(file)
  if file:match("%.md$") and base ~= "README.md" then
    local ok, text = pcall(fs.read, file)
    if not ok then
      local found = proc.run({ "grep", "-qE", gate3_source, file })
      if found.status == 0 then
        left3[#left3 + 1] = file .. ": binary match"
      elseif found.status ~= 1 then
        error("pack text gate: byte scan failed on " .. file .. " (exit " .. found.status .. ")")
      end
    else
      local lineno = 0
      for _, line in ipairs(lines_of(text)) do
        lineno = lineno + 1
        if gate3.is_match(line) then
          local found = file .. ":" .. lineno .. ":" .. line
          if not gate3_filter.is_match(found) then
            left3[#left3 + 1] = found
          end
        end
      end
    end
  end
end
if #left3 > 0 then
  for _, found in ipairs(left3) do
    print(found)
  end
  print("pack text gate 3: unprefixed journal names in packs/journal/*.md")
  failures = failures + 1
end

-- Gate 4: no tool-specific names in neutral pack text. It skips the READMEs
-- and CHANGELOG.md (documentation and history), the Lua tests, the scripts
-- that read one tool's own files, and doc-comment-discipline.md, which lists
-- such names as words to keep out of source comments. Native tool folders
-- hold per-tool wording on purpose.
local gate4_source = [[subagent_type|TodoWrite|Task / Agent|`(Agent|Task|Bash|Read|Write|Edit|MultiEdit|Grep|Glob|Skill|WebFetch|WebSearch|AskUserQuestion|NotebookEdit)`|CLAUDE_CONFIG_DIR|CLAUDE_SESSION_ID|\.claude/|transcript JSONL|SessionStart|PreToolUse|PostToolUse|SubagentStop|UserPromptSubmit]]
local gate4 = regex.compile(gate4_source)
local gate4_filter = regex.compile('^packs/[^/]+/native/')
local left4 = {}
for _, file in ipairs(files_under("packs")) do
  local base = basename(file)
  if base ~= "README.md" and base ~= "CHANGELOG.md" and not file:match("_test%.lua$") and not file:match("statusline.*%.lua$") and base ~= "transcript-path.lua" and base ~= "doc-comment-discipline.md" then
    local ok, text = pcall(fs.read, file)
    if not ok then
      local found = proc.run({ "grep", "-qE", gate4_source, file })
      if found.status == 0 then
        local pseudo = file .. ": binary match"
        if not gate4_filter.is_match(pseudo) then
          left4[#left4 + 1] = pseudo
        end
      elseif found.status ~= 1 then
        error("pack text gate: byte scan failed on " .. file .. " (exit " .. found.status .. ")")
      end
    else
      local lineno = 0
      for _, line in ipairs(lines_of(text)) do
        lineno = lineno + 1
        if gate4.is_match(line) then
          local found = file .. ":" .. lineno .. ":" .. line
          if not gate4_filter.is_match(found) then
            left4[#left4 + 1] = found
          end
        end
      end
    end
  end
end
if #left4 > 0 then
  for _, found in ipairs(left4) do
    print(found)
  end
  print("pack text gate 4: tool-specific names in neutral pack text")
  failures = failures + 1
end

if failures > 0 then
  error("pack text gates: " .. failures .. " gate(s) failed")
end
print("pack text gates: 4 passed")
