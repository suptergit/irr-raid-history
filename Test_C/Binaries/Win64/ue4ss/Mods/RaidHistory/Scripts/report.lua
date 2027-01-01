--[[
Turns the recorded raid events into the numbers and lists the report shows.
Pure Lua, no engine calls, so tools/offline-test.lua can check it against a
recorded raid file.
]]

local report = {}

local FACTIONS = { "UICS", "VLF", "IGC" }

-- The game's mission faction tags name sides, not factions. In all raids up
-- to 0.21.3 every UICS class carried Mission.Faction.BLUEFOR and every VLF
-- class Mission.Faction.GREYFOR, every IGC class Mission.Faction.OPFOR (FANG
-- is the player). Missions and reputation carry the same tags.
local SIDES = { BLUEFOR = "UICS", GREYFOR = "VLF", OPFOR = "IGC" }
-- "BLUEFOR" -> "UICS", as the game shows it; any other name stays
function report.sideName(name) return SIDES[tostring(name):upper()] or name end

local function known(name)
    if type(name) ~= "string" or name == "" then return nil end
    local last = name:match("([^%.]+)$") or name
    for _, faction in ipairs(FACTIONS) do
        if last:upper() == faction or last:upper():find("^" .. faction .. "[_ ]") then return faction end
    end
    return SIDES[last:upper()], last
end

-- "BP_IRR_AI_BaseCharacter_UICS_C" -> "UICS"
-- Faction from the class name (BP_IRR_AI_BaseCharacter_IGC_C), else from the
-- AI's allegiance, else from the game's faction tag,
-- e.g. "Faction.Boss" -> "Boss"; "?" = Others
function report.faction(class, tag, allegiance)
    if type(class) == "string" then
        for _, faction in ipairs(FACTIONS) do
            if class:find("_" .. faction .. "_", 1, true) or class:find("_" .. faction .. "$") then return faction end
        end
        if class:find("Player", 1, true) then return "PMC" end
    end
    local fromAllegiance, allegianceName = known(allegiance)
    if fromAllegiance then return fromAllegiance end
    local fromTag, tagName = known(tag)
    if fromTag then return fromTag end
    local name = allegianceName or tagName
    if name then return (name:gsub("_", " ")) end
    return "?"
end

-- "Convoy_Escort" or "ConvoyEscort" -> "Convoy Escort": the enemy's bot type
-- and role from the AI info, both when they differ ("Patrol · Assault",
-- the role alone said too little), nil if the game gave none
local function prettyRole(name)
    if type(name) ~= "string" or name == "" then return nil end
    name = name:match("([^%.]+)$") or name
    if name:lower():find("default", 1, true) or name:lower() == "none" then return nil end
    name = name:gsub("_", " "):gsub("(%l)(%u)", "%1 %2"):gsub("%s+", " ")
    return name:match("^%s*(.-)%s*$")
end
-- Bosses: the bot type starts with "Boss" (log
-- BossTorgovets, class BP_IRR_AI_BaseCharacter_Boss_Торговец_C,
-- camp IGC). "BossTorgovets" -> "Torgovets"; a Boss class without a bot
-- type -> "Boss". The Cyrillic class name is never shown (the game's font
-- may lack the letters). A Latin one is: "…_Boss_Monstera_C".
function report.boss(ai, class)
    local bot = type(ai) == "table" and ai.bot or nil
    if type(bot) == "string" and bot:match("^[Bb]oss") then
        return prettyRole(bot:gsub("^[Bb]oss[_ ]*", "")) or "Boss"
    end
    if type(class) == "string" and class:find("_Boss", 1, true) then return class:match("_Boss_([%w_]+)_C$") or "Boss" end
    return nil
end

function report.role(ai, class)
    local boss = report.boss(ai, class)
    if boss then return boss == "Boss" and "Boss" or ("Boss · " .. boss) end
    if type(ai) ~= "table" then return nil end
    local bot, role = prettyRole(ai.bot), prettyRole(ai.role)
    if bot and role and bot:lower() ~= role:lower() then return bot .. " · " .. role end
    return bot or role
