-- Run with Aseprite in batch mode: aseprite -b -script tests/test_export.lua
-- Use -script-param keep=true to retain fixtures for an independent PNG decoder.
local testsDir = app.fs.filePath(debug.getinfo(1, "S").source:sub(2))
local root = app.fs.normalizePath(app.fs.joinPath(testsDir, ".."))
local cache = {}
local function loadModule(path)
  if not cache[path] then
    local value = dofile(app.fs.joinPath(root, path))
    cache[path] = type(value) == "function" and value(loadModule) or value
  end
  return cache[path]
end

local files = loadModule("lib/palette_files.lua")
local export = loadModule("lib/export.lua")
local palette = loadModule("lib/palette.lua")

local temp = app.fs.joinPath(app.fs.tempPath, "mps-export-test-" .. tostring(Uuid()))
local gpl = app.fs.joinPath(temp, "Master.gpl")
local rgbJson = app.fs.joinPath(temp, "Master.json")
local png = app.fs.joinPath(temp, "Master.png")
local largePng = app.fs.joinPath(temp, "Large.png")

local function run()
  assert(app.fs.makeDirectory(temp))
  local first = {id = "a", name = "Slate", baseRgb = "#667789", generated = {
    shades = {{offset = -1, rgb = "#33445B"}, {offset = 0, rgb = "#667789"}},
    diagnostics = {},
  }}
  local second = {id = "b", name = "Glaze", baseRgb = "#667789", generated = {
    shades = {{offset = -1, rgb = "#33445b"}, {offset = 0, rgb = "#667789"}, {offset = 1, rgb = "#9AB2C6"}},
    diagnostics = {},
  }}
  local p = {materials = {first, second}, customColors = {
    {rgb = "#9AB2C6", name = "Shared color"},
    {rgb = "#010203", name = "Included accent", includeInMaster = true},
    {rgb = "#000099", name = "Excluded accent", includeInMaster = false},
    {rgb = "#00FFFF", name = "Included\ncolor"},
  }}
  local master = palette.buildMaster(p)
  local expected = {"#33445B", "#667789", "#9AB2C6", "#010203", "#00FFFF"}
  assert(table.concat(master.colors, ",") == table.concat(expected, ","))
  assert(master.duplicateCount == 3 and master.names[1] == "Slate -1")
  local selected = palette.buildRamp(second)
  assert(#selected.colors == 3 and selected.colors[3] == "#9AB2C6")

  local originalSprite = app.sprite
  assert(export.write(gpl, "gpl", master.colors, master.names, "Master lookup"))
  assert(export.write(rgbJson, "json", master.colors, master.names, "Master lookup"))
  assert(export.write(png, "png", master.colors, master.names, "Master lookup"))
  assert(app.sprite == originalSprite)
  local gplText = assert(files.read(gpl))
  assert(gplText:find("Name: Master lookup", 1, true))
  assert(gplText:find("Included color", 1, true))
  local fromGpl = {}
  for r, g, b in gplText:gmatch("\n%s*(%d+)%s+(%d+)%s+(%d+)\t") do
    fromGpl[#fromGpl + 1] = string.format("#%02X%02X%02X", tonumber(r), tonumber(g), tonumber(b))
  end
  assert(table.concat(fromGpl, ",") == table.concat(expected, ","))
  local fromJson = json.decode(files.read(rgbJson))
  assert(fromJson.colorSpace == "sRGB" and fromJson.schemaVersion == 1 and #fromJson.colors == #expected)
  for i, rgb in ipairs(expected) do assert(fromJson.colors[i] == rgb) end

  local image = Image{fromFile = png}
  assert(image.width == #expected and image.height == 1)
  for i, rgb in ipairs(expected) do
    local pixel = image:getPixel(i - 1, 0)
    local r, g, b = app.pixelColor.rgbaR(pixel), app.pixelColor.rgbaG(pixel), app.pixelColor.rgbaB(pixel)
    assert(string.format("#%02X%02X%02X", r, g, b) == rgb and app.pixelColor.rgbaA(pixel) == 255)
  end

  assert(not export.write(gpl, "gpl", selected.colors, selected.names))
  assert(files.read(gpl) == gplText)
  assert(not export.write(gpl, "gpl", {"#FFFFFF", "#ffffff"}, nil, nil, true))
  assert(files.read(gpl) == gplText)
  assert(not export.write(gpl, "png", selected.colors))
  assert(not export.write(app.fs.joinPath(temp, "missing", "Master.gpl"), "gpl", selected.colors))
  assert(export.write(gpl, "gpl", master.colors, master.names, "Master lookup", true))
  assert(files.read(gpl) == gplText)

  local large = {}
  for i = 1, 257 do large[i] = string.format("#%06X", i - 1) end
  assert(export.write(largePng, "png", large))
  assert(Image{fromFile = largePng}.width == 257)
end

local ok, err = xpcall(run, debug.traceback)
if app.params.keep ~= "true" then
  for _, path in ipairs({gpl, rgbJson, png, largePng}) do os.remove(path) end
  app.fs.removeDirectory(temp)
else
  print("Fixture directory: " .. temp)
end
assert(ok, err)
print("Export tests passed")
