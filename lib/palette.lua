return function(load)
  local project = load("lib/project.lua")
  local M = {}

  local function output()
    return {colors = {}, names = {}, duplicateCount = 0, diagnostics = {}}
  end

  local function addColor(result, seen, rgb, name, keepDuplicates)
    rgb = assert(project.normalizeRgb(rgb), "Invalid RGB in palette.")
    if seen then
      if seen[rgb] and not keepDuplicates then
        result.duplicateCount = result.duplicateCount + 1
        return
      end
      seen[rgb] = true
    end
    table.insert(result.colors, rgb)
    table.insert(result.names, name)
  end

  local function addRamp(result, seen, material, generated, keepDuplicates)
    if not generated then
      table.insert(result.diagnostics, {code = "ramp-not-generated", message = "Generate " .. material.name
        .. " to include its shades. Its base color is available.", materialId = material.id})
      addColor(result, seen, material.baseRgb, material.name .. " Base", keepDuplicates)
      return
    end
    for _, shade in ipairs(generated.shades) do
      local name = shade.offset == 0 and "Base" or string.format("%+d", shade.offset)
      addColor(result, seen, shade.rgb, material.name .. " " .. name, keepDuplicates)
    end
    for _, diagnosis in ipairs(generated.diagnostics) do
      local entry = project.copy(diagnosis)
      entry.materialId = material.id
      entry.materialName = material.name
      table.insert(result.diagnostics, entry)
    end
  end

  function M.buildRamp(material, preview)
    local result = output()
    addRamp(result, {}, material, preview or material.generated)
    return result
  end

  function M.buildMaster(paletteProject, previews)
    local result, seen = output(), {}
    local shadowColumns = paletteProject.defaults.shadow.count
    local highlightColumns = paletteProject.defaults.highlight.count
    local rows = {}
    for index, material in ipairs(paletteProject.materials) do
      local generated = previews and previews[index] or material.generated
      local shadows, highlights = 0, 0
      if generated then
        for _, shade in ipairs(generated.shades) do
          if shade.offset < 0 then shadows = shadows + 1 end
          if shade.offset > 0 then highlights = highlights + 1 end
        end
      end
      rows[index] = {generated = generated, shadows = shadows, highlights = highlights}
      shadowColumns = math.max(shadowColumns, shadows)
      highlightColumns = math.max(highlightColumns, highlights)
    end
    if #rows > 0 then result.columns = shadowColumns + 1 + highlightColumns end
    for index, material in ipairs(paletteProject.materials) do
      local row = rows[index]
      for _ = 1, shadowColumns - row.shadows do
        addColor(result, nil, "#000000", material.name .. " Shadow padding")
      end
      addRamp(result, seen, material, row.generated, true)
      for _ = 1, highlightColumns - row.highlights do
        addColor(result, nil, "#FFFFFF", material.name .. " Highlight padding")
      end
    end
    for _, custom in ipairs(paletteProject.customColors) do
      if custom.includeInMaster ~= false then addColor(result, seen, custom.rgb, custom.name) end
    end
    return result
  end

  return M
end
