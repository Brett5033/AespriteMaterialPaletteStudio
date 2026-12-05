-- Run with Aseprite in batch mode: aseprite -b -script tests/test_project.lua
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
local project = loadModule("lib/project.lua")
local metadata = {
  algorithm = "munsell-occupancy-vector", algorithmVersion = 1,
  datasetId = "munsell-renotation-1943", datasetBuildId = "test-fixture",
}
local function generate(material)
  local shades = {{offset = 0, rgb = material.baseRgb}}
  if material.manualShades["-2"] then
    table.insert(shades, 1, {offset = -2, rgb = material.manualShades["-2"], manual = true})
  end
  return {shades = shades, diagnostics = {}}
end

local temp = app.fs.joinPath(app.fs.tempPath, "mps-project-test-" .. tostring(Uuid()))
local original = app.fs.joinPath(temp, "Original")
local moved = app.fs.joinPath(temp, "Moved")
local function run()
  assert(app.fs.makeAllDirectories(app.fs.joinPath(original, "Authoring")))
  assert(app.fs.makeDirectory(app.fs.joinPath(original, "Published")))
  local p = project.new(metadata, "Six Materials")
  p.exportTargets = {json = "../Published/Master.json"}
  for i = 1, 6 do
    local material = assert(project.newMaterial(p, "Material " .. i, "#abcdef"))
    assert(project.resolveSettings(p, material).shadow.count == 3)
  end
  local material = p.materials[1]
  material.category = "Mineral"
  material.overrides.shadow = {count = 1, influence = 0.55}
  material.manualShades["-2"] = "#220011"
  assert(project.resolveSettings(p, material).shadow.count == 1)
  assert(project.resolveSettings(p, material).shadow.valueStep == p.defaults.shadow.valueStep)

  local preview = project.preview(p, material, generate)
  assert(project.previewStatus(p, material, preview) == "missing")
  assert(material.generated == nil)
  project.acceptPreview(material, preview)
  assert(project.previewStatus(p, material) == "current")
  local savedFingerprint = material.generated.fingerprint
  p.lighting.dark = "#112233"
  assert(project.previewStatus(p, material) == "changed")
  local changed = project.previewAll(p, generate)
  assert(changed[1].fingerprint ~= savedFingerprint)
  assert(material.generated.fingerprint == savedFingerprint)
  project.acceptAll(p, changed)
  assert(material.generated.fingerprint == changed[1].fingerprint)
  local future = project.copy(metadata)
  future.datasetBuildId = "updated"
  assert(project.previewStatus(p, material, project.preview(p, material, generate, future)) == "changed")

  local duplicate = project.duplicateMaterial(p, 1)
  assert(duplicate.id ~= material.id and duplicate.manualShades["-2"] == "#220011")
  duplicate.manualShades["-2"] = "#000000"
  assert(material.manualShades["-2"] == "#220011")
  assert(project.removeMaterial(p, 2) == duplicate)
  p.customColors[1] = {name = "Test Accent", rgb = "#010203", includeInMaster = false}

  local path = app.fs.joinPath(original, "Authoring", "Six.palette-project.json")
  local export = assert(project.resolveRelative(path, p.exportTargets.json))
  assert(files.write(export, "published data"))
  assert(project.save(p, path))
  local bytes = assert(files.read(path))
  assert(bytes:find('"diagnostics": []', 1, true))
  assert(bytes:find('"overrides": {}', 1, true))
  assert(project.save(p, path))
  assert(files.read(path) == bytes and files.read(export) == "published data")

  local reopened = assert(project.load(path))
  assert(#reopened.materials == 6)
  assert(reopened.materials[1].id == material.id and reopened.materials[1].category == "Mineral")
  assert(reopened.materials[1].baseRgb == "#ABCDEF" and reopened.materials[1].manualShades["-2"] == "#220011")
  assert(reopened.materials[1].generated.fingerprint == changed[1].fingerprint)
  assert(reopened.customColors[1].includeInMaster == false and reopened.generator.datasetBuildId == "test-fixture")

  local trial = project.copy(reopened)
  trial.materials[1].manualShades["0"] = "#000000"
  assert(not project.save(trial, path))
  assert(files.read(path) == bytes)
  trial = project.copy(reopened)
  trial.defaults.shadow.count = math.huge
  assert(#project.validate(trial).errors > 0)
  trial.defaults.shadow.count = 2.5
  assert(#project.validate(trial).errors > 0)
  trial = project.copy(reopened)
  trial.exportTargets.json = "C:/Absolute.json"
  assert(#project.validate(trial).errors > 0)
  assert(not project.resolveRelative(path, "/Absolute.json"))
  assert(not project.save(reopened, app.fs.joinPath(temp, "missing", "data.json")))

  local malformed = app.fs.joinPath(temp, "invalid.palette-project.json")
  assert(files.write(malformed, "{this is broken"))
  assert(not project.load(malformed))
  assert(files.write(malformed, '{"schemaVersion":10}'))
  local _, err = project.load(malformed)
  assert(err and err:find("unsupported", 1, true))
  assert(files.write(malformed, bytes:gsub('"diagnostics": %[%]', '"diagnostics": {}', 1)))
  assert(not project.load(malformed))
  os.remove(malformed)

  assert(os.rename(original, moved))
  local newPath = app.fs.joinPath(moved, "Authoring", "Six.palette-project.json")
  local relocated = assert(project.load(newPath))
  local newExport = assert(project.resolveRelative(newPath, relocated.exportTargets.json))
  assert(files.read(newExport) == "published data")
  assert(project.save(relocated, newPath))
  assert(files.read(newExport) == "published data")
end

local ok, err = xpcall(run, debug.traceback)
for _, dir in ipairs({original, moved}) do
  for _, file in ipairs({"Authoring/Six.palette-project.json", "Published/Master.json"}) do
    os.remove(app.fs.joinPath(dir, file))
  end
  app.fs.removeDirectory(app.fs.joinPath(dir, "Authoring"))
  app.fs.removeDirectory(app.fs.joinPath(dir, "Published"))
  app.fs.removeDirectory(dir)
end
os.remove(app.fs.joinPath(temp, "invalid.palette-project.json"))
app.fs.removeDirectory(temp)
assert(ok, err)
print("Project tests passed")
