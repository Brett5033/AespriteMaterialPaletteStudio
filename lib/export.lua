return function(load)
  local codec = load("lib/project_json.lua")
  local files = load("lib/palette_files.lua")
  local project = load("lib/project.lua")
  local M = {maxStripWidth = 65535}
  M.exists = files.exists

  local function channels(rgb)
    return tonumber(rgb:sub(2, 3), 16), tonumber(rgb:sub(4, 5), 16), tonumber(rgb:sub(6, 7), 16)
  end

  local function lineText(value, fallback)
    return type(value) == "string" and value:gsub("[%c]", " ") or fallback
  end

  local function gpl(colors, names, title)
    local lines = {"GIMP Palette", "Name: " .. lineText(title, "Material Palette"), "Columns: 0", "#"}
    for i, rgb in ipairs(colors) do
      local r, g, b = channels(rgb)
      lines[#lines + 1] = string.format("%3d %3d %3d\t%s", r, g, b, lineText(names and names[i], rgb))
    end
    return table.concat(lines, "\n") .. "\n"
  end

  local function png(path, colors)
    local spec = ImageSpec{width = #colors, height = 1, colorMode = ColorMode.RGB}
    spec.colorSpace = ColorSpace{sRGB = true}
    local image = Image(spec)
    for i, rgb in ipairs(colors) do
      local r, g, b = channels(rgb)
      image:drawPixel(i - 1, 0, app.pixelColor.rgba(r, g, b, 255))
    end
    if not image:saveAs(path) then return nil, "Aseprite could not save the PNG palette strip." end
    return true
  end

  function M.write(path, format, colors, names, title, overwrite, jsonCodec)
    if format ~= "gpl" and format ~= "json" and format ~= "png" then
      return nil, "Choose GPL, JSON, or PNG export."
    end
    if type(path) ~= "string" or not path:lower():match("%." .. format .. "$") then
      return nil, "Choose a filename ending in ." .. format .. "."
    end
    if not codec.isArray(colors) or #colors == 0 then return nil, "Add colors before exporting the palette." end
    local normalized, seen = codec.array(), {}
    for i, value in ipairs(colors) do
      local rgb = project.normalizeRgb(value)
      if not rgb then return nil, "Palette color " .. i .. " must be #RRGGBB." end
      if seen[rgb] then return nil, "Palette color " .. rgb .. " occurs more than once." end
      seen[rgb] = true
      normalized[i] = rgb
    end
    if format == "png" and #normalized > M.maxStripWidth then
      return nil, "A PNG strip supports up to " .. M.maxStripWidth .. " colors. Choose GPL or JSON for this palette."
    end
    local function writeTemporary(temporary)
      if format == "png" then return png(temporary, normalized) end
      local bytes = format == "gpl" and gpl(normalized, names, title)
        or codec.encode({schemaVersion = 1, colorSpace = "sRGB", colors = normalized}, jsonCodec)
      return files.write(temporary, bytes)
    end
    return files.replace(path, "." .. format, overwrite == true, writeTemporary)
  end

  return M
end
