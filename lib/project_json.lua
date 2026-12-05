-- Decode with Aseprite, retaining JSON container types when converting to Lua.
local M = {}
local array = {}
local object = {}
local null = {}

function M.array(value)
  return setmetatable(value or {}, array)
end

function M.isArray(value)
  if type(value) ~= "table" or getmetatable(value) == object or getmetatable(value) == null then return false end
  local n = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key > #value or key % 1 ~= 0 then
      return false
    end
    n = n + 1
  end
  return n == #value
end

function M.isObject(value)
  if type(value) ~= "table" or getmetatable(value) == array or getmetatable(value) == null then return false end
  for key in pairs(value) do
    if type(key) ~= "string" then return false end
  end
  return true
end

local function fromDecoded(value)
  if type(value) ~= "userdata" then return value end
  local converted = {}
  for key, child in pairs(value) do converted[key] = fromDecoded(child) end
  if next(converted) then return setmetatable(converted, object) end
  -- Aseprite's pairs() iterates objects only. Access arrays by numeric
  -- index and retain null slots for structural validation.
  if tostring(value):sub(1, 1) == "[" then
    for i = 1, #value do
      local child = value[i]
      converted[i] = child == nil and setmetatable({}, null) or fromDecoded(child)
    end
    return setmetatable(converted, array)
  end
  return setmetatable(converted, object)
end

function M.decode(text, codec)
  return fromDecoded((codec or json).decode(text))
end

local function scalar(value, codec)
  -- json.encode expects a table, so encode one scalar via a single-element array.
  local encoded = assert(codec.encode({value}), "Could not encode JSON value.")
  return encoded:sub(2, -2)
end

local function encode(value, codec, indent)
  if type(value) ~= "table" then return scalar(value, codec) end
  if getmetatable(value) == null then return "null" end
  local entries = {}
  local nextIndent = indent .. "  "
  local isArray = getmetatable(value) == array or (#value > 0 and M.isArray(value))
  if isArray then
    for i, child in ipairs(value) do entries[i] = encode(child, codec, nextIndent) end
    if #entries == 0 then return "[]" end
    return "[\n" .. nextIndent .. table.concat(entries, ",\n" .. nextIndent) .. "\n" .. indent .. "]"
  end
  local keys = {}
  for key in pairs(value) do keys[#keys + 1] = key end
  table.sort(keys)
  for i, key in ipairs(keys) do
    entries[i] = scalar(key, codec) .. ": " .. encode(value[key], codec, nextIndent)
  end
  if #entries == 0 then return "{}" end
  return "{\n" .. nextIndent .. table.concat(entries, ",\n" .. nextIndent) .. "\n" .. indent .. "}"
end

function M.encode(value, codec)
  return encode(value, codec or json, "") .. "\n"
end

return M
