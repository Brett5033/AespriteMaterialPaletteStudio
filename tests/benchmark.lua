local root = assert(app.params.root)
local session = assert(dofile(app.fs.joinPath(root, "runtime.lua")).new(root))
local project = session.load("lib/project.lua")
local ramp = session.load("lib/ramp.lua")
local p = project.new(session.generator, "Benchmark")
local function generate(material, lighting, settings)
    return ramp.generate(session.model, material, lighting, settings)
end
for i = 1, 100 do
    local rgb = string.format("#%02X%02X%02X", i * 179 % 256, i * 233 % 256, i * 53 % 256)
    project.newMaterial(p, "Material " .. i, rgb)
end

local start = os.clock()
project.previewAll(p, generate)
print(string.format("100 cold-base materials: %.1f ms", (os.clock() - start) * 1000))

local cachedLibraryTime = 0
for _ = 1, 5 do
    start = os.clock()
    project.previewAll(p, generate)
    cachedLibraryTime = cachedLibraryTime + os.clock() - start
end
print(string.format("100 cached-base materials: %.1f ms (mean of 5)", cachedLibraryTime * 200))

local times = {}
for _, material in ipairs(p.materials) do
    start = os.clock()
    project.preview(p, material, generate)
    times[#times + 1] = (os.clock() - start) * 1000
end
table.sort(times)
print(string.format("Cached six-color ramp: median %.3f ms, p95 %.3f ms, max %.3f ms",
    times[50], times[95], times[100]))