-- Hits of a guest (0.50.18), hits.lua: impacts, the health of the enemies and
-- the data of a death become hits. lua5.4 tools/hits-test.lua, from the repository root
local S = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local function try(f) local ok, v = pcall(f); if ok then return v end end
local function valid(o) return type(o) == "table" and not o.gone end
local function field(o, k) return try(function() return o[k] end) end
local function box(v) return { get = function() return v end } end
local function text(v) return { ToString = function() return v end } end
local ms, hook, logs, events = 0, nil, {}, {}
function RegisterHook(_, f) hook = f end
local function actor(name, x) return { name = name, class = name:gsub("_%d+$", ""), K2_GetActorLocation = function() return { X = x or 0, Y = 0, Z = 0 } end } end
local me, mate = actor("BP_IRR_PlayerCharacter_C_1"), actor("BP_IRR_PlayerCharacter_C_2")
local function gun(name, holder) return { CharacterRef = holder, GetOwner = function() return actor(name) end } end
local mine, theirs, bots = gun("BP_AK-74M_C_7", me), gun("BP_QBZ-97_C_8", mate), gun("BP_AKS-74U_C_9", actor("BP_IRR_AI_BaseCharacter_X_C_5"))
local function fresh()
    ms, events = 0, {}
    return dofile(S .. "hits.lua")({ log = function(l) logs[#logs + 1] = l end, try = try, valid = valid, field = field,
        shortName = function(o) return o and o.name end, className = function(o) return o and o.class end,
        round = function(v, d) local f = 10 ^ (d or 0); return v and math.floor(v * f + 0.5) / f end,
        recording = function() return true end, isLocal = function(o) return o == me end, isMate = function(o) return o == mate end,
        now = function() return ms end, pawn = function() return me end,
        addHit = function(entry, damage) damage.target = entry.name; events[#events + 1] = damage end })
end
local function strike(weapon, target, bone, viaComponent)
    local result = { BoneName = text(bone), ImpactPoint = { X = 1500, Y = 0, Z = 0 }, HitObjectHandle = { ReferenceObject = box(not viaComponent and target or nil) },
        Component = box({ GetOwner = function() return target end }) }
    hook(box(weapon), box({}), box(result), box(false))
end
local function bot(n) return { name = "BP_IRR_AI_BaseCharacter_X_C_" .. n, class = "BP_IRR_AI_BaseCharacter_X_C", actor = actor("BP_IRR_AI_BaseCharacter_X_C_" .. n) }, { CurrentData = { BaseValue = 100 } } end
local guestController, hostController = { HasAuthority = function() return false end }, { HasAuthority = function() return true end }
local function poll(hits, entry, health, times, hit) for _ = 1, times or 1 do ms = ms + 100; hits.frame(); entry.dying = hits.watch(entry, health, hit) end end

-- a guest: a hit whose health falls 200 ms later
local hits, raid = fresh(), { startClock = 0 }
hits.sample(raid, guestController)
hits.shot("BP_AK-74M_C_7", "ID_545x39_PS")
local a, health = bot(20)
poll(hits, a, health, 8)
strike(mine, a.actor, "spine_04")
poll(hits, a, health, 2)
assert(#events == 0, "waits for the health")
health.CurrentData.BaseValue = 55; poll(hits, a, health)
local hit = events[1]
assert(#events == 1 and hit.damage == 45 and hit.bodyPart == "Thorax" and hit.weapon == "ID_AK-74M" and hit.ammo == "ID_545x39_PS"
    and hit.distance == 15 and hit.instigatorIsLocal and hit.causer == "BP_AK-74M_C_7", "a hit with everything")
-- two bullets between two looks share the fall; the same bullet through two zones is one hit
strike(mine, a.actor, "pelvis"); hits.frame(); strike(mine, a.actor, "thigh_l"); strike(mine, a.actor, "calf_l")
health.CurrentData.BaseValue = 25; poll(hits, a, health)
assert(#events == 3 and events[2].damage == 15 and events[3].bodyPart == "LeftLeg", "two bullets: " .. #events)
-- the kill: health 0 first, then the death with its data; the last hit is exactly the one of the game
strike(mine, a.actor, "spine_05", true); health.CurrentData.BaseValue = 0; poll(hits, a, health)
assert(#events == 3 and a.dying, "a dying enemy: ask for the death, no hit yet")
hits.death(a, { time = 9.5, damage = 196, bodyPart = "Head", instigatorIsLocal = true, weapon = "ID_AK-74M" })
assert(#events == 4 and events[4].damage == 196 and events[4].bodyPart == "Head" and events[4].time == 9.5, "the kill counts once: " .. #events)
strike(mine, a.actor, "Head"); poll(hits, a, health, 20)
assert(#events == 4, "the dead take no hits")
-- a kill whose impact never came (a grenade) is one hit; one that arrives first with another before it: two
local b, bHealth = bot(21); poll(hits, b, bHealth, 4)
hits.death(b, { time = 10, damage = 300, bodyPart = "Thorax", instigatorIsLocal = true, weapon = "ID_M67" })
assert(#events == 5, "a kill by grenade")
local c, cHealth = bot(22); poll(hits, c, cHealth, 4)
strike(mine, c.actor, "hand_l"); hits.frame(); strike(mine, c.actor, "Head")
hits.death(c, { time = 11, damage = 80, bodyPart = "Head", instigatorIsLocal = true, weapon = "ID_AK-74M" })
assert(#events == 7 and events[6].bodyPart == "LeftArm" and events[6].damage == 20 and events[7].bodyPart == "Head", "a hit and the kill at once")
-- the mate: no hits of ours, but half of a shared fall; a kill of theirs leaves our hit
local d, dHealth = bot(23); poll(hits, d, dHealth, 4)
strike(theirs, d.actor, "Head"); strike(bots, d.actor, "Head"); strike(mine, d.actor, "foot_r")
dHealth.CurrentData.BaseValue = 40; poll(hits, d, dHealth)
assert(#events == 8 and events[8].damage == 30 and events[8].bodyPart == "RightFoot", "shared with the mate")
strike(mine, d.actor, "pelvis"); hits.death(d, { damage = 90, instigatorIsLocal = false })
assert(#events == 9 and events[9].bodyPart == "Stomach", "hit by us, killed by the mate")
-- the health fell before the impact was told; and a hit that took nothing
local e, eHealth = bot(24); poll(hits, e, eHealth, 5)
eHealth.CurrentData.BaseValue = 70; poll(hits, e, eHealth, 4)
strike(mine, e.actor, "clavicle_l"); poll(hits, e, eHealth, 7)
assert(#events == 10 and events[10].damage == 30, "fall first: " .. tostring(events[10] and events[10].damage))
strike(mine, e.actor, "calf_r"); poll(hits, e, eHealth, 7)
assert(#events == 11 and events[11].damage == 0, "a hit without damage")
-- a helmet belongs to its wearer, a wall to nobody
local helmet = { name = "BP_Helmet_C_1", class = "BP_Helmet_C", GetOwner = function() return e.actor end }
strike(mine, helmet, "None"); strike(mine, { name = "Wall", class = "StaticMeshActor" }, "None"); poll(hits, e, eHealth, 7)
assert(#events == 12, "the wearer of a helmet")
assert(raid.hitsWorkedOut == 12 and raid.guest, "marked in the raid")

-- alone: the hits of the game count (added by main.lua), and those it has overwritten
hits, raid = fresh(), { startClock = 0 }
hits.sample(raid, hostController)
local f, fHealth = bot(30); poll(hits, f, fHealth, 4)
local function look(entry, health, hit) -- one poll as in main.lua
    ms = ms + 100; hits.frame()
    if hit then hits.taken(entry, health, hit); hit.game = true; events[#events + 1] = hit end
    hits.watch(entry, health, hit)
end
local function real(bone, damage, foreign) return { instigatorIsLocal = not foreign, bone = bone, damage = damage } end
strike(mine, f.actor, "hand_l"); fHealth.CurrentData.BaseValue = 90; look(f, fHealth, real("hand_l", 10))
assert(#events == 1 and events[1].game, "one bullet: only the hit of the game")
strike(mine, f.actor, "spine_02"); hits.frame(); strike(mine, f.actor, "clavicle_r")
fHealth.CurrentData.BaseValue = 20; look(f, fHealth, real("clavicle_r", 60))
assert(#events == 3 and events[2].bodyPart == "Stomach" and events[2].damage == 10 and events[2].workedOut and events[3].game, "the overwritten one comes first")
strike(mine, f.actor, "calf_l"); look(f, fHealth); look(f, fHealth); look(f, fHealth)
fHealth.CurrentData.BaseValue = 10; look(f, fHealth, real("Head", 10))
assert(#events == 4, "an impact the game made no hit of does not count: " .. #events)
strike(mine, f.actor, "pelvis"); hits.frame(); strike(mine, f.actor, "Head")
fHealth.CurrentData.BaseValue = 0; look(f, fHealth, real("Head", 140)); hits.death(f, real("Head", 140))
assert(#events == 6 and events[5].bodyPart == "Stomach" and events[5].damage == 0 and events[6].game, "two at once, the second kills")
strike(mine, f.actor, "Head"); assert(raid.hitsWorkedOut == 2 and not raid.guest, "two worked out: " .. raid.hitsWorkedOut)
-- a single hit, then two at once in the next look: the fall counts from the first one on
local i, iHealth = bot(33); poll(hits, i, iHealth, 5)
strike(mine, i.actor, "thigh_l"); iHealth.CurrentData.BaseValue = 75; look(i, iHealth, real("thigh_l", 25))
strike(mine, i.actor, "spine_02"); hits.frame(); strike(mine, i.actor, "clavicle_r")
iHealth.CurrentData.BaseValue = 1; look(i, iHealth, real("clavicle_r", 66))
assert(#events == 9 and events[8].damage == 8, "the damage of the overwritten one: " .. tostring(events[8].damage))
events[9], events[8], events[7], raid.hitsWorkedOut = nil, nil, nil, 2
-- as the host: a hit of the mate has overwritten the own one
local h, hHealth = bot(32); poll(hits, h, hHealth, 4)
strike(mine, h.actor, "thigh_r"); strike(theirs, h.actor, "Head"); hHealth.CurrentData.BaseValue = 40; look(h, hHealth, real("Head", 50, true))
assert(raid.hitsWorkedOut == 3 and events[7].bodyPart == "RightLeg", "overwritten by the mate")
logs = {}; hits.report(raid)
assert(logs[1]:find("alone or host): 3 | impacts: mate 1, mate on characters 1, own 11", 1, true), logs[1])
-- a guest the game does tell a hit: from there on its own word counts
hits, raid = fresh(), { startClock = 0 }
hits.sample(raid, guestController)
local g, gHealth = bot(31); poll(hits, g, gHealth, 4)
poll(hits, g, gHealth, 1, { instigatorIsLocal = true, bodyPart = "Head", damage = 50 })
strike(mine, g.actor, "Head"); poll(hits, g, gHealth, 8)
assert(#events == 0, "no hit twice")

-- raids of a guest without hits stay out of the accuracy
local report, history = dofile(S .. "report.lua"), dofile(S .. "history.lua")
local function raidOf(id, coop, withHit)
    local death = { instigatorIsLocal = true, weapon = "ID_AK", causer = "BP_AK_C_1", ammo = "ID_A", bodyPart = "Head", damage = 100, time = 5, distance = 10 }
    local events = { { kind = "death", clock = id + 5, target = "X", targetClass = "BP_IRR_AI_BaseCharacter_X_C", damage = death } }
    if withHit then table.insert(events, 1, { kind = "hit", clock = id + 5, target = "X", damage = death }) end
    local record = { startedAt = id, startClock = id, events = events, shots = { BP_AK_C_1 = 4 }, shotCount = 4, ammo = { ID_A = 4 }, coop = coop }
    return history.summarize(record, report.build(record))
end
local known, unknown = raidOf(100, nil, true), raidOf(200, { authority = false }, false)
assert(known.accuracy == 25 and not known.hitsUnknown and unknown.accuracy == nil and unknown.hitsUnknown, "unknown hits")
local total = history.overall({ known, unknown })
assert(total.accuracy == 25 and total.kills == 2 and total.ratedKills == 1, "the overall accuracy")
local weapons, ammo = history.weapons({ known, unknown })
assert(weapons[1].accuracy == 25 and weapons[1].shots == 8 and weapons[1].kills == 2 and ammo[1].lethality == 1, "weapons and ammunition")
print("hits-test ok")
