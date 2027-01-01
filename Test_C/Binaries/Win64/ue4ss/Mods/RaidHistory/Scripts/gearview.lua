--[[
The raid's inventory in the Raid List detail (backlog no. 25 and 26).

Loadout: the recorded
inventory of the raid's start, drawn like the game's own (a picture filling
its slot, short name at the top right, value at the bottom right, background
tinted by kind). Sizes and colours are measured from the game's inventory.

Loot & Lost: the start compared with the last
inventory read in the raid, per item. Found and used up in the raid shows
nowhere, moving things around neither; ammunition counts as the difference. The cells are ours: the game's W_InventoryItem needs a live item.

Pictures
  Most items have an icon beside their definition. Weapons have none: the
  game photographs them with all attachments (ItemSnapComponent) and keeps
  only a limited number of photos. photos.lua saves them while the
  inventory is open, as photo-<id>-<uid>.png and photo-<id>.png.

Textures are never kept in Lua: every cell looks for its own when its turn
comes, a few per frame, and hands it to the widget at once.
]]
return function(helpers)
    local log, try, valid, dir = helpers.log, helpers.try, helpers.valid, helpers.dir
    local field = helpers.field
    local ICONS = dofile(helpers.scripts .. "gear_icons.lua")
    local prices = dofile(helpers.scripts .. "prices.lua")(helpers)
    local gearview = {}

    local ITEM_MATERIALS = "/Game/Blueprints/InventorySystem/Widgets/NEW_UI/Materials/ItemBackground/MI_IRR_Item_Background_"
    local STASH_ICONS = "/Game/Blueprints/InventorySystem/Widgets/NEW_UI/Textures/Icons/Stash/IRR_"
    local PER_FRAME = 3
    local CELL, LONG, WORN, GAP = 80, 162, 146, 2
    local WEAPON_WIDTH = 324 -- a weapon in Loot & Lost, as high as worn gear
    local PISTOL = 0.65 -- of the cell's height: a handgun as high as the cell looked bulky
    local PHOTO = 512 -- the game's photo, shown 1:1, the weapon lies across its middle

    local function asset(path)
        local full = path:find("%.[^/]*$") and path or (path .. "." .. path:match("([^/]+)$"))
        local found = try(function() return StaticFindObject(full) end)
        if not valid(found) and type(LoadAsset) == "function" then found = try(function() return LoadAsset(full) end) end
        return valid(found) and found or nil
    end

    local function rendering()
        local found = try(function() return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end)
        return valid(found) and found or nil
    end

    local function exists(path)
        local file = io.open(path, "rb")
        if file then file:close() end
        return file ~= nil
    end

    --------------------------------------------------------------------------
    -- The recorded list as a tree
    --------------------------------------------------------------------------

    -- "weapon", "gear", "gadget", "attachment", "mag", "ammo", "medical", "key", "other"
    function gearview.kindOf(path)
        path = path or ""
        if path:find("/Items/Weapons/", 1, true) then return "weapon" end
        if path:find("/Items/Gear/", 1, true) then return "gear" end
        if path:find("/Items/Gadgets/", 1, true) then return "gadget" end
        if path:find("/Attachments/Mag/", 1, true) then return "mag" end
        if path:find("/Attachments/", 1, true) then return "attachment" end
        if path:find("/Ammunition/", 1, true) then return "ammo" end
        if path:find("/Medical/", 1, true) then return "medical" end
        if path:find("/Grenades/", 1, true) then return "grenade" end
        if path:find("/Keys/", 1, true) then return "key" end
        return "other"
    end

    function gearview.iconPath(path)
        local folder, id = (path or ""):match("^(.*)/[^/]+%.(ID_[^/]+)$")
        return folder and (folder .. "/Material/" .. (ICONS[id] or ("T_" .. id:sub(4) .. "_Icon"))) or nil
    end

    -- Where an item belongs, as a folder of the game ("/Items/Weapons/Rifle/…").
    -- Items of mods may lie anywhere: then the game's own tag
    -- (Inventory.Items.Weapons.Rifle.…) says it, else a folder of that name
    local FOLDERS = {}
    for name in ("Ammunition Attachments Barter Containers Gadgets Gear Grenades Keys Medical Melee Money Provisions Quest Weapons"):gmatch("%a+") do
        FOLDERS[name] = true
    end
    function gearview.placeOf(path, definition)
        path = path or ""
        if FOLDERS[path:match("/Items/([^/]+)/") or ""] then return path end
        local tag = definition and gearview.tagName and gearview.tagName(field(definition, "ItemIdentifier"))
        local rest = type(tag) == "string" and tag:match("Items%.(.+)$")
        local place = rest and "/Items/" .. rest:gsub(" ", ""):gsub("%.", "/")
        if place and FOLDERS[place:match("^/Items/([^/]+)/") or ""] then return place end
        for from, name in path:gmatch("()/(%a+)%f[/]") do
            if FOLDERS[name] then return "/Items" .. path:sub(from) end
        end
        return path
    end

    -- The icon the item itself names, for one that is not where the game keeps
    -- its icons (mods). Only the text is kept, false: it names none.
    local named = {}
    function gearview.iconOf(path)
        if named[path] == nil then
            local definition = asset(path)
            local appearance = definition and field(definition, "ItemAppearance")
            local settings = appearance and field(appearance, "SnapSettings")
            local soft = settings and field(settings, "ItemIcon")
            local icon = soft and try(function() return soft:GetObjectID():GetAssetPathName():ToString() end)
            named[path] = type(icon) == "string" and icon:find("^/.+/") and icon or false
        end
        return named[path] or nil
    end

    -- What the game says about an item: name, short name (both in the game's
    -- language) and full durability, as texts and numbers
    function gearview.look(definition, path)
        local appearance = field(definition, "ItemAppearance")
        local function words(key)
            local value = appearance and field(appearance, key)
            local said = value and try(function() return value:ToString() end)
            return type(said) == "string" and said ~= "" and said or nil
        end
        local look = { name = words("Name"), short = words("Abbreviation") }
        local place = path and gearview.placeOf(path, definition)
        if place ~= path then look.place = place end
        local stats = field(definition, "ItemStats")
        local count = stats and try(function() return #stats end) or 0
        for k = 1, math.min(type(count) == "number" and count or 0, 24) do
            local stat = try(function() return stats[k] end)
            local config = stat and field(stat, "StatItemConfig")
            local tag = valid(config) and (gearview.tagName(field(config, "StatTag")) or ""):lower() or ""
            local value = stat and field(stat, "Value")
            if tag:find("durab", 1, true) and not tag:find("burn", 1, true) and type(value) == "number" and value > 0 then
                look.max = value
                break
            end
        end
        return look
    end

    -- Always carried, so they say nothing about a raid
    local ALWAYS = { ["ID_TactiNav_Communicator_X-7"] = true, ID_M1050_LRF_Binoculars = true }

    -- { weapons = { node }, worn = { node }, pockets = { node } }; a node is
    -- { item, kind, path, children }. Rig and backpack are worn with children.
    function gearview.tree(list, paths, looks)
        local nodes, byUid = {}, {}
        for _, item in ipairs(list or {}) do
            local path = (paths or {})[item.id]
            local place = ((looks or {})[item.id] or {}).place or gearview.placeOf(path)
            local node = { item = item, path = path, place = place, kind = gearview.kindOf(place), children = {} }
            nodes[#nodes + 1] = node
            if item.uid then byUid[item.uid] = node end
        end
        local result = { weapons = {}, worn = {}, pockets = {} }
        for _, node in ipairs(nodes) do
            if ALWAYS[node.item.id] then goto continue end
            local mother = node.item.mother and byUid[node.item.mother]
            if mother and mother ~= node then
                mother.children[#mother.children + 1] = node
            elseif node.kind == "weapon" then
                result.weapons[#result.weapons + 1] = node
            elseif node.kind == "gear" or node.kind == "gadget" then
                result.worn[#result.worn + 1] = node
            else
                result.pockets[#result.pockets + 1] = node
            end
            ::continue::
        end
        return result
    end

    -- Rounds in a node: { total, list of ammo nodes, one per type, most first }
    function gearview.rounds(node)
        local total, types, order = 0, {}, {}
        local function walk(from, depth)
            for _, child in ipairs(from.children) do
                if child.kind == "ammo" then
                    local n, id = child.item.n or 1, child.item.id
                    total = total + n
                    if not types[id] then
                        types[id] = { item = { id = id, n = 0 }, kind = "ammo", path = child.path, place = child.place, children = {} }
                        order[#order + 1] = types[id]
                    end
                    types[id].item.n = types[id].item.n + n
                end
                if depth < 12 then walk(child, depth + 1) end
            end
        end
        walk(node, 1)
        table.sort(order, function(a, b)
            if a.item.n ~= b.item.n then return a.item.n > b.item.n end
            return a.item.id < b.item.id
        end)
        return total, order
    end

    -- All attachments of a weapon, flat, muzzle to stock; its magazines apart
    local PLACES = { "/Muzzle/", "/Barrel/", "/GasTube/", "/Handguard/", "/Sight/", "/Foregrip/", "/Tactical/", "/Rail/",
        "/PistolGrip/", "/Stock/" }
    local function sorted(nodes, rank)
        local list = {}
        for k, node in ipairs(nodes) do list[k] = { node, rank(node), k } end
        table.sort(list, function(a, b)
            if a[2] ~= b[2] then return a[2] < b[2] end
            return a[3] < b[3]
        end)
        for k, entry in ipairs(list) do list[k] = entry[1] end
        return list
    end
    function gearview.parts(weapon)
        local parts, mags = {}, {}
        local function walk(node, depth)
            for _, child in ipairs(node.children) do
                child.on = node
                if child.kind == "mag" then mags[#mags + 1] = child
                elseif child.kind ~= "ammo" then parts[#parts + 1] = child end
                if depth < 12 then walk(child, depth + 1) end
            end
        end
        walk(weapon, 1)
        return sorted(parts, function(node)
            for k, place in ipairs(PLACES) do if (node.place or ""):find(place, 1, true) then return k end end
            return #PLACES + 1
        end), mags
    end

    -- The content of rig, pockets or backpack: magazines, ammunition (big
    -- stacks first), grenades, medical, keys, attachments, the rest
    local ORDER = { mag = 1, ammo = 2, grenade = 3, medical = 4, key = 5, attachment = 6 }
    function gearview.content(nodes)
        return sorted(nodes, function(node)
            local rank = (ORDER[node.kind] or 7) * 1e6
            if node.kind == "ammo" then rank = rank - (node.item.n or 1) end
            return rank
        end)
    end

    -- The name of a weapon's photo: the item and its attachments and magazines,
    -- whatever their order; ammunition does not show
    function gearview.photoKey(node)
        local ids = {}
        local function walk(from, depth)
            for _, child in ipairs(from.children) do
                if child.kind ~= "ammo" then ids[#ids + 1] = child.item.id end
                if depth < 12 then walk(child, depth + 1) end
            end
        end
        walk(node, 1)
        table.sort(ids)
        local hash = 5381
        for byte in table.concat(ids, "|"):gmatch(".") do hash = (hash * 33 + byte:byte()) % 4294967296 end
        return string.format("photo-%s-c%08x%02x", node.item.id, hash, #ids % 256)
    end

    -- Every weapon of an inventory, also those in the backpack
    function gearview.weapons(list, paths, looks)
        local found = {}
        local function walk(nodes, depth)
            for _, node in ipairs(nodes) do
                if node.kind == "weapon" then found[#found + 1] = node end
                if depth < 12 then walk(node.children, depth + 1) end
            end
        end
        local tree = gearview.tree(list, paths, looks)
        walk(tree.weapons, 1); walk(tree.worn, 1); walk(tree.pockets, 1)
        return found
    end

    -- Loot & Lost: what is new at the end and what is gone, as two lists of
    -- nodes, sorted. A whole weapon is one node with `parts` (what came or went
    -- with it), except for its ammunition. Medical items and keys that came
    -- back with fewer uses are in the second list with `uses`.
    local KINDS = { weapon = 1, gear = 2, gadget = 3, attachment = 4, key = 5, other = 6, medical = 7, grenade = 8, mag = 9, ammo = 10 }
    function gearview.changes(inventory, kia)
        local function side(list)
            local result = { nodes = {}, uids = {}, whole = {}, weapons = {} }
            local function walk(nodes, depth)
                for _, node in ipairs(nodes) do
                    result.nodes[#result.nodes + 1] = node
                    if node.item.uid then result.uids[node.item.uid] = node end
                    if depth < 12 then walk(node.children, depth + 1) end
                end
            end
            local tree = gearview.tree(list, inventory.paths, inventory.names)
            walk(tree.weapons, 1); walk(tree.worn, 1); walk(tree.pockets, 1)
            return result
        end
        local start, finish = side(inventory.start), side(kia and {} or inventory.last)
        -- whole weapons first: their parts do not count on their own
        local function weapons(from, other)
            local more = {}
            for _, node in ipairs(from.nodes) do
                if node.kind == "weapon" then more[node.item.id] = (more[node.item.id] or 0) + 1 end
            end
            for _, node in ipairs(other.nodes) do
                if node.kind == "weapon" then more[node.item.id] = (more[node.item.id] or 0) - 1 end
            end
            for _, node in ipairs(from.nodes) do
                if node.kind == "weapon" and more[node.item.id] > 0 and not other.uids[node.item.uid or ""] then
                    more[node.item.id] = more[node.item.id] - 1
                    local attached, mags = gearview.parts(node)
                    for _, mag in ipairs(mags) do attached[#attached + 1] = mag end
                    local parts = {}
                    for _, part in ipairs(attached) do
                        -- a part taken off before stays with the player
                        if not other.uids[part.item.uid or ""] then
                            parts[#parts + 1], from.whole[part] = part, true
                        end
                    end
                    from.weapons[#from.weapons + 1] = { item = node.item, kind = "weapon", path = node.path, place = node.place, children = {}, parts = parts,
                        photo = gearview.photoKey(node) }
                end
            end
        end
        weapons(start, finish)
        weapons(finish, start)

        local delta, sample, pieces = {}, {}, { [1] = {}, [-1] = {} }
        local function count(from, other, sign)
            for _, node in ipairs(from.nodes) do
                if node.kind ~= "weapon" and not from.whole[node] then
                    local id = node.item.id
                    delta[id] = (delta[id] or 0) + sign * (node.item.n or 1)
                    -- the piece that came or went stands for its kind
                    sample[sign] = sample[sign] or {}
                    if not sample[sign][id] or not other.uids[node.item.uid or ""] then sample[sign][id] = node end
                    if not other.uids[node.item.uid or ""] then -- for their value: how much of each is left
                        local list = pieces[sign][id] or {}
                        pieces[sign][id], list[#list + 1] = list, node
                    end
                end
            end
        end
        count(start, finish, -1)
        count(finish, start, 1)
        local loot, lost = finish.weapons, start.weapons
        for id, n in pairs(delta) do
            local node = n ~= 0 and sample[n > 0 and 1 or -1][id]
            if node then
                local into, amount = n > 0 and loot or lost, math.abs(n)
                into[#into + 1] = { kind = node.kind, path = node.path, place = node.place, children = {}, pieces = pieces[n > 0 and 1 or -1][id], item = { id = id, uid = node.item.uid,
                    n = amount, dur = amount == 1 and node.item.dur or nil, max = node.item.max, quest = node.item.quest } }
            end
        end
        local uses = {}
        for _, node in ipairs(start.nodes) do
            local after = node.item.uid and finish.uids[node.item.uid]
            if (node.kind == "medical" or node.kind == "key") and after and node.item.dur and after.item.dur
                and node.item.dur - after.item.dur > 0.05 and (delta[node.item.id] or 0) >= 0 then
                local entry = uses[node.item.id]
                if not entry then
                    entry = { kind = node.kind, path = node.path, place = node.place, children = {}, uses = 0, item = { id = node.item.id, uid = node.item.uid, max = node.item.max } }
                    uses[node.item.id], lost[#lost + 1] = entry, entry
                end
                entry.uses = entry.uses + node.item.dur - after.item.dur
            end
        end
        local function order(a, b)
            local ka, kb = KINDS[a.kind] or 6, KINDS[b.kind] or 6
            if ka ~= kb then return ka < kb end
            if a.item.id ~= b.item.id then return a.item.id < b.item.id end
            return (a.item.uid or "") < (b.item.uid or "")
        end
        table.sort(loot, order)
        table.sort(lost, order)
        return loot, lost
    end

    --------------------------------------------------------------------------
    -- Widgets
    --------------------------------------------------------------------------

    local jobs = {}
    local ui

    function gearview.forget() jobs = {} end

    -- A weapon photo: the weapon itself is in the middle of the cell,
    -- smaller if it is higher or wider than that. The size and place of a photo
    -- of `size` pixels in a cell, `scale` at most; `share`: of the height it may take
    function gearview.place(width, height, size, scale, share, left, top, right, bottom)
        if not left or right <= left or bottom <= top then return nil end
        scale = math.min(scale, (width - 16) / (right - left), (height - 16) * share / (bottom - top))
        return size * scale, width / 2 - (left + right) / 2 * scale, height / 2 - (top + bottom) / 2 * scale
    end

    local function fitWeapon(job, file, size, scale)
        local source = gearview.box and io.open(file, "rb")
        if not source then return end
        local head = source:read(96)
        source:close()
        local side, x, y = gearview.place(job.w, job.h, size, scale, job.pistol and PISTOL or 1, gearview.box(head or ""))
        if not side then return end
        job.slot:SetSize({ X = side, Y = side })
        job.slot:SetPosition({ X = x, Y = y })
    end

    local function fit(job, tex, side)
        local w = try(function() return tex:Blueprint_GetSizeX() end)
        local h = try(function() return tex:Blueprint_GetSizeY() end)
        if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then w, h = 1, 1 end
        local scale = side / math.max(w, h)
        job.slot:SetSize({ X = w * scale, Y = h * scale })
        job.slot:SetPosition({ X = (job.w - w * scale) / 2, Y = (job.h - h * scale) / 2 })
        return w, h
    end

    local function load(job)
        if job.tip then
            if valid(job.over) then ui.giveTip(job.over, job.tip) end
            return
        end
        if not valid(job.image) then return end
        if job.material then
            local material = asset(job.material)
            if material then
                job.image:SetBrushFromMaterial(material)
                job.image:SetVisibility(ui.HIT_TEST_INVISIBLE)
            end
            return
        end
        local tex, how, shown
        for _, photo in ipairs(job.photos or {}) do
            if not valid(tex) and exists(photo) then
                if gearview.onPhoto then gearview.onPhoto(photo) end -- still a dark one? (photos.lua)
                local library = rendering()
                tex = library and try(function() return library:ImportFileAsTexture2D(job.context, photo) end)
                how = valid(tex) and "photo" or nil
                shown = photo
            end
        end
        if not valid(tex) and job.path then
            tex = not named[job.path] and job.icon and asset(job.icon) or nil
            if not tex and gearview.iconOf(job.path) then tex = asset(gearview.iconOf(job.path)) end
            how = tex and "icon"
        end
        if not valid(tex) then tex = job.standIn and asset(job.standIn); how = tex and "stand-in" end
        if not valid(tex) then return end
        local w, h = fit(job, tex, how == "stand-in" and (job.photos and math.min(160, job.h - 20) or 40) or job.side)
        if how == "stand-in" then job.image:SetRenderOpacity(0.4) end
        if how == "photo" and w == h then fitWeapon(job, shown, w, job.side / w) end
        job.image:SetBrushFromTexture(tex, false)
        job.image:SetVisibility(ui.HIT_TEST_INVISIBLE)
    end

    -- On every frame: some pictures
    function gearview.frame()
        if #jobs == 0 then return end
        local started = os.clock()
        for _ = 1, PER_FRAME do
            -- an icon loaded from disk takes 70-80 ms: after 8 ms the rest waits
            -- for the next frame
            if (os.clock() - started) * 1000 >= 8 then break end
            local job = table.remove(jobs, 1)
            if not job then break end
            local ok, problem = pcall(load, job)
            if not ok then log("Loadout picture failed (" .. tostring(job.name) .. "): " .. tostring(problem)) end
        end
    end

    local MATERIAL = { mag = "Mag", ammo = "Mag", medical = "Medical", attachment = "Attachment" }
    local STAND_IN = { gear = "Armor", mag = "Mag", ammo = "Ammo", medical = "Meds", key = "Key", attachment = "Attachments" }
    local RIFLE = "/Game/Blueprints/InventorySystem/Widgets/NEW_UI/Textures/EquipmentSlots/rifle"
    local WHITE = { R = 1, G = 1, B = 1, A = 1 }

    local function layer(overlay, child, h, v, pad)
        local slot = overlay:AddChildToOverlay(child)
        pcall(function()
            slot:SetHorizontalAlignment(h); slot:SetVerticalAlignment(v)
            slot:SetPadding({ Left = pad or 0, Top = pad or 0, Right = pad or 0, Bottom = pad or 0 })
        end)
        return slot
    end

    local function caption(value, size, width, justify)
        local block = ui.text(value, size, ui.rgb("AEAEAE"))
        pcall(function() block:SetShadowOffset({ X = 1, Y = 1 }) end)
        pcall(function() block:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 1 }) end)
        pcall(function() block:SetAutoWrapText(true) end)
        pcall(function() block:SetJustification(justify) end)
        return ui.sized(block, width, nil)
    end

    -- Names of the items shown, as recorded with the raid (else from the id)
    local names = {}
    local function lookOf(node) return names[node.item.id] or {} end
    local function longName(node)
        return lookOf(node).name or (node.item.id:gsub("^ID_", ""):gsub("_", " "))
    end
    local function shortName(node)
        local known = lookOf(node)
        return known.short or known.name or longName(node)
    end

    local function durability(node)
        local value, max = node.item.dur, node.item.max or lookOf(node).max
        if not value then return nil end
        return max and string.format("%.1f / %.1f", value, math.max(value, max)) or string.format("%.1f", value)
    end

    -- What a node of Loot & Lost brings when sold, nil if nothing
    local function worth(node)
        local function share(item, left)
            if not left then return 1 end
            local max = item.max or lookOf({ item = item, path = node.path }).max
            return max and max > 0 and math.min(1, left / max) or 1
        end
        local item = node.item
        if item.quest then return nil end
        if node.uses then return prices.of(item.id, share(item, node.uses), 1, node.path, node.place) end
        local total
        local function add(value) if value then total = (total or 0) + value end end
        if node.pieces and #node.pieces == item.n then
            for _, piece in ipairs(node.pieces) do add(prices.of(item.id, share(piece.item, piece.item.dur), 1, node.path, node.place)) end
        else
            add(prices.of(item.id, share(item, item.dur), item.n, node.path, node.place))
        end
        for _, part in ipairs(node.parts or {}) do
            add(prices.of(part.item.id, share(part.item, part.item.dur), 1, part.path, part.place))
        end
        return total
    end
    gearview.worth = worth

    local function tipOf(node, last)
        local t, lines = ui.t, { longName(node) }
        if node.kind == "mag" then
            local _, types = gearview.rounds(node)
            for _, round in ipairs(types) do lines[#lines + 1] = shortName(round) .. " · " .. round.item.n end
        elseif node.kind == "gear" and node.item.dur then
            local after = node.item.uid and last[node.item.uid]
            if after and after.dur and after.dur ~= node.item.dur then
                lines[#lines + 1] = string.format(t.gearAfter, after.dur)
            end
        elseif node.on then
            lines[#lines + 1] = string.format(t.gearMounted, shortName(node.on))
        end
        return table.concat(lines, "\n")
    end

    -- One item as the game shows it in a slot. opts: name, value, corner (at
    -- the bottom left), side (of the picture), valueSize
    local tips
    local function cell(node, width, height, opts)
        local overlay = ui.new("Overlay")
        overlay:SetVisibility(ui.VISIBLE) -- for the hover text
        pcall(function() overlay:SetClipping(1) end) -- the photo and long names stay inside
        local back = ui.rect(WHITE)
        back:SetVisibility(ui.HIDDEN)
        layer(overlay, back, 0, 0)
        local kind = node.item.quest and "Quest" or MATERIAL[node.kind] or "Default"
        jobs[#jobs + 1] = { image = back, name = kind, material = ITEM_MATERIALS .. kind }
        local canvas = ui.new("CanvasPanel")
        canvas:SetVisibility(ui.HIT_TEST_INVISIBLE)
        local picture = ui.rect(WHITE)
        picture:SetVisibility(ui.HIDDEN)
        local slot = canvas:AddChildToCanvas(picture)
        layer(overlay, canvas, 0, 0)
        local weapon = node.kind == "weapon"
        local photo = weapon and (dir .. "photo-" .. node.item.id)
        jobs[#jobs + 1] = { image = picture, slot = slot, w = width, h = height, side = opts.side, name = node.item.id,
            pistol = weapon and (node.place or ""):find("/Weapons/Pistol/", 1, true) ~= nil,
            icon = gearview.iconPath(node.path), path = node.path, context = ui.context,
            photos = photo and { dir .. (node.photo or gearview.photoKey(node)) .. ".png", photo .. "-" .. (node.item.uid or "?") .. ".png", photo .. ".png" } or nil,
            standIn = weapon and RIFLE or STASH_ICONS .. (STAND_IN[node.kind] or "All") }
        local line = ui.rgb("636258")
        layer(overlay, ui.sized(ui.rect(line), nil, 1), 0, 1)
        layer(overlay, ui.sized(ui.rect(line), nil, 1), 0, 3)
        layer(overlay, ui.sized(ui.rect(line), 1, nil), 1, 0)
        layer(overlay, ui.sized(ui.rect(line), 1, nil), 3, 0)
        layer(overlay, caption(opts.name or shortName(node), 10, width - 8, 2), 3, 1, 4)
        if opts.value then layer(overlay, caption(opts.value, opts.valueSize or 10, width - 8, 2), 3, 3, 4) end
        if opts.corner then layer(overlay, caption(opts.corner, 10, width - 8, 0), 1, 3, 4) end
        local photos = jobs[#jobs].photos
        if photos and not exists(photos[1]) and (exists(photos[2]) or exists(photos[3])) then
            opts.tip = (opts.tip and opts.tip .. "\n" or "") .. ui.t.gearOldPhoto
        end
        tips[#tips + 1] = { over = overlay, tip = opts.tip, name = node.item.id }
        return ui.sized(overlay, width, height)
    end

    local function slotOf(node, last, width, height, side)
        local opts = { side = side, tip = tipOf(node, last) }
        if node.kind == "mag" then
            local total, types = gearview.rounds(node)
            opts.value = tostring(total)
            if types[1] then opts.name = shortName(types[1]) end -- the game names a magazine by its ammunition
        elseif node.item.dur then
            opts.value = durability(node)
        elseif (node.item.n or 1) > 1 then
            opts.value = tostring(node.item.n)
        end
        return cell(node, width, height, opts)
    end

    -- The inventory's section head (a name, a line), else the same drawn by us
    local function head(list, value, first)
        local widget = ui.gameWidget("inventorySection")
        local done = widget and pcall(function()
            widget:SetVisibility(ui.HIT_TEST_INVISIBLE) -- it folds on a click
            pcall(function() widget.SectionName = FName(value) end)
            ui.addRow(list, widget, first and 0 or 16)
            widget.SectionNameText:SetText(FText(value))
        end)
        if done then return end
        local row = ui.hbox()
        ui.addColumn(row, ui.text(value, 18, ui.COLORS.text))
        local slot = ui.addColumn(row, ui.sized(ui.rect(ui.COLORS.line), nil, 1), 12, 1)
        slot:SetVerticalAlignment(2)
        ui.addRow(list, row, first and 0 or 16)
    end

    local function cells(list, nodes, last, width, size, side)
        local perRow = math.max(1, math.floor((width + GAP) / (size + GAP)))
        local row
        for k, node in ipairs(nodes) do
            local first = (k - 1) % perRow == 0
            if first then
                row = ui.hbox()
                ui.addRow(list, row, k == 1 and 8 or GAP, ui.H_LEFT)
            end
            ui.addColumn(row, slotOf(node, last, size, size, side), first and 0 or GAP)
        end
    end

    -- Attachments: the long ones in double slots, three to a row, short ones beside
    local function isLong(node)
        local path = (node.place or "") .. "|" .. (node.path or "")
        for _, place in ipairs({ "/Muzzle/", "/Barrel/", "/Handguard/", "/Stock/", "_Scope" }) do
            if path:find(place, 1, true) then return true end
        end
        return false
    end
    function gearview.rows(parts, width)
        local long, short, rows = {}, {}, {}
        for _, node in ipairs(parts) do
            local into = isLong(node) and long or short
            into[#into + 1] = node
        end
        while #long + #short > 0 do
            local row, used = {}, 0
            while #long > 0 and #row < 3 do
                row[#row + 1] = { table.remove(long, 1), true }
                used = used + LONG + GAP
            end
            while #short > 0 and used + CELL <= width do
                row[#row + 1] = { table.remove(short, 1), false }
                used = used + CELL + GAP
            end
            rows[#rows + 1] = row
        end
        return rows
    end

    local function panel(columns, content, width, left)
        local holder = ui.new("Border")
        holder:SetBrushColor({ R = 0, G = 0, B = 0, A = 0 })
        holder:SetPadding({ Left = 16, Top = 16, Right = 16, Bottom = 16 })
        holder:SetContent(content)
        holder:SetVisibility(ui.SELF_HIT_TEST_INVISIBLE)
        local slot = ui.addColumn(columns, ui.sized(ui.onGrid(ui.gridWidget(), ui.makeScroll(holder, false, true)), width, nil), left)
        slot:SetVerticalAlignment(0)
    end

    -- Both pages begin and end the same: nil without a recorded inventory
    local function begin(detail, record, helpersOfPage)
        ui = helpersOfPage
        gearview.forget()
        tips = {}
        local inventory = type(record) == "table" and record.inventory
        if not inventory or type(inventory.start) ~= "table" or #inventory.start == 0 then
            ui.addRow(detail, ui.text(ui.t.noInventory, 15, ui.COLORS.muted), 16, ui.H_LEFT)
            return nil
        end
        names = inventory.names or {}
        return inventory
    end
    local function finish(detail, columns)
        local slot = ui.addRow(detail, columns, 16)
        slot:SetSize({ SizeRule = 1, Value = 1 })
        slot:SetVerticalAlignment(0)
        -- the hover texts last, they come after the pictures
        for _, tip in ipairs(tips) do jobs[#jobs + 1] = tip end
        tips = nil
    end

    function gearview.build(detail, record, helpersOfPage)
        local inventory = begin(detail, record, helpersOfPage)
        if not inventory then return end
        local t = ui.t
        local last = {}
        for _, item in ipairs(inventory.last or {}) do if item.uid then last[item.uid] = item end end
        local tree = gearview.tree(inventory.start, inventory.paths, inventory.names)
        local leftWidth, rightWidth = 640, ui.width - 640 - 24
        local leftInner, rightInner = 600, rightWidth - 40

        local left = ui.vbox()
        for k, weapon in ipairs(tree.weapons) do
            head(left, k == 1 and t.gearPrimary or t.gearWeapon, k == 1)
            local parts, mags = gearview.parts(weapon)
            local total, types = gearview.rounds(weapon)
            local loaded = 0 -- in the magazine; without one all rounds
            for _, mag in ipairs(mags) do loaded = loaded + (gearview.rounds(mag)) end
            if #mags == 0 then loaded = total end
            local caliber = types[1] and types[1].item.id:match("^ID_([^_]+)")
            local tip = { longName(weapon) }
            if weapon.item.dur then tip[2] = string.format(t.gearDurability, durability(weapon)) end
            ui.addRow(left, cell(weapon, leftInner, 200, { side = PHOTO, value = loaded > 0 and tostring(loaded) or nil,
                valueSize = 15, corner = caliber, tip = table.concat(tip, "\n") }), 8, ui.H_LEFT)
            for _, entries in ipairs(gearview.rows(parts, leftInner)) do
                local row = ui.hbox()
                ui.addRow(left, row, GAP, ui.H_LEFT)
                for n, entry in ipairs(entries) do
                    ui.addColumn(row, slotOf(entry[1], last, entry[2] and LONG or CELL, CELL, entry[2] and 150 or 72), n == 1 and 0 or GAP)
                end
            end
            for _, round in ipairs(types) do mags[#mags + 1] = round end
            cells(left, mags, last, leftInner, CELL, 72)
        end

        -- gear and pockets on the left, rig and backpack on the right
        local worn, rig, backpack = {}, {}, {}
        for _, node in ipairs(tree.worn) do
            worn[#worn + 1] = node
            local path = node.place or ""
            local into = path:find("Backpack", 1, true) and backpack or path:find("Rig", 1, true) and rig or worn
            for _, child in ipairs(node.children) do
                if into == worn then child.on = node end -- what is mounted on a helmet
                into[#into + 1] = child
            end
        end
        local gear, bags = ui.vbox(), ui.vbox()
        local gearInner = WORN * 2 + GAP
        local function group(list, title, nodes, width, size, side, first)
            if #nodes == 0 then return first end
            head(list, title, first)
            cells(list, nodes, last, width, size, side)
            return false
        end
        local first = group(gear, t.gearWorn, worn, gearInner, WORN, 134, true)
        group(gear, t.gearPockets, gearview.content(tree.pockets), gearInner, CELL, 72, first)
        first = group(bags, t.gearRig, gearview.content(rig), rightInner - gearInner - 24, CELL, 72, true)
        group(bags, t.gearBackpack, gearview.content(backpack), rightInner - gearInner - 24, CELL, 72, first)
        local right = ui.hbox()
        ui.addColumn(right, ui.sized(gear, gearInner, nil))
        ui.addColumn(right, ui.sized(bags, rightInner - gearInner - 24, nil), 24)

        local columns = ui.hbox()
        panel(columns, left, leftWidth, 0)
        panel(columns, right, rightWidth, 24)
        finish(detail, columns)
    end

    -- A cell of Loot & Lost: the amount at the bottom right from 2 on, a
    -- single item its uses or durability
    local function changeCell(node)
        local t, value = ui.t, worth(node)
        local sold = value and string.format(t.gearSell, prices.text(value)) or nil
        if node.kind == "weapon" then
            local tip = { longName(node) }
            for _, part in ipairs(node.parts) do tip[#tip + 1] = "+ " .. shortName(part) end
            tip[#tip + 1] = sold
            return cell(node, WEAPON_WIDTH, WORN, { side = WEAPON_WIDTH, value = durability(node), tip = table.concat(tip, "\n"),
                corner = #node.parts > 0 and string.format(t.gearParts, #node.parts) or nil })
        end
        value = nil
        if node.uses then
            local uses = math.floor(node.uses * 10 + 0.5) / 10
            value = uses == 1 and t.gearUse or string.format(t.gearUses, string.format("%g", uses))
        elseif node.item.n > 1 then
            value = tostring(node.item.n)
        else
            value = durability(node)
        end
        local long = node.kind == "attachment" and isLong(node)
        return cell(node, long and LONG or CELL, CELL, { side = long and 150 or 72, value = value, tip = longName(node) .. (sold and "\n" .. sold or "") }),
            long and LONG or CELL
    end

    local function changeList(list, nodes, width, empty)
        if #nodes == 0 then
            ui.addRow(list, ui.text(empty, 15, ui.COLORS.muted), 8, ui.H_LEFT)
            return
        end
        local row, used
        for _, node in ipairs(nodes) do
            local widget, size = changeCell(node)
            size = size or WEAPON_WIDTH
            -- weapons are higher, the others start in a row of their own
            if not row or used + size > width or row.kind ~= (node.kind == "weapon") then
                local box = ui.hbox()
                ui.addRow(list, box, row and GAP or 8, ui.H_LEFT)
                row, used = { box = box, kind = node.kind == "weapon" }, 0
            end
            ui.addColumn(row.box, widget, used == 0 and 0 or GAP)
            used = used + size + GAP
        end
    end

    -- With a provided loadout nothing but resources may be
    -- taken out: the equipment was never the player's, so nothing is lost.
    function gearview.buildChanges(detail, record, helpersOfPage, kia)
        local lent = record and record.lent == true
        kia = kia or lent
        local inventory = begin(detail, record, helpersOfPage)
        if not inventory then return end
        local t = ui.t
        if not kia and type(inventory.last) ~= "table" then
            ui.addRow(detail, ui.text(t.noInventoryEnd, 15, ui.COLORS.muted), 16, ui.H_LEFT)
            return
        end
        local loot, lost = gearview.changes(inventory, kia)
        local width = (ui.width - 24) / 2
        local columns, sums, priced = ui.hbox(), {}, prices.ready()
        for k, side in ipairs({ { t.gearLoot, loot, t.gearNoLoot }, { lent and t.gearLeft or t.gearLost, lost, t.gearNoLost } }) do
            local list = ui.vbox()
            head(list, side[1], true)
            local sum = 0
            for _, node in ipairs(side[2]) do sum = sum + (worth(node) or 0) end
            sums[k] = prices.text(sum)
            if lent and k == 2 then
                ui.addRow(list, ui.text(t.gearLent, 15, ui.COLORS.text), 8, ui.H_LEFT)
            elseif #side[2] > 0 and priced then ui.addRow(list, ui.text(string.format(t.gearSell, sums[k]), 15, ui.COLORS.text), 8, ui.H_LEFT) end
            changeList(list, side[2], width - 40, side[3])
            panel(columns, list, width, k == 1 and 0 or 24)
        end
        finish(detail, columns)
    end

    return gearview
end
