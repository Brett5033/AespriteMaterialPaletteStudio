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
local project = loadModule("lib/project.lua")

local temp = app.fs.joinPath(app.fs.tempPath, "mps-export-test-" .. tostring(Uuid()))
local gpl = app.fs.joinPath(temp, "Master.gpl")
local rgbJson = app.fs.joinPath(temp, "Master.json")
local png = app.fs.joinPath(temp, "Master.png")
local largePng = app.fs.joinPath(temp, "Large.png")

local function run()
  assert(app.fs.makeDirectory(temp))
  local first = {id = "a", name = "Slate", baseRgb = "#667789", generated = {
    shades = {{offset = -2, rgb = "#202937"}, {offset = -1, rgb = "#33445B"}, {offset = 0, rgb = "#667789"},
      {offset = 1, rgb = "#9AB2C6"}, {offset = 2, rgb = "#CBD7E2"}},
    diagnostics = {},
  }}
  local second = {id = "b", name = "Glaze", baseRgb = "#667789", generated = {
    shades = {{offset = -3, rgb = "#151B24"}, {offset = -2, rgb = "#33445b"}, {offset = -1, rgb = "#33445B"},
      {offset = 0, rgb = "#667789"}, {offset = 1, rgb = "#9AB2C6"}, {offset = 2, rgb = "#CBD7E2"},
      {offset = 3, rgb = "#E8EEF2"}},
    diagnostics = {},
  }}
  local p = project.new()
  p.defaults.highlight.count = 3
  p.materials = {first, second}
  p.customColors = {
    {rgb = "#9AB2C6", name = "Shared color"},
    {rgb = "#010203", name = "Included accent", includeInMaster = true},
    {rgb = "#000099", name = "Excluded accent", includeInMaster = false},
    {rgb = "#00FFFF", name = "Included\ncolor"},
    {rgb = "#000000", name = "Black accent"},
  }
  local master = palette.buildMaster(p)
  local expected = {
    "#000000", "#202937", "#33445B", "#667789", "#9AB2C6", "#CBD7E2", "#FFFFFF",
    "#151B24", "#33445B", "#33445B", "#667789", "#9AB2C6", "#CBD7E2", "#E8EEF2",
    "#010203", "#00FFFF", "#000000",
  }
  assert(master.columns == 7)
  assert(table.concat(master.colors, ",") == table.concat(expected, ","))
  assert(master.duplicateCount == 1 and master.names[1] == "Slate Shadow padding")
  assert(master.names[7] == "Slate Highlight padding" and master.names[9] == "Glaze -2")
  local selected = palette.buildRamp(second)
  assert(#selected.colors == 6 and selected.duplicateCount == 1)

  local smallerProject = project.new()
  smallerProject.defaults.shadow.count = 1
  smallerProject.defaults.highlight.count = 1
  local ungenerated = {id = "c", name = "Base only", baseRgb = "#010203"}
  smallerProject.materials = {ungenerated, first}
  local widened = palette.buildMaster(smallerProject, {nil, second.generated})
  assert(widened.columns == 7 and #widened.colors == 14)
  assert(table.concat(widened.colors, ",", 1, 7) == "#000000,#000000,#000000,#010203,#FFFFFF,#FFFFFF,#FFFFFF")
  assert(table.concat(widened.colors, ",", 8, 14) == table.concat(expected, ",", 8, 14))
  assert(widened.diagnostics[1].code == "ramp-not-generated")

  local originalSprite = app.sprite
  assert(export.write(gpl, "gpl", master.colors, master.names, "Master lookup", false, nil, master.columns))
  assert(export.write(rgbJson, "json", master.colors, master.names, "Master lookup"))
  assert(export.write(png, "png", master.colors, master.names, "Master lookup"))
  assert(app.sprite == originalSprite)
  local gplText = assert(files.read(gpl))
  assert(gplText:find("Name: Master lookup", 1, true))
  assert(gplText:find("Columns: 7", 1, true))
  assert(gplText:find("Included color", 1, true))
  local fromGpl = {}
  for r, g, b in gplText:gmatch("\n%s*(%d+)%s+(%d+)%s+(%d+)\t") do
    fromGpl[#fromGpl + 1] = string.format("#%02X%02X%02X", tonumber(r), tonumber(g), tonumber(b))
  end
  assert(table.concat(fromGpl, ",") == table.concat(expected, ","))
  local imported = Palette{fromFile = gpl}
  assert(#imported == #expected)
  for i, rgb in ipairs(expected) do
    local color = imported:getColor(i - 1)
    assert(string.format("#%02X%02X%02X", color.red, color.green, color.blue) == rgb)
  end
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
  assert(not export.write(gpl, "gpl", {"#FFFFFF", "#invalid"}, nil, nil, true))
  assert(files.read(gpl) == gplText)
  assert(not export.write(gpl, "png", selected.colors))
  assert(not export.write(app.fs.joinPath(temp, "missing", "Master.gpl"), "gpl", selected.colors))
  assert(export.write(gpl, "gpl", master.colors, master.names, "Master lookup", true, nil, master.columns))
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
