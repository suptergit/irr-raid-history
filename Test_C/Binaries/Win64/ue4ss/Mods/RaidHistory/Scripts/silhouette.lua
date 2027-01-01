--[[
  Soldier silhouette of the body maps, used by the summary strip and
  the STATS pages.

  The game has no body silhouette of its own, so the mod brings white PNGs in
  images/ (drawn by tools/make-silhouette.py): one per zone, a frame per zone
  for the kill shot, the outline, the base that shows through as the gap
  between zones, and the lines of the gear. They are loaded once with
  KismetRenderingLibrary.ImportFileAsTexture2D and tinted like the old boxes.

  Front view: the soldier's right side is on the left. The numbers stand
  outside the figure on leader lines.

  If an image cannot be loaded, build() returns nil and the caller draws the
  old boxes.
]]

local silhouette = {}
local log, try, valid, dir

local FRAME_W, FRAME_H = 200, 400
-- Drawn from the bottom up, as the images were cut (tools/make-silhouette.py)
local ZONES = { "Stomach", "Head", "Thorax", "RightLeg", "LeftLeg", "RightFoot", "LeftFoot", "RightArm", "LeftArm" }
-- Anchor on the figure (frame units) and the side of the number
-- spread out so the labels keep apart: at least 58 units on each side
local LEADERS = {
    Head = { 86, 30, -1 }, RightArm = { 55, 170, -1 }, RightLeg = { 80, 290, -1 }, RightFoot = { 76, 374, -1 },
    Thorax = { 118, 112, 1 }, Stomach = { 118, 172, 1 }, LeftArm = { 152, 230, 1 }, LeftLeg = { 120, 300, 1 },
    LeftFoot = { 124, 374, 1 },
}
-- Click areas on the figure (frame units: x, y, width, height), for a click
-- on a zone. Later zones lie on top: the arms on the thorax.
local AREAS = {
    { "Head", 79, 8, 42, 64 }, { "Thorax", 62, 72, 76, 78 }, { "Stomach", 62, 150, 76, 46 },
    { "RightLeg", 60, 196, 40, 166 }, { "LeftLeg", 100, 196, 40, 166 },
    { "RightFoot", 56, 362, 42, 24 }, { "LeftFoot", 102, 362, 42, 24 },
    { "RightArm", 38, 80, 27, 73 }, { "RightArm", 28, 153, 32, 90 }, -- shorter arms
    { "LeftArm", 135, 80, 27, 73 }, { "LeftArm", 140, 153, 32, 90 },
}
local LINE_END = 8           -- leader lines end 8 units inside the frame
local DOT = 4
local HIT_TEST_INVISIBLE, SELF_HIT_TEST_INVISIBLE = 3, 4
local H_RIGHT, H_LEFT = 3, 1

local textures, failed = {}, false

-- kept images are asked for their name as well before they are used:
-- the engine may have collected one and put another object in its place
local function same(entry)
    return entry and valid(entry.texture) and try(function() return entry.texture:GetFullName() end) == entry.name
end
local function kept(texture)
    return { texture = texture, name = try(function() return texture:GetFullName() end) }
end

