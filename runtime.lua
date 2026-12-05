local runtime = {}

local function pathAt(root, relative)
    return app.fs.normalizePath(app.fs.joinPath(root, relative))
end

local function isJsonObject(value)
    return type(value) == "table" or type(value) == "userdata"
end

local function readJson(path)
    local file, openError = io.open(path, "rb")
    if not file then return nil, openError end
    local contents = file:read("*a")
    file:close()
    if not contents then return nil, "Cannot read " .. path end
    local ok, result = pcall(json.decode, contents)
    if not ok then return nil, "Invalid JSON in " .. path end
    return result
end

function runtime.new(root)
    if app.apiVersion < 41 or not json then
        return nil, "Material Palette Studio requires Lua API 41 or newer. It was tested on Aseprite 1.3.18.6."
    end

    local moduleCache = {}
    local function loadModule(relative)
        if moduleCache[relative] == nil then
            local module = dofile(pathAt(root, relative))
            if type(module) == "function" then module = module(loadModule) end
            moduleCache[relative] = assert(module, "Missing module return in " .. relative)
        end
        return moduleCache[relative]
    end

    local manifest, manifestError = readJson(pathAt(root, "data/manifest.json"))
    if not isJsonObject(manifest) then
        return nil, "Cannot read the Munsell model manifest. Reinstall the complete release.\n" ..
            tostring(manifestError or "")
    end
    local fields = manifest.generator
    if not isJsonObject(fields) or fields.algorithm ~= "munsell-occupancy-vector" or
        fields.algorithmVersion ~= 1 or fields.datasetId ~= "munsell-renotation-1943" or
        type(fields.datasetBuildId) ~= "string" or type(manifest.modelCrc32) ~= "string" then
        return nil, "Unsupported Munsell model manifest. Reinstall the complete release."
    end
    local model, modelError = loadModule("lib/munsell.lua").load(pathAt(root, "data/munsell-model.bin"))
    if not model or model.crc32 ~= manifest.modelCrc32 then
        return nil, "Cannot load the matching Munsell model. Reinstall the complete release.\n" ..
            tostring(modelError or "Model and manifest checksums differ.")
    end
    local session = {
        load = loadModule,
        model = model,
        generator = {
            algorithm = fields.algorithm,
            algorithmVersion = fields.algorithmVersion,
            datasetId = fields.datasetId,
            datasetBuildId = fields.datasetBuildId,
        },
    }

    function session:open(preferences, savePreferences)
        if self.window and self.window:isOpen() then
            self.window:focus()
            return self.window
        end
        self.preferences = preferences
        self.savePreferences = savePreferences
        self.window = self.load("ui/studio.lua").open(self)
        return self.window
    end

    return session
end

function runtime.scriptPreferences()
    local path = pathAt(app.fs.userConfigPath, "material-palette-studio-recent.json")
    local preferences = {}
    if app.fs.isFile(path) then
        local ok, saved = pcall(readJson, path)
        if ok and isJsonObject(saved) and type(saved.lastProjectPath) == "string" then
            preferences.lastProjectPath = saved.lastProjectPath
        end
    end
    return preferences, function()
        local file, openError = io.open(path, "wb")
        if not file then return nil, openError end
        local written, writeError = file:write(json.encode(preferences))
        local closed, closeError = file:close()
        if not written then return nil, writeError end
        return closed, closeError
    end
end

return runtime