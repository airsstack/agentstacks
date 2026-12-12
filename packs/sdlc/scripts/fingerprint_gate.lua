-- Fingerprint gate: fingerprint.sh must print exactly what
-- lib/fingerprint.lua computes for the same bytes.
--
-- The shell script exists for machines without airsl, so no Lua test covers
-- it; this gate executes it over fixed fixtures and asserts the literals
-- fingerprint_test.lua asserts on the Lua side.
--
--   airsl run --policy confined --allow-read . --allow-write . \
--     --allow-exec sh --allow-exec ln --allow-exec awk --allow-exec cut \
--     --allow-exec sha256sum --allow-exec shasum --allow-env PATH \
--     packs/sdlc/scripts/fingerprint_gate.lua \
--     packs/sdlc/scripts/fingerprint.sh fp-fixtures
--
-- Keep this file free of the pack text-gate vocabulary: the lua task greps
-- packs for plugin syntax, bare agent names and tool-specific words.

local env = airsstack.env
local fs = airsstack.fs
local path = airsstack.path
local proc = airsstack.proc

local fingerprint_sh = arg[1]
local fixture_dir = arg[2]

local FM = "---\nstatus: approved\ncreated: 2026-10-13\n---\n"
local BODY = "# Spec: sample\n\nA line with --- inside it.\n---\nlast line"

local cases = {
  { name = "lf-final-newline", text = FM .. BODY .. "\n", want = "db42cc1eff57", code = 0 },
  { name = "lf-no-final-newline", text = FM .. BODY, want = "db42cc1eff57", code = 0 },
  { name = "crlf", text = (FM .. BODY .. "\n"):gsub("\n", "\r\n"), want = "db42cc1eff57", code = 0 },
  { name = "status-flipped", text = FM:gsub("approved", "done") .. BODY .. "\n", want = "db42cc1eff57", code = 0 },
  { name = "body-edited", text = FM .. BODY .. " changed\n", want = "02746658f17b", code = 0 },
  { name = "empty-body", text = FM, want = "e3b0c44298fc", code = 0 },
  { name = "no-frontmatter", text = "# just a heading\n", want = "", code = 2 },
  { name = "unterminated", text = "---\nstatus: draft\n", want = "", code = 2 },
}

local failures = 0

local function run_cases()
  for _, case in ipairs(cases) do
    local file = path.join(fixture_dir, case.name .. ".md")
    fs.write(file, case.text)
    local result = proc.run({ "sh", fingerprint_sh, file })
    local got = result.stdout:gsub("%s+$", "")
    if got ~= case.want or result.status ~= case.code then
      print("fingerprint gate: " .. case.name .. ": want '" .. case.want .. "' exit " .. case.code .. ", got '" .. got .. "' exit " .. result.status)
      failures = failures + 1
    end
  end
end

local function present(program)
  local ok, found = pcall(proc.which, program)
  return ok and found ~= nil
end

fs.mkdir(fixture_dir)
run_cases()
if failures > 0 then
  error("fingerprint gate: " .. failures .. " case(s) failed")
end
print("fingerprint gate: 8 cases passed")

-- fingerprint.sh prefers shasum, so where both tools exist the sha256sum
-- branch never runs above. Run the cases again with a PATH holding only what
-- the script needs and no shasum.
if present("shasum") and present("sha256sum") then
  local bin = path.join(fixture_dir, "bin")
  fs.mkdir(bin)
  for _, tool in ipairs({ "sh", "awk", "cut", "sha256sum" }) do
    local linked = proc.run({ "ln", "-s", proc.which(tool), path.join(bin, tool) })
    if linked.status ~= 0 then
      error("fingerprint gate: cannot link " .. tool .. ": " .. linked.stderr:gsub("%s+$", ""))
    end
  end
  env.set("PATH", path.absolute(bin))
  run_cases()
  if failures > 0 then
    error("fingerprint gate: " .. failures .. " case(s) failed")
  end
  print("fingerprint gate: 8 cases passed with sha256sum")
end