local function names()
    local list = { "outline", "base", "gear" }
    for _, zone in ipairs(ZONES) do
        list[#list + 1] = "zone_" .. zone
        list[#list + 1] = "fatal_" .. zone
    end
    return list
end

-- All textures, or nil. Textures the engine has collected are loaded again.
local function load(context)
    if failed then return nil end
    local library
    local found = {}
    for _, name in ipairs(names()) do
        if not same(textures[name]) then
            library = library or try(function() return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end)
            local path = dir .. name .. ".png"
            local texture = valid(library) and try(function() return library:ImportFileAsTexture2D(context, path) end)
            if not valid(texture) then
                failed = true
                log("Silhouette image could not be loaded (" .. name .. ".png), body maps stay boxes")
                return nil
            end
            textures[name] = kept(texture)
        end
        found[name] = textures[name].texture
    end
    return found
end

-- Loads up to `count` missing images; true while there are more to load
-- (all 21 at once were a hitch on the raid summary)
function silhouette.prepare(context, count)
    local library
    for _, name in ipairs(names()) do
        if failed then return false end
        if not same(textures[name]) then
            if count == 0 then return true end
            count = count - 1
            library = library or try(function() return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end)
            local texture = valid(library) and try(function() return library:ImportFileAsTexture2D(context, dir .. name .. ".png") end)
            if not valid(texture) then return false end -- build() tries again and says so
            textures[name] = kept(texture)
        end
    end
    return false
end

local function heat(colors, hits)
    return colors.heat[math.min(#colors.heat, math.ceil(hits / 2))]
end

local function place(canvas, child, x, y, width, height, alignX, alignY)
    local slot = canvas:AddChildToCanvas(child)
    if alignX then
        slot:SetAlignment({ X = alignX, Y = alignY or 0.5 })
        slot:SetAutoSize(true)
    else
        slot:SetSize({ X = width, Y = height })
    end
    slot:SetPosition({ X = x, Y = y })
    return slot
end

--[[
  options:
    new(kind)                   creates a UMG widget
    label(value, size, color)   creates a text in the caller's font
    context                     an object of the world (for the texture import)
    counts, fatal               hits per zone, zone of the kill shot (or nil)
    scale                       pixels per frame unit
    labelWidth                  room for the numbers on each side, in pixels
    names                       short zone names, or nil for numbers only
    numberSize, nameSize        text sizes (13 and 9)
    colors                      heat, empty, outline, gap, gear, fatal, lead, dot, text, muted, danger, name
    button(content)             optional: makes the zones clickable (a button without padding)
  Returns the canvas, its size and, with `button`, per zone { buttons = {...},
  frame = image } for the caller's click polling (the frame shows hover and
  selection); nil when the images are missing.
]]
function silhouette.build(o)
    local tex = load(o.context)
    if not tex then return nil end
    local s, side, c = o.scale, o.labelWidth, o.colors
    local figureW, height = FRAME_W * s, FRAME_H * s
    local width = figureW + 2 * side
    local canvas = o.new("CanvasPanel")
    -- HitTestInvisible would hide the zone buttons inside from the mouse as
    -- well; with buttons the canvas lets them through
    canvas:SetVisibility(o.button and SELF_HIT_TEST_INVISIBLE or HIT_TEST_INVISIBLE)

    local function image(name, color)
        local picture = o.new("Image")
        picture:SetBrushFromTexture(tex[name], false)
        picture:SetColorAndOpacity(color)
        picture:SetVisibility(HIT_TEST_INVISIBLE)
        place(canvas, picture, side, 0, figureW, height)
    end
    local function bar(color, x, y, w, h)
        local block = o.new("Image")
        block:SetColorAndOpacity(color)
        block:SetVisibility(HIT_TEST_INVISIBLE)
        place(canvas, block, x, y, w, h)
    end

    image("outline", c.outline)
    image("base", c.gap)
    for _, zone in ipairs(ZONES) do
        local hits = o.counts[zone] or 0
        image("zone_" .. zone, hits > 0 and heat(c, hits) or c.empty)
    end
    image("gear", c.gear)
    if o.fatal and tex["fatal_" .. o.fatal] then image("fatal_" .. o.fatal, c.fatal) end
    -- frames for hover and selection, clear until the caller paints them
    local zones = o.button and {} or nil
    if zones then
        for _, zone in ipairs(ZONES) do
            local picture = o.new("Image")
            picture:SetBrushFromTexture(tex["fatal_" .. zone], false)
            picture:SetColorAndOpacity(c.clear)
            picture:SetVisibility(HIT_TEST_INVISIBLE)
            place(canvas, picture, side, 0, figureW, height)
            zones[zone] = { buttons = {}, frame = picture }
        end
    end

    for zone, leader in pairs(LEADERS) do
        local hits = o.counts[zone] or 0
        local fatal = zone == o.fatal
        local ax, ay, dir_ = side + leader[1] * s, math.floor(leader[2] * s + 0.5), leader[3]
        local edge = dir_ < 0 and side + LINE_END * s or side + (FRAME_W - LINE_END) * s
        bar(c.lead, math.min(ax, edge), ay, math.abs(edge - ax), 1)
        bar(fatal and c.danger or c.dot, ax - DOT / 2, ay - DOT / 2 + 0.5, DOT, DOT)

        local stack = o.new("VerticalBox")
        stack:SetVisibility(HIT_TEST_INVISIBLE)
        local align = dir_ < 0 and H_RIGHT or H_LEFT
        local numberColor = fatal and c.danger or (hits > 0 and c.text or c.muted)
        stack:AddChildToVerticalBox(o.label(hits, o.numberSize or 13, numberColor)):SetHorizontalAlignment(align)
        if o.names and o.names[zone] then
            stack:AddChildToVerticalBox(o.label(o.names[zone], o.nameSize or 9, fatal and c.danger or c.name)):SetHorizontalAlignment(align)
        end
        local alignX, alignY = dir_ < 0 and 1 or 0, o.names and 0.32 or 0.5
        if zones then
            -- the label is a button as well
            local button = o.button(stack)
            place(canvas, button, edge + dir_ * 4, ay, nil, nil, alignX, alignY)
            table.insert(zones[zone].buttons, button)
        else
            place(canvas, stack, edge + dir_ * 4, ay, nil, nil, alignX, alignY)
        end
    end
    if zones then
        for _, area in ipairs(AREAS) do
            local filler = o.new("Image")
            filler:SetColorAndOpacity(c.clear)
            local button = o.button(filler)
            place(canvas, button, side + area[2] * s, area[3] * s, area[4] * s, area[5] * s)
            table.insert(zones[area[1]].buttons, button)
        end
    end
    return canvas, width, height, zones
end

-- A trend arrow: the game's font has no triangle glyphs, so the
-- arrows are images as well. new(kind), context as for build; up: true, false
-- or "flat", tinted with color (LinearColor).
-- Returns the image or nil.
local arrows, arrowsFailed = {}, false
function silhouette.arrow(new, context, up, color)
    if arrowsFailed then return nil end
    local name = up == "flat" and "arrow_flat" or (up and "arrow_up" or "arrow_down")
    if not same(arrows[name]) then
        local library = try(function() return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end)
        local texture = valid(library) and try(function() return library:ImportFileAsTexture2D(context, dir .. name .. ".png") end)
        if not valid(texture) then
            arrowsFailed = true
            log("Arrow image could not be loaded (" .. name .. ".png), trends without arrows")
            return nil
        end
        arrows[name] = kept(texture)
    end
    local picture = new("Image")
    picture:SetBrushFromTexture(arrows[name].texture, false)
    picture:SetColorAndOpacity(color)
    picture:SetVisibility(HIT_TEST_INVISIBLE)
    return picture
end

-- Another image of the mod: "laser" (the dot of the raid map's timeline),
-- "player" (the arrow, tinted); nil without its image
function silhouette.picture(new, context, name, color)
    local library = try(function() return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end)
    local texture = valid(library) and try(function() return library:ImportFileAsTexture2D(context, dir .. name .. ".png") end)
    if not valid(texture) then return nil end
    local picture = new("Image")
    picture:SetBrushFromTexture(texture, false)
    if color then picture:SetColorAndOpacity(color) end
    picture:SetVisibility(HIT_TEST_INVISIBLE)
    return picture
end

-- Only for the tests: forget loaded and failed images
function silhouette.reset()
    textures, failed = {}, false
    arrows, arrowsFailed = {}, false
end

return function(helpers)
    log, try, valid, dir = helpers.log, helpers.try, helpers.valid, helpers.dir
    return silhouette
end
