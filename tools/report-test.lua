-- Checks report.lua against a recorded raid. Run from the repository root:
--   lua5.4 tools/report-test.lua
local decode = dofile("tools/json.lua")
local report = dofile("Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/report.lua")
local file = assert(io.open("tools/fixtures/raid-solo-grenade-death.json"))
local raid = decode(file:read("a")); file:close()
raid.shotCount = 20

local model = report.build(raid)
do -- 0.35.2: effects count only when the mod saw them act
    local probe = { startedAt = 0, events = { { kind = "effect", effect = "Wounded", clock = 1 },
        { kind = "effect", effect = "Fractured", clock = 1 }, { kind = "effect", effect = "Wounded", clock = 2, confirmed = true } } }
    local m = report.build(probe)
    assert(m.bleedings == 1 and m.fractures == 0, "only confirmed effects count: " .. m.bleedings .. "/" .. m.fractures)
end
assert(report.isMedical({ kind = "item-use", ability = "UseItem", item = "ID_MFAK" }), "MFAK is a medical item (0.46.0)")
do -- 0.35.5: hits and kills per ammunition (lethality)
    local probe = { startedAt = 0, events = {
        { kind = "hit", clock = 1, target = "A", damage = { instigatorIsLocal = true, ammo = "ID_556", weapon = "ID_AK-102", bodyPart = "Thorax", time = 1 } },
        { kind = "hit", clock = 2, target = "A", damage = { instigatorIsLocal = true, ammo = "ID_556", weapon = "ID_AK-102", bodyPart = "Head", time = 2 } },
        { kind = "death", clock = 2, target = "A", damage = { instigatorIsLocal = true, ammo = "ID_556", weapon = "ID_AK-102", bodyPart = "Head", time = 2 } } } }
    local m = report.build(probe)
    assert(m.ammoHits.ID_556 == 2 and m.ammoKills.ID_556 == 1, "hits and kills per ammunition")
    -- 0.35.7: and per weapon, summed over raids by history.weapons
    assert(m.ammoWeaponHits["ID_556|ID_AK-102"] == 2 and m.ammoWeaponKills["ID_556|ID_AK-102"] == 1, "per ammunition and weapon")
    local history = dofile("Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/history.lua")
    local _, ammoList = history.weapons({
        { ammo = { ID_556 = 10 }, ammoHits = { ID_556 = 2 }, ammoKills = { ID_556 = 1 },
          ammoWeaponHits = { ["ID_556|ID_AK-102"] = 2 }, ammoWeaponKills = { ["ID_556|ID_AK-102"] = 1 } },
        { ammo = { ID_556 = 5 }, ammoHits = { ID_556 = 3 }, ammoKills = { ID_556 = 0 },
          ammoWeaponHits = { ["ID_556|ID_M4A1"] = 3 } } })
    local entry = ammoList[1]
    assert(entry.hits == 5 and entry.kills == 1 and #entry.byWeapon == 2 and entry.byWeapon[1].weapon == "M4A1"
        and entry.byWeapon[1].kills == 0 and entry.byWeapon[2].kills == 1, "lethality by weapon over raids")
    -- 0.45.0: by distance; 50 m is medium, 150 m far, as in the kill distances
    local events = {}
    for n, d in ipairs({ 49.9, 50, 149.9, 150 }) do
        events[n] = { kind = "hit", clock = n, target = "T" .. n, damage = { instigatorIsLocal = true, ammo = "ID_556", weapon = "ID_AK-102", bodyPart = "Thorax", distance = d, time = n } }
    end
    events[5] = { kind = "death", clock = 5, target = "T4", damage = { instigatorIsLocal = true, ammo = "ID_556", weapon = "ID_AK-102", bodyPart = "Thorax", distance = 150, time = 4 } }
    events[6] = { kind = "hit", clock = 6, target = "T5", damage = { instigatorIsLocal = true, ammo = "ID_RGO", weapon = "ID_RGO", bodyPart = "Thorax", distance = 5, time = 6 } }
    m = report.build({ startedAt = 0, events = events })
    local _, list = history.weapons({ m })
    assert(#list == 1 and list[1].ammo == "556" and list[1].shots == nil and list[1].hits == 4, "hits without shots are shown, grenades are not")
    local b = list[1].bands
    assert(b.close.hits == 1 and b.medium.hits == 2 and b.far.hits == 1 and b.far.kills == 1 and b.medium.kills == 0, "hits and kills by distance")
end
assert(#model.kills == 2, "two kills expected")
assert(model.kills[1].faction == "UICS" and #model.kills[1].hits == 3, "kill 1: UICS, three hits")
assert(model.kills[1].killshot.bodyPart == "Thorax", "kill 1 thorax")
assert(model.kills[2].killshot.bone == "hand_l", "kill 2 hand")
assert(model.kills[1].weapon == "AK-74M" and model.kills[1].ammo == "545x39 PS")
assert(model.death and model.death.weapon == "RGO Grenade" and model.death.killshot.bodyPart == "Thorax")
assert(model.death.faction == "UICS" and not model.death.selfInflicted)
assert(model.hits == 6 and model.headshots == 0)
assert(model.hitsTaken.Thorax == 1 and model.hitsTaken.Stomach == 1 and model.hitsTaken.LeftFoot == 1)
assert(model.accuracy == 30 and math.floor(model.longestKill) == 32)
assert(model.killZones.head == 0 and model.killZones.body == 1 and model.killZones.limbs == 1, "kill zones of the short raid")
assert(model.factionList[1][1] == "UICS" and model.factionList[1][2] == 2)

assert(math.floor(model.damageDealt + 0.5) == 232 and math.floor(model.damageTaken + 0.5) == 81)

-- Long raid: 34 kills against IGC
file = assert(io.open("tools/fixtures/raid-solo-34-kills.json"))
local long = report.build(decode(file:read("a"))); file:close()
assert(#long.kills == 34 and long.hits == 57 and long.shots == 120 and long.accuracy == 48)
assert(long.killZones.head == 20 and long.killZones.body == 11 and long.killZones.limbs == 3)
assert(#long.factionList == 1 and long.factionList[1][1] == "IGC" and long.factionList[1][2] == 34)
assert(math.floor(long.longestKill + 0.5) == 177)
assert(math.floor(long.damageDealt + 0.5) == 7534 and math.floor(long.damageTaken + 0.5) == 20)

-- Weapon stats: the MCX first, then the grenade
local mcx, grenade = long.weapons[1], long.weapons[2]
assert(mcx.weapon == "Sig Sauer MCX Virtus" and mcx.shots == 120 and mcx.hits == 56 and mcx.kills == 33)
assert(mcx.headshots == 19 and mcx.accuracy == 47 and math.floor(mcx.longestKill + 0.5) == 177)
assert(grenade.weapon == "RGO Grenade" and grenade.kills == 1 and grenade.shots == 0)
assert(#long.weapons == 2, "only the player's weapons")

-- Combat timing and personal bests
assert(long.firstContact and long.combatTime and long.combatTime > 0)
local records = dofile("Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/records.lua")
local bests, beaten = records.compare(nil, long)
assert(next(beaten) == nil and bests.raids == 1 and bests.mostKills == 34, "first raid sets bests silently")
local _, beatenAgain = records.compare({ raids = 1, longestKill = 100, mostKills = 40, fewestHits = 1.5, bestAccuracy = 50 }, long)
assert(beatenAgain.longestKill and not beatenAgain.mostKills and not beatenAgain.fewestHits and not beatenAgain.bestAccuracy)

do -- 0.47.0: fewest hits per kill, lower is better, from 20 kills on
    local function raid(kills, hits) local k = {}; for n = 1, kills do k[n] = true end; return { kills = k, hits = hits, shots = 0 } end
    local best, new = records.compare({ raids = 3, fewestHits = 1.5 }, raid(20, 24))
    assert(new.fewestHits and math.abs(best.fewestHits - 1.2) < 1e-9, "fewer hits per kill is a record")
    best, new = records.compare({ raids = 3, fewestHits = 1.5 }, raid(19, 19))
    assert(not new.fewestHits and best.fewestHits == 1.5, "too few kills for a record")
end
print("report-test ok: " .. #model.kills .. " kills, " .. model.hits .. " hits, death by " .. model.death.weapon)

-- Causes of death (0.11.5)
local cause = report.deathCause
assert(cause({ damageType = "Default__BP_BlastDamage_C", weapon = "ID_RGO_Grenade" }, false) == "explosion")
assert(cause({ damageType = "Default__BP_BlastDamage_C", weapon = "ID_RGO_Grenade", instigatorIsLocal = true }, false) == "ownExplosion")
assert(cause({ damageType = "Default__BP_BulletDamage_C", weapon = "ID_MP5SD", causer = "BP_MP5SD_C_1" }, false) == "gunshot")
assert(cause({ damageType = "Default__BP_BulletDamage_C", weapon = "ID_MP5SD", instigatorIsLocal = true }, false) == "ownFire")
assert(cause(nil, false) == "fall", "no damage, no bleeding: fall")
assert(cause({ causer = "None" }, false) == "fall")
assert(cause({ causer = "None" }, true) == "bleeding", "no causer after a bleeding: bled out")
print("report-test ok: causes of death")


-- Faction from the class name, else from the game's faction tag (0.15.0)
do
    local cases = { { "BP_IRR_AI_BaseCharacter_IGC_C", nil, "IGC" }, { "BP_IRR_AI_BaseCharacter_C", "Faction.Boss", "Boss" },
        { "BP_IRR_AI_BaseCharacter_C", "Faction.UICS", "UICS" }, { "BP_IRR_AI_BaseCharacter_C", "Faction.Special_Target", "Special Target" },
        { "BP_IRR_AI_BaseCharacter_C", nil, "?" }, { "BP_IRR_PlayerCharacter_C", "Faction.Player", "PMC" } }
    for _, c in ipairs(cases) do
        local got = report.faction(c[1], c[2])
        assert(got == c[3], c[1] .. " " .. tostring(c[2]) .. " -> " .. got)
    end
    print("report-test ok: factions from class and tag")
    -- 0.21.4: sides as factions, the AI's allegiance before the tag, roles
    local more = {
        { "BP_IRR_AI_BaseCharacter_C", "Mission.Faction.BLUEFOR", nil, "UICS" },
        { "BP_IRR_AI_BaseCharacter_VLF_NEW_C", "Mission.Faction.GREYFOR", nil, "VLF" },
        { "BP_IRR_AI_BaseCharacter_C", "Mission.Faction.BLUEFOR", "IGC", "IGC" },
        { "BP_IRR_AI_BaseCharacter_Boss_X_C", "Mission.Faction.OPFOR", nil, "IGC" },
        { "BP_IRR_AI_BaseCharacter_C", nil, "Allegiance.Smugglers", "Smugglers" },
        { "BP_IRR_AI_BaseCharacter_UICS_C", "Mission.Faction.GREYFOR", "IGC", "UICS" },
    }
    for _, c in ipairs(more) do
        local got = report.faction(c[1], c[2], c[3])
        assert(got == c[4], c[1] .. " " .. tostring(c[2]) .. " " .. tostring(c[3]) .. " -> " .. got)
    end
    assert(report.sideName("GREYFOR") == "VLF" and report.sideName("FANG") == "FANG" and report.sideName("UICS") == "UICS", "side names")
    assert(report.role({ role = "Convoy_Escort" }) == "Convoy Escort", "role with underscore")
    assert(report.role({ bot = "AirdropGuard" }) == "Airdrop Guard", "bot type when no role")
    assert(report.role({ role = "Default" }) == nil and report.role(nil) == nil, "no role for plain soldiers")
    -- 0.25.2: bot type and role together (the log showed bot Patrol, role Assault)
    assert(report.role({ bot = "Patrol", role = "Assault" }) == "Patrol · Assault", "bot type and role")
    assert(report.role({ bot = "BossTorgovets" }) == "Boss · Torgovets", "boss without role (0.29.10: Boss · name)")
    local raid = { startClock = 0, events = {
        { kind = "hit", target = "E1", targetClass = "BP_IRR_AI_BaseCharacter_C", targetFaction = "Mission.Faction.BLUEFOR",
          targetAi = { allegiance = "UICS", role = "ConvoyEscort" }, clock = 10,
          damage = { instigatorIsLocal = true, bodyPart = "Head", damage = 100, time = 10, weapon = "ID_SR-25", distance = 80 } },
        { kind = "death", target = "E1", targetClass = "BP_IRR_AI_BaseCharacter_C", targetFaction = "Mission.Faction.BLUEFOR",
          targetAi = { allegiance = "UICS", role = "ConvoyEscort" }, clock = 10,
          damage = { instigatorIsLocal = true, bodyPart = "Head", damage = 100, time = 10, weapon = "ID_SR-25", distance = 80 } },
    } }
    local built = report.build(raid)
    assert(built.kills[1].faction == "UICS" and built.kills[1].role == "Convoy Escort", "convoy escort kill")
    assert(#built.timeline.dealt == 1 and built.timeline.dealt[1] == 10 and #built.timeline.taken == 0, "timeline of hits")
    print("report-test ok: sides, allegiance and roles (convoy, airdrop)")
end

-- Medical items (0.18.2): the medic ability, or a medical name in older files;
-- keys and bombs are no medicine
local history = dofile("Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/history.lua")
local medicRaid = {
    startedAt = 1000, events = {
        { kind = "item-use", ability = "UseMedic", item = "ID_Compression_Bandage", clock = 1010 },
        { kind = "item-use", ability = "UseMedic", item = "ID_Compression_Bandage", clock = 1020 },
        { kind = "item-use", ability = "UseItem", item = "ID_CAT_Tourniquet", clock = 1030 },
        { kind = "item-use", ability = "UseItem", item = "ID_Bomb", clock = 1040 },
        { kind = "item-use", ability = "UseItem", item = "ID_Outskirts_General_Key", clock = 1050 },
        { kind = "heal", amount = 40, clock = 1021 },
    }, healed = 40, shots = {}, ammo = {},
}
local medicModel = report.build(medicRaid)
assert(medicModel.medicalUsed == 3, "medical items: " .. tostring(medicModel.medicalUsed))
assert(medicModel.medical[1].item == "ID_Compression_Bandage" and medicModel.medical[1].count == 2, "most used first")
assert(medicModel.medical[2].item == "ID_CAT_Tourniquet", "tourniquet by name")
assert(not report.isMedical({ kind = "item-use", ability = "UseItem", item = "ID_Bomb" }), "a bomb is no medicine")
assert(report.isMedical({ kind = "item-use", ability = "UseItem", item = "ID_Blood_IV" }), "a blood bag through UseItem is medicine")
assert(not report.isMedical({ kind = "item-use", ability = "UseItem", item = "ID_Quarry_Large_Safe_key" }), "a key is no medicine")
local medicEntry = history.summarize(medicRaid, medicModel)
assert(medicEntry.medicalUsed == 3 and medicEntry.healed == 40, "history entry keeps the medical items")
local _, _, medicalList = history.weapons({ medicEntry, medicEntry })
assert(medicalList[1].item == "Compression Bandage" and medicalList[1].count == 4, "medical totals over raids")
assert(history.overall({ medicEntry, medicEntry }).medicalUsed == 6, "overall medical total")
print("report-test ok: medical items and healing")

-- Armour (0.19.0): pieces that lost durability after a hit on the player
do
    local armored = {
        startedAt = 2000, shots = {}, ammo = {}, healed = 0,
        armor = { start = { Helmet = { slot = "Helmet", item = "ID_MICH_2000", durability = 40, max = 40 } } },
        events = {
            { kind = "hit", targetIsLocal = true, clock = 2010, damage = { damage = 1.2, bodyPart = "Head" },
              armorItem = "ID_MICH_2000", armorLoss = 3.5 },
            { kind = "armor", slot = "Helmet", item = "ID_MICH_2000", loss = 3.5, durability = 36.5, max = 40, clock = 2011 },
            { kind = "hit", targetIsLocal = true, clock = 2020, damage = { damage = 30, bodyPart = "LeftLeg" } },
        },
    }
    local m = report.build(armored)
    assert(m.armor and m.armor.hits == 1 and math.abs(m.armor.loss - 3.5) < 1e-9, "one hit caught by the helmet")
    assert(m.armor.pieces[1].item == "ID_MICH_2000" and m.armor.pieces[1].durability == 36.5, "piece with its durability")
    assert(m.armor.pieces[1].full == 40, "its durability when new")
    armored.inventory = { names = { ID_MICH_2000 = { max = 60 } } }
    assert(report.build(armored).armor.pieces[1].full == 60, "the game knows the piece when new")
    armored.inventory = nil
    local shared = { { armor = { pieces = { { item = "ID_Rig", full = 28, loss = 28 } } } }, { armor = { pieces = { { item = "ID_Rig", full = 125, loss = 5 } } } }, {} }
    history.shareFull(shared)
    assert(shared[1].armor.pieces[1].full == 125, "the durability when new from another raid")
    assert(report.build({ startedAt = 1, events = {}, shots = {}, ammo = {} }).armor == nil, "no armour read: nothing shown")
    local entry = history.summarize(armored, m)
    local _, _, _, armorList = history.weapons({ entry, entry })
    assert(armorList[1].item == "MICH 2000" and armorList[1].hits == 2 and math.abs(armorList[1].loss - 7) < 1e-9, "armour over raids")
    local total = history.overall({ entry, entry })
    assert(total.armor.hits == 2, "overall armour hits")
    print("report-test ok: armour")
end

-- Bosses (0.29.10, backlog no. 3): named from the bot type, never from the Cyrillic class
do
    assert(report.boss({ allegiance = "IGC", bot = "BossTorgovets" }) == "Torgovets", "boss name from the bot type")
    assert(report.boss(nil, "BP_IRR_AI_BaseCharacter_Boss_Торговец_C") == "Boss", "boss class without AI info")
    assert(report.boss(nil, "BP_IRR_AI_BaseCharacter_Boss_Monstera_C") == "Monstera", "a boss class with a readable name")
    assert(report.role(nil, "BP_IRR_AI_BaseCharacter_Boss_Monstera_C") == "Boss · Monstera" and report.role(nil, "BP_IRR_AI_BaseCharacter_UICS_C") == nil, "role from the class")
    assert(report.boss({ bot = "Patrol", role = "Assault" }, "BP_IRR_AI_BaseCharacter_C") == nil, "a patrol is no boss")
    assert(report.role({ bot = "BossTorgovets" }) == "Boss · Torgovets", "boss role: " .. tostring(report.role({ bot = "BossTorgovets" })))
    assert(report.role({ bot = "Patrol", role = "Assault" }) == "Patrol · Assault", "patrol role unchanged")
    print("report-test ok: bosses")
end

-- A fall after a bleeding (0.30.1, Quarry test of 0.30.0): feet, no weapon, impact at 0,0,0
do
    local fall = { damage = 99.63, bodyPart = "RightFoot", instigatorIsLocal = true, at = { 0, 0, 0 }, distance = 1038.8 }
    assert(report.deathCause(fall, true) == "fall", "fall after a bleeding: " .. tostring(report.deathCause(fall, true)))
    assert(report.deathCause({ bodyPart = "Thorax", instigatorIsLocal = true }, true) == "bleeding", "bleeding unchanged")
    assert(report.noPlace(fall) and not report.noPlace({ at = { 1, 0, 0 } }), "hit without a place")
    print("report-test ok: fall after a bleeding")
    -- 0.50.8: a death or hit without a killer: the cause stands in for him
    assert(report.noKiller({ cause = "fall", selfInflicted = true, weapon = "?" }) == "fall")
    assert(report.noKiller({ cause = "bleeding", weapon = "?" }) == "bleeding")
    assert(report.noKiller({ selfInflicted = true, weapon = "?" }) == "fall", "a hit on yourself without a weapon is a fall")
    assert(not report.noKiller({ selfInflicted = true, weapon = "RGO Grenade" }), "your own grenade is no fall")
    assert(not report.noKiller({ cause = "ownFire", selfInflicted = true, weapon = "?" }) and not report.noKiller({ weapon = "?" }))
end

-- The causer as the weapon (0.31.1): the boss died by an airstrike
do
    assert(report.weaponOf({ causer = "BP_Airstrike_C_2147089258", damageType = "Default__DamageType" }) == "Airstrike", "airstrike")
    assert(report.weaponOf({ weapon = "ID_SR-25", causer = "BP_SR25_C_1" }) == "SR-25", "the weapon comes first")
    assert(report.weaponOf({ causer = "BP_IRR_PlayerCharacter_C_1" }) == "?", "a character is no weapon")
    assert(report.weaponOf(nil) == "?", "no damage")
    print("report-test ok: causer as the weapon")
end

-- Revived and extracted is no KIA (0.37.8); dead again is one
do
    local events = { { kind = "death", clock = 10, targetIsLocal = true, damage = { bodyPart = "Thorax" } }, { kind = "revived", clock = 20, targetIsLocal = true } }
    assert(report.build({ startClock = 0, startedAt = 0, events = events, shots = {} }).death == nil, "revived must not count as KIA")
    events[3] = { kind = "death", clock = 30, targetIsLocal = true, damage = { bodyPart = "Head" } }
    assert(report.build({ startClock = 0, startedAt = 0, events = events, shots = {} }).death, "dead after a revive is KIA")
    print("report-test ok: revived")
end

-- Real fractures (0.39.1): `active` in the effect; the failed rolls say false
do
    local function effect(name, active) return { kind = "effect", effect = name, clock = 5, seen = { active = active }, check = { active = active } } end
    local model = report.build({ startClock = 0, startedAt = 0, shots = {},
        events = { effect("Wounded", false), effect("Fractured", true), effect("Wounded", false), effect("Fractured", false) } })
    assert(model.fractures == 1 and model.bleedings == 0, "fractures " .. model.fractures .. ", bleedings " .. model.bleedings)
    print("report-test ok: real fracture")
end
