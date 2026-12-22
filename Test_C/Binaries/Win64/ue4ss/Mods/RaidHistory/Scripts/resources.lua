--[[
Hideout resources collected in a raid: Concrete,
Food, Metal and Oil. The player's BP_ResourceComponent holds the totals;
raid.resources = { start = { Metal = 900 }, last = { Metal = 1200 } }, so the
difference was collected. The player only marks a resource, somebody else
picks it up; in case the game adds it after the raid (or the store is full), the
marked ones on the map are counted as well: marked = { Metal = 300 }
(history.resources takes the larger number).

GetAmount is called only if its parameters are the expected ones (a gameplay
tag in, a number out).
]]

return function(deps)
    local log, try, valid, field, pawnOf = deps.log, deps.try, deps.valid, deps.field, deps.pawn
    local resources = {}
    local KINDS = { "Concrete", "Food", "Metal", "Oil" }
    local FOLDER = "/Game/Blueprints/ResourceSystem/Data/Resources/DA_ResourceType_"
    local CLASS = "/Script/IRRResourceSystem.IRRResourceComponent:"
    local SETTLE, EVERY = 5000, 5000 -- ms: after the raid start, between two reads
    local raidOf, nextAt, startedAt
    local seen = {} -- marked resources already counted, by name
    local usable -- nil: not looked yet

    local function signature(name)
        local fn = try(function() return StaticFindObject(CLASS .. name) end)
        if not valid(fn) then return "not found" end
        local parts = {}
        fn:ForEachProperty(function(property)
            parts[#parts + 1] = property:GetFName():ToString() .. ": " .. property:GetClass():GetFName():ToString()
        end)
        return table.concat(parts, ", ")
    end

    local function check()
        for _, name in ipairs({ "GetAmount", "GetMaxAmount", "AddAmount" }) do
            local ok, text = pcall(signature, name)
            if name == "GetAmount" then
                usable = ok and text:match("^[%w_]+: StructProperty, ReturnValue: IntProperty$") ~= nil
            end
        end
        if not usable then log("Resources are not recorded: GetAmount is not as expected") end
    end

    -- looked for on every read, never kept
    local function typeOf(kind)
        local path = FOLDER .. kind .. ".DA_ResourceType_" .. kind
        local found = try(function() return StaticFindObject(path) end)
        if not valid(found) and type(LoadAsset) == "function" then found = try(function() return LoadAsset(path) end) end
        return valid(found) and found or nil
    end

    local function read()
        local pawn = pawnOf()
        local component = valid(pawn) and field(pawn, "BP_ResourceComponent") or nil
        if not valid(component) then return nil, "no component" end
        local amounts, some = {}, false
        for _, kind in ipairs(KINDS) do
            local asset = typeOf(kind)
            local tag = asset and field(asset, "ResourceTag")
            local amount = tag and component:GetAmount(tag)
            if type(amount) == "number" then amounts[kind], some = amount, true end
        end
        return some and amounts or nil, "no amounts"
    end

    -- The marked resources of the map, each counted once (by name). Found anew,
    -- not in the first seconds: the map still loads its cells then.
    local function countMarked(raid)
        for _, actor in ipairs(FindAllOf("BP_ResourceActor_C") or {}) do
            local name = valid(actor) and try(function() return actor:GetFullName() end)
            if name and not name:find("Default__", 1, true) and not seen[name] and field(actor, "Collected?") == true then
                seen[name] = true
                local tag = try(function() return actor["Resource Tag"].TagName:ToString() end)
                local amount = field(actor, "Amount")
                for _, kind in ipairs(KINDS) do
                    if type(amount) == "number" and tostring(tag):lower():find(kind:lower(), 1, true) then
                        raid.resources.marked = raid.resources.marked or {}
                        raid.resources.marked[kind] = (raid.resources.marked[kind] or 0) + amount
                    end
                end
            end
        end
    end

    -- On every poll in a raid; `now` in ms
    function resources.poll(raid, now)
        if raid ~= raidOf then raidOf, nextAt, startedAt, seen, resources.problem = raid, now + SETTLE, now, {}, nil end
        if now < nextAt or usable == false then return end
        nextAt = now + EVERY
        if usable == nil then check() return end -- the first read comes with the next turn
        if raid.resources and now - startedAt >= 20000 then countMarked(raid) end
        local amounts, problem = read()
        if not amounts then
            if resources.problem ~= problem then
                resources.problem = problem
                log("Resources not read: " .. problem)
            end
            return
        end
        local known = raid.resources
        if not known then
            raid.resources = { start = amounts, last = amounts }
            return
        end
        known.last = amounts
    end

    -- The name in the game's language
    function resources.name(kind)
        local asset = typeOf(kind)
        local name = asset and try(function() return asset.DisplayName:ToString() end)
        return type(name) == "string" and name ~= "" and name or kind
    end

    -- The game's white icon on a dark square with a thin edge, like over the
    -- stash. The texture is looked for anew and handed to the widget at once.
    local TEXTURES = { Concrete = "concrete__1_", Food = "food", Metal = "metal__1_", Oil = "oil" }
    function resources.icon(new, rgb, kind, size)
        local overlay = new("Overlay")
        overlay:SetVisibility(3)
        local function layer(color, inset)
            local image = new("Image")
            image:SetColorAndOpacity(color)
            image:SetVisibility(3)
            local slot = overlay:AddChildToOverlay(image)
            slot:SetHorizontalAlignment(0)
            slot:SetVerticalAlignment(0)
            slot:SetPadding({ Left = inset, Top = inset, Right = inset, Bottom = inset })
            return image
        end
        layer(rgb("636258"), 0)
        layer(rgb("151614"), 1)
        local name = TEXTURES[kind]
        local path = "/Game/Blueprints/ResourceSystem/Textures/" .. name .. "." .. name
        local texture = try(function() return StaticFindObject(path) end)
        if not valid(texture) and type(LoadAsset) == "function" then texture = try(function() return LoadAsset(path) end) end
        if valid(texture) then
            layer({ R = 1, G = 1, B = 1, A = 1 }, math.floor(size / 8)):SetBrushFromTexture(texture, false)
        elseif not resources.iconProblem then
            resources.iconProblem = true
            log("Resources: icon " .. name .. " not found")
        end
        local box = new("SizeBox")
        box:SetWidthOverride(size)
        box:SetHeightOverride(size)
        box:SetContent(overlay)
        return box
    end

    return resources
end
