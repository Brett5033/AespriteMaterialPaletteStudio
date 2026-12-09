return function(load)
  local srgb = load("lib/srgb.lua")
  local M = {}

  function M.color(rgb)
    local r, g, b = srgb.bytes(rgb)
    return Color{r=r, g=g, b=b, a=255}
  end

  function M.hex(color)
    return srgb.hex(color.red, color.green, color.blue)
  end

  function M.availability(sprite)
    if not sprite then
      return false, "Open an RGB sprite to apply a palette."
    end
    if sprite.colorMode == ColorMode.INDEXED then
      return false, "Indexed sprite palette changes are disabled. Export or open an RGB sprite."
    end
    if sprite.colorMode ~= ColorMode.RGB then
      return false, "Open an RGB sprite to apply a palette."
    end
    return true
  end

  function M.apply(sprite, colors, replace, keepDuplicates)
    local supported, reason = M.availability(sprite)
    if not supported then return nil, reason end
    if #colors == 0 then return nil, "The palette has no colors." end

    local entries, seen = {}, {}
    local existingCount = 0
    if not replace then
      local current = sprite.palettes[1]
      if current then
        existingCount = #current
        for index = 0, existingCount - 1 do
          local color = current:getColor(index)
          entries[index + 1] = color
          if not keepDuplicates then seen[M.hex(color)] = true end
        end
      end
    end

    for _, rgb in ipairs(colors) do
      local hex = rgb:upper()
      if replace or keepDuplicates or not seen[hex] then
        entries[#entries + 1] = M.color(hex)
        seen[hex] = true
      end
    end
    if #entries == existingCount then return 0 end

    local nextPalette = Palette(#entries)
    if #nextPalette ~= #entries then
      return nil, "Aseprite cannot fit this palette. Export it or apply a material ramp."
    end
    for index, color in ipairs(entries) do
      nextPalette:setColor(index - 1, color)
    end
    app.transaction(replace and "Replace Studio Palette" or "Append Studio Palette", function()
      sprite:setPalette(nextPalette)
    end)
    app.refresh()
    return #entries - existingCount
  end

  return M
end
