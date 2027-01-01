-- Weapon photos (0.39.0): when they are saved and under which name.
-- lua5.4 tools/photos-test.lua, from the repository root
local S = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local dir = os.tmpname(); os.remove(dir); dir = dir .. "-"
local logs, ms = {}, 0
local function valid(o) return type(o) == "table" and not o.gone end
local function field(o, key) return type(o) == "table" and o[key] or nil end
local gearview = dofile(S .. "gearview.lua")({ log = print, try = pcall, valid = valid, field = field, dir = dir, scripts = S })
local photos = dofile(S .. "photos.lua")({ log = function(m) logs[#logs + 1] = m end, valid = valid, field = field, dir = dir, gearview = gearview, now = function() return ms end,
    bright = dofile(S .. "bright.lua") })
local I = "/Game/Blueprints/InventorySystem/Items/"
local PATHS = { ID_SR = I .. "Weapons/SR/ID_SR.ID_SR", ID_AK = I .. "Weapons/AK/ID_AK.ID_AK", ID_Cup = I .. "Barter/Cup/ID_Cup.ID_Cup",
    ID_Sup = I .. "Attachments/Muzzle/Sup/ID_Sup.ID_Sup", ID_Mag = I .. "Attachments/Mag/Mag/ID_Mag.ID_Mag", ID_A = I .. "Ammunition/A/ID_A.ID_A" }
local function content(name) local f = io.open(dir .. name, "rb"); if not f then return nil end; local s = f:read("a"); f:close(); return s:sub(1, 8) end
local function target(address, picture, bytes) return { class = "TextureRenderTarget2D", picture = picture, bytes = bytes or 40000,
    GetAddress = function() return address end } end
local function cell(id, uid, icon, worn) return { ContainerItem = { ItemDefinition = { full = "IRRItemDefinition " .. PATHS[id] }, ItemUID = uid }, IconTexture = icon, bEquipped = worn } end
local cells, exports = {}, 0
FindAllOf = function(class) assert(class == "W_InventoryItem_C"); return cells end
StaticFindObject = function() return { ExportRenderTarget = function(_, _, icon, folder, name)
    exports = exports + 1
    local f = io.open(folder .. name, "wb"); f:write((icon.picture .. string.rep(" ", icon.bytes)):sub(1, icon.bytes)); f:close()
end } end
local controller = { bShowMouseCursor = false }
local read = { fullName = function(o) return o and o.full end, className = function(o) return o.class end, uid = function(v) return v end, context = function() return controller end }
local function run(seconds, own) for _ = 1, seconds * 10 do ms = ms + 100; photos.poll(100, read, own) end end

local sr = cell("ID_SR", "a1", target(1, "sr-one"), true)
cells = { sr, cell("ID_AK", "b1", target(2, "ak-one")), cell("ID_Cup", "c1", target(3, "cup")),
    cell("ID_AK", "00000000-0", target(4, "shop")), cell("ID_AK", "b2", { class = "Texture2D", GetAddress = function() return 5 end }) }
run(5)
assert(exports == 0, "nothing without an open inventory")
controller.bShowMouseCursor = true
run(5)
assert(content("photo-ID_SR-a1.png") == "sr-one  " and content("photo-ID_SR.png") == "sr-one  ", "the carried rifle must be saved")
assert(content("photo-ID_AK-b1.png") == "ak-one  " and not content("photo-ID_AK.png"), "a stash weapon only under its uid")
assert(not content("photo-ID_Cup-c1.png") and not content("photo-ID_AK-00000000-0.png") and not content("photo-ID_AK-b2.png"), "only own weapons, only render targets")
local before = exports
run(20)
assert(exports == before, "nothing again while the game draws nothing new: " .. exports - before)
photos.redrawn(); run(1)
assert(exports == before + 1, "a new picture: the carried one again, at once: " .. exports - before)

-- the raid starts with a suppressor: its own file, which a rebuild leaves alone
local function item(id, uid, mother, n) return { id = id, uid = uid, mother = mother, n = n or 1 } end
local with = { item("ID_SR", "a1"), item("ID_Sup", "s", "a1"), item("ID_Mag", "m", "a1"), item("ID_A", "r", "m", 20) }
local without = { item("ID_Mag", "m", "a1"), item("ID_SR", "a1"), item("ID_A", "r", "m", 3) }
local function key(list) return gearview.photoKey(gearview.weapons(list, PATHS)[1]) .. ".png" end
assert(key(with) ~= key(without), "other attachments, other photo")
assert(key(with) == key({ with[4], with[3], with[2], with[1] }), "the order does not matter")
do -- a photo file of an earlier session must not become the picture of a new build
    local f = io.open(dir .. "photo-ID_AK-old.png", "wb"); f:write("old"); f:close()
    local list = { item("ID_AK", "old") }
    photos.keep(list, PATHS, true)
    assert(not content(key(list)), "an old photo stands for the new build")
    os.remove(dir .. "photo-ID_AK-old.png")
end
photos.keep(with, PATHS, true)
assert(content(key(with)) == "sr-one  ", "the photo of the raid's start")
photos.forget()
run(30, { a1 = true }) -- map change, in the raid: the same cell has a new target
sr.IconTexture = target(9, "sr-two")
local quiet = exports
run(6, { a1 = true }); photos.redrawn(); run(6, { a1 = true })
assert(exports == quiet, "in a raid nothing while the weapon has its photo (0.44.0)")
photos.keep(without, PATHS, false, ms)
assert(not content(key(without)), "changed after the photo: not its picture")
run(1, { a1 = true }) -- keep asked for a new one
photos.keep(without, PATHS, false, ms - 1000)
assert(content(key(without)) == "sr-two  " and content(key(with)) == "sr-one  ", "the rebuilt weapon has its own photo, the old one stays")
-- an old photo must not stand for new attachments in the raid
controller.bShowMouseCursor = false
run(60, { a1 = true })
local bare = { item("ID_SR", "a1") }
photos.keep(bare, PATHS, false, ms - 10000)
assert(not content(key(bare)), "a photo from before the change is not the weapon of now")
-- in a raid nobody else's weapons; empty pictures and shared targets never replace a good one
controller.bShowMouseCursor = true
cells = { cell("ID_AK", "enemy", target(20, "enemy"), true), cell("ID_SR", "a1", target(21, "blank", 900), true) }
run(6, { a1 = true })
assert(not content("photo-ID_AK-enemy.png"), "an enemy's weapon is not the player's")
assert(content("photo-ID_SR-a1.png") == "sr-two  " and not content("photo-new.png"), "an empty picture must not replace a good one")
local shared = target(22, "wrong")
cells = { cell("ID_SR", "a1", shared, true), cell("ID_Cup", "c1", shared) }
run(6)
assert(content("photo-ID_SR-a1.png") == "sr-two  ", "a render target used twice is not trusted")
-- 0.44.0: a photo of the engine is corrected in all its files, once. 2 x 2
-- pixels, linear 14 / 44 / 91 / clear; rows with the filters Sub and Up
do
    local function chunk(kind, data) -- the checksums of the engine are not looked at
        return string.pack(">I4", #data) .. kind .. data .. "\0\0\0\0"
    end
    local raw = "\1" .. string.char(14, 14, 14, 255, 30, 30, 30, 0) .. "\2" .. string.char(77, 77, 77, 0, 9, 9, 9, 1)
    local png = "\137PNG\r\n\26\n" .. chunk("IHDR", string.pack(">I4I4BBBBB", 2, 2, 8, 6, 0, 0, 0))
        .. chunk("IDAT", "\x78\x01\1" .. string.pack("<I2I2", #raw, ~#raw & 0xFFFF) .. raw .. "\0\0\0\0") .. chunk("IEND", "") .. "rest of the buffer"
    local bright = dofile(S .. "bright.lua")
    local done = assert(bright.now(png))
    assert(bright.is(done) and not bright.is(png) and not bright.now(done) and not bright.now("no picture"), "marked, never twice")
    -- 14 -> 66, 44 -> 115, 91 -> 161, like in the inventory (backlog no. 33); clear ones are empty
    assert(done:find(string.char(66, 66, 66, 255, 115, 115, 115, 255), 1, true), "first row")
    assert(done:find(string.char(161, 161, 161, 255), 1, true), "second row")
    -- a pistol (60-430 x 128-384) in the Loadout's cell: whole, in the middle; a rifle 1:1
    local side, x, y = gearview.place(600, 200, 512, 1, 1, 60, 128, 430, 384)
    local scale = side / 512
    assert(y + 128 * scale >= 7.9 and y + 384 * scale <= 192.1 and math.abs(x + 245 * scale - 300) < 0.1, "the pistol must fit")
    side, x, y = gearview.place(600, 200, 512, 1, 0.65, 60, 128, 430, 384)
    assert(math.abs(256 * side / 512 - 119.6) < 0.1 and math.abs(y + 256 * side / 512 - 100) < 0.1, "a handgun smaller, still in the middle")
    assert(gearview.place(600, 200, 512, 1, 1, 20, 187, 493, 326) == 512, "the rifle stays as big as it was")
    assert(gearview.place(600, 200, 512, 1, 1) == nil, "no box: as before")
    -- where the weapon lies (0.44.3); one without the box gets it, as bright as before
    assert(table.concat({ bright.box(done) }, " ") == "0 0 2 2", "box: " .. table.concat({ bright.box(done) }, " "))
    local again = assert(bright.now(done, true))
    assert(again == done, "a second run with keep must change nothing")
    for _, name in ipairs({ "photo-ID_SR-old.png", "photo-ID_SR-cold.png" }) do
        local f = io.open(dir .. name, "wb"); f:write(png); f:close()
        photos.check(name); photos.check(name)
    end
    local open, count = io.open, 0
    io.open = function(path, mode)
        if tostring(path):find("photo-bright.tmp", 1, true) and mode == "wb" then count = count + 1 end
        return open(path, mode)
    end
    for _ = 1, 200 do photos.work() end
    io.open = open
    for _, name in ipairs({ "photo-ID_SR-old.png", "photo-ID_SR-cold.png" }) do
        local f = io.open(dir .. name, "rb"); assert(f:read("a") == done, name .. " not corrected"); f:close()
        os.remove(dir .. name)
    end
    assert(count == 2, "each once: " .. count)
end
for _, name in ipairs({ "photo-ID_SR-a1.png", "photo-ID_SR.png", "photo-ID_AK-b1.png", key(with), key(without) }) do os.remove(dir .. name) end
print("photos-test ok: " .. #logs .. " log lines")

do -- 1.0.7: a pistol of a mod, outside the game's item folders (Steel and Kevlar, HK MK23)
    gearview.tagName = function(tag) return tag and tag.name end
    PATHS.ID_SK_MK23 = "/Game/Mods/SteelKevlarB2G/ID_SK_MK23.ID_SK_MK23"
    local tag = { name = "Inventory.Items.Weapons.Pistol.HK MK23 SOCOM" }
    local pistol = cell("ID_SK_MK23", "e1", target(77, "mk23-one"), true)
    pistol.ContainerItem.ItemDefinition.ItemIdentifier = tag
    cells, controller.bShowMouseCursor = { pistol }, true
    run(8)
    assert(content("photo-ID_SK_MK23-e1.png") == "mk23-one", "a weapon of a mod must be photographed")
    local list = { item("ID_SK_MK23", "e1") }
    local looks = { ID_SK_MK23 = gearview.look({ ItemIdentifier = tag, ItemAppearance = {} }, PATHS.ID_SK_MK23) }
    photos.keep(list, PATHS, true, nil, looks)
    local weapon = gearview.weapons(list, PATHS, looks)[1]
    assert(weapon and content(gearview.photoKey(weapon) .. ".png") == "mk23-one", "the raid must keep its photo")
    for _, name in ipairs({ "photo-ID_SK_MK23-e1.png", "photo-ID_SK_MK23.png", gearview.photoKey(weapon) .. ".png" }) do os.remove(dir .. name) end
    print("photos-test ok: a weapon of a mod")
end
