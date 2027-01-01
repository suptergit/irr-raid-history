--[[
STATS tab in the Intel Center (the hideout laptop, W_IRR_LaptopUI_C).

The tab
  A real tab after UPGRADES, registered with the tab list's RegisterTab, so
  a click and Q / E reach it like the game's own tabs. Our view is
  an extra page of the tab list's content switcher (TabSwitcher), shown
  while STATS is the active tab.
  The descriptor is UPGRADES' own (from PreregisteredTabInfoArray): its id,
  text and content class are changed for the call and set back afterwards;
  the tooltip stays UPGRADES' own (empty, as on every game tab).
  0.9.1 / 0.9.2 built the descriptor as a Lua table; fields left out
  (TabTooltip, IconBrush) were zero memory, and the tab button read the
  empty tooltip on hover: access violation at address 0.

The view (laid out like MISSIONS)
  top     sub-tabs Raid List | Overall | Weapon Stats | Data, boxes with a
          thin outline, the active one olive; a thin line under them
  below   cream line on the left, lined up with the headline; then the
          page (at most MAIN_WIDTH wide, scrolls with the mouse wheel) and
          a second column with body maps and personal bests
  On 16:9 the columns fill the screen; on 32:9 they keep their width
  and the game's map stays visible to the right. The page reaches down to
  the game's bottom bar by itself (fill slots, nothing measured).

Look
  Text uses the font of the Intel Center's headline (copied as the engine
  struct, only the size is changed), colours are measured from the game's
  screens.

Data comes from history.json and records.json (see history.lua, records.lua).
]]

local statsUi = {}

local log, try, valid, className

local TAB_ID = "Stats"
-- "history" is the Raid List; it also holds what was the Last Raid page
local PAGES = { "overall", "history", "weapons", "data" }

-- Layout in Slate units of the Intel Center's content area
-- Laid out for 16:9, left-aligned: 2560 units wide at 1440
local MAIN_WIDTH, SIDE_WIDTH, GAP = 1300, 620, 32 -- 1300: the Weapon Stats heads need ~1130
local BOTTOM_ROOM = 24       -- free space under the page, above the game's bottom bar
local SUBTAB_WIDTH = 150     -- sub-tab boxes as on MISSIONS (Active | Completed | Archived)
local BAR_WIDTH = 6          -- cream bar left of the content, if the game's scroll box is missing
local LEFT_INSET = 0         -- 0 (was 25; the cream bar stood 25 units right of MISSIONS, measured in screenshots)
local ROWS_PER_PAGE = 30     -- history list, as on MISSIONS
local LIST_WIDTH = 560       -- history list, as wide as the MISSIONS list
local HISTORY_WIDTH = 2250   -- raid list page: list, raid values and kills, the soldiers on the right
local MAPS_COLUMN = 300      -- raid list: the two soldiers one above the other
local SCROLL_ROOM = 24       -- kill rows keep clear of the scroll bar
local RESULT_WIDTH = 124     -- result box at the end of a history row
local ROW_HEIGHT = 52
local LINE_TO_CONTENT = 16   -- cream line left of the content, content and sub-tabs start after it

-- Body map geometry: x, y, width, height on 120 x 190
local ZONES = {
    Head = { 45, 4, 30, 28 }, Thorax = { 38, 36, 44, 42 }, Stomach = { 40, 80, 40, 28 },
    LeftArm = { 18, 38, 18, 62 }, RightArm = { 84, 38, 18, 62 },
    LeftLeg = { 40, 112, 18, 62 }, RightLeg = { 62, 112, 18, 62 },
    LeftFoot = { 37, 177, 21, 10 }, RightFoot = { 62, 177, 21, 10 },
}

local function rgb(hex, alpha)
    local function channel(index)
        local c = tonumber(hex:sub(index, index + 1), 16) / 255
        return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
    end
    return { R = channel(1), G = channel(3), B = channel(5), A = alpha or 1 }
end

