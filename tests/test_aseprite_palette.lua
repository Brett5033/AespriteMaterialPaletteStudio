-- Run with aseprite --batch --script tests/test_aseprite_palette.lua.
local root = app.fs.filePath(app.fs.filePath(debug.getinfo(1, "S").source:sub(2)))
local runtime = dofile(app.fs.joinPath(root, "runtime.lua"))
local session = assert(runtime.new(root))
local studioPalette = session.load("ui/aseprite_palette.lua")

assert(not studioPalette.availability(nil))
local sprite = Sprite(2, 2, ColorMode.RGB)
local image = sprite.cels[1].image
local originalPixel = app.pixelColor.rgba(38, 215, 66, 145)
image:putPixel(0, 0, originalPixel)

local original = Palette(3)
original:setColor(0, Color{r=47, g=83, b=123, a=77})
local slate, ochre = "#687C87", "#D3AF64"
original:setColor(1, studioPalette.color(slate))
original:setColor(2, studioPalette.color(slate))
sprite:setPalette(original)

local previousSteps = sprite.undoHistory.undoSteps
assert(studioPalette.apply(sprite, {slate, ochre, ochre, "#000000"}, false) == 2)
local current = sprite.palettes[1]
assert(#current == 5)
assert(current:getColor(0).alpha == 77)
assert(studioPalette.hex(current:getColor(0)) == "#2F537B")
assert(studioPalette.hex(current:getColor(1)) == slate)
assert(studioPalette.hex(current:getColor(2)) == slate)
assert(studioPalette.hex(current:getColor(3)) == ochre)
assert(studioPalette.hex(current:getColor(4)) == "#000000")
assert(studioPalette.apply(sprite, {slate, ochre, "#000000"}, false) == 0)
assert(sprite.undoHistory.undoSteps == previousSteps + 1)
assert(image:getPixel(0, 0) == originalPixel)

assert(studioPalette.apply(sprite, {ochre, slate}, true) == 2)
current = sprite.palettes[1]
assert(#current == 2)
assert(studioPalette.hex(current:getColor(0)) == ochre)
assert(studioPalette.hex(current:getColor(1)) == slate)
assert(image:getPixel(0, 0) == originalPixel)
assert(sprite.colorMode == ColorMode.RGB)
app.command.Undo()
assert(#sprite.palettes[1] == 5)
assert(sprite.cels[1].image:getPixel(0, 0) == originalPixel)

local master = {"#000000", slate, "#FFFFFF", "#000000", ochre, "#FFFFFF"}
assert(studioPalette.apply(sprite, master, false, true) == #master)
current = sprite.palettes[1]
assert(#current == 5 + #master and current:getColor(0).alpha == 77)
for index, rgb in ipairs(master) do
  assert(studioPalette.hex(current:getColor(5 + index - 1)) == rgb)
end
assert(studioPalette.apply(sprite, master, true, true) == #master)
current = sprite.palettes[1]
assert(#current == #master)
for index, rgb in ipairs(master) do
  assert(studioPalette.hex(current:getColor(index - 1)) == rgb)
end

local large = {}
for index = 1, 300 do large[index] = string.format("#%06X", index) end
assert(studioPalette.apply(sprite, large, true) == 300)
assert(#sprite.palettes[1] == 300)
sprite:close()

local indexed = Sprite(2, 2, ColorMode.INDEXED)
local indexedPalette = Palette(indexed.palettes[1])
for _, replace in ipairs({false, true}) do
  local count, reason = studioPalette.apply(indexed, {"#ABCDEF"}, replace)
  assert(count == nil and reason:find("Indexed"))
end
assert(indexed.palettes[1] == indexedPalette)
indexed:close()
print("Aseprite palette tests passed")
