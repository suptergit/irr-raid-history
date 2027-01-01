--[[
Builds the strip on the game's raid summary (W_IRR_RaidSummary_C)
out of plain UMG widgets.

The strip sits in the gap between the headline ("Successful extraction") and
the game's row of raid values (Confirmed KIA, Time in raid, Loot value ...).
It only shows what the game does not: two body maps (hits taken, hits dealt),
damage dealt and taken, health healed, accuracy and the longest kill. Labels and values
copy the font and colour of the game's own raid values. Kill details are left
for a later screen in the hideout.

Placement: the headline (SuccessSwitcher) sits in its own
VerticalBox. The strip is added there below it, so the game's layout puts
it between headline and raid values and moves the headline up. Only if
that box is missing the older ways below are used.

Older placement:
  1. The strip is added to the closest CanvasPanel or Overlay that holds both
     the headline and the row of raid values. That panel lies inside the
     summary's ScaleBox, so the strip scales with the screen like the game's
     layout does.
  2. It starts hidden. As soon as the game's widgets have been laid out once,
     their cached geometry gives the gap: from the bottom of the headline to
     the top of the visible raid values. The strip is moved there. Until the
     first layout pass the geometry is NaN, which counts as "not ready".
  3. Inside the gap a ScaleBox shrinks the strip if the gap is smaller than
     the strip, so it never overlaps the game's values.

Body parts are drawn as tinted Image widgets on a CanvasPanel. An Image
without a texture draws a solid rectangle in its tint.
]]

local ui = {}

local log, try, valid, className

-- Body map geometry: x, y, width, height on a 120 x 190 grid.
-- Seen from behind, so the left arm is on the left.
local ZONES = {
    Head = { 45, 4, 30, 28 },
    Thorax = { 38, 36, 44, 42 },
    Stomach = { 40, 80, 40, 28 },
    LeftArm = { 18, 38, 18, 62 },
    RightArm = { 84, 38, 18, 62 },
    LeftLeg = { 40, 112, 18, 62 },
    RightLeg = { 62, 112, 18, 62 },
    LeftFoot = { 37, 177, 21, 10 },
    RightFoot = { 62, 177, 21, 10 },
}
local GRID_W, GRID_H = 120, 190
local MAP_SCALE = 1.15