end

-- "ID_545x39_PS" -> "545x39 PS", "ID_AK-74M" -> "AK-74M",
-- "BP_M9A3_C" (weapon actor class, for weapons that never hit) -> "M9A3"
function report.itemName(id)
    if type(id) ~= "string" or id == "" then return "?" end
    return (id:gsub("^ID_", ""):gsub("^BP_", ""):gsub("_C$", ""):gsub("_", " "))
end

-- What killed or hit: the weapon, else the damage causer (the boss
-- died by an airstrike, causer BP_Airstrike_C_2147089258, no weapon)
function report.weaponOf(damage)
    if type(damage) ~= "table" then return "?" end
    if type(damage.weapon) == "string" and damage.weapon ~= "" then return report.itemName(damage.weapon) end
    local causer = type(damage.causer) == "string" and damage.causer:match("^BP_(.-)_C_%d+$")
    if causer and not causer:find("Character", 1, true) then return (causer:gsub("_", " ")) end
    return "?"
end

-- Body part of a kill shot -> zone group shown on the summary
local KILL_ZONES = {
    Head = "head",
    Thorax = "body", Stomach = "body",
    LeftArm = "limbs", RightArm = "limbs", LeftLeg = "limbs", RightLeg = "limbs",
    LeftFoot = "limbs", RightFoot = "limbs",
}

local COMBAT_WINDOW = 10 -- seconds a hit keeps the player "in combat"

local function count(map, key)
    map[key] = (map[key] or 0) + 1
end