-- Measured from the Intel Center (Deploy, Marketplace, Messages)
local COLORS = {
    text = rgb("E9E4D4"), label = rgb("A9A597"), muted = rgb("7D7A6E"),
    accent = rgb("D3D3B3"),            -- cream accent line left of lists
    selected = rgb("60695A"),          -- olive selected row
    hover = rgb("464B3C"),             -- olive of the active tab
    tile = rgb("1F1F1E", 0.88),        -- row and tile background
    panel = rgb("141513", 0.82),
    line = rgb("767464"),              -- separator under section titles
    subtab = rgb("040404", 0.75),      -- sub-tab box (MISSIONS: Completed)
    subtabActive = rgb("20261D"),      -- active sub-tab box (MISSIONS: Active)
    subtabHover = rgb("2C3327"),
    tileOnGrid = rgb("1F1F1E", 0.55), -- rows on the grid panel, which shows through
    searchFill = rgb("070707", 0.9), -- these three only without the grid panel
    searchOutline = rgb("8E9088"), searchEdge = rgb("C0C1BA"), -- MARKETPLACE's search field
    outline = rgb("8C8A78"),           -- thin outline of the sub-tab boxes
    rowSelected = rgb("60695A", 0.45), -- selected history row (olive of the game's selection)
    rowHover = rgb("464B3C", 0.35),
    rowMarked = rgb("8C8A78", 0.22),   -- rows that match the clicked body zone
    zoneHover = rgb("D3D3B3", 0.45), -- frame of a body zone under the mouse
    good = rgb("8FCB9B"), danger = rgb("F09595"),
    zoneEmpty = rgb("3A3F38", 0.75),
    heat = { rgb("F5C4B3"), rgb("F0997B"), rgb("D85A30"), rgb("993C1D") },
    heatTextDark = rgb("4A1B0C"), heatTextLight = rgb("FAECE7"),
    clear = { R = 0, G = 0, B = 0, A = 0 },
}
local VISIBLE, COLLAPSED, HIDDEN, HIT_TEST_INVISIBLE, SELF_HIT_TEST_INVISIBLE = 0, 1, 2, 3, 4
local H_FILL, H_LEFT, H_CENTER = 0, 1, 2
local V_FILL, V_TOP, V_CENTER, V_BOTTOM = 0, 1, 2, 3

------------------------------------------------------------------------------
-- Widget helpers
------------------------------------------------------------------------------

local classes, owner, fontSource = {}, nil, nil

local function class(kind)
    classes[kind] = classes[kind] or StaticFindObject("/Script/UMG." .. kind)
    return classes[kind]
end

-- Game widgets, from the game files (pakchunk0) and the game's exe:
-- the MISSIONS page uses a W_IRR_HorizontalTabList_C for Active | Completed |
-- Archived, a W_IRR_ScrollBox_C for the list and a W_IRR_Line_C under the
-- filters. The tab buttons are IRRBaseButtonWidget, with
-- SetIsSelected(bInIsSelected, bManual).
local WIDGETS = "/Game/Blueprints/InventorySystem/Widgets/NEW_UI/Widgets/"
local GAME_CLASSES = {
    subtab = WIDGETS .. "W_IRR_TabButton_Small.W_IRR_TabButton_Small_C",
    line = WIDGETS .. "W_IRR_Line.W_IRR_Line_C",
    scroll = WIDGETS .. "W_IRR_ScrollBox.W_IRR_ScrollBox_C",
    background = WIDGETS .. "Background/W_IRR_Background.W_IRR_Background_C",          -- row of the MISSIONS list
    listControls = "/Game/Blueprints/UICore/Widgets/Laptop/W_IRR_ListControls.W_IRR_ListControls_C", -- |< < 1/1 > >|
    listItem = "/Game/Blueprints/MissionSystem/UI/JobBoard/W_MissionList_Item.W_MissionList_Item_C", -- MISSIONS row
    header = "/Game/Blueprints/UICore/Widgets/Laptop/W_IRR_Laptop_HeaderCategory.W_IRR_Laptop_HeaderCategory_C", -- MARKETPLACE column head
    tooltip = "/Game/Blueprints/InventorySystem/Widgets/W_OnHoverToolTip.W_OnHoverToolTip_C", -- the inventory's hover text
    searchBox = "/Game/Blueprints/UICore/Widgets/Base/W_IRR_SearchBox.W_IRR_SearchBox_C", -- "Search..." of MISSIONS
    gridBackground = WIDGETS .. "Background/W_IRR_Background_GridAndBlur.W_IRR_Background_GridAndBlur_C", -- MARKETPLACE's grid panel?
    inventorySection = "/Game/Blueprints/InventorySystem/Widgets/W_InventorySection.W_InventorySection_C", -- "TACTICAL RIG" of the inventory
    filterChip = WIDGETS .. "Vendor/W_VendorFilterBar_Item.W_VendorFilterBar_Item_C", -- "Filter: 556x45" of MARKETPLACE
}
local gameClasses, laptopRef = {}, nil
local function gameClass(key)
    if gameClasses[key] == nil then
        local found = try(function() return StaticFindObject(GAME_CLASSES[key]) end)
        gameClasses[key] = valid(found) and found or false
    end
    return gameClasses[key] or nil
end

-- A game UserWidget (a Blueprint): created like the game does, owned by the
-- Intel Center's player. nil if anything is missing.
local function gameWidget(key)
    local cls = gameClass(key)
    if not cls or not valid(laptopRef) then return nil end
    local library = try(function() return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end)
    local player = try(function() return laptopRef:GetOwningPlayer() end)
    if not valid(library) or not valid(player) then return nil end
    local widget = try(function() return library:Create(laptopRef, cls, player) end)
    return valid(widget) and widget or nil
end

local function new(kind)
    local widget = StaticConstructObject(class(kind), owner)
    assert(valid(widget), kind .. " could not be created")
    return widget
end

-- Text in the game's font: the engine struct of a game TextBlock is passed
-- on whole, only the size is changed afterwards on the block's own copy.
local function text(value, size, color)
    local block = new("TextBlock")
    block:SetText(FText(tostring(value)))
    if fontSource then pcall(function() block:SetFont(fontSource.Font) end) end
    pcall(function()
        local font = block.Font
        font.Size = size or 14
        block:SetFont(font)
    end)
    block:SetColorAndOpacity({ SpecifiedColor = color or COLORS.text, ColorUseRule = 0 })
    block:SetVisibility(HIT_TEST_INVISIBLE)
    return block
end

local function rect(color)
    local image = new("Image")
    image:SetColorAndOpacity(color)
    image:SetVisibility(HIT_TEST_INVISIBLE)
    return image
end

local function sized(child, width, height)
    local box = new("SizeBox")
    if width then box:SetWidthOverride(width) end
    if height then box:SetHeightOverride(height) end
    box:SetContent(child)
    return box
end

local function framed(child, color, padding)
    local border = new("Border")
    border:SetBrushColor(color)
    local p = padding or 10
    border:SetPadding({ Left = p, Top = p * 0.7, Right = p, Bottom = p * 0.7 })
    border:SetContent(child)
    border:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    return border, border
end

local function vbox()
    local box = new("VerticalBox")
    box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    return box
end

local function hbox()
    local box = new("HorizontalBox")
    box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    return box
end

local function addRow(list, child, top, align)
    local slot = list:AddChildToVerticalBox(child)
    slot:SetPadding({ Left = 0, Top = top or 0, Right = 0, Bottom = 0 })
    slot:SetHorizontalAlignment(align or H_FILL)
    return slot
end

local function addColumn(row, child, left, fill)
    local slot = row:AddChildToHorizontalBox(child)
    slot:SetPadding({ Left = left or 0, Top = 0, Right = 0, Bottom = 0 })
    slot:SetVerticalAlignment(V_TOP)
    if fill then slot:SetSize({ SizeRule = 1, Value = fill }) end
    return slot
end

local function place(canvas, child, x, y, width, height, centered)
    local slot = canvas:AddChildToCanvas(child)
    if centered then
        slot:SetAlignment({ X = 0.5, Y = 0.5 })
        slot:SetAutoSize(true)
    else
        slot:SetSize({ X = width, Y = height })
    end
    slot:SetPosition({ X = x, Y = y })
end

local t -- texts of the current language

-- The soldier (silhouette.lua); nil if its images are missing
local SILHOUETTE_SIDE = 58
local silhouette
local clickable, bareButton -- defined with the click polling below
-- click: { selected = zone or nil, onZone = fn(zone) } makes the zones clickable
local function soldier(counts, fatalPart, scale, click)
    if not silhouette then return nil end
    local canvas, width, height, zones = silhouette.build({
        new = new, label = function(value, size, color) return text(value, size, color) end,
        button = click and function(content) return bareButton(content, true) end or nil,
        context = laptopRef, counts = counts, fatal = fatalPart,
        scale = scale or 0.8, labelWidth = SILHOUETTE_SIDE, names = t and t.zoneShort, numberSize = 16, nameSize = 10,
        colors = {
            heat = COLORS.heat, empty = COLORS.zoneEmpty, outline = COLORS.line, gap = rgb("141513"),
            gear = rgb("141513", 0.55), fatal = COLORS.danger, lead = rgb("767464", 0.8), dot = COLORS.accent,
            text = COLORS.text, muted = COLORS.muted, danger = COLORS.danger, name = COLORS.label,
            clear = COLORS.clear,
        },
    })
    if not canvas then return nil end
    -- a click on a zone (number, name or the zone itself): frame on hover,
    -- cream frame while selected; a second click on the same zone clears it
    for zone, parts in pairs(zones or {}) do
        clickable(parts.buttons[1], function() click.onZone(zone) end, { parts.frame }, click.selected == zone,
            { buttons = parts.buttons, colors = { selected = COLORS.accent, hover = COLORS.zoneHover, idle = COLORS.clear },
              tip = click.hint and string.format(click.hint, (t.parts or {})[zone] or zone, (counts or {})[zone] or 0) })
    end
    return sized(canvas, width, height)
end

local function bodyMap(scale, counts, fatalPart, figureScale, click)
    local figure = soldier(counts, fatalPart, figureScale, click)
    if figure then return figure end
    local canvas = new("CanvasPanel")
    canvas:SetVisibility(HIT_TEST_INVISIBLE)
    for part, zone in pairs(ZONES) do
        local x, y, w, h = zone[1] * scale, zone[2] * scale, zone[3] * scale, zone[4] * scale
        if part == fatalPart then
            -- the kill shot: a red frame around the zone
            place(canvas, rect(COLORS.danger), x - 2, y - 2, w + 4, h + 4)
        end
        local hits = counts[part] or 0
        local color = hits > 0 and COLORS.heat[math.min(4, math.ceil(hits / 2))] or COLORS.zoneEmpty
        place(canvas, rect(color), x, y, w, h)
        if hits > 0 then
            place(canvas, text(hits, 11, hits > 4 and COLORS.heatTextLight or COLORS.heatTextDark),
                x + w / 2, y + h / 2, nil, nil, true)
        end
    end
    return sized(canvas, 120 * scale, 190 * scale)
end

------------------------------------------------------------------------------
-- Formatting
------------------------------------------------------------------------------


-- Map names as the player knows them: "LVL_Quarry" -> "Quarry".
-- Raids without a recorded map: `unknown`, else "Unknown map".
local function mapName(key, unknown)
    if key == "?" or not key or key == "" then return unknown or t.unknownMapName end
    return (key:gsub("^LVL_", ""):gsub("_", " "))
end

-- Two body maps: hits taken, hits dealt; side by side, or one above the
-- other with `stacked` (Raid List). `fatalDealt` and `dealtTitle`: a
-- selected kill (its hits, its kill shot). `scale`: size of the soldier.
-- `clicks`: { taken = click, dealt = click } for clickable zones (see soldier)
local function bodyMaps(list, taken, dealt, top, fatalPart, fatalDealt, dealtTitle, takenTitle, scale, stacked, clicks)
    local maps = stacked and vbox() or hbox()
    clicks = clicks or {}
    for index, entry in ipairs({ { taken, takenTitle or t.hitsTaken, fatalPart, clicks.taken },
        { dealt, dealtTitle or t.hitsDealt, fatalDealt, clicks.dealt } }) do
        local column = vbox()
        addRow(column, bodyMap(0.95, entry[1], entry[3], scale, entry[4]), 0, H_CENTER)
        local sum = 0
        for _, hits in pairs(entry[1]) do sum = sum + hits end
        addRow(column, text(entry[2] .. " · " .. sum, 12, COLORS.label), 6, H_CENTER)
        if stacked then
            addRow(maps, column, index == 1 and 0 or 22, H_CENTER)
        else
            addColumn(maps, column, index == 1 and 0 or 20, 1)
        end
    end
    addRow(list, maps, top or 12)
end

local function number(value)
    local digits = tostring(math.floor((value or 0) + 0.5))
    return (digits:reverse():gsub("(%d%d%d)", "%1" .. t.thousands):reverse():gsub("^%" .. t.thousands, ""))
end

local function meters(value) return value and (string.format("%.0f", value) .. " m") or "–" end
local function percent(value) return value and (value .. "%") or "–" end
local function km(value) return string.format("%.1f km", (value or 0) / 1000) end

local function duration(seconds)
    if not seconds then return "–" end
    seconds = math.floor(seconds)
    return string.format("%d:%02d:%02d", seconds // 3600, seconds // 60 % 60, seconds % 60)
end

local function weaponName(value) return type(value) == "string" and value or "?" end

local function factionName(value) return value == "?" and t.others or value end

-- "Head · Head" says the same twice; show the bone only when it adds something
-- Weapons that kill by blast, not by a hit on a body part
local function isExplosive(weapon)
    local w = tostring(weapon or ""):lower()
    for _, word in ipairs({ "grenade", "rgo_", "rgd", "_f1_", "m67", "vog", "gp25", "gp-25", "m203", "rpg", "explos", "claymore", "airstrike", "mortar" }) do
        if w:find(word, 1, true) then return true end
    end
    return false
end

-- Damage you did to yourself: "Fall" without a weapon, else "Own fire"; nil if
-- somebody else did it (statsUi.noKiller is report.noKiller, set by main.lua)
function statsUi.ownText(hit)
    local cause = statsUi.noKiller(hit)
    return cause and t.causes[cause] or hit.selfInflicted and t.selfInflicted or nil
end

-- The player's cause of death in words; raids saved before 0.11.5 have no
-- cause and are judged by their weapon
local function deathText(d)
    local cause = d.cause or (isExplosive(d.weapon) and (d.selfInflicted and "ownExplosion" or "explosion"))
        or (d.selfInflicted and "ownFire") or (d.weapon and "gunshot") or nil
    local part = d.bodyPart and (t.parts[d.bodyPart] or d.bodyPart)
    local word = t.causes[cause or ""]
    if cause == "bleeding" or cause == "fall" then return word end
    if word and part then return word .. " · " .. part end
    return word or part or "–"
end

local function killShotText(part, bone, weapon)
    if not part then return isExplosive(weapon) and t.explosion or "–" end
    if isExplosive(weapon) then return t.explosion .. " · " .. (t.parts[part] or part) end
    -- the body part only: the bone (spine_04, lowerarm_2) says nothing more
    return t.parts[part] or part or "?"
end

------------------------------------------------------------------------------
-- Building blocks of the pages
------------------------------------------------------------------------------

-- Section title with a thin line filling the rest of the width, like the game's lists
local function section(list, value, top)
    local row = hbox()
    addColumn(row, text(value, 15, COLORS.text))
    local slot = addColumn(row, sized(rect(COLORS.line), nil, 1), 12, 1)
    slot:SetVerticalAlignment(V_CENTER)
    addRow(list, row, top or 24) -- 24 between sections (was 32)
end

-- Kills by faction as tile entries, most first
local function factionTiles(factions)
    local list = {}
    for faction, kills in pairs(factions or {}) do list[#list + 1] = { factionName(faction), number(kills) } end
    table.sort(list, function(a, b) return tonumber((a[2]:gsub("%D", ""))) > tonumber((b[2]:gsub("%D", ""))) end)
    return list
end

-- Shared values of a raid and of all raids, the same on every page:
-- kill shots "h · b · l", kills by faction (top one, the others in the note),
-- accuracy with "hits of shots", headshots with their share of the hits,
-- injuries "bleeding · fracture"
local function killShotsValue(zones)
    zones = zones or {}
    return { number(zones.head or 0), number(zones.body or 0), number(zones.limbs or 0) } -- each over its word
end
local function factionValue(factions)
    local list = factionTiles(factions)
    if #list == 0 then return "–", nil end
    local rest = {}
    for index = 2, math.min(4, #list) do rest[#rest + 1] = list[index][1] .. " " .. list[index][2] end
    return list[1][1] .. " " .. list[1][2], #rest > 0 and table.concat(rest, " · ") or nil
end
local function accuracyNote(hits, shots)
    if not shots or shots <= 0 then return nil end
    return string.format(t.hitsOfShots, hits or 0, shots)
end
local function headshotNote(headshots, hits)
    if not hits or hits <= 0 then return nil end
    return string.format(t.headshotRate, math.floor((headshots or 0) / hits * 100 + 0.5))
end
-- "2 × Bandage" for one kind of item, else "3 MEDICAL ITEMS"; nil without any
local function medicalNote(entry)
    local used = entry.medicalUsed or 0
    if used <= 0 then return nil end
    local list = entry.medical or {}
    if #list == 1 and list[1].item then
        return string.format(t.medicalOne, used, (list[1].item:gsub("^ID_", ""):gsub("_", " ")))
    end
    return used == 1 and t.medicalItem or string.format(t.medicalItems, used)
end
local function injuriesValue(entry)
    return { number(entry.bleedings or 0), number(entry.fractures or 0) }
end

-- Tiles of label, value, colour and an optional small note, `perRow` per line
local function tiles(list, entries, perRow)
    local TILE_HEIGHT = 96
    local row
    for index, entry in ipairs(entries) do
        if (index - 1) % perRow == 0 then
            row = hbox()
            addRow(list, row, index == 1 and 16 or 8) -- 8 between tile rows, like between tiles
        end
        local cell = vbox()
        local trend = entry[5]
        -- the average: under the value when the tile has no note, else in the
        -- head line (long labels like LONGEST KILL ran into it, 0.25.2)
        local avgBelow = trend and trend.average and not entry[4]
        if trend and trend.average and not avgBelow then
            -- the average in the label line, on the right: beside the value
            -- it ran out of the tile
            local head = hbox()
            addColumn(head, text(entry[1], 12, COLORS.label), 0, 1)
            addColumn(head, text(string.format(t.average, trend.average), 12, COLORS.muted), 8)
            addRow(cell, head, 0)
        else
            addRow(cell, text(entry[1], 12, COLORS.label), 0, H_LEFT)
        end
        if type(entry[2]) == "table" then
            -- several numbers, each over its word of the note "HEAD · BODY · LIMBS"
            local words = {}
            for word in tostring(entry[4] or ""):gmatch("[^·]+") do words[#words + 1] = word:match("^%s*(.-)%s*$") end
            -- no dots between the numbers: each number stands left-aligned
            -- over its word, so a dot only pushed the number off its word
            local parts = hbox()
            -- "BLEEDING FRACTURE" ran over the edge of its tile
            local gap = #table.concat(words) >= 15 and 8 or 14
            for index, part in ipairs(entry[2]) do
                local sub = vbox()
                addRow(sub, text(part, 24, entry[3]), 0, H_LEFT)
                if words[index] then addRow(sub, text(words[index], 12, COLORS.label), 2, H_LEFT) end
                addColumn(parts, sub, index > 1 and gap or 0)
            end
            addRow(cell, parts, 2, H_LEFT)
            if entry.note then addRow(cell, text(entry.note, 12, COLORS.label), 2, H_LEFT) end -- under the words
        elseif entry[5] then
            -- against your average: arrow and the average beside the value
            -- the arrow is an image: the game's font has no triangles
            local line = hbox()
            addColumn(line, text(entry[2], 24, entry[3]), 0)
            local picture = silhouette and silhouette.arrow and
                silhouette.arrow(new, laptopRef, trend.flat and "flat" or trend.up,
                    trend.flat and COLORS.muted or (trend.good and COLORS.good or COLORS.danger))
            if picture then
                local arrow = addColumn(line, sized(picture, 13, 13), 8)
                arrow:SetVerticalAlignment(V_CENTER)
            end
            addRow(cell, line, 2, H_LEFT)
            if entry[4] then addRow(cell, text(entry[4], 12, COLORS.label), 2, H_LEFT) end
            if avgBelow then addRow(cell, text(string.format(t.average, trend.average), 12, COLORS.muted), 2, H_LEFT) end
        else
            addRow(cell, text(entry[2], 24, entry[3]), 2, H_LEFT)
            if entry[4] then addRow(cell, text(entry[4], 12, COLORS.label), 2, H_LEFT) end
        end
        local tile = framed(cell, COLORS.tile, 14)
        if entry.tip then -- a hover text
            tile:SetVisibility(VISIBLE)
            statsUi.giveTip(tile, entry.tip)
        end
        -- one height for all tiles, a tile without a note
        -- no longer makes its row lower (label, value and a note line)
        local box = new("SizeBox")
        pcall(function() box:SetMinDesiredHeight(TILE_HEIGHT) end)
        box:SetContent(tile)
        box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
        local tileSlot = addColumn(row, box, (index - 1) % perRow == 0 and 0 or 8, 1)
        pcall(function() tileSlot:SetVerticalAlignment(V_FILL) end) -- the tallest tile of a row sets it
    end
    -- Keep the last line's tiles as wide as the others
    local rest = (#entries % perRow == 0) and 0 or (perRow - #entries % perRow)
    for _ = 1, rest do addColumn(row, rect(COLORS.clear), 8, 1) end
end

local render -- defined with the view below

-- Clickable elements of the current page (rows, paging buttons):
-- { button = widget polled for press and hover, onClick = fn, highlight = image or nil, selected = bool }
-- extra: buttons (several buttons act as one: a body zone), colors
-- ({ selected, hover, idle } instead of the row colours), marked (a row
-- matching the clicked body zone)
local clickables = {}
-- extra.tip: the hover text, given to the button the first time the
-- mouse is over it (statsUi.giveTip), so hundreds of rows cost nothing until used
clickable = function(button, onClick, highlight, selected, extra)
    local item = { button = button, onClick = onClick, highlight = highlight, selected = selected }
    pcall(function() button.IsFocusable = false end) -- the game's buttons too, if not built yet
    for key, value in pairs(extra or {}) do item[key] = value end
    clickables[#clickables + 1] = item
    return item
end

-- A plain UMG button without its own look, around `content`
-- noPadding: without the button style's own inner padding (normal and
-- pressed). The columns of the kill distances need it: with the padding each
-- column was wider than planned and the right part of the chart was cut off
--. The style is changed as a whole copy, like the fonts.
bareButton = function(content, noPadding)
    local button = new("Button")
    button:SetBackgroundColor(COLORS.clear)
    statsUi.ownButtons[button] = true -- plays the game's button sounds
    -- never takes the keyboard focus: a clicked button had it, the
    -- page was then built anew and the focus was gone with the button, so
    -- ESC no longer reached the laptop
    pcall(function() button.IsFocusable = false end)
    if noPadding then
        local done = pcall(function()
            local style = button.WidgetStyle
            for _, key in ipairs({ "NormalPadding", "PressedPadding" }) do
                local margin = style[key]
                margin.Left, margin.Top, margin.Right, margin.Bottom = 0, 0, 0, 0
            end
            button:SetStyle(style)
        end)
    end
    local slot = button:SetContent(content)
    pcall(function()
        slot:SetHorizontalAlignment(H_FILL)
        slot:SetVerticalAlignment(V_FILL)
        slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end)
    button:SetVisibility(VISIBLE)
    return button
end

-- Sorting of the tables: by table id, { column, descending }
local sortState = {}

-- Value of a cell for sorting: numbers (also "1,234", "45%", "28 m", "$ 140",
-- "0:12:59") as numbers, the rest as lower-case text
local function sortValue(cell)
    local value = cell
    if type(cell) == "table" then value = cell.sort or cell[1] end
    if type(value) == "number" then return value end
    local s = tostring(value or "")
    local h, m, sec = s:match("^(%d+):(%d%d):(%d%d)$")
    if h then return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(sec) end
    local n = s:gsub("[%$,%%%s]", ""):gsub("km$", "000"):gsub("m$", "")
    return tonumber(n) or s:lower()
end

-- Column widths from the content: the head's text (the MARKETPLACE head
-- uses a large font) with room for the sort arrow, or the longest cell.
-- Estimates in Slate units per character; cells clip instead of overlapping.
-- A column is never narrower than its head (text and arrow): a squeezed head
-- put the arrow over its text. Too little
-- room is taken from the cells, which clip.
-- measured in cell text about 12 px a character (was 9, names ran into the next column)
local HEAD_CHAR, CELL_CHAR, ARROW_ROOM, CELL_ROOM, CELL_GAP = 15, 12, 36, 22, 10
local function columnWidths(columns, rows, maxWidth)
    local heads, widths, total, headTotal = {}, {}, 0, 0
    for index, column in ipairs(columns) do
        local head = utf8.len(tostring(column[1])) * HEAD_CHAR + (column[1] ~= "" and ARROW_ROOM or 0)
        local need = head
        for _, cells in ipairs(rows) do
            local cell = cells[index]
            local value = type(cell) == "table" and cell[1] or cell
            need = math.max(need, utf8.len(tostring(value == nil and "–" or value)) * CELL_CHAR + CELL_ROOM)
        end
        heads[index], widths[index] = head, need
        total, headTotal = total + need, headTotal + head
    end
    if not maxWidth or total <= 0 then return widths end
    if total <= maxWidth then
        -- fill the available width
        for index = 1, #widths do widths[index] = math.floor(widths[index] * maxWidth / total) end
    elseif headTotal < maxWidth then
        -- shrink only what the cells need beyond their head
        local factor = (maxWidth - headTotal) / (total - headTotal)
        for index = 1, #widths do
            widths[index] = math.floor(heads[index] + (widths[index] - heads[index]) * factor)
        end
    else
        for index = 1, #widths do widths[index] = math.floor(widths[index] * maxWidth / total) end
    end
    return widths
end

local function clipped(child, width)
    local box = sized(child, width, nil)
    pcall(function() box:SetClipping(1) end) -- ClipToBounds
    return box
end

-- One column head: the game's header category (as on MARKETPLACE), or text
local function columnHead(row, title, width, first, onClick, sortedDesc, tip)
    tip = tip and (tip .. "\n" .. t.tipSort) or t.tipSort -- what the column holds
    local head = title ~= "" and onClick and gameWidget("header")
    if head then
        pcall(function() head["Section Name"] = FText(title) end)
        -- The sort arrow goes in front of the word (at the end of the
        -- head, after its line, it looked like it belonged to the next column).
        -- The game's arrow widget is taken out of the head and put before it;
        -- hidden on unsorted columns, so every word keeps its place.
        -- Up = ascending, down = descending (it points up by itself).
        local cell = hbox()
        local arrow = try(function() return head.Arrow end)
        if valid(arrow) then
            pcall(function() arrow:RemoveFromParent() end)
            local arrowSlot = addColumn(cell, arrow, 0)
            pcall(function() arrowSlot:SetVerticalAlignment(V_CENTER) end)
            pcall(function()
                arrow:SetVisibility(sortedDesc == nil and HIDDEN or SELF_HIT_TEST_INVISIBLE) -- keeps its room
                if sortedDesc ~= nil then
                    pcall(function() arrow:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
                    pcall(function() arrow:SetRenderTransformAngle(sortedDesc and 180 or 0) end)
                end
            end)
        end
        local headSlot = addColumn(cell, head, valid(arrow) and 4 or 0, 1)
        pcall(function() headSlot:SetVerticalAlignment(V_CENTER) end)
        -- the arrow's room sits left of the column, so the
        -- word starts where the cells below start (it stood 15 units right of
        -- them, measured in the Raid List screenshot)
        local shift = valid(arrow) and 15 or 0
        addColumn(row, clipped(cell, width + shift), first and 0 or -shift)
        if first and shift > 0 then statsUi.headShift = shift end
        local background = try(function() return head.BackgroundButton end)
        local inner = valid(background) and try(function() return background.Button end)
        local target = valid(inner) and inner or (valid(background) and background or head)
        clickable(target, onClick, nil, nil, { tip = tip })
        return
    end
    local label = text((sortedDesc == nil and "" or (sortedDesc and "▼  " or "▲  ")) .. title, 12,
        sortedDesc == nil and COLORS.label or COLORS.text)
    if onClick and title ~= "" then
        local button = bareButton(label)
        addColumn(row, clipped(button, width), 0)
        clickable(button, onClick, nil, nil, { tip = tip })
    else
        addColumn(row, clipped(label, width), 0)
    end
end

-- Table: columns = { {title, weight}, ... }, rows = { {cell, ...}, ... }, cells may be {value, color, sort = raw, rank = n}:
-- a lower rank comes first in both directions. A column's third entry is a hover text for its head.
-- With an `id` the columns sort by click (first click: highest first, again: reversed).
-- With `rowsList` the rows go there (a scroll box), the head stays in `list`.
-- The button of the last selected row a table built (the kill list: scrolled to
-- after a jump from the kill distances)
local selectedRowButton

local function tableOf(list, columns, rows, emptyText, id, maxWidth, rowsList)
    local state = id and sortState[id]
    if state and #rows > 1 then
        local col, desc = state.column, state.desc
        table.sort(rows, function(a, b)
            local rankA, rankB = type(a[col]) == "table" and a[col].rank or 0, type(b[col]) == "table" and b[col].rank or 0
            if rankA ~= rankB then return rankA < rankB end
            local x, y = sortValue(a[col]), sortValue(b[col])
            if type(x) ~= type(y) then x, y = tostring(x), tostring(y) end
            if x == y then return false end
            if desc then return x > y end
            return x < y
        end)
    end
    local measured = {}
    for _, cells in ipairs(rows) do measured[#measured + 1] = cells end
    if rows.deathRow then measured[#measured + 1] = rows.deathRow end
    local widths = columnWidths(columns, measured, (maxWidth or (MAIN_WIDTH - 40)) - 28)
    if rows.lastFills then -- the columns before the last one have a width of their own
        widths = { table.unpack(rows.lastFills) }
        widths[#columns] = (maxWidth or (MAIN_WIDTH - 40)) - 28
        for _, width in ipairs(rows.lastFills) do widths[#columns] = widths[#columns] - width end
    end
    local header = hbox()
    statsUi.headShift = nil
    for index, column in ipairs(columns) do
        -- first click ascending (1 to n, nearest first), second click descending
        local onClick = id and function()
            local current = sortState[id]
            if current and current.column == index then current.desc = not current.desc
            else sortState[id] = { column = index, desc = false } end
            render(true)
        end
        -- true = descending, false = ascending, nil = not sorted. Not "a and b or nil":
        -- with desc = false that gave nil, and the ascending arrow never showed
        local sortedDesc = nil
        if state and state.column == index then sortedDesc = state.desc == true end
        columnHead(header, column[1], widths[index], index == 1, onClick, sortedDesc, column[3])
    end
    -- same inner padding as the rows below, so heads sit over their columns
    local headerFrame = framed(header, COLORS.clear, 14)
    -- the first head moves into the frame's padding (see columnHead)
    if statsUi.headShift then pcall(function() headerFrame:SetPadding({ Left = 14 - statsUi.headShift, Top = 9.8, Right = 14, Bottom = 9.8 }) end) end
    addRow(list, headerFrame, rows.headTop or 8)
    local all = {}
    for _, cells in ipairs(rows) do all[#all + 1] = cells end
    local target = rowsList or list
    if #all == 0 then addRow(target, text(emptyText or t.noData, 15, COLORS.muted), 8, H_LEFT) end
    if rows.deathRow then all[#all + 1] = rows.deathRow end -- the player's death stays last
    -- rows a search hid keep their room (hidden), so a scrolled page does not jump
    for _, cells in ipairs(rows.trailing or {}) do all[#all + 1] = cells end
    -- rows.placeholders: invisible rows after the real ones, laid out exactly
    -- like a clickable row, so the table keeps its height (the kills of
    -- a column; a shorter list made the page scroll back up)
    for _ = 1, rows.placeholders or 0 do
        local blank = {}
        for index = 1, #columns do blank[index] = columns[index][1] == "" and "" or "–" end
        blank.onClick, blank.placeholder = function() end, true
        all[#all + 1] = blank
    end
    for _, cells in ipairs(all) do
        local line = hbox()
        for index, column in ipairs(columns) do
            local cell = cells[index]
            local value, color = cell, nil
            if type(cell) == "table" then value, color = cell[1], cell[2] end
            -- a column without a head only fills the width (ammunition,
            -- medical, armour); it showed "–" in every row
            if value == nil and column[1] == "" then value = "" end
            local link = cells.links and cells.links[index]
            if link and not cells.placeholder then
                -- a link in the row: its own button as wide as the
                -- text, underlined; it takes the press, so the row does not
                local label = vbox()
                addRow(label, text(value == nil and "–" or value, 15, color), 0)
                local underline = rect(COLORS.clear)
                addRow(label, sized(underline, nil, 2), 2)
                local wrap = hbox()
                local linkButton = bareButton(label, true)
                addColumn(wrap, linkButton, 0)
                addColumn(line, sized(clipped(wrap, math.max(1, widths[index] - CELL_GAP)), widths[index], nil), 0)
                -- underlined only under the mouse, a web
                -- underline at rest is not how the game marks things
                clickable(linkButton, link, { underline }, false,
                    { colors = { selected = COLORS.accent, hover = COLORS.accent, idle = COLORS.clear },
                      tip = cells.linkTips and cells.linkTips[index] })
            else
            -- clipped short of the column end, so a long name never runs into the next
            -- rows.cellSizes: a font size per column, the raid map's details in 12
            local size = rows.cellSizes and rows.cellSizes[index] or 15
            addColumn(line, sized(clipped(text(value == nil and "–" or value, size, color), math.max(1, widths[index] - CELL_GAP)), widths[index], nil), 0)
            end
        end
        if cells.onClick then
            -- a selectable row: tile, highlight (selection, hover), content
            local box = new("Overlay")
            box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
            local highlight = rect(COLORS.clear)
            for _, layer in ipairs({ rect(rows.onGrid and COLORS.tileOnGrid or COLORS.tile), highlight }) do
                local slot = box:AddChildToOverlay(layer)
                pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
            end
            local slot = box:AddChildToOverlay(line)
            -- rows.fullWidth: the button's own inner padding (12 a side)
            -- left the rows narrower than the sections around them; without it
            -- the text keeps its place by 12 more padding of its own
            local inset = rows.fullWidth and 26 or 14
            pcall(function() slot:SetPadding({ Left = inset, Top = 9.8, Right = inset, Bottom = 9.8 }) end)
            local button = bareButton(box, rows.fullWidth)
            addRow(target, button, 4) -- the gap between rows stays
            if cells.placeholder then
                button:SetVisibility(HIDDEN) -- keeps its space, shows and takes nothing
            else
                cells.item = clickable(button, cells.onClick, { highlight }, cells.selected, { marked = cells.marked, tip = cells.tip })
                if cells.selected then selectedRowButton = button end
            end
        else
            -- marked: matches the clicked body zone (Weapon Stats)
            if cells.marked then
                local box = new("Overlay")
                box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
                for _, layer in ipairs({ rect(COLORS.tile), rect(COLORS.rowMarked) }) do
                    local slot = box:AddChildToOverlay(layer)
                    pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
                end
                local slot = box:AddChildToOverlay(line)
                pcall(function() slot:SetPadding({ Left = 14, Top = 9.8, Right = 14, Bottom = 9.8 }) end)
                addRow(target, box, 4)
            else
                local frame = framed(line, COLORS.tile, 14)
                addRow(target, frame, 4)
                -- a row without a click can still have a hover text (the
                -- lethality by weapon); only then it takes the mouse
                if cells.tip then
                    frame:SetVisibility(VISIBLE)
                    statsUi.giveTip(frame, cells.tip)
                end
            end
        end
    end
end

-- A box with the game's background (W_IRR_Background, as in the MISSIONS
-- rows) and `content` on it; a highlight image between them

-- `content` (a scroll box) on the grid panel, both filling an overlay
function statsUi.onGrid(grid, content)
    if not grid then return content end
    local holder = new("Overlay")
    holder:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    pcall(function() grid:SetVisibility(HIT_TEST_INVISIBLE) end)
    for _, layer in ipairs({ grid, content }) do
        local slot = holder:AddChildToOverlay(layer)
        pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
    end
    return holder
end

local function gameBox(content, padding)
    local box = new("Overlay")
    box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    local background = gameWidget("background")
    if background then
        local slot = box:AddChildToOverlay(background)
        pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
    else
        local slot = box:AddChildToOverlay(rect(COLORS.tile))
        pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
    end
    local highlight = rect(COLORS.clear)
    local hslot = box:AddChildToOverlay(highlight)
    pcall(function() hslot:SetHorizontalAlignment(H_FILL); hslot:SetVerticalAlignment(V_FILL) end)
    local cslot = box:AddChildToOverlay(content)
    pcall(function()
        cslot:SetHorizontalAlignment(H_FILL); cslot:SetVerticalAlignment(V_CENTER)
        cslot:SetPadding({ Left = padding or 12, Top = 4, Right = padding or 12, Bottom = 4 })
    end)
    return box, highlight
end

-- The game's scroll box (W_IRR_ScrollBox) around `content`. With `barLeft`
-- the scroll bar is the thick cream bar on the left, as on MISSIONS: the box
-- runs right to left, its content left to right again.
-- tight: no room before the bar either, rows reach it (lists on the grid panel)
local function makeScroll(content, barLeft, tight)
    local scrollClass = gameClass("scroll")
    local scroll = scrollClass and try(function() return StaticConstructObject(scrollClass, owner) end)
    local isGame = valid(scroll)
    if not isGame then scroll = new("ScrollBox") end
    -- a click into the list gave the scroll box the keyboard focus,
    -- and ESC no longer left the Intel Center
    pcall(function() scroll.bIsFocusable = false end)
    local holder = new("Border")
    holder:SetBrushColor(COLORS.clear)
    -- no extra room after the game's bar, as in MISSIONS (measured 10 too much)
    holder:SetPadding({ Left = 0, Top = 0,
        Right = (barLeft or tight) and 0 or 10, Bottom = 0 })
    holder:SetContent(content)
    holder:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    if isGame and barLeft then
        pcall(function() scroll.FlowDirectionPreference = 3 end) -- RightToLeft
        pcall(function() holder.FlowDirectionPreference = 2 end) -- LeftToRight
    end
    -- the game's scroll box keeps 16 before its bar; rows on a grid panel reach it
    if tight then
        pcall(function() scroll:SetScrollbarPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 }) end)
    end
    scroll:AddChild(holder)
    scroll:SetVisibility(VISIBLE) -- receives the mouse wheel
    return scroll, isGame
end

-- Scroll boxes inside the current page, by name, so a re-render keeps their place
local innerScrolls = {}

local function outcomeCell(raid)
    if raid.outcome == "unfinished" then return { t.unfinished, COLORS.muted } end
    return raid.outcome == "kia" and { t.kia, COLORS.danger } or { t.extracted, COLORS.good }
end

------------------------------------------------------------------------------
-- Pages
------------------------------------------------------------------------------

-- Kill distances as standing columns (history.killDistances): one column
-- per step, the count above it, an empty step as a flat track so the axis
-- runs through; the median as a thin line. Plain areas in the game's
-- colours like the body maps: the game's own bar (W_StatProgressBar) is
-- horizontal and bound to an item.
local CHART_HEIGHT, BAR_GAP, TRACK_HEIGHT, LABEL_ROOM = 170, 4, 3, 64

-- Maps switched off on the chart (map key -> true) and the clicked column
-- (its lower bound in metres); kept while in the hideout
local distanceState = { hidden = {}, column = nil, range = nil }
-- distance ranges to zoom on
distanceState.ranges = { { key = "close", from = 0, to = 50 }, { key = "mid", from = 50, to = 150 }, { key = "long", from = 150 } }

-- Map filter of the whole Overall page: distanceState.hidden
-- (map key -> true) leaves out the raids of those maps. Returns
-- { list = shown raids, origin = fn(index in list) -> index in data.list,
--   total, weapons, filtered }
local function overallView(data)
    local hidden = distanceState.hidden
    if not next(hidden) then
        return { list = data.list or {}, origin = function(index) return index end,
            total = data.overall, weapons = data.weapons, filtered = false, hideoutDone = data.hideoutDone }
    end
    local list, index = {}, {}
    for position, raid in ipairs(data.list or {}) do
        if not hidden[raid.map or "?"] then
            list[#list + 1] = raid
            index[#list] = position
        end
    end
    local total = type(data.overallOf) == "function" and data.overallOf(list) or data.overall
    local weapons = type(data.weaponsOf) == "function" and data.weaponsOf(list) or data.weapons
    return { list = list, origin = function(position) return index[position] end,
        total = total, weapons = weapons, filtered = true }
end

-- Raids per map, most first: { { key, raids } }
local function mapsOf(list)
    local counts = {}
    for _, raid in ipairs(list or {}) do
        local key = raid.map or "?"
        counts[key] = (counts[key] or 0) + 1
    end
    local maps = {}
    for key, raids in pairs(counts) do maps[#maps + 1] = { key = key, raids = raids } end
    table.sort(maps, function(a, b)
        if a.raids ~= b.raids then return a.raids > b.raids end
        return a.key < b.key
    end)
    return maps
end

-- Opens a raid in the Raid List with one of its kills selected; set below,
-- where the view and the Raid List state are known
local openRaidKill
-- Weapon Stats of all raids or of the raid selected in the Raid List
-- (the newest, if none was selected yet); kept while in the hideout.
-- weapon: marked after a click on a weapon in the kill list
local weaponsState = { scope = "all" }
local openRaidWeapon -- defined with openRaidKill

-- A row to scroll into view a few frames after the page was built:
-- { box = scroll box, widget, frames = { frame numbers }, frame = counter }
local scrollRequest


-- Buttons of the page whose selection follows a state (the map toggles):
-- { game = W_IRR_TabButton_Small, on = bool, caption }, set in paintToggles
local pageToggles = {}
local function paintToggles()
    for _, toggle in ipairs(pageToggles) do
        if valid(toggle.game) and toggle.applied ~= toggle.on then
            toggle.applied = toggle.on
            pcall(function() toggle.game:SetIsSelected(toggle.on, true) end)
            pcall(function() toggle.game.ButtonTextBlock:SetText(FText(toggle.caption)) end)
        end
    end
end

-- A toggle of the page: the game's small tab button (as the sub-tabs),
-- selected = on; a click calls `onClick`, which changes the state and renders
-- opts: width = a fixed width, icon = a widget
-- drawn over the button instead of the caption, gap = the space before it
local function toggleButton(row, caption, on, first, onClick, tip, opts)
    tip = tip or t.tipToggle
    opts = opts or {}
    local flip = onClick
    local gap = first and 0 or (opts.gap or 6)
    if opts.icon then caption = "" end
    local function holder(button)
        if not (opts.icon or opts.width) then return button end
        local overlay = new("Overlay")
        overlay:SetVisibility(SELF_HIT_TEST_INVISIBLE)
        pcall(function()
            local slot = overlay:AddChildToOverlay(button)
            slot:SetHorizontalAlignment(H_FILL)
            slot:SetVerticalAlignment(V_FILL)
        end)
        if opts.icon then
            pcall(function()
                opts.icon:SetVisibility(HIT_TEST_INVISIBLE)
                local slot = overlay:AddChildToOverlay(opts.icon)
                slot:SetHorizontalAlignment(2) -- centre
                slot:SetVerticalAlignment(V_CENTER)
            end)
        end
        return opts.width and sized(overlay, opts.width, nil) or overlay
    end
    local game = gameWidget("subtab")
    if game then
        if opts.disabled then pcall(function() game:SetRenderOpacity(0.4) end) end
        pcall(function() game.Text = FText(caption) end)
        pcall(function() game.bIsSelectable = true end)
        statsUi.soundSource = game -- its AudioData has the game's button sounds
        local slot = row:AddChildToHorizontalBox(holder(game))
        pcall(function()
            slot:SetPadding({ Left = gap, Top = 0, Right = 0, Bottom = 0 })
            slot:SetVerticalAlignment(V_CENTER)
        end)
        local inner = try(function() return game.Button end)
        if opts.disabled then
            pcall(function() game:SetIsEnabled(false) end)
        else
            clickable(valid(inner) and inner or game, flip, nil, nil, { tip = tip })
        end
        pageToggles[#pageToggles + 1] = { game = game, on = on, caption = caption }
        return
    end
    local button = bareButton(framed(text(opts.icon and "" or ((on and "■  " or "□  ") .. caption), 12, on and COLORS.text or COLORS.muted),
        on and COLORS.subtabActive or COLORS.subtab, 10))
    addColumn(row, holder(button), gap)
    if opts.disabled then
        pcall(function() button:SetRenderOpacity(0.4); button:SetIsEnabled(false) end)
    else
        clickable(button, flip, nil, nil, { tip = tip })
    end
end

-- One map toggle over the kill distances, selected = shown
local function mapToggle(row, map, first)
    local on = not distanceState.hidden[map.key]
    toggleButton(row, mapName(map.key) .. "  ·  " .. map.raids, on, first, function()
        distanceState.hidden[map.key] = on or nil
        distanceState.column = nil -- its kills may be gone
        render(true)
    end, string.format(t.tipMap, mapName(map.key)))
end

local function distanceChart(list, chart, data, whole)
    -- title, line, then step and median on the right
    local head = hbox()
    addColumn(head, text(t.killDistances, 15, COLORS.text))
    local lineSlot = addColumn(head, sized(rect(COLORS.line), nil, 1), 12, 1)
    lineSlot:SetVerticalAlignment(V_CENTER)
    addColumn(head, text(string.format(t.distanceSteps, chart.step) .. "   ·   " ..
        (chart.median and string.format(t.median, math.floor(chart.median + 0.5)) or t.medianNone), 12, COLORS.label), 12)
    addRow(list, head, 32)

    -- the maps are switched at the top of the page
    -- ranges to zoom on: those with kills, each with its count
    if whole and type(data.killDistances) == "function" then
        local counts, any = {}, 0
        local function add(from, count)
            for _, r in ipairs(distanceState.ranges) do
                if from >= r.from and (not r.to or from < r.to) then counts[r.key] = (counts[r.key] or 0) + count end
            end
        end
        for _, bin in ipairs(whole.bins) do add(bin.from, bin.count) end
        if whole.overflow then add(whole.overflow.from, whole.overflow.count) end
        for _, r in ipairs(distanceState.ranges) do if (counts[r.key] or 0) > 0 then any = any + 1 end end
        if any > 1 or distanceState.range then
            local row = hbox()
            toggleButton(row, t.allDistances, distanceState.range == nil, true, function()
                distanceState.range, distanceState.column = nil, nil
                render(true)
            end, t.tipAllDistances)
            for _, r in ipairs(distanceState.ranges) do
                local count = counts[r.key] or 0
                if count > 0 or distanceState.range == r.key then
                    local caption = (r.to and string.format(t.rangeCaption, r.from, r.to) or string.format(t.rangeOpen, r.from))
                    toggleButton(row, caption .. "  ·  " .. count, distanceState.range == r.key, false, function()
                        distanceState.range = distanceState.range ~= r.key and r.key or nil
                        distanceState.column = nil
                        render(true)
                    end, string.format(t.tipRange, caption))
                end
            end
            addRow(list, row, 12, H_LEFT)
        end
    end

    local columns = {}
    for _, bin in ipairs(chart.bins) do
        columns[#columns + 1] = { label = tostring(bin.from), count = bin.count, from = bin.from, to = bin.to, kills = bin.kills }
    end
    if chart.overflow then
        local o = chart.overflow
        columns[#columns + 1] = { label = o.from .. "+", count = o.count, from = o.from, kills = o.kills, open = true }
    end
    local most = 1
    for _, column in ipairs(columns) do most = math.max(most, column.count) end
    local width = MAIN_WIDTH - 40
    local columnWidth = math.floor(width / #columns)
    -- a distance under every n-th column, so the labels keep LABEL_ROOM
    local labelEvery = math.max(1, math.ceil(LABEL_ROOM / columnWidth))

    local bars = hbox()
    local labels = hbox()
    local chosen -- the clicked column, if it still has kills
    for index, column in ipairs(columns) do
        local stack = vbox()
        if column.count > 0 then
            addRow(stack, text(column.count, 12, COLORS.label), 0, H_CENTER)
            local height = math.max(TRACK_HEIGHT, math.floor((CHART_HEIGHT - 22) * column.count / most + 0.5))
            addRow(stack, sized(rect(COLORS.accent), columnWidth - BAR_GAP, height), 4, H_CENTER)
        else
            addRow(stack, sized(rect(COLORS.tile), columnWidth - BAR_GAP, TRACK_HEIGHT), 0, H_CENTER)
        end
        local bottom = new("Border")
        bottom:SetBrushColor(COLORS.clear)
        bottom:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        bottom:SetVerticalAlignment(V_BOTTOM)
        bottom:SetHorizontalAlignment(H_CENTER)
        bottom:SetContent(stack)
        bottom:SetVisibility(SELF_HIT_TEST_INVISIBLE)
        if column.count > 0 then
            -- a column with kills is a button over its whole height:
            -- a click lists its kills under the chart, a second click closes it
            local selected = distanceState.column == column.from
            if selected then chosen = column end
            local box = new("Overlay")
            box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
            local highlight = rect(COLORS.clear)
            for _, layer in ipairs({ highlight, bottom }) do
                local slot = box:AddChildToOverlay(layer)
                pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
            end
            local button = bareButton(sized(box, columnWidth, CHART_HEIGHT), true)
            -- fixed to the column width, so columns and labels always line up
            addColumn(bars, sized(button, columnWidth, CHART_HEIGHT), 0)
            clickable(button, function()
                distanceState.column = (not selected) and column.from or nil
                render(true)
            end, { highlight }, selected, { tip = string.format(t.tipDistance, column.from or 0, column.to or 0, column.count) })
        else
            addColumn(bars, sized(bottom, columnWidth, CHART_HEIGHT), 0)
        end
        -- the lower bound under every n-th column (and the "+" column)
        local label = ((index - 1) % labelEvery == 0 or column.label:find("+", 1, true)) and (column.label .. (index == 1 and " m" or "")) or ""
        local labelBox = sized(text(label, 12, COLORS.muted), columnWidth, nil)
        pcall(function() labelBox:SetClipping(0) end) -- a label may reach into the next columns
        addColumn(labels, labelBox, 0)
    end

    -- the median as a thin line over the columns
    local chartBox = new("Overlay")
    chartBox:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    local barsSlot = chartBox:AddChildToOverlay(bars)
    pcall(function() barsSlot:SetHorizontalAlignment(H_LEFT) end)
    local marks = new("CanvasPanel")
    marks:SetVisibility(HIT_TEST_INVISIBLE)
    if chart.median then
        local medianColumn = math.min(#chart.bins, (chart.median - (chart.from or 0)) / chart.step)
        place(marks, rect(COLORS.good), math.floor(medianColumn * columnWidth), 0, 2, CHART_HEIGHT)
    end
    local marksSlot = chartBox:AddChildToOverlay(sized(marks, columnWidth * #columns, CHART_HEIGHT))
    pcall(function() marksSlot:SetHorizontalAlignment(H_LEFT) end)

    addRow(list, chartBox, 14, H_LEFT)
    addRow(list, sized(rect(COLORS.line), columnWidth * #columns, 1), 0, H_LEFT) -- axis
    addRow(list, labels, 4, H_LEFT)

    if not chosen then
        return
    end
    -- the kills of the clicked column, nearest first; a click opens the kill
    -- in the Raid List
    local title = chosen.open and string.format(t.killsFrom, chosen.from) or string.format(t.killsInRange, chosen.from, chosen.to)
    section(list, title .. "  ·  " .. chosen.count, 24)
    local refs = {}
    for _, ref in ipairs(chosen.kills or {}) do refs[#refs + 1] = ref end
    table.sort(refs, function(a, b) return a.distance < b.distance end)
    local rows = {}
    for _, ref in ipairs(refs) do
        local raid = (data.list or {})[ref.raid] or {}
        local kill = (raid.killList or {})[ref.kill] or {}
        rows[#rows + 1] = {
            raid.date or "?", mapName(raid.map, t.unknownMap), factionName(kill.faction or "?"), weaponName(kill.weapon),
            meters(kill.distance), killShotText(kill.bodyPart, kill.bone, kill.weapon), tip = t.tipDistanceKill,
            onClick = function() if openRaidKill then openRaidKill(ref.raid, ref.kill) end end,
        }
    end
    -- as tall as the tallest column's list, so the page keeps its height and
    -- its scroll position when another column is clicked
    rows.placeholders = math.max(0, most - #rows)
    rows.fullWidth = true -- as wide as the chart above
    tableOf(list, { { t.raidCol, 1.2 }, { t.mapCol, 0.9 }, { t.faction, 0.8 }, { t.weapon, 1.6 },
        { t.distanceShort, 0.7 }, { t.killShot, 1.2 } }, rows, t.noKills, "rangeKills", MAIN_WIDTH - 40)
end

------------------------------------------------------------------------------
-- Graphs: bars and markers out of tinted images, built like the
-- kill distances. Bars and markers only, no pie charts.
------------------------------------------------------------------------------

local GRAPH_HEIGHT = 140
local FORM_RAIDS = 30 -- raids shown on the form and loot charts, the newest (50, many widgets)
local formState = { metric = "accuracy" }
local lootState = { cumulative = false }

-- Title, line and a note on the right, like the kill distances
local function graphHead(list, title, note, top)
    local head = hbox()
    addColumn(head, text(title, 15, COLORS.text))
    local lineSlot = addColumn(head, sized(rect(COLORS.line), nil, 1), 12, 1)
    lineSlot:SetVerticalAlignment(V_CENTER)
    if note then addColumn(head, text(note, 12, COLORS.label), 12) end
    addRow(list, head, top or 24)
end

-- A row of small colour keys: { { color, word } }
local function legend(list, entries, top)
    local row = hbox()
    for index, entry in ipairs(entries) do
        local key = sized(rect(entry[1]), 10, 10)
        local slot = addColumn(row, key, index == 1 and 0 or 22)
        slot:SetVerticalAlignment(V_CENTER)
        local word = addColumn(row, text(entry[2], 12, COLORS.label), 6)
        word:SetVerticalAlignment(V_CENTER)
    end
    addRow(list, row, top or 8, H_LEFT)
end

-- Mean of the last `n` values up to each index (nil values skipped)
local function movingAverage(values, n, count)
    local out = {}
    for index = 1, count do
        local sum, used = 0, 0
        for k = math.max(1, index - n + 1), index do
            if type(values[k]) == "number" then sum, used = sum + values[k], used + 1 end
        end
        out[index] = used > 0 and sum / used or nil
    end
    return out
end

-- Top of the scale for values with a few outliers: the upper quarter's
-- limit plus 1.5 times the span of the middle half, from all values given. nil
-- if nothing lies far above it, with too few values, or if most of them are 0.
function statsUi.scaleTop(values, count)
    local sorted = {}
    for index = 1, count do if type(values[index]) == "number" then sorted[#sorted + 1] = values[index] end end
    if #sorted < 8 then return nil end
    table.sort(sorted)
    local function quantile(share)
        local at = 1 + (#sorted - 1) * share
        local low = math.floor(at)
        return sorted[low] + ((sorted[low + 1] or sorted[low]) - sorted[low]) * (at - low)
    end
    local top = quantile(0.75) + 1.5 * (quantile(0.75) - quantile(0.25))
    return top > 0 and sorted[#sorted] > top * 1.25 and top or nil
end

-- Vertical bars on an axis, one per entry:
-- o.bars = { { value, color, label, onClick, selected } }, o.marks = a value
-- or nil per bar, drawn as a short line (the moving average), o.markColor,
-- o.width, o.height, o.limit = end of the scale: higher bars are cut off there,
-- with a gap below their end
local function barChart(list, o)
    local bars = o.bars or {}
    if #bars == 0 then return end
    local width = o.width or (MAIN_WIDTH - 40)
    local height = o.height or GRAPH_HEIGHT
    local columnWidth = math.max(4, math.floor(width / #bars))
    local gap = columnWidth >= 12 and BAR_GAP or 1
    local most = 0
    for _, bar in ipairs(bars) do most = math.max(most, bar.value or 0) end
    for index = 1, #bars do
        local mark = (o.marks or {})[index]
        if mark then most = math.max(most, mark) end
    end
    if o.limit then most = math.min(most, o.limit) end
    if most <= 0 then most = 1 end
    local labelEvery = math.max(1, math.ceil(LABEL_ROOM / columnWidth))
    local function barHeight(value)
        if not value or value <= 0 then return TRACK_HEIGHT end
        return math.max(TRACK_HEIGHT, math.floor((height - 6) * math.min(value, most) / most + 0.5))
    end

    local row, labels = hbox(), hbox()
    for index, bar in ipairs(bars) do
        local filled = (bar.value or 0) > 0
        local bottom = new("Border")
        bottom:SetBrushColor(COLORS.clear)
        bottom:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        bottom:SetVerticalAlignment(V_BOTTOM)
        bottom:SetHorizontalAlignment(H_CENTER)
        local barWidth = math.max(1, columnWidth - gap)
        if o.limit and (bar.value or 0) > most then
            local broken = vbox()
            addRow(broken, sized(rect(bar.color), barWidth, 6), 0)
            addRow(broken, sized(rect(bar.color), barWidth, barHeight(bar.value) - 10), 4)
            bottom:SetContent(broken)
        else
            bottom:SetContent(sized(rect(filled and bar.color or COLORS.tile), barWidth, barHeight(bar.value)))
        end
        bottom:SetVisibility(SELF_HIT_TEST_INVISIBLE)
        if bar.onClick then
            local box = new("Overlay")
            box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
            local highlight = rect(COLORS.clear)
            for _, layer in ipairs({ highlight, bottom }) do
                local slot = box:AddChildToOverlay(layer)
                pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
            end
            local button = bareButton(sized(box, columnWidth, height), true)
            addColumn(row, sized(button, columnWidth, height), 0)
            clickable(button, bar.onClick, { highlight }, bar.selected, { tip = bar.tip })
        else
            addColumn(row, sized(bottom, columnWidth, height), 0)
        end
        local label = (bar.label and (index - 1) % labelEvery == 0) and bar.label or ""
        local labelBox = sized(text(label, 12, COLORS.muted), columnWidth, nil)
        pcall(function() labelBox:SetClipping(0) end) -- a label may reach into the next columns
        addColumn(labels, labelBox, 0)
    end

    local chartBox = new("Overlay")
    chartBox:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    local rowSlot = chartBox:AddChildToOverlay(row)
    pcall(function() rowSlot:SetHorizontalAlignment(H_LEFT) end)
    if o.marks then
        local marks = new("CanvasPanel")
        marks:SetVisibility(HIT_TEST_INVISIBLE)
        for index = 1, #bars do
            local mark = o.marks[index]
            if mark then
                place(marks, rect(o.markColor or COLORS.good), (index - 1) * columnWidth, height - barHeight(mark) - 1,
                    math.max(2, columnWidth), 2)
            end
        end
        local marksSlot = chartBox:AddChildToOverlay(sized(marks, columnWidth * #bars, height))
        pcall(function() marksSlot:SetHorizontalAlignment(H_LEFT) end)
    end
    addRow(list, chartBox, o.top or 14, H_LEFT)
    addRow(list, sized(rect(COLORS.line), columnWidth * #bars, 1), 0, H_LEFT) -- axis
    addRow(list, labels, 4, H_LEFT)
end

-- Short raid label under a bar: "12-18"
local function dayLabel(raid)
    local month, day = tostring(raid.date or ""):match("^%d+%-(%d+)%-(%d+)")
    return month and (month .. "-" .. day) or ""
end

-- Nr. 9: the combat timeline of one raid. Kills above the axis (clickable,
-- like a row of the kill list), hits dealt as short ticks above, hits taken
-- and medical items below, the death as a red line.
COLORS.markHover, COLORS.markSelected = rgb("D3D3B3", 0.28), rgb("D3D3B3", 0.5) -- behind a timeline mark
-- raid map, keys and safes in blue, terminals in gold
COLORS.key, COLORS.terminal = rgb("6FA8DC"), rgb("D4AF37")
-- 0:09:51, as in the kill list
function statsUi.clockText(at)
    at = math.floor((at or 0) + 0.5)
    return string.format("%d:%02d:%02d", math.floor(at / 3600), math.floor(at % 3600 / 60), at % 60)
end
-- the combat timeline of the Summary went: the map
-- page has the same timeline, and the kill list gets the room

-- Nr. 10: form over the raids, one metric at a time, with the average of
-- the last 10 raids as a line
local function formChart(list, view)
    local raids = view.list
    if #raids < 2 then return end
    if not ({ accuracy = true, kills = true, hitsPerKill = true, takenPerKill = true })[formState.metric] then formState.metric = "accuracy" end
    local metric = formState.metric
    -- what is counted per kill
    local perKill = ({ hitsPerKill = "hits", takenPerKill = "damageTaken" })[metric]
    local function valueOf(raid)
        if metric == "kills" then return raid.kills or 0 end
        if metric == "hitsPerKill" and raid.hitsUnknown then return nil end
        if perKill then return (raid.kills or 0) > 0 and (raid[perKill] or 0) / raid.kills or nil end
        return (raid.shots or 0) > 0 and raid.accuracy or nil
    end
    local values = {}
    for index, raid in ipairs(raids) do values[index] = valueOf(raid) end
    local average = movingAverage(values, 10, #raids)
    if perKill then
        -- all damage (hits) of the ten raids by all their kills; a raid with
        -- two kills would count as much as one with thirty otherwise
        for index = 1, #raids do
            local damage, kills = 0, 0
            for k = math.max(1, index - 9), index do
                if perKill ~= "hits" or not raids[k].hitsUnknown then
                    damage, kills = damage + (raids[k][perKill] or 0), kills + (raids[k].kills or 0)
                end
            end
            average[index] = kills > 0 and damage / kills or nil
        end
    end
    local function shown(value)
        if value == nil then return "–" end
        if metric == "accuracy" then return string.format("%.0f%%", value) end
        if metric == "takenPerKill" then return string.format("%.1f%%", value) end
        if metric == "hitsPerKill" then return string.format("%.2f", value) end
        if metric == "kills" then return string.format("%.1f", value) end
        return number(math.floor(value + 0.5))
    end
    graphHead(list, t.form, string.format(t.formAverage, shown(average[#raids])))
    local toggles = hbox()
    for index, entry in ipairs({ { "accuracy", t.formAccuracy }, { "kills", t.formKills }, { "hitsPerKill", t.formHitsPerKill },
        { "takenPerKill", t.formTakenPerKill } }) do
        toggleButton(toggles, entry[2], metric == entry[1], index == 1, function()
            formState.metric = entry[1]
            render(true)
        end)
    end
    addRow(list, toggles, 12, H_LEFT)
    local first = math.max(1, #raids - FORM_RAIDS + 1)
    local bars, marks = {}, {}
    for index = first, #raids do
        local raid = raids[index]
        local original = view.origin(index)
        local value = values[index]
        bars[#bars + 1] = { value = value, color = COLORS.accent, label = dayLabel(raid),
            tip = string.format(t.tipBar, raid.date or "?", mapName(raid.map, t.unknownMap),
                value == nil and "–" or (metric == "kills" and number(value) or shown(value))),
            onClick = function() if openRaidKill then openRaidKill(original, nil) end end }
        marks[#marks + 1] = average[index]
    end
    -- two raids with few kills made all others flat
    local limit = metric == "takenPerKill" and statsUi.scaleTop(values, #raids) or nil
    barChart(list, { bars = bars, marks = marks, markColor = COLORS.good, limit = limit })
    legend(list, { { COLORS.accent, t["form" .. metric:sub(1, 1):upper() .. metric:sub(2)] },
        { COLORS.good, t.formLine } })
    if limit then addRow(list, text(string.format(t.formCut, shown(limit)), 12, COLORS.muted), 8, H_LEFT) end
    if #raids < 8 then addRow(list, text(t.formFew, 12, COLORS.muted), 8, H_LEFT) end
end

-- Nr. 11: loot value per raid, green for an extraction, red for KIA;
-- or added up
local function lootChart(list, view)
    local raids = view.list
    if #raids == 0 then return end
    local total = 0
    for _, raid in ipairs(raids) do total = total + (raid.loot or 0) end
    graphHead(list, t.lootPerRaid, string.format(t.lootTotal, number(total)))
    local toggles = hbox()
    toggleButton(toggles, t.perRaidToggle, not lootState.cumulative, true, function()
        lootState.cumulative = false
        render(true)
    end)
    toggleButton(toggles, t.cumulative, lootState.cumulative, false, function()
        lootState.cumulative = true
        render(true)
    end)
    addRow(list, toggles, 12, H_LEFT)
    local first = math.max(1, #raids - FORM_RAIDS + 1)
    local running = 0
    for index = 1, first - 1 do running = running + (raids[index].loot or 0) end
    local bars = {}
    for index = first, #raids do
        local raid = raids[index]
        running = running + (raid.loot or 0)
        local original = view.origin(index)
        bars[#bars + 1] = { value = lootState.cumulative and running or (raid.loot or 0),
            tip = string.format(t.tipBar, raid.date or "?", mapName(raid.map, t.unknownMap),
                "$ " .. number(raid.loot or 0) .. (lootState.cumulative and ("  ·  " .. string.format(t.lootTotal, number(running))) or "")),
            color = outcomeCell(raid)[2], label = dayLabel(raid),
            onClick = function() if openRaidKill then openRaidKill(original, nil) end end }
    end
    barChart(list, { bars = bars })
    legend(list, { { COLORS.good, t.extracted }, { COLORS.danger, t.kia } })
end

-- Nr. 13: kills by faction as one stacked bar, most kills first
local FACTION_COLORS = { rgb("D3D3B3"), rgb("8FA6A0"), rgb("B59A72"), rgb("8C9C6E"), rgb("9A8FA8"), rgb("7D7A6E") }
local function factionBar(list, factions)
    local entries, sum = {}, 0
    for name, kills in pairs(factions or {}) do
        if type(kills) == "number" and kills > 0 then
            entries[#entries + 1] = { name = name, kills = kills }
            sum = sum + kills
        end
    end
    if sum == 0 then return end
    table.sort(entries, function(a, b)
        if a.kills ~= b.kills then return a.kills > b.kills end
        return a.name < b.name
    end)
    local width = MAIN_WIDTH - 40
    local bar = hbox()
    local keys = {}
    local used = 0
    for index, entry in ipairs(entries) do
        local color = FACTION_COLORS[math.min(index, #FACTION_COLORS)]
        local part = index == #entries and (width - used) or math.max(2, math.floor(width * entry.kills / sum + 0.5))
        used = used + part
        local share = math.floor(entry.kills / sum * 100 + 0.5)
        local cell = new("Overlay")
        cell:SetVisibility(HIT_TEST_INVISIBLE)
        local fill = cell:AddChildToOverlay(rect(color))
        pcall(function() fill:SetHorizontalAlignment(H_FILL); fill:SetVerticalAlignment(V_FILL) end)
        if part >= 70 then
            local word = cell:AddChildToOverlay(text(share .. "%", 12, COLORS.tile))
            pcall(function() word:SetHorizontalAlignment(H_CENTER); word:SetVerticalAlignment(V_CENTER) end)
        end
        addColumn(bar, sized(cell, math.max(1, part - (index < #entries and 2 or 0)), 26), index == 1 and 0 or 2)
        keys[#keys + 1] = { color, factionName(entry.name) .. "  " .. entry.kills .. "  ·  " .. share .. "%" }
    end
    addRow(list, bar, 12, H_LEFT)
    legend(list, keys, 8)
end

-- Nr. 14: when which personal best fell. One line per record (0.25.0, the
-- table of 0.22.0 grew too long): the best now, a bar per improvement (the
-- newest on the right, a click opens its raid) and when it fell last.
local RECORD_KEYS = { "longestKill", "mostKills", "fewestHits", "bestAccuracy" }
local RECORD_BARS, RECORD_BAR, RECORD_GAP, RECORD_HEIGHT = 30, 14, 4, 40
local function recordsTable(list, data, view)
    local events = type(data.recordHistory) == "function" and data.recordHistory(view.list) or data.recordHistory
    if type(events) ~= "table" then return end
    section(list, t.recordHistory)
    local function shown(key, value)
        if value == nil then return "–" end
        if key == "longestKill" then return meters(value) end
        if key == "bestAccuracy" then return value .. "%" end
        if key == "fewestHits" then return string.format("%.2f", value) end
        return number(value)
    end
    local byKey = {}
    for _, event in ipairs(events) do
        byKey[event.key] = byKey[event.key] or {}
        table.insert(byKey[event.key], event)
    end
    local rows = 0
    for _, key in ipairs(RECORD_KEYS) do
        local steps = byKey[key]
        if steps and #steps > 0 then
            rows = rows + 1
            table.sort(steps, function(a, b) return a.raid < b.raid end)
            local latest = steps[#steps]
            local row = hbox()
            local name = addColumn(row, sized(text((t.recordNames or {})[key] or key, 15), 220, nil), 0)
            name:SetVerticalAlignment(V_CENTER)
            local value = addColumn(row, sized(text(shown(key, latest.value), 24, COLORS.accent), 170, nil), 0)
            value:SetVerticalAlignment(V_CENTER)
            -- bars from the value before the first improvement, so small steps show
            -- (fewest hits per kill: lower is better, the bars still grow)
            local base = steps[1].before or (key == "fewestHits" and steps[1].value * 1.1 or 0)
            local span = latest.value - base
            if math.abs(span) < 1e-6 then span = 1e-6 end
            local bars = hbox()
            local first = math.max(1, #steps - RECORD_BARS + 1)
            for index = first, #steps do
                local event = steps[index]
                local height = 8 + math.floor((RECORD_HEIGHT - 8) * (event.value - base) / span + 0.5)
                local color = index == #steps and COLORS.accent or COLORS.label
                local mark = rect(color)
                local box = new("Overlay")
                box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
                local slot = box:AddChildToOverlay(sized(mark, RECORD_BAR, height))
                pcall(function() slot:SetHorizontalAlignment(H_CENTER); slot:SetVerticalAlignment(V_BOTTOM) end)
                local button = bareButton(sized(box, RECORD_BAR, RECORD_HEIGHT), true)
                addColumn(bars, button, index == first and 0 or RECORD_GAP)
                local original = view.origin(event.raid)
                local stepRaid = view.list[event.raid] or {}
                clickable(button, function() if openRaidKill and original then openRaidKill(original, nil) end end,
                    { mark }, false, { colors = { selected = COLORS.text, hover = COLORS.text, idle = color },
                    tip = string.format(t.tipRecord, (t.recordNames or {})[key] or key, shown(key, event.value),
                        stepRaid.date or "?", mapName(stepRaid.map, t.unknownMap), shown(key, event.before)) })
            end
            -- as wide as its bars; room for every possible bar pushed the
            -- note past the right edge (the map name was cut off)
            addColumn(row, bars, 0)
            local raid = view.list[latest.raid] or {}
            local note = addColumn(row, text(string.format(t.recordSteps, #steps) .. "  ·  " ..
                string.format(t.recordLast, raid.date or "?", mapName(raid.map, t.unknownMap)), 12, COLORS.label), 16, 1)
            note:SetVerticalAlignment(V_CENTER)
            pcall(function() note:SetHorizontalAlignment(3) end) -- right
            addRow(list, framed(row, COLORS.tile, 12), rows == 1 and 12 or 4)
        end
    end
    if rows == 0 then
        addRow(list, text(t.noRecords, 15, COLORS.muted), 10, H_LEFT)
    else
    end
end

-- All missions and operations of the raids shown, one row per
-- mission with how often and when it was last done; a click opens that raid
local function missionsTable(list, view)
    section(list, t.allMissions)
    local byName, order = {}, {}
    for index, raid in ipairs(view.list) do
        for _, mission in ipairs(raid.missions or {}) do
            local key = tostring(mission.kind) .. "|" .. tostring(mission.title)
            local entry = byName[key]
            if not entry then
                entry = { mission = mission, count = 0 }
                byName[key] = entry
                order[#order + 1] = entry
            end
            entry.count, entry.last, entry.raid = entry.count + 1, raid, index
            entry.when = raid.id or index
        end
    end
    -- missions completed in the hideout without a
    -- raid, with the hideout as their map; left out when maps are filtered
    if not view.filtered then
        for _, done in ipairs(view.hideoutDone or {}) do
            local mission = type(done) == "table" and done.mission
            if type(mission) == "table" then
                local key = tostring(mission.kind) .. "|" .. tostring(mission.title)
                local entry = byName[key]
                if not entry then
                    entry = { mission = mission, count = 0 }
                    byName[key] = entry
                    order[#order + 1] = entry
                end
                entry.count = entry.count + 1
                if not entry.when or (done.at or 0) >= entry.when then
                    entry.last, entry.raid, entry.when = { date = done.date, hideout = true }, nil, done.at or 0
                end
            end
        end
    end
    table.sort(order, function(a, b)
        if a.when ~= b.when then return (a.when or 0) > (b.when or 0) end
        return tostring(a.mission.title) < tostring(b.mission.title)
    end)
    local all = {}
    for _, entry in ipairs(order) do
        local mission = entry.mission
        local kind = mission.kind == "operation" and t.operation or t.task
        local original = entry.raid and view.origin(entry.raid)
        local inHideout = entry.last.hideout
        local row = {
            mission.title or "?", kind .. (mission.faction and ("  ·  " .. statsUi.sideName(mission.faction)) or ""), entry.count,
            entry.last.date or "?", inHideout and t.hideoutMap or mapName(entry.last.map, t.unknownMap),
            tip = string.format(inHideout and t.tipHideoutMission or t.tipMission, entry.count, entry.last.date or "?"),
            onClick = function() if openRaidKill and original then openRaidKill(original, nil) end end,
        }
        -- found by what the row shows, plus the mission type
        row.searchText = statsUi.search.lower({ row[1], row[2], row[4], row[5],
            tostring(mission.type or ""), tostring(entry.last.map or "") })
        all[#all + 1] = row
    end
    local columns = { { t.missionCol, 2.4 }, { t.typeCol, 1.2 }, { t.doneCol, 0.6 }, { t.lastCol, 1.0 }, { t.mapCol, 0.9 } }
    local S, state = statsUi.search, statsUi.search.missions
    -- the rows matching the filters; built again alone when they change
    function state.fillRows(box)
        local rows, active = S.keep(state, all)
        -- the hidden rows keep their room, the page no longer jumps up
        if active then
            local kept = {}
            for _, row in ipairs(rows) do kept[row] = true end
            rows.trailing = {}
            for _, row in ipairs(all) do
                if not kept[row] then
                    local copy = {}
                    for key, value in pairs(row) do copy[key] = value end
                    copy.placeholder, copy.onClick, copy.selected = true, function() end, nil -- hidden, takes nothing
                    rows.trailing[#rows.trailing + 1] = copy
                end
            end
        end
        rows.fullWidth = true -- as wide as the records above
        tableOf(box, columns, rows, (active and #all > 0) and t.searchNoneMissions or t.noMissions, "missions", MAIN_WIDTH - 40)
        return #rows, #all
    end
    local box = vbox()
    -- search field and filter buttons between the caption and the table
    if #all > 0 then
        local searchRow = hbox()
        -- on the table's left edge (16 too far right)
        if S.field(state, searchRow, LIST_WIDTH - 1, 0) then addRow(list, searchRow, 8) end
    end
    addRow(list, box, 0)
    state.rows = box
    S.fill(state, nil)
end

-- Nr. 12: use and accuracy of each weapon as a pair of bars; a click marks
-- the weapon in the table below
local function weaponBars(list, weapons)
    local shown = {}
    for _, weapon in ipairs(weapons or {}) do if (weapon.shots or 0) > 0 then shown[#shown + 1] = weapon end end
    if #shown == 0 then return end
    table.sort(shown, function(a, b) return a.shots > b.shots end)
    local most = shown[1].shots
    section(list, t.weaponUsage)
    local nameWidth, usageWidth, accuracyWidth = 280, 440, 260 -- with captions 1248 of 1260
    for index = 1, math.min(10, #shown) do
        local weapon = shown[index]
        local row = hbox()
        addColumn(row, sized(clipped(text(weaponName(weapon.weapon), 15), nameWidth - 16), nameWidth, nil), 0)
        local function track(width, share, color, caption)
            local box = new("Overlay")
            box:SetVisibility(HIT_TEST_INVISIBLE)
            local back = box:AddChildToOverlay(sized(rect(COLORS.tile), width, 14))
            pcall(function() back:SetHorizontalAlignment(H_LEFT); back:SetVerticalAlignment(V_CENTER) end)
            local fill = box:AddChildToOverlay(sized(rect(color), math.max(2, math.floor(width * share + 0.5)), 14))
            pcall(function() fill:SetHorizontalAlignment(H_LEFT); fill:SetVerticalAlignment(V_CENTER) end)
            local slot = addColumn(row, box, 0)
            slot:SetVerticalAlignment(V_CENTER)
            local word = addColumn(row, sized(text(caption, 12, COLORS.label), 110, nil), 10)
            word:SetVerticalAlignment(V_CENTER)
        end
        track(usageWidth, weapon.shots / most, COLORS.accent, number(weapon.shots) .. " " .. t.shotsWord)
        track(accuracyWidth, (weapon.accuracy or 0) / 100, COLORS.good, percent(weapon.accuracy))
        local selected = weaponsState.weapon ~= nil and weaponName(weaponsState.weapon) == weaponName(weapon.weapon)
        local box = new("Overlay")
        box:SetVisibility(SELF_HIT_TEST_INVISIBLE)
        local highlight = rect(COLORS.clear)
        for _, layer in ipairs({ rect(COLORS.tile), highlight }) do
            local slot = box:AddChildToOverlay(layer)
            pcall(function() slot:SetHorizontalAlignment(H_FILL); slot:SetVerticalAlignment(V_FILL) end)
        end
        local slot = box:AddChildToOverlay(row)
        -- without the button's own padding, as wide as the tables below
        pcall(function() slot:SetPadding({ Left = 26, Top = 8, Right = 26, Bottom = 8 }) end)
        local button = bareButton(box, true)
        addRow(list, button, index == 1 and 12 or 4)
        clickable(button, function()
            weaponsState.weapon = (not selected) and weapon.weapon or nil
            render(true)
        end, { highlight }, selected, { tip = string.format(t.tipWeaponBar, weaponName(weapon.weapon),
            number(weapon.shots or 0), percent(weapon.accuracy)) })
    end
end

local function overallPage(list, data)
    local view = overallView(data)
    local total = view.total
    -- no page caption, the active sub-tab names the page (two lines under each other)
    -- the maps: each can be left out of the whole page
    local maps = mapsOf(data.list)
    if #maps > 1 then
        local toggles = hbox()
        for index, map in ipairs(maps) do mapToggle(toggles, map, index == 1) end
        addRow(list, toggles, 12, H_LEFT)
        if view.filtered then
            addRow(list, text(string.format(t.mapFilterNote, #view.list, #(data.list or {})), 12, COLORS.muted), 8, H_LEFT)
        end
    end
    tiles(list, {
        { t.raids, number(total.raids) },
        { t.survival, total.survival and (number(total.extracted) .. " / " .. total.finished .. "  ·  " .. total.survival .. "%") or "–" },
        { t.kills, number(total.kills) },
        -- was KIA (deaths): the game calls kills "Confirmed KIA", and the deaths
        -- are already in EXTRACTED (6 / 7)
        { t.perRaid, total.raids > 0 and string.format("%.1f", total.kills / total.raids) or "–" },
        { t.accuracy, percent(total.accuracy), nil, accuracyNote(total.shotHits, total.shots) },
        { t.headshots, number(total.headshots), nil, headshotNote(total.headshots, total.hits) },
        { t.hitsPerKill, (total.ratedKills or total.kills) > 0 and string.format("%.2f", total.hits / (total.ratedKills or total.kills)) or "–", tip = t.tipHitsPerKill },
        { t.damageTaken, number(total.damageTaken) .. "%", nil,
            total.armor and (total.armor.hits or 0) > 0 and string.format(t.armorCaught, total.armor.hits) or nil, tip = t.tipHealth },
        { t.takenPerKill, total.kills > 0 and string.format("%.1f%%", total.damageTaken / total.kills) or "–", tip = t.tipHealth },
        { t.healed, number(total.healed) .. "%", nil, medicalNote(total) },
        { t.injuries, injuriesValue(total), nil, t.injuriesNote },
        { t.distance, km(total.distance) },
        { t.timeInRaid, duration(total.raidTime) },
        { t.combatTime, duration(total.combatTime) },
        { t.loot, "$ " .. number(total.loot) },
        { t.tasks, number(total.tasks) },
        { t.operations, total.operationsKnown and number(total.operations) or "–" },
        statsUi.bossTile(total.bosses),
    }, 4)
    section(list, t.killsByFaction)
    factionBar(list, total.factions)
    local factions = factionTiles(total.factions)
    if #factions > 0 then tiles(list, factions, 4) else addRow(list, text("–", 18), 10, H_LEFT) end
    section(list, t.killShots)
    local zones = total.killZones
    tiles(list, { { t.head, number(zones.head or 0) }, { t.body, number(zones.body or 0) },
        { t.limbs, number(zones.limbs or 0) } }, 4)
    -- no kills yet: no chart (an `and … or` would give the function itself)
    local chart = data.killDistances
    if type(chart) == "function" then chart = chart(distanceState.hidden) end
    if chart and distanceState.range and type(data.killDistances) == "function" then
        -- zoomed on a range: the counts of all ranges come from the whole chart above
        local zoomed
        for _, r in ipairs(distanceState.ranges) do
            if r.key == distanceState.range then zoomed = data.killDistances(distanceState.hidden, r) end
        end
        if zoomed then chart.zoomed = zoomed else distanceState.range = nil end
    end
    if chart then distanceChart(list, chart.zoomed or chart, data, chart) end
    formChart(list, view)
    lootChart(list, view)
    recordsTable(list, data, view)
    missionsTable(list, view)
end

local missionRows -- defined with the list items below

-- The kill list of a raid; the rows can be clicked: the body map then
-- shows that kill's hits. The rows scroll in `rowsList` under a fixed head.
-- A kill (or your death) with hits in `part`, or its kill shot there
local function zoneMatch(entry, part)
    return ((entry.zones or {})[part] or 0) > 0 or entry.bodyPart == part
end

local deathRow -- below the kill list

local function killTable(list, raid, width, selection, rowsList)
    local rows = {}
    -- a clicked body zone hides the rows without hits there;
    -- the # column keeps the kill's number in the raid
    local zone = selection.zone
    for index, kill in ipairs(raid.killList or {}) do
        if not zone or (zone.side == "dealt" and zoneMatch(kill, zone.part)) then
        rows[#rows + 1] = {
            index, factionName(kill.faction) .. (kill.role and ("  ·  " .. kill.role) or ""), weaponName(kill.weapon), meters(kill.distance),
            killShotText(kill.bodyPart, kill.bone, kill.weapon), tostring(kill.hits or "–"), duration(kill.time),
            selected = selection.kill == index,
            marked = selection.zone and selection.zone.side == "dealt" and zoneMatch(kill, selection.zone.part),
            onClick = function() selection.onKill(index) end, tip = t.tipKill,
            -- the weapon opens Weapon Stats of this raid with it marked
            links = selection.onWeapon and kill.weapon and kill.weapon ~= "?"
                and { [3] = function() selection.onWeapon(kill.weapon) end } or nil,
            linkTips = { [3] = string.format(t.tipWeaponLink, weaponName(kill.weapon)) },
        }
        end
    end
    if raid.death and (not zone or (zone.side == "taken" and zoneMatch(raid.death, zone.part))) then
        rows.deathRow = deathRow(raid, selection)
    end
    -- see-through rows on the grid panel; edge to edge
    rows.onGrid, rows.fullWidth = selection.onGrid, selection.onGrid
    tableOf(list, {
        { "#", 0.35 }, { t.faction, 1.4 }, { t.weapon, 1.6 }, { t.distanceShort, 0.8 },
        { t.killShot, 1.5 }, { t.hitCount, 0.6 }, { t.time, 0.9 },
    }, rows, zone and t.noZoneHits or t.noKills, "kills", width, rowsList)
end

-- The hits you took, with the shooter: instead of the kills after
-- a click on a zone of HITS TAKEN or on a red line of the timeline. Raids
-- before 0.25.0 were evaluated again (history revision 8); only a raid
-- without its file keeps the plain times.
local function takenTable(list, raid, width, selection, rowsList)
    local line = raid.timeline or {}
    local infos, times = line.takenInfo or {}, line.taken or {}
    local zone = selection.zone
    local rows = {}
    for index, info in ipairs(infos) do
        if not zone or info.part == zone.part then
            local damage = tonumber(info.damage)
            rows[#rows + 1] = {
                index,
                statsUi.ownText(info)
                    or (factionName(info.faction or "?") .. (info.role and ("  ·  " .. info.role) or "")),
                statsUi.noKiller(info) and "–" or weaponName(info.weapon), meters(not statsUi.noKiller(info) and info.distance or nil),
                (t.parts or {})[info.part] or info.part or "?",
                damage and string.format(damage < 10 and "%.1f%%" or "%.0f%%", damage) or "–", duration(times[index]),
                selected = selection.taken == index,
                onClick = function() selection.onTaken(index) end, tip = t.tipTaken,
            }
        end
    end
    if raid.death and (not zone or zoneMatch(raid.death, zone.part)) then rows.deathRow = deathRow(raid, selection) end
    local empty = (#infos == 0 and #times > 0) and t.noTakenDetails or t.noZoneHits
    rows.onGrid, rows.fullWidth = selection.onGrid, selection.onGrid
    tableOf(list, {
        { "#", 0.35 }, { t.faction, 1.4 }, { t.weapon, 1.6 }, { t.distanceShort, 0.8 },
        { t.zone, 1.5 }, { t.damageShort, 0.6 }, { t.time, 0.9 },
    }, rows, empty, "taken", width, rowsList)
end

-- Your death as the first row of a list, in red; a click shows the killer's hits
deathRow = function(raid, selection)
        local d = raid.death
        return { { "†", COLORS.danger },
            { statsUi.noKiller(d) and "–" or d.selfInflicted and t.selfInflicted or (factionName(d.faction) .. (d.role and ("  ·  " .. d.role) or "")), COLORS.danger },
            { statsUi.noKiller(d) and "–" or weaponName(d.weapon), COLORS.danger }, { meters(d.distance), COLORS.danger },
            { deathText(d), COLORS.danger }, "", "",
            -- the player's death: the killer's hits on the left body map
            selected = selection.kill == "death",
            marked = selection.zone and selection.zone.side == "taken" and zoneMatch(d, selection.zone.part),
            onClick = function() selection.onKill("death") end, tip = t.tipDeath,
        }
end

-- Detail of the selected raid on the Raid List. Values, missions and the
-- kill shot on the player stay in place; below them the body maps and the
-- kill list take the rest of the height, the kill rows scroll on their own.
-- selection = { kill = index or nil, onKill = fn, width = detail width, key = raid index }
local function raidDetail(detail, raid, selection)
    if not raid then
        addRow(detail, text(t.noData, 15, COLORS.muted), 10, H_LEFT)
        return
    end
    -- values, missions and kills on the left, the two soldiers on the right
    local outer = hbox()
    local list = vbox()
    local mainWidth = selection.width - MAPS_COLUMN - 24
    local outcome = outcomeCell(raid)
    -- date, map, time in raid and outcome in the headline; the tiles: combat
    -- first, then damage, injuries, time and results
    -- only the outcome word in its colour, like the game
    do
        local headline = hbox()
        addColumn(headline, text(raid.date .. "     " .. mapName(raid.map, t.unknownMap) .. "     " .. duration(raid.raidTime),
            18, COLORS.text), 0)
        addColumn(headline, text(outcome[1], 18, outcome[2]), 24)
        -- hideout resources at the right end
        if raid.resources and statsUi.resources then
            addColumn(headline, vbox(), 0, 1)
            addColumn(headline, text(t.resources, 12, COLORS.label), 0):SetVerticalAlignment(V_CENTER)
            for index, entry in ipairs(raid.resources) do
                local pair = hbox()
                addColumn(pair, statsUi.resources.icon(new, rgb, entry.kind, 24), 0)
                addColumn(pair, text("+" .. number(entry.n), 18, COLORS.text), 8):SetVerticalAlignment(V_CENTER)
                pair:SetVisibility(VISIBLE)
                statsUi.giveTip(pair, statsUi.resources.name(entry.kind))
                addColumn(headline, pair, index == 1 and 16 or 24)
            end
            addRow(list, headline, 0)
        else
            addRow(list, headline, 0, H_LEFT)
        end
    end
    local factions, factionsNote = factionValue(raid.factions)
    -- a boss killed in this raid is named under the factions
    if raid.bosses and next(raid.bosses) then
        local names = {}
        for name, kills in pairs(raid.bosses) do names[#names + 1] = name:upper() .. (kills > 1 and (" x" .. kills) or "") end
        table.sort(names)
        local boss = table.concat(names, ", ")
        if boss ~= "BOSS" then boss = string.format(t.bossNote, boss) end -- no name known
        factionsNote = factionsNote and (boss .. " · " .. factionsNote) or boss
    end
    -- arrows against your average of the other raids
    local average = selection.averages
    local function trend(key, higherIsBetter, slack, shown)
        if not average or type(selection.trend) ~= "function" then return nil end
        local value = raid[key]
        if key == "accuracy" and (raid.shots or 0) == 0 then return nil end
        local result = selection.trend(value, average[key], higherIsBetter, slack)
        if result then result.average = shown(average[key]) end
        return result
    end
    local function whole(value) return number(value) end
    local takenNote, takenTip = statsUi.takenFrom(raid)
    tiles(list, {
        { t.kills, number(raid.kills), nil, (raid.kills or 0) > 0 and not raid.hitsUnknown and string.format(t.hitsPerKillNote, (raid.hits or 0) / raid.kills) or nil, trend("kills", true, 1, function(v) return string.format("%.1f", v) end) },
        { t.killShots, killShotsValue(raid.killZones), nil, t.killShotsNote },
        { t.killsByFaction, factions, nil, factionsNote },
        { t.accuracy, percent(raid.accuracy), nil, raid.hitsUnknown and t.hitsUnknown or accuracyNote(raid.hits, raid.shots),
            trend("accuracy", true, 2, function(v) return string.format("%.0f%%", v) end) },
        { t.headshots, raid.hitsUnknown and "–" or number(raid.headshots), nil, headshotNote(raid.headshots, raid.hits), not raid.hitsUnknown and trend("headshots", true, 1, whole) },
        { t.longest, meters(raid.longestKill), nil, nil, trend("longestKill", true, 10, meters) },
        { t.loot, "$ " .. number(raid.loot), nil, nil, trend("loot", true, 100, function(v) return "$ " .. number(v) end) },
        { t.damageTaken, number(raid.damageTaken) .. "%", nil, takenNote, tip = takenTip },
        { t.healed, number(raid.healed) .. "%", nil, medicalNote(raid) },
        { t.injuries, injuriesValue(raid), nil, t.injuriesNote },
        { t.firstContact, duration(raid.firstContact) },
        { t.combatTime, duration(raid.combatTime) },
        { t.distance, km(raid.distance) },
        { t.missionsTile, { raid.tasks and number(raid.tasks) or "–", raid.operations and number(raid.operations) or "–" },
            nil, t.tasksOps },
    }, 7)
    -- Missions and operations completed (or failed) in this raid, as MISSIONS list items
    -- more than two missions in a scroll box two items high, so the
    -- kill list below keeps its room (with four missions it had almost none)
    local doneCount, failedCount = #(raid.missions or {}), #(raid.missionsFailed or {})
    local missionList = list
    if doneCount + failedCount > 2 then missionList = vbox() end
    if doneCount > 0 then
        section(missionList, t.completedMissions, missionList == list and 24 or 0)
        missionRows(missionList, raid.missions, t.missionDone, COLORS.good)
    end
    if failedCount > 0 then
        section(missionList, t.failedMissions, 24)
        missionRows(missionList, raid.missionsFailed, t.missionFailed, COLORS.danger)
    end
    if missionList ~= list then
        local box = makeScroll(missionList, false)
        innerScrolls["missions:" .. tostring(selection.key)] = box
        addRow(list, sized(box, nil, 210), 24) -- caption + two items of about 81
    end
    if raid.death then
        local d = raid.death
        local noKiller = statsUi.noKiller(d)
        section(list, t.killedBy, 24)
        tiles(list, {
            { t.cause, deathText(d), COLORS.danger },
            { t.faction, noKiller and "–" or (d.selfInflicted and t.selfInflicted or factionName(d.faction or "?")), COLORS.danger },
            { t.weapon, noKiller and "–" or weaponName(d.weapon), COLORS.danger },
            { t.distanceShort, noKiller and "–" or meters(d.distance), COLORS.danger },
        }, 4)
    end

    -- The kills down to the bottom of the page; the soldiers in their own column
    local maps = vbox()
    local kill = type(selection.kill) == "number" and (raid.killList or {})[selection.kill]
    local dealt, fatalDealt, dealtTitle = raid.hitsDealt or {}, nil, nil
    if kill then
        dealt, fatalDealt = kill.zones or {}, kill.bodyPart
        dealtTitle = string.format(t.killHits, selection.kill)
    end
    local taken, takenTitle = raid.hitsTaken or {}, nil
    if selection.kill == "death" and raid.death then
        taken, takenTitle = raid.death.zones or {}, t.killerHits
    end
    local takenInfo = selection.taken and ((raid.timeline or {}).takenInfo or {})[selection.taken]
    if takenInfo and takenInfo.part then
        taken, takenTitle = { [takenInfo.part] = 1 }, string.format(t.takenHit, selection.taken)
    end
    section(maps, t.raidHits, 0)
    -- a click on a zone marks the kills with hits there (dealt) or your
    -- death, if your killer hit you there (taken)
    local zone = selection.zone
    local function click(side)
        return { selected = zone and zone.side == side and zone.part or nil,
            hint = side == "taken" and t.tipZoneTaken or t.tipZoneDealt,
            onZone = function(part) selection.onZone(side, part) end }
    end
    bodyMaps(maps, taken, dealt, 16, raid.death and raid.death.bodyPart or nil, fatalDealt, dealtTitle, takenTitle, 0.9, true,
        { taken = click("taken"), dealt = click("dealt") })

    local kills = vbox()
    local title = t.killList
    -- hits taken instead of the kills: a zone of HITS TAKEN or a red line clicked
    local showTaken = (zone and zone.side == "taken") or selection.taken ~= nil
    if showTaken then
        local count = 0
        for _, info in ipairs((raid.timeline or {}).takenInfo or {}) do
            if not zone or info.part == zone.part then count = count + 1 end
        end
        title = zone and string.format(t.takenInZone, (t.parts[zone.part] or zone.part):upper(), count)
            or string.format(t.takenList, count)
    elseif zone then
        local count = 0
        if zone.side == "dealt" then
            for _, k in ipairs(raid.killList or {}) do
                if zoneMatch(k, zone.part) then count = count + 1 end
            end
        elseif raid.death and zoneMatch(raid.death, zone.part) then
            count = 1
        end
        title = string.format(t.killsInZone, (t.parts[zone.part] or zone.part):upper(), count)
    end
    section(kills, title, 0)
    local killRows = vbox()
    selectedRowButton = nil
    -- the grid panel of MARKETPLACE's big lists
    -- behind the kill rows, the column heads outside it
    local grid = gameWidget("gridBackground")
    selection.onGrid = grid ~= nil
    if showTaken then
        takenTable(kills, raid, mainWidth - SCROLL_ROOM, selection, killRows)
    else
        -- no search over the kills any more (the user found it unneeded)
        killTable(kills, raid, mainWidth - (grid and 12 or SCROLL_ROOM), selection, killRows)
    end
    local killScroll = makeScroll(killRows, false, grid ~= nil)
    -- after a jump from the kill distances: the chosen kill in the middle of
    -- the list (Slate places it, two frames after the layout and once more)
    if selection.scrollToKill and selectedRowButton then
        scrollRequest = { box = killScroll, widget = selectedRowButton, frames = { 2, 4 }, frame = 0 }
    end
    innerScrolls["kills:" .. tostring(selection.key)] = killScroll -- another raid starts at the top
    local scrollSlot = addRow(kills, statsUi.onGrid(grid, killScroll), 0)
    scrollSlot:SetSize({ SizeRule = 1, Value = 1 })
    -- the click hints went, the hover texts explain the clicks;
    -- only the one telling how to clear a body zone filter stays
    if zone and not showTaken then
        addRow(kills, text(t.zoneHint, 12, COLORS.muted), 8, H_LEFT)
    end
    local killsSlot = addRow(list, kills, 24)
    killsSlot:SetSize({ SizeRule = 1, Value = 1 })
    killsSlot:SetVerticalAlignment(V_FILL)
    -- one right edge. Tiles, missions and timeline end
    -- where the kill rows end; the kills' scroll bar sits in the room beside it
    pcall(function() killsSlot:SetPadding({ Left = 0, Top = 24, Right = -SCROLL_ROOM, Bottom = 0 }) end)

    local listSlot = addColumn(outer, list, 0, 1)
    listSlot:SetVerticalAlignment(V_FILL)
    pcall(function() listSlot:SetPadding({ Left = 0, Top = 0, Right = SCROLL_ROOM, Bottom = 0 }) end)
    addColumn(outer, sized(maps, MAPS_COLUMN, nil), 24)
    local outerSlot = addRow(detail, outer, 0)
    outerSlot:SetSize({ SizeRule = 1, Value = 1 })
    outerSlot:SetVerticalAlignment(V_FILL)
end

-- selected: index in data.list; kill: index in its kill list, or "death".
-- Kept while in the hideout (forget() at every map change resets it), so
-- the newest raid is selected only on the first visit.
local historyState = { page = 1, selected = nil, kill = nil, map = nil, outcome = nil }

-- One raid of the history list, laid out like a MISSIONS row: date as
-- title, map and time in raid below, the result in its own box at the end
-- Texts put into the game's list items; applied again for a few frames,
-- because the item's own construct fills them from (missing) mission data
local itemTexts = {} -- { item, texts = { field = text }, frames }

local function applyItemTexts(entry)
    for field, value in pairs(entry.texts) do
        pcall(function() entry.item[field]:SetText(FText(value)) end)
    end
    -- no "new" marker (green dot): a raid is never unread
    pcall(function() entry.item.NotTracked:SetVisibility(COLLAPSED) end)
    -- the row's own game button shows the selection
    if entry.selectedSet ~= entry.selected then
        entry.selectedSet = entry.selected
        pcall(function() entry.item.Button:SetIsSelected(entry.selected, true) end)
    end
end


local function gameHistoryRow(list, raid, index, selected)
    local item = gameWidget("listItem")
    if not item then return false end
    local outcome = outcomeCell(raid)
    local entry = { item = item, frames = 90, selected = selected, texts = {
        MissionTitle = raid.date,
        -- the visible subtitle; with the game clock at the start
        MissionFactionText = mapName(raid.map, t.unknownMap) .. "  ·  " .. duration(raid.raidTime)
            .. (type(raid.gameTime) == "number" and string.format("  ·  %02d:%02d", raid.gameTime // 3600 % 24, raid.gameTime // 60 % 60) or ""),
        Progression = outcome[1],
    } }
    pcall(function() item["Selected?"] = selected end)
    applyItemTexts(entry)
    itemTexts[#itemTexts + 1] = entry
    local row, tip = item, t.tipRaid
    if statsUi.raidmap and raid.mates and #raid.mates > 0 then
        -- co-op: the picture of each other player, framed in their colour on the
        -- raid map, at the right end of the item's title box (its result box is 192 wide)
        if statsUi.avatars and statsUi.pictureList ~= list then -- each picture once per list
            statsUi.pictureList, statsUi.pictureReader = list, statsUi.avatars.reader(laptopRef)
        end
        local made, holder = pcall(function()
            local overlay = new("Overlay")
            overlay:SetVisibility(SELF_HIT_TEST_INVISIBLE)
            local below = overlay:AddChildToOverlay(item)
            below:SetHorizontalAlignment(H_FILL)
            local above = overlay:AddChildToOverlay(statsUi.raidmap.mateSymbols(raid.mates, statsUi.mapHelpers(),
                statsUi.pictureReader))
            above:SetHorizontalAlignment(3) -- right
            above:SetVerticalAlignment(1) -- top: beside the date, the line below can be longer
            above:SetPadding({ Left = 0, Top = 14, Right = 200, Bottom = 0 })
            return overlay
        end)
        if made then row = holder else log("Co-op symbols failed: " .. tostring(holder)) end
        local names = {}
        for _, mate in ipairs(raid.mates) do names[#names + 1] = mate.name end
        if #names > 0 then tip = tip .. "\n" .. string.format(t.coopWith, table.concat(names, ", ")) end
    end
    addRow(list, row, index == nil and 0 or 4)
    -- item.Button is the game's button widget; the UMG button is inside it
    local gameButton = try(function() return item.Button end)
    local inner = valid(gameButton) and try(function() return gameButton.Button end)
    local target = valid(inner) and inner or (valid(gameButton) and gameButton or item)
    clickable(target, function()
        historyState.selected, historyState.kill = index, nil
        weaponsState.weapon = nil -- marked for the raid before
        render(true)
    end, nil, selected, { tip = tip })
    return true
end

-- "+2" or "+0.5"
local function signed(value)
    local text = string.format("%+.1f", value)
    return (text:gsub("%.0$", ""))
end

-- Kind, faction and, mission type, XP and reputation
local function missionSubtitle(mission)
    local kind = mission.kind == "operation" and t.operation or (mission.story and t.storyMission or t.task)
    local parts = { kind }
    if mission.faction then parts[#parts + 1] = statsUi.sideName(mission.faction) end
    if mission.type and mission.type:lower() ~= tostring(mission.kind):lower() then
        parts[#parts + 1] = (mission.type:gsub("(%l)(%u)", "%1 %2"))
    end
    if mission.xp then parts[#parts + 1] = string.format(t.missionXp, number(mission.xp)) end
    for _, entry in ipairs(mission.loyalty or {}) do
        parts[#parts + 1] = string.format(t.missionLoyalty, tostring(statsUi.sideName(entry.faction)), signed(entry.value))
    end
    if mission.hideout then parts[#parts + 1] = t.turnedIn end
    return table.concat(parts, "  ·  ")
end

-- Missions of a raid as the game's mission list items, across the whole
-- width, with the hint below. Not clickable: the item ignores the mouse.
-- the briefing comes with the game's rich-text tags (<strong>, </>)
-- and ran as one squeezed line under the item; now plain text in the item's
-- hover text, broken into lines of about 70 characters
-- Overall: bosses killed in all raids shown, their names below
function statsUi.bossTile(bosses)
    local count, names = 0, {}
    for name, kills in pairs(bosses or {}) do
        count = count + kills
        names[#names + 1] = name:upper() .. (kills > 1 and (" x" .. kills) or "")
    end
    table.sort(names)
    return { t.bosses, number(count), nil, #names > 0 and table.concat(names, " · ") or nil }
end

-- Who the damage taken in a raid came from, a boss apart from his
-- faction: the note of the DAMAGE tile (the two with the most) and its hover
-- text with all of them. The hits the armor caught moved into the hover text.
function statsUi.takenFrom(raid)
    local sums, list = {}, {}
    for _, hit in ipairs((raid.timeline or {}).takenInfo or {}) do
        local boss = type(hit.role) == "string" and hit.role:match("^Boss%f[%A](.*)$")
        local who = statsUi.ownText(hit) or factionName(hit.faction or "?")
        if boss then who = boss:match("([^ ·].*)$") or t.boss end
        if not sums[who] then
            sums[who] = { who = who, damage = 0, boss = boss and who ~= t.boss }
            list[#list + 1] = sums[who]
        end
        sums[who].damage = sums[who].damage + (hit.damage or 0)
    end
    table.sort(list, function(a, b)
        if a.damage ~= b.damage then return a.damage > b.damage end
        return a.who < b.who
    end)
    local short, lines = {}, {}
    for _, entry in ipairs(list) do
        if entry.damage >= 0.5 then
            if #short < 2 then short[#short + 1] = entry.who:upper() .. " " .. number(entry.damage) .. "%" end
            lines[#lines + 1] = (entry.boss and (t.boss .. " ") or "") .. entry.who .. ": " .. number(entry.damage) .. "%"
        end
    end
    if #lines > 0 then
        table.insert(lines, 1, t.tipTakenFrom)
        lines[#lines + 1] = t.tipHealth
    end
    -- the armour apart, in percent of each piece when new; nothing without a hit caught
    local caught
    if raid.armor and (raid.armor.hits or 0) > 0 then
        caught = string.format(t.armorCaught, raid.armor.hits)
        if #lines > 0 then lines[#lines + 1] = "" end
        lines[#lines + 1] = string.format(t.tipArmorCaught, raid.armor.hits)
        for _, piece in ipairs(raid.armor.pieces or {}) do
            if piece.full and (piece.loss or 0) > 0 then
                lines[#lines + 1] = string.format(t.tipArmorWear, (tostring(piece.item):gsub("^ID_", ""):gsub("_", " ")), piece.loss / piece.full * 100)
            end
        end
    end
    return #short > 0 and table.concat(short, " · ") or caught or nil, #lines > 0 and table.concat(lines, "\n") or nil
end

function statsUi.plainBriefing(textValue)
    if type(textValue) ~= "string" then return nil end
    -- the stored briefing is cut at 400 characters, sometimes inside
    -- a tag ("<strongitali..."): an unclosed tag at the end becomes "..."
    local plain = textValue:gsub("<[^>]*>", ""):gsub("<[^>]*$", "..."):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if plain == "" then return nil end
    local lines, line = {}, ""
    for word in plain:gmatch("%S+") do
        if #line > 0 and #line + #word + 1 > 70 then
            lines[#lines + 1] = line
            line = word
        else
            line = #line > 0 and (line .. " " .. word) or word
        end
    end
    if #line > 0 then lines[#lines + 1] = line end
    return table.concat(lines, "\n")
end

function missionRows(list, entries, stateText, color)
    for index, mission in ipairs(entries) do
        local subtitle = missionSubtitle(mission)
        local item = gameWidget("listItem")
        if item then
            local entry = { item = item, frames = 90, selected = false, texts = {
                MissionTitle = mission.title or "?",
                MissionFactionText = subtitle,
                Progression = stateText,
            } }
            applyItemTexts(entry)
            itemTexts[#itemTexts + 1] = entry
            addRow(list, item, index == 1 and 10 or 4)
            -- what the mission is about and the game's hint:
            -- in the hover text, not as lines under the item
            local about = {}
            about[#about + 1] = statsUi.plainBriefing(mission.briefing)
            about[#about + 1] = statsUi.plainBriefing(mission.hint)
            local gameButton = try(function() return item.Button end)
            local inner = valid(gameButton) and try(function() return gameButton.Button end)
            -- the item turned selected on a click and the tip set
            -- at once never showed; now not selectable, and the tip is given on
            -- the first hover like on every other row
            pcall(function() gameButton.bIsSelectable = false end)
            if #about > 0 and valid(inner) then
                clickable(inner, function()
                    pcall(function() gameButton:SetIsSelected(false, true) end)
                end, nil, false, { tip = table.concat(about, "\n\n") })
            else
                pcall(function() item:SetVisibility(HIT_TEST_INVISIBLE) end)
            end
        else
            local row = hbox()
            local info = vbox()
            addRow(info, text(mission.title or "?", 16), 0, H_LEFT)
            addRow(info, text(subtitle, 12, COLORS.label), 2, H_LEFT)
            addColumn(row, info, 0, 1)
            addColumn(row, text(stateText, 15, color), 12)
            addRow(list, framed(row, COLORS.tile, 14), index == 1 and 10 or 4)
        end
    end
end

local function historyRow(list, raid, index, selected)
    if gameHistoryRow(list, raid, index, selected) then return end
    local info = vbox()
    addRow(info, text(raid.date, 17, COLORS.text), 0, H_LEFT)
    addRow(info, text(mapName(raid.map, t.unknownMap) .. "  ·  " .. duration(raid.raidTime), 12, COLORS.label), 2, H_LEFT)
    local main, mainLight = gameBox(info, 14)
    local outcome = outcomeCell(raid)
    local result = text(outcome[1], 15, outcome[2])
    local resultHolder = new("Border")
    resultHolder:SetBrushColor(COLORS.clear)
    resultHolder:SetHorizontalAlignment(H_CENTER)
    resultHolder:SetContent(result)
    resultHolder:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    local box, boxLight = gameBox(resultHolder, 6)
    local row = hbox()
    addColumn(row, main, 0, 1)
    addColumn(row, sized(box, RESULT_WIDTH, nil), 4)
    local button = bareButton(sized(row, nil, ROW_HEIGHT))
    addRow(list, button, 4)
    local lights = { mainLight, boxLight }
    clickable(button, function()
        historyState.selected, historyState.kill = index, nil
        weaponsState.weapon = nil
        render(true)
    end, lights, selected, { tip = t.tipRaid })
end

-- Paging under the list: the game's list controls, our own arrows without them
local function pagingControls(list, page, pages)
    local function go(target)
        return function()
            historyState.page = math.max(1, math.min(pages, target))
            render()
        end
    end
    local controls = gameWidget("listControls")
    if controls then
        pcall(function() controls.SiteCount = pages; controls.SiteIndex = page - 1 end)
        pcall(function() controls.SightIndexText:SetText(FText(tostring(page))) end)
        pcall(function() controls.TotalSightCountText:SetText(FText(tostring(pages))) end)
        addRow(list, controls, 14, H_CENTER)
        for position, entry in ipairs({ { "DoubleLeftButton", 1 }, { "LeftButton", page - 1 }, { "RightButton", page + 1 },
            { "DoubleRightButton", pages } }) do
            local b = try(function() return controls[entry[1]] end)
            local inner = valid(b) and try(function() return b.Button end)
            local target = valid(inner) and inner or (valid(b) and b or nil)
            if target then clickable(target, go(entry[2]), nil, nil, { tip = (t.tipPages or {})[position] }) end
        end
        return
    end
    local row = hbox()
    for _, entry in ipairs({ { "|<", 1 }, { "<", page - 1 }, { page .. " / " .. pages, nil }, { ">", page + 1 }, { ">|", pages } }) do
        local label = text(entry[1], 15, entry[2] and COLORS.label or COLORS.text)
        if entry[2] then
            local button = bareButton(label)
            addColumn(row, button, 12)
            clickable(button, go(entry[2]))
        else
            addColumn(row, label, 12)
        end
    end
    addRow(list, row, 14, H_CENTER)
end

-- The Raid List: raids on the left in their own scroll box (cream bar),
-- the selected raid on the right. Built into the fixed page, not the
-- page scroll box, so the detail stays in place.
-- What raidmap.lua builds with: the helpers of this file
function statsUi.mapHelpers(width)
    return { rgb = rgb, laser = function() return silhouette and silhouette.picture and silhouette.picture(new, laptopRef, "laser") end,
        picture = function(name, color) return silhouette and silhouette.picture and silhouette.picture(new, laptopRef, name, color) end, gridWidget = function() return gameWidget("gridBackground") end, gameWidget = gameWidget, onGrid = statsUi.onGrid,
        new = new, text = text, rect = rect, sized = sized, framed = framed, vbox = vbox, hbox = hbox,
        addRow = addRow, addColumn = addColumn, clickable = clickable, bareButton = bareButton,
        toggleButton = toggleButton, tableOf = tableOf, makeScroll = makeScroll, render = render,
        weaponName = weaponName, mapName = mapName, COLORS = COLORS, t = t, width = width,
        context = laptopRef, -- world context for the engine libraries (render target, material)
        giveTip = function(widget, message) statsUi.giveTip(widget, message) end, -- a bundle's hover text changes
        keepScroll = function(name, box) innerScrolls[name] = box end, -- keeps its place over a rebuild
        H_LEFT = H_LEFT, VISIBLE = VISIBLE, HIDDEN = HIDDEN, HIT_TEST_INVISIBLE = HIT_TEST_INVISIBLE,
        SELF_HIT_TEST_INVISIBLE = SELF_HIT_TEST_INVISIBLE,
        -- the selected row of the event list scrolled into view, like the kill list
        clearSelectedRow = function() selectedRowButton = nil end,
        scrollToRow = function(box, widget) scrollRequest = { box = box, widget = widget, frames = { 1 }, frame = 0, quiet = true } end,
        scrollToSelected = function(box)
            if selectedRowButton then scrollRequest = { box = box, widget = selectedRowButton, frames = { 2, 4 }, frame = 0 } end
        end }
end

-- Filters of the Raid List (in place of the search field: nobody
-- knew what to type): one map and one outcome at a time, both must match.
-- Each button counts its raids under the other group's choice.
local raidFilter = {}
function raidFilter.mapOf(raid) return mapName(raid.map, "") end -- "" = no map recorded
function raidFilter.matches(raid, map, outcome)
    return (map == nil or raidFilter.mapOf(raid) == map)
        and (outcome == nil or raid.outcome == outcome)
end
-- indices of the raids shown, newest first
function raidFilter.visible(list)
    local shown = {}
    for index = #list, 1, -1 do
        if raidFilter.matches(list[index], historyState.map, historyState.outcome) then shown[#shown + 1] = index end
    end
    return shown
end
function raidFilter.clear() historyState.map, historyState.outcome = nil, nil end
-- the filter buttons in `row`; false when there is nothing to choose
function raidFilter.buttons(row, list)
    local function count(map, outcome)
        local n = 0
        for _, raid in ipairs(list) do if raidFilter.matches(raid, map, outcome) then n = n + 1 end end
        return n
    end
    local maps, known, outcomes, kinds = {}, {}, {}, 0
    for _, raid in ipairs(list) do
        local map = raidFilter.mapOf(raid)
        if not known[map] then known[map] = true; maps[#maps + 1] = map end
        if not outcomes[raid.outcome] then outcomes[raid.outcome], kinds = true, kinds + 1 end
    end
    table.sort(maps, function(a, b)
        if a == "" or b == "" then return b == "" and a ~= "" end -- unknown last
        return a < b
    end)
    local any = false
    local function button(caption, number, key, value, tip, first)
        local on = historyState[key] == value
        toggleButton(row, caption .. "  ·  " .. number, on, not any, function()
            if on then return end
            historyState[key], historyState.page = value, 1
            innerScrolls.list = nil -- the list starts at the top
            render(true)
        end, tip, { gap = first and 32 or 6, disabled = number == 0 and not on })
        any = true
    end
    if #maps > 1 then
        button(t.allMaps, count(nil, historyState.outcome), "map", nil, t.tipAllMaps, true)
        for _, map in ipairs(maps) do
            button(map == "" and t.filterUnknown or map, count(map, historyState.outcome), "map", map,
                map == "" and t.tipFilterUnknown or string.format(t.tipFilterMap, map))
        end
    end
    if kinds > 1 then
        button(t.allOutcomes, count(historyState.map, nil), "outcome", nil, t.tipAllOutcomes, true)
        button(t.filterExtracted, count(historyState.map, "extracted"), "outcome", "extracted", t.tipFilterExtracted)
        button(t.filterKia, count(historyState.map, "kia"), "outcome", "kia", t.tipFilterKia)
        if outcomes.unfinished then
            button(t.filterUnfinished, count(historyState.map, "unfinished"), "outcome", "unfinished", t.tipFilterUnfinished)
        end
    end
    return any
end

-- Search of the missions table on Overall (backlog no. 22): the game's
-- search field; Enter turns its text into a filter button like
-- MARKETPLACE's "Filter: …", a click on one takes it away. The text being
-- typed filters as well, 250 ms after the last key. Filtering builds only
-- the table (and the filter buttons) anew, not the page.
statsUi.search = { shown = {},
    -- Each searched table has its own state: filters, text, field, rows.
    missions = { filters = {}, typed = "", page = 1, pageName = "overall", name = "missions" } }
do
    local S = statsUi.search
    function S.filters(st)
        local all = {}
        for _, filter in ipairs(st.filters) do all[#all + 1] = filter end
        all[#all + 1] = st.typed
        return all
    end
    -- rows (tables with .searchText) matching the state's filters
    function S.keep(st, rows)
        local filters, lib = S.filters(st), statsUi.searchLib
        if not lib or not lib.active(filters) then return rows, false end
        local kept = {}
        for _, row in ipairs(rows) do
            if lib.matches(row.searchText or "", filters) then kept[#kept + 1] = row end
        end
        return kept, true
    end
    function S.lower(parts)
        return statsUi.searchLib and statsUi.searchLib.lower(table.concat(parts, " \n ")) or ""
    end
    function S.chip(st, box, filter, position)
        local caption = string.format(t.searchFilter, filter)
        local function remove()
            table.remove(st.filters, position)
            st.page = 1
            if not S.refresh(st) then render(true) end
        end
        local game = gameWidget("filterChip")
        local widget, target
        if game then
            pcall(function() game.Text = FText(caption) end)
            -- the Blueprint may set its own caption when built: set again for some frames
            itemTexts[#itemTexts + 1] = { item = game, frames = 90, texts = { ButtonTextBlock = caption } }
            local inner = try(function() return game.Button end)
            widget, target = game, valid(inner) and inner or game
        else
            widget = bareButton(framed(text(caption, 12, COLORS.text), COLORS.subtab, 8))
            target = widget
        end
        local placed = st.wrap and pcall(function()
            local slot = box:AddChildToWrapBox(widget)
            slot:SetPadding({ Left = 0, Top = 0, Right = 8, Bottom = 4 })
        end)
        if not placed then addColumn(box, widget, position > 1 and 8 or 0) end
        -- the game's button takes itself away when clicked, before the
        -- release reached us: the filter goes on the press already
        local gone = false
        local function once() if not gone then gone = true; remove() end end
        clickable(target, once, nil, nil, { tip = t.tipFilterRemove, onPress = once })
        st.chipWidgets[#st.chipWidgets + 1] = { widget = widget, remove = once }
    end
    -- a filter button the game took out of the row: its filter goes too
    function S.checkChips(st)
        for _, chip in ipairs(st.chipWidgets or {}) do
            local parent = valid(chip.widget) and try(function() return chip.widget:GetParent() end)
            if not valid(parent) then
                chip.remove()
                return
            end
        end
    end
    -- the filter buttons and the rows; what they register is remembered, so
    -- S.refresh can take it out again
    function S.fill(st, data)
        local clicksBefore, textsBefore = #clickables, #itemTexts
        local chips = st.chipBox
        st.chipWidgets = {}
        if valid(chips) then
            for position, filter in ipairs(st.filters) do S.chip(st, chips, filter, position) end
            pcall(function() chips:SetVisibility(#st.filters > 0 and SELF_HIT_TEST_INVISIBLE or COLLAPSED) end)
        end
        local shown, total = st.fillRows(st.rows, data)
        st.own = {}
        for k = clicksBefore + 1, #clickables do st.own[clickables[k]] = true end
        for k = textsBefore + 1, #itemTexts do st.own[itemTexts[k]] = true end
        return shown, total
    end
    -- the field (with the filter buttons beside it) in `row`; false without the game's widget
    -- width/left: the field's width and its distance from the left edge
    function S.field(st, row, width, left)
        st.input, st.chipBox = nil, nil
        local box = gameWidget("searchBox")
        if not box then return false end
        local input = try(function() return box.SearchBox end)
        if not valid(input) then
            log("Search: the game's search box has no SearchBox field")
            return false
        end
        -- the field draws a grey background of its own over our fill
        --: its four images made
        -- clear, before Slate builds it; the style is changed as a whole copy
        if not gameClass("gridBackground") then pcall(function()
            local style = input.WidgetStyle
            for _, key in ipairs({ "BackgroundImageNormal", "BackgroundImageHovered", "BackgroundImageFocused", "BackgroundImageReadOnly" }) do
                style[key].TintColor = { SpecifiedColor = { R = 0, G = 0, B = 0, A = 0 }, ColorUseRule = 0 }
            end
            input.WidgetStyle = style
        end) end
        st.input, st.seen, st.quiet = input, st.typed, 0
        S.shown[#S.shown + 1] = st
        if st.typed ~= "" then pcall(function() input:SetText(FText(st.typed)) end) end
        if t.searchHint ~= "" then pcall(function() input:SetHintText(FText(t.searchHint)) end) end
        -- on our page the field has no frame of its own.
        -- as MARKETPLACE's field, colours measured on its screenshot:
        -- olive-dark fill, thin grey outline, a lighter edge at the bottom
        -- MARKETPLACE's field sits on its dark
        -- grid panel, whose border runs from dim at the top to light at the
        -- bottom; the field's own material lightens what lies under it. So the
        -- field goes on the same grid panel, our own frame only without it.
        local outline
        local grid = gameWidget("gridBackground")
        if grid then
            outline = statsUi.onGrid(grid, framed(box, COLORS.clear, 6))
        else
            local inner = framed(box, COLORS.searchFill, 6)
            local body = vbox()
            addRow(body, inner, 0)
            addRow(body, sized(rect(COLORS.searchEdge), nil, 1), 0)
            outline = new("Border")
            outline:SetBrushColor(COLORS.searchOutline)
            outline:SetPadding({ Left = 1, Top = 1, Right = 1, Bottom = 0 })
            outline:SetContent(body)
            outline:SetVisibility(SELF_HIT_TEST_INVISIBLE)
        end
        local slot = addColumn(row, sized(outline, width, nil), left)
        pcall(function() slot:SetVerticalAlignment(V_CENTER) end)
        -- the filter buttons wrap onto more lines (a WrapBox), else one row;
        -- beside the field, as on MARKETPLACE, so nothing below moves
        st.wrap = pcall(function() st.chipBox = new("WrapBox") end)
        if not st.wrap then st.chipBox = hbox() end
        pcall(function() st.chipBox:SetVisibility(SELF_HIT_TEST_INVISIBLE) end)
        local chipSlot = addColumn(row, st.chipBox, 24, 1)
        pcall(function() chipSlot:SetVerticalAlignment(V_CENTER) end)
        return true
    end
end

local function historyPage(list, data)
    local title = vbox()
    -- no RAID LIST caption, the active sub-tab names the page
    local titleSlot = addRow(list, title, 0)
    titleSlot:SetPadding({ Left = LINE_TO_CONTENT, Top = 0, Right = 0, Bottom = 0 })
    local count = #data.list
    if count == 0 then
        local slot = addRow(list, text(t.noData, 15, COLORS.muted), 10, H_LEFT)
        slot:SetPadding({ Left = LINE_TO_CONTENT, Top = 10, Right = 0, Bottom = 0 })
        return
    end
    -- New raids since the list was last built: back to the newest, no filter hides it
    if historyState.count ~= count then
        historyState.count, historyState.page, historyState.selected, historyState.kill = count, 1, count, nil
        raidFilter.clear()
    end
    -- the chosen combination has no raid (any more, after a delete): all raids
    local shownRaids = raidFilter.visible(data.list)
    if #shownRaids == 0 then
        raidFilter.clear()
        shownRaids = raidFilter.visible(data.list)
    end
    -- a raid the filter hides stays in the detail
    if not historyState.selected or not data.list[historyState.selected] then historyState.selected, historyState.kill = count, nil end

    local columns = hbox()
    local rows = vbox()
    -- the filter buttons in a row of their own above list and detail, so
    -- Summary | Map stays at the height of the first raid
    local filterRow = hbox()
    local filtered = raidFilter.buttons(filterRow, data.list)
    if filtered then
        local slot = addRow(list, filterRow, 10, H_LEFT)
        slot:SetPadding({ Left = LINE_TO_CONTENT + 10, Top = 10, Right = 0, Bottom = 0 })
    end
    local pages = math.max(1, math.ceil(#shownRaids / ROWS_PER_PAGE))
    historyState.page = math.max(1, math.min(pages, historyState.page))
    local first = (historyState.page - 1) * ROWS_PER_PAGE + 1
    for k = first, math.min(#shownRaids, first + ROWS_PER_PAGE - 1) do
        local index = shownRaids[k]
        historyRow(rows, data.list[index], index, index == historyState.selected)
    end
    if pages > 1 then pagingControls(rows, historyState.page, pages) end
    local listScroll = makeScroll(sized(rows, LIST_WIDTH, nil), true)
    innerScrolls.list = listScroll
    local listSlot = addColumn(columns, listScroll)
    listSlot:SetVerticalAlignment(V_FILL)

    local detail = vbox()
    -- a click on a kill shows its hits on the body map, a second click all hits again
    local width = HISTORY_WIDTH - LINE_TO_CONTENT - LIST_WIDTH - 24
    -- a clicked body zone belongs to its raid
    local zone = historyState.zone
    if zone and zone.raid ~= historyState.selected then zone, historyState.zone = nil, nil end
    local shownRaid = data.list[historyState.selected]
    -- a clicked hit taken belongs to its raid as well
    local taken = historyState.taken
    if taken and taken.raid ~= historyState.selected then taken, historyState.taken = nil, nil end
    local selection = { kill = historyState.kill, width = width, key = historyState.selected, zone = zone,
        taken = taken and taken.index or nil,
        onTaken = function(index, fromChart)
            local same = taken and taken.index == index
            historyState.taken = not same and { index = index, raid = historyState.selected } or nil
            -- from the timeline the list scrolls to the shooter
            historyState.scrollToKill = (fromChart and not same) or nil
            historyState.kill = nil
            -- a zone of the other soldier would filter the hits taken by a dealt zone
            if historyState.zone and historyState.zone.side ~= "taken" then historyState.zone = nil end
            render(true)
        end,
        averages = shownRaid and type(data.averages) == "function" and data.averages(shownRaid.id) or nil,
        trend = data.trend,
        scrollToKill = historyState.scrollToKill, onKill = function(index, fromChart)
        historyState.scrollToKill = (fromChart and historyState.kill ~= index) or nil
        historyState.kill = historyState.kill ~= index and index or nil
        historyState.zone, historyState.taken = nil, nil
        render(true)
    end, onZone = function(side, part)
        local same = zone and zone.side == side and zone.part == part
        historyState.zone = not same and { side = side, part = part, raid = historyState.selected } or nil
        historyState.kill, historyState.taken = nil, nil -- the body map shows all hits of the raid again
        render(true)
    end, onWeapon = function(weapon)
        openRaidWeapon(weapon)
    end }
    historyState.scrollToKill = nil
    -- Summary | Map over the detail; Map stays on
    -- when another raid is chosen
    local shown = data.list[historyState.selected]
    if shown and statsUi.raidmap then
        local switch = hbox()
        local current = historyState.detailView or "summary"
        toggleButton(switch, t.mapSummary, current == "summary", true, function()
            historyState.detailView = "summary"
            render(true)
        end, t.tipToggle)
        toggleButton(switch, t.mapView, current == "map", false, function()
            historyState.detailView = "map"
            render(true)
        end, t.tipToggle)
        if statsUi.gearview then
            toggleButton(switch, t.gearView, current == "loadout", false, function()
                historyState.detailView = "loadout"
                render(true)
            end, t.tipToggle)
            toggleButton(switch, t.changesView, current == "changes", false, function()
                historyState.detailView = "changes"
                render(true)
            end, t.tipToggle)
        end
        addRow(detail, switch, 4, H_LEFT) -- top with the first raid row (4 down)
    end
    if shown and statsUi.raidmap and historyState.detailView == "map" then
        local record = type(data.raidRecord) == "function" and data.raidRecord(shown.id) or nil
        local built, problem = pcall(statsUi.raidmap.build, detail, record, statsUi.mapHelpers(width))
        if not built then
            log("Raid map failed: " .. tostring(problem))
            addRow(detail, text(t.mapNoFile, 15, COLORS.muted), 16, H_LEFT)
        end
    elseif shown and statsUi.gearview and (historyState.detailView == "loadout" or historyState.detailView == "changes") then
        local record = type(data.raidRecord) == "function" and data.raidRecord(shown.id) or nil
        local changes = historyState.detailView == "changes"
        local built, problem = pcall(changes and statsUi.gearview.buildChanges or statsUi.gearview.build,
            detail, record, statsUi.mapHelpers(width), shown.outcome == "kia")
        if not built then
            log((changes and "Loot & Lost" or "Loadout") .. " failed: " .. tostring(problem))
            statsUi.gearview.forget()
        end
    else
        raidDetail(detail, shown, selection)
    end
    local detailSlot = addColumn(columns, detail, 24, 1)
    detailSlot:SetVerticalAlignment(V_FILL)
    local columnsSlot = addRow(list, columns, filtered and 8 or 10)
    columnsSlot:SetSize({ SizeRule = 1, Value = 1 })
    columnsSlot:SetVerticalAlignment(V_FILL)
end


local function weaponsPage(list, data)
    -- no page caption, the active sub-tab names the page (two lines under each other)
    local weapons, ammo, medical, armor = data.weapons, data.ammo, data.medical, data.armor
    local raid = data.list[historyState.selected or #data.list]
    if raid and type(data.weaponsOf) == "function" then
        local scopes = hbox()
        local caption = t.scopeRaid .. "  ·  " .. raid.date .. "  ·  " .. mapName(raid.map, t.unknownMapName)
        toggleButton(scopes, t.allRaids, weaponsState.scope == "all", true, function()
            weaponsState.scope, weaponsState.weapon = "all", nil
            render(true)
        end)
        toggleButton(scopes, caption, weaponsState.scope == "raid", false, function()
            weaponsState.scope = "raid"
            render(true)
        end)
        addRow(list, scopes, 12, H_LEFT)
        if weaponsState.scope == "raid" then weapons, ammo, medical, armor = data.weaponsOf({ raid }) end
    end
    local rows = {}
    local zone = weaponsState.zone -- clicked on the body map beside
    for _, weapon in ipairs(weapons) do
        local row = {
            weaponName(weapon.weapon), number(weapon.shots), number(weapon.hits), percent(weapon.accuracy),
            number(weapon.kills), number(weapon.headshots),
            (weapon.ratedKills or weapon.kills or 0) > 0 and { string.format("%.2f", weapon.hits / (weapon.ratedKills or weapon.kills)), rank = 1 } or { "–", COLORS.muted, sort = 0, rank = 2 }, meters(weapon.longestKill),
        }
        if zone then
            local hits = (weapon.zones or {})[zone] or 0
            row[9] = number(hits)
        end
        row.marked = weaponsState.weapon ~= nil and weaponName(weapon.weapon) == weaponName(weaponsState.weapon)
        -- a clicked zone hides the weapons without hits there
        if not zone or ((weapon.zones or {})[zone] or 0) > 0 then rows[#rows + 1] = row end
    end
    local columns = {
        { t.weapon, 2.0 }, { t.shots, 0.7 }, { t.hits, 0.7 }, { t.accuracy, 0.9 },
        { t.kills, 0.6 }, { t.headshots, 0.9 }, { t.hitsPerKill, 0.8, t.tipHitsPerKill }, { t.longest, 1.0 },
    }
    if zone then columns[9] = { (t.zoneShort[zone] or zone), 0.8 } end
    tableOf(list, columns, rows, zone and t.noZoneHits or nil, "weapons")
    weaponBars(list, weapons)
    section(list, t.ammo)
    local ammoRows = {}
    -- lethality, kills per hit; by distance as well. Below 20
    -- hits a ratio says little (6 of 6 would be the deadliest): the cell shows
    -- kills/hits instead, muted, and sorts after the others in both directions
    local ENOUGH_HITS = 20
    local function lethalityCell(entry)
        local hits, kills = entry and entry.hits or 0, entry and entry.kills or 0
        if hits == 0 then return { "–", COLORS.muted, sort = 0, rank = 3 } end
        if hits < ENOUGH_HITS then return { kills .. "/" .. hits, COLORS.muted, sort = kills / hits, rank = 2 } end
        return { string.format("%.2f", kills / hits), sort = kills / hits, rank = 1 }
    end
    local function lethalityLine(title, entry)
        local counts = (entry.kills == 1 and t.oneKill or string.format(t.someKills, entry.kills)) .. " / "
            .. (entry.hits == 1 and t.oneHit or string.format(t.someHits, entry.hits))
        if entry.hits < ENOUGH_HITS then return title .. ": " .. counts end
        return string.format("%s: %.2f (%s)", title, entry.kills / entry.hits, counts)
    end
    for _, entry in ipairs(ammo) do
        local bands = entry.bands or {}
        local lines, weaponLines = {}, {}
        for _, band in ipairs({ "close", "medium", "far" }) do
            if bands[band] and bands[band].hits > 0 then lines[#lines + 1] = lethalityLine(t.bandTips[band], bands[band]) end
        end
        -- the hover text breaks the lethality down by weapon
        for _, weapon in ipairs(entry.byWeapon or {}) do
            if weapon.hits > 0 then weaponLines[#weaponLines + 1] = lethalityLine(weaponName(weapon.weapon), weapon) end
        end
        if #weaponLines > 0 then
            if #lines > 0 then lines[#lines + 1] = "" end
            lines[#lines + 1] = t.tipByWeapon
            for _, line in ipairs(weaponLines) do lines[#lines + 1] = line end
        end
        ammoRows[#ammoRows + 1] = { entry.ammo, entry.shots and number(entry.shots) or { "–", COLORS.muted, sort = 0, rank = 3 },
            lethalityCell(entry), lethalityCell(bands.close), lethalityCell(bands.medium), lethalityCell(bands.far),
            tip = #lines > 0 and (string.format(t.tipLethality, entry.ammo) .. "\n" .. table.concat(lines, "\n")) or nil }
    end
    tableOf(list, { { t.ammoType, 2.0 }, { t.shots, 0.7 }, { t.lethality, 1.3 }, { t.bandClose, 1.0, t.bandHeadTips.close },
        { t.bandMedium, 1.0, t.bandHeadTips.medium }, { t.bandFar, 1.0, t.bandHeadTips.far } }, ammoRows, nil, "ammo")
    -- medical items used, as the ammunition
    section(list, t.medical)
    local medicalRows = {}
    for _, entry in ipairs(medical or {}) do medicalRows[#medicalRows + 1] = { entry.item, number(entry.count) } end
    tableOf(list, { { t.item, 2.0 }, { t.used, 0.7 }, { "", 4.3 } }, medicalRows, t.noMedical, "medical")
    -- armour pieces that caught hits
    section(list, t.armor)
    local armorRows = {}
    for _, entry in ipairs(armor or {}) do
        if (entry.hits or 0) == 0 then goto noHit end -- worn but never hit
        -- durability lost per hit caught
        -- in percent of the piece when new
        local share = entry.full and (entry.loss or 0) / entry.full * 100
        local none = { "–", COLORS.muted, sort = 0, rank = 2 }
        armorRows[#armorRows + 1] = { entry.item, number(entry.hits), share and { string.format("%.0f%%", share), sort = share, rank = 1 } or none,
            share and (entry.hits or 0) > 0 and { string.format("%.1f%%", share / entry.hits), sort = share / entry.hits, rank = 1 } or none }
        ::noHit::
    end
    tableOf(list, { { t.item, 2.0 }, { t.hitsCaught, 0.9 }, { t.durabilityLost, 1.2 }, { t.lossPerHit, 1.2 }, { "", 1.7 } },
        armorRows, t.noArmor, "armor")
end

-- Data: export, import and reset of the recorded raids. The files
-- are handled by main.lua (data.storage); the page only shows and asks.
-- message = { text, color }, file = selected import file, armedUntil = second
-- click on Reset before this time
local dataState = { message = nil, file = nil, armedUntil = nil }
local reloadData -- after an import or a reset, below

local function actionRow(list, buttons, top)
    local row = hbox()
    for index, button in ipairs(buttons) do
        local action = button[2]
        -- an error shows on the page, not only in the log
        toggleButton(row, button[1], false, index == 1, function()
            local ok, problem = pcall(action)
            if not ok then
                log("Data action failed: " .. tostring(problem))
                dataState.message = { string.format(t.dataFailed, tostring(problem)), COLORS.danger }
                dataState.armedUntil = nil
                render(true)
            end
        end, ({ [t.exportButton] = t.tipExport, [t.mergeButton] = t.tipMerge, [t.replaceButton] = t.tipReplace })[button[1]]
            or t.tipReset)
    end
    addRow(list, row, top or 12, H_LEFT)
end

local function dataPage(list, data)
    local storage = data.storage
    -- no page caption, the active sub-tab names the page (two lines under each other)
    if type(storage) ~= "table" then
        addRow(list, text(t.noData, 15, COLORS.muted), 10, H_LEFT)
        return
    end
    local summary = storage.summary()
    tiles(list, {
        { t.raids, number(summary.raids) },
        { t.firstRaid, summary.first or "–" },
        { t.lastRaid, summary.last or "–" },
        { t.dataSize, string.format("%.1f MB", (summary.bytes or 0) / 1048576) },
    }, 4)
    if dataState.message then
        addRow(list, text(dataState.message[1], 15, dataState.message[2] or COLORS.text), 14, H_LEFT)
    end

    section(list, t.exportTitle)
    addRow(list, text(t.exportHint, 12, COLORS.label), 8, H_LEFT)
    actionRow(list, { { t.exportButton, function()
        local ok, name, count = storage.export()
        dataState.message = ok and { string.format(t.exported, count or 0, name), COLORS.good }
            or { string.format(t.dataFailed, tostring(name)), COLORS.danger }
        dataState.armedUntil = nil
        render(true)
    end } })

    section(list, t.importTitle)
    addRow(list, text(t.importHint, 12, COLORS.label), 8, H_LEFT)
    local files = storage.files()
    local rows = {}
    for index, file in ipairs(files) do
        if index > 10 then break end -- the 10 newest; the page has no scroll box
        rows[#rows + 1] = {
            file.name, (t.fileKinds or {})[file.kind] or file.kind or "", file.raids or "?",
            file.exported and os.date("%Y-%m-%d %H:%M", file.exported) or "–",
            -- delete the file: a second click within 8 seconds
            (dataState.deleteArmed and dataState.deleteArmed.name == file.name)
                and { t.deleteConfirm, COLORS.danger } or t.deleteFile,
            selected = dataState.file == file.name, tip = t.tipFile, linkTips = { [5] = t.tipDelete },
            onClick = function()
                dataState.file = dataState.file ~= file.name and file.name or nil
                dataState.armedUntil, dataState.deleteArmed = nil, nil
                render(true)
            end,
            links = { [5] = function()
                local armed = dataState.deleteArmed
                if not (armed and armed.name == file.name and os.time() <= armed.untilTime) then
                    dataState.deleteArmed = { name = file.name, untilTime = os.time() + 8 }
                    render(true)
                    return
                end
                dataState.deleteArmed = nil
                local ok, problem = pcall(storage.delete, file.name)
                if ok and problem == true then
                    dataState.message = { string.format(t.fileDeleted, file.name), COLORS.good }
                    if dataState.file == file.name then dataState.file = nil end
                else
                    dataState.message = { string.format(t.dataFailed, tostring(problem)), COLORS.danger }
                end
                render(true)
            end },
        }
    end
    tableOf(list, { { t.fileCol, 2.2 }, { t.kindCol, 0.8 }, { t.raids, 0.6 }, { t.exportedCol, 1.1 }, { "", 0.8 } },
        rows, t.noFiles, "files", MAIN_WIDTH - 40)
    if dataState.file then
        local function import(mode)
            return function()
                local name = dataState.file
                local ok, result = storage.import(name, mode)
                if ok then
                    dataState.message = { string.format(mode == "replace" and t.replaced or t.merged, result.added,
                        result.skipped) .. (result.backup and ("  ·  " .. string.format(t.backupWritten, result.backup)) or "")
                        .. ((result.failed or 0) > 0 and ("  ·  " .. string.format(t.filesNotWritten, result.failed)) or ""),
                        (result.failed or 0) > 0 and COLORS.danger or COLORS.good }
                    dataState.file = nil
                    reloadData()
                else
                    dataState.message = { string.format(t.dataFailed, tostring(result)), COLORS.danger }
                end
                dataState.armedUntil = nil
                render(true)
            end
        end
        addRow(list, text(string.format(t.importChoice, dataState.file), 12, COLORS.text), 12, H_LEFT)
        actionRow(list, { { t.mergeButton, import("merge") }, { t.replaceButton, import("replace") } }, 8)
    end

    section(list, t.resetTitle)
    addRow(list, text(t.resetHint, 12, COLORS.label), 8, H_LEFT)
    local armed = dataState.armedUntil and os.time() <= dataState.armedUntil
    actionRow(list, { { armed and string.format(t.resetConfirm, summary.raids) or t.resetButton, function()
        if not (dataState.armedUntil and os.time() <= dataState.armedUntil) then
            dataState.armedUntil = os.time() + 8 -- a second click within 8 seconds
            render(true)
            return
        end
        dataState.armedUntil = nil
        local ok, backup = storage.reset()
        dataState.message = ok and { string.format(t.resetDone, backup), COLORS.good }
            or { string.format(t.dataFailed, tostring(backup)), COLORS.danger }
        if ok then reloadData() end
        render(true)
    end } })
end

local BUILDERS = { overall = overallPage, history = historyPage, weapons = weaponsPage, data = dataPage }

-- Second column: body maps of the page's raids, then the personal bests
local function sideColumn(list, data, page)
    -- on Overall the maps switched off there are left out
    local view = page == "overall" and overallView(data) or { total = data.overall, weapons = data.weapons, list = data.list or {} }
    -- Weapon Stats for one raid shows that raid's hits beside it;
    -- the hits of all raids there made a click on a zone look dead (the
    -- table of the raid had no weapon with hits in it)
    local selectedRaid = page == "weapons" and weaponsState.scope == "raid" and data.list
        and data.list[historyState.selected or #data.list]
    if selectedRaid and type(data.weaponsOf) == "function" then
        view = { total = { hitsTaken = selectedRaid.hitsTaken or {}, hitsDealt = selectedRaid.hitsDealt or {} },
            weapons = (data.weaponsOf({ selectedRaid })), list = { selectedRaid } }
    end
    section(list, selectedRaid and t.raidHits or t.allHits, 0)
    -- a click on a zone of your hits lists the weapons that hit there
    -- (Weapon Stats also marks them in its table); a second click clears it
    local zone = weaponsState.zone
    bodyMaps(list, view.total.hitsTaken, view.total.hitsDealt, 16, nil, nil, nil, nil, 0.8, false, {
        dealt = { selected = zone, hint = t.tipZoneWeapons, onZone = function(part)
            weaponsState.zone = weaponsState.zone ~= part and part or nil
            weaponsState.takenZone = nil
            render(true)
        end },
        -- your own soldier lists what hit you there
        taken = { selected = weaponsState.takenZone, hint = t.tipZoneTaken, onZone = function(part)
            weaponsState.takenZone = weaponsState.takenZone ~= part and part or nil
            weaponsState.zone = nil
            render(true)
        end },
    })
    local takenZone = weaponsState.takenZone
    if takenZone then
        local counts, rows = {}, {}
        for _, raid in ipairs(view.list or {}) do
            for _, info in ipairs(raid.timeline and raid.timeline.takenInfo or {}) do
                if info.part == takenZone then
                    local name = statsUi.ownText(info) or weaponName(info.weapon)
                    counts[name] = (counts[name] or 0) + 1
                end
            end
        end
        for name, hits in pairs(counts) do rows[#rows + 1] = { name, hits } end
        table.sort(rows, function(a, b) return a[2] > b[2] end)
        section(list, string.format(t.zoneTakenBy, (t.parts[takenZone] or takenZone):upper()))
        if #rows == 0 then addRow(list, text(t.noZoneHits, 12, COLORS.muted), 8, H_LEFT) end
        for index = 1, math.min(#rows, 6) do
            local row = hbox()
            addColumn(row, text(rows[index][1], 12, COLORS.label), 0, 1)
            addColumn(row, text(number(rows[index][2]), 15))
            addRow(list, framed(row, COLORS.tile, 12), 4)
        end
    end
    if zone then
        local rows = {}
        for _, weapon in ipairs(view.weapons or {}) do
            local hits = (weapon.zones or {})[zone] or 0
            if hits > 0 then rows[#rows + 1] = { weaponName(weapon.weapon), hits } end
        end
        table.sort(rows, function(a, b) return a[2] > b[2] end)
        section(list, string.format(t.zoneByWeapon, (t.parts[zone] or zone):upper()))
        if #rows == 0 then addRow(list, text(t.noZoneHits, 12, COLORS.muted), 8, H_LEFT) end
        for index = 1, math.min(#rows, 6) do
            local row = hbox()
            addColumn(row, text(rows[index][1], 12, COLORS.label), 0, 1)
            addColumn(row, text(number(rows[index][2]), 15))
            addRow(list, framed(row, COLORS.tile, 12), 4)
        end
    end

    section(list, t.personalBests)
    local bests = data.records or {}
    if view.filtered then
        -- the bests of the maps shown, from their raids
        bests = {}
        for _, raid in ipairs(view.list) do
            local function best(key, value)
                if type(value) == "number" and value > 0 and (not bests[key] or value > bests[key]) then bests[key] = value end
            end
            best("mostKills", raid.kills)
            best("longestKill", raid.longestKill)
            if (raid.kills or 0) >= 20 and (raid.hits or 0) > 0 and raid.hits / raid.kills < (bests.fewestHits or math.huge) then
                bests.fewestHits = raid.hits / raid.kills
            end
            if (raid.shots or 0) >= 30 then best("bestAccuracy", raid.accuracy) end
        end
    end
    for _, entry in ipairs({
        { t.mostKills, bests.mostKills and number(bests.mostKills) },
        { t.longest, bests.longestKill and meters(bests.longestKill) },
        { t.fewestHits, bests.fewestHits and string.format("%.2f", bests.fewestHits), t.tipFewestHits },
        { t.bestAccuracy, bests.bestAccuracy and percent(bests.bestAccuracy) },
    }) do
        local row = hbox()
        addColumn(row, text(entry[1], 12, COLORS.label), 0, 1)
        addColumn(row, text(entry[2] or "–", 15))
        local tile = framed(row, COLORS.tile, 12)
        if entry[3] then
            tile:SetVisibility(VISIBLE)
            statsUi.giveTip(tile, entry[3])
        end
        addRow(list, tile, 4)
    end
end

------------------------------------------------------------------------------
-- The view: navigation, page, second column
------------------------------------------------------------------------------

local view
do
    local S = statsUi.search
    -- builds only the filter buttons and the rows of one table anew (false: not shown)
    function S.refresh(st)
        if not view or not st or PAGES[view.pageIndex] ~= st.pageName or not valid(st.rows) then return false end
        local drop, keep = st.own or {}, {}
        for _, item in ipairs(clickables) do if not drop[item] then keep[#keep + 1] = item end end
        clickables, keep = keep, {}
        for _, entry in ipairs(itemTexts) do if not drop[entry] then keep[#keep + 1] = entry end end
        itemTexts = keep
        pcall(function() st.rows:ClearChildren() end)
        if valid(st.chipBox) then pcall(function() st.chipBox:ClearChildren() end) end
        S.fill(st, view.data)
        return true
    end
    -- the state whose field has the keyboard focus
    function S.focused()
        for _, st in ipairs(S.shown) do
            local input = st.input
            if input and valid(input) and try(function() return input:HasKeyboardFocus() end) == true then return st end
        end
    end
    -- every 3rd frame: the typed texts, applied when one stays 5 polls (about 250 ms)
    function S.poll()
        if S.refocusIn then
            S.refocusIn = S.refocusIn - 1
            if S.refocusIn <= 0 then
                S.refocusIn = nil
                local library = try(function() return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end)
                if valid(library) then pcall(function() library:SetFocusToGameViewport() end) end
            end
        end
        S.tick = (S.tick or 0) + 1
        if S.tick % 3 ~= 0 then return end
        for _, st in ipairs(S.shown) do
            local input = st.input
            if input and valid(input) then
                if S.tick % 6 == 0 then S.checkChips(st) end
                local now = try(function() return input:GetText():ToString() end)
                if type(now) == "string" then
                    if now ~= st.seen then
                        st.seen, st.quiet = now, 0
                    else
                        st.quiet = (st.quiet or 0) + 1
                        if st.quiet >= 5 and now ~= st.typed then
                            st.typed, st.page = now, 1
                            S.refresh(st)
                            return -- one table a poll
                        end
                    end
                end
            end
        end
    end
end
-- Enter: the typed text becomes a filter button, the field is emptied.
-- The field with the focus, else the first one with text (the focus may be gone with Enter).
function statsUi.searchCommit()
    local S = statsUi.search
    if not view then return end
    local st, now = S.focused(), nil
    for _, candidate in ipairs(st and { st } or S.shown) do
        local input = candidate.input
        local value = input and valid(input) and try(function() return input:GetText():ToString() end)
        if type(value) == "string" and statsUi.searchLib.active({ value }) then st, now = candidate, value break end
    end
    if not now then return end
    now = now:gsub("^%s+", ""):gsub("%s+$", "")
    st.filters[#st.filters + 1] = now
    st.typed, st.seen, st.quiet, st.page = "", "", 0, 1
    pcall(function() st.input:SetText(FText("")) end)
    if not S.refresh(st) then render(true) end
end
-- ESC in the search field: the field kept it, nothing happened.
-- The first ESC empties the field and leaves it (as the user wants
-- it), the next one leaves the Intel Center as always. Filter buttons stay.
function statsUi.searchEscape()
    local S = statsUi.search
    local st = S.focused()
    if not st then return end
    pcall(function() st.input:SetText(FText("")) end)
    local hadText = st.typed ~= ""
    st.typed, st.seen, st.quiet = "", "", 0
    if hadText then
        st.page = 1
        S.refresh(st)
    end
    local library = try(function() return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end)
    if valid(library) then pcall(function() library:SetFocusToGameViewport() end) end
    -- after that ESC the next one did nothing: the
    -- field may clear the focus itself once it has handled ESC, after our
    -- call. The viewport gets it again a few frames later.
    S.refocusIn = 5
end
-- While a search field has the keyboard focus, the mod's keys (arrows,
-- Backspace, SPACE) belong to the typing
function statsUi.typing()
    return statsUi.search.focused() ~= nil
end
-- { root, nav = { {button, frame, label} }, page, side, scroll, pageIndex, data, pressed }

-- One sub-tab: a box with a thin outline, text in sentence case, like the
-- filters on MISSIONS. The outline is an outer border one unit wider.
local function navItem(row, index)
    local caption = t.subtabs[PAGES[index]]
    local game = gameWidget("subtab")
    if game then
        -- The game's own tab button: text before it is built, so its
        -- pre-construct picks it up; selection via SetIsSelected
        pcall(function() game.Text = FText(caption) end)
        pcall(function() game.bIsSelectable = true end)
        local slot = row:AddChildToHorizontalBox(game)
        pcall(function()
            slot:SetPadding({ Left = index == 1 and 0 or 6, Top = 0, Right = 0, Bottom = 0 })
            slot:SetVerticalAlignment(V_CENTER)
        end)
        local inner = try(function() return game.Button end)
        return { game = game, button = valid(inner) and inner or game, caption = caption }
    end
    local label = text(caption, 14, COLORS.label)
    local inner = new("Border")
    inner:SetBrushColor(COLORS.subtab)
    inner:SetPadding({ Left = 10, Top = 5, Right = 10, Bottom = 5 })
    inner:SetHorizontalAlignment(H_CENTER)
    inner:SetContent(label)
    inner:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    local outline = new("Border")
    outline:SetBrushColor(COLORS.outline)
    outline:SetPadding({ Left = 1, Top = 1, Right = 1, Bottom = 1 })
    outline:SetContent(inner)
    outline:SetVisibility(SELF_HIT_TEST_INVISIBLE)
    local button = new("Button")
    button:SetBackgroundColor(COLORS.clear) -- no button image, the box shows the state
    local slot = button:SetContent(sized(outline, SUBTAB_WIDTH, nil))
    pcall(function()
        slot:SetHorizontalAlignment(H_FILL)
        slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end)
    button:SetVisibility(VISIBLE)
    addColumn(row, button, index == 1 and 0 or 6)
    return { button = button, frame = inner, label = label }
end

local function paintNav()
    for index, item in ipairs(view.nav) do
        if item.game then
            if not valid(item.game) then return end
            local active = index == view.pageIndex
            if item.selected ~= active then
                item.selected = active
                pcall(function() item.game:SetIsSelected(active, true) end)
                -- the text again, in case the button was built before it was set
                pcall(function() item.game.ButtonTextBlock:SetText(FText(item.caption)) end)
            end
            goto continue
        end
        if not valid(item.frame) or not valid(item.label) then return end
        local active = index == view.pageIndex
        local hovered = not active and try(function() return item.button:IsHovered() end) == true
        item.frame:SetBrushColor(active and COLORS.subtabActive or (hovered and COLORS.subtabHover or COLORS.subtab))
        item.label:SetColorAndOpacity({ SpecifiedColor = (active or hovered) and COLORS.text or COLORS.label, ColorUseRule = 0 })
        ::continue::
    end
end

-- Pages without the page scroll box: they lay out their own scroll boxes
local FIXED = { history = true }
-- Pages in the page scroll box without the side column (Data, as a
-- fixed page it could be cut off at the bottom)
FIXED.noSide = { data = true }

-- Back: every click that changes what the pages show (page,
-- selected raid, kill, zone, hit, filters, chart switches) leaves the state
-- before it on a stack; Back (button, Backspace) returns to it, step by step,
-- with the page's scroll position.
local backNav = {}
do
backNav.stack = {}
local BACK_DEPTH = 50
backNav.generation = 0 -- an import or a reset makes the old states meaningless
local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = copy(item) end
    return out
end
local function viewStates()
    return { history = historyState, weapons = weaponsState, distance = distanceState, form = formState, loot = lootState }
end
local function serialize(value)
    if type(value) ~= "table" then return tostring(value) end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    local parts = {}
    for _, key in ipairs(keys) do
        local item = value[key]
        if item == nil then item = value[tonumber(key)] end
        parts[#parts + 1] = key .. "=" .. serialize(item)
    end
    return "{" .. table.concat(parts, ",") .. "}"
end
function backNav.snapshot()
    if not view then return nil end
    local states = {}
    for name, state in pairs(viewStates()) do states[name] = copy(state) end
    states.history.scrollToKill = nil
    local page = PAGES[view.pageIndex]
    return { pageIndex = view.pageIndex, states = states, key = serialize({ view.pageIndex, states }),
        generation = backNav.generation,
        scroll = not FIXED[page] and try(function() return view.scroll:GetScrollOffset() end) or nil }
end
-- After a click: keep the state before it, if the click changed something
function backNav.remember(before)
    if not before or not view or before.generation ~= backNav.generation then return end
    local now = backNav.snapshot()
    if now and now.key ~= before.key then
        backNav.stack[#backNav.stack + 1] = before
        if #backNav.stack > BACK_DEPTH then table.remove(backNav.stack, 1) end
    end
end
function backNav.goBack()
    local target = table.remove(backNav.stack)
    if not target or not view then return false end
    for name, state in pairs(viewStates()) do
        for key in pairs(state) do state[key] = nil end
        for key, value in pairs(target.states[name] or {}) do state[key] = copy(value) end
    end
    view.pageIndex = target.pageIndex
    render()
    if type(target.scroll) == "number" and target.scroll > 0 then
        pcall(function() view.scroll:SetScrollOffset(target.scroll) end)
        view.restoreScroll = { list = { { box = view.scroll, offset = target.scroll } }, frames = 4 }
    elseif not FIXED[PAGES[view.pageIndex]] then
        view.restoreScroll = nil -- back to where the page was: its top
        pcall(function() view.scroll:ScrollToStart() end)
    end
    return true
end

end

-- Where each page was scrolled when it was left: back from a raid
-- opened on Overall, Overall is where it was
local pageOffsets = {}

function render(keepScroll)
    local page = PAGES[view.pageIndex]
    local left = view.shownPage
    if left and left ~= page and not FIXED[left] then
        pageOffsets[left] = try(function() return view.scroll:GetScrollOffset() end)
    end
    -- Scroll places to keep: the page's and those inside the page, by name
    local saved = {}
    if keepScroll then
        saved.page = try(function() return view.scroll:GetScrollOffset() end)
        for name, box in pairs(innerScrolls) do
            if valid(box) then saved[name] = try(function() return box:GetScrollOffset() end) end
        end
    elseif left ~= page and not FIXED[page] then
        saved.page = pageOffsets[page]
    end
    view.shownPage = page
    clickables, itemTexts, innerScrolls, pageToggles = {}, {}, {}, {}
    statsUi.search.shown = {} -- the searched tables of the page add themselves
    local fixed = FIXED[page] == true
    view.page:ClearChildren()
    view.fixed:ClearChildren()
    if statsUi.raidmap then statsUi.raidmap.forget() end
    if statsUi.gearview then statsUi.gearview.forget() end
    -- no raids yet (first start, or after Reset): one note instead of empty
    -- pages; Data stays, to restore a backup
    local empty = page ~= "data" and #((view.data or {}).list or {}) == 0
    if empty then
        local slot = addRow(fixed and view.fixed or view.page, text(t.emptyStats, 15, COLORS.muted), 10, H_LEFT)
        if fixed then slot:SetPadding({ Left = LINE_TO_CONTENT, Top = 10, Right = 0, Bottom = 0 }) end
    else
        BUILDERS[page](fixed and view.fixed or view.page, view.data)
    end
    view.side:ClearChildren()
    pcall(function()
        view.scrollSize:SetVisibility(fixed and COLLAPSED or SELF_HIT_TEST_INVISIBLE)
        view.fixedSize:SetVisibility(fixed and SELF_HIT_TEST_INVISIBLE or COLLAPSED)
        view.sideFrame:SetVisibility((fixed or FIXED.noSide[page]) and COLLAPSED or SELF_HIT_TEST_INVISIBLE)
    end)
    if not fixed and not FIXED.noSide[page] and not empty then sideColumn(view.side, view.data, page) end
    -- a Reset waiting for its second click does not survive leaving the page
    if page ~= "data" then dataState.armedUntil, dataState.deleteArmed = nil, nil end
    paintNav()
    paintToggles()
    -- same place after sorting or selecting; again a frame later, when the new content has its size
    local restore = {}
    local function keep(box, offset)
        if valid(box) and type(offset) == "number" and offset > 0 then
            pcall(function() box:SetScrollOffset(offset) end)
            restore[#restore + 1] = { box = box, offset = offset }
        end
    end
    keep(view.scroll, saved.page)
    for name, box in pairs(innerScrolls) do keep(box, saved[name]) end
    view.restoreScroll = #restore > 0 and { list = restore, frames = keepScroll and 2 or 4 } or nil
    if not (type(saved.page) == "number" and saved.page > 0) then pcall(function() view.scroll:ScrollToStart() end) end
end

-- Builds the whole view.
-- Layout as on MISSIONS: sub-tabs in a row at the top, a thin line under
-- them, below the cream line and the content. All left-aligned; the cream
-- line is lined up with the headline once the layout exists (see frame()).
local function buildView(data)
    local subtabs = hbox()
    -- Back: a sub-tab button in front of the pages, dimmed while there is no way back
    local items = {}
    for index = 1, #PAGES do items[index] = navItem(subtabs, index) end
    -- Back: at the right end of the sub-tab row, apart from
    -- the pages (before them it read as a fifth sub-tab)
    local back
    do
        addColumn(subtabs, rect(COLORS.clear), 0, 1) -- fills the room up to the right end
        -- the sub-tab stayed black like an unselected tab and turned
        -- itself selected on every click; now the outlined button MISSIONS
        -- uses for Deploy and Deliver, not selectable, the sub-tab as fallback
        -- the small button showed only its "+" icon and turned red
        -- under the mouse; back to the sub-tab, but not selectable (it no
        -- longer turns green on a click) and never tinted
        local game, kind = gameWidget("subtab"), "sub-tab"
        if game then pcall(function() game.bIsSelectable = false end) end
        if game then
            pcall(function() game.Text = FText(t.back) end)
            pcall(function() game.ButtonTextBlock:SetText(FText(t.back)) end)
            -- a fixed background of its own, so it is found at once
            -- (the warm grey of the dividers, faint: no state colour)
            local plate = new("Border")
            plate:SetBrushColor({ R = 0.46, G = 0.45, B = 0.39, A = 0.45 })
            plate:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
            plate:SetContent(game)
            plate:SetVisibility(SELF_HIT_TEST_INVISIBLE)
            local slot = subtabs:AddChildToHorizontalBox(plate)
            pcall(function() slot:SetVerticalAlignment(V_CENTER) end)
            local inner = try(function() return game.Button end)
            local innermost = valid(inner) and try(function() return inner.Button end)
            if valid(innermost) then inner = innermost end
            back = { widget = game, button = valid(inner) and inner or game }
        else
            local button = bareButton(framed(text(t.back, 14, COLORS.label), COLORS.subtab, 6))
            addColumn(subtabs, sized(button, SUBTAB_WIDTH, nil), 0)
            back = { widget = button, button = button }
        end
        backNav.stack, backNav.generation = {}, backNav.generation + 1
    end

    local page = vbox()
    local scroll, gameScroll = makeScroll(page, true)

    local side = vbox()

    -- The page fills the height down to the bottom bar: fill slots from
    -- the root to the scroll box, no fixed height and no ScaleBox (0.13.0
    -- shrank the whole page with it, and its height was never measured)
    local columns = hbox()
    local scrollSize = sized(scroll, MAIN_WIDTH, nil)
    local scrollSlot = addColumn(columns, scrollSize)
    scrollSlot:SetVerticalAlignment(V_FILL)
    -- Pages with their own scroll boxes (Raid List): a plain box filling the height
    local fixed = vbox()
    local fixedSize = sized(fixed, HISTORY_WIDTH, nil)
    fixedSize:SetVisibility(COLLAPSED)
    local fixedSlot = addColumn(columns, fixedSize)
    fixedSlot:SetVerticalAlignment(V_FILL)
    local sideFrame = framed(side, COLORS.panel, 16)
    addColumn(columns, sized(sideFrame, SIDE_WIDTH, nil), GAP)

    local top = vbox()
    -- measured against MISSIONS (screenshots 19.12.): the sub-tabs
    -- 8 units further right and 10 higher, the lists 7 lower and 10 further
    -- left, and no line of our own under the sub-tabs (it ran over the whole
    -- width as a second line)
    addRow(top, sized(subtabs, HISTORY_WIDTH - 8, nil), 0, H_LEFT) -- as wide as the Raid List: Back ends with it
    addRow(top, sized(rect(COLORS.clear), nil, 1), 25)

    local below = hbox()
    if gameScroll then
        local columnsSlot = addColumn(below, columns) -- the scroll bar is the cream bar
        columnsSlot:SetVerticalAlignment(V_FILL)
    else
        local lineSlot = addColumn(below, sized(rect(COLORS.accent), BAR_WIDTH, nil)) -- cream bar
        lineSlot:SetVerticalAlignment(V_FILL)                               -- over the full height
        local columnsSlot = addColumn(below, columns, LINE_TO_CONTENT - BAR_WIDTH)
        columnsSlot:SetVerticalAlignment(V_FILL)
    end

    local whole = vbox()
    local topSlot = addRow(whole, top, 0)
    topSlot:SetPadding({ Left = LINE_TO_CONTENT + 8, Top = 0, Right = 0, Bottom = 0 })
    local belowSlot = addRow(whole, below, 14, H_LEFT)
    belowSlot:SetVerticalAlignment(V_FILL)
    belowSlot:SetSize({ SizeRule = 1, Value = 1 }) -- the rest of the height

    local root = new("Border")
    root:SetBrushColor(COLORS.clear)
    root:SetPadding({ Left = LEFT_INSET, Top = 0, Right = 40, Bottom = BOTTOM_ROOM })
    root:SetContent(whole)
    root:SetHorizontalAlignment(H_LEFT)
    root:SetVerticalAlignment(V_FILL)
    root:SetVisibility(SELF_HIT_TEST_INVISIBLE)

    view = { root = root, nav = items, page = page, side = side, scroll = scroll,
        scrollSize = scrollSize, sideFrame = sideFrame, fixed = fixed, fixedSize = fixedSize,
        pageIndex = 1, data = data, pressed = {}, back = back }
    if back then statsUi.giveTip(back.button, t.tipBack) end
    -- a tab of the laptop is built when it is shown
    -- (statsUi.frame); built here as well it cost a second build of about
    -- 0.3 s every time the laptop opened on another tab
    return root
end

------------------------------------------------------------------------------
-- Intel Center: find it, register the tab
------------------------------------------------------------------------------

local function isShown(widget)
    if not valid(widget) then return false end
    if (try(function() return widget:GetFullName() end) or ""):find("Default__", 1, true) then return false end
    return try(function() return widget:IsVisible() end) == true
end

local function findLaptop()
    for _, laptop in ipairs(FindAllOf("W_IRR_LaptopUI_C") or {}) do
        if isShown(laptop) and valid(try(function() return laptop.Content end)) then return laptop end
    end
end

-- The Intel Center's headline text: source of the game's font
local function headlineText(laptop)
    for _, path in ipairs({
        function() return laptop.W_IRR_Headline.HeadlineText end,
        function() return laptop.W_IRR_Headline.Headline end,
    }) do
        local block = try(path)
        if valid(block) and try(function() return block.Font end) then return block end
    end
end

local registered -- { tabs = tab list, address = its address, content = our UserWidget }
local attempted = {} -- tab lists already tried, by address: never try twice

local function findDescriptor(tabs, id)
    local found
    pcall(function()
        local descriptors = tabs.PreregisteredTabInfoArray
        for index = 1, #descriptors do
            local d = descriptors[index]
            if try(function() return d.TabId:ToString() end) == id then found = d end
        end
    end)
    return found
end

-- Parameters of the tab list's RegisterTab, read from the game: { {name, type}, ... }
local function registerTabParameters(tabs)
    local class = try(function() return tabs:GetClass() end)
    for _ = 1, 5 do
        if not valid(class) then return nil end
        local fn
        pcall(function()
            class:ForEachFunction(function(f)
                if f:GetFName():ToString() == "RegisterTab" then fn = f end
            end)
        end)
        if fn then
            local parameters = {}
            pcall(function()
                fn:ForEachProperty(function(p)
                    parameters[#parameters + 1] = { p:GetFName():ToString(), p:GetClass():GetFName():ToString() }
                end)
            end)
            return parameters
        end
        class = try(function() return class:GetSuperStruct() end)
    end
end

-- Value for a RegisterTab parameter after the descriptor
local function argumentFor(parameter, tabs)
    local name, kind = parameter[1], parameter[2]
    if kind == "IntProperty" then
        return try(function() return tabs:GetTabCount() end) or -1 -- position: after the last tab
    elseif kind == "BoolProperty" then
        return name:lower():find("select") == nil -- do not select the new tab on its own
    end
    return nil
end

-- A class the game can build for the tab's content: that of the headline widget
local function contentClass(laptop)
    local headline = try(function() return laptop.W_IRR_Headline end)
    local headlineClass = valid(headline) and try(function() return headline:GetClass() end)
    if valid(headlineClass) then return headlineClass end
end

-- RegisterTab with UPGRADES' descriptor, changed for the call and set back.
-- Returns ok, result of the call.
-- TabTooltip stays UPGRADES' own (empty, like all game tabs), but valid
local CHANGED = { "TabId", "TabText", "TabContentClass", "CreatedTabContentWidget" }
local function registerWithTemplate(tabs, template, tabContent, extra)
    local saved, savedText = {}, {}
    for _, field in ipairs(CHANGED) do
        saved[field] = try(function() return template[field] end)
        savedText[field] = try(function() return template[field]:ToString() end)
    end
    local ok, result = pcall(function()
        template.TabId = FName(TAB_ID)
        template.TabText = FText(t.tabTitle)
        template.TabContentClass = tabContent
        if saved.CreatedTabContentWidget ~= nil then template.CreatedTabContentWidget = nil end
        return tabs:RegisterTab(template, table.unpack(extra))
    end)
    for _, field in ipairs(CHANGED) do
        pcall(function() template[field] = saved[field] end)
    end
    -- If the saved values were views of the struct (not copies), put the text back by value
    for _, field in ipairs({ "TabId", "TabText" }) do
        local now = try(function() return template[field]:ToString() end)
        if savedText[field] and now ~= savedText[field] then
            pcall(function() template[field] = field == "TabId" and FName(savedText[field]) or FText(savedText[field]) end)
        end
    end
    return ok, result
end

local function registerTab(laptop, data)
    local tabs = try(function() return laptop.TabMenuWidget end)
    if not valid(tabs) then return false end
    local address = try(function() return tabs:GetAddress() end)
    if attempted[address] then return false end
    attempted[address] = true

    local template = findDescriptor(tabs, "Upgrades")
    local parameters = registerTabParameters(tabs)
    if not template or not parameters then
        log("Stats tab: not added (" .. (template and "signature unknown" or "no UPGRADES tab to copy") .. ")")
        return false
    end

    -- Arguments: the descriptor, then one value per further input parameter
    local extra = {}
    for index = 2, #parameters do
        local p = parameters[index]
        if p[1] ~= "ReturnValue" then
            local value = argumentFor(p, tabs)
            if value == nil then
                log("Stats tab: not added, no value for parameter " .. p[1] .. " (" .. p[2] .. ")")
                return false
            end
            extra[#extra + 1] = value
        end
    end

    local switcher = try(function() return tabs.TabSwitcher end)
    local tabContent = contentClass(laptop)
    if not valid(switcher) or not tabContent then
        log("Stats tab: not added (switcher " .. tostring(className(switcher)) .. ", content class " ..
            tostring(tabContent and "found" or "missing") .. ")")
        return false
    end

    fontSource = headlineText(laptop)
    local before = try(function() return tabs:GetTabCount() end)
    local ok, result = registerWithTemplate(tabs, template, tabContent, extra)
    local after = try(function() return tabs:GetTabCount() end)
    if not ok then log("Stats tab: not added (" .. tostring(result) .. ")") return false end
    if type(before) == "number" and type(after) == "number" and after <= before then
        log("Stats tab: not added (tab count unchanged)")
        return false
    end

    -- Our view as an extra page of the switcher, shown while STATS is active
    local tree = try(function() return laptop.WidgetTree end)
    owner = valid(tree) and tree or laptop
    laptopRef = laptop
    local root = buildView(data, false)
    local slot = switcher:AddChild(root)
    -- Fill the content area, so the view starts at the left like the game's pages
    pcall(function()
        slot:SetHorizontalAlignment(H_FILL)
        slot:SetVerticalAlignment(V_FILL)
    end)
    registered = { tabs = tabs, address = address, switcher = switcher, root = root,
        headline = fontSource or try(function() return laptop.W_IRR_Headline end), aligned = false }
    return true
end

-- The active tab's id. FNames ignore case and the game reports ours as
-- "stats" (an existing name entry), so ids are compared in lower case.
local function activeTab()
    if not registered or not valid(registered.tabs) then return nil end
    local id = try(function() return registered.tabs:GetActiveTabID():ToString() end)
    return type(id) == "string" and id:lower() or id
end
local OUR_TAB = TAB_ID:lower()

------------------------------------------------------------------------------
-- Public functions, called from main.lua
------------------------------------------------------------------------------

local loadData, textsNow, lastActive

function statsUi.setup(dataLoader, texts)
    loadData, textsNow = dataLoader, texts
end

-- The raids changed under the pages (import, reset): new data, no selection, no way back
reloadData = function()
    if not view then return end
    view.data = loadData()
    historyState.selected, historyState.count, historyState.kill, historyState.zone, historyState.taken = nil, nil, nil, nil, nil
    historyState.page = 1
    raidFilter.clear()
    weaponsState.weapon, weaponsState.zone = nil, nil
    backNav.stack, backNav.generation = {}, backNav.generation + 1
end

-- Backspace (main.lua): one step back, while the STATS page is shown
function statsUi.back()
    if not view or not valid(view.root) then return end
    local visible = (registered and activeTab() == OUR_TAB)
    if visible then backNav.goBack() end
end

-- Every 0.2 s: register the tab once the Intel Center is shown, reload the
-- data whenever the STATS tab is opened
-- 0.9.10 probed the MISSIONS page at runtime and crashed the game while
-- reading the filter's PreregisteredTabInfoArray (no further log line, crash
-- a few seconds later). Findings before the crash: the sub-tabs are a second
-- W_IRR_HorizontalTabList_C, the list a W_IRR_ScrollBox_C, the line a
-- W_IRR_Line_C. Further details come from the game files, not at runtime.

-- Whether the player left the Intel Center, asked while a replay
-- runs. The laptop itself stays "visible". Two signs, each used
-- only once it was seen on since Play: the mouse cursor (walking about, and
-- for some frames on every hotkey to another place, it is off) and the
-- game's ability behind the laptop (SGA_OpenLaptop_C, found anew every 0.4 s).
statsUi.leaving = {}
function statsUi.leftLaptop()
    local seen = statsUi.leaving
    local cursor = valid(laptopRef) and try(function() return laptopRef:GetOwningPlayer().bShowMouseCursor end)
    if cursor == true then seen.cursor = true elseif cursor == false and seen.cursor then return true end
    if statsUi.abilityOn == true then seen.ability = true elseif seen.ability then return true end
    if statsUi.noLaptop then return true end
end
function statsUi.checkAbility()
    if not (statsUi.raidmap and statsUi.raidmap.active()) then return end
    local on
    for _, ability in ipairs(FindAllOf("SGA_OpenLaptop_C") or {}) do
        if valid(ability) and not (try(function() return ability:GetFullName() end) or ""):find("Default__", 1, true) then
            on = on == true or try(function() return ability.bActive end) == true
        end
    end
    statsUi.abilityOn = on
end

function statsUi.tick()
    local laptop = findLaptop()
    statsUi.noLaptop = laptop == nil
    statsUi.checkAbility()
    if not laptop then
        lastActive = nil
        return
    end
    t = textsNow()
    local tabsAddress = try(function() return laptop.TabMenuWidget:GetAddress() end)
    if not registered or not valid(registered.tabs) or registered.address ~= tabsAddress then
        registered = nil
        if not attempted[tabsAddress] then
            local ok, problem = pcall(registerTab, laptop, nil) -- data when shown
            if not ok then
                view = nil
                log("Stats tab failed: " .. tostring(problem))
            end
        end
    end
end

-- Every frame while the view exists: hover and clicks of the navigation.
-- Lua cannot bind the buttons' OnClicked, so a click is a press followed by a release.
function statsUi.frame()
    local active = registered and valid(registered.tabs) and activeTab()
    if not view or not valid(view.root) then return end
    -- built (with fresh data) in the frame STATS becomes the active
    -- tab, not on the next tick (up to 0.4 s of an empty page)
    if registered then
        local shownNow = active == OUR_TAB
        if shownNow and not lastActive then
            view.data = loadData()
            render()
        end
        lastActive = shownNow
    end
    if #statsUi.search.shown > 0 then pcall(statsUi.search.poll) end
    -- the raid map plays on every frame while it is shown
    if statsUi.raidmap and statsUi.raidmap.state.playing then
        local left = statsUi.leftLaptop()
        if left then statsUi.raidmap.stop() end
    else statsUi.leaving = {} end
    if statsUi.gearview then
        local loaded, loadProblem = pcall(statsUi.gearview.frame)
        if not loaded then
            log("Loadout frame failed: " .. tostring(loadProblem))
            statsUi.gearview.forget()
        end
    end
    if statsUi.raidmap and statsUi.raidmap.active() then
        local played, playProblem = pcall(statsUi.raidmap.frame)
        if not played then
            log("Raid map frame failed: " .. tostring(playProblem))
            statsUi.raidmap.forget()
        end
    end
    if registered then
        if not valid(registered.switcher) or not valid(registered.root) then
            view, registered = nil, nil
            return
        end
        if activeTab() == OUR_TAB then
            local shown = try(function() return registered.switcher:GetActiveWidget():GetAddress() end)
            if shown ~= try(function() return registered.root:GetAddress() end) then
                registered.switcher:SetActiveWidget(registered.root)
            end
        end
    end
    for index, item in ipairs(view.nav) do
        -- A widget the game has destroyed must not be called
        local alive = valid(item.button) and (item.game and valid(item.game) or (valid(item.frame) and valid(item.label)))
        if not alive then
            view = nil
            return
        end
        local pressed = try(function() return item.button:IsPressed() end) == true
        if view.pressed[index] and not pressed and try(function() return item.button:IsHovered() end) then
            local before = backNav.snapshot()
            view.pageIndex = index
            render()
            backNav.remember(before)
        end
        view.pressed[index] = pressed
    end
    -- an armed Reset falls back to its plain caption after the 8 seconds
    if dataState.armedUntil and os.time() > dataState.armedUntil then
        dataState.armedUntil = nil
        if PAGES[view.pageIndex] == "data" then render(true) return end
    end
    if dataState.deleteArmed and os.time() > dataState.deleteArmed.untilTime then
        dataState.deleteArmed = nil
        if PAGES[view.pageIndex] == "data" then render(true) return end
    end
    -- Back
    local back = view.back
    if back and valid(back.button) then
        local pressed = try(function() return back.button:IsPressed() end) == true
        if back.pressed and not pressed and try(function() return back.button:IsHovered() end) then
            back.pressed = false
            pcall(function() if back.widget.bIsSelected then back.widget:SetIsSelected(false, true) end end)
            backNav.goBack()
            return
        end
        back.pressed = pressed
        -- never shown as selected, whatever the button does on a click
        if try(function() return back.widget.bIsSelected end) == true then
            pcall(function() back.widget:SetIsSelected(false, true) end)
        end
        local enabled = #backNav.stack > 0
        if back.enabled ~= enabled then
            back.enabled = enabled
            -- at 0.35 the whole button sank into the black
            -- and could not be found; now always fully drawn, grey (the divider
            -- colour) while there is no step back, else in the game's own colours
            -- no tint either way, the grey one made it black; the hover
            -- text says whether there is a step back
            pcall(function() back.widget:SetRenderOpacity(1) end)
            statsUi.giveTip(back.button, enabled and t.tipBack or t.tipBackNone)
        end
    end
    paintNav()
    paintToggles()

    -- Scroll position after a re-render
    local restore = view.restoreScroll
    if restore then
        restore.frames = restore.frames - 1
        for _, entry in ipairs(restore.list) do
            if valid(entry.box) then pcall(function() entry.box:SetScrollOffset(entry.offset) end) end
        end
        if restore.frames <= 0 then view.restoreScroll = nil end
    end

    -- A kill chosen on the kill distances: into the middle of its list
    if scrollRequest then
        local request = scrollRequest
        request.frame = request.frame + 1
        if not valid(request.box) or not valid(request.widget) then
            scrollRequest = nil
        else
            for _, at in ipairs(request.frames) do
                if request.frame == at then
                    -- ScrollWidgetIntoView(widget, animate, destination 2 = centre, padding)
                    local ok = pcall(function() request.box:ScrollWidgetIntoView(request.widget, false, 2, 0) end)
                end
            end
            if request.frame >= request.frames[#request.frames] then scrollRequest = nil end
        end
    end

    -- Texts of the game's list items, again for a few frames after building
    for _, entry in ipairs(itemTexts) do
        if entry.frames > 0 and valid(entry.item) then
            entry.frames = entry.frames - 1
            -- every frame at first, then every 10th, then they stay
            if entry.frames > 60 or entry.frames % 10 == 0 then applyItemTexts(entry) end
        end
    end

    -- Rows and paging buttons of the page. A click rebuilds the page (and
    -- this list), so the loop stops after it.
    local hoverSounded = false
    -- every button asked twice a frame cost 4 ms a frame on
    -- the map page (hundreds of buttons). Buttons under the mouse or held are
    -- asked every frame, the others in turn, a third of them a frame: the mouse
    -- is over a button before it can press it.
    local total = #clickables
    local slice = math.max(40, math.ceil(total / 3))
    statsUi.clickTurn = ((statsUi.clickTurn or 0) + slice) % math.max(1, total)
    for index, item in ipairs(clickables) do
        if not (item.wasHovered or item.wasPressed or (index - 1 - statsUi.clickTurn) % total < slice) then goto nextItem end
        if not valid(item.button) then
            clickables = {}
            break
        end
        local pressed, hovered = false, false
        for _, button in ipairs(item.buttons or { item.button }) do
            pressed = pressed or try(function() return button:IsPressed() end) == true
            local over = try(function() return button:IsHovered() end) == true
            if over and item.tip then
                item.tipped = item.tipped or {}
                if not item.tipped[button] then
                    item.tipped[button] = true
                    statsUi.giveTip(button, item.tip)
                end
            end
            hovered = hovered or over
        end
        local own = statsUi.ownButtons[item.button]
        -- not on the first frame: after a click the new row under the mouse is silent
        -- extra.onPress: the moment the button goes down (dragging on the raid map)
        if pressed and not item.wasPressed and item.onPress then pcall(item.onPress) end
        if own and hovered and item.seen and not item.wasHovered and not hoverSounded then
            hoverSounded = true -- one hover sound per frame
            statsUi.sound("hover")
        end
        item.wasHovered, item.seen = hovered, true
        if item.wasPressed and not pressed and hovered then
            item.wasPressed = false
            if own and not item.silent then statsUi.sound("click") end
            local before = backNav.snapshot()
            local focused = statsUi.hasFocus()
            item.onClick()
            backNav.remember(before)
            statsUi.keepFocus(focused)
            break
        end
        item.wasPressed = pressed
        if item.highlight then
            local colors = item.colors or { selected = COLORS.rowSelected, hover = COLORS.rowHover, idle = COLORS.clear }
            -- pressed like the game's buttons: the selected colour while held
            local color = (item.selected or (pressed and hovered)) and colors.selected or (hovered and colors.hover
                or (item.marked and COLORS.rowMarked or colors.idle))
            if color ~= item.painted then
                item.painted = color
                for _, light in ipairs(item.highlight) do
                    if valid(light) then pcall(function() light:SetColorAndOpacity(color) end) end
                end
            end
        end
        ::nextItem::
    end
end

-- Button sounds: our plain buttons sound like the game's.
-- The game's buttons (IRRBaseButtonWidget) take OnHoverSound and OnClickSound
-- from their AudioData (IRRAudioData, Wwise events); they play them
-- themselves, ours get the same events through
-- AkGameplayStatics.PostEventAtLocation (no callback parameter) at the player.
statsUi.ownButtons = setmetatable({}, { __mode = "k" })
function statsUi.sound(kind)
    if statsUi.soundsOff then return end
    -- looked up for every sound: an event kept in Lua may be unloaded by the game
    local sounds = {}
    do
        local source = statsUi.soundSource
        local data = valid(source) and try(function() return source.AudioData end)
        for _, key in ipairs({ "hover", "click" }) do
            local field = key == "hover" and "OnHoverSound" or "OnClickSound"
            local event = valid(data) and try(function() return data[field] end)
            if not valid(event) then
                event = try(function() return StaticFindObject(key == "hover"
                    and "/Game/Soundbanks/Events/Default_Work_Unit/UI/GUI_Hover.GUI_Hover"
                    or "/Game/Soundbanks/Events/Default_Work_Unit/UI/GUI_Confirm.GUI_Confirm") end)
            end
            sounds[key] = valid(event) and event or nil
        end
        sounds.statics = try(function() return StaticFindObject("/Script/AkAudio.Default__AkGameplayStatics") end)
        if not valid(sounds.statics) then statsUi.soundsOff = true return end
    end
    local event = sounds[kind]
    if not event or not valid(laptopRef) then return end
    local pawn = try(function() return laptopRef:GetOwningPlayerPawn() end)
    local at = valid(pawn) and try(function() return pawn:K2_GetActorLocation() end)
    local location = { X = at and at.X or 0, Y = at and at.Y or 0, Z = at and at.Z or 0 }
    local ok, problem = pcall(function()
        sounds.statics:PostEventAtLocation(event, location, { Pitch = 0, Yaw = 0, Roll = 0 }, laptopRef)
    end)
    if not ok then
        statsUi.soundsOff = true -- one failure, no more tries
        log("Stats sounds off: " .. tostring(problem))
    end
end

-- Keyboard focus: ESC sometimes did not close the laptop on the
-- STATS pages. If the laptop had the focus (or one of its widgets) before a
-- click and lost it with the rebuilt page, the laptop gets it back.
function statsUi.hasFocus()
    if not valid(laptopRef) then return nil end
    return try(function() return laptopRef:HasKeyboardFocus() end) == true
        or try(function() return laptopRef:HasFocusedDescendants() end) == true
end
function statsUi.keepFocus(before)
    if not valid(laptopRef) then return end
    local after = statsUi.hasFocus()
    if before and not after then pcall(function() laptopRef:SetFocus() end) end
    -- the laptop itself never has the focus ("before
    -- false"), ESC reaches it through the game's viewport. A click that left
    -- the focus in one of our widgets (the game's scroll box was focusable)
    -- kept ESC from the laptop: the focus goes back to the viewport.
    if not before and after then
        local library = try(function() return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end)
        if valid(library) then pcall(function() library:SetFocusToGameViewport() end) end
    end
end

-- The hover text of a widget: the game's W_OnHoverToolTip (the
-- inventory's tooltip) with the text in its Text block, else the engine's
-- plain tooltip text.
function statsUi.giveTip(widget, message)
    if not valid(widget) or type(message) ~= "string" or message == "" then return end
    local tip = not statsUi.plainTips and gameWidget("tooltip")
    local done = false
    if tip then
        done = pcall(function() tip.Text:SetText(FText(message)) end)
            and pcall(function() widget:SetToolTip(tip) end)
        pcall(function() tip:PlayAnimation(tip.ShowToolTip, 0, 1, 0, 1, false) end)
        if not done then statsUi.plainTips = true end
    end
    if not done then done = pcall(function() widget:SetToolTipText(FText(message)) end) end
end

-- From a weapon in the kill list to Weapon Stats of that raid (the one
-- selected in the Raid List), the weapon marked
openRaidWeapon = function(weapon)
    if not view or not view.data then return end
    weaponsState.scope, weaponsState.weapon, weaponsState.zone = "raid", weapon, nil
    for index, page in ipairs(PAGES) do
        if page == "weapons" then view.pageIndex = index end
    end
    render()
end

-- From a column of the kill distances to the Raid List: the raid selected
-- (and its list page shown), the kill marked on the body map
openRaidKill = function(raidIndex, killIndex)
    if not view or not view.data or not view.data.list[raidIndex] then return end
    local count = #view.data.list
    historyState.count = count -- no jump back to the newest raid
    raidFilter.clear() -- a filter could hide the raid
    if historyState.selected ~= raidIndex then weaponsState.weapon = nil end
    historyState.selected, historyState.kill = raidIndex, killIndex
    historyState.page = math.floor((count - raidIndex) / ROWS_PER_PAGE) + 1
    historyState.scrollToKill = true -- once, for this render
    for index, page in ipairs(PAGES) do
        if page == "history" then view.pageIndex = index end
    end
    render()
end

-- SPACE: play / pause the raid map while STATS shows it
function statsUi.playPause()
    if not view or not valid(view.root) then return end
    local visible = (registered and activeTab() == OUR_TAB)
    if visible and statsUi.raidmap and statsUi.raidmap.active() then statsUi.raidmap.togglePlay() end
end

function statsUi.turn(step)
    if not view or not valid(view.root) then return end
    local visible = (registered and activeTab() == OUR_TAB)
    if not visible then return end
    local before = backNav.snapshot()
    view.pageIndex = (view.pageIndex - 1 + step) % #PAGES + 1
    render()
    backNav.remember(before)
end

function statsUi.isRegistered() return registered ~= nil end
function statsUi.currentPage() return view and PAGES[view.pageIndex] end

function statsUi.forget()
    pageOffsets, backNav.stack = {}, {}
    dataState.message, dataState.file, dataState.armedUntil, dataState.deleteArmed = nil, nil, nil, nil
    view, registered, owner, fontSource, lastActive = nil, nil, nil, nil, nil
    laptopRef, gameClasses, clickables, itemTexts = nil, {}, {}, {}
    statsUi.soundSource = nil
    historyState.page, historyState.selected, historyState.count, historyState.kill = 1, nil, nil, nil
    raidFilter.clear()
    distanceState.hidden, distanceState.column, pageToggles = {}, nil, {}
    weaponsState.scope, weaponsState.zone, weaponsState.weapon, historyState.zone = "all", nil, nil, nil
    attempted = {}
end

return function(helpers)
    log, try, valid, className = helpers.log, helpers.try, helpers.valid, helpers.className
    silhouette = helpers.silhouette
    statsUi.raidmap = helpers.raidmap
    statsUi.gearview = helpers.gearview
    statsUi.searchLib = helpers.search
    return statsUi
end
