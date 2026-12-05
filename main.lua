local root = app.fs.filePath(debug.getinfo(1, "S").source:sub(2))
local session

function init(plugin)
    local function openStudio()
        local ok, failure = pcall(function()
            if not session then
                local runtime = dofile(app.fs.joinPath(root, "runtime.lua"))
                local candidate, problem = runtime.new(root)
                session = assert(candidate, problem)
            end
            session:open(plugin.preferences)
        end)
        if not ok then
            app.alert{title = "Material Palette Studio", text = tostring(failure)}
        end
    end

    plugin:newCommand{
        id = "MaterialPaletteStudio",
        title = "Material Palette Studio",
        group = "file_scripts",
        onclick = openStudio,
    }
    plugin:newCommand{
        id = "OpenMaterialPaletteStudio",
        title = "Open Material Palette Studio",
        group = "palette_files",
        onclick = openStudio,
    }
end

function exit(plugin)
    if session and session.window and session.window:isOpen() then
        session.window:close()
    end
    session = nil
end
