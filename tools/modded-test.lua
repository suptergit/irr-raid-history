-- Items of mods: their icon has a name of its own, and they may lie outside the
-- game's item folders. lua5.4 tools/modded-test.lua, from the repository root
local S = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local function valid(o) return type(o) == "table" and not o.gone end
local function field(o, key) return type(o) == "table" and o[key] or nil end
local function try(fn) local ok, value = pcall(fn); if ok then return value end end
local function text(value) return { ToString = function() return value end } end
local gearview = dofile(S .. "gearview.lua")({ log = print, try = try, valid = valid, field = field, dir = "/nowhere/", scripts = S })
gearview.tagName = function(tag) return tag and tag.name end
local assets, loads = {}, {}
StaticFindObject = function() return nil end
LoadAsset = function(path) loads[path] = (loads[path] or 0) + 1; return assets[path] end
-- as UE4SS 4.0.0 gives a soft pointer: GetObjectID, then GetAssetPathName
local function definition(icon, tag)
    return { ItemIdentifier = { name = tag }, ItemAppearance = { Name = text("Item"), Abbreviation = text("It"), SnapSettings = {
        ItemIcon = { GetObjectID = function() return { GetAssetPathName = function() return text(icon) end } end } } } }
end

-- where an item belongs
local I = "/Game/Blueprints/InventorySystem/Items/"
local rifle = "/Game/Mods/SomePack/ID_Carbine.ID_Carbine"
assert(gearview.placeOf(I .. "Barter/Cup/ID_Cup.ID_Cup", { ItemIdentifier = { name = "Inventory.Items.Weapons.Rifle.Cup" } }):find("/Barter/", 1, true),
    "in the game's folders the folder decides")
assert(gearview.placeOf(rifle, definition("None", "Inventory.Items.Weapons.Rifle.Carbine")) == "/Items/Weapons/Rifle/Carbine", "the game's tag")
assert(gearview.placeOf(rifle, definition("None", "Inventory.Items.Gear.Armored Rig.Big")):find("/Gear/ArmoredRig/", 1, true), "spaces in a tag")
assert(gearview.kindOf(gearview.placeOf("/Game/SomePack/Weapons/Rifle/X/ID_X.ID_X", definition("None", "None"))) == "weapon", "no tag: a folder of that name")
assert(gearview.placeOf(rifle, definition("None", "None")) == rifle and gearview.placeOf(nil) == "", "nothing known: as before")

-- a weapon and its magazine from such a pack: recorded, in the tree, in Loot & Lost
local mag = "/Game/Mods/SomePack/ID_CarbineMag.ID_CarbineMag"
local names = { ID_Carbine = gearview.look(definition("None", "Inventory.Items.Weapons.Rifle.Carbine"), rifle),
    ID_CarbineMag = gearview.look(definition("None", "Inventory.Items.Attachments.Mag.Carbine 30rnd"), mag),
    ID_Cup = gearview.look(definition("None", "Inventory.Items.Barter.Cup"), I .. "Barter/Cup/ID_Cup.ID_Cup") }
assert(names.ID_Carbine.place and not names.ID_Cup.place, "the place is only kept where the folder does not say it")
local paths = { ID_Carbine = rifle, ID_CarbineMag = mag }
local list = { { id = "ID_Carbine", uid = "a", n = 1 }, { id = "ID_CarbineMag", uid = "b", mother = "a", n = 1 } }
local tree = gearview.tree(list, paths, names)
assert(#tree.weapons == 1 and #tree.pockets == 0, "a rifle of a mod is a weapon")
local parts, mags = gearview.parts(tree.weapons[1])
assert(#parts == 0 and #mags == 1, "its magazine is one")
assert(#gearview.weapons(list, paths, names) == 1, "it gets a photo")
local loot = gearview.changes({ start = {}, last = list, paths = paths, names = names }, false)
assert(#loot == 1 and loot[1].kind == "weapon" and #loot[1].parts == 1, "one whole weapon in Loot & Lost")

-- the icon the item names itself, read once
local round = I .. "Ammunition/Rounds/762x51/762x51_M993/ID_762x51_M993.ID_762x51_M993"
assets[round] = definition(I .. "Ammunition/Rounds/762x51/762x51_M993/Material/T_M993_Icon.T_M993_Icon")
assert(gearview.iconOf(round):find("/T_M993_Icon%.T_M993_Icon$") and gearview.iconOf(round), "the item's own icon")
assert(loads[round] == 1, "the item is loaded once")
assets[rifle] = definition("None")
assert(gearview.iconOf(rifle) == nil and gearview.iconOf(rifle) == nil and loads[rifle] == 1, "no icon: not asked again")
assert(gearview.iconOf("/Game/Gone/ID_Gone.ID_Gone") == nil, "the mod is gone")

print("modded-test ok: place, kind, weapon, Loot & Lost, own icon")
