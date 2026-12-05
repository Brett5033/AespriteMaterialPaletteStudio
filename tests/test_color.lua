local file = debug.getinfo(1, "S").source:sub(2)
local root = assert(file:match("^(.*[/\\])tests[/\\][^/\\]+$"), "Run using an absolute script path")
local modules = {}
local function loadModule(name)
  if not modules[name] then
    local module = dofile(root .. name)
    modules[name] = type(module) == "function" and module(loadModule) or module
  end
  return modules[name]
end

local srgb = loadModule("lib/srgb.lua")
local munsell = loadModule("lib/munsell.lua")
local model = assert(munsell.load(root .. "data/munsell-model.bin"))
local ramp = loadModule("lib/ramp.lua")

local function distance(a, b)
  return ((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2) ^ 0.5
end

local function summary(rows)
  table.sort(rows)
  return rows[math.ceil(#rows * 0.95)], rows[#rows]
end

assert(munsell.hueNotation(5) == "5R")
assert(munsell.hueNotation(10) == "10R")
assert(munsell.hueNotation(15) == "5YR")
assert(munsell.hueNotation(0) == "10RP")
assert(munsell.hueNotation(99.995) == "10RP")
assert(munsell.hueNotation(nil) == "N")
local seam = model:toLinear(0.001, 5.3, 3).linear
assert(distance(seam, model:toLinear(99.999, 5.3, 3).linear) < 1e-4)
local x, y = 0.31006, 0.31616
for _, light in ipairs({0.05, 0.5, 1}) do
  assert(distance({light, light, light}, srgb.fromXYYC(x, y, light)) < 1e-12)
end
for _, rgb in ipairs({"#314158", "#A817E5", "#E8F8F0"}) do
  local expected = srgb.decode(rgb)
  local xyz = srgb.toXYZC(expected)
  local sum = xyz[1] + xyz[2] + xyz[3]
  assert(distance(expected, srgb.fromXYYC(xyz[1] / sum, xyz[2] / sum, xyz[2])) < 1e-12)
end

local forwardErrors, mapped = {}, 0
local fixture = assert(io.open(root .. "tests/fixtures/forward.csv", "r"))
fixture:read("*l")
for line in fixture:lines() do
  local values = {}
  for number in line:gmatch("[^,]+") do values[#values + 1] = assert(tonumber(number)) end
  local hue, value, chroma, r, g, b = table.unpack(values)
  local sampled = model:toLinear(hue, value, chroma)
  local measured = distance(srgb.toOKLab(sampled.linear), srgb.toOKLab({r, g, b}))
  forwardErrors[#forwardErrors + 1] = measured
  if sampled.status == "mapped" then mapped = mapped + 1 end
end
fixture:close()
local forward95, forwardMax = summary(forwardErrors)
print(string.format("Forward (%d reference points, %d mapped): p95 %.6f, max %.6f Delta E OK",
  #forwardErrors, mapped, forward95, forwardMax))
assert(#forwardErrors >= 1000)
assert(forward95 <= 0.01 and forwardMax <= 0.03, "Forward error exceeds the quality gate")

local settings = {
  shadow = {count = 3, valueStep = 0.85, influence = 0.35, curve = 1.5, chromaMultiplier = 1},
  highlight = {count = 2, valueStep = 0.85, influence = 0.3, curve = 1.5, chromaMultiplier = 1},
}
local targets = {dark = "#283B52", light = "#F4E7C8"}
local inverseErrors, supportedErrors, approximations = {}, {}, {}
local function checkRamp(rgb, options)
  local generated = ramp.generate(model, {baseRgb = rgb}, targets, options or settings)
  local base, previous = nil, -1
  local included = {}
  for _, shade in ipairs(generated.shades) do
    local r, g, b = srgb.bytes(shade.rgb)
    assert(srgb.hex(r, g, b) == shade.rgb)
    local value = srgb.toXYZC(srgb.decode(shade.rgb))[2]
    assert(value > previous, "Non-monotonic generated ramp for " .. rgb)
    previous = value
    included[shade.offset] = true
    if shade.offset == 0 then base = shade.rgb end
  end
  for _, diagnostic in ipairs(generated.diagnostics) do
    if diagnostic.code == "collision" or diagnostic.code == "unavailable" then
      included[diagnostic.offset] = true
    end
  end
  for offset = -((options or settings).shadow.count), (options or settings).highlight.count do
    assert(included[offset], "Missing offset " .. offset .. " without a diagnostic")
  end
  assert(base == rgb, "Base bytes changed")
  return generated
end

local function checkRGB(rgb)
  local hvc = model:fromRGB(rgb)
  local roundTrip = model:toLinear(hvc.hue, hvc.value, hvc.chroma)
  local error = distance(srgb.toOKLab(roundTrip.linear), srgb.toOKLab(srgb.decode(rgb)))
  inverseErrors[#inverseErrors + 1] = error
  if hvc.status == "approximate" then
    approximations[#approximations + 1] = string.format("%s,%.8f", rgb, error)
  else
    supportedErrors[#supportedErrors + 1] = error
  end
  checkRamp(rgb)
end

for grey = 0, 255 do
  local rgb = srgb.hex(grey, grey, grey)
  local hvc = model:fromRGB(rgb)
  assert(not hvc.hue and hvc.chroma == 0 and hvc.status == "neutral")
  assert(model:toRGB(nil, hvc.value, 0).rgb == rgb)
  checkRGB(rgb)
end
for _, rgb in ipairs({"#FF0000", "#00FF00", "#0000FF", "#FFFF00", "#FF00FF", "#00FFFF",
  "#010001", "#000100", "#010100", "#FFFEFF", "#FEFFFE", "#FFFEFD"}) do
  checkRGB(rgb)
end

local state = 725839443
for _ = 1, 1000 do
  -- Use the high bytes of a fixed unsigned LCG across all Lua builds.
  state = (1664525 * state + 1013904223) & 0xffffffff
  checkRGB(string.format("#%06X", state >> 8))
end
local inverse95, inverseMax = summary(inverseErrors)
local supported95, supportedMax = summary(supportedErrors)
print(string.format("Inverse (%d RGB samples, %d approximate): p95 %.6f, max %.6f Delta E OK",
  #inverseErrors, #approximations, inverse95, inverseMax))
print(string.format("Supported inverse (%d): p95 %.6f, max %.6f Delta E OK",
  #supportedErrors, supported95, supportedMax))
assert(#inverseErrors >= 1000 and supported95 <= 0.015 and #supportedErrors >= 1100)

local rgbReport = app and app.params["rgb-report"] or os.getenv("MPS_RGB_REPORT")
if rgbReport then
  local output = assert(io.open(rgbReport, "wb"))
  output:write("rgb,deltaE_OK\n", table.concat(approximations, "\n"), "\n")
  output:close()
end

local lightEnvelope = {}
for _, hue in ipairs({5, 25, 45, 65}) do
  local low, middle, high = model:maxChroma(hue, 2.3), model:maxChroma(hue, 5.3), model:maxChroma(hue, 9.4)
  assert(middle > 0 and low ~= high)
  local mapped = model:toRGB(hue, 5.3, 99)
  assert(mapped.status == "mapped" and mapped.mappedChroma == middle)
  lightEnvelope[#lightEnvelope + 1] = middle
end
assert(lightEnvelope[1] ~= lightEnvelope[2])

local function has(result, code)
  for _, diagnostic in ipairs(result.diagnostics) do
    if diagnostic.code == code then return true end
  end
  return false
end

local zero = {hue = nil, occupancy = 0}
local h1, h2 = {hue = 5, occupancy = 0.8}, {hue = 55, occupancy = 0.8}
local opts = {curve = 1.5, influence = 0, chromaMultiplier = 1}
local hue, q = ramp.influencedChroma(h1, h2, opts, 1)
assert(math.abs(hue - 5) < 1e-10 and math.abs(q - 0.8) < 1e-10)
opts.influence = 1
hue, q = ramp.influencedChroma(h1, h2, opts, 1)
assert(math.abs(hue - 55) < 1e-10 and math.abs(q - 0.8) < 1e-10)
opts.influence = 0.5
hue, q = ramp.influencedChroma(h1, h2, opts, 1)
assert(not hue and q == 0)
hue, q = ramp.influencedChroma(zero, h2, opts, 1)
assert(math.abs(hue - 55) < 1e-10 and math.abs(q - 0.4) < 1e-10)
hue, q = ramp.influencedChroma(h1, zero, opts, 1)
assert(math.abs(hue - 5) < 1e-10 and math.abs(q - 0.4) < 1e-10)

assert(has(checkRamp("#000000"), "unavailable"))
assert(has(checkRamp("#FFFFFF"), "unavailable"))
assert(has(checkRamp("#050505"), "compressed"))
local baseOnly = checkRamp("#1122AA", {shadow = {count = 0}, highlight = {count = 0}})
assert(#baseOnly.shades == 1)
local singleSide = checkRamp("#1122AA", {shadow = {count = 0}, highlight = settings.highlight})
assert(#singleSide.shades >= 2 and singleSide.shades[1].offset == 0)
local override = ramp.generate(model, {baseRgb = "#555555", manualShades = {["-1"] = "#FFFFFF"}}, targets, settings)
assert(has(override, "manual-order") and override.shades[3].manual and override.shades[3].rgb == "#FFFFFF")
local duplicate = ramp.generate(model, {baseRgb = "#555555", manualShades = {["-1"] = "#555555"}}, targets, settings)
assert(has(duplicate, "duplicate") and has(duplicate, "low-contrast"))

local compressedSettings = {
  shadow = {count = 3, valueStep = 0.01, influence = 0.35, curve = 1.5, chromaMultiplier = 1},
  highlight = {count = 2, valueStep = 0.01, influence = 0.3, curve = 1.5, chromaMultiplier = 1},
}
assert(has(checkRamp("#57757E", compressedSettings), "collision"))

local function exactRamp(base, expected)
  local colors = {}
  for _, shade in ipairs(checkRamp(base).shades) do colors[#colors + 1] = shade.rgb end
  assert(table.concat(colors, " ") == expected, "Golden ramp changed for " .. base)
end
exactRamp("#57757E", "#25353E #344952 #455F68 #57757E #708B91 #8DA09F")
exactRamp("#808080", "#3B414A #51555B #696A6D #808080 #999690 #B5AC98")
exactRamp("#FFFF00", "#96BD6E #B8D458 #D1EC35 #FFFF00 #F6FFD0 #FEFFF2")

local before = os.clock()
for _ = 1, 100 do
  checkRamp("#57757E")
end
print(string.format("Cached preview: %.3f ms/ramp", (os.clock() - before) * 10))
before = os.clock()
for i = 1, 100 do
  checkRamp(string.format("#%06X", (i * 2654435761) & 0xffffff))
end
print(string.format("100 mixed-material previews: %.1f ms", (os.clock() - before) * 1000))
print("Color and ramp tests passed")