-- Per-weapon numbers for a later "Weapon Stats" screen.
-- Shots are counted per weapon actor (BP_AK-74M_C_123), hits carry both that
-- actor (DamageCauser) and the item (ID_AK-74M), which links the two.
function report.weapons(raid)
    local byItem, itemOfActor = {}, {}
    local function entry(item)
        byItem[item] = byItem[item] or { weapon = report.itemName(item), shots = 0, hits = 0,
            kills = 0, headshots = 0, damage = 0, longestKill = nil, zones = {} }
        return byItem[item]
    end
    for _, event in ipairs(raid.events or {}) do
        local damage = event.damage
        if damage and damage.instigatorIsLocal and not event.targetIsLocal and damage.weapon then
            if damage.causer then itemOfActor[damage.causer] = damage.weapon end
            local weapon = entry(damage.weapon)
            if event.kind == "hit" then
                weapon.hits = weapon.hits + 1
                weapon.damage = weapon.damage + (damage.damage or 0)
                if damage.bodyPart == "Head" then weapon.headshots = weapon.headshots + 1 end
                -- hits per body zone, for a click on the body map
                if damage.bodyPart then weapon.zones[damage.bodyPart] = (weapon.zones[damage.bodyPart] or 0) + 1 end
            elseif event.kind == "death" then
                weapon.kills = weapon.kills + 1
                if damage.distance and (not weapon.longestKill or damage.distance > weapon.longestKill) then
                    weapon.longestKill = damage.distance
                end
            end
        end
    end
    for actor, shots in pairs(raid.shots or {}) do
        -- A weapon that never hit is listed under its actor class, e.g. "BP_M4A1_C"
        local item = itemOfActor[actor] or (actor:gsub("_%d+$", ""))
        local weapon = entry(item)
        weapon.shots = weapon.shots + shots
    end
    local list = {}
    for _, weapon in pairs(byItem) do
        if weapon.shots > 0 then weapon.accuracy = math.min(100, math.floor(weapon.hits / weapon.shots * 100 + 0.5)) end
        list[#list + 1] = weapon
    end
    table.sort(list, function(a, b)
        if a.kills ~= b.kills then return a.kills > b.kills end
        return a.shots > b.shots
    end)
    return list
end

-- How the local player died, from the fatal damage and what happened before:
-- gunshot, explosion, ownExplosion, ownFire, bleeding, fall. The game has no
-- damage types for falls or bleeding: those deaths come without a causer and
-- weapon; one after a recorded Wounded effect counts as bleeding.
local function deathCause(damage, wounded)
    local kind = tostring(damage and damage.damageType or ""):lower()
    local weapon = tostring(damage and (damage.weapon or damage.ammo) or ""):lower()
    local own = damage and damage.instigatorIsLocal
    if kind:find("blast", 1, true) or weapon:find("grenade", 1, true) or weapon:find("explos", 1, true) then
        return own and "ownExplosion" or "explosion"
    end
    local armed = damage and (damage.weapon or damage.ammo or damage.causer) and damage.causer ~= "None"
    if kind:find("bullet", 1, true) or (armed and damage.weapon) then
        return own and "ownFire" or "gunshot"
    end
    -- a fall hits the feet (99.6 at
    -- once on RightFoot, no weapon, no damage type, impact at 0,0,0), also
    -- after a bleeding earlier in the raid
    local part = damage and damage.bodyPart
    if part == "LeftFoot" or part == "RightFoot" then return "fall" end
    return wounded and "bleeding" or "fall"
end

-- A hit without a place (impact at 0,0,0: falls) has no distance either
function report.noPlace(damage)
    local at = damage and damage.at
    return type(at) == "table" and at[1] == 0 and at[2] == 0 and at[3] == 0
end
report.deathCause = deathCause

-- A death or hit nobody caused with a weapon: "fall" or "bleeding", else nil.
-- The game names the player himself as the one who did it, which read as
-- "Own fire" with the weapon "?". d: { cause, selfInflicted, weapon }; hits
-- have no cause, one on yourself without a weapon is a fall.
function report.noKiller(d)
    if d.cause then return (d.cause == "fall" or d.cause == "bleeding") and d.cause or nil end
    return d.selfInflicted and (not d.weapon or d.weapon == "?") and "fall" or nil
end

-- Medical items: used through the game's medic ability (UseMedic, QuickHeal)
-- or, for older raid files, recognised by the item's name
local MEDICAL_NAMES = { "bandage", "tourniquet", "splint", "injector", "painkiller", "medic", "syringe",
    "medkit", "ifak", "mfak", "morphine", "gauze", "salve", "stim", "pill", "suture", "surgical",
    "blood", "saline", "plasma" } -- ID_Blood_IV came through UseItem
-- A bleeding or fracture the player really had: the game makes these objects
-- on many hits, also when the roll fails. Confirmed by lost health,
-- or `active` in the effect itself (true for the fracture that was
-- splinted in the raid of 2026-12-20 14:29, false for all others before).
function report.realEffect(event)
    return event.kind == "effect" and (event.confirmed == true
        or type(event.seen) == "table" and event.seen.active == true
        or type(event.check) == "table" and event.check.active == true)
end

function report.isMedical(event)
    if type(event) ~= "table" or event.kind ~= "item-use" then return false end
    if event.medical then return true end
    local ability = tostring(event.ability or "")
    if ability:find("UseMedic", 1, true) or ability:find("QuickHeal", 1, true) then return true end
    local item = tostring(event.item or ""):lower()
    for _, part in ipairs(MEDICAL_NAMES) do
        if item:find(part, 1, true) then return true end
    end
    -- an infusion: "_IV" as a word of the name, not inside another word
    if item:match("_iv$") or item:find("_iv_", 1, true) then return true end
    return false
end

function report.build(raid)
    local model = {
        hitsTaken = {}, hitsDealt = {},
        kills = {}, death = nil,
        killsByFaction = {},                       -- faction -> kills
        bosses = {},                               -- boss name -> kills
        killZones = { head = 0, body = 0, limbs = 0 }, -- kills by body part of the kill shot
        hits = 0, headshots = 0, shots = raid.shotCount or 0,
        damageDealt = 0, damageTaken = 0,
        healed = raid.healed or 0, distance = raid.distance or 0,
        longestKill = nil,
    }
    local start = raid.startClock or 0
    model.ammoHits, model.ammoKills = {}, {} -- per ammunition id
    model.ammoWeaponHits, model.ammoWeaponKills = {}, {} -- per "ammo|weapon"
    model.ammoBandHits, model.ammoBandKills = {}, {} -- per "ammo|close", "ammo|medium", "ammo|far"
    local function countBand(bands, damage)
        local d = damage.distance
        if type(d) ~= "number" then return end
        -- the same limits as the kill distances: 50 m is medium already
        local key = damage.ammo .. "|" .. (d < 50 and "close" or d < 150 and "medium" or "far")
        bands[key] = (bands[key] or 0) + 1
    end
    local hitsOn = {}        -- target name -> list of hits the local player put on it
    local hitsOnPlayer = {}  -- hits the local player took, in order
    local wounded = false    -- a bleeding (Wounded effect) was recorded on the player

    for _, event in ipairs(raid.events or {}) do
        local damage = event.damage
        if event.kind == "hit" and damage then
            if event.targetIsLocal then
                count(model.hitsTaken, damage.bodyPart)
                model.damageTaken = model.damageTaken + (damage.damage or 0)
                hitsOnPlayer[#hitsOnPlayer + 1] = damage
            elseif damage.instigatorIsLocal then
                count(model.hitsDealt, damage.bodyPart)
                model.hits = model.hits + 1
                if damage.ammo then
                    model.ammoHits[damage.ammo] = (model.ammoHits[damage.ammo] or 0) + 1
                    countBand(model.ammoBandHits, damage)
                    if damage.weapon then -- and per weapon, "ammo|weapon"
                        local key = damage.ammo .. "|" .. damage.weapon
                        model.ammoWeaponHits[key] = (model.ammoWeaponHits[key] or 0) + 1
                    end
                end
                model.damageDealt = model.damageDealt + (damage.damage or 0)
                if damage.bodyPart == "Head" then model.headshots = model.headshots + 1 end
                hitsOn[event.target] = hitsOn[event.target] or {}
                table.insert(hitsOn[event.target], damage)
            end
        elseif event.effect == "Wounded" and report.realEffect(event) then
            wounded = true
        elseif event.kind == "revived" and event.targetIsLocal then
            model.death = nil -- back on your feet: no KIA
        elseif event.kind == "death" then
            local entry = {
                time = (event.clock or start) - start,
                killer = damage and damage.instigator,
                faction = event.targetIsLocal
                    and report.faction(damage and damage.instigatorClass, damage and damage.instigatorFaction,
                        damage and damage.instigatorAi and damage.instigatorAi.allegiance)
                    or report.faction(event.targetClass, event.targetFaction, event.targetAi and event.targetAi.allegiance),
                role = report.role(event.targetIsLocal and (damage and damage.instigatorAi) or event.targetAi,
                    event.targetIsLocal and (damage and damage.instigatorClass) or event.targetClass),
                boss = event.targetIsLocal and report.boss(damage and damage.instigatorAi, damage and damage.instigatorClass)
                    or (not event.targetIsLocal and report.boss(event.targetAi, event.targetClass)) or nil,
                weapon = report.weaponOf(damage),
                ammo = report.itemName(damage and damage.ammo),
                distance = damage and not report.noPlace(damage) and damage.distance or nil,
                killshot = damage,
            }
            if event.targetIsLocal then
                entry.selfInflicted = damage and damage.instigatorIsLocal
                entry.cause = deathCause(damage, wounded)
                entry.hits = hitsOnPlayer
                model.death = entry
            elseif damage and damage.instigatorIsLocal then
                -- kills per ammunition, for its lethality (kills per hit)
                if damage.ammo then
                    model.ammoKills[damage.ammo] = (model.ammoKills[damage.ammo] or 0) + 1
                    countBand(model.ammoBandKills, damage)
                    if damage.weapon then
                        local key = damage.ammo .. "|" .. damage.weapon
                        model.ammoWeaponKills[key] = (model.ammoWeaponKills[key] or 0) + 1
                    end
                end
                local hits = hitsOn[event.target] or {}
                -- The kill shot is normally the last recorded hit. Add it if it is missing.
                local last = hits[#hits]
                if not last or last.time ~= damage.time then hits[#hits + 1] = damage end
                entry.hits = hits
                model.kills[#model.kills + 1] = entry
                count(model.killsByFaction, entry.faction)
                if entry.boss then count(model.bosses, entry.boss) end
                local zone = KILL_ZONES[damage.bodyPart]
                if zone then model.killZones[zone] = model.killZones[zone] + 1 end
                if damage.distance and (not model.longestKill or damage.distance > model.longestKill) then
                    model.longestKill = damage.distance
                end
            end
        end
    end

    -- Time to first contact and time in combat: every hit by or on the
    -- player opens a combat window of COMBAT_WINDOW seconds; overlapping
    -- windows count once
    local times = {}
    for _, event in ipairs(raid.events or {}) do
        local damage = event.damage
        if event.kind == "hit" and damage and (event.targetIsLocal or damage.instigatorIsLocal) and event.clock then
            times[#times + 1] = event.clock
        end
    end
    table.sort(times)
    if #times > 0 then
        model.firstContact = math.max(0, times[1] - start)
        local combat, windowEnd = 0, nil
        for _, time in ipairs(times) do
            if windowEnd and time < windowEnd then
                combat = combat + (time + COMBAT_WINDOW - windowEnd)
            else
                combat = combat + COMBAT_WINDOW
            end
            windowEnd = time + COMBAT_WINDOW
        end
        model.combatTime = combat
    end
    model.ammo = raid.ammo or {}
    model.weapons = report.weapons(raid)

    -- a guest before 0.50.18: the game told nothing of the hits, 0 is no accuracy
    model.hitsUnknown = raid.coop and raid.coop.authority == false and model.hits == 0 and model.shots > 0
        and (#model.kills > 0 or not raid.guest) or nil
    if model.hitsUnknown then for _, weapon in ipairs(model.weapons) do weapon.accuracy = nil end end
    if model.shots > 0 and not model.hitsUnknown then
        -- Shotgun pellets can count more hits than shots
        model.accuracy = math.min(100, math.floor(model.hits / model.shots * 100 + 0.5))
    end
    -- Factions with the most kills first, e.g. { {"IGC", 30}, {"UICS", 4} }
    model.factionList = {}
    for faction, kills in pairs(model.killsByFaction) do
        model.factionList[#model.factionList + 1] = { faction, kills }
    end
    table.sort(model.factionList, function(a, b)
        if a[2] ~= b[2] then return a[2] > b[2] end
        return a[1] < b[1]
    end)
    -- injuries of the player: bleedings (effect Wounded) and fractures
    model.bleedings, model.fractures = 0, 0
    for _, event in ipairs(raid.events or {}) do
        -- the game creates these objects also when its roll fails
        --; only effects the mod saw act count
        if report.realEffect(event) and event.effect == "Wounded" then model.bleedings = model.bleedings + 1 end
        if report.realEffect(event) and event.effect == "Fractured" then model.fractures = model.fractures + 1 end
    end
    -- medical items used, by item: { { item, count } }, most used first
    local medical, used = {}, 0
    for _, event in ipairs(raid.events or {}) do
        if report.isMedical(event) then
            local item = event.item or "?"
            medical[item] = (medical[item] or 0) + 1
            used = used + 1
        end
    end
    model.medical, model.medicalUsed = {}, used
    -- combat timeline: seconds since the raid start of every hit the
    -- player took and dealt, and of every medical item used; kills and the
    -- death keep their own times
    model.timeline = { taken = {}, takenInfo = {}, dealt = {}, heals = {} }
    -- without a start time all times would be epoch seconds
    for _, event in ipairs(raid.startClock and raid.events or {}) do
        local at = event.clock and math.max(0, event.clock - start)
        if at then
            if event.kind == "hit" and event.damage then
                if event.targetIsLocal then
                    model.timeline.taken[#model.timeline.taken + 1] = at
                    -- who hit you where: the list of hits taken in the Raid List
                    local damage = event.damage
                    model.timeline.takenInfo[#model.timeline.takenInfo + 1] = {
                        part = damage.bodyPart, damage = damage.damage, distance = damage.distance,
                        weapon = report.weaponOf(damage),
                        faction = damage.instigatorIsLocal and nil
                            or report.faction(damage.instigatorClass, damage.instigatorFaction,
                                damage.instigatorAi and damage.instigatorAi.allegiance),
                        role = report.role(damage.instigatorAi, damage.instigatorClass),
                        selfInflicted = damage.instigatorIsLocal or nil,
                    }
                elseif event.damage.instigatorIsLocal then
                    model.timeline.dealt[#model.timeline.dealt + 1] = at
                end
            elseif report.isMedical(event) then
                model.timeline.heals[#model.timeline.heals + 1] = at
            end
        end
    end
    for item, count in pairs(medical) do model.medical[#model.medical + 1] = { item = item, count = count } end
    table.sort(model.medical, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.item < b.item
    end)
    -- armour: hits a worn piece caught (it lost durability), per piece
    -- { item, slot, hits, loss, durability (last), max }; nil if never read
    -- `full`: its durability when new, from the game or else the most seen
    if raid.armor then
        local pieces, order = {}, {}
        local looks = (raid.inventory or {}).names or {}
        local function full(piece, durability, max)
            local look = looks[piece.item]
            local new = type(look) == "table" and tonumber(look.max) or tonumber(max)
            piece.full = math.max(piece.full or 0, new and new > 0 and new or 0, tonumber(durability) or 0)
            if piece.full <= 0 then piece.full = nil end
        end
        for _, event in ipairs(raid.events or {}) do
            if event.kind == "armor" and event.item then
                local piece = pieces[event.item]
                if not piece then
                    piece = { item = event.item, slot = event.slot, hits = 0, loss = 0 }
                    pieces[event.item] = piece
                    order[#order + 1] = piece
                end
                piece.hits, piece.loss = piece.hits + 1, piece.loss + (event.loss or 0)
                piece.durability, piece.max = event.durability, event.max
                full(piece, (tonumber(event.durability) or 0) + (tonumber(event.loss) or 0), event.max)
            end
        end
        -- worn pieces without a caught hit are listed too (0 hits), so
        -- Body Armour shows what was worn and its durability
        local slots = {}
        for slot in pairs(raid.armor.start or {}) do slots[#slots + 1] = slot end
        table.sort(slots)
        for _, slot in ipairs(slots) do
            local first = raid.armor.start[slot]
            local now = (raid.armor.last or {})[slot] or first
            if type(first) == "table" and first.item and not pieces[first.item] then
                local piece = { item = first.item, slot = slot, hits = 0, loss = 0,
                    durability = now.durability, max = now.max or first.max }
                full(piece, first.durability, piece.max)
                pieces[first.item] = piece
                order[#order + 1] = piece
            end
        end
        local caught = 0
        for _, event in ipairs(raid.events or {}) do
            if event.kind == "hit" and event.targetIsLocal and event.armorLoss then caught = caught + 1 end
        end
        local loss = 0
        for _, piece in ipairs(order) do loss = loss + piece.loss end
        table.sort(order, function(a, b) return a.loss > b.loss end)
        model.armor = { hits = caught, loss = loss, pieces = order }
    end
    return model
end

return report
