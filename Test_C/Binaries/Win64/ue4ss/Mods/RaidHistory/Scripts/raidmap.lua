--[[
Raid map: the raid replayed on the game's minimap,
shown in the Raid List detail (Summary | Map).

Data: raid.track (a point every second:
t seconds since the start, x/y/z metres, g game time in seconds of the day),
the hits with `at` (impact) and `from` (shooter), raid.world.volumes (the
map's IRRMiniMapVolume: texture, centre, MapSize in cm).

The texture covers a square of MapSize around the volume's centre (log
0.30.0: Quarry, MapSize 125000 = 1250 m, box ±623 m). The texture lies
with up = +X and right = +Y (confirmed in the game).

Nothing here measures widgets: every size is fixed (MAP_WIDTH, MAP_HEIGHT), positions
are computed. The path is made of thin images turned with a render angle,
all built when the map opens; playing only switches their visibility.
]]

local raidmap = {}

local log, try, valid
local ui -- helpers of stats_ui.lua, given with raidmap.build

local MAP_WIDTH = 1100      -- wider (was a square of 880), the controls fit under it
local MAP_HEIGHT = 852      -- the legend row under the timeline went onto the map (was 820)
local SPEED_WIDTH = 64      -- the 10x 30x 60x buttons
local TIMELINE_HEIGHT = 70
local AXIS = 4              -- the line through the middle of the timeline
local STRIPS = 110          -- click strips over the timeline, 8 units each
local ICON = 24             -- event icons
local PLAYER_ICON = 28
local LINE = 2              -- thickness of the path
local MIN_SPAN = 150        -- metres, the smallest view of "Fit Route"
local ZOOM_MIN = 40         -- metres, the closest zoom
local BUNDLE = 28           -- events closer than this (map units) form a bundle
local FAN_RADIUS = 40       -- a bundle on one spot fans out in a circle this wide
local SPEEDS = { 10, 30, 60 }
local BADGE = 22            -- bleeding / fracture beside their hit, 18 with a dark rim of 2 (was 10)

local ICONS = {
    player = "/Game/Blueprints/MissionSystem/Textures/MapIcons/T_IRR_GCPS_PlayerIcon",
    start = "/Game/Blueprints/MissionSystem/Textures/MapIcons/T_IRR_GCPS_Waypoint",
    kill = "/Game/Blueprints/MissionSystem/Textures/MapIcons/T_IRR_GCPS_DeadPlayerIcon",
    death = "/Game/Blueprints/MissionSystem/Textures/MapIcons/T_IRR_GCPS_DeadPlayerIcon",
    extract = "/Game/Blueprints/MissionSystem/Textures/MapIcons/T_IRR_GCPS_ExtractionIcon",
    unfinished = "/Game/Blueprints/MissionSystem/Textures/MapIcons/T_IRR_GCPS_ExtractionIcon", -- the same in red
    taken = "/Game/Blueprints/InventorySystem/Textures/Stats/Accuracy-Icon",
    bleeding = "/Game/Blueprints/InventorySystem/Textures/Stats/Medical_Item/HeavyBleeding-Icon",
    fracture = "/Game/Blueprints/InventorySystem/Textures/Stats/Medical_Item/_fractured_zoom",
    medical = "/Game/Blueprints/InventorySystem/Textures/Stats/Medical_Item/HealInstant-Icon",
    key = "/Game/Blueprints/InventorySystem/Widgets/NEW_UI/Textures/Icons/Stash/IRR_Key", -- the stash's key category
    terminal = "/Game/Blueprints/MissionSystem/Textures/MapIcons/T_IRR_GCPS_TerminalIcon", -- the game map's terminal
    revived = "/Game/Blueprints/InventorySystem/Textures/Stats/Medical_Item/HealOverTimeStatus-Icon",
}

-- State of the map, kept while the page is built anew (clicks)
for _, kind in ipairs({ "kill", "death", "revived" }) do ICONS["mate-" .. kind] = ICONS[kind] end -- in the mate's colour

local state = { raidId = nil, now = 0, playing = false, speed = 30, zoom = "fit", selected = nil,
    legendOpen = false, hiddenKinds = {}, shooter = "auto", follow = false }
raidmap.state = state
local live -- widgets of the shown map, nil when none is shown
local saveSettings -- with the legend below; also ends Follow on a drag

------------------------------------------------------------------------------
-- Pure part: no widgets (tools/raidmap-test.lua)
------------------------------------------------------------------------------

local function isZero(p) return type(p) == "table" and p[1] == 0 and p[2] == 0 and p[3] == 0 end

-- Position of the player at time t (seconds since the start), between two
-- track points; before the first and after the last the nearest one
function raidmap.positionAt(points, t)
    local count = #points
    if count == 0 then return nil end
    if t <= points[1].t then return points[1].x, points[1].y, points[1].z, 1 end
    if t >= points[count].t then return points[count].x, points[count].y, points[count].z, count end
    local low, high = 1, count
    while high - low > 1 do
        local mid = (low + high) // 2
        if points[mid].t <= t then low = mid else high = mid end
    end
    local a, b = points[low], points[high]
    local f = (b.t > a.t) and (t - a.t) / (b.t - a.t) or 0
    return a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.z + (b.z - a.z) * f, low
end

