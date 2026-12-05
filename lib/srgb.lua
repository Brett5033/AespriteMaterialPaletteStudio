local srgb = {}
local abs = math.abs

function srgb.bytes(hex)
  if type(hex) ~= "string" or not hex:match("^#%x%x%x%x%x%x$") then
    error("Expected an RGB color in #RRGGBB format", 2)
  end
  return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
end

function srgb.hex(r, g, b)
  return string.format("#%02X%02X%02X", r, g, b)
end

local function decodeChannel(byte)
  local encoded = byte / 255
  if encoded <= 0.04045 then return encoded / 12.92 end
  return ((encoded + 0.055) / 1.055) ^ 2.4
end

local function encodeChannel(linear)
  -- The model maps chroma before encoding. Only numerical excursions reach this clamp.
  assert(linear >= -1e-8 and linear <= 1 + 1e-8, "Cannot encode an out-of-gamut sRGB channel")
  linear = math.max(0, math.min(1, linear))
  local encoded
  if linear <= 0.0031308 then
    encoded = linear * 12.92
  else
    encoded = 1.055 * linear ^ (1 / 2.4) - 0.055
  end
  return math.floor(encoded * 255 + 0.5)
end

function srgb.decode(hex)
  local r, g, b = srgb.bytes(hex)
  return {decodeChannel(r), decodeChannel(g), decodeChannel(b)}
end

function srgb.encode(linear)
  return srgb.hex(encodeChannel(linear[1]), encodeChannel(linear[2]), encodeChannel(linear[3]))
end

local function apply(m, v)
  local x, y, z = table.unpack(v)
  return {
    m[1] * x + m[2] * y + m[3] * z,
    m[4] * x + m[5] * y + m[6] * z,
    m[7] * x + m[8] * y + m[9] * z,
  }
end

local function product(lhs, rhs)
  local out = {}
  for row = 0, 2 do
    for col = 1, 3 do
      out[row * 3 + col] = lhs[row * 3 + 1] * rhs[col] +
        lhs[row * 3 + 2] * rhs[3 + col] + lhs[row * 3 + 3] * rhs[6 + col]
    end
  end
  return out
end

local toXYZ = {
  0.4123907992659595, 0.3575843393838780, 0.1804807884018343,
  0.2126390058715104, 0.7151686787677560, 0.0721923153607337,
  0.0193308187155919, 0.1191947797946259, 0.9505321522496607,
}
local fromXYZ = {
  3.2409699419045226, -1.5373831775700939, -0.4986107602930034,
  -0.9692436362808796, 1.8759675015077202, 0.0415550574071756,
  0.0556300796969937, -0.2039769588889765, 1.0569715142428786,
}
local bradford = {
  0.8951, 0.2664, -0.1614,
  -0.7502, 1.7135, 0.0367,
  0.0389, -0.0685, 1.0296,
}
local inverseBradford = {
  0.9869929054667123, -0.1470542564209901, 0.1599626516637312,
  0.4323052697233945, 0.5183602715367776, 0.0492912282128556,
  -0.0085286645751773, 0.0400428216540849, 0.9684866957875500,
}

local function white(x, y)
  return apply(bradford, {x / y, 1, (1 - x - y) / y})
end

local whiteD65 = white(0.3127, 0.329)
local whiteC = white(0.31006, 0.31616)
local function adaptation(source, target)
  return product(inverseBradford, product({
    target[1] / source[1], 0, 0,
    0, target[2] / source[2], 0,
    0, 0, target[3] / source[3],
  }, bradford))
end

local toIlluminantC = product(adaptation(whiteD65, whiteC), toXYZ)
local fromIlluminantC = product(fromXYZ, adaptation(whiteC, whiteD65))

function srgb.toXYZ(linear)
  return apply(toXYZ, linear)
end

function srgb.fromXYZ(xyz)
  return apply(fromXYZ, xyz)
end

function srgb.toXYZC(linear)
  return apply(toIlluminantC, linear)
end

function srgb.fromXYYC(x, y, Y)
  return apply(fromIlluminantC, {x * Y / y, Y, (1 - x - y) * Y / y})
end

local function cubeRoot(x)
  if x < 0 then return -abs(x) ^ (1 / 3) end
  return x ^ (1 / 3)
end

function srgb.toOKLab(linear)
  local r, g, b = table.unpack(linear)
  local l = cubeRoot(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  local m = cubeRoot(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  local s = cubeRoot(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  return {
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  }
end

return srgb