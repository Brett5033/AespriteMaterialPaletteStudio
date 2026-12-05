return function(load)
  local codec = load("lib/project_json.lua")
  local files = load("lib/palette_files.lua")
  local M = {schemaVersion = 1, defaultReactivity = 50, defaultTonalContrast = 50}
  local sides = {"shadow", "highlight"}
  local keys = {"count", "valueStep", "influence", "curve", "chromaMultiplier"}
  local bounds = {
    count = {0, 8}, valueStep = {0.01, 10}, influence = {0, 1},
    curve = {0.1, 8}, chromaMultiplier = {0, 4},
  }
  M.settingBounds = bounds

  local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for k, v in pairs(value) do result[k] = copy(v) end
    return setmetatable(result, getmetatable(value))
  end
  M.copy = copy

  function M.normalizeRgb(text)
    if type(text) == "string" and text:match("^#%x%x%x%x%x%x$") then
      return text:upper()
    end
    return nil
  end

  local function named(value)
    return type(value) == "string" and value:find("%S") ~= nil
  end

  local function integer(value, low, high)
    return type(value) == "number" and value >= low and value <= high and value % 1 == 0
  end

  local function relativePath(value)
    if not named(value) or value:match("^[/\\]") or value:match("[/\\]$")
      or value:find('[:<>|"?*%c]') then
      return nil
    end
    return (value:gsub("\\", "/"))
  end

  function M.resolveRelative(projectPath, reference, fs)
    local portable = relativePath(reference)
    if not portable then return nil, "Use a portable path relative to the project file." end
    if not named(projectPath) then return nil, "Save the project before using a relative export target." end
    fs = fs or (app and app.fs)
    if not fs then return nil, "File path utilities are unavailable." end
    local directory = fs.filePath(projectPath)
    return fs.normalizePath(fs.joinPath(directory ~= "" and directory or ".", portable))
  end

  function M.new(metadata, name)
    return {
      schemaVersion = M.schemaVersion,
      projectName = name or "New Palette Project",
      colorSpace = "sRGB",
      generator = copy(metadata),
      lighting = {dark = "#283B52", light = "#F4E7C8"},
      defaults = {
        shadow = {count = 3, valueStep = 0.85, influence = 0.35, curve = 1.5, chromaMultiplier = 1.0},
        highlight = {count = 2, valueStep = 0.85, influence = 0.30, curve = 1.5, chromaMultiplier = 1.0},
      },
      materials = codec.array(),
      customColors = codec.array(),
    }
  end

  local nextId = 0
  local function materialId(project)
    if Uuid then return "mat-" .. tostring(Uuid()) end
    local used = {}
    for _, item in ipairs(project.materials) do used[item.id] = true end
    repeat nextId = nextId + 1 until not used["mat-" .. nextId]
    return "mat-" .. nextId
  end

  function M.newMaterial(project, name, baseRgb)
    local rgb = M.normalizeRgb(baseRgb or "#808080")
    if not rgb then return nil, "The base color must be in #RRGGBB format." end
    local material = {
      id = materialId(project),
      name = name or ("Material " .. (#project.materials + 1)),
      baseRgb = rgb,
      overrides = {},
      manualShades = {},
    }
    table.insert(project.materials, material)
    return material
  end

  function M.duplicateMaterial(project, index)
    local original = project.materials[index]
    if not original then return nil end
    local material = copy(original)
    material.name = material.name .. " Copy"
    material.id = materialId(project)
    table.insert(project.materials, index + 1, material)
    return material
  end

  function M.removeMaterial(project, index)
    if not project.materials[index] then return nil end
    return table.remove(project.materials, index)
  end

  function M.resolveSettings(project, material)
    local settings = copy(project.defaults)
    local reactivity = material.reactivity or M.defaultReactivity
    local contrast = (material.tonalContrast or M.defaultTonalContrast) / M.defaultTonalContrast
    local stepMultiplier = contrast < 1 and 0.25 + 0.75 * contrast or contrast
    for _, side in ipairs(sides) do
      for key, value in pairs((material.overrides or {})[side] or {}) do
        settings[side][key] = value
      end
      settings[side].valueStep = settings[side].valueStep * stepMultiplier
      local influence = settings[side].influence
      if reactivity < M.defaultReactivity then
        settings[side].influence = influence * (reactivity / M.defaultReactivity)
      elseif reactivity > M.defaultReactivity then
        local amount = (reactivity - M.defaultReactivity) / M.defaultReactivity
        settings[side].influence = influence + (1 - influence) * amount
      end
    end
    return settings
  end

  local function validSetting(key, value)
    local range = bounds[key]
    if not range or type(value) ~= "number" or not (value >= range[1] and value <= range[2]) then
      return false
    end
    return key ~= "count" or integer(value, range[1], range[2])
  end

  local function checkSettings(value, path, required, errorAt)
    if not codec.isObject(value) then
      errorAt(path, "must be an object with shadow and highlight settings.")
      return
    end
    for side in pairs(value) do
      if side ~= "shadow" and side ~= "highlight" then errorAt(path .. "." .. side, "is an unknown side.") end
    end
    for _, side in ipairs(sides) do
      local settings = value[side]
      local sidePath = path .. "." .. side
      if settings ~= nil or required then
        if codec.isObject(settings) then
          for key, setting in pairs(settings) do
            if not validSetting(key, setting) then
              local range = bounds[key]
              local reason = range and ("must be " .. (key == "count" and "an integer" or "a number")
                .. " from " .. range[1] .. " to " .. range[2] .. ".") or "is an unknown setting."
              errorAt(sidePath .. "." .. key, reason)
            end
          end
          if required then
            for _, key in ipairs(keys) do
              if settings[key] == nil then errorAt(sidePath .. "." .. key, "is required.") end
            end
          end
        else
          errorAt(sidePath, "must be an object.")
        end
      end
    end
  end

  local function checkGenerated(cache, path, errorAt)
    if not codec.isObject(cache) or not codec.isArray(cache.shades)
      or not codec.isArray(cache.diagnostics) or not named(cache.fingerprint) then
      errorAt(path, "must contain shades, diagnostics, and a fingerprint.")
      return
    end
    local previous, haveBase = -9, false
    for i, shade in ipairs(cache.shades) do
      if not codec.isObject(shade) or not integer(shade.offset, -8, 8)
        or shade.offset <= previous or not M.normalizeRgb(shade.rgb)
        or (shade.manual ~= nil and type(shade.manual) ~= "boolean") then
        errorAt(path .. ".shades[" .. i .. "]", "must contain RGB and a unique offset in increasing order.")
      else
        previous = shade.offset
        haveBase = haveBase or shade.offset == 0
      end
    end
    if not haveBase then errorAt(path .. ".shades", "must contain the original base shade at offset zero.") end
    for i, diagnosis in ipairs(cache.diagnostics) do
      if not codec.isObject(diagnosis) or not named(diagnosis.code) or not named(diagnosis.message)
        or (diagnosis.offset ~= nil and not integer(diagnosis.offset, -8, 8)) then
        errorAt(path .. ".diagnostics[" .. i .. "]", "must contain a code, message, and optional offset.")
      end
    end
  end

  local function checkMaterial(material, path, ids, errorAt)
    if not codec.isObject(material) then
      errorAt(path, "must be an object.")
      return
    end
    if not named(material.id) then
      errorAt(path .. ".id", "must be a non-empty stable ID.")
    elseif ids[material.id] then
      errorAt(path .. ".id", "duplicates the material ID " .. material.id .. ".")
    else
      ids[material.id] = true
    end
    if not named(material.name) then errorAt(path .. ".name", "must be non-empty text.") end
    if material.category ~= nil and type(material.category) ~= "string" then
      errorAt(path .. ".category", "must be text.")
    end
    if not M.normalizeRgb(material.baseRgb) then errorAt(path .. ".baseRgb", "must be #RRGGBB.") end
    if material.reactivity ~= nil and not integer(material.reactivity, 0, 100) then
      errorAt(path .. ".reactivity", "must be a whole number from 0 to 100.")
    end
    if material.tonalContrast ~= nil and not integer(material.tonalContrast, 0, 100) then
      errorAt(path .. ".tonalContrast", "must be a whole number from 0 to 100.")
    end
    if material.overrides ~= nil then checkSettings(material.overrides, path .. ".overrides", false, errorAt) end
    if material.manualShades ~= nil then
      if codec.isObject(material.manualShades) then
        for key, rgb in pairs(material.manualShades) do
          if not key:match("^%-?[1-8]$") or not M.normalizeRgb(rgb) then
            errorAt(path .. ".manualShades[" .. key .. "]", "must pair an offset from -8 to 8, excluding zero, with #RRGGBB.")
          end
        end
      else
        errorAt(path .. ".manualShades", "must be an object keyed by offset.")
      end
    end
    if material.generated ~= nil then checkGenerated(material.generated, path .. ".generated", errorAt) end
  end

  function M.validate(project)
    local result = {errors = {}, warnings = {}}
    local function errorAt(path, message)
      result.errors[#result.errors + 1] = path .. " " .. message
    end
    if not codec.isObject(project) then
      errorAt("Project", "must be a JSON object.")
      return result
    end
    if project.schemaVersion ~= M.schemaVersion then
      errorAt("schemaVersion", "is unsupported (expected " .. M.schemaVersion .. ", found " .. tostring(project.schemaVersion) .. ").")
      return result
    end
    if not named(project.projectName) then errorAt("projectName", "must be non-empty text.") end
    if project.colorSpace ~= "sRGB" then errorAt("colorSpace", "must be sRGB.") end
    local generator = project.generator
    if not codec.isObject(generator) or not named(generator.algorithm) or not named(generator.datasetId)
      or not named(generator.datasetBuildId) or not integer(generator.algorithmVersion, 1, 2147483647) then
      errorAt("generator", "must specify the algorithm, algorithmVersion, datasetId, and datasetBuildId.")
    end
    if not codec.isObject(project.lighting) or not M.normalizeRgb(project.lighting.dark)
      or not M.normalizeRgb(project.lighting.light) then
      errorAt("lighting", "must specify dark and light as #RRGGBB.")
    end
    checkSettings(project.defaults, "defaults", true, errorAt)
    if codec.isArray(project.materials) then
      local ids = {}
      for i, material in ipairs(project.materials) do checkMaterial(material, "materials[" .. i .. "]", ids, errorAt) end
    else
      errorAt("materials", "must be an array.")
    end
    if codec.isArray(project.customColors) then
      for i, color in ipairs(project.customColors) do
        if not codec.isObject(color) or not named(color.name) or not M.normalizeRgb(color.rgb)
          or (color.includeInMaster ~= nil and type(color.includeInMaster) ~= "boolean") then
          errorAt("customColors[" .. i .. "]", "must contain a name, #RRGGBB, and an optional includeInMaster boolean.")
        end
      end
    else
      errorAt("customColors", "must be an array.")
    end
    if project.exportTargets ~= nil then
      if codec.isObject(project.exportTargets) then
        for format, reference in pairs(project.exportTargets) do
          if (format ~= "gpl" and format ~= "json" and format ~= "png")
            or not relativePath(reference) or not reference:lower():match("%." .. format .. "$") then
            errorAt("exportTargets." .. format, "must specify a relative path for a GPL, JSON, or PNG export.")
          end
        end
      else
        errorAt("exportTargets", "must be an object.")
      end
    end
    table.sort(result.errors)
    return result
  end

  local function fingerprint(project, material, metadata, settings)
    local values = {metadata.algorithm, metadata.algorithmVersion, metadata.datasetId, metadata.datasetBuildId,
      material.baseRgb:upper(), project.lighting.dark:upper(), project.lighting.light:upper()}
    for _, side in ipairs(sides) do
      for _, key in ipairs(keys) do values[#values + 1] = settings[side][key] end
    end
    for offset = -8, 8 do
      local shade = (material.manualShades or {})[tostring(offset)]
      values[#values + 1] = shade and shade:upper() or ""
    end
    -- FNV-1a over length-prefixed strings and fixed-endian doubles.
    local hash = 2166136261
    for _, value in ipairs(values) do
      local encoded = type(value) == "number" and string.pack(">d", value) or value
      local bytes = string.pack(">I4", #encoded) .. encoded
      for i = 1, #bytes do hash = ((hash ~ bytes:byte(i)) * 16777619) & 0xffffffff end
    end
    return "fnv1a32:" .. string.format("%08x", hash)
  end

  function M.preview(project, material, generate, metadata)
    local settings = M.resolveSettings(project, material)
    local result = generate(material, project.lighting, settings)
    return {
      shades = codec.array(result.shades),
      diagnostics = codec.array(result.diagnostics),
      fingerprint = fingerprint(project, material, metadata or project.generator, settings),
    }
  end

  function M.previewStatus(project, material, preview)
    if not material.generated then return "missing" end
    local current = preview and preview.fingerprint
      or fingerprint(project, material, project.generator, M.resolveSettings(project, material))
    return current == material.generated.fingerprint and "current" or "changed"
  end

  function M.acceptPreview(material, preview)
    material.generated = copy(preview)
  end

  function M.previewAll(project, generate, metadata)
    local previews = {}
    for i, material in ipairs(project.materials) do previews[i] = M.preview(project, material, generate, metadata) end
    return previews
  end

  function M.acceptAll(project, previews, metadata)
    assert(#previews == #project.materials, "Preview the complete material library before accepting it.")
    for i, material in ipairs(project.materials) do M.acceptPreview(material, previews[i]) end
    if metadata then project.generator = copy(metadata) end
  end

  local function normalize(project)
    project.lighting.dark = M.normalizeRgb(project.lighting.dark)
    project.lighting.light = M.normalizeRgb(project.lighting.light)
    codec.array(project.materials)
    codec.array(project.customColors)
    for _, material in ipairs(project.materials) do
      material.baseRgb = M.normalizeRgb(material.baseRgb)
      material.overrides = material.overrides or {}
      material.manualShades = material.manualShades or {}
      for offset, rgb in pairs(material.manualShades) do material.manualShades[offset] = M.normalizeRgb(rgb) end
      if material.generated then
        codec.array(material.generated.shades)
        codec.array(material.generated.diagnostics)
        for _, shade in ipairs(material.generated.shades) do shade.rgb = M.normalizeRgb(shade.rgb) end
      end
    end
    for _, color in ipairs(project.customColors) do
      color.rgb = M.normalizeRgb(color.rgb)
      if color.includeInMaster == nil then color.includeInMaster = true end
    end
    for format, reference in pairs(project.exportTargets or {}) do project.exportTargets[format] = relativePath(reference) end
    return project
  end

  function M.load(path, jsonCodec)
    if not named(path) then return nil, "Choose a project file." end
    local text, readError = files.read(path)
    if not text then return nil, "Cannot open " .. path .. ": " .. tostring(readError) end
    local decoded, project = pcall(codec.decode, text, jsonCodec)
    if not decoded then return nil, "Invalid project JSON in " .. path .. ": " .. tostring(project) end
    local result = M.validate(project)
    if #result.errors ~= 0 then return nil, table.concat(result.errors, "\n") end
    return normalize(project)
  end

  function M.save(project, path, jsonCodec)
    local result = M.validate(project)
    if #result.errors ~= 0 then return nil, table.concat(result.errors, "\n") end
    local encoded, text = pcall(codec.encode, normalize(copy(project)), jsonCodec)
    if not encoded then return nil, "Could not encode the project: " .. tostring(text) end
    return files.replace(path, ".tmp", true, function(temporary) return files.write(temporary, text) end)
  end

  return M
end
