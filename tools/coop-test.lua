-- Co-op (0.50.12): the other players of a raid, coop.lua and their place on the raid map
-- Run from IRR-Raid-History/: lua5.4 tools/coop-test.lua
local SCRIPTS = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local function try(f) local ok, v = pcall(f) if ok then return v end end
local function valid(o) return type(o) == "table" and not o.gone end
local function field(o, k) return try(function() return o[k] end) end
local addresses, count = {}, 0
local function address(o)
    if not valid(o) then return nil end
    if not addresses[o] then count = count + 1; addresses[o] = count end
    return addresses[o]
end
local logs, searches = {}, 0
local pawns = {}
function FindAllOf(class) assert(class == "BP_IRR_PlayerCharacter_C"); searches = searches + 1; return pawns end
local coop = dofile(SCRIPTS .. "coop.lua")({ log = function(l) logs[#logs + 1] = l end, try = try, valid = valid, field = field,
    address = address, shortName = function(o) return o and o.name end,
    round = function(v, d) local f = 10 ^ (d or 0); return v and math.floor(v * f + 0.5) / f end })

local function pawn(name, id, x, extra)
    local p = { name = name, x = x, PlayerState = id and { PlayerId = id, bIsHost = extra and extra.host,
        PlayerNamePrivate = { ToString = function() return "Buddy" .. id end } } or nil }
    p.GetFullName = function(self) return "BP_IRR_PlayerCharacter_C /Game/M.M:PersistentLevel." .. self.name end
    p.K2_GetActorLocation = function(self) return { X = self.x * 100, Y = 0, Z = 0 } end
    return p
end
local me = pawn("Me_1", 1, 0)
local controller = { name = "PC_1", Pawn = me, PlayerState = me.PlayerState, HasAuthority = function() return false end }

-- alone: nothing in the raid, one search in 5 s
pawns = { me, pawn("Default__X", 9, 0) }
pawns[2].GetFullName = function() return "BP_IRR_PlayerCharacter_C /Game/X.Default__X" end
local solo = { startClock = 0 }
for t = 1, 60 do coop.sample(solo, controller, t) end
assert(not solo.coop and not solo.mates and not coop.active(), "alone nothing may be recorded")
assert(searches <= 9, "searches alone: " .. searches)

-- a guest with the host as mate
local raid = { startClock = 0 }
local mate = pawn("Mate_1", 2, 100, { host = true })
mate.Controller = { name = "PC_2" }
pawns = { me, mate }
for t = 1, 100 do mate.x = 100 + t; coop.sample(raid, controller, t) end
assert(raid.coop and not raid.coop.host and raid.coop.authority == false and raid.coop.players == 2, "role")
assert(#raid.mates == 1 and raid.mates[1].name == "Buddy2" and raid.mates[1].host and #raid.mates[1].actors == 2, "mate")
assert(raid.mateTrack[1].t >= 20 and raid.mateTrack[#raid.mateTrack].x == 200 and raid.mateTrack[1].m == 1, "track")
local points = #raid.mateTrack
for t = 101, 130 do coop.sample(raid, controller, t) end -- standing: a point every 15 s
assert(#raid.mateTrack == points + 2, "standing still: " .. #raid.mateTrack - points)

coop.shot(mate); coop.shot(me)
assert(raid.mates[1].shots == 1, "shots of the mate")

-- the own body is no mate; a mate's body only until the new pawn is there
controller.Pawn, me.PlayerState = nil, nil
local again = pawn("Mate_2", 2, 500)
mate.PlayerState = nil
pawns = { me, mate, again }
coop.sample(raid, controller, 200)
assert(#raid.mates == 1 and raid.mateTrack[#raid.mateTrack].x == 500, "respawned mate")
pawns = { me, again, mate }; again.x = 510
coop.sample(raid, controller, 201)
assert(raid.mateTrack[#raid.mateTrack].x == 510, "the order of the pawns must not matter")
local text = table.concat(logs, "\n")
assert(text:find("the guest", 1, true) and not text:find("Buddy", 1, true), "log without names")

-- the raid map
local raidmap = dofile(SCRIPTS .. "raidmap.lua")({ log = print, try = try, valid = valid })
raidmap.realEffect = dofile(SCRIPTS .. "report.lua").realEffect
local model = raidmap.model({ startedAt = 0, events = {}, track = { { t = 0, x = 0, y = 0, z = 0 }, { t = 50, x = 5, y = 0, z = 0 } },
    mates = raid.mates, mateTrack = raid.mateTrack })
assert(#model.mates == 1 and model.mates[1].name == "Buddy2" and model.duration == 201, "the raid lasts as long as the mate's way")
local x, _, _, dx, _, gone = raidmap.mateAt(model.mates[1], 50.5)
assert(math.abs(x - 150.5) < 0.01 and dx == 1 and not gone, "place of the mate")
x, _, _, dx, _, gone = raidmap.mateAt(model.mates[1], 230)
assert(x == 510 and gone, "gone")
assert(#raidmap.model({ startedAt = 0, events = {} }).mates == 0, "old raids have no mates")
-- 0.50.15: kills, deaths and revives of the others on the map; the own kills keep their numbers
do
    local function death(clock, target, by, mine, at) return { kind = "death", clock = clock, target = target, targetIsLocal = target == "Me",
        damage = { instigator = by, instigatorIsLocal = mine, at = at, from = { 1, 1, 0 }, weapon = "ID_AK-74M", distance = 12 } } end
    local m = raidmap.model({ startedAt = 0, coop = { me = { "Me", "PC_Me" } },
        track = { { t = 0, x = 0, y = 0, z = 0 }, { t = 100, x = 5, y = 0, z = 0 } },
        mates = { { name = "Buddy", actors = { "Mate", "PC_Mate" } } }, mateTrack = { { m = 1, t = 20, x = 50, y = 0, z = 0 }, { m = 1, t = 90, x = 50, y = 0, z = 0 } },
        events = { death(10, "Bot1", "Me", true, { 9, 9, 0 }), death(20, "Bot2", "PC_Mate", false, { 60, 0, 0 }), death(25, "Bot9", "Bot8", false, { 1, 2, 3 }),
            death(30, "Mate", "Bot3", false, { 50, 0, 0 }), { kind = "revived", clock = 40, target = "Mate", revivedBy = "PC_Me" },
            death(50, "Me", "Bot3", false, { 4, 0, 0 }), { kind = "revived", clock = 60, target = "Me", targetIsLocal = true, revivedBy = "Mate" },
            death(70, "Bot4", "Me", true, { 9, 9, 0 }) } })
    local text = {}
    for _, e in ipairs(m.events) do text[#text + 1] = e.kind .. (e.number or "") .. (e.who and ":" .. e.who or "") .. (e.by and "<" .. tostring(e.by) or "") end
    text = table.concat(text, " ")
    assert(text == "start kill1 mate-kill1:Buddy mate-death:Buddy mate-revived:Buddy<true death revived<Buddy kill2 extract", text)
    assert(m.events[5].x == 50, "a revive is where the player lay")
end
assert(raid.coop.me and raid.coop.me[1] == "Me_1", "own names")

-- colours: the game's own when they can be told apart, else ours
local function pair(n, r, g, b) return { get = function() return n end }, { get = function() return { R = r, G = g, B = b, A = 1 } end } end
function StaticFindObject() return { PlayerColors = { ForEach = function(_, f)
    f(pair(0, 0.65, 0.65, 0.45)); f(pair(1, 0.1, 0.4, 0.9)); f(pair(2, 0.01, 0.01, 0.01)) end } } end
local look = { COLORS = { accent = { R = 0.65, G = 0.65, B = 0.45 }, danger = { R = 0.87, G = 0.3, B = 0.3 } }, rgb = function(hex) return { R = 0, G = 0.5, B = 0, hex = hex } end }
local colors = raidmap.mateColors({ { index = 1 }, { index = 0 }, { index = 2 }, {} }, look)
assert(colors[1].B == 0.9 and colors[2].hex == "C6A5D8" and colors[3].hex == "E2AA78" and colors[4].hex == "8CC8C0", "colours of the players")
local entry = dofile(SCRIPTS .. "history.lua").summarize({ startedAt = 1, mates = raid.mates }, { kills = {} })
assert(entry.mates[1].name == "Buddy2" and not entry.mates[1].actors, "the players in the history")
print("coop-test ok")
