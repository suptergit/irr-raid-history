--[[
What an item brings when it is sold.

The game's vendor table (VendorSettings.VendorDataTable) holds the market price
under the item's id without "ID_". A sale brings a share of it that depends on
the category (VendorSellMultiplierMap, weapons 0.35, attachments 0.45,
gear and ammunition 0.4, barter 0.8, keys 0.2, else 0.6), less by what is used
up, rounded down, at least $ 1. Checked against the game: Bunker L-Safe key 5/6
$ 5000, 1/6 $ 1000, 0/6 $ 1; Hard Drive $ 2538; ACOG 6x48 $ 1183. Only numbers
are kept.
]]

return function(deps)
    local log, try, valid, field = deps.log, deps.try, deps.valid, deps.field
    local prices = {}
    local known = {} -- id -> price of a full one when sold, false = none

    -- looked for each time, never kept
    local function vendorSettings()
        local path = "/Game/Blueprints/InventorySystem/Settings/DA_VendorSettings.DA_VendorSettings"
        local found = try(function() return StaticFindObject(path) end)
        if not valid(found) and type(LoadAsset) == "function" then found = try(function() return LoadAsset(path) end) end
        return valid(found) and valid(field(found, "VendorDataTable")) and found or nil
    end
    function prices.ready() return vendorSettings() ~= nil end

    -- Some rows have another name than the item: the game knows which
    local function rowOf(tableOf, id, path)
        local row = try(function() return tableOf:FindRow((id:gsub("^ID_", ""))) end)
        if row or not path then return row end
        local definition = try(function() return StaticFindObject(path) end)
        if not valid(definition) and type(LoadAsset) == "function" then definition = try(function() return LoadAsset(path) end) end
        local vendor = try(function() return StaticFindObject("/Script/Test_C.Default__VendorComponent") end)
        if not valid(definition) or not valid(vendor) then return nil end
        local name = try(function() return vendor:GetVendorRowFromItemDefinition(definition):ToString() end)
        if type(name) ~= "string" or name == "" or name == "None" then return nil end
        return try(function() return tableOf:FindRow(name) end)
    end

    -- The category's own share, read once. The folder of an item names its category.
    local factors
    local function factorOf(settings, path)
        if not factors then
            factors = {}
            local ok, problem = pcall(function()
                settings.VendorSellMultiplierMap:ForEach(function(key, value)
                    local name, share = key:get().TagName:ToString():match("([^%.]+)$"), value:get()
                    if type(share) == "number" then factors[name:lower()] = math.floor(share * 10000 + 0.5) / 10000 end
                end)
            end)
            if not ok then log("Sell factors not read: " .. tostring(problem)) end
        end
        local folder = path and path:match("/Items/([^/]+)/")
        return folder and factors[folder == "Money" and "currency" or folder:lower()]
    end

    local function look(id, path, place)
        local settings = vendorSettings()
        if not settings then return nil end -- ask again later
        local row = rowOf(settings.VendorDataTable, id, path)
        local market = row and field(row, "MarketAvailability")
        local price, factor = market and field(market, "DefaultMarketPrice"), field(settings, "VendorSellMultiplierDefault")
        if type(price) ~= "number" or type(factor) ~= "number" then return false, "not in the table" end
        -- bCanBeSoldInStockMarket says nothing about a sale from the stash: it is
        -- false for a Hard Drive, which can be sold
        if price <= 0 then return false, "no price" end
        factor = factorOf(settings, place or path) or factor
        return price * factor
    end

    -- The price of a full one, nil if it has none
    function prices.full(id, path, place)
        if known[id] == nil then
            known[id] = look(id, path, place)
        end
        return known[id] or nil
    end

    -- `share`: how much of it is left, 0 to 1
    function prices.of(id, share, count, path, place)
        local full = prices.full(id, path, place)
        return full and math.max(1, math.floor(full * (share or 1) * (count or 1) + 1e-6)) or nil
    end

    -- like the raid summary of the game: $ 1,418
    function prices.text(value)
        local digits = tostring(math.floor(value + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        return "$ " .. digits
    end

    return prices
end
