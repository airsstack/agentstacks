-- Airsl pin gate: each workflow job that installs the airsl binary holds its
-- own copy of the pinned version and hash, so the copies must name one
-- AIRSL_VERSION and one AIRSL_SHA256 across ci.yml and release-artifact.yml.
-- A mirror of the pin gate in the lua task in Makefile.toml.
--
--   airsl run --policy confined --allow-read . scripts/gates/pin.lua

local fs = airsstack.fs

local files = { ".github/workflows/ci.yml", ".github/workflows/release-artifact.yml" }

local seen = {}
local installs = 0

for _, file in ipairs(files) do
  local text = fs.read(file)
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local key, value = line:match("^ *(AIRSL_VERSION): (.-) *$")
    if key == nil then
      key, value = line:match("^ *(AIRSL_SHA256): (.-) *$")
    end
    if key ~= nil then
      seen[key .. ": " .. value] = true
      if key == "AIRSL_VERSION" then
        installs = installs + 1
      end
    end
  end
end

local versions = 0
local hashes = 0
local distinct = {}
for entry, _ in pairs(seen) do
  distinct[#distinct + 1] = entry
  if entry:match("^AIRSL_VERSION: ") then
    versions = versions + 1
  else
    hashes = hashes + 1
  end
end
table.sort(distinct)

if versions ~= 1 or hashes ~= 1 then
  for _, entry in ipairs(distinct) do
    print(entry)
  end
  error("airsl pin gate: the AIRSL_VERSION and AIRSL_SHA256 pins differ or are missing; give every installing job the same version and hash")
end
print("airsl pin gate: passed (" .. installs .. " installs)")
