-- Raid map (0.31.0, backlog no. 21): the pure part of raidmap.lua
-- Run from IRR-Raid-History/: lua5.4 tools/raidmap-test.lua
local logs = {}
local raidmap = dofile("Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/raidmap.lua")({
    log = function(line) logs[#logs + 1] = line end,
    try = function(f) local ok, v = pcall(f) if ok then return v end end,
    valid = function(o) return o ~= nil end,
})

raidmap.realEffect = dofile("Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/report.lua").realEffect

-- A raid like the Quarry test of 0.30.0: volume centre (-875.2 | -565.7) m, 1250 m square
local volume = { at = { -875.2, -565.7, 58.1 }, size = 125000, priority = 0,
    texture = "Texture2D /Game/Blueprints/MissionSystem/Textures/Minimaps/T_LVL_Quarry_Minimap_X.T_LVL_Quarry_Minimap_X" }
local record = {
    startedAt = 1000, startClock = 1000, map = "LVL_Quarry",
    world = { volumes = { volume } },
    track = {
        { t = 3, x = -533.7, y = -789.4, z = 51, g = 20940, s = 20940 },
        { t = 6, x = -540.0, y = -780.0, z = 51, g = 20940, s = 20940 },
        { t = 9, x = -560.0, y = -760.0, z = 52, g = 21000, s = 21000 },
        { t = 12, x = -600.0, y = -740.0, z = 53, g = 21000, s = 21000 },
    },
    events = {
        { kind = "death", clock = 1007, targetIsLocal = false,
          damage = { instigatorIsLocal = true, at = { -650, -720, 52 }, from = { -545, -775, 51 }, weapon = "ID_SR-25", distance = 120, bodyPart = "Head" } },
        { kind = "hit", clock = 1008, targetIsLocal = true,
          damage = { instigatorIsLocal = false, at = { -555, -765, 52 }, from = { -600, -700, 50 }, bodyPart = "Thorax" } },
        { kind = "effect", clock = 1009, effect = "Wounded", heavy = true, confirmed = true },
        -- 0.35.2: the game's roll failed, the mod saw no effect: not shown
        { kind = "effect", clock = 1009, effect = "Fractured" },
        { kind = "item-use", clock = 1010, ability = "SGA_UseMedic_C", item = "ID_Bandage" },
        -- 0.35.6: a terminal used from 1010 to 1011 and hacked, at the terminal
        { kind = "terminal", clock = 1010, until_ = 1011, hacked = true, at = { -580, -750, 52 } },
        -- a fall: impact at 0,0,0, placed on the track instead
        { kind = "hit", clock = 1011, targetIsLocal = true, damage = { instigatorIsLocal = true, at = { 0, 0, 0 }, bodyPart = "RightFoot" } },
    },
}

local model = raidmap.model(record)
assert(model.hasTrack and #model.points == 4, "track points")
local kinds = {}
for _, event in ipairs(model.events) do kinds[#kinds + 1] = event.kind end
assert(table.concat(kinds, ",") == "start,kill,taken,bleeding,medical,terminal,taken,extract", "events: " .. table.concat(kinds, ","))
assert(model.events[2].number == 1, "a kill has its number in the raid")
record.unfinished = true -- 0.44.1: the game ended in the raid, nobody extracted
do local events = raidmap.model(record).events; assert(events[#events].kind == "unfinished", "end of an unfinished raid") end
record.unfinished = nil
local kill = model.events[2]
assert(raidmap.gameTimeAt({ { t = 0, g = 85380 } }, 5) == nil, "no sky time, no clock (0.35.2)")
do -- 0.37.2: the pad's clock, the game clock plus the map's zone (Bunker, 2026-12-20), over midnight
    local track = { { t = 1, g = 76020, s = 84446 }, { t = 478, g = 78420, s = 194 }, { t = 950, g = 80640 } }
    assert(raidmap.clockText(raidmap.gameTimeAt(track, 1)) == "23:27", "pad time at the start")
    assert(raidmap.clockText(raidmap.gameTimeAt(track, 480)) == "00:07", "pad time after midnight")
    assert(raidmap.clockText(raidmap.gameTimeAt(track, 960)) == "00:44", "pad time at the terminal (noted: 12:44 AM)")
end
do -- 0.35.8: weather changes as events, only when the preset changes
    local weatherModel = raidmap.model({ startedAt = 1000, events = {},
        track = { { t = 0, x = 1, y = 2, z = 0 }, { t = 100, x = 5, y = 2, z = 0 } },
        world = { weatherNow = { preset = "ClearSkies", name = "Clear Sky" } },
        weatherChanges = { { t = 30, now = { preset = "ClearSkies" } }, { t = 60, now = { preset = "Rain_Thunderstorm", name = "Thunderstorm" } } } })
    local found = {}
    for _, event in ipairs(weatherModel.events) do if event.kind == "weather" then found[#found + 1] = event end end
    assert(#found == 1 and found[1].t == 60 and found[1].now.name == "Thunderstorm", "weather change events: " .. #found)
    for _, event in ipairs(raidmap.mapEvents(weatherModel.events)) do assert(event.kind ~= "weather", "weather has no icon on the map") end
    -- raids before 0.30: no route, no map, no volume (the map shows its note)
    local old = raidmap.model({ startedAt = 1000, events = { { kind = "death", clock = 1010, damage = { instigatorIsLocal = true } } } })
    assert(#old.points == 0 and raidmap.pathVolume(old) == nil, "an old raid has no volume")
end
do -- 0.50.7: events of the same second keep their recorded order, the raid's end comes last
    for count = 0, 40 do
        local events = {}
        for i = 1, count do
            events[i] = { kind = "hit", clock = 1000 + i // 3, targetIsLocal = true, damage = { at = { i, 1, 1 }, bodyPart = "Thorax" } }
        end
        local function hit(kind) return { kind = kind, clock = 1100, targetIsLocal = true, damage = { at = { 99, 1, 1 }, bodyPart = "LeftArm" } } end
        events[#events + 1], events[#events + 2] = hit("hit"), hit("death")
        events[#events + 1] = { kind = "item-use", clock = 1100, ability = "SGA_UseMedic_C", item = "ID_Bandage" }
        local shown = raidmap.model({ startedAt = 1000, events = events, track = { { t = 0, x = 1, y = 2, z = 0 }, { t = 100, x = 5, y = 2, z = 0 } } }).events
        assert(#shown == count + 4 and shown[1].kind == "start", "events of the same second: " .. #shown)
        for i = 1, count do assert(shown[i + 1].x == i, "recorded order lost with " .. count .. " events") end
        assert(shown[#shown].kind == "death" and shown[#shown - 2].kind == "taken", "death is the last event (" .. count .. " before)")
    end
end
do -- 0.35.6: terminals with their length, weapons by their model
    local terminalEvent
    for _, event in ipairs(model.events) do if event.kind == "terminal" then terminalEvent = event end end
    assert(terminalEvent and terminalEvent.length == 1 and terminalEvent.hacked and terminalEvent.x == -580, "terminal event")
    assert(raidmap.shortWeapon("Sig Sauer MCX Virtus") == "Virtus" and raidmap.shortWeapon("Colt M4A1") == "M4A1"
        and raidmap.shortWeapon("AUG A3") == "AUG A3" and raidmap.shortWeapon("Benelli M2") == "Benelli M2"
        and raidmap.shortWeapon("AK-74M") == "AK-74M", "short weapon names")
end
assert(kill.x == -650 and kill.y == -720, "the kill lies where the enemy fell")
local fall = model.events[6]
assert(fall.x and fall.x ~= 0, "a hit at 0,0,0 is placed on the track")
assert(model.duration == 12, "duration: " .. model.duration)

-- position between two points, and the game clock
local x, y = raidmap.positionAt(model.points, 4.5)
assert(math.abs(x - (-536.85)) < 0.01 and math.abs(y - (-784.7)) < 0.01, "interpolated position")
assert(raidmap.clockText(raidmap.gameTimeAt(model.points, 10)) == "05:50", "game clock at 10 s")
assert(raidmap.durationText(454) == "0:07:34", "duration text")

-- projection: the volume's centre is the middle of the texture, its corners the edges
local u, v = raidmap.project(volume, -875.2, -565.7)
assert(math.abs(u - 0.5) < 1e-9 and math.abs(v - 0.5) < 1e-9, "centre of the map")
u, v = raidmap.project(volume, -875.2 + 625, -565.7 + 625) -- +X is up, +Y is right (orientation 1)
assert(math.abs(u - 1) < 1e-9 and math.abs(v - 0) < 1e-9, "corner: " .. u .. " " .. v)

-- view: "fit" frames the path with room, at least 150 m; "full" is the whole map
local cu, cv, span = raidmap.view(model, volume, "fit")
assert(span >= 150 / 1250 - 1e-9 and span < 0.2, "fit span: " .. span)
local pu, pv = raidmap.project(volume, -533.7, -789.4)
assert(math.abs(pu - cu) <= span / 2 and math.abs(pv - cv) <= span / 2, "the start is inside the view")
local fu, fv, fs = raidmap.view(model, volume, "full")
assert(fu == 0.5 and fv == 0.5 and fs == 1, "full map")

-- segments in texture units, merged until 0.5 m long, each with the time it is reached
local segments = raidmap.segments(model, volume)
assert(#segments == 3, "segments: " .. #segments)
for _, segment in ipairs(segments) do assert(segment.length > 0 and segment.to > segment.from, "segment length and times") end
local last = segments[#segments]
local eu, ev = raidmap.project(volume, -600, -740)
assert(math.abs(last.u + last.du - eu) < 1e-9 and math.abs(last.v + last.dv - ev) < 1e-9, "the last segment ends at the last point")

-- a wide map (1100 x 820, 0.31.2): "full" shows the whole square, the zoom stays between 150 m and that
local aspect = 1100 / 820
local _, _, wide = raidmap.view(model, volume, "full", aspect)
assert(math.abs(wide - aspect) < 1e-9, "full width for a wide map")
assert(math.abs(raidmap.clampSpan(99, volume, aspect) - aspect) < 1e-9, "zoomed out at most to the whole map")
assert(math.abs(raidmap.clampSpan(0.001, volume, aspect) - 40 / 1250) < 1e-9, "zoomed in at most to 40 m (0.31.6)")
local _, _, fitWide = raidmap.view(model, volume, "fit", aspect)
assert(fitWide >= 150 / 1250 - 1e-9, "fit on a wide map")
-- without minimap data a stand-in square around the path
local standIn = raidmap.pathVolume(model)
assert(standIn and standIn.size >= 150 * 100 and standIn.standIn, "stand-in volume")

-- the floor: of two volumes the one holding the point, nearest in height
local upper = { at = { -875.2, -565.7, 20 }, size = 125000, texture = "x" }
local lower = { at = { -875.2, -565.7, -10 }, size = 125000, texture = "y" }
assert(raidmap.volumeFor({ upper, lower }, -800, -500, -8) == lower, "lower floor")
assert(raidmap.volumeFor({ upper, lower }, -800, -500, 18) == upper, "upper floor")

-- a raid from before 0.30.0: no track, no volumes
local old = raidmap.model({ startedAt = 1, events = {} })
assert(not old.hasTrack and #old.events == 0 and #old.volumes == 0, "old raid")
print("raidmap-test ok: events, positions, clock, projection, view, segments, floors")

-- 0.31.6: bleeding and fractures hang on their hit; bundles; fanning; the worst event
do
    local events = {
        { kind = "taken", t = 100, x = 0, y = 0 },
        { kind = "bleeding", t = 101, x = 2, y = 0 },
        { kind = "fracture", t = 101, x = 0, y = 3 },
        { kind = "bleeding", t = 200, x = 0, y = 0 }, -- no hit near in time: its own icon
        { kind = "kill", t = 102, x = 50, y = 0 },
    }
    local onMap = raidmap.mapEvents(events)
    assert(#onMap == 3, "two of five hang on the hit: " .. #onMap)
    assert(#events[1].attached == 2 and events[2].parent == events[1] and events[4].parent == nil, "attached to the hit")
    assert(events[5].index == 5, "the index in the event list")
    local bundles = raidmap.bundles({ { x = 0, y = 0 }, { x = 10, y = 5 }, { x = 100, y = 0 }, { x = 20, y = 0 } }, 28)
    assert(#bundles == 2 and #bundles[1].members == 3 and #bundles[2].members == 1, "bundles by distance")
    local fan = raidmap.fan(100, 100, 4, 40)
    assert(math.abs(fan[1][1] - 100) < 1e-9 and math.abs(fan[1][2] - 60) < 1e-9, "the first one on top")
    assert(math.abs(fan[2][1] - 140) < 1e-9 and math.abs(fan[3][2] - 140) < 1e-9, "then round")
    assert(raidmap.worst({ { kind = "kill" }, { kind = "taken" }, { kind = "medical" } }).kind == "taken", "a hit is worse than a kill")
    assert(raidmap.worst({ { event = { kind = "death" } }, { event = { kind = "taken" } } }).kind == "death", "death is the worst")
    assert(raidmap.worst({ { kind = "kill" }, { kind = "kill", boss = "Monstera" }, { kind = "kill" } }).boss == "Monstera", "a boss stands out in a bundle")
    -- a straight walk at 1 s becomes one segment per 10 s
    local straight = { points = {} }
    for k = 0, 30 do straight.points[#straight.points + 1] = { t = k, x = -875.2 + k * 1.5, y = -565.7 } end
    local pieces = raidmap.segments(straight, volume)
    assert(#pieces == 3, "straight: 3 segments of 10 s, got " .. #pieces)
    assert(pieces[#pieces].to == 30, "up to the last point")
    print("raidmap-test ok: attached effects, bundles, fan, worst event, simplified route")
end

-- 0.32.0: the Bunker's floors (log of the Bunker raid) and pauses
do
    local function box(z, ez, size, tex, priority)
        return { at = { 76.3, -5.2, z }, boundsAt = { 76.3, -5.2, z }, extent = { size or 158, size or 158, ez },
            size = 32000, priority = priority or 0, texture = tex }
    end
    local ground = { at = { 76.3, -9.7, 10 }, boundsAt = { 93.5, -37.0, -34.1 }, extent = { 238, 221.5, 59.1 }, size = 32000, priority = 1, texture = "G" }
    local f590, f6E2, f37F, fB1A, f501a, f501b = box(6, 3, nil, "590E"), box(0, 5, nil, "6E2A"), box(-10, 5, nil, "37F3"),
        box(-17.4, 2.5, nil, "B1AA"), box(-27.9, 8.3, nil, "5015"), box(-38.6, 2.2, nil, "5015")
    local volumes = { ground, f6E2, f37F, fB1A, f501a, f590, f501b }
    assert(raidmap.floorFor(volumes, 157.5, 30.3, -16.0) == fB1A, "start in B1AA")
    assert(raidmap.floorFor(volumes, 104.2, 58.8, -3.4) == f6E2, "ground floor")
    assert(raidmap.floorFor(volumes, 6.7, 57.4, 3.5, f6E2) == f6E2, "overlap keeps the floor before")
    assert(raidmap.floorFor(volumes, 6.7, 57.4, 5.4, f6E2) == f590, "above the box: the next floor")
    assert(raidmap.floorFor(volumes, 81.6, -118.5, -41.3) == f501b, "2 m below the lowest still the lowest")
    assert(raidmap.floorFor(volumes, 300, -37, 0) == ground, "outside the floors: the ground")
    local names = raidmap.floorNames(volumes)
    assert(names[ground].surface and names[f590].number == 1 and names[f6E2].number == 2, "named from the top")
    assert(names[f501a].number == 5 and names[f501b].number == 5, "one texture, one level")
    assert(raidmap.floorNames({ volume }) == nil, "one map: no names")

    local track, g = {}, 38280
    for k = 0, 200 do
        local t = k * 5
        -- the clock stands still from 300 to 600 (pause menu)
        if t < 300 or t > 600 then g = 38280 + (t // 10) * 60 end
        track[#track + 1] = { t = t, x = 104, y = 58, z = (t < 500) and -3 or -10, g = g }
    end
    local pauses = raidmap.pauses(track)
    assert(#pauses == 1, "one pause, got " .. #pauses)
    assert(pauses[1].from > 290 and pauses[1].from < 320 and pauses[1].to >= 595 and pauses[1].to <= 600, "pause from " .. pauses[1].from .. " to " .. pauses[1].to)
    assert(raidmap.skipPause(pauses, 309, 312) == pauses[1].to, "playing into a pause jumps over it")
    assert(raidmap.skipPause(pauses, 100, 101) == 101, "elsewhere nothing")
    local bunker = raidmap.model({ startedAt = 0, startClock = 0, track = track, world = { volumes = volumes }, events = {} })
    assert(#bunker.floors == 2 and bunker.floors[1].volume == f6E2 and bunker.floors[2].volume == f37F, "floor changes")
    assert(raidmap.volumeAt(bunker, 0) == f6E2 and raidmap.volumeAt(bunker, 900) == f37F, "floor by time")
    local pause
    for _, event in ipairs(bunker.events) do if event.kind == "pause" then pause = event end end
    assert(pause and pause.length > 250, "the pause in the event list")
    for _, event in ipairs(raidmap.mapEvents(bunker.events)) do assert(event.kind ~= "pause", "no pause icon on the map") end
    assert(raidmap.model(record).floors == nil, "old raid files: no floors")
    print("raidmap-test ok: Bunker floors, pauses")
end

-- 0.33.0: keys and safes (Bunker raid) on the map, at the player's place
do
    local keyRecord = { startedAt = 0, startClock = 0, world = { volumes = { volume } },
        track = { { t = 0, x = -875, y = -565, z = 0, g = 1 }, { t = 20, x = -865, y = -565, z = 0, g = 2 } },
        events = {
            { kind = "item-use", clock = 10, ability = "UseItem", item = "ID_Bunker_Large_Safe_key" },
            { kind = "item-use", clock = 12, ability = "UseItem", item = "ID_Bunker_Elevator_Room_Key" },
            { kind = "item-use", clock = 14, ability = "UseItem", item = "ID_Chips" },
        } }
    local keys = {}
    for _, event in ipairs(raidmap.model(keyRecord).events) do if event.kind == "key" then keys[#keys + 1] = event end end
    assert(#keys == 2, "two keys, no chips: " .. #keys)
    assert(keys[1].safe == true and keys[2].safe == false, "a safe and a door")
    assert(math.abs(keys[1].x - -870) < 0.01, "on the track at 10 s: " .. keys[1].x)
    print("raidmap-test ok: keys and safes")
end

-- 0.34.0: weather icons beside the clock
do
    assert(raidmap.weatherIcon({ preset = "Rain_Thunderstorm" }) == "/Game/ThirdParty/UltraDynamicSky/Textures/Icons/Weather/Thunderstorms", "preset to icon")
    assert(raidmap.weatherIcon({ icon = "/Game/ThirdParty/UltraDynamicSky/Textures/Icons/Weather/Rain.Rain" }) == "/Game/ThirdParty/UltraDynamicSky/Textures/Icons/Weather/Rain", "the settings' own icon")
    assert(raidmap.weatherIcon({ replicated = "/Game/ThirdParty/UltraDynamicSky/Blueprints/Weather_Effects/Weather_Presets/Partly_Cloudy.Partly_Cloudy" }):find("PartlyCloudy$"), "replicated path")
    assert(raidmap.weatherIcon({ preset = "Unknown_Thing" }) == nil and raidmap.weatherIcon(nil) == nil, "unknown: no icon")
    assert(raidmap.weatherName({ name = "Light Rain", preset = "Rain_Light" }) == "Light Rain", "friendly name first")
    assert(raidmap.weatherName({ preset = "Rain_Light" }) == "Rain Light", "else the preset")
    local list = raidmap.weatherList({ world = { weatherNow = { preset = "Cloudy" } },
        weatherChanges = { { t = 100, weather = {}, now = { preset = "Rain" } }, { t = 50, weather = {} } } })
    assert(#list == 2 and raidmap.weatherAt(list, 10).preset == "Cloudy" and raidmap.weatherAt(list, 150).preset == "Rain", "weather by time")
    assert(raidmap.weatherList({ world = {} }) == nil, "old raid files: no weather icon")
    print("raidmap-test ok: weather icons")
end

-- 0.35.0: Follow keeps the player in the middle, at the edges the map stops
do
    local cu, cv = raidmap.followCentre(0.5, 0.5, 0.2, 0.75)
    assert(math.abs(cu - 0.5) < 1e-9 and math.abs(cv - 0.5) < 1e-9, "in the middle")
    cu, cv = raidmap.followCentre(0.02, 0.99, 0.2, 0.75)
    assert(math.abs(cu - 0.1) < 1e-9 and math.abs(cv - 0.925) < 1e-9, "at the edge: " .. cu .. " " .. cv)
    cu, cv = raidmap.followCentre(0.02, 0.99, 1.3, 0.77)
    assert(cu == 0.5 and cv == 0.5, "zoomed right out: the whole map, the player moves")
    print("raidmap-test ok: follow")
end
do -- 0.37.8: a pause is drawn no wider than the 10x button (64 of 1100)
    local paused = { duration = 2400, pauses = { { from = 300, to = 345 }, { from = 1000, to = 1720 }, { from = 1800, to = 2100 } } }
    for _, pause in ipairs(paused.pauses) do
        local width = (raidmap.place(paused, pause.to) - raidmap.place(paused, pause.from)) * 1100
        assert(width <= 64.01, "a pause wider than the 10x button: " .. width)
        if pause.to - pause.from > 100 then assert(width > 63.9, "a long pause uses the whole width: " .. width) end
    end
    assert(raidmap.place(paused, 0) == 0 and raidmap.place(paused, 2400) == 1, "the ends of the axis")
    local short = { duration = 2400, pauses = { { from = 300, to = 345 } } }
    assert(math.abs(raidmap.place(short, 1200) - 0.5) < 1e-9, "a short pause keeps its real width")
    for t = 0, 2400, 7 do assert(math.abs(raidmap.timeAt(paused, (raidmap.place(paused, t))) - t) < 0.001, "there and back: " .. t) end
    -- the event the replay is at
    local events = { { t = 3 }, { t = 10 }, { t = 10 }, { t = 50 } }
    assert(not raidmap.currentEvent(events, 1) and raidmap.currentEvent(events, 5) == 1 and raidmap.currentEvent(events, 49) == 3
        and raidmap.currentEvent(events, 99) == 4, "current event")
    -- a long hack has a start and an end, only the start on the map
    local hack = raidmap.model({ startClock = 0, track = { { t = 0, x = 0, y = 0, z = 0 }, { t = 900, x = 9, y = 0, z = 0 } },
        events = { { kind = "terminal", clock = 100, until_ = 400, hacked = true, at = { 5, 5, 5 } } } })
    local list = {}
    for _, event in ipairs(hack.events) do list[#list + 1] = event.kind .. " " .. event.t end
    assert(table.concat(list, ",") == "start 0,terminal 100,terminal-end 400,extract 900", table.concat(list, ","))
    assert(#raidmap.mapEvents(hack.events) == 3, "the end of a hack needs no second icon")
end
print("raidmap-test ok: time axis with short pauses, current event, hacks with start and end")
