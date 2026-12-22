-- Sell value (0.41.0). lua5.4 tools/prices-test.lua, from the repository root
local S = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local function try(f) local ok, v = pcall(f); if ok then return v end end
local function field(o, k) if o == nil then return nil end return try(function() return o[k] end) end
local function valid(o) return o ~= nil and o.IsValid ~= nil end
local rows = {
    Key = { MarketAvailability = { DefaultMarketPrice = 10000.0, bCanBeSoldInStockMarket = true } },
    Ammo = { MarketAvailability = { DefaultMarketPrice = 2.0, bCanBeSoldInStockMarket = true } },
    Never = { MarketAvailability = { DefaultMarketPrice = 500.0, bCanBeSoldInStockMarket = false } },
    Suppressor = { MarketAvailability = { DefaultMarketPrice = 100.0, bCanBeSoldInStockMarket = true } },
}
local there = true
local yes = function() return true end
StaticFindObject = function()
    return there and { IsValid = yes, VendorSellMultiplierDefault = 0.60000002384186,
        VendorSellMultiplierMap = { ForEach = function(_, f)
            for name, share in pairs({ Weapons = 0.34999999403954, Attachments = 0.44999998807907, Barter = 0.80000001192093, Keys = 0.20000000298023, Ammunition = 0.40000000596046 }) do
                f({ get = function() return { TagName = { ToString = function() return "Inventory.Items." .. name end } } end }, { get = function() return share end })
            end
        end },
        VendorDataTable = { IsValid = yes, FindRow = function(_, name) return rows[name] end } } or nil
end
local helpers = { log = function() end, try = try, valid = valid, field = field, dir = "/nowhere/", scripts = S }
local prices = dofile(S .. "prices.lua")(helpers)
-- the prices of the game (tests 0.40.1, 0.43.1, 0.44.1)
local G = "/Game/Blueprints/InventorySystem/Items/"
rows.Safe = { MarketAvailability = { DefaultMarketPrice = 30000.0 } }
local function safe(share) return prices.of("ID_Safe", share, 1, G .. "Keys/Bunker/ID_Safe.ID_Safe") end
assert(safe(5 / 6) == 5000 and safe(1 / 6) == 1000 and safe(0) == 1, "keys")
rows.ACOG = { MarketAvailability = { DefaultMarketPrice = 2630.0 } }
assert(prices.of("ID_ACOG", 1, 1, G .. "Attachments/Sight/ID_ACOG.ID_ACOG") == 1183, "attachments, rounded down")
assert(prices.of("ID_Ammo", 1, 30, "/Nowhere/ID_Ammo.ID_Ammo") == 36, "no category: the usual share")
assert(prices.of("ID_Never") == 300, "the stock market flag does not count")
rows.Hard_Drive = { MarketAvailability = { DefaultMarketPrice = 3173.0 } }
assert(prices.of("ID_Hard_Drive", 1, 1, "/Game/Blueprints/InventorySystem/Items/Barter/Hard_Drive/ID_Hard_Drive.ID_Hard_Drive") == 2538, "barter items bring 80 %")
assert(prices.of("ID_Unknown") == nil, "no price")
assert(prices.text(1418) == "$ 1,418" and prices.text(0) == "$ 0" and prices.text(1234567) == "$ 1,234,567" and prices.text(100000) == "$ 100,000", "text")
there = false
local later = dofile(S .. "prices.lua")(helpers)
assert(not later.ready() and later.of("ID_Key") == nil, "table not loaded")
there = true
assert(later.ready() and later.of("ID_Key") == 6000, "asked again once it is there")

-- through Loot & Lost: two keys found with 5 and 1 uses, one use of another spent
local gearview = dofile(S .. "gearview.lua")(helpers)
local I = "/Game/Items/"
local paths = { ID_Key = I .. "Keys/ID_Key.ID_Key", ID_Ammo = I .. "Ammunition/ID_Ammo.ID_Ammo", ID_Suppressor = I .. "Attachments/ID_Suppressor.ID_Suppressor" }
local function key(uid, dur) return { id = "ID_Key", uid = uid, c = 1, n = 1, dur = dur, max = 6 } end
local function sum(nodes) local total = 0; for _, node in ipairs(nodes) do total = total + (gearview.worth(node) or 0) end; return total end
local loot, lost = gearview.changes({ paths = paths, start = { { id = "ID_Ammo", uid = "a", c = 1, n = 30 } },
    last = { key("k1", 5), key("k2", 1), { id = "ID_Ammo", uid = "a", c = 1, n = 10 } } }, false)
assert(sum(loot) == 1999 and sum(lost) == 16, "loot " .. sum(loot) .. ", lost " .. sum(lost))
loot, lost = gearview.changes({ paths = paths, start = { key("k1", 5) }, last = { key("k1", 4) } }, false)
assert(sum(loot) == 0 and sum(lost) == 333, "a use of a key: " .. sum(lost))
print("prices-test ok")