-- Another player at t: x, y, z, the way they went last (metres, nil when
-- they stood) and whether they are gone (20 s after their last point)
function raidmap.mateAt(mate, t)
    local x, y, z, index = raidmap.positionAt(mate.points, t)
    if not x then return nil end
    local points, dx, dy = mate.points, nil, nil
    local from = math.min(index, #points - 1)
    if from >= 1 then
        dx, dy = points[from + 1].x - points[from].x, points[from + 1].y - points[from].y
        if dx * dx + dy * dy < 0.25 then dx, dy = nil, nil end
    end
    return x, y, z, dx, dy, t > points[#points].t + 20
end

-- Time of day (seconds) at t, as the pad shows it. the pad runs on
-- the game clock (`g`, RuntimeDayTime) plus the map's time zone; the sky
-- (`s`) only starts at that time and then runs at its own speed (Bunker,
-- 00:37 in the sky, 00:44 on the pad). The zone is the
-- difference at the start, whole minutes: Bunker 2:20, Delta 8:25 or 20:25.
function raidmap.gameTimeAt(points, t)
    local zone, clock
    for _, point in ipairs(points) do
        if point.g then
            if point.s and not zone then zone = (point.s - point.g) % 86400 // 60 * 60 end
            if point.t <= t or not clock then clock = point.g end
        end
        if zone and point.t > t then break end
    end
    return zone and clock and (clock + zone) % 86400 or nil
end

function raidmap.clockText(seconds)
    if not seconds then return "--:--" end
    seconds = math.floor(seconds) % 86400
    return string.format("%02d:%02d", seconds // 3600, seconds // 60 % 60)
end

-- the event list shows the model, not the maker:
-- "Sig Sauer MCX Virtus" -> "Virtus", "Colt M4A1" -> "M4A1"; a short last
-- word keeps the one before ("AUG A3", "Benelli M2", "Norinco CQ")
function raidmap.shortWeapon(name)
    local words = {}
    for word in tostring(name or ""):gmatch("%S+") do words[#words + 1] = word end
    if #words < 2 then return name end
    if #words[#words] < 4 then return words[#words - 1] .. " " .. words[#words] end
    return words[#words]
end

function raidmap.durationText(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    return string.format("%d:%02d:%02d", seconds // 3600, seconds // 60 % 60, seconds % 60)
end

local TERMINAL_LONG = 10 -- seconds

-- The time axis: a pause is drawn no wider than the 10x button
--, so a long one does not squeeze the raid. place: raid time -> 0..1
-- on the timeline, timeAt: back again. PAUSE_SHARE: that width of the timeline.
local PAUSE_SHARE = SPEED_WIDTH / MAP_WIDTH
-- The seconds of the axis a long pause gets. Shortening one pause shortens
-- the axis, which makes the others wider, so the longest go first.
local function pauseShown(model)
    if model.pauseShown then return model.pauseShown end
    local lengths, left = {}, model.duration
    for _, pause in ipairs(model.pauses or {}) do lengths[#lengths + 1] = pause.to - pause.from end
    table.sort(lengths, function(a, b) return a > b end)
    local shown = PAUSE_SHARE * model.duration
    for count, real in ipairs(lengths) do
        if real <= shown or PAUSE_SHARE * count > 0.8 then break end
        left = left - real
        shown = math.max(1, PAUSE_SHARE * left / (1 - PAUSE_SHARE * count))
    end
    model.pauseShown = shown
    return shown
end
function raidmap.place(model, t)
    local at, length, shown = t, model.duration, pauseShown(model)
    for _, pause in ipairs(model.pauses or {}) do
        local real = pause.to - pause.from
        if real > shown then
            length = length - (real - shown)
            if t >= pause.to then at = at - (real - shown)
            elseif t > pause.from then at = at - (t - pause.from) * (1 - shown / real) end
        end
    end
    return math.max(0, math.min(1, at / length)), length
end
function raidmap.timeAt(model, share)
    local _, length = raidmap.place(model, 0)
    local shown = pauseShown(model)
    local t = math.max(0, math.min(1, share)) * length
    for _, pause in ipairs(model.pauses or {}) do -- in time order
        local real = pause.to - pause.from
        if real > shown and t > pause.from then
            t = t < pause.from + shown and pause.from + (t - pause.from) * real / shown or t + real - shown
        end
    end
    return math.max(0, math.min(model.duration, t))
end

-- The event the replay is at: the latest one reached (index), nil before the first
function raidmap.currentEvent(events, now)
    local found
    for index, event in ipairs(events) do
        if event.t > now then break end
        found = index
    end
    return found
end

-- By time. Events of the same second keep their order (table.sort alone mixes
-- them): the start first, the end of the raid (death, extract) last.
local EVENT_RANK = { start = 0, death = 2, extract = 2, unfinished = 2 }
local function sortEvents(events)
    local order = {}
    for index, event in ipairs(events) do order[event] = index end
    table.sort(events, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        local rankA, rankB = EVENT_RANK[a.kind] or 1, EVENT_RANK[b.kind] or 1
        if rankA ~= rankB then return rankA < rankB end
        return order[a] < order[b]
    end)
end

-- Everything the map shows, from one raid file: points, events with a place,
-- the minimap volumes and the duration
function raidmap.model(record, helpers)
    helpers = helpers or {}
    local start = record.startClock or record.startedAt or 0
    local points = {}
    for _, point in ipairs(record.track or {}) do
        if type(point.x) == "number" and type(point.y) == "number" then
            points[#points + 1] = { t = point.t or 0, x = point.x, y = point.y, z = point.z or 0, g = point.g, s = point.s }
        end
    end
    -- co-op: the other players' ways (coop.lua keeps them in one list)
    local mates = {}
    for index, mate in ipairs(record.mates or {}) do mates[index] = { name = mate.name, index = mate.index, points = {} } end
    for _, point in ipairs(record.mateTrack or {}) do
        local mate = mates[point.m]
        if mate and type(point.x) == "number" and type(point.y) == "number" then
            mate.points[#mate.points + 1] = { t = point.t or 0, x = point.x, y = point.y, z = point.z or 0 }
        end
    end
    local mateOf, own = {}, {} -- actor name -> index of the mate, own actor names
    for index, mate in ipairs(record.mates or {}) do
        for _, name in ipairs(mate.actors or {}) do mateOf[name] = index end
    end
    for _, name in ipairs(record.coop and record.coop.me or {}) do own[name] = true end
    -- who helped someone up: "you", a mate's name or nil
    local function helper(name)
        if not name then return nil end
        if own[name] then return true end
        local mate = mates[mateOf[name] or 0]
        return mate and mate.name or nil
    end
    local events, kills = {}, 0
    local function add(kind, t, at, extra)
        local event = extra or {}
        event.kind, event.t = kind, math.max(0, t)
        if type(at) == "table" and not isZero(at) then
            event.x, event.y, event.z = at[1], at[2], at[3]
        else
            local x, y, z = raidmap.positionAt(points, event.t)
            event.x, event.y, event.z = x, y, z
        end
        if event.x then events[#events + 1] = event end
        return event
    end
    -- medical items as in report.isMedical: the game's medic abilities
    local isMedical = helpers.isMedical or function(event)
        if event.medical then return true end
        local ability = tostring(event.ability or "")
        return ability:find("UseMedic", 1, true) ~= nil or ability:find("QuickHeal", 1, true) ~= nil
    end
    for _, event in ipairs(record.events or {}) do
        local t = (event.clock or start) - start
        local damage = event.damage or {}
        if event.kind == "death" and not event.targetIsLocal and damage.instigatorIsLocal then
            kills = kills + 1 -- the number in the kill list of the Summary
            add("kill", t, damage.at, { from = damage.from, damage = damage, target = event, number = kills,
                boss = raidmap.boss and raidmap.boss(event.targetAi, event.targetClass) or nil })
        elseif event.kind == "death" and event.targetIsLocal then
            add("death", t, damage.at, { from = damage.from, damage = damage, target = event })
        elseif event.kind == "death" and (mateOf[event.target or 0] or mateOf[damage.instigator or 0]) then
            -- another player's death, or a kill of theirs
            local died = mateOf[event.target or 0]
            local index = died or mateOf[damage.instigator]
            if not died then mates[index].kills = (mates[index].kills or 0) + 1 end
            add(died and "mate-death" or "mate-kill", t, damage.at, { number = not died and mates[index].kills or nil, from = damage.from, damage = damage, target = event,
                mate = index, who = mates[index].name,
                boss = not died and raidmap.boss and raidmap.boss(event.targetAi, event.targetClass) or nil })
        elseif event.kind == "revived" and event.targetIsLocal then
            add("revived", t, nil, { by = helper(event.revivedBy) })
        elseif event.kind == "revived" and mateOf[event.target or 0] then
            local index = mateOf[event.target]
            local x, y, z = raidmap.positionAt(mates[index].points, math.max(0, t))
            add("mate-revived", t, x and { x, y, z } or nil, { mate = index, who = mates[index].name, by = helper(event.revivedBy) })
        elseif event.kind == "hit" and event.targetIsLocal then
            add("taken", t, damage.at, { from = not damage.instigatorIsLocal and damage.from or nil, damage = damage })
        elseif raidmap.realEffect(event) and event.effect == "Wounded" then -- real ones only
            add("bleeding", t, nil, { heavy = event.heavy })
        elseif raidmap.realEffect(event) and event.effect == "Fractured" then
            add("fracture", t, nil)
        elseif event.kind == "item-use" and isMedical(event) then
            add("medical", t, nil, { item = event.item })
        elseif event.kind == "item-use" and tostring(event.item or ""):lower():find("key", 1, true) then
            -- keys and keycards (Bunker raid: ID_Bunker_Large_Safe_key, ID_Bunker_Elevator_Room_Key);
            -- the game uses them on the lock, so the place is the player's
            add("key", t, nil, { item = event.item, safe = event.item:lower():find("safe", 1, true) ~= nil })
        elseif event.kind == "terminal" then
            -- a terminal used (and hacked), with how long; at the terminal
            local length = math.max(0, (event.until_ or event.clock or start) - (event.clock or start))
            -- a longer one has its start and its end in the list
            local long = length >= TERMINAL_LONG
            add("terminal", t, event.at, { length = length, hacked = event.hacked == true, long = long or nil })
            if long then add("terminal-end", t + length, event.at, { length = length, hacked = event.hacked == true }) end
        end
    end
    -- a change of the weather in the list (the storm by the
    -- safe was only the icon beside the clock); only when the preset changes,
    -- the game also reports the other maps' weather
    local lastPreset = record.world and type(record.world.weatherNow) == "table" and record.world.weatherNow.preset
    for _, change in ipairs(record.weatherChanges or {}) do
        local preset = type(change.now) == "table" and change.now.preset or nil
        if preset and preset ~= lastPreset and type(change.t) == "number" then
            add("weather", change.t, nil, { now = change.now })
        end
        lastPreset = preset or lastPreset
    end
    local duration = 0
    if #points > 0 then duration = points[#points].t end
    for _, mate in ipairs(mates) do
        if #mate.points > 0 then duration = math.max(duration, mate.points[#mate.points].t) end
    end
    for _, event in ipairs(events) do duration = math.max(duration, event.t) end
    local died = false
    for _, event in ipairs(record.events or {}) do -- helped up again is not dead
        if event.targetIsLocal and (event.kind == "death" or event.kind == "revived") then died = event.kind == "death" end
    end
    if #points > 0 then
        table.insert(events, 1, { kind = "start", t = points[1].t, x = points[1].x, y = points[1].y, z = points[1].z })
        if not died then
            local last = points[#points]
            events[#events + 1] = { kind = record.unfinished and "unfinished" or "extract", t = last.t, x = last.x, y = last.y, z = last.z }
        end
    end
    sortEvents(events)
    local volumes = {}
    for _, volume in ipairs(record.world and record.world.volumes or {}) do
        if type(volume.at) == "table" and type(volume.size) == "number" and volume.size > 0 and volume.texture then
            volumes[#volumes + 1] = volume
        end
    end
    local model = { points = points, events = events, volumes = volumes, duration = math.max(duration, 1),
        map = record.map, hasTrack = #points > 1, mates = mates }
    model.floors = raidmap.floors(model)
    for _, mate in ipairs(mates) do
        mate.volumes = volumes
        mate.floors = raidmap.floors(mate)
    end
    model.weather = raidmap.weatherList(record)
    model.pauses = raidmap.pauses(points)
    for _, pause in ipairs(model.pauses) do
        local x, y, z = raidmap.positionAt(points, pause.from)
        events[#events + 1] = { kind = "pause", t = pause.from, length = pause.to - pause.from, x = x, y = y, z = z }
    end
    sortEvents(events)
    return model
end

-- The volume whose square holds (x, y, z): the one with the highest
-- priority, else the nearest in height (the Bunker's floors)
function raidmap.volumeFor(volumes, x, y, z)
    local best, bestScore
    for _, volume in ipairs(volumes) do
        local half = volume.size / 200
        local inside = math.abs(x - volume.at[1]) <= half and math.abs(y - volume.at[2]) <= half
        if inside then
            local score = (volume.priority or 0) * 100000 - math.abs((z or 0) - volume.at[3])
            if not bestScore or score > bestScore then best, bestScore = volume, score end
        end
    end
    return best or volumes[1]
end

-- Floors: each IRRMiniMapVolume is a box
-- (boundsAt ± extent, metres). A point belongs to the smallest box that holds
-- it in x/y and comes within 2 m in height (the Bunker: six floors inside one
-- large box for the ground). Between two floors that overlap in height the
-- one of the point before stays.
local FLOOR_REACH = 2
local function boxOf(volume)
    local at, extent = volume.boundsAt or volume.at, volume.extent
    if type(at) ~= "table" or type(extent) ~= "table" or not extent[3] then return nil end
    return at, extent, extent[1] * extent[2] * math.max(extent[3], 0.1)
end
function raidmap.floorFor(volumes, x, y, z, previous)
    local best, bestSize, keep
    for _, volume in ipairs(volumes) do
        local at, extent, size = boxOf(volume)
        if at and math.abs(x - at[1]) <= extent[1] and math.abs(y - at[2]) <= extent[2] then
            local dz = math.max(0, math.abs((z or 0) - at[3]) - extent[3])
            if dz <= FLOOR_REACH and (not bestSize or size < bestSize) then best, bestSize = volume, size end
            if volume == previous and dz == 0 then keep = size end
        end
    end
    -- the floor before, unless a much smaller box holds the point (a floor inside the ground box)
    if keep and bestSize and keep <= bestSize * 4 then return previous end
    return best
end

-- The volume of every track point -> model.floors { { t, volume } } in time
-- order, one entry per change; nil without boxes
function raidmap.floors(model)
    local hasBox = false
    for _, volume in ipairs(model.volumes) do if boxOf(volume) then hasBox = true end end
    if not hasBox then return nil end
    local list, current = {}, nil
    for _, point in ipairs(model.points) do
        local volume = raidmap.floorFor(model.volumes, point.x, point.y, point.z, current) or current
        -- two boxes with one texture (Bunker level 5) are one floor
        if volume and volume ~= current and not (current and volume.texture and volume.texture == current.texture) then
            current = volume
            list[#list + 1] = { t = point.t, volume = volume }
        end
    end
    return list
end

-- The volume shown at time t
function raidmap.volumeAt(model, t)
    local found
    for _, change in ipairs(model.floors or {}) do
        if change.t <= t or not found then found = change.volume end
        if change.t > t then break end
    end
    return found
end

-- Names of the floors: the largest box is the ground ("Surface"),
-- the others numbered from the top by their texture (two boxes of the
-- Bunker share one) -> { [volume] = { name, number } }, nil with one map
function raidmap.floorNames(volumes)
    local boxes, largest, largestSize = {}, nil, nil
    for _, volume in ipairs(volumes) do
        local at, extent, size = boxOf(volume)
        if at then
            boxes[#boxes + 1] = { volume = volume, top = at[3] + extent[3] }
            if not largestSize or size > largestSize then largest, largestSize = volume, size end
        end
    end
    if #boxes < 2 then return nil end
    table.sort(boxes, function(a, b) return a.top > b.top end)
    local names, numbers, count = {}, {}, 0
    for _, box in ipairs(boxes) do
        if box.volume == largest then names[box.volume] = { surface = true }
        else
            local key = box.volume.texture or tostring(box.volume)
            if not numbers[key] then count = count + 1; numbers[key] = count end
            names[box.volume] = { number = numbers[key] }
        end
    end
    return names
end

-- Pauses: in the pause menu the game clock stops while the track
-- runs on. The clock has whole minutes (60 s game time, about 10.5 s real
-- time), so the same minute over more than 40 s is a pause: from one game
-- minute after its first point to its last point -> { { from, to } }
local PAUSE_MIN = 40
local GAME_MINUTE = 11
function raidmap.pauses(points)
    local list, first = {}, nil
    for index = 1, #points + 1 do
        local point = points[index]
        if first and (not point or point.g ~= first.g) then
            local last = points[index - 1]
            if first.g and last.t - first.t > PAUSE_MIN then
                list[#list + 1] = { from = first.t + GAME_MINUTE, to = last.t }
            end
            first = nil
        end
        if point and not first then first = point end
    end
    return list
end

-- Playing into a pause jumps over it
function raidmap.skipPause(pauses, from, to)
    for _, pause in ipairs(pauses or {}) do
        if to >= pause.from and to < pause.to and from < pause.to then return pause.to end
    end
    return to
end

-- Weather: the game's settings (Ultra Dynamic Sky presets) with
-- their own icons in /Game/ThirdParty/UltraDynamicSky/Textures/Icons/Weather.
-- main.lua keeps raid.world.weatherNow and weatherChanges[i].now
-- ({ preset, name, icon, replicated }); older raid files only an index.
local WEATHER_DIR = "/Game/ThirdParty/UltraDynamicSky/Textures/Icons/Weather/"
local WEATHER_ICONS = { Clear_Skies = "Clear_Skies", ClearSkies = "Clear_Skies", Partly_Cloudy = "PartlyCloudy",
    Cloudy = "Cloudy", Overcast = "Overcast", Foggy = "Foggy", Rain_Light = "LightRain", Rain = "Rain",
    Rain_Thunderstorm = "Thunderstorms", Sand_Dust_Calm = "Dust", Sand_Dust_Storm = "DustStorm", Snow = "Snow",
    Snow_Light = "Light_Snow", Snow_Blizzard = "Blizzard" }
local function presetOf(entry)
    local preset = type(entry) == "table" and (entry.preset or entry.replicated)
    return type(preset) == "string" and preset:match("([^%./]+)$") or nil
end
function raidmap.weatherIcon(entry)
    if type(entry) ~= "table" then return nil end
    if type(entry.icon) == "string" and entry.icon:find("^/Game/") then return (entry.icon:gsub("%.[^/]*$", "")) end
    local file = WEATHER_ICONS[presetOf(entry) or ""]
    return file and (WEATHER_DIR .. file) or nil
end
function raidmap.weatherName(entry)
    if type(entry) ~= "table" then return nil end
    if type(entry.name) == "string" and entry.name ~= "" and entry.name ~= "None" then return entry.name end
    local preset = presetOf(entry)
    return preset and (preset:gsub("_", " ")) or nil
end
-- { { t, now } } in time order, nil without names
function raidmap.weatherList(record)
    local start = record.world and record.world.weatherNow
    local list = {}
    if type(start) == "table" then list[1] = { t = 0, now = start } end
    for _, change in ipairs(record.weatherChanges or {}) do
        if type(change.now) == "table" then list[#list + 1] = { t = change.t or 0, now = change.now } end
    end
    return #list > 0 and list or nil
end
function raidmap.weatherAt(list, t)
    local found
    for _, entry in ipairs(list or {}) do
        if entry.t <= t or not found then found = entry.now end
        if entry.t > t then break end
    end
    return found
end

-- World metres -> place on the texture (0..1, 0..1)
function raidmap.project(volume, x, y)
    local size = volume.size / 100
    local dx, dy = (x - volume.at[1]) / size, (y - volume.at[2]) / size -- -0.5 .. 0.5
    return dy + 0.5, -dx + 0.5
end

-- The part of the texture shown: centre (u, v) and width in texture units;
-- the height is width / aspect. "fit": the path and all events with 15 %
-- room, at least MIN_SPAN metres; "full": the whole square in view.
function raidmap.view(model, volume, mode, aspect)
    aspect = aspect or 1
    local full = math.max(1, aspect) -- width that shows the whole square
    if mode == "full" or not volume then return 0.5, 0.5, full end
    local minU, maxU, minV, maxV
    local function take(x, y)
        local u, v = raidmap.project(volume, x, y)
        minU, maxU = math.min(minU or u, u), math.max(maxU or u, u)
        minV, maxV = math.min(minV or v, v), math.max(maxV or v, v)
    end
    for _, point in ipairs(model.points) do take(point.x, point.y) end
    for _, event in ipairs(model.events) do take(event.x, event.y) end
    for _, mate in ipairs(model.mates or {}) do
        for _, point in ipairs(mate.points) do take(point.x, point.y) end
    end
    if not minU then return 0.5, 0.5, full end
    local span = math.max(maxU - minU, (maxV - minV) * aspect) * 1.15
    span = raidmap.clampSpan(math.max(span, MIN_SPAN / (volume.size / 100)), volume, aspect)
    return (minU + maxU) / 2, (minV + maxV) / 2, span
end

-- The narrowest and widest view
function raidmap.clampSpan(span, volume, aspect)
    local narrow = ZOOM_MIN / (volume.size / 100)
    return math.min(math.max(1, aspect or 1), math.max(span, narrow))
end

-- The centre that keeps (u, v) in the middle without showing beyond the map
--: ratio = height / width of the view
function raidmap.followCentre(u, v, span, ratio)
    local function axis(value, size)
        if size >= 1 then return 0.5 end
        return math.max(size / 2, math.min(1 - size / 2, value))
    end
    return axis(u, span), axis(v, span * (ratio or 1))
end

-- Path segments in texture units: a
-- segment runs on while the points between stay within 0.75 m of it, for at
-- most 10 s; shorter than 0.5 m it waits for the next point. Each has the
-- time it is reached.
function raidmap.segments(model, volume)
    local list, points = {}, {}
    local metre = 1 / (volume.size / 100)
    local tolerance, minimum = 0.75 * metre, 0.5 * metre
    for index, point in ipairs(model.points) do
        local u, v = raidmap.project(volume, point.x, point.y)
        points[index] = { u = u, v = v, t = point.t }
    end
    local function fits(a, c)
        local pa, pc = points[a], points[c]
        local du, dv = pc.u - pa.u, pc.v - pa.v
        local length = math.sqrt(du * du + dv * dv)
        for k = a + 1, c - 1 do
            local pk = points[k]
            local off = length > 0 and math.abs((pk.u - pa.u) * dv - (pk.v - pa.v) * du) / length
                or math.sqrt((pk.u - pa.u) ^ 2 + (pk.v - pa.v) ^ 2)
            if off > tolerance then return false end
        end
        return true
    end
    local a, i = 1, 2
    while i <= #points do
        local b = i
        while b + 1 <= #points and points[b + 1].t - points[a].t <= 10 and fits(a, b + 1) do b = b + 1 end
        local du, dv = points[b].u - points[a].u, points[b].v - points[a].v
        local length = math.sqrt(du * du + dv * dv)
        if length >= minimum or (b == #points and length > 0) then
            list[#list + 1] = { u = points[a].u, v = points[a].v, du = du, dv = dv, length = length,
                angle = math.deg(math.atan(dv, du)), from = points[a].t, to = points[b].t }
            a = b
        end
        i = b + 1
    end
    return list
end

-- Bleeding and fractures that come with a hit taken or the death (within
-- 2 s and 10 m) hang on it on the map: the events with
-- an icon of their own, each with .index (in events) and .attached
function raidmap.mapEvents(events)
    for index, event in ipairs(events) do event.index, event.attached, event.parent = index, nil, nil end
    for _, event in ipairs(events) do
        if event.kind == "bleeding" or event.kind == "fracture" then
            local best, bestGap
            for _, hit in ipairs(events) do
                if hit.kind == "taken" or hit.kind == "death" then
                    local gap = math.abs(hit.t - event.t)
                    local dx, dy = hit.x - event.x, hit.y - event.y
                    if gap <= 2 and dx * dx + dy * dy <= 100 and (not bestGap or gap < bestGap) then best, bestGap = hit, gap end
                end
            end
            if best then
                event.parent = best
                best.attached = best.attached or {}
                best.attached[#best.attached + 1] = event
            end
        end
    end
    local list = {}
    for _, event in ipairs(events) do
        if not event.parent and event.kind ~= "pause" and event.kind ~= "weather" and event.kind ~= "terminal-end" then list[#list + 1] = event end
    end
    return list
end

-- Bundles: items { x, y } in map units, in time order; an item joins the
-- first bundle whose middle is nearer than `radius` -> { x, y, members }
function raidmap.bundles(items, radius)
    local list, r2 = {}, radius * radius
    for _, item in ipairs(items) do
        local found
        for _, bundle in ipairs(list) do
            local dx, dy = item.x - bundle.x, item.y - bundle.y
            if dx * dx + dy * dy < r2 then found = bundle break end
        end
        if found then
            local n = #found.members
            found.x, found.y = (found.x * n + item.x) / (n + 1), (found.y * n + item.y) / (n + 1)
            found.members[n + 1] = item
        else
            list[#list + 1] = { x = item.x, y = item.y, members = { item } }
        end
    end
    return list
end

-- Places in a circle around (x, y), the first at the top
function raidmap.fan(x, y, count, radius)
    local list = {}
    for k = 1, count do
        local angle = -math.pi / 2 + 2 * math.pi * (k - 1) / count
        list[k] = { x + radius * math.cos(angle), y + radius * math.sin(angle) }
    end
    return list
end

-- The worst event of a bundle sets its colour: death, hit taken, boss, kill, medical
local SEVERITY = { death = 4, taken = 3, kill = 2, medical = 1, revived = 1, ["mate-death"] = 1.5, ["mate-kill"] = 0.5, ["mate-revived"] = 0.4 }
function raidmap.worst(members)
    local worst
    for _, member in ipairs(members) do
        local event = member.event or member
        local function rank(e) return (SEVERITY[e.kind] or 0) + (e.kind == "kill" and e.boss and 0.5 or 0) end
        if not worst or rank(event) > rank(worst) then worst = event end
    end
    return worst
end

-- A stand-in volume around the path, for a map without minimap data
function raidmap.pathVolume(model)
    local minX, maxX, minY, maxY
    for _, p in ipairs(model.points) do
        minX, maxX = math.min(minX or p.x, p.x), math.max(maxX or p.x, p.x)
        minY, maxY = math.min(minY or p.y, p.y), math.max(maxY or p.y, p.y)
    end
    if not minX then return nil end
    local side = math.max(maxX - minX, maxY - minY, MIN_SPAN) * 1.3
    return { at = { (minX + maxX) / 2, (minY + maxY) / 2, 0 }, size = side * 100, standIn = true }
end

------------------------------------------------------------------------------
-- Widgets
------------------------------------------------------------------------------

-- Textures are kept for one build only: the game unloads them when
-- no widget uses them any more (another laptop tab, the laptop closed), and
-- a texture kept in Lua past that was drawn after it was freed. That broke
-- the engine's object hash and crashed the game 15 s later (0.31.0 test:
-- "Attempted to access resource ... pending kill", then UObjectHash.cpp).
-- and only while the build runs. The floor swap of the replay took
-- the first floor's map from here 39 s later, long unloaded: crash.
local textures, building = {}, false
local function texture(path)
    if building and textures[path] ~= nil then return textures[path] or nil end
    local full = path:find("%.") and path or (path .. "." .. path:match("([^/]+)$"))
    local found = try(function() return StaticFindObject(full) end)
    if not valid(found) and type(LoadAsset) == "function" then found = try(function() return LoadAsset(full) end) end
    if building then textures[path] = valid(found) and found or false end
    if not valid(found) then log("Raid map: texture missing " .. full) end
    return valid(found) and found or nil
end

-- The minimap texture alone stays invisible (its alpha is most likely 0):
-- it is drawn through the game's own map material M_Minimap_Inst, with our
-- texture as MapTexture.
local MATERIAL = "/Game/Blueprints/MissionSystem/UI/GCPS/Minimap/M_Minimap_Inst"

local function library(name, module)
    local found = try(function() return StaticFindObject("/Script/" .. (module or "Engine") .. ".Default__" .. name) end)
    return valid(found) and found or nil
end

-- The mouse in viewport units: nil if the game does not give it
local function mouse()
    local layoutLib = library("WidgetLayoutLibrary", "UMG")
    if not layoutLib then return nil end
    local at = try(function() return layoutLib:GetMousePositionOnViewport(ui.context) end)
    local x, y = at and try(function() return at.X end), at and try(function() return at.Y end)
    if type(x) ~= "number" or type(y) ~= "number" or x ~= x then return nil end
    -- the bar lagged behind the mouse. The position comes in
    -- viewport units (pixels / DPI scale, 1.333 at 1440p); the STATS page is
    -- laid out in pixels (1 unit = 1 px at 1440), so back to pixels
    local scale = try(function() return layoutLib:GetViewportScale(ui.context) end)
    if type(scale) ~= "number" or scale <= 0 or scale ~= scale then scale = 1 end
    return x * scale, y * scale
end

local function gameMaterial(tex, context)
    local parent = texture(MATERIAL)
    local materials = library("KismetMaterialLibrary")
    if not parent or not materials then return nil, "no material" end
    local instance = try(function() return materials:CreateDynamicMaterialInstance(context, parent, FName("None"), 0) end)
    if not valid(instance) then return nil, "no instance" end
    local ok, problem = pcall(function() instance:SetTextureParameterValue(FName("MapTexture"), tex) end)
    if not ok then return nil, "parameter: " .. tostring(problem) end
    return instance
end

-- The texture belongs to the World LOD group and streams; in the hideout
-- nothing in the world asks for it, so all its mips are asked for
local function forceResident(tex)
    pcall(function() tex.bForceMiplevelsToBeResident = true end)
    pcall(function() tex:SetForceMipLevelsToBeResident(120, 0) end)
end

-- The map image through the game material; falls back to the texture itself
local function mapImage(tex, context, alpha, image)
    forceResident(tex)
    image = image or ui.new("Image")
    if live then live.mapImage = image end
    local instance, problem = gameMaterial(tex, context)
    if instance and not pcall(function() image:SetBrushFromMaterial(instance) end) then instance = nil end
    if live then live.mapInstance = instance end -- another floor swaps its texture
    if not instance then
        log("Raid map without the game material: " .. tostring(problem))
        pcall(function() image:SetBrushFromTexture(tex, false) end)
    end
    image:SetColorAndOpacity({ R = 1, G = 1, B = 1, A = alpha })
    image:SetVisibility(ui.HIT_TEST_INVISIBLE)
    return image
end

local function iconImage(kind, color)
    -- the game's arrow is cyan itself and takes no other colour: ours is white
    local own = kind == "player" and ui.picture and ui.picture("player", color)
    if own then return own end
    local image = ui.new("Image")
    local tex = ICONS[kind] and texture(ICONS[kind])
    if tex then pcall(function() image:SetBrushFromTexture(tex, false) end) end
    image:SetColorAndOpacity(color)
    image:SetVisibility(ui.HIT_TEST_INVISIBLE)
    return image
end

local function slotOf(canvas, child, x, y, w, h, alignX, alignY)
    local slot = canvas:AddChildToCanvas(child)
    slot:SetSize({ X = w, Y = h })
    slot:SetAlignment({ X = alignX or 0, Y = alignY or 0 })
    slot:SetPosition({ X = x, Y = y })
    return slot
end

local function show(widget, on)
    if widget.shown ~= on then
        widget.shown = on
        pcall(function() widget.widget:SetVisibility(on and widget.visible or ui.HIDDEN) end)
    end
end

-- A thin line, placed by layout()
local function stroke(canvas, color, thickness)
    local image = ui.rect(color)
    local slot = slotOf(canvas, image, 0, 0, 1, thickness)
    pcall(function() image:SetRenderTransformPivot({ X = 0, Y = 0.5 }) end)
    image:SetVisibility(ui.HIDDEN)
    return { widget = image, slot = slot, visible = ui.HIT_TEST_INVISIBLE, shown = false, thickness = thickness }
end

local function placeStroke(line, x, y, length, angle)
    pcall(function()
        line.slot:SetPosition({ X = x, Y = y - line.thickness / 2 })
        line.slot:SetSize({ X = math.max(length, 0), Y = line.thickness })
        line.widget:SetRenderTransformAngle(angle)
    end)
end

-- The colours of the other players: the game's own (GeneralSettings.PlayerColors,
-- player number -> colour), read once as plain numbers, when they are bright
-- enough and stand apart from the own cream and from each other; else ours
local MATE_COLORS = { "8CC8C0", "C6A5D8", "E2AA78" }
local gamePlayerColors
local function playerColors()
    if gamePlayerColors then return gamePlayerColors end
    gamePlayerColors = {}
    try(function()
        local settings = StaticFindObject("/Script/Test_C.Default__GeneralSettings")
        if not valid(settings) then return end
        settings.PlayerColors:ForEach(function(key, value)
            local number, color = key:get(), value:get()
            local r, g, b = color.R, color.G, color.B
            if type(number) == "number" and type(r) == "number" and type(g) == "number" and type(b) == "number" then
                gamePlayerColors[number] = { R = r, G = g, B = b, A = 1 }
            end
        end)
    end)
    return gamePlayerColors
end
local function apart(a, b) return math.abs(a.R - b.R) + math.abs(a.G - b.G) + math.abs(a.B - b.B) > 0.2 end
-- mates: { { index = player number }, ... } -> a colour for each; `helpers` = the ones of stats_ui.lua
function raidmap.mateColors(mates, helpers)
    local colors, taken = {}, { helpers.COLORS.accent, helpers.COLORS.danger }
    for k, mate in ipairs(mates or {}) do
        local color = mate.index and playerColors()[mate.index]
        local usable = color and 0.21 * color.R + 0.72 * color.G + 0.07 * color.B > 0.08
        for _, other in ipairs(taken) do usable = usable and apart(color, other) end
        colors[k] = usable and color or helpers.rgb(MATE_COLORS[(k - 1) % #MATE_COLORS + 1])
        taken[#taken + 1] = colors[k]
    end
    return colors
end
-- The game lays its cream over every text of ours (measured 29.12.: 8CC8C0
-- became 73A586), so a text in a player's colour is made brighter by as much
function raidmap.textColor(color, helpers)
    local cream = helpers.COLORS.accent
    return { R = math.min(1, color.R / cream.R), G = math.min(1, color.G / cream.G), B = math.min(1, color.B / cream.B), A = 1 }
end
-- Content in the middle of a Border; before SetContent, later it has no effect
local function centred(border)
    pcall(function()
        border:SetHorizontalAlignment(2); border:SetVerticalAlignment(2)
        border:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    end)
end

-- The players in a row (Raid List): their Steam pictures as in the game's group
-- bar, framed in their colour on the map; without a picture the first letter.
-- `picture`: name -> texture or nil (avatars.lua). Three are 80 wide.
function raidmap.mateSymbols(mates, helpers, picture)
    ui = helpers
    local COLORS = ui.COLORS
    local row = ui.hbox()
    row:SetVisibility(ui.HIT_TEST_INVISIBLE)
    for k, color in ipairs(raidmap.mateColors(mates, helpers)) do
        if k > 3 then break end
        local name = mates[k].name
        local tex, content = picture and picture(name), nil
        if tex then
            content = ui.new("Image")
            content:SetBrushFromTexture(tex, false)
        else
            local letter = type(name) == "string" and name:match("^[%z\1-\127\194-\244][\128-\191]*") or tostring(k + 1)
            content = ui.new("Border")
            content:SetBrushColor(COLORS.tile)
            centred(content)
            content:SetContent(ui.text(letter, 12, raidmap.textColor(color, helpers)))
        end
        local rim = ui.new("Border")
        rim:SetBrushColor(color)
        rim:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 2 })
        rim:SetContent(content)
        ui.addColumn(row, ui.sized(rim, 24, 24), k > 1 and 4 or 0)
    end
    return row
end

-- `boss`: a boss kill is gold
local function eventColor(kind, boss)
    local c = ui.COLORS
    if boss and kind == "kill" then return c.terminal or c.accent end
    -- keys blue, terminals gold (the accent key was hard to see on the map)
    if kind == "key" then return c.key or c.accent end
    if kind == "terminal" then return c.terminal or c.accent end
    if kind == "weather" then return c.label or c.accent end
    if kind == "revived" then return c.good or c.accent end
    if kind == "kill" or kind == "start" or kind == "extract" or kind == "medical" then return c.accent end
    return c.danger
end

-- An event of another player has that player's colour (set in raidmap.build)
local function colorOf(event) return event.color or eventColor(event.kind, event.boss) end

local function eventTitle(event)
    local t = ui.t
    local names = { kill = t.mapKill, death = t.mapDeath, taken = t.mapTaken, bleeding = t.mapBleeding,
        fracture = t.mapFracture, medical = t.mapMedical, start = t.mapStart, extract = t.mapExtract, unfinished = t.filterUnfinished, pause = t.mapPaused,
        key = event.safe and t.mapSafe or t.mapKey, weather = t.mapWeatherChange,
        revived = t.mapRevived, ["mate-kill"] = t.mapKill, ["mate-death"] = t.mapDeath, ["mate-revived"] = t.mapRevived }
    if event.kind == "terminal" then
        if event.long then return event.hacked and t.mapHackStart or t.mapTerminalStart end
        return event.hacked and t.mapHacked or t.mapTerminal
    elseif event.kind == "terminal-end" then
        return event.hacked and t.mapHackEnd or t.mapTerminalEnd
    end
    if (event.kind == "kill" or event.kind == "mate-kill") and event.number then return t.mapKill .. " " .. event.number end
    return names[event.kind] or event.kind
end

-- "ID_AUG_A3" -> "AUG A3"; the causer when there is no weapon (an airstrike)
local function itemText(id)
    if type(id) ~= "string" or id == "" then return nil end
    local causer = id:match("^BP_(.-)_C_%d+$")
    return ((causer or id):gsub("^ID_", ""):gsub("_", " "))
end

local function eventDetail(event)
    local damage = event.damage or {}
    local parts = {}
    local kind = event.kind:gsub("^mate%-", "")
    if kind == "revived" then
        if event.who then parts[1] = event.who end
        if event.by then parts[#parts + 1] = event.by == true and ui.t.mapByYou or string.format(ui.t.mapBy, event.by) end
    elseif kind == "kill" or kind == "death" or kind == "taken" then
        if event.who then parts[1] = event.who end
        local weapon = itemText(damage.weapon) or (damage.causer and not damage.causer:find("Character", 1, true) and itemText(damage.causer))
        if raidmap.noKiller and kind ~= "kill" and raidmap.noKiller({ selfInflicted = damage.instigatorIsLocal, weapon = weapon }) then
            return (event.who and event.who .. "  ·  " or "") .. ui.t.causes.fall
        end
        if event.boss then parts[#parts + 1] = event.boss == "Boss" and "Boss" or "Boss " .. event.boss end
        if weapon then parts[#parts + 1] = raidmap.shortWeapon(weapon) end
        if damage.distance and not isZero(damage.at) then parts[#parts + 1] = string.format("%.0f m", damage.distance) end
        if damage.bodyPart then parts[#parts + 1] = (ui.t.parts[damage.bodyPart] or damage.bodyPart) end
    elseif event.kind == "medical" and event.item then
        parts[#parts + 1] = itemText(event.item)
    elseif event.kind == "key" and event.item then
        parts[#parts + 1] = itemText(event.item)
    elseif event.kind == "weather" then
        parts[#parts + 1] = raidmap.weatherName(event.now) or ""
    elseif (event.kind == "pause" or event.kind == "terminal-end" or (event.kind == "terminal" and not event.long)) and event.length then
        parts[#parts + 1] = raidmap.durationText(event.length)
    end
    return table.concat(parts, "  ·  ")
end

-- Texture units -> map units for the view in state
local function mapper()
    local w, h = live.width, live.height
    local span = state.span
    local scale = w / span
    local u0, v0 = state.cu - span / 2, state.cv - span * h / w / 2
    return function(u, v) return (u - u0) * scale, (v - v0) * scale end, scale, u0, v0
end

local function opacity(widget, holder, alpha)
    alpha = math.floor(alpha * 20 + 0.5) / 20
    if holder.alpha ~= alpha then
        holder.alpha = alpha
        pcall(function() widget:SetRenderOpacity(alpha) end)
    end
end

local function showMarker(marker, on, x, y)
    show(marker, on)
    if on and (marker.drawX ~= x or marker.drawY ~= y) then
        marker.drawX, marker.drawY = x, y
        pcall(function() marker.slot:SetPosition({ X = x, Y = y }) end)
        for k, badge in ipairs(marker.badges or {}) do
            pcall(function() badge.slot:SetPosition({ X = x + ICON / 2 + 2 + (k - 1) * (BADGE + 2), Y = y - BADGE / 2 }) end)
        end
    end
    for _, badge in ipairs(marker.badges or {}) do show(badge, on and not state.hiddenKinds[badge.kind]) end
end

-- The event icons for the view and the time: bundles where icons
-- would lie on each other, a clicked bundle on one spot fanned out
local function placeMarkers(again)
    local now = math.max(0, math.min(state.now, live.model.duration))
    local fanSet = {}
    for _, index in ipairs(state.fan or {}) do fanSet[index] = true end
    local loose, fanned = {}, {}
    for _, marker in ipairs(live.markers) do
        marker.x, marker.y = live.toMap(marker.event.x, marker.event.y)
        marker.bundle, marker.fanned = nil, nil
        local hidden = state.hiddenKinds[marker.event.kind] and marker ~= live.selectedMarker
        if not hidden and (marker.event.t <= now or live.preview or marker == live.selectedMarker) then
            if fanSet[marker.event.index] then fanned[#fanned + 1] = marker else loose[#loose + 1] = marker end
        end
    end
    -- fanned only while they still lie on one spot
    local fanX, fanY
    if #fanned >= 2 then
        fanX, fanY = 0, 0
        for _, marker in ipairs(fanned) do fanX, fanY = fanX + marker.x / #fanned, fanY + marker.y / #fanned end
        for _, marker in ipairs(fanned) do
            if math.sqrt((marker.x - fanX) ^ 2 + (marker.y - fanY) ^ 2) >= BUNDLE then fanX = nil break end
        end
    end
    if not fanX then
        for _, marker in ipairs(fanned) do loose[#loose + 1] = marker end
        table.sort(loose, function(a, b) return a.event.index < b.event.index end)
        fanned = {}
    end
    local bundles = raidmap.bundles(loose, BUNDLE)
    -- the selected event inside a bundle: that bundle fans out by itself
    if not again and live.selectedMarker and state.fanFor ~= state.selected then
        for _, bundle in ipairs(bundles) do
            if #bundle.members >= 2 then
                for _, member in ipairs(bundle.members) do
                    if member == live.selectedMarker then
                        state.fan, state.fanFor = {}, state.selected
                        for _, m in ipairs(bundle.members) do state.fan[#state.fan + 1] = m.event.index end
                        return placeMarkers(true)
                    end
                end
            end
        end
    end
    local used = 0
    for _, bundle in ipairs(bundles) do
        local entry = #bundle.members >= 2 and live.bundlePool[used + 1]
        if entry then
            used = used + 1
            entry.members = bundle.members
            for _, member in ipairs(bundle.members) do member.bundle = entry; showMarker(member, false) end
            pcall(function() entry.slot:SetPosition({ X = bundle.x, Y = bundle.y }) end)
            local signature = {}
            for _, member in ipairs(bundle.members) do signature[#signature + 1] = member.event.index end
            signature = table.concat(signature, ",")
            if entry.signature ~= signature then
                entry.signature = signature
                pcall(function() entry.count:SetText(FText(tostring(#bundle.members))) end)
                pcall(function() local worst = raidmap.worst(bundle.members); entry.rim:SetBrushColor(colorOf(worst)) end)
                local lines = {}
                for k, member in ipairs(bundle.members) do
                    if k > 6 then lines[#lines + 1] = "+" .. (#bundle.members - 6) break end
                    local detail = eventDetail(member.event)
                    lines[#lines + 1] = raidmap.durationText(member.event.t) .. "  " .. eventTitle(member.event)
                        .. (detail ~= "" and ("  ·  " .. detail) or "")
                end
                if ui.giveTip then pcall(ui.giveTip, entry.button, table.concat(lines, "\n")) end
            end
            show(entry, true)
        else
            for _, member in ipairs(bundle.members) do showMarker(member, true, member.x, member.y) end
        end
    end
    for k = used + 1, #live.bundlePool do show(live.bundlePool[k], false); live.bundlePool[k].members = nil end
    local places = fanX and raidmap.fan(fanX, fanY, #fanned, FAN_RADIUS) or {}
    for k, marker in ipairs(fanned) do
        marker.fanned = true
        showMarker(marker, true, places[k][1], places[k][2])
        if marker.fanLine then
            local dx, dy = marker.x - places[k][1], marker.y - places[k][2]
            placeStroke(marker.fanLine, places[k][1], places[k][2], math.sqrt(dx * dx + dy * dy), math.deg(math.atan(dy, dx)))
        end
    end
    for _, marker in ipairs(live.markers) do
        if marker.fanLine then show(marker.fanLine, marker.fanned == true) end
        local hidden = state.hiddenKinds[marker.event.kind] and marker ~= live.selectedMarker
        if hidden or not (marker.event.t <= now or live.preview or marker == live.selectedMarker) then showMarker(marker, false) end
    end
    live.placedCount = nil
end

-- Everything on the map placed for the current view (built once, moved on zoom)
local function layout()
    if not live then return end
    local toMap, scale, u0, v0 = mapper()
    live.toMap = function(x, y) return toMap(raidmap.project(live.volume, x, y)) end
    if live.mapSlot then
        pcall(function()
            live.mapSlot:SetPosition({ X = -u0 * scale, Y = -v0 * scale })
            live.mapSlot:SetSize({ X = scale, Y = scale })
        end)
    end
    for _, list in ipairs({ live.segments, live.mateSegments }) do
        for _, segment in ipairs(list) do
            local x, y = toMap(segment.u, segment.v)
            placeStroke(segment, x, y, segment.length * scale, segment.angle)
            if segment.shadow then placeStroke(segment.shadow, x, y, segment.length * scale, segment.angle) end
        end
    end
    for _, mate in ipairs(live.mates or {}) do mate.drawX = nil end
    -- shooter lines run from the shooter to the real place of the event
    for _, marker in ipairs(live.markers) do
        if marker.line then
            local x, y = live.toMap(marker.event.x, marker.event.y)
            local fx, fy = live.toMap(marker.event.from[1], marker.event.from[2])
            local dx, dy = x - fx, y - fy
            placeStroke(marker.line, fx, fy, math.sqrt(dx * dx + dy * dy), math.deg(math.atan(dy, dx)))
            pcall(function() marker.dot.slot:SetPosition({ X = fx, Y = fy }) end)
        end
    end
    placeMarkers()
    live.heading = nil
end

-- The other players: arrow and name, faint on another floor or when gone
local function updateMates(now)
    for _, mate in ipairs(live.mates or {}) do
        local x, y, z, dx, dy, gone = raidmap.mateAt(mate.data, now)
        if x then
            local px, py = live.toMap(x, y)
            if px ~= mate.drawX or py ~= mate.drawY then
                mate.drawX, mate.drawY = px, py
                pcall(function() mate.rim.slot:SetPosition({ X = px, Y = py }) end)
                pcall(function() mate.arrow.slot:SetPosition({ X = px, Y = py }) end)
                pcall(function() mate.label.slot:SetPosition({ X = px + PLAYER_ICON / 2 + 4, Y = py }) end)
                -- the piece from the last full segment to the arrow
                local fromX, fromY
                for _, segment in ipairs(mate.segments) do
                    if segment.to > now then break end
                    fromX, fromY = segment.u + segment.du, segment.v + segment.dv
                end
                local toMap = mapper()
                if fromX then fromX, fromY = toMap(fromX, fromY)
                else fromX, fromY = live.toMap(mate.data.points[1].x, mate.data.points[1].y) end
                local tx, ty = px - fromX, py - fromY
                placeStroke(mate.tail, fromX, fromY, math.sqrt(tx * tx + ty * ty), math.deg(math.atan(ty, tx)))
            end
            if dx then
                local ax, ay = live.toMap(x + dx, y + dy)
                local angle = math.deg(math.atan(ay - py, ax - px)) + 90
                if angle ~= mate.angle then
                    mate.angle = angle
                    pcall(function() mate.rim.widget:SetRenderTransformAngle(angle) end)
                    pcall(function() mate.arrow.widget:SetRenderTransformAngle(angle) end)
                end
            end
            local other = false
            if live.model.floors then
                mate.floor = raidmap.floorFor(live.model.volumes, x, y, z, mate.floor) or mate.floor
                other = mate.floor ~= nil and mate.floor ~= live.volume and mate.floor.texture ~= live.volume.texture
            end
            local alpha = (other or gone) and 0.3 or 1
            show(mate.tail, not live.preview and now >= mate.data.points[1].t)
            opacity(mate.tail.widget, mate.tail, alpha)
            for _, part in ipairs({ mate.rim, mate.arrow, mate.label }) do opacity(part.widget, part, alpha) end
        end
    end
end

-- Moves everything to the time state.now (called every frame while shown)
local function update()
    if not live then return end
    local now = math.max(0, math.min(state.now, live.model.duration))
    -- the view follows the player; at its edges the map stops and the
    -- player moves on to the edge (zoomed right out he moves freely)
    if state.follow and live.model.hasTrack then
        local x, y = raidmap.positionAt(live.model.points, now)
        if x then
            local u, v = raidmap.project(live.volume, x, y)
            local cu, cv = raidmap.followCentre(u, v, state.span, live.height / live.width)
            local scale = live.width / state.span
            if math.abs(cu - state.cu) * scale > 0.5 or math.abs(cv - state.cv) * scale > 0.5 then
                state.cu, state.cv = cu, cv
                layout()
            end
        end
    end
    -- at 0 and paused: everything shown faint, so the map is not empty
    local preview = now <= 0 and not state.playing
    if preview ~= live.preview then
        live.preview = preview
        for _, list in ipairs({ live.segments, live.mateSegments }) do
            for _, segment in ipairs(list) do
                -- the route on other floors faint
                local alpha = (preview and 0.4 or 1) * (segment.otherFloor and 0.3 or 1)
                opacity(segment.widget, segment, alpha)
                if segment.shadow then opacity(segment.shadow.widget, segment.shadow, alpha) end
            end
        end
        placeMarkers()
    end
    for _, segment in ipairs(live.segments) do
        local on = preview or segment.to <= now
        show(segment, on)
        if segment.shadow then show(segment.shadow, on) end
    end
    for _, segment in ipairs(live.mateSegments) do show(segment, preview or segment.to <= now) end
    -- the icons again when one more (or one fewer) is reached
    local reached = 0
    for _, marker in ipairs(live.markers) do if marker.event.t <= now then reached = reached + 1 end end
    if reached ~= live.reached then
        live.reached = reached
        placeMarkers()
    end
    local hover = live.hoverBundle
    for _, marker in ipairs(live.markers) do
        local reachedIt = preview or marker.event.t <= now or marker == live.selectedMarker
        local alpha = 1
        if preview then alpha = 0.4
        elseif live.selectedMarker and marker ~= live.selectedMarker then alpha = 0.4
        elseif state.playing and now - marker.event.t > 60 then alpha = 0.6 end
        if marker.otherFloor and marker ~= live.selectedMarker then alpha = math.min(alpha, 0.3) end
        opacity(marker.widget, marker, alpha)
        for _, badge in ipairs(marker.badges or {}) do opacity(badge.widget, badge, alpha) end
        -- shooter lines: for the selected event, a hovered or fanned
        -- bundle, and for 3 s of raid time after the event while playing
        if marker.line then
            local lineAlpha = 0
            -- legend: "auto" as above, "all" every reached one, "off" none
            if state.shooter ~= "off" and reachedIt and (not state.hiddenKinds[marker.event.kind] or marker == live.selectedMarker) then
                if marker == live.selectedMarker or marker.fanned or (hover and marker.bundle == hover) then lineAlpha = 0.7
                elseif state.playing and now - marker.event.t < 3 then lineAlpha = 0.8 * (1 - (now - marker.event.t) / 3) end
                if state.shooter == "all" and not marker.otherFloor then lineAlpha = math.max(lineAlpha, 0.5) end
            end
            local on = lineAlpha > 0.02
            show(marker.line, on)
            show(marker.dot, on)
            if on then
                opacity(marker.line.widget, marker.line, lineAlpha)
                opacity(marker.dot.widget, marker.dot, lineAlpha)
            end
        end
    end
    updateMates(now)
    local x, y = raidmap.positionAt(live.model.points, now)
    if x and live.player then
        local px, py = live.toMap(x, y)
        pcall(function() live.player.slot:SetPosition({ X = px, Y = py }) end)
        if live.playerShadow then pcall(function() live.playerShadow.slot:SetPosition({ X = px, Y = py }) end) end
        local heading, last
        for _, segment in ipairs(live.segments) do
            if segment.from <= now then heading = segment.angle end
            if segment.to <= now then last = segment end
            if segment.from > now then break end
        end
        if heading and heading ~= live.heading then
            live.heading = heading
            pcall(function() live.player.widget:SetRenderTransformAngle(heading + 90) end)
            if live.playerShadow then pcall(function() live.playerShadow.widget:SetRenderTransformAngle(heading + 90) end) end
        end
        -- the piece from the last full segment to the player
        if live.tail then
            local fromX, fromY
            if last then
                local toMap = mapper()
                fromX, fromY = toMap(last.u + last.du, last.v + last.dv)
            else
                fromX, fromY = live.toMap(live.model.points[1].x, live.model.points[1].y)
            end
            local dx, dy = px - fromX, py - fromY
            local length = math.sqrt(dx * dx + dy * dy)
            if length > 0 then
                placeStroke(live.tail, fromX, fromY, length, math.deg(math.atan(dy, dx)))
                placeStroke(live.tail.shadow, fromX, fromY, length, math.deg(math.atan(dy, dx)))
            end
            show(live.tail, length > 0 and now > 0)
            show(live.tail.shadow, length > 0 and now > 0)
        end
    end
    -- the weather icon beside the clock follows the replay
    if live.weather then
        local entry = raidmap.weatherAt(live.model.weather, now)
        if entry ~= live.weather.entry then
            live.weather.entry = entry
            local path = raidmap.weatherIcon(entry)
            local tex = path and texture(path)
            if tex then pcall(function() live.weather.image:SetBrushFromTexture(tex, false) end) end
            show(live.weather, tex ~= nil)
            local name = raidmap.weatherName(entry)
            if name and ui.giveTip then pcall(ui.giveTip, live.weather.widget, string.format(ui.t.mapWeather, name)) end
        end
    end
    local clock = raidmap.clockText(raidmap.gameTimeAt(live.model.points, now))
    if clock ~= live.clockShown and live.clock then
        live.clockShown = clock
        pcall(function() live.clock:SetText(FText(clock)) end)
    end
    local elapsed = raidmap.durationText(now) .. " / " .. raidmap.durationText(live.model.duration)
    if elapsed ~= live.timeShown and live.time then
        live.timeShown = elapsed
        pcall(function() live.time:SetText(FText(elapsed)) end)
    end
    if live.played then
        local width = live.width * raidmap.place(live.model, now)
        pcall(function()
            live.played:SetSize({ X = width, Y = 4 })
            live.head:SetPosition({ X = width - 1, Y = 0 })
        end)
    end
    -- with nothing selected the list shows where the
    -- replay is: the latest event lit until the next one, and kept in view
    -- while playing
    if live.rows and not (state.selected and live.model.events[state.selected]) then
        local current = raidmap.currentEvent(live.model.events, now)
        if current ~= live.currentRow then
            local before, row = live.rows[live.currentRow or 0], live.rows[current or 0]
            if before and before.item then before.item.selected = false end
            if row and row.item then
                row.item.selected = true
                if state.playing and ui.scrollToRow then ui.scrollToRow(live.listBox, row.item.button) end
            end
            live.currentRow = current
        end
    end
end

-- A clicked bundle: the view over its events (at least ZOOM_MIN
-- metres); still on one spot there, they fan out
local function openBundle(entry)
    if not (live and entry.members) then return end
    local minU, maxU, minV, maxV
    state.fan, state.fanFor = {}, state.selected
    for _, member in ipairs(entry.members) do
        local u, v = raidmap.project(live.volume, member.event.x, member.event.y)
        minU, maxU = math.min(minU or u, u), math.max(maxU or u, u)
        minV, maxV = math.min(minV or v, v), math.max(maxV or v, v)
        state.fan[#state.fan + 1] = member.event.index
    end
    local aspect = live.width / live.height
    state.span = raidmap.clampSpan(math.max(maxU - minU, (maxV - minV) * aspect) * 1.5, live.volume, aspect)
    state.cu, state.cv, state.zoom = (minU + maxU) / 2, (minV + maxV) / 2, "custom"
    if ui.render then ui.render(true) end
end

-- Mouse wheel: Lua cannot bind the wheel, so the map sits in a
-- scroll box of its own with room above and below. Each frame its offset is
-- read: away from the middle means the wheel turned; the view zooms and the
-- box goes back to the middle before anything is drawn.
local WHEEL_ROOM = 400
local WHEEL_RATE = 0.004 -- zoom per scrolled unit
local function wheel()
    local box = live.wheelBox
    if not box then return end
    local offset = try(function() return box:GetScrollOffset() end)
    if type(offset) ~= "number" then return end
    if not live.wheelReady then
        -- the box knows its size only after the first layout
        pcall(function() box:SetScrollOffset(WHEEL_ROOM) end)
        if math.abs(offset - WHEEL_ROOM) < 1 then live.wheelReady = true end
        return
    end
    local delta = offset - WHEEL_ROOM
    if math.abs(delta) < 0.5 then return end
    pcall(function() box:SetScrollOffset(WHEEL_ROOM) end)
    -- wheel down (offset grows) zooms out, up zooms in
    local factor = math.exp(math.max(-0.7, math.min(0.7, delta * WHEEL_RATE)))
    local span = raidmap.clampSpan(state.span * factor, live.volume, live.width / live.height)
    if math.abs(span - state.span) < 1e-9 then return end
    state.span, state.zoom = span, "custom"
    -- the whole map in view: back to its centre
    if span >= math.max(1, live.width / live.height) - 1e-9 then state.cu, state.cv, state.zoom = 0.5, 0.5, "full" end
    layout()
    update()
end

-- Frame time without engine calls: the frames per second are counted
-- against os.time() (whole seconds)
local frames = { second = nil, count = 0, fps = 60 }
-- Dragging: live.drag = { kind = "scrub" or "pan", button, x0, y0, ... }
-- while the pressed button stays down. A UMG button keeps IsPressed while the
-- mouse is held, wherever it goes.
local DRAG_THRESHOLD = 4
local function drag()
    local d = live.drag
    if not d then return end
    if try(function() return d.button:IsPressed() end) ~= true then
        if d.kind == "scrub" then
            state.playing = d.wasPlaying
            pcall(function() live.head:SetSize({ X = 2, Y = TIMELINE_HEIGHT }) end)
        elseif not d.moved and state.fan then
            state.fan = nil -- a click beside a fanned bundle folds it again
            placeMarkers()
        end
        live.drag = nil
        return
    end
    local x, y = mouse()
    if not x or not d.x0 then return end
    local dx, dy = x - d.x0, y - d.y0
    if not d.moved and math.abs(dx) + math.abs(dy) < DRAG_THRESHOLD then return end
    d.moved = true
    if d.kind == "scrub" then
        state.now = raidmap.timeAt(live.model, raidmap.place(live.model, d.at) + dx / live.width)
    else
        local perUnit = state.span / live.width -- texture units per map unit
        if state.follow then
            state.follow = false -- moving the map by hand ends following
            d.rerender = true
            if saveSettings then saveSettings() end
        end
        state.cu = math.max(0, math.min(1, d.cu - dx * perUnit))
        state.cv = math.max(0, math.min(1, d.cv - dy * perUnit))
        if state.zoom ~= "custom" then
            state.zoom = "custom"
            d.rerender = true -- Fit / Full lose their mark when the drag ends
        end
        layout()
    end
end

local function startDrag(kind, button, extra)
    if not live then return end
    local x, y = mouse()
    local d = { kind = kind, button = button, x0 = x, y0 = y }
    for key, value in pairs(extra or {}) do d[key] = value end
    if kind == "scrub" then
        d.wasPlaying, state.playing = state.playing, false
        state.now = d.at
        pcall(function() live.head:SetSize({ X = 4, Y = TIMELINE_HEIGHT }) end)
    else
        d.cu, d.cv = state.cu, state.cv
    end
    live.drag = d
end

-- The floor shown: where the replay is; paused with an event selected, the
-- floor of that event
function raidmap.shownVolume(model)
    if not model.floors then return nil end
    local t = state.now
    local selected = state.selected and model.events[state.selected]
    if selected and not state.playing then t = selected.t end
    return raidmap.volumeAt(model, t)
end

function raidmap.frame()
    if not live then return end
    if not valid(live.root) then live = nil return end
    local pending = live.pendingMap
    if pending then
        live.pendingMap = nil
        local tex = texture(pending.path) -- found anew, not kept
        if tex and valid(live.mapImage) then pcall(mapImage, tex, ui.context, pending.alpha, live.mapImage) end
        return -- the rest of the frame next time
    end
    local dragging = live.drag
    pcall(drag)
    -- the legend slides 54 a frame
    local legend = live.legend
    if legend and legend.x ~= legend.target then
        local step = legend.target > legend.x and 54 or -54
        legend.x = (math.abs(legend.target - legend.x) <= 54) and legend.target or legend.x + step
        pcall(function() legend.slot:SetPosition({ X = legend.x, Y = 16 }) end)
    end
    live.hoverBundle = nil
    for _, entry in ipairs(live.bundlePool or {}) do
        if entry.shown and try(function() return entry.button:IsHovered() end) == true then live.hoverBundle = entry break end
    end
    if dragging and not live.drag and dragging.rerender and ui.render then ui.render(true) return end
    local second = os.time()
    if second ~= frames.second then
        if frames.second and frames.count >= 5 then frames.fps = frames.count end
        frames.second, frames.count = second, 0
    end
    frames.count = frames.count + 1
    pcall(wheel)
    -- the floor changed: the page anew with the other map, not while dragging
    if live.model.floors and not live.drag then
        local volume = raidmap.shownVolume(live.model)
        if volume and volume ~= live.volume then
            -- floors on the same square only swap the map, no flicker
            if not (live.swapFloor and live.swapFloor(volume)) and ui.render then ui.render(true) return end
        end
    end
    if state.playing then
        local before = state.now
        state.now = raidmap.skipPause(live.model.pauses, before, before + state.speed / math.max(frames.fps, 10))
        if state.now >= live.model.duration then
            state.now, state.playing = live.model.duration, false
            update()
            if ui.render then ui.render(true) end -- the button says Play again
            return
        end
    end
    update()
end

function raidmap.active() return live ~= nil end

-- The Intel Center was left: the replay stops, its button says Play again
function raidmap.stop()
    if not state.playing then return end
    state.playing = false
    if live and ui.render then ui.render(true) end
end

-- SPACE, like the Play / Pause button
function raidmap.togglePlay()
    if not live then return end
    if state.now >= live.model.duration then state.now = 0 end
    state.playing = not state.playing
    if ui.render then ui.render(true) end
end
function raidmap.forget() live = nil end

local function controlButton(row, caption, on, first, onClick, tip, opts)
    ui.toggleButton(row, caption, on, first, onClick, tip or ui.t.tipToggle, opts)
end

-- Symbols of the controls: the game's sort arrow,
-- turned, and drawn bars. Which way the arrow points by itself is not known
-- yet: ARROW_TURN turns it to the right, the Ü key tries the next quarter.
local ARROW = "/Game/Blueprints/InventorySystem/Widgets/NEW_UI/Textures/Icons/T_IRR_VendorArrow"
raidmap.arrowTurn = 0 -- confirmed in the arrow points right by itself
local function symbol(parts)
    local color = ui.COLORS.accent
    local row = ui.hbox()
    row:SetVisibility(ui.HIT_TEST_INVISIBLE)
    for index, part in ipairs(parts) do
        local widget
        if part == "bar" or part == "pause" then
            widget = ui.sized(ui.rect(color), part == "bar" and 3 or 4, 16)
        else
            local image = ui.new("Image")
            local tex = texture(ARROW)
            if tex then pcall(function() image:SetBrushFromTexture(tex, false) end) end
            image:SetColorAndOpacity(color)
            pcall(function() image:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
            pcall(function() image:SetRenderTransformAngle(raidmap.arrowTurn + (part == "left" and 180 or 0)) end)
            widget = ui.sized(image, 16, 16)
        end
        local slot = ui.addColumn(row, widget, index == 1 and 0 or (part == "pause" and 4 or 2))
        pcall(function() slot:SetVerticalAlignment(2) end)
    end
    return row
end

-- Settings over restarts: main.lua gives raidmap.settings { read, write }
local settingsRead = false
local function readSettings()
    if settingsRead then return end
    settingsRead = true
    if not raidmap.settings then return end
    local ok, value = pcall(raidmap.settings.read)
    if ok and type(value) == "table" then
        state.legendOpen = value.legendOpen == true
        if value.shooter == "all" or value.shooter == "off" then state.shooter = value.shooter end
        state.follow = value.follow == true
        state.namesOff = value.namesOff == true
        state.hiddenKinds = {}
        for _, kind in ipairs(type(value.hiddenKinds) == "table" and value.hiddenKinds or {}) do state.hiddenKinds[kind] = true end
    end
end
saveSettings = function()
    if not raidmap.settings then return end
    local hidden = {}
    for kind in pairs(state.hiddenKinds) do hidden[#hidden + 1] = kind end
    table.sort(hidden)
    local ok, problem = pcall(raidmap.settings.write, { legendOpen = state.legendOpen, hiddenKinds = hidden, shooter = state.shooter, follow = state.follow,
        namesOff = state.namesOff == true })
    if not ok then log("Raid map settings not written: " .. tostring(problem)) end
end

-- The legend: a tab at the top left of the map,
-- 104 x 32 with an arrow and "Legend"; open, a panel of 216 x 296 slides in
-- beside it. The eight event kinds show and hide their icons on the map
-- (not in the list or the timeline); three sample rows explain the drawing.
local LEGEND_KINDS = { "start", "kill", "taken", "bleeding", "fracture", "medical", "key", "terminal", "death", "extract" }
local PANEL_WIDTH, PANEL_HEIGHT, TAB_WIDTH = 216, 344, 104 -- one row more (keys); terminals
local function buildLegend(canvas)
    local t, COLORS = ui.t, ui.COLORS
    local back = { R = COLORS.tile.R, G = COLORS.tile.G, B = COLORS.tile.B, A = 0.85 }
    local row = ui.hbox()
    row:SetVisibility(ui.SELF_HIT_TEST_INVISIBLE)
    -- the panel
    local list = ui.vbox()
    local function sample(widget, caption)
        local line = ui.hbox()
        local cell = ui.sized(widget, 16, 16)
        ui.addColumn(line, cell, 0)
        local label = ui.text(caption, 12, COLORS.label)
        local slot = ui.addColumn(line, label, 8)
        pcall(function() slot:SetVerticalAlignment(2) end)
        return ui.sized(line, PANEL_WIDTH - 32, 24), label
    end
    local kinds = { table.unpack(LEGEND_KINDS) }
    if #live.mates > 0 then kinds[#kinds + 1], kinds[#kinds + 2] = "revived", "mate-kill" end -- co-op only
    -- co-op: the names beside the other players, a click hides and shows them
    local height = PANEL_HEIGHT
    local function namesRow()
        height = height + 3 * 24 -- the names, revived, the mates' events
        local entry = sample(iconImage("player", live.mates[1].color), t.mapLegendNames)
        local button = ui.bareButton(entry, true)
        pcall(function() button:SetRenderOpacity(state.namesOff and 0.4 or 1) end)
        ui.addRow(list, button, 0)
        ui.clickable(button, function()
            state.namesOff = not state.namesOff
            pcall(function() button:SetRenderOpacity(state.namesOff and 0.4 or 1) end)
            for _, mate in ipairs(live and live.mates or {}) do show(mate.label, not state.namesOff) end
            saveSettings()
        end, nil, false, { tip = t.mapLegendToggle })
    end
    for _, kind in ipairs(kinds) do
        if kind == "mate-kill" then namesRow() end -- names and events of the others together
        local hidden = state.hiddenKinds[kind] == true
        local mates = kind == "mate-kill" -- one row for everything of the other players
        local shownColor = mates and live.mates[1].color or eventColor(kind)
        local icon = iconImage(kind, hidden and COLORS.muted or shownColor)
        local entry = (sample(icon, mates and t.mapLegendMates or eventTitle({ kind = kind })))
        local button = ui.bareButton(entry, true)
        pcall(function() button:SetRenderOpacity(hidden and 0.4 or 1) end)
        ui.addRow(list, button, 0)
        ui.clickable(button, function()
            local nowHidden = not state.hiddenKinds[kind]
            state.hiddenKinds[kind] = nowHidden or nil
            if mates then
                state.hiddenKinds["mate-death"], state.hiddenKinds["mate-revived"] = nowHidden or nil, nowHidden or nil
            end
            pcall(function() button:SetRenderOpacity(nowHidden and 0.4 or 1) end)
            pcall(function() icon:SetColorAndOpacity(nowHidden and COLORS.muted or shownColor) end)
            saveSettings()
            if live then placeMarkers() end
        end, nil, false, { tip = t.mapLegendToggle })
    end
    -- samples: the route, a shooter line, a bundle
    local route = ui.vbox()
    ui.addRow(route, ui.sized(ui.rect(COLORS.clear), 16, 5), 0)
    ui.addRow(route, ui.framed(ui.sized(ui.rect(COLORS.accent), 16, 2), back, 2), 0)
    ui.addRow(list, (sample(route, t.mapLegendRoute)), 8)
    local shooter = ui.hbox()
    local lineBox = ui.vbox()
    ui.addRow(lineBox, ui.sized(ui.rect(COLORS.clear), 10, 7), 0)
    ui.addRow(lineBox, ui.sized(ui.rect(COLORS.danger), 10, 2), 0)
    ui.addColumn(shooter, lineBox, 0)
    local dotBox = ui.vbox()
    ui.addRow(dotBox, ui.sized(ui.rect(COLORS.clear), 6, 5), 0)
    ui.addRow(dotBox, ui.sized(ui.rect(COLORS.danger), 6, 6), 0)
    ui.addColumn(shooter, dotBox, 0)
    -- a click switches the shooter lines: auto -> always -> off
    local MODES = { auto = "all", all = "off", off = "auto" }
    local function shooterCaption()
        local mode = { auto = t.mapShooterAuto, all = t.mapShooterAll, off = t.mapShooterOff }
        return t.mapLegendShooter .. "  ·  " .. (mode[state.shooter] or "")
    end
    local shooterEntry, shooterLabel = sample(shooter, shooterCaption())
    local shooterButton = ui.bareButton(shooterEntry, true)
    pcall(function() shooterButton:SetRenderOpacity(state.shooter == "off" and 0.4 or 1) end)
    ui.addRow(list, shooterButton, 0)
    ui.clickable(shooterButton, function()
        state.shooter = MODES[state.shooter] or "auto"
        pcall(function() shooterLabel:SetText(FText(shooterCaption())) end)
        pcall(function() shooterButton:SetRenderOpacity(state.shooter == "off" and 0.4 or 1) end)
        saveSettings()
    end, nil, false, { tip = t.mapShooterTip })
    local count = ui.text("3", 12, COLORS.accent)
    local inner = ui.new("Border")
    inner:SetBrushColor(COLORS.tile)
    centred(inner)
    inner:SetContent(count)
    local rim = ui.new("Border")
    rim:SetBrushColor(COLORS.danger)
    rim:SetPadding({ Left = 1, Top = 1, Right = 1, Bottom = 1 })
    rim:SetContent(inner)
    ui.addRow(list, (sample(rim, t.mapLegendBundle)), 0)
    local panel = ui.sized(ui.framed(list, back, 16), PANEL_WIDTH, height)
    ui.addColumn(row, panel, 0)
    -- the tab
    local tabRow = ui.hbox()
    local arrow = ui.new("Image")
    local tex = texture(ARROW)
    if tex then pcall(function() arrow:SetBrushFromTexture(tex, false) end) end
    arrow:SetColorAndOpacity(COLORS.accent)
    pcall(function() arrow:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
    pcall(function() arrow:SetRenderTransformAngle(state.legendOpen and 180 or 0) end)
    local arrowSlot = ui.addColumn(tabRow, ui.sized(arrow, 16, 16), 0)
    pcall(function() arrowSlot:SetVerticalAlignment(2) end)
    local tabLabel = ui.addColumn(tabRow, ui.text(t.mapLegend, 12, COLORS.accent), 8)
    pcall(function() tabLabel:SetVerticalAlignment(2) end)
    local tab = ui.bareButton(ui.sized(ui.framed(tabRow, back, 8), TAB_WIDTH, 32), true)
    ui.addColumn(row, tab, 0)
    local x = state.legendOpen and 0 or -PANEL_WIDTH
    local slot = slotOf(canvas, row, x, 16, PANEL_WIDTH + TAB_WIDTH, height)
    live.legend = { slot = slot, x = x, target = x }
    ui.clickable(tab, function()
        state.legendOpen = not state.legendOpen
        live.legend.target = state.legendOpen and 0 or -PANEL_WIDTH
        pcall(function() arrow:SetRenderTransformAngle(state.legendOpen and 180 or 0) end)
        saveSettings()
    end, nil, false, { tip = t.mapLegendTip })
end

-- The map, its controls, the timeline and the event list into `detail`
function raidmap.build(detail, record, helpers)
    ui = helpers
    live = nil
    readSettings()
    local t, COLORS = ui.t, ui.COLORS
    if type(record) ~= "table" then
        ui.addRow(detail, ui.text(t.mapNoFile, 15, COLORS.muted), 16, ui.H_LEFT)
        return
    end
    if state.raidId ~= record.startedAt then
        state.raidId, state.now, state.playing, state.selected = record.startedAt, 0, false, nil
        state.zoom = state.zoom == "full" and "full" or "fit"
    end
    local model = raidmap.model(record)
    local width, height = MAP_WIDTH, MAP_HEIGHT
    local outer = ui.hbox()
    local left = ui.vbox()

    local first = model.points[1]
    local volume = raidmap.shownVolume(model)
        or (first and raidmap.volumeFor(model.volumes, first.x, first.y, first.z)) or model.volumes[1]
    local standIn = false
    if not volume then volume, standIn = raidmap.pathVolume(model), true end
    if not volume then
        -- raids before 0.30 have no route and no map (test 0.35.7:
        -- "Raid map failed ... local 'volume'"), only the note
        ui.addRow(detail, ui.text(t.mapNoRoute, 15, COLORS.text), 16, ui.H_LEFT)
        return
    end

    -- the map: a canvas in a scroll box of its own (mouse wheel), clipped
    local canvas = ui.new("CanvasPanel")
    canvas:SetVisibility(ui.SELF_HIT_TEST_INVISIBLE)
    local column = ui.vbox()
    ui.addRow(column, ui.sized(ui.rect(COLORS.clear), width, WHEEL_ROOM), 0)
    ui.addRow(column, ui.sized(canvas, width, height), 0)
    ui.addRow(column, ui.sized(ui.rect(COLORS.clear), width, WHEEL_ROOM), 0)
    local wheelBox = ui.new("ScrollBox")
    pcall(function()
        wheelBox.bIsFocusable = false
        wheelBox.AnimateWheelScrolling = false
        wheelBox.bAnimateWheelScrolling = false
        wheelBox:SetScrollBarVisibility(1) -- collapsed
        wheelBox:SetConsumeMouseWheel(1) -- always
        wheelBox:SetAllowOverscroll(false)
    end)
    wheelBox:AddChild(column)
    wheelBox:SetVisibility(ui.VISIBLE)
    local box = ui.sized(wheelBox, width, height)
    pcall(function() box:SetClipping(1) end) -- clip to bounds
    local frame = ui.new("Border")
    frame:SetBrushColor(COLORS.line)
    frame:SetPadding({ Left = 1, Top = 1, Right = 1, Bottom = 1 })
    frame:SetContent(box)
    frame:SetVisibility(ui.SELF_HIT_TEST_INVISIBLE)
    ui.addRow(left, frame, 0, ui.H_LEFT)

    live = { root = canvas, model = model, volume = volume, width = width, height = height,
        segments = {}, mateSegments = {}, markers = {}, wheelBox = wheelBox }
    if state.zoom == "custom" and state.span then
        state.span = raidmap.clampSpan(state.span, volume, width / height)
    else
        state.cu, state.cv, state.span = raidmap.view(model, volume, state.zoom, width / height)
    end

    slotOf(canvas, ui.rect(COLORS.tile), 0, 0, width, height)
    local mapPath = not standIn and volume.texture and volume.texture:gsub("^%S+%s+", "") or nil
    -- no. 19: loading the 4096² texture takes 80-90 ms; it comes in the
    -- next frame, into an image already in its place under the route
    if mapPath then
        local image = ui.new("Image")
        image:SetVisibility(ui.HIDDEN)
        live.mapImage = image
        live.mapSlot = slotOf(canvas, image, 0, 0, 1, 1)
        live.pendingMap = { path = mapPath, alpha = model.hasTrack and 1 or 0.4 }
    end
    -- co-op: the ways of the other players, each in their colour, under the own one
    local mateColors = raidmap.mateColors(model.mates, ui)
    live.mates = {}
    for _, event in ipairs(model.events) do event.color = event.mate and mateColors[event.mate] or nil end
    for index, data in ipairs(model.mates) do
        if #data.points > 0 then
            local mate = { data = data, color = mateColors[index], name = data.name or ("P" .. (index + 1)), segments = {} }
            for _, segment in ipairs(raidmap.segments(data, volume)) do
                local line = stroke(canvas, mate.color, LINE)
                for key, value in pairs(segment) do line[key] = value end
                line.mate = data
                line.otherFloor = data.floors and raidmap.volumeAt(data, (segment.from + segment.to) / 2) ~= volume or nil
                mate.segments[#mate.segments + 1] = line
                live.mateSegments[#live.mateSegments + 1] = line
            end
            mate.tail = stroke(canvas, mate.color, LINE)
            live.mates[#live.mates + 1] = mate
        end
    end
    -- the route: a dark shadow under the line, so it reads on bright ground
    local shadowColor = { R = COLORS.tile.R, G = COLORS.tile.G, B = COLORS.tile.B, A = 0.7 }
    local pieces = raidmap.segments(model, volume)
    local shadows = {}
    for index = 1, #pieces do shadows[index] = stroke(canvas, shadowColor, 6) end
    local tailShadow = model.hasTrack and stroke(canvas, shadowColor, 6) or nil
    for index, segment in ipairs(pieces) do
        local line = stroke(canvas, COLORS.accent, LINE)
        for key, value in pairs(segment) do line[key] = value end
        line.otherFloor = model.floors and raidmap.volumeAt(model, (segment.from + segment.to) / 2) ~= volume or nil
        line.shadow = shadows[index]
        live.segments[#live.segments + 1] = line
    end
    if model.hasTrack then
        live.tail = stroke(canvas, COLORS.accent, LINE)
        live.tail.shadow = tailShadow
    end

    -- dragging the map: a clear button over it, under the event icons
    local pan = ui.bareButton(ui.rect(COLORS.clear), true)
    slotOf(canvas, pan, 0, 0, width, height)
    ui.clickable(pan, function() end, nil, false, { silent = true, onPress = function() startDrag("pan", pan) end })

    -- the events: shooter lines and fan lines first,
    -- then the icons, bleeding and fractures hanging on their hit, then the bundles
    local mapEvents = raidmap.mapEvents(model.events)
    -- the floor an event is on: of the player it belongs to; the one shown on a map without floors
    local function floorOf(event)
        local of = event.mate and model.mates[event.mate] or model
        if not of.floors or #of.floors == 0 then return live.volume end
        return raidmap.volumeAt(of, event.t)
    end
    live.floorOf = floorOf
    local selectedEvent = state.selected and model.events[state.selected]
    local selectedOnMap = selectedEvent and (selectedEvent.parent or selectedEvent)
    local markers = {}
    for _, event in ipairs(mapEvents) do
        local marker = { event = event, visible = ui.VISIBLE,
            otherFloor = floorOf(event) ~= volume or nil }
        if event.from and not isZero(event.from) and (event.kind == "kill" or event.kind == "taken" or event.kind == "death"
            or event.kind == "mate-kill" or event.kind == "mate-death") then
            local color = colorOf(event)
            marker.line = stroke(canvas, color, 2)
            local dot = ui.rect(color)
            dot:SetVisibility(ui.HIDDEN)
            marker.dot = { widget = dot, slot = slotOf(canvas, dot, 0, 0, 8, 8, 0.5, 0.5), visible = ui.HIT_TEST_INVISIBLE, shown = false }
        end
        marker.fanLine = stroke(canvas, COLORS.line, 1)
        markers[#markers + 1] = marker
    end
    for _, marker in ipairs(markers) do
        local event = marker.event
        local color = colorOf(event)
        local selected = event == selectedOnMap
        local icon = iconImage(event.kind, color)
        local size = ICON
        if event.kind == "mate-death" then icon = ui.framed(icon, COLORS.danger, 2) end -- a red rim: the kills look the same
        if selected then
            -- 32 with a 2 frame in the accent colour
            icon = ui.framed(ui.framed(icon, COLORS.tile, 2), COLORS.accent, 2)
            size = ICON + 8 + 4
            live.selectedMarker = marker
        end
        local button = ui.bareButton(icon, true)
        marker.widget, marker.slot = button, slotOf(canvas, button, 0, 0, size, size, 0.5, 0.5)
        button:SetVisibility(ui.HIDDEN)
        marker.shown = false
        local tip = eventTitle(event) .. "  ·  " .. raidmap.durationText(event.t)
            .. ((eventDetail(event) ~= "") and ("\n" .. eventDetail(event)) or "")
        marker.badges = {}
        for _, child in ipairs(event.attached or {}) do
            local badge = ui.framed(iconImage(child.kind, eventColor(child.kind)), { R = COLORS.tile.R, G = COLORS.tile.G, B = COLORS.tile.B, A = 0.85 }, 2)
            badge:SetVisibility(ui.HIDDEN)
            marker.badges[#marker.badges + 1] = { widget = badge, slot = slotOf(canvas, badge, 0, 0, BADGE, BADGE), visible = ui.HIT_TEST_INVISIBLE, shown = false, kind = child.kind }
            tip = tip .. "\n+ " .. eventTitle(child) .. "  ·  " .. raidmap.durationText(child.t)
        end
        ui.clickable(button, function()
            -- selecting keeps the replay where it is
            state.selected, state.scrollToRow = event.index, true
            ui.render(true)
        end, nil, selected, { tip = tip })
        live.markers[#live.markers + 1] = marker
    end
    -- bundles: a 28 square in the tile colour, its rim in the colour of the worst event, the count inside
    live.bundlePool = {}
    for _ = 1, math.min(40, #mapEvents // 2 + 1) do
        local count = ui.text("", 12, COLORS.accent)
        local inner = ui.new("Border")
        inner:SetBrushColor(COLORS.tile)
        centred(inner)
        inner:SetContent(count)
        local rim = ui.new("Border")
        rim:SetBrushColor(COLORS.danger)
        rim:SetPadding({ Left = 2, Top = 2, Right = 2, Bottom = 2 })
        rim:SetContent(inner)
        local button = ui.bareButton(rim, true)
        button:SetVisibility(ui.HIDDEN)
        local entry = { widget = button, button = button, rim = rim, count = count, visible = ui.VISIBLE, shown = false,
            slot = slotOf(canvas, button, 0, 0, BUNDLE, BUNDLE, 0.5, 0.5) }
        ui.clickable(button, function() openBundle(entry) end, nil, false, {})
        live.bundlePool[#live.bundlePool + 1] = entry
    end

    -- the other players under the own arrow: the same arrow in their colour, with the name
    for _, mate in ipairs(live.mates) do
        local dark = { R = COLORS.tile.R, G = COLORS.tile.G, B = COLORS.tile.B, A = 0.85 }
        local function part(widget, size)
            pcall(function() widget:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
            return { widget = widget, slot = slotOf(canvas, widget, 0, 0, size, size, 0.5, 0.5) }
        end
        mate.rim = part(iconImage("player", dark), PLAYER_ICON + 8)
        mate.arrow = part(iconImage("player", mate.color), PLAYER_ICON)
        local label = ui.framed(ui.text(mate.name, 12, raidmap.textColor(mate.color, ui)), dark, 4)
        label:SetVisibility(state.namesOff and ui.HIDDEN or ui.HIT_TEST_INVISIBLE)
        local slot = canvas:AddChildToCanvas(label)
        slot:SetAutoSize(true)
        slot:SetAlignment({ X = 0, Y = 0.5 })
        mate.label = { widget = label, slot = slot, visible = ui.HIT_TEST_INVISIBLE, shown = not state.namesOff }
    end
    if model.hasTrack then
        -- the player arrow with a dark rim: the same icon, larger, underneath
        local rim = iconImage("player", { R = COLORS.tile.R, G = COLORS.tile.G, B = COLORS.tile.B, A = 0.85 })
        live.playerShadow = { widget = rim, slot = slotOf(canvas, rim, 0, 0, PLAYER_ICON + 8, PLAYER_ICON + 8, 0.5, 0.5) }
        pcall(function() rim:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
        local player = iconImage("player", COLORS.accent) -- the colour of the own route
        live.player = { widget = player, slot = slotOf(canvas, player, 0, 0, PLAYER_ICON, PLAYER_ICON, 0.5, 0.5) }
        pcall(function() player:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
    else
        local note = ui.text(t.mapNoRoute, 15, COLORS.text)
        local slot = canvas:AddChildToCanvas(note)
        slot:SetAutoSize(true)
        slot:SetAlignment({ X = 0.5, Y = 0.5 })
        slot:SetPosition({ X = width / 2, Y = height / 2 })
    end
    if not mapPath then
        local note = ui.text(string.format(t.mapNoMap, ui.mapName(record.map, t.unknownMap)), 12, COLORS.muted)
        local slot = canvas:AddChildToCanvas(note)
        slot:SetAutoSize(true)
        slot:SetPosition({ X = 16, Y = height - 32 })
    end
    -- the game clock, top centre
    local clock = ui.text("--:--", 18, COLORS.text)
    local clockRow = clock
    if model.weather then
        clockRow = ui.hbox()
        local clockSlot = ui.addColumn(clockRow, clock, 0)
        pcall(function() clockSlot:SetVerticalAlignment(2) end)
        local image = ui.new("Image")
        image:SetColorAndOpacity(COLORS.text)
        local button = ui.bareButton(ui.sized(image, 24, 24), true)
        button:SetVisibility(ui.HIDDEN)
        local iconSlot = ui.addColumn(clockRow, button, 8)
        pcall(function() iconSlot:SetVerticalAlignment(2) end)
        ui.clickable(button, function() end, nil, false, { silent = true })
        live.weather = { widget = button, image = image, visible = ui.VISIBLE, shown = false, entry = false }
    end
    local clockContent = clockRow
    -- on a map with floors (Bunker) the floor shown under the clock
    local names = #(model.floors or {}) > 1 and raidmap.floorNames(model.volumes)
    local floor = names and names[volume]
    if floor then
        clockContent = ui.vbox()
        local clockSlot = ui.addRow(clockContent, clockRow, 0)
        pcall(function() clockSlot:SetHorizontalAlignment(2) end)
        local floorText = floor.surface and t.mapSurface or string.format(t.mapFloor, floor.number)
        local floorLabel = ui.text(floorText, 12, COLORS.label)
        local floorSlot = ui.addRow(clockContent, floorLabel, 0)
        pcall(function() floorSlot:SetHorizontalAlignment(2) end)
        live.floorLabel = floorLabel
    end
    -- another floor on the same square (Bunker): only the texture, the
    -- faint parts and the name change; else (another square) the page anew
    live.swapFloor = function(next)
        if not (next.at and volume.at and next.size == live.volume.size and next.at[1] == live.volume.at[1]
            and next.at[2] == live.volume.at[2] and next.texture) then return false end
        local tex = texture((next.texture:gsub("^%S+%s+", "")))
        if not tex then return false end
        forceResident(tex)
        local ok
        if live.mapInstance then
            ok = pcall(function() live.mapInstance:SetTextureParameterValue(FName("MapTexture"), tex) end)
        elseif live.mapImage then
            ok = pcall(function() live.mapImage:SetBrushFromTexture(tex, false) end)
        end
        if not ok then return false end
        live.volume = next
        for _, segment in ipairs(live.segments) do
            segment.otherFloor = raidmap.volumeAt(model, (segment.from + segment.to) / 2) ~= next or nil
        end
        for _, segment in ipairs(live.mateSegments) do
            segment.otherFloor = segment.mate.floors and raidmap.volumeAt(segment.mate, (segment.from + segment.to) / 2) ~= next or nil
        end
        for _, marker in ipairs(live.markers) do marker.otherFloor = live.floorOf(marker.event) ~= next or nil end
        live.preview = nil -- update() sets the faint route again
        local name = names and names[next]
        if name and live.floorLabel then
            pcall(function() live.floorLabel:SetText(FText(name.surface and t.mapSurface or string.format(t.mapFloor, name.number))) end)
        end
        return true
    end
    local clockTile = ui.framed(clockContent, { R = COLORS.tile.R, G = COLORS.tile.G, B = COLORS.tile.B, A = 0.85 }, 8)
    local clockSlot = canvas:AddChildToCanvas(clockTile)
    clockSlot:SetAutoSize(true)
    clockSlot:SetAlignment({ X = 0.5, Y = 0 })
    clockSlot:SetPosition({ X = width / 2, Y = 8 })
    live.clock = clock
    buildLegend(canvas)

    -- controls: back to the start, play / pause, speeds, zoom, time
    -- |<< 64, Play/Pause 96, 10x 30x 60x 64 each,
    -- >>| 64, a spacer, Fit Route and Full Map 152 each; gaps 4; 1100 in all
    local controls = ui.hbox()
    controlButton(controls, t.mapRestart, false, true, function()
        state.now, state.playing = 0, false
        ui.render(true)
    end, t.mapRestart, { width = 64, icon = symbol({ "bar", "left" }) })
    controlButton(controls, "", false, false, raidmap.togglePlay, state.playing and t.mapPause or t.mapPlay,
        { width = 96, gap = 4, icon = symbol(state.playing and { "pause", "pause" } or { "right" }) })
    for _, speed in ipairs(SPEEDS) do
        controlButton(controls, speed .. "x", state.speed == speed, false, function()
            state.speed = speed
            ui.render(true)
        end, nil, { width = SPEED_WIDTH, gap = 4 })
    end
    controlButton(controls, t.mapEnd, false, false, function()
        state.now, state.playing = model.duration, false
        ui.render(true)
    end, t.mapEnd, { width = 64, gap = 4, icon = symbol({ "right", "bar" }) })
    ui.addColumn(controls, ui.new("Spacer"), 0, 1)
    controlButton(controls, t.mapFollow, state.follow, false, function()
        state.follow = not state.follow
        saveSettings()
        ui.render(true)
    end, t.mapFollowTip, { width = 152, gap = 0 })
    controlButton(controls, t.mapFit, state.zoom == "fit", false, function()
        state.zoom = "fit"
        ui.render(true)
    end, nil, { width = 152, gap = 4 })
    controlButton(controls, t.mapFull, state.zoom == "full", false, function()
        state.zoom = "full"
        ui.render(true)
    end, nil, { width = 152, gap = 4 })
    ui.addRow(left, ui.sized(controls, width, nil), 8, ui.H_LEFT)

    -- timeline: kills above the axis, hits taken, keys and medical items below, the played part and
    -- the play head; click strips on top
    local overlay = ui.new("Overlay")
    overlay:SetVisibility(ui.SELF_HIT_TEST_INVISIBLE)
    local line = ui.new("CanvasPanel")
    line:SetVisibility(ui.HIT_TEST_INVISIBLE)
    local axisY = TIMELINE_HEIGHT / 2
    local function placeOf(t) return width * (raidmap.place(model, t)) end
    slotOf(line, ui.rect(COLORS.tile), 0, 0, width, TIMELINE_HEIGHT)
    -- terminals as gold bars behind everything, as long as they were
    -- used and higher than the marks, so a fight beside them stays readable
    -- they end halfway between the marks and the edge of the timeline
    local MARK = 22 -- from the axis to the outer end of a mark
    local goldTop = math.floor((axisY - MARK) / 2)
    for _, event in ipairs(model.events) do
        if event.kind == "terminal" then
            local gold = COLORS.terminal or COLORS.accent
            slotOf(line, ui.rect({ R = gold.R, G = gold.G, B = gold.B, A = event.hacked and 0.45 or 0.3 }),
                placeOf(event.t), goldTop, math.max(4, placeOf(event.t + (event.length or 0)) - placeOf(event.t)), TIMELINE_HEIGHT - 2 * goldTop)
        end
    end
    slotOf(line, ui.rect(COLORS.line), 0, axisY - AXIS / 2, width, AXIS)
    live.played = slotOf(line, ui.rect(COLORS.accent), 0, axisY - 2, 0, 4)
    -- where each event is drawn: above the axis the enemies, below your own
    local function markOf(event)
        if event.kind == "kill" then return axisY - MARK, 18, eventColor("kill", event.boss) end
        -- the other players: shorter, in their colour
        if event.kind == "mate-kill" then return axisY - 15, 11, colorOf(event) end
        if event.mate or event.kind == "revived" then return axisY + 4, 11, colorOf(event) end
        if event.kind == "taken" or event.kind == "death" then return axisY + 4, 18, COLORS.danger end
        -- your own actions below as well, shorter; in the colour of their icons
        if event.kind == "key" or event.kind == "medical" then return axisY + 4, 11, eventColor(event.kind) end
        if event.kind == "terminal" then return axisY + 4, 11, eventColor(event.kind) end
    end
    for _, event in ipairs(model.events) do
        local y, h, color = markOf(event)
        if y then slotOf(line, ui.rect(color), placeOf(event.t) - 2, y, 4, h) end
    end
    -- pauses as a dark stretch of the axis (the replay jumps over them)
    for _, pause in ipairs(model.pauses or {}) do
        local x = placeOf(pause.from)
        slotOf(line, ui.rect(COLORS.muted), x, axisY - 6, math.max(2, placeOf(pause.to) - x), 12)
    end
    live.head = slotOf(line, ui.rect(COLORS.text), -1, 0, 2, TIMELINE_HEIGHT)
    -- the event selected in the list, a red laser dot on the axis; with
    -- its glow three times as high as the line (twice was hard to see)
    local chosen = model.events[state.selected or 0]
    local laser = chosen and ui.laser and ui.laser()
    if laser then slotOf(line, laser, placeOf(chosen.t) - AXIS * 1.5, axisY - AXIS * 1.5, AXIS * 3, AXIS * 3) end
    pcall(function() overlay:AddChildToOverlay(ui.sized(line, width, TIMELINE_HEIGHT)) end)
    local strips = ui.hbox()
    local stripWidth = width / STRIPS
    for index = 1, STRIPS do
        local strip = ui.bareButton(ui.sized(ui.rect(COLORS.clear), stripWidth, TIMELINE_HEIGHT), true)
        ui.addColumn(strips, strip, 0)
        local at = raidmap.timeAt(model, (index - 0.5) / STRIPS)
        -- pressed, the route jumps there; held, it follows the mouse
        -- (no hover texts: they flickered while dragging, the time is shown below)
        ui.clickable(strip, function() end, nil, false,
            { silent = true, onPress = function() startDrag("scrub", strip, { at = at }) end })
    end
    pcall(function() overlay:AddChildToOverlay(strips) end)
    -- every mark is a button over the strips, lit under the mouse like
    -- the columns of the kill distances; a click selects the event as in the list
    local marks = ui.new("CanvasPanel")
    marks:SetVisibility(ui.SELF_HIT_TEST_INVISIBLE)
    for index, event in ipairs(model.events) do
        local y, h = markOf(event)
        if y then
            local top = y < axisY and 0 or axisY
            local highlight = ui.rect(COLORS.clear)
            local button = ui.bareButton(ui.sized(highlight, 12, axisY), true)
            slotOf(marks, button, placeOf(event.t) - 6, top, 12, axisY)
            ui.clickable(button, function()
                state.selected, state.now = index, event.t
                state.scrollToRow = true
                ui.render(true)
            end, { highlight }, state.selected == index,
                { tip = raidmap.durationText(event.t) .. "  ·  " .. eventTitle(event)
                    .. ((eventDetail(event) ~= "") and ("\n" .. eventDetail(event)) or "") })
        end
    end
    pcall(function() overlay:AddChildToOverlay(ui.sized(marks, width, TIMELINE_HEIGHT)) end)
    ui.addRow(left, overlay, 8, ui.H_LEFT)
    -- the played time in the middle under the timeline
    local scaleRow = ui.hbox()
    local time = ui.text("", 15, COLORS.text)
    live.time = time
    local startLabel = ui.text("0:00:00", 12, COLORS.label)
    local endLabel = ui.text(raidmap.durationText(model.duration), 12, COLORS.label)
    pcall(function() endLabel:SetJustification(2) end)
    ui.addColumn(scaleRow, ui.sized(startLabel, 200, nil), 0)
    local middle = ui.hbox()
    ui.addColumn(middle, ui.new("Spacer"), 0, 1)
    ui.addColumn(middle, time, 0)
    ui.addColumn(middle, ui.new("Spacer"), 0, 1)
    ui.addColumn(scaleRow, middle, 0, 1)
    ui.addColumn(scaleRow, ui.sized(endLabel, 200, nil), 0)
    ui.addRow(left, ui.sized(scaleRow, width, nil), 4, ui.H_LEFT)
    ui.addRow(left, ui.sized(ui.rect(COLORS.clear), nil, 16), 0) -- room to the bottom line
    ui.addColumn(outer, left, 0)

    -- the events in order; a click jumps there
    local right = ui.vbox()
    local rows = {}
    for index, event in ipairs(model.events) do
        rows[#rows + 1] = {
            raidmap.durationText(event.t), event.color and { eventTitle(event), raidmap.textColor(event.color, ui) } or eventTitle(event),
            event.color and { eventDetail(event), raidmap.textColor(event.color, ui) } or eventDetail(event),
            selected = state.selected == index,
            onClick = function()
                -- keeps the replay where it is; a second click lets go
                state.selected = state.selected ~= index and index or nil
                ui.render(true)
            end,
        }
    end
    rows.fullWidth = true
    rows.cellSizes = { 15, 15, 12 } -- the details were cut off
    -- the event column as wide as its longest title (about 10 per character), the details get the rest
    local longest = 0
    for _, event in ipairs(model.events) do longest = math.max(longest, utf8.len(eventTitle(event)) or 0) end
    rows.lastFills = { 78, math.max(110, math.min(195, longest * 10 + 14)) }
    local listWidth = (helpers.width or 1650) - width - 24
    if ui.clearSelectedRow then ui.clearSelectedRow() end
    -- on the game's grid panel, the rows edge to edge
    local grid = ui.gridWidget and ui.gridWidget() or nil
    rows.onGrid = grid ~= nil
    local head = ui.vbox()
    -- the table was as wide as the whole column, its box 24 narrower,
    -- so the details ran under the scroll bar; 16 more for the bar
    -- the column heads at the top of the map, the rows up to the bar
    rows.headTop = 0
    ui.tableOf(head, { { t.mapTimeCol, 0.65 }, { t.mapEventCol, 1.0 }, { t.mapDetailCol, 2.15 } }, rows, t.mapNoEvents, nil,
        listWidth - (grid and 12 or 40), right)
    local scroll = ui.makeScroll(grid and right or ui.sized(right, listWidth - 24, nil), false, grid ~= nil)
    -- a clicked icon scrolls its row into view
    if state.scrollToRow and ui.scrollToSelected then ui.scrollToSelected(scroll)
    elseif ui.keepScroll then ui.keepScroll("raidmap:" .. tostring(state.raidId), scroll) end -- a click in the list keeps its place
    state.scrollToRow = nil
    live.rows, live.listBox = rows, scroll
    local column = ui.vbox()
    ui.addRow(column, head, 0)
    local rowsSlot = ui.addRow(column, scroll, 0)
    pcall(function() rowsSlot:SetSize({ SizeRule = 1, Value = 1 }) end)
    -- the panel itself, heads and rows in it, from the
    -- top of the map to the bottom of the timeline (measured: controls 33)
    ui.addColumn(outer, ui.sized(ui.onGrid and ui.onGrid(grid, column) or column, listWidth,
        height + 2 + 8 + 33 + 8 + TIMELINE_HEIGHT), 24)
    ui.addRow(detail, outer, 16, ui.H_LEFT)
    layout()
    update()
end

-- Textures found for a build are forgotten with its end, also after an error
do
    local build = raidmap.build
    function raidmap.build(...)
        textures, building = {}, true
        local ok, problem = pcall(build, ...)
        textures, building = {}, false
        if not ok then error(problem, 0) end
    end
end

return function(helpers)
    log, try, valid = helpers.log, helpers.try, helpers.valid
    return raidmap
end
