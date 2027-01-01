-- Soldier silhouette of the body maps: images loaded and tinted per zone,
-- kill shot framed, numbers outside, and nil (boxes) when an image is missing.
-- Run from IRR-Raid-History/:  lua5.4 tools/silhouette-test.lua
local SCRIPTS = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"

local imports, failOn = {}, nil
local library = { IsValid = function() return true end,
    ImportFileAsTexture2D = function(_, _, path)
        imports[#imports + 1] = path
        if failOn and path:find(failOn, 1, true) then return nil end
        return { path = path, IsValid = function() return true end }
    end }
function StaticFindObject(path)
    if path == "/Script/Engine.Default__KismetRenderingLibrary" then return library end
end

local logs = {}
local silhouette = dofile(SCRIPTS .. "silhouette.lua")({
    log = function(m) logs[#logs + 1] = m end,
    try = function(fn) local ok, v = pcall(fn); if ok then return v end end,
    valid = function(o) return type(o) == "table" and o.IsValid and o:IsValid() end,
    dir = "MOD/images/",
})

local widgets = {}
local function new(kind)
    local w = { kind = kind, children = {} }
    function w.SetVisibility(_, v) w.visibility = v end
    function w.SetColorAndOpacity(_, c) w.color = c end
    function w.SetBrushFromTexture(_, tex) w.texture = tex end
    local function add(_, child)
        w.children[#w.children + 1] = child
        local slot = {}
        function slot.SetSize(_, v) child.size = v end
        function slot.SetPosition(_, v) child.pos = v end
        function slot.SetAlignment(_, v) child.align = v end
        function slot.SetAutoSize() end
        function slot.SetHorizontalAlignment(_, v) child.halign = v end
        return slot
    end
    w.AddChildToCanvas, w.AddChildToVerticalBox = add, add
    widgets[#widgets + 1] = w
    return w
end
local function label(value, size, color) return { kind = "Text", text = tostring(value), size = size, color = color } end
local C = function(name) return { name = name } end
local colors = { heat = { C"h1", C"h2", C"h3", C"h4" }, empty = C"empty", outline = C"outline", gap = C"gap",
    gear = C"gear", fatal = C"fatal", lead = C"lead", dot = C"dot", text = C"text", muted = C"muted",
    danger = C"danger", name = C"name" }
local names = { Head = "HEAD", Thorax = "THORAX", Stomach = "STOMACH", LeftArm = "L ARM", RightArm = "R ARM",
    LeftLeg = "L LEG", RightLeg = "R LEG", LeftFoot = "L FOOT", RightFoot = "R FOOT" }

local counts = { Head = 3, Thorax = 9, LeftArm = 1 }
local canvas, width, height = silhouette.build({ new = new, label = label, counts = counts, fatal = "Head",
    scale = 0.5, labelWidth = 44, names = names, colors = colors })
assert(canvas, "silhouette built")
assert(width == 188 and height == 200, "size " .. tostring(width) .. " x " .. tostring(height))
assert(#imports == 21, "21 images loaded, got " .. #imports)
assert(imports[1] == "MOD/images/outline.png", imports[1])

local byTexture = {}
for _, child in ipairs(canvas.children) do
    if child.texture then byTexture[child.texture.path:match("([%w_]+)%.png$")] = child end
end
assert(byTexture.zone_Head.color.name == "h2", "3 hits: second shade")
assert(byTexture.zone_Thorax.color.name == "h4", "9 hits: darkest shade")
assert(byTexture.zone_LeftArm.color.name == "h1")
assert(byTexture.zone_Stomach.color.name == "empty")
assert(byTexture.fatal_Head and byTexture.fatal_Head.color.name == "fatal", "kill shot framed")
assert(not byTexture.fatal_Thorax, "only the kill shot's zone framed")
assert(byTexture.outline.pos.X == 44 and byTexture.outline.size.X == 100, "figure between the number columns")

-- numbers: one stack per zone, the soldier's right side on the left
local stacks = {}
for _, child in ipairs(canvas.children) do
    if child.kind == "VerticalBox" then stacks[child.children[2].text] = child end
end
local head, arm = stacks.HEAD, stacks["L ARM"]
assert(head.children[1].text == "3" and head.children[1].color.name == "danger", "kill shot number in red")
assert(head.align.X == 1 and head.pos.X <= 44, "head number left of the figure, right-aligned")
assert(arm.align.X == 0 and arm.pos.X >= 144, "left arm on the right")
assert(stacks.STOMACH.children[1].text == "0" and stacks.STOMACH.children[1].color.name == "muted")
assert(stacks["R ARM"].align.X == 1, "right arm on the left")

-- clickable: the canvas must let the mouse through to the zone buttons
-- (0.21.0 used HitTestInvisible, which hides the children too)
assert(canvas.visibility == 3, "without buttons the canvas takes no mouse")
local buttons = 0
local clickCanvas, _, _, zones = silhouette.build({ new = new, label = label, counts = counts, scale = 0.5, labelWidth = 44,
    names = names, colors = colors, button = function(content)
        buttons = buttons + 1
        local b = new("Button"); b.content = content; return b
    end })
assert(clickCanvas.visibility == 4, "with buttons the canvas must be SelfHitTestInvisible")
assert(zones and #zones.LeftArm.buttons == 3 and #zones.Head.buttons == 2, "label and areas per zone")
assert(buttons == 9 + 11, "a button per label and per area")

-- second build: textures cached
silhouette.build({ new = new, label = label, counts = {}, scale = 0.5, labelWidth = 44, colors = colors })
assert(#imports == 21, "no second import")
assert(#logs == 0, "nothing logged when all images load: " .. tostring(logs[1]))

-- a missing image: nil, logged once, no new attempts
silhouette.reset(); imports, failOn, logs = {}, "zone_Head", {}
assert(silhouette.build({ new = new, label = label, counts = {}, scale = 0.5, labelWidth = 44, colors = colors }) == nil)
local tried = #imports
assert(silhouette.build({ new = new, label = label, counts = {}, scale = 0.5, labelWidth = 44, colors = colors }) == nil)
assert(#imports == tried, "no retry after a failure")
assert(#logs == 1 and logs[1]:find("could not be loaded"), logs[1])

print("silhouette-test ok: 21 images, heat per zone, kill shot framed, numbers outside, boxes when an image is missing")
