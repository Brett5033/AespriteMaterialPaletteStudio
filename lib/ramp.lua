return function(load)
  local srgb = load("lib/srgb.lua")
  local ramp = {}
  local turn = 2 * math.pi
  local valueMargin = 0.05
  local minimumContrast = 0.02

  local function vector(hvc)
    if not hvc.hue then return 0, 0 end
    local angle = hvc.hue * turn / 100
    return hvc.occupancy * math.cos(angle), hvc.occupancy * math.sin(angle)
  end

  function ramp.influencedChroma(base, target, settings, fraction)
    local bx, by = vector(base)
    local tx, ty = vector(target)
    local progression = fraction ^ settings.curve
    local weight = settings.influence * progression
    local x = bx + (tx - bx) * weight
    local y = by + (ty - by) * weight
    local length = (x * x + y * y) ^ 0.5
    local occupancy = math.min(1, length * (1 + (settings.chromaMultiplier - 1) * progression))
    if occupancy < 1e-8 then return nil, 0 end
    return math.atan(y, x) * 100 / turn % 100, occupancy
  end

  local function luminance(rgb)
    return srgb.toXYZC(srgb.decode(rgb))[2]
  end

  function ramp.generate(model, material, lighting, settings)
    local shades = {{offset = 0, rgb = material.baseRgb}}
    local diagnostics = {}
    local manual = material.manualShades or {}
    local base = model:fromRGB(material.baseRgb)

    local function warn(code, message, offset)
      diagnostics[#diagnostics + 1] = {code = code, message = message, offset = offset}
    end

    local function reportApproximation(modelColor, label)
      if modelColor.status == "approximate" then
        warn("approximate", label .. " is outside the supported color model. Using the nearest modeled color for generation.")
      end
    end
    reportApproximation(base, "Base color")

    local function generateSide(side, sign, targetRGB)
      local sideSettings = settings[side]
      local count = sideSettings.count
      if count == 0 then return end
      local room = math.max(0, sign < 0 and base.value - valueMargin or 10 - valueMargin - base.value)
      local requestedStep = sideSettings.valueStep
      local step = math.min(requestedStep, room / count)
      local target = model:fromRGB(targetRGB)
      if sideSettings.influence > 0 then
        reportApproximation(target, sign < 0 and "Dark color" or "Light color")
      end
      if step < requestedStep and step > 0 then
        warn("compressed", "Compressed " .. side .. " value spacing to fit the available range.")
      end
      local previous = luminance(material.baseRgb)
      for i = 1, count do
        local offset = sign * i
        local rgb = manual[tostring(offset)]
        if rgb then
          shades[#shades + 1] = {offset = offset, rgb = rgb, manual = true}
        elseif step == 0 then
          warn("unavailable", "Shade omitted. No " .. side .. " value range remains.", offset)
        else
          local hue, occupancy = ramp.influencedChroma(base, target, sideSettings, i / count)
          local value = base.value + offset * step
          rgb = model:toOccupancy(hue, value, occupancy).rgb
          local actual = luminance(rgb)
          if (actual - previous) * sign <= 1e-12 then
            warn("collision", "Shade omitted. Its 8-bit color could not advance in value.", offset)
          else
            shades[#shades + 1] = {offset = offset, rgb = rgb}
            previous = actual
          end
        end
      end
    end
    generateSide("shadow", -1, lighting.dark)
    generateSide("highlight", 1, lighting.light)
    table.sort(shades, function(a, b) return a.offset < b.offset end)

    local seen, previousLight, previousLab, previousManual = {}, nil, nil, nil
    for _, shade in ipairs(shades) do
      local linear = srgb.decode(shade.rgb)
      local light = srgb.toXYZC(linear)[2]
      local lab = srgb.toOKLab(linear)
      if seen[shade.rgb] then
        warn("duplicate", "Shade duplicates another color in this ramp.", shade.offset)
      end
      seen[shade.rgb] = true
      if previousLight then
        if light <= previousLight and (shade.manual or previousManual) then
          warn("manual-order", "A manual shade breaks the expected lightness order.", shade.offset)
        end
        local l, a, b = lab[1] - previousLab[1], lab[2] - previousLab[2], lab[3] - previousLab[3]
        if l * l + a * a + b * b < minimumContrast * minimumContrast then
          warn("low-contrast", "Shade has little contrast with the preceding color.", shade.offset)
        end
      end
      previousLight, previousLab, previousManual = light, lab, shade.manual
    end
    return {shades = shades, diagnostics = diagnostics}
  end

  return ramp
end