local root = assert(app.params.root, "Provide --script-param root=<runtime root>.")
local target = app.params.launcher
local session
if target then
    session = assert(dofile(target))
else
    assert(app.command.MaterialPaletteStudio, "The extension did not register its Aseprite command.")
    assert(app.command.OpenMaterialPaletteStudio, "The extension did not register its palette menu command.")
    session = assert(dofile(app.fs.joinPath(root, "runtime.lua")).new(root))
end

local project = session.load("lib/project.lua")
local ramp = session.load("lib/ramp.lua")
local palette = session.load("lib/palette.lua")
local export = session.load("lib/export.lua")
local fixtures = assert(app.params.fixtures)
local work = assert(app.params.work)
local function path(name) return app.fs.joinPath(work, name) end
local loaded = assert(project.load(app.fs.joinPath(fixtures, "Workshop.palette-project.json")))
local function generate(material, lighting, settings)
    return ramp.generate(session.model, material, lighting, settings)
end
local function fileContents(path)
    local file = assert(io.open(path, "rb"))
    local bytes = file:read("*a")
    file:close()
    return bytes
end

assert(app.sprite == nil)
local exampleRamp = project.preview(loaded, loaded.materials[2], generate, session.generator)
assert(project.previewStatus(loaded, loaded.materials[2], exampleRamp) == "current")
assert(loaded.materials[2].manualShades["-2"] == "#194646")
loaded.exportTargets = {json = "published.json"}
local original = path("moved.palette-project.json")
local publish = assert(project.resolveRelative(original, loaded.exportTargets.json))
local oldColors = palette.buildMaster(loaded)
assert(export.write(publish, "json", oldColors.colors, oldColors.names, loaded.projectName, false))
local exported = fileContents(publish)
loaded.lighting.dark = "#33496B"
local previews = project.previewAll(loaded, generate, session.generator)
assert(project.previewStatus(loaded, loaded.materials[2], previews[2]) == "changed")
project.acceptAll(loaded, previews, session.generator)
assert(project.save(loaded, original))
assert(fileContents(publish) == exported)

local movedFolder = app.fs.joinPath(work, "relocated project")
app.fs.makeDirectory(movedFolder)
local moved = app.fs.joinPath(movedFolder, "moved.palette-project.json")
assert(os.rename(original, moved))
local reopened = assert(project.load(moved))
assert(reopened.materials[2].id == loaded.materials[2].id)
assert(reopened.materials[2].manualShades["-2"] == "#194646")
local target = assert(project.resolveRelative(moved, reopened.exportTargets.json))
assert(target ~= publish and not app.fs.isFile(target))
local master = palette.buildMaster(reopened)
assert(export.write(target, "json", master.colors, master.names, reopened.projectName, false))
assert(export.write(path("published.gpl"), "gpl", master.colors, master.names, reopened.projectName, false))
assert(export.write(path("published.png"), "png", master.colors, master.names, reopened.projectName, false))
assert(not export.write(target, "json", master.colors, master.names, reopened.projectName, false))
assert(fileContents(publish) == exported)

print("MPS RELEASE SMOKE PASS")
