return function(load)
  local project = load("lib/project.lua")
  local M = {}

  local function output()
    return {colors = {}, names = {}, duplicateCount = 0, diagnostics = {}}
  end

  local function addColor(result, seen, rgb, name)
    rgb = assert(project.normalizeRgb(rgb), "Invalid RGB in palette.")
    if seen[rgb] then
      result.duplicateCount = result.duplicateCount + 1
      return
    end
    seen[rgb] = true
    table.insert(result.colors, rgb)
    table.insert(result.names, name)
  end

  local function addRamp(result, seen, material, generated)
    if not generated then
      table.insert(result.diagnostics, {code = "ramp-not-generated", message = "Generate " .. material.name
        .. " to include its shades. Its base color is available.", materialId = material.id})
      addColor(result, seen, material.baseRgb, material.name .. " Base")
      return
    end
    for _, shade in ipairs(generated.shades) do
      local name = shade.offset == 0 and "Base" or string.format("%+d", shade.offset)
      addColor(result, seen, shade.rgb, material.name .. " " .. name)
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
    for index, material in ipairs(paletteProject.materials) do
      local generated = previews and previews[index] or material.generated
      addRamp(result, seen, material, generated)
    end
    for _, custom in ipairs(paletteProject.customColors) do
      if custom.includeInMaster ~= false then addColor(result, seen, custom.rgb, custom.name) end
    end
    return result
  end

  return M
end
