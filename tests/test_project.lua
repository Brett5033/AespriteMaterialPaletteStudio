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
  material.overrides.highlight = {valueStep = 0.6}
  material.manualShades["-2"] = "#220011"
  assert(project.resolveSettings(p, material).shadow.count == 1)
  assert(project.resolveSettings(p, material).shadow.valueStep == p.defaults.shadow.valueStep)

  local preview = project.preview(p, material, generate)
  assert(project.previewStatus(p, material, preview) == "missing")
  assert(material.generated == nil)
  project.acceptPreview(material, preview)
  assert(project.previewStatus(p, material) == "current")
  local savedFingerprint = material.generated.fingerprint

  local legacy = assert(project.load(app.fs.joinPath(root, "examples", "Workshop.palette-project.json")))
  for _, item in ipairs(legacy.materials) do
    assert(item.reactivity == nil and item.tonalContrast == nil)
    assert(project.previewStatus(legacy, item) == "current")
  end
  material.reactivity = project.defaultReactivity
  assert(project.previewStatus(p, material) == "current")
  for _, sample in ipairs({{0, 0, 0}, {25, 0.275, 0.15}, {75, 0.775, 0.65}, {100, 1, 1}}) do
    material.reactivity = sample[1]
    local resolved = project.resolveSettings(p, material)
    assert(math.abs(resolved.shadow.influence - sample[2]) < 1e-12)
    assert(math.abs(resolved.highlight.influence - sample[3]) < 1e-12)
    assert(resolved.shadow.count == 1 and resolved.shadow.valueStep == p.defaults.shadow.valueStep)
    assert(project.previewStatus(p, material) == "changed")
  end
  assert(material.overrides.shadow.influence == 0.55 and p.defaults.highlight.influence == 0.30)
  material.reactivity = nil
  assert(project.previewStatus(p, material) == "current")

  material.tonalContrast = project.defaultTonalContrast
  assert(project.previewStatus(p, material) == "current")
  for _, sample in ipairs({{0, 0.25}, {25, 0.625}, {75, 1.5}, {100, 2}}) do
    material.tonalContrast = sample[1]
    local resolved = project.resolveSettings(p, material)
    assert(resolved.shadow.valueStep == p.defaults.shadow.valueStep * sample[2])
    assert(resolved.highlight.valueStep == material.overrides.highlight.valueStep * sample[2])
    assert(resolved.shadow.count == 1 and resolved.highlight.count == p.defaults.highlight.count)
    assert(resolved.shadow.influence == 0.55 and resolved.highlight.influence == 0.30)
    assert(project.previewStatus(p, material) == "changed")
  end
  assert(p.defaults.shadow.valueStep == 0.85 and material.overrides.highlight.valueStep == 0.6)
  material.tonalContrast = nil
  assert(project.previewStatus(p, material) == "current")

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
  p.materials[2].reactivity = 0
  p.materials[3].reactivity = 75
  p.materials[2].tonalContrast = 0
  p.materials[3].tonalContrast = 100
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
  assert(reopened.materials[1].reactivity == nil)
  assert(reopened.materials[2].reactivity == 0 and reopened.materials[3].reactivity == 75)
  assert(project.resolveSettings(reopened, reopened.materials[2]).shadow.influence == 0)
  assert(reopened.materials[1].tonalContrast == nil)
  assert(reopened.materials[2].tonalContrast == 0 and reopened.materials[3].tonalContrast == 100)
  assert(project.resolveSettings(reopened, reopened.materials[2]).shadow.valueStep == 0.85 * 0.25)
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
  for _, invalid in ipairs({-1, 101, 25.5, "75", false}) do
    trial.materials[1].reactivity = invalid
    local errors = project.validate(trial).errors
    assert(#errors == 1 and errors[1]:find("materials[1].reactivity", 1, true))
    trial.materials[1].reactivity = nil
    trial.materials[1].tonalContrast = invalid
    errors = project.validate(trial).errors
    assert(#errors == 1 and errors[1]:find("materials[1].tonalContrast", 1, true))
    trial.materials[1].tonalContrast = nil
  end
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
