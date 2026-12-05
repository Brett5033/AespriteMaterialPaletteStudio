-- Keep the runtime in a dot directory so Aseprite only lists this launcher.
local directory = app.fs.filePath(debug.getinfo(1, "S").source:sub(2))
local root = app.fs.joinPath(directory, ".material_palette_studio")
local ok, result = pcall(function()
    local runtime = dofile(app.fs.joinPath(root, "runtime.lua"))
    materialPaletteStudioSessions = materialPaletteStudioSessions or {}
    local session = materialPaletteStudioSessions[root]
    if not session then
        local candidate, problem = runtime.new(root)
        session = assert(candidate, problem)
        materialPaletteStudioSessions[root] = session
    end
    if app.isUIAvailable then
        session:open(runtime.scriptPreferences())
    end
    return session
end)
if not ok then
    if not app.isUIAvailable then error(result, 0) end
    app.alert{title = "Material Palette Studio", text = tostring(result)}
    return
end
return result