local GAP_MARGIN = 16      -- space kept free above and below the strip, in layout units
-- summary polls (0.2 s each) to wait for the game's layout. The cached
-- geometry has been all zero on the summary since 0.13.0 (log "Layout
-- missing: size=0.0,0.0"), so waiting longer only delays the strip
local MAX_PLACE_TRIES = 2
local FALLBACK_HEIGHT = 200 -- strip height above the raid values when no gap is found
-- Without any layout (no geometry for 40 polls) the strip is
-- placed by alignment alone: centred, raised into the gap between the
-- headline and the raid values
-- Placed by alignment, measured on screenshots: raised 65 above the
-- centre without faction bars; each faction progress bar under the values
-- (up to 3) moves the game's layout up by 38 and narrows the gap between
-- headline and values by 40, so the strip's frame gets lower (it scales down)
-- 0.21.2, measured on the 0.21.1 screenshot (1 bar reported, but none shown):
-- the strip sat right on the headline's line, the game's values 430 below it.
-- Lowered by 87 and made 400 high for the larger soldiers.
local BLIND_WIDTH, BLIND_HEIGHT, BLIND_RAISE = 1820, 400, 16
local RAISE_PER_BAR, HEIGHT_PER_BAR = 38, 40
-- the strip hangs in the game's own layout. The 0.21.2 tree log
-- showed the headline (SuccessSwitcher) in a VerticalBox (VerticalBox_96),
-- centred in the headline's fill slot (Overlay_3) of VerticalBox_91, whose
-- next child holds the raid values. Added below the headline there, the
-- strip pushes the headline up and keeps above the values by itself.
-- STRIP_TOP 18 -> 120. On the 0.29.2 screenshot the strip sat 28
-- under the headline's line and 233 above the game's values; 102 more room
-- above centres it if its box stays put, and comes close if the box is
-- centred (the headline then rises by half of it)
local STRIP_WIDTH, STRIP_HEIGHT, STRIP_TOP = 2100, 370, 120
-- The room between the headline's box and the game's values, measured on
-- screenshots with 0 to 3 faction bars and two of a death (one unit is one
-- pixel at 1440p): every faction bar and the death details push the values up.
-- The box ends at the headline's line. The level bar is always there.
local ROOM = { height = 651, perBar = 84, death = 55, margin = 56 }

-- Colours are linear, as UMG expects
local function rgb(hex, alpha)
    local function channel(index)
        local c = tonumber(hex:sub(index, index + 1), 16) / 255
        return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
    end
    return { R = channel(1), G = channel(3), B = channel(5), A = alpha or 1 }
end

local COLORS = {
    zoneEmpty = rgb("3A3F38", 0.75),
    heat = { rgb("F5C4B3"), rgb("F0997B"), rgb("D85A30"), rgb("993C1D") },
    heatTextDark = rgb("4A1B0C"),
    heatTextLight = rgb("FAECE7"),
    danger = rgb("F09595"),
    good = rgb("8FCB9B"), -- above your average
}

local COLLAPSED, HIDDEN, HIT_TEST_INVISIBLE = 1, 2, 3
local H_LEFT, H_CENTER = 1, 2
local V_TOP, V_CENTER = 1, 2
local STRETCH_SCALE_TO_FIT, DIRECTION_DOWN_ONLY = 2, 1

------------------------------------------------------------------------------
-- Widget helpers
------------------------------------------------------------------------------

local classes = {}
local owner        -- the summary's widget tree, outer of everything we create
local labelStyle   -- TextBlock of the game whose look the labels copy
local valueStyle   -- TextBlock of the game whose look the values copy

local function new(kind)
    classes[kind] = classes[kind] or StaticFindObject("/Script/UMG." .. kind)
    local widget = StaticConstructObject(classes[kind], owner)
    assert(valid(widget), kind .. " could not be created")
    return widget
end

-- Text in the look of one of the game's text blocks. Font and colour are
-- passed on as the engine structs they are: a Lua table that mixed fields of
-- the font struct crashed the game inside UE4SS. Only the size may be
-- changed afterwards, on the block's own copy.
local function text(value, style, size, color)
    local block = new("TextBlock")
    block:SetText(FText(tostring(value)))
    if valid(style) then
        pcall(function() block:SetFont(style.Font) end)
        pcall(function() block:SetColorAndOpacity(style.ColorAndOpacity) end)
        pcall(function() block:SetShadowOffset(style.ShadowOffset) end)
        pcall(function() block:SetShadowColorAndOpacity(style.ShadowColorAndOpacity) end)
    end
    if size then
        pcall(function()
            local current = block.Font
            current.Size = size
            block:SetFont(current)
        end)
    end
    if color then block:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end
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

local function addRow(list, child, top, align)
    local slot = list:AddChildToVerticalBox(child)
    slot:SetPadding({ Left = 0, Top = top or 0, Right = 0, Bottom = 0 })
    slot:SetHorizontalAlignment(align or H_CENTER)
    return slot
end

local function addColumn(row, child, left)
    local slot = row:AddChildToHorizontalBox(child)
    slot:SetPadding({ Left = left or 0, Top = 0, Right = 0, Bottom = 0 })
    slot:SetVerticalAlignment(V_CENTER)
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
    return slot
end

------------------------------------------------------------------------------
-- Body map
------------------------------------------------------------------------------

local function heatColor(hits)
    return COLORS.heat[math.min(#COLORS.heat, math.ceil(hits / 2))]
end

-- The soldier (silhouette.lua); nil if its images are missing
local SILHOUETTE_SCALE, SILHOUETTE_SIDE = 0.96, 64 -- 75 % larger than at first (0.55)
local silhouette, zoneNames
local function soldier(counts)
    if not silhouette then return nil end
    local canvas, width, height = silhouette.build({
        new = new, label = function(value, size, color) return text(value, labelStyle, size, color) end,
        context = owner, counts = counts, scale = SILHOUETTE_SCALE, labelWidth = SILHOUETTE_SIDE, names = zoneNames,
        numberSize = 18, nameSize = 12,
        colors = {
            heat = COLORS.heat, empty = COLORS.zoneEmpty, outline = rgb("767464"), gap = rgb("141513"),
            gear = rgb("141513", 0.55), fatal = rgb("D3D3B3"), lead = rgb("767464", 0.8), dot = rgb("D3D3B3"),
            text = rgb("E9E4D4"), muted = rgb("7D7A6E"), danger = COLORS.danger, name = rgb("A9A597"),
        },
    })
    return canvas and sized(canvas, width, height) or nil
end

-- counts: hits per body part
local function bodyMap(scale, counts)
    local figure = soldier(counts)
    if figure then return figure end
    local canvas = new("CanvasPanel")
    canvas:SetVisibility(HIT_TEST_INVISIBLE)
    for part, zone in pairs(ZONES) do
        local x, y, w, h = zone[1] * scale, zone[2] * scale, zone[3] * scale, zone[4] * scale
        local hits = counts[part] or 0
        place(canvas, rect(hits > 0 and heatColor(hits) or COLORS.zoneEmpty), x, y, w, h)
        if hits > 0 then
            local color = hits > 4 and COLORS.heatTextLight or COLORS.heatTextDark
            place(canvas, text(hits, labelStyle, 10, color), x + w / 2, y + h / 2, nil, nil, true)
        end
    end
    return sized(canvas, GRID_W * scale, GRID_H * scale)
end

------------------------------------------------------------------------------
-- The strip
------------------------------------------------------------------------------

local function meters(value)
    return value and (string.format("%.0f", value) .. " m") or "–"
end

local function total(counts)
    local sum = 0
    for _, hits in pairs(counts) do sum = sum + hits end
    return sum
end

-- Label above, value below, like the game's raid values; optional small note under the value
local VALUE_SIZE, LABEL_SIZE, NOTE_SIZE = 34, 15, 13 -- 30, the game's size, 11
-- `value` may be a list of numbers with a note "HEAD · BODY · LIMBS": each
-- number then stands over its word
-- trend: { up, good } against your average, a small arrow beside the value
-- centred in its column like the game's raid
-- values below (CONFIRMED KIA …); H_LEFT for the old left-aligned look
local STAT_ALIGN = H_CENTER
local function stat(label, value, note, color, trend)
    local column = new("VerticalBox")
    column:SetVisibility(HIT_TEST_INVISIBLE)
    addRow(column, text(label, labelStyle, LABEL_SIZE), 0, STAT_ALIGN)
    if type(value) == "table" then
        local words = {}
        for word in tostring(note or ""):gmatch("[^·]+") do words[#words + 1] = word:match("^%s*(.-)%s*$") end
        local parts = new("HorizontalBox")
        parts:SetVisibility(HIT_TEST_INVISIBLE)
        -- no dots between the numbers (the game font set them on the
        -- baseline, 0.25.2): each number centred over its word, with a gap
        for index, part in ipairs(value) do
            local cell = new("VerticalBox")
            cell:SetVisibility(HIT_TEST_INVISIBLE)
            addRow(cell, text(part, valueStyle, VALUE_SIZE, color), 0, H_CENTER)
            if words[index] then addRow(cell, text(words[index], labelStyle, NOTE_SIZE), 2, H_CENTER) end
            local slot = addColumn(parts, cell, index > 1 and 16 or 0)
            slot:SetVerticalAlignment(V_TOP)
        end
        addRow(column, parts, 2, STAT_ALIGN)
        return column
    end
    if trend then
        local line = new("HorizontalBox")
        line:SetVisibility(HIT_TEST_INVISIBLE)
        addColumn(line, text(value, valueStyle, VALUE_SIZE, color), 0)
        -- an image: the game's font has no triangles
        local size = math.floor(VALUE_SIZE * 0.5)
        local picture = silhouette and silhouette.arrow and
            silhouette.arrow(new, owner, trend.flat and "flat" or trend.up,
                trend.flat and COLORS.label or (trend.good and COLORS.good or COLORS.danger))
        if picture then
            local arrow = addColumn(line, sized(picture, size, size), 8)
            arrow:SetVerticalAlignment(V_CENTER)
        end
        addRow(column, line, 2, STAT_ALIGN)
    else
        addRow(column, text(value, valueStyle, VALUE_SIZE, color), 2, STAT_ALIGN)
    end
    if note then addRow(column, text(note, labelStyle, NOTE_SIZE), 2, STAT_ALIGN) end
    return column
end

-- Whole number with thousands separator, e.g. 4213 -> "4,213"
local function number(value, separator)
    local digits = tostring(math.floor((value or 0) + 0.5))
    return (digits:reverse():gsub("(%d%d%d)", "%1" .. separator):reverse():gsub("^%" .. separator, ""))
end

local function duration(seconds)
    if not seconds then return "–" end
    seconds = math.floor(seconds + 0.5)
    return string.format("%d:%02d:%02d", seconds // 3600, seconds % 3600 // 60, seconds % 60)
end

local function mapColumn(counts, label)
    local column = new("VerticalBox")
    column:SetVisibility(HIT_TEST_INVISIBLE)
    addRow(column, bodyMap(MAP_SCALE, counts))
    addRow(column, text(label .. " · " .. total(counts), labelStyle, LABEL_SIZE), 6, H_CENTER)
    return column
end

-- Columns of stats with the same width, so the rows line up
local COLUMN_WIDTH = 235 -- 215, LIMBS ran into the next column
local function statRow(entries)
    local row = new("HorizontalBox")
    row:SetVisibility(HIT_TEST_INVISIBLE)
    for _, entry in ipairs(entries) do
        local slot = addColumn(row, sized(stat(entry[1], entry[2], entry[3], entry[4], entry[5]), COLUMN_WIDTH, nil), 0)
        slot:SetVerticalAlignment(V_TOP)
    end
    return row
end

-- Body maps on the left, then three rows of four values the game does not show:
--   hits per kill, damage taken, hits the armor caught (if any), health healed, accuracy
--   headshots, longest kill, kill shots (head · body · limbs), kills by faction
--   first contact, time in combat, distance, injuries, killed by (KIA only)
local function buildStrip(model, t)
    zoneNames = t.zoneShort
    local row = new("HorizontalBox")
    row:SetVisibility(HIT_TEST_INVISIBLE)
    addColumn(row, mapColumn(model.hitsTaken, t.hitsTaken))
    addColumn(row, mapColumn(model.hitsDealt, t.hitsDealt), 30)

    local numbers = new("VerticalBox")
    numbers:SetVisibility(HIT_TEST_INVISIBLE)
    -- "NEW RECORD" under a value that beat the player's personal best
    local record = model.newRecords or {}
    local function recordNote(key) return record[key] and t.newRecord or nil end
    local accuracyNote = string.format(t.hitsOfShots, model.hits, model.shots)
    if record.bestAccuracy then accuracyNote = accuracyNote .. " · " .. t.newRecord end

    -- medical items under the healing: "2 × Bandage" or "3 MEDICAL ITEMS"
    local medicalNote
    local used = model.medicalUsed or 0
    if used > 0 then
        local list = model.medical or {}
        if #list == 1 then
            medicalNote = string.format(t.medicalOne, used, (tostring(list[1].item):gsub("^ID_", ""):gsub("_", " ")))
        else
            medicalNote = used == 1 and t.medicalItem or string.format(t.medicalItems, used)
        end
    end
    local zones = model.killZones or {}
    local factions = model.factionList or {}
    local trends = model.trends or {} -- against your average, from main.lua
    local function factionName(name) return name == "?" and t.others or name end
    local factionValue, factionNote = "–", nil
    if factions[1] then
        factionValue = factionName(factions[1][1]) .. " " .. factions[1][2]
        local rest = {}
        for index = 2, math.min(4, #factions) do rest[#rest + 1] = factionName(factions[index][1]) .. " " .. factions[index][2] end
        if #rest > 0 then factionNote = table.concat(rest, " · ") end
    end
    -- a boss killed in this raid is named under the factions
    if model.bosses and next(model.bosses) then
        local names = {}
        for name, kills in pairs(model.bosses) do names[#names + 1] = name:upper() .. (kills > 1 and (" x" .. kills) or "") end
        table.sort(names)
        local boss = table.concat(names, ", ")
        if boss ~= "BOSS" then boss = string.format(t.bossNote or "BOSS %s", boss) end -- no name known
        factionNote = factionNote and (boss .. " · " .. factionNote) or boss
    end

    local function compact(list, count)
        local out = {}
        for index = 1, count do if list[index] then out[#out + 1] = list[index] end end
        return out
    end
    local accuracyTile = { t.accuracy, model.accuracy and (model.accuracy .. "%") or "–", accuracyNote, nil, trends.accuracy }
    -- only with hits caught; the wear of the pieces hit, 100 % = new
    local armorTile
    if model.armor and (model.armor.hits or 0) > 0 then
        local loss, full = 0, 0
        for _, piece in ipairs(model.armor.pieces or {}) do
            if piece.full and (piece.loss or 0) > 0 then loss, full = loss + piece.loss, full + piece.full end
        end
        armorTile = { t.armorHits, number(model.armor.hits, t.thousands),
            full > 0 and string.format(t.armorLoss, string.format("%.0f%%", loss / full * 100)) or nil }
    end
    local first = compact({
        -- hits per kill instead of the damage dealt (a head shot counts 315
        -- on an enemy with 100); health in percent, 100 points are a full one
        { t.hitsPerKill, #model.kills > 0 and string.format("%.2f", model.hits / #model.kills) or "–", recordNote("fewestHits"), nil, trends.hitsPerKill },
        { t.damageTaken, number(model.damageTaken, t.thousands) .. "%", nil, nil, trends.damageTaken },
        armorTile,
        { t.healed, number(model.healed, t.thousands) .. "%", medicalNote },
        accuracyTile,
    }, 5)
    local showFactions = #factions >= 2 or (model.bosses and next(model.bosses))
    -- five in the first row (with armour) and only three in the last
    -- (no faction tile, no death): Accuracy moves into the gap after Distance
    --
    local moveAccuracy = #first >= 5 and 3 + (showFactions and 1 or 0) + (model.death and 1 or 0) < 4
    if moveAccuracy then table.remove(first) end
    addRow(numbers, statRow(first), 0, H_LEFT)
    local injuries = { t.injuries, { model.bleedings or 0, model.fractures or 0 }, t.injuriesNote }
    addRow(numbers, statRow({
        { t.headshots, number(model.headshots, t.thousands),
            (model.hits or 0) > 0 and string.format(t.headshotRate, math.floor(model.headshots / model.hits * 100 + 0.5)) or nil,
            nil, trends.headshots },
        { t.longest, meters(model.longestKill), recordNote("longestKill"), nil, trends.longestKill },
        { t.killShots, { zones.head or 0, zones.body or 0, zones.limbs or 0 }, t.killShotsNote },
        -- only with kills of two factions or a boss (most maps have one faction)
        -- without it Injuries moves up into the gap
        showFactions and { t.killsByFaction, factionValue, factionNote } or injuries,
    }), 14, H_LEFT)
    local third = {
        { t.firstContact, duration(model.firstContact) },
        { t.combatTime, duration(model.combatTime) },
        { t.distance, string.format("%.1f km", (model.distance or 0) / 1000) },
        showFactions and injuries or nil,
    }
    if moveAccuracy then third[#third + 1] = accuracyTile end
    local death = model.death
    if death then
        local cause = ui.noKiller and ui.noKiller(death) -- a fall or bleeding: no shooter, no weapon
        local by = cause and t.causes[cause] or death.selfInflicted and t.selfInflicted or factionName(death.faction or "?")
        third[#third + 1] = { t.killedBy, by, not cause and (death.weapon or "?") .. (death.distance and string.format(" · %.0f m", death.distance) or "") or nil,
            COLORS.danger }
    end
    addRow(numbers, statRow(third), 14, H_LEFT)
    -- hideout resources, only with something collected
    if model.resources and ui.resources then
        local line = new("HorizontalBox")
        line:SetVisibility(HIT_TEST_INVISIBLE)
        for _, entry in ipairs(model.resources) do
            local cell = new("HorizontalBox")
            cell:SetVisibility(HIT_TEST_INVISIBLE)
            addColumn(cell, ui.resources.icon(new, rgb, entry.kind, 32))
            addColumn(cell, text("+" .. number(entry.n, t.thousands), valueStyle, 24), 8)
            addColumn(cell, text(ui.resources.name(entry.kind), labelStyle, 12), 8)
            local holder = new("VerticalBox")
            holder:SetVisibility(HIT_TEST_INVISIBLE)
            addRow(holder, cell, 0, H_CENTER)
            addColumn(line, sized(holder, COLUMN_WIDTH, nil))
        end
        addRow(numbers, line, 16, H_LEFT)
    end
    addColumn(row, numbers, 60)
    return row
end

------------------------------------------------------------------------------
-- Finding the game's layout
------------------------------------------------------------------------------

local function parentOf(widget)
    return try(function() return widget:GetParent() end)
end

-- The game's raid value fields (Raid time, Loot value, Kills, ... Lethal hit)
local VALUE_FIELDS = { "W_IRR_RaidSummaryItem" }
for index = 1, 6 do VALUE_FIELDS[#VALUE_FIELDS + 1] = "W_IRR_RaidSummaryItem_" .. index end

local function valueItems(summary)
    local items = {}
    for _, key in ipairs(VALUE_FIELDS) do
        local item = try(function() return summary[key] end)
        if valid(item) then items[#items + 1] = item end
    end
    return items
end

local function isAncestor(ancestor, widget)
    local key = try(function() return ancestor:GetAddress() end)
    for _ = 1, 20 do
        widget = parentOf(widget)
        if not valid(widget) then return false end
        if try(function() return widget:GetAddress() end) == key then return true end
    end
    return false
end

-- Closest CanvasPanel or Overlay above a raid value that also holds the headline
local function containerFor(item, headline)
    local widget = item
    for _ = 1, 12 do
        widget = parentOf(widget)
        if not valid(widget) then return nil end
        local kind = className(widget)
        if (kind == "CanvasPanel" or kind == "Overlay") and (not valid(headline) or isAncestor(widget, headline)) then
            return widget
        end
    end
end

local slate
local function geometryLibrary()
    slate = slate or StaticFindObject("/Script/UMG.Default__SlateBlueprintLibrary")
    return slate
end

-- A real, finite number. Before the first layout pass the cached geometry
-- gives NaN, and every comparison with NaN is false (0.7.0 placed the strip
-- at 0,0 with NaN size because of that).
local function finite(value)
    return type(value) == "number" and value == value and value > -1e7 and value < 1e7
end

-- Top-left corner and size of a widget in the local space of another one
local function boxIn(widget, space)
    local library = geometryLibrary()
    local geometry = widget:GetCachedGeometry()
    local size = library:GetLocalSize(geometry)
    local spaceGeometry = space:GetCachedGeometry()
    local topLeft = library:AbsoluteToLocal(spaceGeometry, library:LocalToAbsolute(geometry, { X = 0, Y = 0 }))
    local bottomRight = library:AbsoluteToLocal(spaceGeometry, library:LocalToAbsolute(geometry, { X = size.X, Y = size.Y }))
    local box = { x = topLeft.X, y = topLeft.Y, w = bottomRight.X - topLeft.X, h = bottomRight.Y - topLeft.Y }
    for _, value in pairs(box) do
        if not finite(value) then return nil end
    end
    return box
end

-- Bounding box of the visible raid values: the row of numbers to keep clear of.
-- Collapsed values (the death details after an extraction) have no size and are skipped.
local function valueBounds(items, container)
    local left, top, right, bottom
    for _, item in ipairs(items) do
        local visibility = try(function() return item:GetVisibility() end)
        local box = (visibility ~= COLLAPSED and visibility ~= HIDDEN) and boxIn(item, container) or nil
        if box and box.w > 1 and box.h > 1 then
            left = math.min(left or box.x, box.x)
            top = math.min(top or box.y, box.y)
            right = math.max(right or (box.x + box.w), box.x + box.w)
            bottom = math.max(bottom or (box.y + box.h), box.y + box.h)
        end
    end
    if not left then return nil end
    return { x = left, y = top, w = right - left, h = bottom - top }
end

------------------------------------------------------------------------------
-- Show, place, toggle
------------------------------------------------------------------------------

local state  -- { strip, slot, container, kind, row, headline, tries, placed }
local reserved -- empty room of the strip's size, from the summary's first frame

function ui.forget()
    state, owner, labelStyle, valueStyle, reserved = nil, nil, nil, nil, nil
end

-- The strip's room, taken away in the same frame the strip comes
local function dropReserved()
    if reserved and valid(reserved) then pcall(function() reserved:RemoveFromParent() end) end
    reserved = nil
end

-- The strip fades in over FADE_FRAMES frames (about 0.3 s at 60 fps),
-- easing out; ui.fade runs every frame
local FADE_FRAMES = 18
local function startFade(s)
    s.fade = 0
    pcall(function() s.strip:SetRenderOpacity(0) end)
end

function ui.fade()
    local s = state
    if not s or not (s.fade or s.move) then return end
    if not valid(s.strip) then s.fade, s.move = nil, nil; return end
    if s.move then ui.glide(s) end
    if not s.fade then return end
    s.fade = s.fade + 1
    local x = math.min(1, s.fade / FADE_FRAMES)
    pcall(function() s.strip:SetRenderOpacity(1 - (1 - x) ^ 2) end)
    if x >= 1 then s.fade = nil end
end

-- Where the strip goes: centred between the headline's line and the game's
-- values, never lower than STRIP_TOP. Less room first takes the empty space
-- above and below, only then the strip shrinks.
function ui.room(bars, dead)
    local free = ROOM.height - ROOM.perBar * bars - (dead and ROOM.death or 0)
    local height = math.min(STRIP_HEIGHT, free - ROOM.margin)
    return math.min(STRIP_TOP, math.floor((free - height) / 2)), height
end

local function setRoom(s, top, height)
    s.top, s.height = top, height
    pcall(function() s.strip:SetHeightOverride(height) end)
    pcall(function() s.slot:SetPadding({ Left = 0, Top = top, Right = 0, Bottom = 0 }) end)
end

-- One frame on the way to a new place, when a bar came after the strip
local GLIDE_FRAMES = 12
function ui.glide(s)
    local m = s.move
    m.step = m.step + 1
    local x = 1 - (1 - math.min(1, m.step / GLIDE_FRAMES)) ^ 2
    setRoom(s, m.fromTop + (m.top - m.fromTop) * x, m.fromHeight + (m.height - m.fromHeight) * x)
    if m.step >= GLIDE_FRAMES then s.move = nil end
end

-- Keeps the strip's room free under the headline from the summary's first
-- frames on. The strip itself needs a few frames more (raid values, images);
-- without this the headline stood in the middle and then slid up.
-- true: done (room kept, or nothing to keep), false: try again next frame
function ui.reserve(summary)
    if state or (reserved and valid(reserved)) then return true end
    local tree = try(function() return summary.WidgetTree end)
    if not valid(try(function() return tree.RootWidget end)) then return false end
    local headline = try(function() return summary.SuccessSwitcher end)
    local headBox = valid(headline) and parentOf(headline)
    if not (valid(headBox) and className(headBox) == "VerticalBox") then return true end
    owner = tree
    pcall(function()
        local room = sized(new("Spacer"), STRIP_WIDTH, STRIP_HEIGHT)
        room:SetVisibility(HIDDEN) -- takes its room, shows nothing
        local slot = headBox:AddChildToVerticalBox(room)
        slot:SetHorizontalAlignment(H_CENTER)
        slot:SetPadding({ Left = 0, Top = STRIP_TOP, Right = 0, Bottom = 0 })
        reserved = room
    end)
    return true
end

-- `waited`: polls since the summary opened; they count for the placement
function ui.show(summary, model, t, waited)
    -- Widgets inside a user widget belong to its WidgetTree
    local tree = try(function() return summary.WidgetTree end)
    owner = valid(tree) and tree or summary
    labelStyle = try(function() return summary.W_IRR_RaidSummaryItem.Title end)
    valueStyle = try(function() return summary.W_IRR_RaidSummaryItem.Value end)

    local items = valueItems(summary)
    local headline = try(function() return summary.SuccessSwitcher end)
    local container = items[1] and containerFor(items[1], headline)
    if not valid(container) then
        log("Report not attached: no panel holds the headline and the raid values")
        dropReserved()
        return false
    end

    -- In the game's layout: below the headline, in its VerticalBox
    local headBox = valid(headline) and parentOf(headline)
    if valid(headBox) and className(headBox) == "VerticalBox" then
        local strip
        local ok, problem = pcall(function()
            local fit = new("ScaleBox")
            fit:SetStretch(STRETCH_SCALE_TO_FIT)
            fit:SetStretchDirection(DIRECTION_DOWN_ONLY)
            fit:SetContent(buildStrip(model, t))
            strip = sized(fit, STRIP_WIDTH, STRIP_HEIGHT)
            -- hidden until ui.update has set its height for the faction
            -- bars; shown at once it jumped into the middle a moment later.
            -- Collapsed would not take its room, Hidden does: the game's layout
            -- stays put while it waits.
            strip:SetVisibility(HIDDEN)
            local slot = headBox:AddChildToVerticalBox(strip)
            slot:SetHorizontalAlignment(H_CENTER)
            slot:SetPadding({ Left = 0, Top = STRIP_TOP, Right = 0, Bottom = 0 })
            dropReserved() -- same frame: the layout does not move
            -- not "placed" yet: ui.update lowers it for the faction bars
            state = { strip = strip, slot = slot, container = headBox, kind = "VerticalBox", summary = summary,
                items = items, headline = headline, tries = waited or 0, placed = false, dead = model.death ~= nil }
        end)
        if ok then
            log("Report placed under the headline")
            log("Report shown: " .. #model.kills .. " kills, " .. model.hits .. " hits, " .. model.shots .. " shots")
            return true
        end
        log("Report could not join the headline's box: " .. tostring(problem) .. ", placing it blind")
        -- a strip already added must not stay beside the blind one
        if strip then pcall(function() strip:RemoveFromParent() end) end
        state = nil
    end
    dropReserved()
    local fit = new("ScaleBox")
    fit:SetStretch(STRETCH_SCALE_TO_FIT)
    fit:SetStretchDirection(DIRECTION_DOWN_ONLY) -- only ever shrink
    fit:SetContent(buildStrip(model, t))
    local strip = sized(fit, 10, 10) -- real size is set when placed
    strip:SetVisibility(HIDDEN)      -- until the gap is known

    local kind = className(container)
    local slot = kind == "CanvasPanel" and container:AddChildToCanvas(strip) or container:AddChildToOverlay(strip)
    if kind == "CanvasPanel" then
        slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
        slot:SetAlignment({ X = 0, Y = 0 })
        slot:SetZOrder(100)
    else
        slot:SetHorizontalAlignment(H_LEFT)
        slot:SetVerticalAlignment(V_TOP)
    end
    state = { strip = strip, slot = slot, container = container, kind = kind, summary = summary,
        items = items, headline = headline, tries = waited or 0, placed = false }
    log("Report shown: " .. #model.kills .. " kills, " .. model.hits .. " hits, " .. model.shots .. " shots")
    return true
end

local function moveTo(box)
    local s = state
    s.strip:SetWidthOverride(box.w)
    s.strip:SetHeightOverride(box.h)
    if s.kind == "CanvasPanel" then
        s.slot:SetPosition({ X = box.x, Y = box.y })
        s.slot:SetSize({ X = box.w, Y = box.h })
    else
        s.slot:SetPadding({ Left = box.x, Top = box.y, Right = 0, Bottom = 0 })
    end
    startFade(s)
    s.strip:SetVisibility(HIT_TEST_INVISIBLE)
    s.placed = true
end

-- Placement without geometry: centred in the container, raised into the gap
-- Number of faction progress bars shown (0 to 3): the visible bars in
-- FactionProgressBox, read one by one (no array of the game's widgets). The
-- level bar (W_IRR_RaidSummaryLevel_C) lies in the same box and does not count
local function factionBars(summary)
    local box = try(function() return summary.FactionProgressBox end)
    if not valid(box) then return 0 end
    local visibility = try(function() return box:GetVisibility() end)
    if visibility == COLLAPSED or visibility == HIDDEN then return 0 end
    local children = try(function() return box:GetChildrenCount() end) or 0
    local shown = 0
    for index = 0, math.min(children, 6) - 1 do
        local child = try(function() return box:GetChildAt(index) end)
        local childVisibility = valid(child) and try(function() return child:GetVisibility() end)
        if valid(child) and className(child) == "W_IRR_RaidSummaryFactionItem_C" and childVisibility ~= COLLAPSED and childVisibility ~= HIDDEN then shown = shown + 1 end
    end
    return math.min(shown, 3)
end

local function placeBlind()
    local s = state
    local bars = factionBars(s.summary)
    s.raise = BLIND_RAISE + RAISE_PER_BAR * bars
    local height = BLIND_HEIGHT - HEIGHT_PER_BAR * bars
    s.strip:SetWidthOverride(BLIND_WIDTH)
    s.strip:SetHeightOverride(height)
    if s.kind == "CanvasPanel" then
        s.slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
        s.slot:SetAlignment({ X = 0.5, Y = 0.5 })
        s.slot:SetPosition({ X = 0, Y = -s.raise })
        s.slot:SetSize({ X = BLIND_WIDTH, Y = height })
    else
        s.slot:SetHorizontalAlignment(H_CENTER)
        s.slot:SetVerticalAlignment(V_CENTER)
        s.slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 2 * s.raise })
    end
    startFade(s)
    s.strip:SetVisibility(HIT_TEST_INVISIBLE)
    s.placed = true
end

-- Called with every summary poll. `summary`: the summary found in this poll;
-- the bars are only read from it, never from a widget kept since the last one
function ui.update(summary)
    local s = state
    if not s or not valid(s.strip) then return end
    if s.placed then
        -- the game may show its faction bars after the strip: follow them
        if s.kind ~= "VerticalBox" or not valid(summary) then return end
        if try(function() return summary:GetAddress() end) ~= s.address then return end
        local bars = factionBars(summary)
        if bars == s.bars then return end
        log("Report moved: " .. s.bars .. " -> " .. bars .. " faction bars")
        s.bars = bars
        local top, height = ui.room(bars, s.dead)
        s.move = { step = 0, fromTop = s.top, fromHeight = s.height, top = top, height = height }
        return
    end
    s.tries = s.tries + 1
    -- In the headline's box the game lays the strip out; the
    -- faction bars under the values take height from the headline's fill
    -- slot, so the strip gets lower for each, once they are shown
    if s.kind == "VerticalBox" then
        if s.tries < MAX_PLACE_TRIES then return end
        s.bars = factionBars(s.summary)
        s.address = try(function() return s.summary:GetAddress() end)
        setRoom(s, ui.room(s.bars, s.dead))
        log("Report placed: " .. s.bars .. " faction bars" .. (s.dead and ", death details" or ""))
        startFade(s)
        pcall(function() s.strip:SetVisibility(HIT_TEST_INVISIBLE) end)
        s.placed = true
        return
    end

    local ok, gap = pcall(function()
        local row = valueBounds(s.items, s.container)
        if not row then return nil end -- not laid out yet
        local top
        if valid(s.headline) then
            local headline = boxIn(s.headline, s.container)
            if headline and headline.h > 1 and headline.y + headline.h < row.y then top = headline.y + headline.h end
        end
        return { x = row.x, w = row.w, rowY = row.y, top = top }
    end)
    if not ok then log("Layout read failed: " .. tostring(gap)) end

    if ok and gap then
        local box
        if gap.top and gap.rowY - gap.top - 2 * GAP_MARGIN >= 40 then
            box = { x = gap.x, y = gap.top + GAP_MARGIN, w = gap.w, h = gap.rowY - gap.top - 2 * GAP_MARGIN }
        else
            -- No usable headline: a fixed band right above the raid values
            local height = math.min(FALLBACK_HEIGHT, math.max(40, gap.rowY - GAP_MARGIN))
            box = { x = gap.x, y = math.max(0, gap.rowY - height - GAP_MARGIN), w = gap.w, h = height }
        end
        moveTo(box)
    elseif s.tries >= MAX_PLACE_TRIES then
        -- The game never reported a layout: place it by alignment
        local placed, problem = pcall(placeBlind)
        s.placed = true
        if not placed then log("Report not placed: " .. tostring(problem)) end
    end
end

return function(helpers)
    log, try, valid, className = helpers.log, helpers.try, helpers.valid, helpers.className
    silhouette = helpers.silhouette
    return ui
end
