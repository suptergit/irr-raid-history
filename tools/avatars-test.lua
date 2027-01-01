-- The players' Steam pictures (0.50.16): what is saved, once, and read back.
-- lua5.4 tools/avatars-test.lua, from the repository root
local S = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local dir = os.tmpname(); os.remove(dir); dir = dir .. "-"
local logs, drawn, released = {}, nil, 0
function FName(s) return s end
local function try(f) local ok, v = pcall(f); if ok then return v end end
local function text(s) return { ToString = function() return s end } end
local function tex(name) return { GetFullName = function() return name end } end
local function entry(name, texture) return { OwningPlayerState = name and { DisplayName = text(name) }, W_IRR_Button_Small = { Icon = { Brush = { ResourceObject = texture } } } } end
local bar = { entry("Me", tex("Texture2D /Engine/Transient.Texture2D_5")), entry("Loading", tex("Texture2D /Game/UI/plus.plus")), entry(nil) }
FindAllOf = function(class) assert(class == "W_IRR_PartyPlayer_C"); return bar end
local objects = {
    ["/Script/Engine.Default__KismetRenderingLibrary"] = {
        CreateRenderTarget2D = function(_, _, w, h, format) assert(w == 64 and h == 64 and format == 3); return { target = true } end,
        DrawMaterialToRenderTarget = function(_, _, target, material) assert(target.target); drawn = material.SlateUI end,
        ExportRenderTarget = function(_, _, _, folder, name) local f = io.open(folder .. name, "wb"); f:write(drawn:GetFullName()); f:close() end,
        ReleaseRenderTarget2D = function() released = released + 1 end,
        ImportFileAsTexture2D = function(_, _, path) local f = io.open(path, "rb"); local s = f:read("a"); f:close(); return { picture = s } end },
    ["/Script/Engine.Default__KismetMaterialLibrary"] = { CreateDynamicMaterialInstance = function() return {
        SetTextureParameterValue = function(self, key, value) self[key] = value end, SetVectorParameterValue = function() end } end },
}
StaticFindObject = function(path) return objects[path] or (path:find("Widget3DPassThrough", 1, true) and {}) or nil end
local avatars = dofile(S .. "avatars.lua")({ log = function(m) logs[#logs + 1] = m end, try = try, valid = function(o) return type(o) == "table" end,
    field = function(o, k) return o[k] end, dir = dir, context = function() return {} end, opaque = function(png) return png end })
for _ = 1, 100 do avatars.poll(100) end
local read = avatars.reader({})
assert(read("Me").picture:find("Texture2D_5"), "the picture is saved and read")
assert(read("Loading") == nil and read(nil) == nil and read("Other") == nil, "no picture of the game's own icons")
assert(released == 1, "saved once: " .. released)
assert(not avatars.file("Me"):find("Me") and avatars.file("Me") ~= avatars.file("Mf"), "no name in the file name")
bar = { entry("Loading", tex("Texture2DDynamic /Engine/Transient.X")) }
for _ = 1, 100 do avatars.poll(100) end
assert(avatars.reader({})("Loading"), "saved when it has loaded")
for _, line in ipairs(logs) do assert(not line:find("Loading"), "no names in the log") end
os.remove(dir .. avatars.file("Me")); os.remove(dir .. avatars.file("Loading"))
-- the transparency goes, for all filters of a row: a colour gradient
do
    local bright = dofile(S .. "bright.lua")
    local f = io.open("tools/fixtures/transparent.png", "rb"); local png = f:read("a"); f:close()
    local solid = assert(bright.opaque(png))
    f = io.open(dir .. "solid.png", "wb"); f:write(solid); f:close()
    local p = io.popen("python3 -c \"import sys;from PIL import Image;a=Image.open(sys.argv[1]);b=Image.open(sys.argv[2]);b.load();print(b.mode,a.convert('RGBA').tobytes()[0::4]==b.convert('RGBA').tobytes()[0::4] and a.convert('RGBA').tobytes()[2::4]==b.convert('RGBA').tobytes()[2::4],min(b.convert('RGBA').tobytes()[3::4]))\" tools/fixtures/transparent.png " .. dir .. "solid.png")
    local result = p:read("a"); p:close(); os.remove(dir .. "solid.png")
    assert(result:find("^RGB True 255"), "opaque: " .. result)
end
print("avatars-test ok")
