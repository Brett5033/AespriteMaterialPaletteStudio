return function(load)
  local srgb = load("lib/srgb.lua")
  local munsell = {}
  local model = {}
  model.__index = model

  local neutralX, neutralY = 0.31006, 0.31616
  local gamutTolerance = 1e-8
  local inverseTolerance = 0.0025
  local cacheSize = 1024
  local valuePlanes = {0.2, 0.4, 0.6, 0.8, 1, 2, 3, 4, 5, 6, 7, 8, 9}
  local hueFamilies = {"R", "YR", "Y", "GY", "G", "BG", "B", "PB", "P", "RP"}

  function munsell.hueNotation(hue)
    if hue == nil then return "N" end
    local rounded = math.floor(hue * 10 + 0.5) % 1000
    local family = ((rounded - 1) // 100) % 10 + 1
    local fraction = (rounded - 1) % 100 + 1
    return string.format("%g%s", fraction / 10, hueFamilies[family])
  end

  function munsell.valueLuminance(value)
    -- ASTM D1535 with luminance normalized to 0–1, including Y(10) = 1.
    return value * (1.1914 + value * (-0.22533 + value * (0.23352 +
      value * (-0.020484 + value * 0.00081939)))) / 100
  end

  function munsell.luminanceValue(luminance)
    if luminance <= 0 then return 0 end
    if luminance >= 1 then return 10 end
    local low, high = 0, 10
    for _ = 1, 36 do
      local mid = (low + high) * 0.5
      if munsell.valueLuminance(mid) < luminance then low = mid else high = mid end
    end
    return (low + high) * 0.5
  end

  local function crc32(data)
    local polynomial = 0xedb88320
    local lookup = {}
    for i = 0, 255 do
      local crc = i
      for _ = 1, 8 do
        local bit = crc & 1
        crc = (crc >> 1) ~ (polynomial & -bit)
      end
      lookup[i] = crc
    end
    local crc = 0xffffffff
    for i = 1, #data do
      crc = (crc >> 8) ~ lookup[(crc ~ data:byte(i)) & 0xff]
    end
    return crc ~ 0xffffffff
  end

  local function parse(data)
    local payload = data:sub(1, -5)
    local stored = string.unpack("<I4", data, #data - 3)
    assert(crc32(payload) == stored, "checksum mismatch")
    local tag, hues, values, offset = string.unpack("<c8I2I2", payload)
    assert(tag == "MPSXY01\0" and hues == 200 and values == #valuePlanes, "unsupported model format")
    local planes = {}
    for plane = 1, values do
      local value
      value, offset = string.unpack("<d", payload, offset)
      assert(value == valuePlanes[plane], "invalid value plane")
      local rows = {}
      for hue = 1, hues do
        local count
        count, offset = string.unpack("<I1", payload, offset)
        assert(count <= 25, "invalid chroma count")
        local row = {neutralX, neutralY}
        for _ = 1, count do
          local x, y
          x, y, offset = string.unpack("<i4i4", payload, offset)
          row[#row + 1] = x * 1e-8
          row[#row + 1] = y * 1e-8
        end
        rows[hue] = row
      end
      planes[plane] = {luminance = munsell.valueLuminance(value), rows = rows}
    end
    assert(offset == #payload + 1, "unexpected model data")
    return setmetatable({
      crc32 = string.format("%08x", stored), planes = planes, hues = hues,
      inverseCache = {}, cachedKeys = {}, nextCacheSlot = 1,
    }, model)
  end

  function munsell.load(path)
    local file, err = io.open(path, "rb")
    if not file then return nil, "Cannot open Munsell model: " .. tostring(err) end
    local size = file:seek("end")
    if not size or size < 16 or size > 5 * 1024 * 1024 then
      file:close()
      return nil, "Munsell model size is invalid. Reinstall or rebuild the extension."
    end
    file:seek("set")
    local data = file:read("*a")
    file:close()
    local ok, loaded = pcall(parse, data)
    if not ok then return nil, "Invalid Munsell model. Reinstall or rebuild the extension. " .. tostring(loaded) end
    return loaded
  end

  local function prepare(self, hue, luminance)
    local hueIndex = hue % 100 / 100 * self.hues
    local firstHue = math.floor(hueIndex)
    local hueWeight = hueIndex - firstHue
    local left, right = firstHue + 1, (firstHue + 1) % self.hues + 1

    local upper = 1
    local planes = self.planes
    while planes[upper] and planes[upper].luminance < luminance do upper = upper + 1 end
    local lowerPlane, upperPlane = planes[upper - 1], planes[upper]
    local lowerY = lowerPlane and lowerPlane.luminance or 0
    local upperY = upperPlane and upperPlane.luminance or 1
    local valueWeight = (luminance - lowerY) / (upperY - lowerY)

    local rows, weights, last = {}, {}, 25
    local function add(plane, weight)
      if weight <= 1e-12 then return end
      if not plane then
        rows[#rows + 1] = false
        weights[#weights + 1] = weight
        return
      end
      for _, corner in ipairs({{left, 1 - hueWeight}, {right, hueWeight}}) do
        if corner[2] > 1e-12 then
          local row = plane.rows[corner[1]]
          rows[#rows + 1] = row
          weights[#weights + 1] = weight * corner[2]
          last = math.min(last, #row // 2 - 1)
        end
      end
    end
    add(lowerPlane, 1 - valueWeight)
    add(upperPlane, valueWeight)
    return {rows = rows, weights = weights, last = last, luminance = luminance}
  end

  local function knot(ray, index)
    local x, y = 0, 0
    local i, j = index * 2 + 1, index * 2 + 2
    for rowIndex, row in ipairs(ray.rows) do
      local weight = ray.weights[rowIndex]
      x = x + weight * (row and row[i] or neutralX)
      y = y + weight * (row and row[j] or neutralY)
    end
    return x, y
  end

  local function toGamut(x, y, luminance)
    if x < 0 or y <= 0 or x + y > 1 then return nil end
    local linear = srgb.fromXYYC(x, y, luminance)
    for _, channel in ipairs(linear) do
      if channel < -gamutTolerance or channel > 1 + gamutTolerance then return nil end
    end
    return linear
  end

  -- Between knots xy is linear. At fixed Y every linear RGB channel is a
  -- ratio of affine functions in that interval, so the first failing knot
  -- brackets the first exit whenever xy has remained physically valid.
  local function boundary(ray)
    local previousX, previousY = neutralX, neutralY
    for n = 1, ray.last do
      local x, y = knot(ray, n)
      if not toGamut(x, y, ray.luminance) then
        local low, high = 0, 1
        for _ = 1, 25 do
          local mid = (low + high) * 0.5
          local mixX = previousX + (x - previousX) * mid
          local mixY = previousY + (y - previousY) * mid
          if toGamut(mixX, mixY, ray.luminance) then low = mid else high = mid end
        end
        return 2 * (n - 1 + low)
      end
      previousX, previousY = x, y
    end
    return 2 * ray.last
  end

  local function forward(ray, chroma)
    if chroma == 0 then return {ray.luminance, ray.luminance, ray.luminance} end
    local index = math.floor(chroma / 2)
    local x, y = knot(ray, index)
    local fraction = chroma / 2 - index
    if fraction > 0 then
      local nextX, nextY = knot(ray, index + 1)
      x = x + (nextX - x) * fraction
      y = y + (nextY - y) * fraction
    end
    return toGamut(x, y, ray.luminance)
  end

  local function neutral(luminance)
    return {linear = {luminance, luminance, luminance}, mappedChroma = 0, status = "neutral"}
  end

  local function clampValue(value)
    return math.max(0, math.min(10, value))
  end

  function model:maxChroma(hue, value)
    if not hue or value <= 0 or value >= 10 then return 0 end
    return boundary(prepare(self, hue, munsell.valueLuminance(value)))
  end

  function model:toLinear(hue, value, chroma)
    value = clampValue(value)
    local luminance = munsell.valueLuminance(value)
    if not hue or chroma <= 0 or value == 0 or value == 10 then return neutral(luminance) end
    local ray = prepare(self, hue, luminance)
    local mapped = math.min(chroma, boundary(ray))
    local linear = forward(ray, mapped)
    return {linear = linear, mappedChroma = mapped, status = mapped < chroma and "mapped" or "modeled"}
  end

  function model:toRGB(hue, value, chroma)
    local result = self:toLinear(hue, value, chroma)
    result.rgb = srgb.encode(result.linear)
    return result
  end

  function model:toOccupancy(hue, value, occupancy)
    value = clampValue(value)
    local luminance = munsell.valueLuminance(value)
    local result
    if not hue or occupancy <= 0 or value == 0 or value == 10 then
      result = neutral(luminance)
    else
      local ray = prepare(self, hue, luminance)
      local chroma = math.min(1, occupancy) * boundary(ray)
      result = {linear = forward(ray, chroma), mappedChroma = chroma, status = "modeled"}
    end
    result.rgb = srgb.encode(result.linear)
    return result
  end

  local function errorSquared(lab1, lab2)
    local l, a, b = lab1[1] - lab2[1], lab1[2] - lab2[2], lab1[3] - lab2[3]
    return l * l + a * a + b * b
  end

  local function projectChroma(ray, maxChroma, targetX, targetY)
    local previousX, previousY = neutralX, neutralY
    local chroma, best = 0, math.huge
    for n = 1, math.ceil(maxChroma / 2) do
      local x, y = knot(ray, n)
      local dx, dy = x - previousX, y - previousY
      local length = dx * dx + dy * dy
      if length > 0 then
        local fraction = ((targetX - previousX) * dx + (targetY - previousY) * dy) / length
        fraction = math.max(0, math.min(1, maxChroma / 2 - n + 1, fraction))
        local dX, dY = previousX + fraction * dx - targetX, previousY + fraction * dy - targetY
        local error = dX * dX + dY * dY
        if error < best then chroma, best = 2 * (n - 1 + fraction), error end
      end
      previousX, previousY = x, y
    end
    return chroma
  end

  local function invert(self, rgb)
    local linear = srgb.decode(rgb)
    if linear[1] == linear[2] and linear[2] == linear[3] then
      return {value = munsell.luminanceValue(linear[1]), chroma = 0,
        occupancy = 0, status = "neutral", error = 0}
    end

    local xyz = srgb.toXYZC(linear)
    local sum, luminance = xyz[1] + xyz[2] + xyz[3], xyz[2]
    local targetX, targetY = xyz[1] / sum, luminance / sum
    local value = munsell.luminanceValue(luminance)
    local targetLab = srgb.toOKLab(linear)
    local bestHue, bestChroma, bestMax, bestError = 0, 0, 0, math.huge

    local function explore(hue)
      local ray = prepare(self, hue, luminance)
      local bound = boundary(ray)
      local chroma = projectChroma(ray, bound, targetX, targetY)
      local error = errorSquared(targetLab, srgb.toOKLab(forward(ray, chroma)))
      if error < bestError then
        bestHue, bestChroma, bestMax, bestError = hue % 100, chroma, bound, error
      end
    end

    for hue = 0, 95, 5 do explore(hue) end
    local step = 2.5
    for _ = 1, 10 do
      local anchor = bestHue
      explore(anchor - step)
      explore(anchor + step)
      step = step / 2
    end

    local error = math.sqrt(bestError)
    return {
      hue = bestChroma > 0 and bestHue or nil,
      value = value,
      chroma = bestChroma,
      occupancy = bestMax > 0 and bestChroma / bestMax or 0,
      status = error > inverseTolerance and "approximate" or "modeled",
      error = error,
    }
  end

  function model:fromRGB(rgb)
    local cached = self.inverseCache[rgb]
    if cached then return cached end

    local result = invert(self, rgb)
    local slot = self.nextCacheSlot
    local evicted = self.cachedKeys[slot]
    if evicted then self.inverseCache[evicted] = nil end
    self.cachedKeys[slot], self.inverseCache[rgb] = rgb, result
    self.nextCacheSlot = slot % cacheSize + 1
    return result
  end

  return munsell
end