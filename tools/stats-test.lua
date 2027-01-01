-- Checks the Intel Center stats: history entries and totals from the
-- recorded fixture raids, then builds all four pages with fake UMG widgets.
-- Run from the repository root: lua5.4 tools/stats-test.lua

local SCRIPTS = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local decode = dofile(SCRIPTS .. "json.lua")
local report = dofile(SCRIPTS .. "report.lua")
local history = dofile(SCRIPTS .. "history.lua")

local function load(name)
    local file = assert(io.open("tools/fixtures/" .. name))
    local raid = decode(file:read("a")); file:close()
    return raid
end

-- History entries ---------------------------------------------------------------
local list = {}
for _, name in ipairs({ "raid-solo-34-kills.json", "raid-solo-grenade-death.json" }) do
    local raid = load(name)
    history.upsert(list, history.summarize(raid, report.build(raid)))
end
assert(#list == 2 and list[1].outcome == "kia" and list[2].outcome == "extracted", "sorted by date, outcomes")
local long = list[2]
assert(long.kills == 34 and long.raidTime == 3721 and long.loot == 23867 and long.tasks == 1)
assert(#long.killList == 34 and long.killList[1].weapon == "Sig Sauer MCX Virtus")
assert(list[1].death.weapon == "RGO Grenade" and list[1].death.bodyPart == "Thorax")
-- The same raid again replaces its entry
history.upsert(list, history.summarize(load("raid-solo-34-kills.json"), report.build(load("raid-solo-34-kills.json"))))
assert(#list == 2, "upsert must replace")

local total = history.overall(list)
assert(total.raids == 2 and total.extracted == 1 and total.kia == 1 and total.survival == 50)
assert(total.kills == 36 and total.hits == 63)
-- The grenade raid counted no shots; accuracy only from the raid that did
assert(total.shots == 120 and total.accuracy == 48)
assert(total.factions.IGC == 34 and total.factions.UICS == 2)
assert(math.floor(total.longestKill + 0.5) == 177)

local weapons, ammo = history.weapons(list)
assert(weapons[1].weapon == "Sig Sauer MCX Virtus" and weapons[1].kills == 33 and weapons[1].accuracy == 47)
for _, entry in ipairs(ammo) do assert(entry.shots == nil and entry.hits > 0, "the fixture raids have no shots per ammunition, only hits") end
-- Completed tasks from the summary screen ("Completed Tasks: 1" in the 34-kill raid)
assert(total.tasks == 1, "completed tasks: " .. tostring(total.tasks))
-- Completed operations: the summary's number display "00" + "2" (recorded since 0.12.2)
local withOps = load("raid-solo-34-kills.json")
withOps.summary.fields.CompletedOperations = { class = "W_IRR_CurrencyText_C", LeadingZeros = "00", FollowingNumbers = "2" }
assert(history.summarize(withOps, report.build(withOps)).operations == 2, "completed operations not read")
local withMissions = load("raid-solo-34-kills.json")
withMissions.missionsDone = { { uid = "1", title = "OPR_205_RR", faction = "UICS", kind = "operation", xp = 250,
    hint = "Search the office", type = "Recon", loyalty = { { faction = "UICS", value = 2 } } } }
local summarized = history.summarize(withMissions, report.build(withMissions))
assert(summarized.missions[1].xp == 250 and summarized.missions[1].hint == "Search the office"
    and summarized.missions[1].loyalty[1].value == 2, "mission details must reach the history (0.21.3 dropped them)")
assert(summarized.missions and summarized.missions[1].title == "OPR_205_RR" and summarized.missions[1].uid == nil,
    "completed missions not in the history entry")
assert(history.summarize(load("raid-solo-34-kills.json"), report.build(load("raid-solo-34-kills.json"))).operations == nil,
    "older raids must show no operations count")
print("history ok: " .. total.raids .. " raids, " .. total.kills .. " kills, " .. #weapons .. " weapons")

-- STATS tab with fake widgets ------------------------------------------------------
local created, calls = {}, 0
local function obj(kind)
    local o = { _kind = kind, _children = {}, _visibility = 0 }
    return setmetatable(o, { __index = function(self, key)
        if key == "Font" then return { Size = 24 } end
        if key == "WidgetTree" then return nil end
        return function(_, value)
            calls = calls + 1
            if key == "IsValid" then return true end
            if key == "GetParent" then return self._parent end
            if key == "SetText" then self._text = value._text end
            if key == "SetToolTipText" then self._tip = value._text end
            if key == "SetToolTip" then self._tipWidget = value end
            if key == "SetVisibility" then self._visibility = value end
            if key == "SetColorAndOpacity" then self._color = value end
            if key == "SetWidthOverride" then self._width = value end
            if key == "SetHeightOverride" then self._height = value end
            if key == "ClearChildren" then self._children = {} end
            if key == "GetAddress" then return tostring(self) end
            if key:find("^AddChild") or key == "SetContent" then
                self._children[#self._children + 1] = value
                return obj(self._kind .. "Slot")
            end
            if key == "RemoveFromParent" then self._removed = true end
        end
    end })
end
function StaticConstructObject(class) local w = obj(class._umg or class._game); created[#created + 1] = w; return w end
function FText(s) return { _text = s } end
function FName(s) return { ToString = function() return s end } end
package.preload.UEHelpers = function() return { GetPlayerController = function() return obj("PlayerController") end } end

local contentCreated
local library = { Create = function(_, context, class, player)
    contentCreated = obj("UserWidget")
    return contentCreated
end }
local posted = {}
local akStatics = { PostEventAtLocation = function(_, event, location, rotation, context)
    assert(type(location) == "table" and location.X and rotation.Pitch, "full structs for the sound call")
    posted[#posted + 1] = event
end }
function StaticFindObject(path)
    if path:find("WidgetBlueprintLibrary") then return library end
    if path:find("AkGameplayStatics") then return akStatics end
    return { _umg = path:match("^/Script/UMG%.(.+)$") or "?" }
end

-- The Intel Center as logged in 0.8.1: five tabs, UPGRADES last
local tabs = obj("W_IRR_HorizontalTabList_C")
tabs.PreregisteredTabInfoArray = {}
for _, id in ipairs({ "Deploy", "Marketplace", "Mission Select", "Messages", "Upgrades" }) do
    table.insert(tabs.PreregisteredTabInfoArray, { TabId = FName(id), TabType = 0, TabText = FText(id:upper()),
        TabTooltip = FText(id .. " tooltip"), IconBrush = { ImageSize = { X = 32, Y = 32 } },
        TabButtonClass = obj("W_IRR_TabButton_Big_C"), TabContentClass = { GetFName = function() return FName(id .. "_C") end } })
end
local tabCount, active, registeredDescriptor, registeredIndex, attempts = 5, "Deploy", nil, nil, 0
tabs.GetTabCount = function() return tabCount end
-- Signature as the game reports it: the descriptor plus one more input
local function fakeFunction(name, parameters)
    return { GetFName = function() return FName(name) end,
        ForEachProperty = function(_, callback)
            for _, p in ipairs(parameters) do
                callback({ GetFName = function() return FName(p[1]) end,
                    GetClass = function() return { GetFName = function() return FName(p[2]) end } end })
            end
        end }
end
local tabListClass = { GetFName = function() return FName("IRRTabListWidget") end,
    ForEachFunction = function(_, callback)
        callback(fakeFunction("SelectTabByID", { { "TabID", "NameProperty" } }))
        callback(fakeFunction("RegisterTab", { { "TabDescriptor", "StructProperty" }, { "TabIndex", "IntProperty" },
            { "ReturnValue", "BoolProperty" } }))
    end, GetSuperStruct = function() return nil end }
rawset(tabs, "GetClass", function() return tabListClass end)
tabs.RegisterTab = function(_, descriptor, index)
    attempts = attempts + 1
    if index == nil then error("UFunction expected 2 parameters, received 1") end
    local copy = {}
    for k, v in pairs(descriptor) do copy[k] = v end
    registeredDescriptor, registeredIndex = copy, index
    tabCount = tabCount + 1
    return true
end
-- The game reports our id as "stats" (FNames ignore case)
tabs.GetActiveTabID = function() return FName(active:lower() == "stats" and "stats" or active) end
tabs.SelectTabByID = function(_, id) active = id:ToString() end
local headline = obj("TextBlock"); rawset(headline, "Font", { Size = 64, FontObject = "DIN" })
local headlineClass = { GetFName = function() return FName("W_LaptopHeadline_C") end }
local headlineWidget = obj("W_LaptopHeadline_C")
headlineWidget.HeadlineText = headline
rawset(headlineWidget, "GetClass", function() return headlineClass end)
-- The tab list's content switcher: one page per tab
local switcher = obj("WidgetSwitcher")
local activePage
rawset(switcher, "SetActiveWidget", function(_, widget) activePage = widget end)
rawset(switcher, "GetActiveWidget", function() return activePage end)
tabs.TabSwitcher = switcher
local laptop = obj("W_IRR_LaptopUI_C")
laptop.Content = obj("Overlay"); laptop.TabMenuWidget = tabs; laptop.W_IRR_Headline = headlineWidget
laptop.WidgetTree = obj("WidgetTree")
rawset(laptop, "IsVisible", function() return true end)
rawset(laptop, "GetFullName", function() return "W_IRR_LaptopUI_C /Game/Hideout.W_IRR_LaptopUI_C_1" end)
local shown = false
function FindAllOf(name) if name == "W_IRR_LaptopUI_C" and shown then return { laptop } end return {} end

local logs = {}
local helpers = {
    log = function(message) logs[#logs + 1] = message end,
    try = function(fn) local ok, value = pcall(fn); if ok then return value end end,
    valid = function(o) return type(o) == "table" end,
    className = function(o) return type(o) == "table" and o._kind or nil end,
}
-- The soldier silhouette, reduced to what the page needs: one button per
-- zone (the real module has its own test). Every build is recorded.
local builds = {}
local arrows = {} -- trend arrows (images since 0.25.0)
local lasers = 0
helpers.silhouette = { picture = function(new, _, name) if name == "laser" then lasers = lasers + 1 end; return new("Image") end, arrow = function(new, _, up)
    local image = new("Image")
    arrows[#arrows + 1] = up and "up" or "down"
    return image
end, build = function(o)
    local canvas = o.new("CanvasPanel")
    local zones
    if o.button then
        zones = {}
        for _, zone in ipairs({ "Head", "Thorax", "Stomach", "LeftArm", "RightArm", "LeftLeg", "RightLeg", "LeftFoot", "RightFoot" }) do
            zones[zone] = { buttons = { o.button(o.new("Image")) }, frame = o.new("Image") }
        end
    end
    builds[#builds + 1] = { counts = o.counts, zones = zones, fatal = o.fatal }
    return canvas, 100, 200, zones
end }
helpers.gearview = dofile(SCRIPTS .. "gearview.lua")({ log = helpers.log, try = helpers.try, valid = helpers.valid, dir = "/nowhere/", scripts = SCRIPTS,
    field = function(o, k) return o and o[k] end })
helpers.gearview.tagName = function(tag) return tag end
helpers.raidmap = dofile(SCRIPTS .. "raidmap.lua")({ log = helpers.log, try = helpers.try, valid = helpers.valid })
helpers.search = dofile(SCRIPTS .. "search.lua")
local statsUi = dofile(SCRIPTS .. "stats_ui.lua")(helpers)
statsUi.noKiller, statsUi.sideName = dofile(SCRIPTS .. "report.lua").noKiller, dofile(SCRIPTS .. "report.lua").sideName
local texts = dofile(SCRIPTS .. "texts.lua")
-- Kill distances: the step follows the data, far kills share one column (0.16.0)
local function raidWith(distances)
    local kills = {}
    for index, distance in ipairs(distances) do kills[index] = { distance = distance } end
    return { killList = kills }
end
local near = history.killDistances({ raidWith({ 1, 4, 6, 9, 12, 14 }) })
assert(near.step == 5 and #near.bins == 3 and near.bins[1].count == 2 and near.bins[3].count == 2 and not near.overflow,
    "short distances need 5 m steps")
assert(near.median == 7.5 and near.total == 6, "median of six kills")
local spread = {}
for k = 1, 40 do spread[k] = k * 4 end -- up to 160 m
local mid = history.killDistances({ raidWith(spread) })
assert(mid.step == 5 and #mid.bins == 33, "up to 160 m: 5 m steps, got " .. mid.step .. " / " .. #mid.bins)
local wide = {}
for k = 1, 40 do wide[k] = k * 9 end -- up to 360 m
assert(history.killDistances({ raidWith(wide) }).step == 10, "up to 360 m: 10 m steps")
local outlier = {}
for k = 1, 20 do outlier[k] = 10 + k * 2 end -- 12..50 m
outlier[21] = 400
local far = history.killDistances({ raidWith(outlier) })
assert(far.overflow and far.overflow.count == 1 and far.step == 5, "one 400 m kill must go to the + column")
assert(history.killDistances({ raidWith({}) }) == nil, "no kills, no chart")
-- zoom on a range (0.28.1): only its kills, finer steps, the axis from its start
local zoomList = { raidWith({ 12, 18, 33, 47, 60, 95, 140, 210, 260 }) }
local close = history.killDistances(zoomList, nil, { from = 0, to = 50 })
assert(close.total == 4 and close.step == 1 and close.from == 0 and #close.bins == 50, "0–50 m in 1 m steps")
local middle = history.killDistances(zoomList, nil, { from = 50, to = 150 })
assert(middle.total == 3 and middle.step == 2 and middle.bins[1].from == 50, "50–150 m in 2 m steps from 50")
local long = history.killDistances(zoomList, nil, { from = 150 })
assert(long.total == 2 and long.bins[1].from == 150 and long.step <= 5, "150 m + from 150")
assert(history.killDistances(zoomList, nil, { from = 300 }) == nil, "an empty range has no chart")
assert(history.killDistances({ raidWith({ 600 }) }).step == 20, "a single far kill: coarse steps")

-- Maps switched off: the axis stays, counts and median follow (0.17.0)
local onTwoMaps = { raidWith({ 10, 20, 30 }), raidWith({ 100, 110 }) }
onTwoMaps[1].map, onTwoMaps[2].map = "LVL_Quarry", "LVL_Delta"
local both = history.killDistances(onTwoMaps)
local quarryOnly = history.killDistances(onTwoMaps, { LVL_Delta = true })
assert(both.step == quarryOnly.step and #both.bins == #quarryOnly.bins, "switching a map off must keep the axis")
assert(both.total == 5 and quarryOnly.total == 3 and quarryOnly.median == 20, "counts and median of the shown maps")
assert(#both.maps == 2 and both.maps[1].key == "LVL_Quarry" and both.maps[1].kills == 3, "maps by kills")
local none = history.killDistances(onTwoMaps, { LVL_Delta = true, LVL_Quarry = true })
assert(none.total == 0 and none.median == nil, "all maps off: empty chart, no median")

-- the two fixture raids on two maps, for the map toggles of the chart
list[1].map, list[2].map = "LVL_Delta", "LVL_Quarry"
local data = { list = list, overall = total, weapons = weapons, ammo = ammo,
    killDistances = function(hidden, range) return history.killDistances(list, hidden, range) end,
    weaponsOf = function(raids) return history.weapons(raids) end,
    recordHistory = function(raids) return history.recordHistory(raids or list) end,
    overallOf = function(raids) return history.overall(raids) end,
    trend = history.trend,
    -- a mission completed in the hideout without a raid (0.29.11)
    hideoutDone = { { at = 1, date = "2026-12-19 14:00", mission = { title = "PAPERWORK", kind = "task", faction = "GREYFOR", hideout = true } } },
    records = { mostKills = 34, longestKill = 179, fewestHits = 1.38, bestAccuracy = 48, raids = 5 } }
local language = "en"
statsUi.setup(function() return data end, function() return texts(language) end)

local function shownTexts()
    local out = {}
    for _, w in ipairs(created) do if w._kind == "TextBlock" and w._text then out[#out + 1] = w._text end end
    return table.concat(out, "\n")
end

-- Hideout without the Intel Center: nothing happens
statsUi.tick()
assert(not statsUi.isRegistered(), "registered without an Intel Center")

-- Intel Center opens: the tab is added after UPGRADES, with the UPGRADES button class
shown = true
statsUi.tick()
assert(statsUi.isRegistered(), "tab not registered: " .. table.concat(logs, " | "))
assert(tabCount == 6 and registeredDescriptor.TabId:ToString() == "Stats" and registeredDescriptor.TabText._text == "STATS")
assert(registeredIndex == 5, "new tab must go after the last one")
assert(registeredDescriptor.TabButtonClass == tabs.PreregisteredTabInfoArray[5].TabButtonClass)
assert(registeredDescriptor.TabContentClass == headlineClass, "content class must be one the game can build")
assert(registeredDescriptor.CreatedTabContentWidget == nil)
-- Every field of a real tab is filled: tooltip and icon came along (0.9.2 crashed on hover without)
assert(registeredDescriptor.TabTooltip and registeredDescriptor.TabTooltip._text == "Upgrades tooltip", "tooltip must be UPGRADES' own")
assert(registeredDescriptor.IconBrush and registeredDescriptor.IconBrush.ImageSize.X == 32, "icon brush missing")
-- UPGRADES is unchanged afterwards
local upgrades = tabs.PreregisteredTabInfoArray[5]
assert(upgrades.TabId:ToString() == "Upgrades" and upgrades.TabText._text == "UPGRADES"
    and upgrades.TabTooltip._text == "Upgrades tooltip" and upgrades.TabContentClass:GetFName():ToString() == "Upgrades_C",
    "UPGRADES descriptor not restored")
local ourPage = switcher._children[#switcher._children]
assert(ourPage and ourPage._kind == "Border", "view not added to the content switcher")
statsUi.tick()
assert(tabCount == 6, "tab registered twice")

-- the player selects the tab; the arrow keys and clicks switch pages
tabs:SelectTabByID(FName("Stats"))
assert(active == "Stats", "tab not selected")
activePage = "game's headline page"
statsUi.frame()
assert(activePage == ourPage, "switcher not pointed at the stats page")
statsUi.tick()
assert(statsUi.currentPage() == "overall", "Overall must be the first sub-tab (0.47.1)")
statsUi.turn(1); assert(statsUi.currentPage() == "history")
statsUi.turn(-2); assert(statsUi.currentPage() == "data", "wrap around")
statsUi.turn(1); assert(statsUi.currentPage() == "overall", "wrap around forwards")

-- Click on RAID LIST: press, then release while hovered
local buttons = {}
for _, w in ipairs(created) do if w._kind == "Button" then buttons[#buttons + 1] = w end end
local secondButton = buttons[2] -- after Overall (Back is at the end since 0.29.0)
rawset(secondButton, "IsHovered", function() return true end)
for _ = 1, 3 do statsUi.frame() end -- 0.35.12: hovered first
rawset(secondButton, "IsPressed", function() return true end); statsUi.frame()
rawset(secondButton, "IsPressed", function() return false end); statsUi.frame()
assert(statsUi.currentPage() == "history", "click did not switch the page")
-- Back (0.25.1): one step back to Overall, then nothing left
-- and further back through the page turns above: data, history, overall, then no more steps
for _, expected in ipairs({ "overall", "data", "history", "overall", "overall" }) do
    statsUi.back()
    assert(statsUi.currentPage() == expected, "Back must go step by step (" .. expected .. ", got "
        .. tostring(statsUi.currentPage()) .. ")")
end
rawset(secondButton, "IsPressed", function() return true end); statsUi.frame()
rawset(secondButton, "IsPressed", function() return false end); statsUi.frame()
assert(statsUi.currentPage() == "history", "click did not switch the page again")

-- Other tab active: the arrow keys and the switcher are left alone
active = "Deploy"
activePage = "deploy page"
statsUi.frame()
assert(activePage == "deploy page", "stats page forced over another tab")
statsUi.turn(1); assert(statsUi.currentPage() == "history", "arrow keys must not switch pages under another tab")
-- Back to STATS: the page stays as it was while in the hideout (0.14.2)
active = "Stats"
statsUi.frame()
assert(statsUi.currentPage() == "history", "STATS must keep its page while in the hideout")

-- No raids (first start, or after Reset): every page but Data shows one note,
-- and building them raises no error (1.0.1: Overall failed on its chart)
do
    local full = data
    local function notes()
        local n = 0
        for _, w in ipairs(created) do if w._kind == "TextBlock" and w._text and w._text:find("after your first raid", 1, true) then n = n + 1 end end
        return n
    end
    local weaponsNone, ammoNone = history.weapons({})
    data = { list = {}, overall = history.overall({}), weapons = weaponsNone, ammo = ammoNone, records = {},
        killDistances = function(hidden, range) return history.killDistances({}, hidden, range) end,
        weaponsOf = function(raids) return history.weapons(raids) end,
        recordHistory = function(raids) return history.recordHistory(raids or {}) end,
        overallOf = function(raids) return history.overall(raids) end, trend = history.trend }
    active = "Deploy"; statsUi.frame(); active = "Stats"; statsUi.frame()
    local before = #logs
    for _, page in ipairs({ "weapons", "data", "overall", "history" }) do
        local had = notes()
        statsUi.turn(1)
        assert(statsUi.currentPage() == page, "page order")
        if page == "data" then assert(notes() == had, "Data must stay usable without raids")
        else assert(notes() == had + 1, "no note on an empty " .. page) end
    end
    for i = before + 1, #logs do assert(not logs[i]:find("failed", 1, true), "empty pages: " .. logs[i]) end
    data = full
    active = "Deploy"; statsUi.frame(); active = "Stats"; statsUi.frame()
end

local seen = shownTexts()
for _, expected in ipairs({ "KILL DISTANCES", "M STEPS   ·   MEDIAN", "PERSONAL BESTS", "MOST KILLS",
    "Sig Sauer MCX Virtus", "IGC", "KILL SHOTS", "RGO Grenade", "48%", "Thorax",
    "KILLS PER RAID", "INJURIES", "BLEEDING", "FRACTURE", "OF HITS", "SHOTS HIT", "TIME IN COMBAT" }) do
    assert(seen:find(expected, 1, true), "missing text " .. expected)
end
assert(not seen:find("BP ", 1, true), "technical weapon name shown")
assert(not seen:find("spine_", 1, true) and not seen:find("Thorax · ", 1, true), "bone names belong to the raid file, not the table")
assert(not seen:find("Head · Head", 1, true), "bone repeated after the zone")

-- German texts in a new Intel Center (new tab list): the tab is added again
language = "de"
statsUi.forget()
local registeredBefore = tabCount
statsUi.tick()
assert(tabCount == registeredBefore + 1 and registeredDescriptor.TabText._text == "STATISTIK")
-- A tab list that refuses the tab: one attempt only, the throwaway view is dropped
statsUi.forget()
local refusing = setmetatable({}, { __index = tabs })
local refusals = 0
refusing.PreregisteredTabInfoArray = tabs.PreregisteredTabInfoArray
refusing.GetAddress = function() return "refusing" end
refusing.RegisterTab = function() refusals = refusals + 1; error("refused") end
laptop.TabMenuWidget = refusing
for _ = 1, 5 do statsUi.tick(); statsUi.frame() end
assert(refusals == 1, "retried after a refusal: " .. refusals)
assert(not statsUi.isRegistered() and statsUi.currentPage() == nil, "view of a refused tab kept")
assert(not statsUi.isRegistered(), "no fallback view since 1.0.1")
-- With the game's widgets (0.10.0): sub-tabs are the game's tab buttons
statsUi.forget()
language = "en"
local gameButtons, selectedCalls, smallButtons = {}, {}, {}
local gameLaptop = obj("W_IRR_LaptopUI_C")
gameLaptop.Content = obj("Overlay"); gameLaptop.W_IRR_Headline = headlineWidget
gameLaptop.WidgetTree = obj("WidgetTree")
rawset(gameLaptop, "IsVisible", function() return true end)
rawset(gameLaptop, "GetFullName", function() return "W_IRR_LaptopUI_C /Game/Hideout.W_IRR_LaptopUI_C_2" end)
rawset(gameLaptop, "GetOwningPlayer", function() return obj("PlayerController") end)
local gameTabs = setmetatable({ GetAddress = function() return "game tabs" end }, { __index = tabs })
gameLaptop.TabMenuWidget = gameTabs
laptop = gameLaptop
library.Create = function(_, context, class, player)
    assert(context == gameLaptop and player, "game widget without owner")
    local w = obj(class._game or "UserWidget")
    if class._game == "W_IRR_TabButton_Small_C" then
        w.Button = obj("Button"); w.ButtonTextBlock = obj("TextBlock")
        rawset(w, "SetIsSelected", function(self, on, manual) selectedCalls[#selectedCalls + 1] = { self, on, manual } end)
        gameButtons[#gameButtons + 1] = w
    elseif class._game == "W_IRR_Button_Small_C" then
        -- Back since 0.29.3: the outlined button of MISSIONS, inner UMG button one level down
        w.Button = obj("W_IRR_BaseButton_C"); w.Button.Button = obj("Button"); w.ButtonTextBlock = obj("TextBlock")
        smallButtons[#smallButtons + 1] = w
    end
    return w
end
local plainFind = StaticFindObject
function StaticFindObject(path)
    local game = path:match("^/Game/.-%.(.+)$")
    if game then return { _game = game, GetFName = function() return FName(game) end } end
    return plainFind(path)
end
local switcherChildren = #switcher._children
statsUi.tick()
assert(statsUi.isRegistered(), "not registered with game widgets: " .. table.concat(logs, " | "))
-- 0.35.14: built only when STATS is shown, in that frame (not on registering)
local builtBefore = #created
statsUi.frame()
assert(#created - builtBefore > 50, "STATS must be built in the frame it is shown")
-- Back (0.25.1), since 0.29.0 at the right end after the pages; 0.29.4 a sub-tab again, not selectable
local backButton = table.remove(gameButtons, 5)
assert(backButton and backButton.Text._text == "< Back", "Back must follow the pages: " .. tostring(backButton and backButton.Text._text))
assert(backButton.bIsSelectable == false, "Back must not be selectable")
assert(#smallButtons == 0, "the small button is no longer used")
assert(#gameButtons >= 4, "expected 4 game sub-tab buttons, got " .. #gameButtons)
-- 0.31.0: first Summary | Map over the detail; 0.35.4: no fight buttons
-- any more (the Summary's combat timeline went)
-- 0.37.1: the filter buttons of the list come between
assert(gameButtons[1].Text._text == "Overall" and gameButtons[2].Text._text == "Raid List"
    and gameButtons[3].Text._text == "Weapon Stats" and gameButtons[4].Text._text == "Data", "sub-tab texts")
active = "Stats"
statsUi.frame()
gameButtons = { table.unpack(gameButtons, 1, 4) }
local selectedNow = {}
for _, c in ipairs(selectedCalls) do selectedNow[c[1]] = c[2] end
assert(selectedNow[gameButtons[1]] == true and selectedNow[gameButtons[2]] == false, "selection not set on the game buttons")
local inner = gameButtons[2].Button
rawset(inner, "IsHovered", function() return true end)
for _ = 1, 3 do statsUi.frame() end -- 0.35.12: hovered first
rawset(inner, "IsPressed", function() return true end); statsUi.frame()
rawset(inner, "IsPressed", function() return false end); statsUi.frame()
assert(statsUi.currentPage() == "history", "click on a game sub-tab did not switch the page")
for _, c in ipairs(selectedCalls) do selectedNow[c[1]] = c[2] end
assert(selectedNow[gameButtons[2]] == true and selectedNow[gameButtons[1]] == false, "selection did not follow the page")
local summaryAt
for k = 5, #gameButtons do if gameButtons[k].Text._text == "Summary" then summaryAt = k break end end
assert(summaryAt and gameButtons[summaryAt + 1].Text._text == "Map", "Summary | Map must follow the pages")
for k = 5, #gameButtons do
    assert(gameButtons[k].Text._text ~= "Whole raid", "the combat timeline's fight buttons must be gone")
end
;(function()
local first = gameButtons[1].Button -- and back to Overall for what follows
rawset(inner, "IsHovered", function() return false end); rawset(first, "IsHovered", function() return true end)
for _ = 1, 3 do statsUi.frame() end
rawset(first, "IsPressed", function() return true end); statsUi.frame()
rawset(first, "IsPressed", function() return false end); statsUi.frame()
assert(statsUi.currentPage() == "overall", "back to Overall")
end)()
-- Overall: one game tab button per map over the kill distances, all shown at first
local function toggleNamed(prefix, from)
    for k = #gameButtons, from + 1, -1 do
        local caption = gameButtons[k].Text and gameButtons[k].Text._text
        if caption and caption:find(prefix, 1, true) == 1 then return gameButtons[k] end
    end
end
-- distance ranges over the chart (0.28.1): a click zooms, the step gets finer
do
    local all = toggleNamed("All distances", 3)
    local close = toggleNamed("0–50 m  ·  ", 3)
    assert(all and close, "distance range buttons missing on Overall")
    local before = #created
    rawset(close.Button, "IsHovered", function() return true end)
    for _ = 1, 3 do statsUi.frame() end -- 0.35.12: hovered first
    rawset(close.Button, "IsPressed", function() return true end); statsUi.frame()
    rawset(close.Button, "IsPressed", function() return false end); statsUi.frame()
    local after = {}
    for k = before + 1, #created do if created[k]._kind == "TextBlock" and created[k]._text then after[#after + 1] = created[k]._text end end
    after = table.concat(after, "\n")
    assert(statsUi.currentPage() == "overall", "a range must not change the page")
    local step = tonumber(after:match("(%d+) M STEPS"))
    assert(step and step <= 2, "zoomed chart must use finer steps: " .. tostring(step))
    statsUi.back()
end
local quarry = toggleNamed("Quarry  ·  ", 3)
assert(quarry and toggleNamed("Delta  ·  ", 3), "map toggles missing over the kill distances")
for _, c in ipairs(selectedCalls) do selectedNow[c[1]] = c[2] end
assert(selectedNow[quarry] == true, "a map must be shown at first")
local buttonsBefore = #gameButtons
rawset(quarry.Button, "IsHovered", function() return true end)
for _ = 1, 3 do statsUi.frame() end -- 0.35.12: hovered first
rawset(quarry.Button, "IsPressed", function() return true end); statsUi.frame()
rawset(quarry.Button, "IsPressed", function() return false end); statsUi.frame()
local quarryAgain = toggleNamed("Quarry  ·  ", buttonsBefore)
assert(quarryAgain, "page not rebuilt after the map toggle")
for _, c in ipairs(selectedCalls) do selectedNow[c[1]] = c[2] end
assert(selectedNow[quarryAgain] == false, "Quarry must be switched off after the click")
-- 0.23.0: the switched-off map leaves the whole page, tiles included
do
    local shownRaids, quarryKills, otherKills = 0, 0, 0
    for _, raid in ipairs(data.list) do
        if raid.map ~= "LVL_Quarry" then shownRaids = shownRaids + 1; otherKills = otherKills + (raid.kills or 0)
        else quarryKills = quarryKills + (raid.kills or 0) end
    end
    local note = string.format("%d OF %d RAIDS", shownRaids, #data.list)
    local seenNote, lastRaidsTile = false, nil
    for k = #created, 1, -1 do
        local w = created[k]
        if w._kind == "TextBlock" and type(w._text) == "string" and w._text:find(note, 1, true) == 1 then seenNote = true break end
    end
    assert(seenNote, "map filter note missing: " .. note)
    assert(quarryKills > 0, "test data needs kills on Quarry")
    -- the KILLS tile shows the kills without Quarry
    local found = false
    for k = #created, 1, -1 do
        local w = created[k]
        if w._kind == "TextBlock" and w._text == tostring(otherKills) then found = true break end
        if w._kind == "TextBlock" and w._text == "OVERALL" then break end
    end
    assert(found, "the kills tile must leave out the switched-off map (" .. otherKills .. ")")
end
assert(statsUi.currentPage() == "overall", "a map toggle must not change the page")
-- and on again
buttonsBefore = #gameButtons
rawset(quarryAgain.Button, "IsHovered", function() return true end)
for _ = 1, 3 do statsUi.frame() end -- 0.35.12: hovered first
rawset(quarryAgain.Button, "IsPressed", function() return true end); statsUi.frame()
rawset(quarryAgain.Button, "IsPressed", function() return false end); statsUi.frame()
for _, c in ipairs(selectedCalls) do selectedNow[c[1]] = c[2] end
assert(selectedNow[toggleNamed("Quarry  ·  ", buttonsBefore)] == true, "second click must show Quarry again")
-- Weapon Stats: all raids or the selected raid (0.18.1)
statsUi.turn(2); statsUi.frame()
assert(statsUi.currentPage() == "weapons", "arrow right must reach Weapon Stats")
local function textsSince(from)
    local out = {}
    for k = from + 1, #created do local w = created[k]; if w._kind == "TextBlock" and w._text then out[#out + 1] = w._text end end
    return table.concat(out, "\n")
end
local raidToggle = toggleNamed("Selected raid  ·  ", 3)
assert(raidToggle and toggleNamed("All raids", 3), "scope toggles missing on Weapon Stats")
local before, buttonsAtScope = #created, #gameButtons
rawset(raidToggle.Button, "IsHovered", function() return true end)
for _ = 1, 3 do statsUi.frame() end -- 0.35.12: hovered first
rawset(raidToggle.Button, "IsPressed", function() return true end); statsUi.frame()
rawset(raidToggle.Button, "IsPressed", function() return false end); statsUi.frame()
assert(statsUi.currentPage() == "weapons", "the scope toggle must not change the page")
local raidTexts = textsSince(before)
assert(raidTexts:find("Sig Sauer MCX Virtus", 1, true), "page not rebuilt after the scope toggle")
assert(raidTexts:find("MEDICAL", 1, true) and raidTexts:find("No medical items used", 1, true), "medical table missing on Weapon Stats")
assert(raidTexts:find("No hits on armor", 1, true), "armour table missing on Weapon Stats")
-- the selected raid is the newest (34 kills): the AK-74M of the other raid is gone
assert(not raidTexts:find("AK-74M", 1, true), "Weapon Stats of the selected raid shows a weapon of another raid")
for _, c in ipairs(selectedCalls) do selectedNow[c[1]] = c[2] end
assert(selectedNow[toggleNamed("Selected raid  ·  ", buttonsAtScope)] == true, "Selected raid must be on after the click")
local allToggle = toggleNamed("All raids", buttonsAtScope)
before = #created
rawset(allToggle.Button, "IsHovered", function() return true end)
for _ = 1, 3 do statsUi.frame() end -- 0.35.12: hovered first
rawset(allToggle.Button, "IsPressed", function() return true end); statsUi.frame()
rawset(allToggle.Button, "IsPressed", function() return false end); statsUi.frame()
assert(textsSince(before):find("AK-74M", 1, true), "All raids must show the weapons of every raid again")
statsUi.turn(-1); statsUi.frame()
-- History as a list like MISSIONS: 35 raids = 2 pages of at most 30, newest first
local controlsMade
local listItems, searchBoxes, filterChips = {}, {}, {}
local columnHeads = {}
local baseCreate = library.Create
library.Create = function(self, context, class, player)
    local w = baseCreate(self, context, class, player)
    if class._game == "W_IRR_ListControls_C" then
        for _, name in ipairs({ "DoubleLeftButton", "LeftButton", "RightButton", "DoubleRightButton" }) do
            w[name] = obj("W_IRR_BaseButton_C"); w[name].Button = obj("Button")
        end
        w.SightIndexText = obj("TextBlock"); w.TotalSightCountText = obj("TextBlock")
        controlsMade = w
    end
    if class._game == "W_IRR_Laptop_HeaderCategory_C" then
        w.BackgroundButton = obj("W_IRR_BaseButton_C"); w.BackgroundButton.Button = obj("Button")
        w.Arrow = obj("W_VendorSortArrow_C")
        rawset(w.Arrow, "SetRenderTransformAngle", function(self, angle) self._angle = angle end)
        columnHeads[#columnHeads + 1] = w
    end
    if class._game == "W_MissionList_Item_C" then
        w.MissionTitle = obj("TextBlock"); w.MissionMap = obj("TextBlock"); w.Progression = obj("TextBlock")
        w.MissionFactionText = obj("TextBlock") -- the subtitle the player sees ("ALL MAPS" by default)
        -- as logged in the game: Button is the game's button widget with a UMG button inside
        w.Button = obj("W_IRR_BaseButton_C"); w.Button.Button = obj("Button")
        rawset(w.Button, "SetIsSelected", function(self, on) self._selected = on end)
        w.NotTracked = obj("WB_Base_Icon_Notification_C")
        listItems[#listItems + 1] = w
    end
    if class._game == "W_IRR_SearchBox_C" then -- 0.36.0: the search field of MISSIONS
        w.SearchBox = obj("EditableTextBox")
        rawset(w.SearchBox, "GetText", function(self) return { ToString = function() return self._text or "" end } end)
        searchBoxes[#searchBoxes + 1] = w
    end
    if class._game == "W_VendorFilterBar_Item_C" then -- 0.36.0: MARKETPLACE's filter button
        w.Button = obj("Button"); w.ButtonTextBlock = obj("TextBlock")
        rawset(w, "GetParent", function(self) if not rawget(self, "_gone") then return obj("WrapBox") end end)
        filterChips[#filterChips + 1] = w
    end
    return w
end
data.pictureReads = 0
statsUi.avatars = { reader = function() return function(name) if name == "Buddy" then data.pictureReads = data.pictureReads + 1; return obj("Texture2D") end end end }
local many = {}
for i = 1, 35 do
    local raid = {}
    for k, v in pairs(list[1]) do raid[k] = v end
    raid.date = string.format("2026-12-%02d 20:%02d", 1 + i % 28, i)
    raid.outcome = (i % 5 == 0) and "kia" or "extracted"
    many[i] = raid
end
many[34].mates = { { name = "Buddy" }, { name = "Third" } } -- 0.50.14: a co-op raid
data.list = many
local function clickInner(button)
    rawset(button, "IsHovered", function() return true end)
    -- 0.35.12: the mouse comes first; buttons not under it are asked in turn
    for _ = 1, 3 do statsUi.frame() end
    rawset(button, "IsPressed", function() return true end); statsUi.frame()
    rawset(button, "IsPressed", function() return false end); statsUi.frame()
end
local before = #created
clickInner(gameButtons[2].Button) -- the Raid List
if os.getenv("COUNT_WIDGETS") then
    local kinds = {}
    for k = before + 1, #created do local kind = rawget(created[k], "_kind") or "?"; kinds[kind] = (kinds[kind] or 0) + 1 end
    local list = {}
    for kind, n in pairs(kinds) do list[#list + 1] = { kind, n } end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    local parts = {}
    for _, e in ipairs(list) do parts[#parts + 1] = e[1] .. " " .. e[2] end
    print("WIDGETS raid list: " .. (#created - before) .. " = " .. table.concat(parts, ", "))
end
-- tiles with several numbers have no dots between them (0.26.2)
for k = before + 1, #created do
    assert(not (created[k]._kind == "TextBlock" and created[k]._text == "·"), "a dot between tile numbers")
end
local sawMissions
for k = before + 1, #created do if created[k]._text == "TASKS" then sawMissions = true end end
assert(sawMissions, "the MISSIONS tile must name TASKS under its number")
statsUi.turn(0)
local itemsBefore = 0
local function rowsShown()
    local dates = {}
    for k = itemsBefore + 1, #listItems do dates[#dates + 1] = listItems[k].MissionTitle._text end
    return dates
end
assert(controlsMade, "game list controls not used for 35 raids")
do -- 0.50.14: two symbols in the row of the co-op raid, none in the others
    local symbols = 0
    for _, w in ipairs(created) do
        if w._kind == "Overlay" then
            for _, child in ipairs(w._children or {}) do
                if child._kind == "HorizontalBox" and w._children[1].MissionTitle then symbols = symbols + #child._children end
            end
        end
    end
    assert(not table.concat(logs, "\n"):find("Co-op symbols failed", 1, true), table.concat(logs, "\n"))
    assert(symbols > 0 and symbols % 2 == 0, "co-op symbols in the list: " .. symbols)
    local letter = false -- no picture of "Third": the letter
    for _, w in ipairs(created) do letter = letter or (w._kind == "TextBlock" and w._text == "T") end
    assert(data.pictureReads > 0 and letter, "a picture for one, the first letter for the other")
end
assert(controlsMade.TotalSightCountText._text == "2" and controlsMade.SightIndexText._text == "1", "page texts")
before, itemsBefore = #created, #listItems
clickInner(controlsMade.RightButton.Button)
assert(controlsMade.SightIndexText._text == "2", "next page not shown")
local shown = rowsShown()
-- page 2: raids 5..1 as rows, plus the selected raid's date in the detail (raid 35)
assert(#shown == 5, "page 2 should show raids 5..1, got " .. #shown)
assert(shown[1] == many[5].date and shown[5] == many[1].date, "page 2 order")
local firstItem = listItems[itemsBefore + 1]
assert(firstItem.Progression._text == "EXTRACTED" or firstItem.Progression._text == "KIA", "result not in the status field")
assert(firstItem.MissionFactionText._text:find(" · ", 1, true), "map and time not in the visible subtitle")
assert(firstItem.MissionFactionText._text:find("Delta  ·  ", 1, true) == 1, "map name without LVL_: " .. firstItem.MissionFactionText._text)
-- the detail still shows the selected raid (the newest, 35)
local detailSeen = false
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "TextBlock" and w._text and w._text:find(many[35].date .. "     ", 1, true) == 1 then detailSeen = true end
end
assert(detailSeen, "detail of the selected raid missing")
-- a click on a row selects that raid
before = #created
local secondRow = listItems[itemsBefore + 2]
assert(secondRow.NotTracked._visibility == 1, "unread marker not hidden")
clickInner(secondRow.Button.Button) -- second row on page 2 = raid 4
detailSeen = false
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "TextBlock" and w._text and w._text:find(many[4].date .. "     ", 1, true) == 1 then detailSeen = true end
end
assert(detailSeen, "click on a row did not select the raid")
local selectedRow = listItems[#listItems - 3] -- rebuilt page 2: raid 4 is its second row
assert(selectedRow.MissionTitle._text == many[4].date and selectedRow.Button._selected == true, "game selection not set on the chosen row")
-- A KIA raid shows its kill shot: "KILLED BY" with the weapon, the zone framed red on the body map
if many[1].death then
    local seenKilledBy, seenWeapon = false, false
    for k = before + 1, #created do
        local w = created[k]
        if w._kind == "TextBlock" and w._text == "KILLED BY" then seenKilledBy = true end
        if w._kind == "TextBlock" and w._text == "RGO Grenade" then seenWeapon = true end
    end
    assert(seenKilledBy and seenWeapon, "kill shot of a KIA raid missing")
    local seenExplosion = false
    for k = before + 1, #created do
        if created[k]._kind == "TextBlock" and created[k]._text == "Explosion · Thorax" then seenExplosion = true end
    end
    assert(seenExplosion, "grenade death must read Explosion · Thorax (the game reports a hit zone for the blast)")
end
local headers = 0
for k = before + 1, #created do if created[k]._kind == "TextBlock" and created[k]._text == "RAID" then headers = headers + 1 end end
assert(headers == 0, "RAID header still shown in the history detail")
-- Completed missions of the selected raid: MISSIONS list items in the detail
many[4].missions = { { title = "OPR_205_RR", faction = "UICS", kind = "operation", type = "ReconPatrol", xp = 1250,
        hint = "Search the quarry office", loyalty = { { faction = "BLUEFOR", value = 2 }, { faction = "OPFOR", value = -0.5 } } },
    { title = "RECONNAISSANCE - QUARRY", faction = "OPFOR", kind = "task" } }
local itemsBeforeMissions = #listItems
before = #created
clickInner(gameButtons[2].Button) -- the Raid List again: raid 4 stays selected
local missionTitles = {}
for k = itemsBeforeMissions + 1, #listItems do
    local item = listItems[k]
    missionTitles[item.MissionTitle._text] = item
end
local op = missionTitles["OPR_205_RR"]
assert(op, "completed operation not listed")
assert(op.MissionFactionText._text == "Operation  ·  UICS  ·  Recon Patrol  ·  1,250 XP  ·  UICS +2 REP  ·  IGC -0.5 REP"
    and op.Progression._text == "COMPLETED", "operation row texts: " .. tostring(op.MissionFactionText._text))
-- 0.29.3: briefing and hint in the hover text of the item's inner button, not as lines below
local opInner = op.Button.Button
assert(rawget(op.Button, "bIsSelectable") == false, "mission rows must not be selectable")
rawset(opInner, "IsHovered", function() return true end); statsUi.frame() -- the tip comes on the first hover
rawset(opInner, "IsHovered", function() return false end)
local tipWidget = rawget(opInner, "_tipWidget")
local opTip = rawget(opInner, "_tip") or (tipWidget and rawget(tipWidget, "Text") and rawget(tipWidget.Text, "_text"))
assert(type(opTip) == "string" and opTip:find("Search the quarry office", 1, true), "mission hint not in the hover text: " .. tostring(opTip))
assert(missionTitles["RECONNAISSANCE - QUARRY"]._visibility == 3, "mission rows without a text must ignore the mouse")
assert(statsUi.plainBriefing("<strong>IGC</> has a <italic>new</> mission") == "IGC has a new mission", "briefing tags not removed")
assert(statsUi.plainBriefing("Operation Lock: <strongitali...") == "Operation Lock: ...", "a tag cut off at the end must go")
assert(statsUi.plainBriefing(string.rep("word ", 30)):find("\n", 1, true), "long briefing not broken into lines")
assert(missionTitles["RECONNAISSANCE - QUARRY"].MissionFactionText._text == "Task  ·  IGC", "task row")
local seenSection = false
for k = before + 1, #created do
    if created[k]._kind == "TextBlock" and created[k]._text == "COMPLETED MISSIONS" then seenSection = true end
end
assert(seenSection, "section COMPLETED MISSIONS missing")

-- Kills beside the body maps: a click on a kill shows its hits on the enemy map
local function textSeen(from, value)
    for k = from + 1, #created do
        if created[k]._kind == "TextBlock" and created[k]._text and created[k]._text:find(value, 1, true) == 1 then return true end
    end
    return false
end
assert(textSeen(before, "HITS DEALT · "), "body map of all hits dealt missing")
-- the raid list and the kill rows scroll on their own (game scroll boxes), the detail stays
local scrolls = 0
for k = before + 1, #created do if created[k]._kind == "W_IRR_ScrollBox_C" then scrolls = scrolls + 1 end end
assert(scrolls == 2, "raid list and kill rows need their own scroll boxes, got " .. scrolls)
assert(not textSeen(before, "Click a kill"), "the click hints went in 0.29.0 (hover texts)")
local killRows = {}
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "Button" and w._children[1] and w._children[1]._kind == "Overlay" then killRows[#killRows + 1] = w end
end
local deathRows = many[4].death and 1 or 0
assert(#killRows == #many[4].killList + deathRows, "kill rows not clickable: " .. #killRows .. " of " .. #many[4].killList + deathRows)
assert(many[4].killList[1].zones, "kill without its hits per zone")
before = #created
clickInner(killRows[1])
assert(textSeen(before, "HITS ON KILL 1 · "), "click on a kill did not show its hits")
assert(not textSeen(before, "HITS DEALT · "), "all hits still shown with a kill selected")
-- the same kill again: all hits
local again
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "Button" and w._children[1] and w._children[1]._kind == "Overlay" then again = w; break end
end
before = #created
clickInner(again)
assert(textSeen(before, "HITS DEALT · "), "second click did not go back to all hits")
-- another tab and back: the selected raid stays (0.14.2: it jumped back to the newest)
active = "Deploy"; statsUi.frame()
active = "Stats"; statsUi.frame()
before = #created
clickInner(gameButtons[2].Button)
assert(textSeen(before, many[4].date .. "     "), "selected raid lost after switching tabs")
-- the player's death (last row) is clickable: the killer's hits on the left map
if many[4].death then
    assert(many[4].death.zones, "death without the killer's hits per zone")
    local deathRow
    for k = before + 1, #created do
        local w = created[k]
        if w._kind == "Button" and w._children[1] and w._children[1]._kind == "Overlay" then deathRow = w end
    end
    before = #created
    clickInner(deathRow)
    assert(textSeen(before, "HITS BY YOUR KILLER · "), "click on the death did not show the killer's hits")
end

-- Overall: a column of the kill distances lists its kills, a kill opens the Raid List (0.19.1)
data.killDistances = function(hidden, range) return history.killDistances(data.list, hidden, range) end
data.averages = function(exceptId) return history.averages(data.list, exceptId) end
-- one extra raid with a single far kill: the last column has 1 kill (removed below)
local farRaid = {}
for key, value in pairs(many[1]) do farRaid[key] = value end
farRaid.date, farRaid.id = "2026-12-31 23:59", (many[1].id or 0) + 999999
farRaid.killList = { { distance = 777, weapon = "MPX", faction = "UICS", bodyPart = "Head", hits = 1, zones = { Head = 1 } } }
farRaid.death = nil
many[#many + 1] = farRaid
before = #created
clickInner(gameButtons[1].Button)
assert(statsUi.currentPage() == "overall", "overall not opened")
assert(not textSeen(before, "Click a column to list its kills"), "the column hint went in 0.29.0")
local columnButtons = {}
-- the kill distances end where the form chart (0.22.0) begins
local function chartEnd(from)
    for k = from + 1, #created do
        if created[k]._kind == "TextBlock" and created[k]._text == "FORM" then return k end
    end
    return #created
end
for k = before + 1, chartEnd(before) do
    local w = created[k]
    local inner = w._kind == "Button" and w._children[1]
    if inner and inner._kind == "SizeBox" and inner._children[1] and inner._children[1]._kind == "Overlay" then
        columnButtons[#columnButtons + 1] = w
    end
end
assert(#columnButtons > 0, "no clickable columns")
-- the last column with kills: fewer kills than the tallest one
local chartNow = history.killDistances(data.list)
local filled = {}
for _, bin in ipairs(chartNow.bins) do if bin.count > 0 then filled[#filled + 1] = bin end end
if chartNow.overflow and chartNow.overflow.count > 0 then filled[#filled + 1] = chartNow.overflow end
local lastBin = filled[#filled]
local lastTitle = (lastBin == chartNow.overflow) and ("KILLS FROM " .. lastBin.from .. " M") or ("KILLS " .. lastBin.from .. "–")
assert(#columnButtons == #filled, "one button per column with kills")
before = #created
clickInner(columnButtons[#columnButtons])
assert(statsUi.currentPage() == "overall", "a column click must stay on Overall")
assert(textSeen(before, lastTitle), "kills of the column not listed")
local rangeRows = {}
for k = before + 1, chartEnd(before) do
    local w = created[k]
    if w._kind == "Button" and w._children[1] and w._children[1]._kind == "Overlay" then rangeRows[#rangeRows + 1] = w end
end
local hiddenRows = 0
for _, w in ipairs(rangeRows) do if w._visibility == 2 then hiddenRows = hiddenRows + 1 end end
local tallest = 0
for _, bin in ipairs(history.killDistances(data.list).bins) do tallest = math.max(tallest, bin.count) end
assert(#rangeRows == tallest, "the list must keep the height of the tallest column: " .. #rangeRows .. " rows, tallest " .. tallest)
assert(lastBin.count < tallest and hiddenRows == tallest - lastBin.count, "placeholder rows must be hidden: " .. hiddenRows)
for k = #rangeRows, 1, -1 do if rangeRows[k]._visibility == 2 then table.remove(rangeRows, k) end end
assert(#rangeRows > 0, "kill rows of the column not clickable")
before = #created
clickInner(rangeRows[1])
assert(statsUi.currentPage() == "history", "a kill of the column must open the Raid List")
assert(textSeen(before, "HITS ON KILL "), "the kill must be selected in the Raid List")
-- and its row is scrolled into the middle of the kill list, a few frames later
local scrolledTo
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "W_IRR_ScrollBox_C" then
        rawset(w, "ScrollWidgetIntoView", function(self, widget, animate, destination)
            scrolledTo = { widget = widget, destination = destination }
        end)
    end
end
for _ = 1, 5 do statsUi.frame() end
assert(scrolledTo and scrolledTo.destination == 2 and scrolledTo.widget._kind == "Button", "the chosen kill was not scrolled into view")
-- back to Overall: the column stays open; a second click closes it
before = #created
clickInner(gameButtons[1].Button)
assert(textSeen(before, lastTitle), "the clicked column must stay open in the hideout")
columnButtons = {}
for k = before + 1, chartEnd(before) do
    local w = created[k]
    local inner = w._kind == "Button" and w._children[1]
    if inner and inner._kind == "SizeBox" and inner._children[1] and inner._children[1]._kind == "Overlay" then
        columnButtons[#columnButtons + 1] = w
    end
end
before = #created
clickInner(columnButtons[#columnButtons])
assert(not textSeen(before, lastTitle), "second click must close the list")

table.remove(many) -- the extra far raid
-- Weapon Stats: the game's column heads sort the table
local headersBefore = #columnHeads
clickInner(gameButtons[3].Button)
assert(statsUi.currentPage() == "weapons", "weapon stats not opened")
local function headNamed(name)
    for k = headersBefore + 1, #columnHeads do -- the weapons table comes before the ammunition table
        if columnHeads[k]["Section Name"] and columnHeads[k]["Section Name"]._text == name then return columnHeads[k] end
    end
end
local function weaponOrder()
    local names = {}
    for k = before + 1, #created do
        local w = created[k]
        if w._kind == "TextBlock" and (w._text == "Sig Sauer MCX Virtus" or w._text == "RGO Grenade" or w._text == "MPX" or w._text == "AK-74M") then
            names[#names + 1] = w._text
        end
    end
    return names
end
local shotsHead = headNamed("SHOTS")
assert(shotsHead, "no game column head SHOTS")
before = #created; headersBefore = #columnHeads
clickInner(shotsHead.BackgroundButton.Button)
local order = weaponOrder()
assert(#order >= 2, "weapons not shown after sorting")
local desc = table.concat(order, ",")
shotsHead = headNamed("SHOTS")
assert(shotsHead.Arrow._visibility ~= 1 and shotsHead.Arrow._visibility ~= 2, "sort arrow hidden on the sorted column (ascending)")
-- first click ascending: arrow up as it is (0.14.0 hid it), second click turned down
assert(shotsHead.Arrow._angle == 0, "ascending arrow must point up")
assert(shotsHead.Arrow._removed, "sort arrow must be taken out of the head and put in front of the word")
before = #created; headersBefore = #columnHeads
clickInner(shotsHead.BackgroundButton.Button)
local asc = table.concat(weaponOrder(), ",")
shotsHead = headNamed("SHOTS")
assert(shotsHead.Arrow._angle == 180 and shotsHead.Arrow._visibility ~= 2, "descending arrow must point down")
assert(desc ~= asc, "second click did not reverse the order (" .. desc .. ")")
-- Body zones clickable (0.21.0). Weapon Stats: the dealt soldier beside
-- lists the weapons with hits there and adds the zone to the table.
local function zoneButton(build, zone)
    assert(build and build.zones, "soldier without clickable zones")
    return build.zones[zone].buttons[1]
end
before = #created
clickInner(zoneButton(builds[#builds], "Head"))
local zoneTexts = textsSince(before)
assert(zoneTexts:find("HEAD · HITS BY WEAPON", 1, true), "no weapon list for the clicked zone")
-- 0.31.1: your own soldier is clickable too and lists what hit you there
assert(builds[#builds].zones and builds[#builds - 1].zones, "both soldiers beside the pages must be clickable")
before = #created
clickInner(zoneButton(builds[#builds - 1], "Thorax"))
assert(textsSince(before):find("THORAX · HIT BY", 1, true), "no list of what hit you there")
clickInner(zoneButton(builds[#builds - 1], "Thorax")) -- off again
-- the Raid List: a click on a zone of the dealt soldier marks the kills
clickInner(gameButtons[2].Button)
before = #created
local dealtBuild = builds[#builds]
clickInner(zoneButton(dealtBuild, "Thorax"))
local raidZoneTexts = textsSince(before)
local marked = raidZoneTexts:match("KILLS · THORAX · (%d+)")
assert(marked and tonumber(marked) > 0, "kill list title must count the kills with thorax hits")
assert(raidZoneTexts:find("Click the body part again", 1, true), "hint to clear the zone missing")
-- kill rows end with their time (h:mm:ss); the other kills are hidden (0.21.3)
local function killTimes(texts)
    local count = 0
    for line in texts:gmatch("[^\n]+") do if line:match("^%d+:%d%d:%d%d$") then count = count + 1 end end
    return count
end
-- a second click on the same zone shows all kills again
before = #created
clickInner(zoneButton(builds[#builds], "Thorax"))
local allTexts = textsSince(before)
assert(not allTexts:find("KILLS · THORAX", 1, true), "second click must clear the zone")
-- two times outside the kill rows (first contact, time in combat)
assert(killTimes(raidZoneTexts) == tonumber(marked) + 2 and killTimes(allTexts) > killTimes(raidZoneTexts),
    "kills without thorax hits must be hidden while the zone is selected")
print("stats-test ok: body zones clickable (weapons " .. "and raid list, " .. marked .. " kills with thorax hits)")
-- 0.21.5: a weapon in the kill list opens Weapon Stats of this raid, the weapon marked
local function textIn(widget, depth)
    if not widget or depth > 8 then return nil end
    if widget._kind == "TextBlock" then return widget._text end
    for _, child in ipairs(widget._children or {}) do
        local found = textIn(child, depth + 1)
        if found then return found end
    end
end
local link, linkWeapon
for k = before + 1, #created do
    local w = created[k]
    local label = w._kind == "Button" and w._children[1]
    if label and label._kind == "VerticalBox" and #label._children == 2 and label._children[1]._kind == "TextBlock"
        and label._children[2]._kind == "SizeBox" then
        link, linkWeapon = w, label._children[1]._text
        break
    end
end
assert(link, "no weapon link in the kill list")
before = #created
clickInner(link)
local weaponTexts = textsSince(before)
assert(statsUi.currentPage() == "weapons", "weapon link did not open Weapon Stats")
local markedRows = {}
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "Overlay" and #w._children == 3 then
        local tint = w._children[2]._color
        if type(tint) == "table" and math.abs((tint.A or 0) - 0.22) < 0.001 then markedRows[#markedRows + 1] = textIn(w._children[3], 0) end
    end
end
assert(#markedRows == 1 and markedRows[1] == linkWeapon, "the clicked weapon must be the one marked row: " .. table.concat(markedRows, ","))
local scopeRaid = false
for _, c in ipairs(selectedCalls) do if c[1] == toggleNamed("Selected raid  ·  ", 3) then scopeRaid = c[2] end end
assert(scopeRaid, "Weapon Stats must show the selected raid after the weapon link")
print("stats-test ok: weapon link from the kill list (" .. linkWeapon .. ") to Weapon Stats of the raid")

-- 0.22.0: graphs ---------------------------------------------------------------
-- records over time: the first raid only sets the bests
local recs = history.recordHistory({
    { kills = 25, hits = 50, longestKill = 80, shots = 40, accuracy = 30 },
    { kills = 2, hits = 2, longestKill = 120, shots = 10, accuracy = 90 },
    { kills = 30, hits = 45, longestKill = 60, shots = 50, accuracy = 40 },
    { kills = 20, hits = 40, longestKill = 60, shots = 50, accuracy = 40 },
})
local byKey = {}
for _, r in ipairs(recs) do byKey[r.key .. r.raid] = r end
assert(#recs == 4 and byKey.fewestHits3 and byKey.fewestHits3.before == 2 and byKey.fewestHits3.value == 1.5 and byKey.longestKill2
    and byKey.mostKills3 and byKey.bestAccuracy3 and byKey.bestAccuracy3.before == 30, "record history")
assert(recs[1].raid == 3, "newest records first")
-- 0.24.0: averages of the other raids and the arrows
local few = { { id = 1, kills = 10 }, { id = 2, kills = 20 } }
assert(history.averages(few) == nil, "no averages below three raids")
local three = { { id = 1, kills = 10, shots = 0, accuracy = nil }, { id = 2, kills = 20, shots = 50, accuracy = 40 },
    { id = 3, kills = 30, shots = 60, accuracy = 50 }, { id = 4, kills = 99, shots = 10, accuracy = 90 } }
local avg = history.averages(three, 4)
assert(avg and avg.raids == 3 and avg.kills == 20, "average of the other raids")
assert(avg.accuracy == nil, "accuracy needs three raids with shots")
assert(history.trend(30, 20, true).up and history.trend(30, 20, true).good, "above average is good")
assert(not history.trend(30, 20, false).good, "more damage taken is bad")
assert(history.trend(21, 20, true).flat, "within 10 % a flat mark instead of an arrow (0.25.2)")
assert(history.trend(3, 2, true, 1).flat and history.trend(4, 2, true, 1).up, "slack for small counts")
assert(history.trend(nil, 20, true) == nil, "no value, no arrow")
-- Overall: faction bar, form (three metrics), loot, records
local function overlayButtons(from, to)
    local out = {}
    for k = from + 1, to or #created do
        local w = created[k]
        local inner = w._kind == "Button" and w._children[1]
        if inner and inner._kind == "SizeBox" and inner._children[1] and inner._children[1]._kind == "Overlay" then out[#out + 1] = w end
    end
    return out
end
before = #created
clickInner(gameButtons[1].Button)
local overallTexts = textsSince(before)
for _, expected in ipairs({ "FORM", "AVERAGE OF THE LAST 10", "LOOT PER RAID", "TOTAL $", "RECORDS OVER TIME", "EXTRACTED",
    "MISSIONS AND OPERATIONS", "PAPERWORK", "Hideout", "DAMAGE TAKEN / KILL" }) do
    assert(overallTexts:find(expected, 1, true), "Overall graph text missing: " .. expected)
end
local formStart
for k = before + 1, #created do if created[k]._kind == "TextBlock" and created[k]._text == "FORM" then formStart = k break end end
local formBars = overlayButtons(formStart)
assert(#formBars >= #data.list, "one clickable bar per raid on the form chart (" .. #formBars .. ")")
local kills = toggleNamed("Kills", 3)
assert(kills and toggleNamed("Accuracy", 3) and toggleNamed("Hits / kill", 3), "form metric toggles missing")
before = #created
clickInner(kills.Button)
assert(statsUi.currentPage() == "overall" and textsSince(before):find("FORM", 1, true), "form metric switch")
;(function() -- 0.46.0: damage taken per kill; the average is all damage by all kills
    local toggle = toggleNamed("Damage taken / kill", 4)
    assert(toggle, "no toggle for the damage taken per kill")
    local start, damage, count = #created, 0, 0
    clickInner(toggle.Button)
    for k = math.max(1, #data.list - 9), #data.list do damage, count = damage + (data.list[k].damageTaken or 0), count + data.list[k].kills end
    local expected = string.format("AVERAGE OF THE LAST 10: %.1f%%", damage / count)
    assert(textsSince(start):find(expected, 1, true), expected .. " missing")
    before = start
    -- 0.46.1: the scale ends where the outliers begin, from all values (the user's raids)
    local real = { 40.7, 2.9, 0.4, 0.6, 0, 0, 1.1, 0, 0, 0, 5.1, 0.1, 0, 0, 0.2, 1.3, 1.3, 2.6, 23.1, 4.7, 48.3, 1.3, 1.1, 3.4, 0, 2.8, 0, 0, 0.4, 0.6, 0, 5.5, 3.2, 6.4 }
    local top = statsUi.scaleTop(real, #real)
    assert(top and top > 6.4 and top < 23.1, "the scale must end between the usual raids and the outliers: " .. tostring(top))
    assert(statsUi.scaleTop({ 1, 2, 3, 4, 5, 6, 7, 8, 9 }, 9) == nil, "no outlier, the whole scale")
    assert(statsUi.scaleTop({ 1, 1, 50 }, 3) == nil and statsUi.scaleTop({ 0, 0, 0, 0, 0, 0, 0, 0, 9 }, 9) == nil, "too few or only zeros")
    -- the chart itself with an outlier: cut off, and said below
    local whole = {}
    for k, r in ipairs(data.list) do whole[k] = r end
    for k, value in ipairs(real) do data.list[k] = setmetatable({ kills = 10, damageTaken = value * 10 }, { __index = whole[1] }) end
    start = #created
    clickInner(toggleNamed("Kills", #gameButtons - 40).Button)
    clickInner(toggleNamed("Damage taken / kill", #gameButtons - 40).Button)
    assert(textsSince(start):find("Bars with a gap go beyond the scale, which ends at ", 1, true), "the limit of the scale is not named")
    for k = #real, 1, -1 do data.list[k] = whole[k] end
    start = #created
    clickInner(toggleNamed("Kills", #gameButtons - 40).Button)
    assert(not textsSince(start):find("Bars with a gap", 1, true), "only the damage per kill is cut off")
    before = start
    -- who the damage came from: a boss apart from his faction
    local note, tip = statsUi.takenFrom({ armor = { hits = 4, pieces = { { item = "ID_LBT_Rig", loss = 45, full = 100 }, { item = "ID_Helmet", loss = 0, full = 80 } } }, timeline = { takenInfo = {
        { faction = "UICS", role = "Assault", damage = 10.4 }, { faction = "UICS", damage = 20 }, { faction = "VLF", damage = 12 },
        { faction = "UICS", role = "Boss · Monstera", damage = 97 }, { faction = "IGC", damage = 0.2 } } } })
    assert(note == "MONSTERA 97% · UICS 30%", note)
    assert(tip == "Damage taken from:\nBoss Monstera: 97%\nUICS: 30%\nVLF: 12%\n100% = full health, after armor\n\nHits caught by armor: 4\nLBT Rig: 45% worn down", tip)
    assert(statsUi.takenFrom({}) == nil, "a raid without hits taken")
    note, tip = statsUi.takenFrom({ armor = { hits = 0, pieces = {} } })
    assert(note == nil and tip == nil, "no hit caught by the armour: not mentioned (test 0.46.1)")
    assert(statsUi.takenFrom({ timeline = { takenInfo = { { faction = "IGC", role = "Boss", damage = 5 } } } }) == "BOSS 5%", "a boss without a name")
end)()
-- a bar opens its raid in the Raid List; the raids get their own ids and
-- kills, so the detail has an average to compare with (0.24.0)
local savedRaids = {}
for i, r in ipairs(data.list) do
    savedRaids[i] = r
    local copy = setmetatable({ id = 1000 + i, kills = i }, { __index = r })
    -- hits taken with their shooter (0.25.0); the fixtures' hits on the player have no clock
    copy.timeline = { dealt = {}, heals = {}, taken = { 60, 300 }, takenInfo = {
        { part = "Thorax", damage = 12.4, distance = 41, weapon = "AK-74M", faction = "UICS", role = "Assault" },
        { part = "LeftLeg", damage = 3.2, distance = 18, weapon = "Benelli M2", faction = "VLF" } } }
    data.list[i] = copy
end
for k = before + 1, #created do if created[k]._kind == "TextBlock" and created[k]._text == "FORM" then formStart = k break end end
before = #created
clickInner(overlayButtons(formStart)[1])
assert(statsUi.currentPage() == "history", "a form bar must open the Raid List")
-- the Raid List: the combat timeline with clickable kill markers
local timelineTexts = textsSince(before)
if #data.list >= 4 then
    assert(timelineTexts:find("AVG ", 1, true) and #arrows > 0, "raid detail must compare with the average")
    assert(not timelineTexts:find("▲", 1, true) and not timelineTexts:find("▼", 1, true),
        "trend arrows are images: the game's font has no triangles")
end
assert(not timelineTexts:find("COMBAT TIMELINE", 1, true) and timelineTexts:find("HITS TAKEN", 1, true), "the combat timeline must be gone (0.35.4)")
for i, r in ipairs(savedRaids) do data.list[i] = r end
-- Weapon Stats: usage and accuracy bars, a click marks the weapon
data.ammo = { { ammo = "9x19 AP6x3", shots = 12, hits = 8, kills = 2, lethality = 0.25,
    bands = { close = { hits = 8, kills = 2 }, medium = { hits = 0, kills = 0 }, far = { hits = 0, kills = 0 } },
    byWeapon = { { weapon = "ID_MPX", hits = 8, kills = 2 } } },
    { ammo = "762x51 M80", shots = 90, hits = 70, kills = 49,
    bands = { close = { hits = 40, kills = 20 }, medium = { hits = 20, kills = 18 }, far = { hits = 10, kills = 10 } },
    byWeapon = { { weapon = "ID_SR-25", hits = 70, kills = 49 } } } } -- 0.35.5: an ammunition row for the checks below
data.armor = { { item = "Wartech-TV-110 Armored Rig", hits = 9, loss = 124.6, full = 125 } } -- and an armour piece: 13.8 lost per hit
clickInner(gameButtons[3].Button)
before = #created
clickInner(toggleNamed("All raids", 3).Button)
-- 0.35.7: the hover text of an ammunition row breaks the lethality down by
-- weapon; the row has no click, its frame carries the hover text itself
do
    local parentOf = {}
    for j = before + 1, #created do
        for _, child in ipairs(rawget(created[j], "_children") or {}) do parentOf[child] = created[j] end
    end
    local tip
    for k = #created, before + 1, -1 do
        local w = created[k]
        if w._kind == "TextBlock" and w._text == "9x19 AP6x3" then
            local up = w
            while up and not tip do
                tip = rawget(up, "_tip") or (rawget(up, "_tipWidget") and rawget(up._tipWidget, "Text") and rawget(up._tipWidget.Text, "_text"))
                up = parentOf[up]
            end
            break
        end
    end
    assert(tip and tip:find("By weapon", 1, true) and tip:find("Close, under 50 m: 2 kills / 8 hits", 1, true) and tip:find("MPX: 2 kills / 8 hits", 1, true) and not tip:find("Far", 1, true), "lethality hover text: " .. tostring(tip))
end
-- 0.45.0: lethality by distance; a ratio from 20 hits on, kills/hits below, "–" without hits
do
    local checked = false
    for head = before + 1, #created do
        if created[head]._kind == "TextBlock" and created[head]._text == "AMMUNITION" then
            local dashes, cells = 0, 0
            for k = head + 1, math.min(#created, head + 200) do
                local w = created[k]
                if w._kind == "TextBlock" and w._text == "MEDICAL" then break end
                if w._kind == "TextBlock" then cells = cells + 1; if w._text == "–" then dashes = dashes + 1 end end
            end
            if cells >= 3 then
                assert(dashes == 2, "only the two distances without hits show dashes: " .. dashes)
                local near = textsSince(head - 1):sub(1, 600)
                for _, expected in ipairs({ "2/8", "0.70", "0.50", "0.90", "10/10" }) do
                    assert(near:find("\n" .. expected .. "\n", 1, true), expected .. " missing: " .. near:gsub("\n", "|"))
                end
                checked = true
                break
            end
        end
    end
    if not checked then
        local seen = {}
        for k = before + 1, #created do
            if created[k]._kind == "TextBlock" and created[k]._text == "AMMUNITION" then
                for j = k, math.min(#created, k + 25) do if created[j]._kind == "TextBlock" then seen[#seen + 1] = tostring(created[j]._text) end end
                break
            end
        end
        error("no ammunition table with rows: " .. table.concat(seen, "|"))
    end
    assert(textsSince(before):find("\n100%\n11.1%\n", 1, true), "durability lost per hit missing")
end
-- 0.45.0: thin values stay behind the sound ones in both directions
;(function()
    local start = before
    for _ = 1, 2 do
        local head
        for _, w in ipairs(columnHeads) do
            if w["Section Name"] and w["Section Name"]._text == "CLOSE" then head = w end
        end
        assert(head, "no head CLOSE")
        start = #created
        clickInner(head.BackgroundButton.Button)
        local texts = textsSince(start)
        local sound, thin = texts:find("762x51 M80", 1, true), texts:find("9x19 AP6x3", 1, true)
        assert(sound and thin and sound < thin, "a thin value came before a sound one")
    end
    before = start
end)()
assert(textsSince(before):find("USAGE · ACCURACY", 1, true), "weapon bars missing")
-- a weapon bar marks its weapon in the table (and is selected itself)
local usageStart
for k = before + 1, #created do if created[k]._kind == "TextBlock" and created[k]._text == "USAGE · ACCURACY" then usageStart = k break end end
local usageRow
for k = usageStart + 1, #created do
    local w = created[k]
    if w._kind == "Button" and w._children[1] and w._children[1]._kind == "Overlay" then usageRow = w break end
end
assert(usageRow, "weapon bar rows not clickable")
before = #created
clickInner(usageRow)
local markedWeapons = 0
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "Overlay" and #w._children == 3 and type(w._children[2]._color) == "table"
        and math.abs((w._children[2]._color.A or 0) - 0.22) < 0.001 then markedWeapons = markedWeapons + 1 end
end
assert(markedWeapons == 1, "a weapon bar click must mark one table row: " .. markedWeapons)
print("stats-test ok: graphs (form, loot, factions, records, missions of all raids, weapon bars)")
-- Data (0.25.1): the page shows the summary and runs export, import and reset
local storageCalls = {}
data.storage = {
    summary = function() return { raids = #data.list, first = "2026-12-01 20:28", last = "2026-12-28 20:27", bytes = 3 * 1048576 } end,
    export = function() storageCalls[#storageCalls + 1] = "export"; return true, "export-20261218-2100.json", #data.list end,
    files = function() return { { name = "export-20261218-2100.json", raids = 35, exported = 1797620000, kind = "export" } } end,
    import = function(name, mode) storageCalls[#storageCalls + 1] = mode .. ":" .. name; return true, { added = 0, skipped = 35 } end,
    reset = function() storageCalls[#storageCalls + 1] = "reset"; return true, "backup-20261218-2101.json" end,
    delete = function(name) storageCalls[#storageCalls + 1] = "delete:" .. name; return true end,
}
before = #created
clickInner(gameButtons[4].Button)
assert(statsUi.currentPage() == "data", "the Data sub-tab must open the Data page")
local dataTexts = textsSince(before)
assert(dataTexts:find("SIZE ON DISK", 1, true) and dataTexts:find("3.0 MB", 1, true) and dataTexts:find("EXPORT", 1, true)
    and dataTexts:find("export-20261218-2100.json", 1, true), "Data page content missing")
local from = #gameButtons
local function dataButton(caption)
    for k = #gameButtons, 5, -1 do
        if gameButtons[k].Text and gameButtons[k].Text._text == caption then return gameButtons[k] end
    end
end
before = #created
clickInner(dataButton("Export").Button)
assert(storageCalls[1] == "export" and textsSince(before):find("35 raids exported to export-20261218-2100.json", 1, true),
    "export result missing")
-- an import file is chosen by clicking its row, then Merge or Replace
local fileRow
for k = before + 1, #created do
    local w = created[k]
    if w._kind == "TextBlock" and w._text == "export-20261218-2100.json" then fileRow = k end
end
assert(fileRow, "import file row missing")
local rowButton
for k = fileRow, #created do
    local w = created[k]
    if w._kind == "Button" and w._children[1] and w._children[1]._kind == "Overlay" then rowButton = w break end
end
assert(rowButton, "import file row not clickable")
clickInner(rowButton)
assert(dataButton("Merge") and dataButton("Replace"), "Merge and Replace must appear for a chosen file")
clickInner(dataButton("Merge").Button)
assert(storageCalls[2] == "merge:export-20261218-2100.json", "merge not called: " .. tostring(storageCalls[2]))
-- Reset needs a second click
clickInner(dataButton("Reset").Button)
assert(#storageCalls == 2 and dataButton("Click again to delete all 35 raids"), "Reset must ask first")
clickInner(dataButton("Click again to delete all 35 raids").Button)
assert(storageCalls[3] == "reset", "second click must reset")
assert(statsUi.currentPage() == "data", "the page stays on Data after a reset")
-- Delete beside a file (0.25.4): the first click asks, the second deletes
local function linkAfter(caption)
    local from
    for k = #created, 1, -1 do
        if created[k]._kind == "TextBlock" and created[k]._text == caption then from = k break end
    end
    assert(from, "no text " .. caption)
    for k = from + 1, #created do if created[k]._kind == "Button" then return created[k] end end
end
local deleteLink = linkAfter("Delete")
local postedBefore = #posted
clickInner(deleteLink)
assert(#posted > postedBefore, "a click on our own button must play the game's click sound")
assert(#storageCalls == 3, "the first click on Delete must only ask")
-- hover texts (0.26.0): given on the first hover, the game's tooltip or the engine's text
assert(deleteLink._tip == "Delete this file; needs a second click" or deleteLink._tipWidget,
    "the Delete link must get its hover text")
clickInner(linkAfter("Confirm?"))
assert(storageCalls[4] == "delete:export-20261218-2100.json", "delete not called: " .. tostring(storageCalls[4]))
print("stats-test ok: Data page (summary, export, import merge, reset and delete after a second click)")
-- Raid map (0.31.0, backlog no. 21): Summary | Map over the Raid List detail
do
    data.raidRecord = function()
        return { startedAt = 1000, startClock = 1000, map = "LVL_Quarry",
            world = { volumes = { { at = { -875.2, -565.7, 58.1 }, size = 125000,
                texture = "Texture2D /Game/Blueprints/MissionSystem/Textures/Minimaps/T_LVL_Quarry_Minimap_X.T_LVL_Quarry_Minimap_X" } },
                weatherNow = { preset = "Cloudy", name = "Cloudy" } },
            weatherChanges = { { t = 40, weather = {}, now = { preset = "Rain", name = "Rain" } } },
            track = { { t = 3, x = -533.7, y = -789.4, z = 51, g = 20940, s = 20940 }, { t = 30, x = -600, y = -740, z = 53, g = 21100, s = 21100 },
                { t = 60, x = -650, y = -700, z = 53, g = 21300, s = 21300 } },
            mates = { { name = "Buddy", actors = { "Mate" } } }, -- 0.50.12: a co-op raid
            mateTrack = { { m = 1, t = 20, x = -540, y = -780, z = 51 }, { m = 1, t = 58, x = -640, y = -710, z = 53 } },
            events = { { kind = "death", clock = 1020, targetIsLocal = false,
                damage = { instigatorIsLocal = true, at = { -650, -720, 52 }, from = { -560, -770, 51 }, weapon = "ID_SR-25", distance = 100 } },
                { kind = "death", clock = 1035, target = "Bot", damage = { instigator = "Mate", at = { -640, -700, 52 }, from = { -600, -740, 51 }, weapon = "ID_AK-74M", distance = 40 } },
                { kind = "death", clock = 1040, target = "Mate", damage = { instigator = "Bot2", at = { -600, -740, 52 }, weapon = "ID_AKS-74U", distance = 7 } },
                { kind = "revived", clock = 1050, target = "Mate" } } }
    end
    local buttonsBefore = #gameButtons
    clickInner(gameButtons[2].Button) -- the Raid List
    local mapToggle = toggleNamed("Map", buttonsBefore)
    assert(mapToggle and toggleNamed("Summary", buttonsBefore), "Summary | Map missing over the detail")
    local before = #created
    buttonsBefore = #gameButtons
    clickInner(mapToggle.Button)
    local shown = textsSince(before)
    for _, expected in ipairs({ "TIME", "EVENT", "Kill", "Start", "0:01:00", "05:49", "Buddy", "Revived", "Buddy  ·  AK-74M", "Teammate events" }) do
        assert(shown:find(expected, 1, true), "raid map text missing: " .. expected .. " / " .. table.concat(logs, " | "))
    end
    -- 0.50.1: the "no map" note only without a minimap (it showed on every map since 0.48.1)
    assert(not shown:find("No map available", 1, true), "the no-map note shows on a map that has one")
    local raidmap = helpers.raidmap
    assert(raidmap.active(), "the raid map must be active while shown")
    -- 0.31.5: symbols instead of captions; Play is the button before "10x"
    local play
    for k = #gameButtons, buttonsBefore + 1, -1 do
        if gameButtons[k].Text and gameButtons[k].Text._text == "10x" then play = gameButtons[k - 1] break end
    end
    assert(play and play.Text._text == "", "Play missing (a symbol button before 10x)")
    assert(toggleNamed("Fit Route", buttonsBefore) and toggleNamed("Full Map", buttonsBefore), "Fit / Full missing")
    clickInner(play.Button)
    assert(raidmap.state.playing, "Play must start the replay")
    for _ = 1, 30 do statsUi.frame() end
    assert(raidmap.state.now > 0, "the replay does not move")
    for _, line in ipairs(logs) do assert(not line:find("Raid map frame failed", 1, true), line) end
    do -- 0.37.5: nothing selected: the event the replay is at is lit, until the next one
        local painted = {}
        for k = before + 1, #created do painted[k] = created[k]._color end
        raidmap.state.now = 25 -- past the kill at 20 s
        for _ = 1, 12 do statsUi.frame() end
        local changed = 0
        for k, color in pairs(painted) do if created[k]._color ~= color and created[k]._kind == "Image" then changed = changed + 1 end end
        assert(raidmap.state.selected == nil and changed >= 1, "the current event must be lit in the list")
    end
    raidmap.state.playing = false -- reaching the end would build the page anew under the test
    -- 0.31.2: the mouse wheel over the map (a scroll box of its own) zooms
    local wheelBox
    for k = #created, before + 1, -1 do
        local w = created[k]
        if not wheelBox and w._kind == "ScrollBox" and w._children[1] and #w._children[1]._children == 3 then wheelBox = w end
    end
    assert(wheelBox, "the map has no scroll box for the wheel")
    local offset = 400
    rawset(wheelBox, "GetScrollOffset", function() return offset end)
    rawset(wheelBox, "SetScrollOffset", function(_, value) offset = value end)
    statsUi.frame() -- ready: the box stands in the middle
    local spanBefore = raidmap.state.span
    offset = 460; statsUi.frame() -- wheel down
    assert(raidmap.state.span > spanBefore and offset == 400, "wheel down must zoom out and the box go back to the middle")
    for _ = 1, 20 do offset = 700; statsUi.frame() end
    assert(raidmap.state.zoom == "full", "far out ends at the whole map: " .. tostring(raidmap.state.zoom))
    offset = 300; statsUi.frame() -- wheel up
    assert(raidmap.state.zoom == "custom", "wheel up zooms in again: " .. tostring(raidmap.state.zoom) .. " " .. tostring(offset) .. " / " .. table.concat(logs, " | "):sub(-600))
    -- 0.31.5: pressing a timeline strip jumps there, held it follows the mouse
    local mouseX = 500
    local layoutLib = { GetMousePositionOnViewport = function() return { X = mouseX, Y = 300 } end,
        GetViewportScale = function() return 1 end, IsValid = function() return true end }
    local findBefore = StaticFindObject
    StaticFindObject = function(path)
        if path == "/Script/UMG.Default__WidgetLayoutLibrary" then return layoutLib end
        return findBefore(path)
    end
    local strip
    for k = #created, before + 1, -1 do
        local w = created[k]
        if w._kind == "Button" and w._children and w._children[1] and w._children[1]._kind == "SizeBox"
            and w._children[1]._width and math.abs(w._children[1]._width - 10) < 0.01 then strip = w break end
    end
    assert(strip, "no timeline strip")
    rawset(strip, "IsHovered", function() return true end)
    for _ = 1, 3 do statsUi.frame() end -- 0.35.12: the mouse over it first
    local held = true
    rawset(strip, "IsPressed", function() return held end)
    statsUi.frame() -- pressed: onPress starts the scrub
    local pressedAt = raidmap.state.now
    mouseX = 610; statsUi.frame()
    assert(raidmap.state.now > pressedAt, "scrubbing to the right must move the time on")
    held = false; statsUi.frame()
    mouseX = 800; statsUi.frame()
    local released = raidmap.state.now
    statsUi.frame()
    assert(raidmap.state.now == released or raidmap.state.playing, "after release the mouse no longer moves the time")
    -- 0.35.6: a mark on the timeline is a button; a click selects its event
    local mark
    for k = #created, before + 1, -1 do
        local w = created[k]
        if w._kind == "Button" and w._children and w._children[1] and w._children[1]._kind == "SizeBox"
            and w._children[1]._width == 12 and w._children[1]._height == 35 then mark = w break end
    end
    assert(mark, "timeline marks are not clickable")
    raidmap.state.playing = false
    raidmap.state.selected = nil
    clickInner(mark)
    assert(raidmap.state.selected ~= nil, "a click on a timeline mark must select its event")
    assert(not table.concat(logs, "\n"):find("Raid map frame failed", 1, true), "the map failed after a mark click")
    StaticFindObject = findBefore
    -- 0.31.8: the legend on the map; the tab opens it, a kind hides its icons, both are kept
    do
    -- the latest build: the tab from the end, the rows of its legend just before it
    local tabIndex
    local function buttonWithText(caption, from)
        local function has(widget)
            if widget._text == caption then return true end
            for _, child in ipairs(widget._children or {}) do if has(child) then return true end end
            return false
        end
        for k = from or #created, before + 1, -1 do
            local w = created[k]
            if w._kind == "Button" and has(w) then tabIndex = tabIndex or k return w end
        end
    end
    local saved
    raidmap.settings = { read = function() return saved end, write = function(value) saved = value end }
    local tab = buttonWithText("Legend")
    tabIndex = nil
    for k = #created, before + 1, -1 do if created[k] == tab then tabIndex = k break end end
    assert(tab, "no legend tab on the map")
    local wasOpen = raidmap.state.legendOpen
    clickInner(tab)
    assert(raidmap.state.legendOpen ~= wasOpen and saved and saved.legendOpen == raidmap.state.legendOpen, "the tab opens the legend and keeps it")
    local killRow = buttonWithText("Kill", tabIndex)
    assert(killRow, "no legend row for kills")
    clickInner(killRow)
    assert(raidmap.state.hiddenKinds.kill and saved.hiddenKinds[1] == "kill", "kills hidden on the map and kept")
    clickInner(killRow)
    assert(not raidmap.state.hiddenKinds.kill and #saved.hiddenKinds == 0, "kills shown again")
    ;(function() -- 0.50.14: the names of the other players (a function: Lua allows 200 locals)
    -- the name plate: a Border right around the text, visibility 3 (the event list has the name as well)
    local frameOf
    for k = before + 1, #created do
        local child = created[k]._kind == "Border" and (created[k]._children or {})[1]
        if child and child._kind == "TextBlock" and child._text == "Buddy" then frameOf = created[k] end
    end
    assert(frameOf and frameOf._visibility == 3, "the name must show at first")
    local namesRow = buttonWithText("Teammate names", tabIndex)
    assert(namesRow, "no legend row for the names")
    clickInner(namesRow)
    assert(frameOf._visibility == 2 and saved.namesOff == true, "the name hidden and kept")
    clickInner(namesRow)
    assert(frameOf._visibility == 3 and saved.namesOff == false, "the name shown again")
    local matesRow = buttonWithText("Teammate events", tabIndex)
    clickInner(matesRow)
    assert(raidmap.state.hiddenKinds["mate-kill"] and raidmap.state.hiddenKinds["mate-death"] and #saved.hiddenKinds == 3, "events of the others hidden")
    clickInner(matesRow)
    assert(#saved.hiddenKinds == 0, "events of the others shown again")
    end)()
    clickInner(tab)
    end
    -- SPACE (0.31.4) plays and pauses
    local playingBefore = raidmap.state.playing
    statsUi.playPause()
    assert(raidmap.state.playing ~= playingBefore, "SPACE must toggle the playback")
    statsUi.playPause()
    assert(raidmap.state.playing == playingBefore, "SPACE again toggles back")
    -- a click on the kill in the list: jump there and pause
    local killRow
    for k = before + 1, #created do
        if created[k]._kind == "TextBlock" and created[k]._text == "Kill" and created[k]._parent then killRow = created[k] end
    end
    assert(not table.concat(logs, "\n"):find("Raid map failed", 1, true), "raid map failed: " .. table.concat(logs, " | "))
    assert(not table.concat(logs, "\n"):find("Raid map frame failed", 1, true), "raid map frame failed")
    -- 0.35.0: Follow keeps the player in the middle while playing
    do
        local follow = toggleNamed("Follow", #gameButtons - 40)
        assert(follow, "Follow missing")
        clickInner(follow.Button)
        assert(raidmap.state.follow == true, "Follow must switch on")
        raidmap.state.zoom, raidmap.state.span = "custom", 0.05
        raidmap.state.now = 20
        for _ = 1, 3 do statsUi.frame() end
        local x, y = raidmap.positionAt(raidmap.model(data.raidRecord()).points, 20)
        local u, v = raidmap.project(raidmap.model(data.raidRecord()).volumes[1], x, y)
        assert(math.abs(raidmap.state.cu - u) < 1e-6 and math.abs(raidmap.state.cv - v) < 1e-6, "the view is not on the player")
        assert(not table.concat(logs, "\n"):find("Raid map frame failed", 1, true), "raid map frame failed with Follow")
        raidmap.state.follow = false
    end
    do -- 0.37.8: the laser dot only for a selected event
        raidmap.state.selected = nil
        local summaryButton = toggleNamed("Fit Route", #gameButtons - 40)
        lasers = 0
        clickInner(summaryButton.Button)
        assert(lasers == 0, "no laser dot without a selected event")
        raidmap.state.selected = 1
        clickInner(toggleNamed("Fit Route", #gameButtons - 40).Button)
        assert(lasers == 1, "the selected event needs its laser dot: " .. lasers)
        raidmap.state.selected = nil
    end
    -- back to Summary: the map is gone
    buttonsBefore = #gameButtons
    local summary = toggleNamed("Summary", buttonsBefore - 20)
    clickInner(summary.Button)
    assert(not raidmap.active(), "the map must stop when Summary is shown")
    data.raidRecord = nil
    print("stats-test ok: raid map (Summary | Map, texts, play, frames, back to Summary)")
end

-- Loadout (0.37.6, backlog no. 25): the recorded inventory beside Summary | Map
do
    local I = "/Game/Blueprints/InventorySystem/Items/"
    local function entry(id, uid, mother, n, dur) return { id = id, uid = uid, mother = mother, c = 1, n = n or 1, dur = dur } end
    local inventory = { start = { entry("ID_SR-25", "w", nil, 1, 97.3), entry("ID_Barrel", "b", "w"), entry("ID_Suppressor", "s", "b"),
            entry("ID_Mag", "m", "w"), entry("ID_M80", "r", "m", 18), entry("ID_M62", "r2", "m", 32),
            { id = "ID_Wartech_Rig", uid = "rig", c = 1, n = 1, dur = 89.9, max = 125 }, entry("ID_M80", "r3", "rig", 58), entry("ID_IFAK", "i", nil, 1, 4),
            entry("ID_TactiNav_Communicator_X-7", "t", nil, 1, 100), entry("ID_M1050_LRF_Binoculars", "f", nil, 1, 100) }, -- always carried: not shown
        paths = { ["ID_SR-25"] = I .. "Weapons/DMR/SR-25/ID_SR-25.ID_SR-25", ID_Barrel = I .. "Attachments/Barrel/Barrel/ID_Barrel.ID_Barrel",
            ID_Suppressor = I .. "Attachments/Muzzle/Suppressor/ID_Suppressor.ID_Suppressor", ID_Mag = I .. "Attachments/Mag/Mag/ID_Mag.ID_Mag",
            ID_M80 = I .. "Ammunition/Rounds/M80/ID_M80.ID_M80", ID_M62 = I .. "Ammunition/Rounds/M62/ID_M62.ID_M62",
            ID_Wartech_Rig = I .. "Gear/ArmoredRig/Wartech_Rig/ID_Wartech_Rig.ID_Wartech_Rig", ID_IFAK = I .. "Medical/IFAK/ID_IFAK.ID_IFAK" },
        names = { ID_IFAK = { name = "Individual First Aid Kit", short = "IFAK!" } } }
    local gearview = helpers.gearview
    assert(gearview.iconPath(inventory.paths.ID_IFAK) == I .. "Medical/IFAK/Material/T_IFAK_Icon", "icon path")
    local tree = gearview.tree(inventory.start, inventory.paths)
    assert(#tree.weapons == 1 and #tree.worn == 1 and #tree.pockets == 1, "the roots of the inventory")
    local parts, mags = gearview.parts(tree.weapons[1])
    assert(#parts == 2 and #mags == 1 and parts[1].item.id == "ID_Suppressor", "muzzle first, the magazine apart")
    local rounds, types = gearview.rounds(tree.weapons[1])
    assert(rounds == 50 and #types == 2 and types[1].item.id == "ID_M62", "50 rounds of two types, most first")
    assert(gearview.iconPath(I .. "X/ID_l3Harris_NGAL_Laser.ID_l3Harris_NGAL_Laser"):find("/T_L3Harris_NGAL_Icon$"), "an icon with a name of its own")
    local look = gearview.look({ ItemAppearance = { Name = FName("Long"), Abbreviation = FName("Short") },
        ItemStats = { { Value = 115, StatItemConfig = { IsValid = function() return true end, StatTag = "Inventory.Stats.Durability" } } } })
    assert(look.name == "Long" and look.short == "Short" and look.max == 115, "name, short name and full durability")
    data.raidRecord = function() return { inventory = inventory } end
    local function open(name)
        local toggle = toggleNamed(name, #gameButtons - 40)
        assert(toggle, name .. " missing over the detail")
        local before = #created
        clickInner(toggle.Button)
        return textsSince(before)
    end
    local shown = open("Loadout")
    for _, expected in ipairs({ "SR-25", "50", "IFAK!", "Wartech Rig", "89.9 / 125.0", "58", "Suppressor", "32", "18" }) do
        assert(shown:find(expected, 1, true), "loadout text missing: " .. expected .. " / " .. shown)
    end
    for _ = 1, 60 do statsUi.frame() end
    local all = table.concat(logs, "\n")
    -- (0.50.0: the pictures are no longer logged)
    assert(not all:find("Loadout failed", 1, true) and not all:find("Loadout picture failed", 1, true)
        and not all:find("Loadout frame failed", 1, true), all:match("Loadout[^\n]*failed[^\n]*"))
    do -- 0.50.11: an icon that is not where the game keeps its icons comes from the item
        local find, load, own = StaticFindObject, LoadAsset, I .. "Medical/IFAK/Material/T_Other_Icon.T_Other_Icon"
        local asked = {}
        StaticFindObject = function(path) if path:find(I, 1, true) then return nil end return find(path) end
        LoadAsset = function(path)
            asked[path] = (asked[path] or 0) + 1
            if path == inventory.paths.ID_IFAK then
                return { IsValid = function() return true end, ItemAppearance = { SnapSettings = { ItemIcon = { GetObjectID = function()
                    return { GetAssetPathName = function() return FName(own) end } end } } } }
            end
            if path == own then return { IsValid = function() return true end, Blueprint_GetSizeX = function() return 64 end, Blueprint_GetSizeY = function() return 64 end } end
        end
        open("Summary"); open("Loadout")
        for _ = 1, 60 do statsUi.frame() end
        StaticFindObject, LoadAsset = find, load
        assert(asked[own] == 1, "the item's own icon must be loaded")
        assert(not table.concat(logs, "\n"):find("Loadout picture failed", 1, true), "picture failed")
    end
    do -- Loot & Lost (0.38.0, backlog no. 26)
        local function ids(nodes)
            local out = {}
            for k, node in ipairs(nodes) do out[k] = node.item.id:gsub("^ID_", "") .. " " .. (node.uses and (node.uses .. "u") or node.item.n or 1) .. (node.parts and ("+" .. #node.parts) or "") end
            return table.concat(out, ", ")
        end
        local paths = inventory.paths
        paths.ID_Hammer, paths.ID_M9A3 = I .. "Barter/Hammer/ID_Hammer.ID_Hammer", I .. "Weapons/Pistols/M9A3/ID_M9A3.ID_M9A3"
        -- the rifle's suppressor thrown away, its rounds moved and shot, a hammer and a
        -- pistol with a magazine found, two uses of the IFAK gone
        inventory.last = { entry("ID_SR-25", "w", nil, 1, 96), entry("ID_Barrel", "b", "w"), entry("ID_Mag", "m", "rig"), entry("ID_M80", "x", "m", 78),
            entry("ID_M62", "r2", "m", 21), { id = "ID_Wartech_Rig", uid = "rig", c = 1, n = 1, dur = 50, max = 125 }, entry("ID_IFAK", "i", "rig", 1, 2),
            entry("ID_Hammer", "h", "rig"), entry("ID_M9A3", "p", "rig", 1, 80), entry("ID_Mag", "pm", "p"), entry("ID_Suppressor", "ps", "p") }
        local loot, lost = gearview.changes(inventory, false)
        assert(ids(loot) == "M9A3 1+2, Hammer 1, M80 2", "loot: " .. ids(loot))
        assert(ids(lost) == "Suppressor 1, IFAK 2u, M62 11", "lost: " .. ids(lost))
        -- killed: nothing brought out, all lost, the rifle as one piece, TactiNav and M1050 left out
        loot, lost = gearview.changes(inventory, true)
        assert(ids(loot) == "" and ids(lost) == "SR-25 1+3, Wartech_Rig 1, IFAK 1, M62 32, M80 76", "KIA: " .. ids(lost))
        local outcomes = {}
        for k, raid in ipairs(data.list) do outcomes[k], raid.outcome = raid.outcome or false, "kia" end
        local shown = open("Loot & Lost")
        assert(shown:find("Nothing brought out", 1, true) and shown:find("+3 parts", 1, true), "a KIA page must show all as lost: " .. shown);
        (function() -- a provided loadout (0.44.0): left in the raid, not lost, whatever the outcome
            local recordOf = data.raidRecord
            data.raidRecord = function(...) local record = {}; for k, v in pairs(recordOf(...)) do record[k] = v end; record.lent = true; return record end
            for _, raid in ipairs(data.list) do raid.outcome = "extracted" end
            local left = open("Loot & Lost")
            assert(left:find("LEFT IN RAID", 1, true) and left:find("Provided loadout", 1, true) and left:find("Nothing brought out", 1, true)
                and not left:find("LOST", 1, true) and not left:find("Hammer", 1, true), "provided loadout: " .. left)
            data.raidRecord = recordOf
        end)()
        for _, raid in ipairs(data.list) do raid.outcome = "extracted" end
        shown = open("Loot & Lost")
        for _, expected in ipairs({ "LOOT", "LOST", "M9A3", "+2 parts", "Hammer", "2 uses", "11" }) do
            assert(shown:find(expected, 1, true), "Loot & Lost text missing: " .. expected .. " / " .. shown .. table.concat(logs, "\n"):sub(-400))
        end
        for _ = 1, 60 do statsUi.frame() end
        inventory.last = inventory.start
        shown = open("Loot & Lost")
        assert(shown:find("Nothing brought out", 1, true) and shown:find("Nothing lost", 1, true), "empty lists say so")
        inventory.last = nil
        assert(open("Loot & Lost"):find("The end of this raid was not recorded", 1, true), "no end recorded")
        for k, raid in ipairs(data.list) do raid.outcome = outcomes[k] or nil end
        for _, line in ipairs(logs) do assert(not line:find("Loot & Lost failed", 1, true), line) end
    end
    data.raidRecord = function() return {} end
    assert(open("Loadout"):find("No inventory recorded", 1, true), "a raid without inventory says so")
    open("Summary")
    data.raidRecord = nil
    print("stats-test ok: loadout (tree, cells, pictures, no inventory)")
end
-- 0.37.1: filter buttons over the Raid List, one map and one outcome at a time
do
    for i = 1, 35 do many[i].map = i <= 10 and "LVL_Delta" or (i <= 33 and "LVL_Quarry" or nil) end -- 34, 35: no map
    data.list = many
    while statsUi.currentPage() ~= "history" do statsUi.turn(1) end
    local at, fields
    local function open() at, fields = #gameButtons, #searchBoxes; statsUi.turn(0) end
    local function tab(prefix)
        local button = toggleNamed(prefix, at)
        return button, button and button.Text._text
    end
    local function press(prefix)
        local button = assert(tab(prefix), "no button " .. prefix)
        local items = #listItems
        clickInner(button.Button)
        return #listItems - items
    end
    open()
    assert(#searchBoxes == fields, "the Raid List must have no search field")
    for _, caption in ipairs({ "All maps  ·  35", "Delta  ·  10", "Quarry  ·  23", "Unknown  ·  2",
        "All outcomes  ·  35", "Extracted  ·  28", "KIA  ·  7" }) do
        assert(select(2, tab(caption)) == caption, "filter button missing: " .. caption)
    end
    assert(press("Delta") == 10, "Delta must show its 10 raids")
    assert(select(2, tab("KIA")) == "KIA  ·  2" and select(2, tab("Quarry")) == "Quarry  ·  23",
        "counts follow the other group only")
    assert(press("KIA") == 2, "Delta and KIA: 2 raids")
    assert(press("Delta") == 0, "the active button must do nothing")
    assert(press("All maps") == 7, "all maps, KIA: 7 raids")
    assert(press("All outcomes") == 30, "everything again, page 1")
    assert(press("Unknown") == 2, "raids without a map")
    -- 34 extracted, 35 KIA: no combination is empty here; Delta without a KIA is
    for i = 1, 10 do many[i].outcome = "extracted" end
    open()
    press("KIA")
    local delta = tab("Delta")
    assert(select(2, tab("Delta")) == "Delta  ·  0", "Delta has no KIA now")
    local items = #listItems
    clickInner(delta.Button)
    assert(#listItems == items, "a button without raids must not react")
    press("All maps")
    press("All outcomes")
    for i = 1, 10 do many[i].outcome = (i % 5 == 0) and "kia" or "extracted" end
    -- 0.42.0: a raid cut off by a crash has its own outcome and no loot value
    do
        local cut, was = many[35], { many[35].outcome, many[35].loot, many[35].raidTime }
        cut.outcome, cut.loot, cut.raidTime = "unfinished", nil, nil
        local before = #created
        open()
        assert(press("Unfinished  ·  1") == 1, "filter for unfinished raids")
        assert(textsSince(before):find("UNFINISHED", 1, true), "the outcome must be named")
        press("All outcomes")
        local total = history.overall(many)
        assert(total.raids == 35 and total.extracted == 28 and total.finished == 34, "unfinished raids do not count as extracted")
        cut.outcome, cut.loot, cut.raidTime = was[1], was[2], was[3]
    end
    -- 0.43.0: resources in the headline, only with something collected
    do
        local asked = {}
        statsUi.resources = { icon = function(new, _, kind) asked[#asked + 1] = kind; return new("SizeBox") end, name = function(kind) return kind end }
        local before = #created
        open()
        assert(not textsSince(before):find("RESOURCES", 1, true) and #asked == 0, "nothing collected, nothing shown")
        for _, raid in ipairs(many) do raid.resources = { { kind = "Metal", n = 300 }, { kind = "Oil", n = 1200 } } end
        before = #created
        open()
        local shown = textsSince(before)
        assert(shown:find("RESOURCES", 1, true) and shown:find("+300", 1, true) and shown:find("+1,200", 1, true) and #asked == 2, "resources: " .. shown)
        for _, raid in ipairs(many) do raid.resources = nil end
    end
    do -- 0.50.8: a deadly fall names no shooter and no weapon
        local deaths = {}
        for i, raid in ipairs(many) do
            deaths[i] = raid.death or false
            raid.death = { bodyPart = "RightFoot", cause = "fall", faction = "PMC", selfInflicted = true, time = 160, weapon = "?", zones = { RightFoot = 1 } }
        end
        before = #created
        open()
        local shown = "\n" .. textsSince(before) .. "\n"
        assert(shown:find("Fall", 1, true) and not shown:find("Own fire", 1, true) and not shown:find("%s%?%s"), "a deadly fall in the Raid List: " .. shown)
        for i, raid in ipairs(many) do raid.death = deaths[i] or nil end
        assert(statsUi.takenFrom({ timeline = { takenInfo = { { selfInflicted = true, weapon = "?", damage = 100 } } } }):upper() == "FALL 100%", "damage by a fall")
        assert(statsUi.takenFrom({ timeline = { takenInfo = { { selfInflicted = true, weapon = "RGO Grenade", damage = 9 } } } }):upper() == "OWN FIRE 9%", "your own grenade")
    end
    -- one map and one outcome only: no buttons
    data.list = { many[1], many[2] }
    open()
    assert(not tab("All maps") and not tab("All outcomes"), "nothing to choose, no buttons")
    data.list = many
    print("stats-test ok: raid filters (map, outcome, counts, empty ones off, hidden when pointless)")
end
-- 0.36.0 (no. 22): search over the missions table; Enter makes a filter button, a click takes it away
do
    local search = helpers.search
    assert(search.lower("ÄÖÜ Quarry") == "äöü quarry", "umlauts must be lowered")
    assert(search.matches("quarry kia 100%", { "kia quar", "100%" }), "words in any order, plain find")
    assert(not search.matches("quarry kia", { "quarry", "delta" }), "all words must match")
    for i = 1, 35 do many[i].missions = nil end
    many[3].missions = { { title = "RET_266_RR" } }
    many[4].missions = { { title = "OPR_205_RR", faction = "UICS", kind = "operation" } }
    while statsUi.currentPage() ~= "overall" do statsUi.turn(1) end
    statsUi.turn(0)
    local field = searchBoxes[#searchBoxes].SearchBox
    local at
    local function run(frames) for _ = 1, frames do statsUi.frame() end end
    -- texts of the visible rows built since `at`, and the number of hidden rows
    local function built()
        local seen, hidden = {}, 0
        for k = at + 1, #created do
            if created[k]._text then seen[created[k]._text] = true end
            if rawget(created[k], "_kind") == "Button" and rawget(created[k], "_visibility") == 2 then hidden = hidden + 1 end
        end
        return seen, hidden
    end
    at = #created
    field._text = "opr_205"; run(24)
    local seen, hidden = built()
    assert(seen["OPR_205_RR"] and not seen["FORM"] and hidden >= 1,
        "the search must rebuild only the table, with the match and hidden rows: " .. hidden)
    -- Enter: a filter button, the field empty
    local chipsAt = #filterChips
    statsUi.searchCommit(); run(3)
    assert(field._text == "" and #filterChips == chipsAt + 1, "Enter must make a filter button and empty the field")
    assert(filterChips[#filterChips].ButtonTextBlock._text == "Filter: opr_205", "filter caption")
    -- a second one with the first: nothing matches
    at = #created
    field._text = "ret_266"; run(24)
    assert(built()["No missions match the filter"], "an empty result must say so")
    -- typing keeps the mod's keys away; ESC empties the field, the filter buttons stay
    rawset(field, "HasKeyboardFocus", function() return true end)
    assert(statsUi.typing(), "typing must hold the keys")
    chipsAt = #filterChips
    statsUi.searchEscape()
    assert(field._text == "" and #filterChips == chipsAt + 1, "ESC must empty the field and keep the filters")
    rawset(field, "HasKeyboardFocus", function() return false end)
    chipsAt = #filterChips
    statsUi.searchCommit() -- nothing typed: no filter
    assert(#filterChips == chipsAt, "an empty field must not make a filter")
    field._text = "rr"; statsUi.searchCommit(); run(3)
    -- 0.36.1: the game's button took itself away on the click; its filter must go too
    chipsAt = #filterChips
    rawset(filterChips[#filterChips], "_gone", true); run(12)
    assert(#filterChips == chipsAt + 1 and filterChips[#filterChips].ButtonTextBlock._text == "Filter: opr_205",
        "a filter button gone by itself must take its filter: " .. (#filterChips - chipsAt))
    -- clicked away, on the press already: every mission again
    at = #created
    local chip = filterChips[#filterChips]
    rawset(chip.Button, "IsHovered", function() return true end); run(3)
    rawset(chip.Button, "IsPressed", function() return true end); run(1)
    seen, hidden = built()
    assert(seen["OPR_205_RR"] and seen["RET_266_RR"] and hidden == 0, "removing the filter must show all missions")
    print("stats-test ok: search (typed filter, Enter makes a filter button, empty result, keys held, removed)")
end
-- 0.37.4: the crash of 2026-12-20: the replay left a floor and came back to it
-- 39 s later, with the first floor's texture unloaded by the game meanwhile
do
    local raidmap = helpers.raidmap
    local function floor(name, z)
        return { at = { 76.3, -5.2, z }, boundsAt = { 76.3, -5.2, z }, extent = { 79, 79, 5 }, size = 32000,
            texture = "Texture2D /Game/Minimaps/T_LVL_Bunker_Minimap_" .. name .. ".T_LVL_Bunker_Minimap_" .. name }
    end
    data.raidRecord = function()
        return { startedAt = 2000, startClock = 2000, map = "LVL_Bunker", world = { volumes = { floor("A", 0), floor("B", -20) } }, events = {},
            track = { { t = 0, x = 70, y = 0, z = 0 }, { t = 100, x = 72, y = 0, z = 0 }, { t = 110, x = 72, y = 0, z = -20 },
                { t = 200, x = 74, y = 0, z = -20 }, { t = 210, x = 74, y = 0, z = 0 }, { t = 400, x = 76, y = 0, z = 0 } } }
    end
    local find, loaded, dead = StaticFindObject, {}, nil
    function StaticFindObject(path)
        if not path:find("T_LVL_Bunker_Minimap_", 1, true) then return find(path) end
        local texture = { path = path }
        loaded[#loaded + 1] = texture
        return setmetatable(texture, { __index = function(self, key)
            if self.gone then dead = path .. ":" .. tostring(key) end
            return function() return true end
        end, __newindex = function(self, key, value)
            if rawget(self, "gone") then dead = path .. "." .. tostring(key) end
            rawset(self, key, value)
        end })
    end
    local function unload() for _, texture in ipairs(loaded) do rawset(texture, "gone", true) end end
    statsUi.turn(1); statsUi.turn(-1); statsUi.frame()
    while statsUi.currentPage() ~= "history" do statsUi.turn(1); statsUi.frame() end
    if not raidmap.active() then
        local from = #gameButtons
        statsUi.turn(1); statsUi.turn(-1); statsUi.frame()
        clickInner(toggleNamed("Map", 0).Button)
    end
    statsUi.frame() -- 0.48.1: the map texture comes one frame later
    assert(raidmap.active() and #loaded > 0, "the Bunker map must be shown")
    local state, seen = raidmap.state, #loaded
    state.playing, state.selected = false, nil
    for _, at in ipairs({ 50, 150, 300 }) do
        unload() -- the game frees what no widget shows any more
        state.now = at
        statsUi.frame()
    end
    assert(#loaded >= seen + 2, "each floor change must look for its texture anew: " .. #loaded - seen)
    assert(not dead, "an unloaded texture was used: " .. tostring(dead))
    -- the laptop left: the replay stops; by the mouse cursor, then by the game's ability
    local cursor, ability = true, obj("SGA_OpenLaptop_C")
    ability.bActive = true
    rawset(ability, "GetFullName", function() return "SGA_OpenLaptop_C /Game/Hideout.SGA_OpenLaptop_C_1" end)
    rawset(gameLaptop, "GetOwningPlayer", function() return setmetatable({}, { __index = function(_, key)
        if key == "bShowMouseCursor" then return cursor end end }) end)
    local findAll = FindAllOf
    function FindAllOf(name) if name == "SGA_OpenLaptop_C" then return { ability } end return findAll(name) end
    for _, leave in ipairs({ function() cursor = false end, function() ability.bActive = false end }) do
        cursor, ability.bActive, state.playing = true, true, true
        statsUi.tick(); local from = state.now; for _ = 1, 5 do statsUi.frame() end
        assert(state.playing and state.now > from, "the replay must run while the laptop is used")
        leave(); statsUi.tick(); statsUi.frame()
        assert(not state.playing, "the replay must stop when the laptop is left")
        from = state.now; for _ = 1, 5 do statsUi.frame() end
        assert(state.now == from, "a stopped replay must not move")
    end
    FindAllOf = findAll
    StaticFindObject = find
    print("stats-test ok: floor changes never use an unloaded map, the replay stops when the laptop is left")
end
print("stats-test ok: tab registered, pages switch by key and click, game sub-tabs, history list with paging, kill shot, completed missions, kills beside the body maps, sortable columns, " .. calls .. " widget calls")
