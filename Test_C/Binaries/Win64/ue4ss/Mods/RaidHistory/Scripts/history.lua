--[[
Raid history for the Intel Center stats pages.

Each raid is boiled down to one compact entry (summarize). history.json in
the mod folder holds the list of entries, oldest first; main.lua keeps it up
to date whenever a raid file is saved. The pages then work from this one
file instead of reading every raid file.

Pure Lua, no engine calls: tools/stats-test.lua checks it against recorded
raids.
]]

local history = {}

-- "01:02:01" -> 3721
local function seconds(text)
    if type(text) ~= "string" then return nil end
    local h, m, s = text:match("^(%d+):(%d+):(%d+)$")
    if h then return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s) end
    m, s = text:match("^(%d+):(%d+)$")
    if m then return tonumber(m) * 60 + tonumber(s) end
end

-- "$ 23,867" or "23.867" -> 23867
local function amount(text)
    if type(text) == "number" then return text end
    if type(text) ~= "string" then return nil end
    local digits = text:gsub("[^%d]", "")
    return tonumber(digits)
end

-- Value of one of the game's summary items, by position (titles depend on the language)
local SUMMARY_ITEMS = { raidTime = "W_IRR_RaidSummaryItem", loot = "W_IRR_RaidSummaryItem_1", tasks = "W_IRR_RaidSummaryItem_3" }
local function summaryValue(raid, key)
    local items = raid.summary and raid.summary.items
    local item = items and items[SUMMARY_ITEMS[key]]
    return type(item) == "table" and item.Value or nil
end

-- A number display of the summary screen (W_IRR_CurrencyText_C): "00" + "1" -> 1
local function summaryCount(raid, key)
    local fields = raid.summary and raid.summary.fields
    local value = fields and fields[key]
    if type(value) == "table" then
        local digits = tostring(value.LeadingZeros or "") .. tostring(value.FollowingNumbers or "")
        return tonumber((digits:gsub("[^%d]", "")))
    end
    return amount(value)
end

-- Completed or failed missions of a raid: { {title, faction, kind}, ... }, nil if not recorded
local function missionList(entries)
    if type(entries) ~= "table" then return nil end
    local list = {}
    for _, entry in ipairs(entries) do
        list[#list + 1] = { title = entry.title, faction = entry.faction, kind = entry.kind,
            type = entry.type, xp = entry.xp, hint = entry.hint, loyalty = entry.loyalty,
            story = entry.story, briefing = entry.briefing,
            hideout = entry.hideout, completedAt = entry.completedAt } -- completed in the hideout
    end
    return list
end

local function objectiveMissions(objectives)
    if type(objectives) ~= "table" or #objectives == 0 then return nil end
    local uids, seen = {}, {}
    for _, objective in ipairs(objectives) do
        if objective.mission and not seen[objective.mission] then
            seen[objective.mission] = true
            uids[#uids + 1] = objective.mission
        end
    end
    return uids
end

local function countEvents(raid, kind, effect)
    local count = 0
    for _, event in ipairs(raid.events or {}) do
        if event.kind == kind and (not effect or event.effect == effect) then count = count + 1 end
    end
    return count
end

local function name(id)
    if type(id) ~= "string" or id == "" then return "?" end
    return (id:gsub("^ID_", ""):gsub("_", " "))
end

-- One raid -> one history entry. model is report.build(raid).
-- 3: medical items by name, also ID_Blood_IV; 4: armour
-- 5: hits per zone and weapon
-- 6: sides BLUEFOR/GREYFOR as UICS/VLF, AI allegiance and role, mission details
history.REVISION = 21 -- 21: full durability of the armour; 20: MFAK is a medical item; 19: lethality by distance; 18: and in their role; 17: names of bosses without AI info; 16: real fractures; 12: game time at the start; 7: combat timeline; 8: details of the hits taken; 9: bosses; 10: falls; 11: airstrike and other causers as the weapon

-- Hideout resources collected in a raid: { { kind = "Metal", n = 300 }, … }
-- in the game's order, nil if none
function history.resources(raid)
    local known, list = raid.resources, {}
    if type(known) ~= "table" or type(known.start) ~= "table" or type(known.last) ~= "table" then return nil end
    for _, kind in ipairs({ "Concrete", "Food", "Metal", "Oil" }) do
        local n = math.max((known.last[kind] or 0) - (known.start[kind] or 0), (known.marked or {})[kind] or 0)
        if n > 0 then list[#list + 1] = { kind = kind, n = n } end
    end
    return #list > 0 and list or nil
end

-- The other players of a co-op raid, for their symbols in the Raid List
local function matesOf(raid)
    local list = {}
    for index, mate in ipairs(raid.mates or {}) do list[index] = { name = mate.name, index = mate.index } end
    return #list > 0 and list or nil
end

function history.summarize(raid, model)
    local kills = {}
    for index, kill in ipairs(model.kills) do
        local shot = kill.killshot or {}
        -- hits on this enemy by body zone, for its body map
        local zones = {}
        for _, hit in ipairs(kill.hits or {}) do
            if hit.bodyPart then zones[hit.bodyPart] = (zones[hit.bodyPart] or 0) + 1 end
        end
        kills[index] = {
            faction = kill.faction, role = kill.role, weapon = kill.weapon, ammo = kill.ammo,
            distance = kill.distance, bodyPart = shot.bodyPart, bone = shot.bone,
            time = kill.time, hits = #(kill.hits or {}), zones = zones, boss = kill.boss,
        }
    end
    local death
    if model.death then
        local shot = model.death.killshot or {}
        -- hits the killer put on the player, by body zone
        local zones, killer = {}, model.death.killer
        for _, hit in ipairs(model.death.hits or {}) do
            if killer and hit.instigator == killer and hit.bodyPart then zones[hit.bodyPart] = (zones[hit.bodyPart] or 0) + 1 end
        end
        if shot.bodyPart and not zones[shot.bodyPart] then zones[shot.bodyPart] = 1 end
        death = {
            faction = model.death.faction, role = model.death.role, weapon = model.death.weapon, distance = model.death.distance,
            bodyPart = shot.bodyPart, selfInflicted = model.death.selfInflicted or nil,
            cause = model.death.cause, zones = zones, time = model.death.time, boss = model.death.boss,
        }
    end
    return {
        -- revision of the evaluation: older entries are rebuilt from their raid file
        rev = history.REVISION,
        id = raid.startedAt,
        date = raid.startedAt and os.date("%Y-%m-%d %H:%M", raid.startedAt) or "?",
        map = raid.map,
        outcome = model.death and "kia" or raid.unfinished and "unfinished" or "extracted",
        raidTime = seconds(summaryValue(raid, "raidTime"))
            or raid.unfinished and raid.snapshotAt and raid.startedAt and raid.snapshotAt - raid.startedAt or nil,
        loot = amount(summaryValue(raid, "loot")),
        tasks = amount(summaryValue(raid, "tasks")) or summaryCount(raid, "CompletedTasks"),
        operations = summaryCount(raid, "CompletedOperations"),
        missions = missionList(raid.missionsDone),
        -- missions with an objective done in this raid: a mission
        -- completed later in the hideout is added to this raid
        objectiveMissions = objectiveMissions(raid.objectivesDone),
        missionsFailed = missionList(raid.missionsFailed),
        resources = history.resources(raid),
        mates = matesOf(raid),
        kills = #model.kills,
        hits = model.hits, shots = model.shots, accuracy = model.accuracy, hitsUnknown = model.hitsUnknown,
        headshots = model.headshots,
        damageDealt = model.damageDealt, damageTaken = model.damageTaken,
        healed = model.healed, distance = model.distance,
        longestKill = model.longestKill,
        firstContact = model.firstContact, combatTime = model.combatTime,
        hitsTaken = model.hitsTaken, hitsDealt = model.hitsDealt,
        killZones = model.killZones, factions = model.killsByFaction,
        bosses = next(model.bosses or {}) and model.bosses or nil,
        weapons = model.weapons, ammo = model.ammo,
        ammoHits = model.ammoHits, ammoKills = model.ammoKills, -- lethality per ammunition
        ammoWeaponHits = model.ammoWeaponHits, ammoWeaponKills = model.ammoWeaponKills, -- and per weapon
        ammoBandHits = model.ammoBandHits, ammoBandKills = model.ammoBandKills, -- and by distance
        killList = kills, death = death,
        itemsUsed = countEvents(raid, "item-use"),
        medical = model.medical, medicalUsed = model.medicalUsed,
        armor = model.armor,
        bleedings = model.bleedings or 0, -- confirmed effects only (report.build)
        fractures = model.fractures or 0,
        timeline = model.timeline,
        -- the time of day of the map's sky. RuntimeDayTime is a
        -- clock of its own and showed 23:43 for a raid at noon
        gameTime = raid.world and raid.world.skyTime or nil,
    }
end

-- Puts an entry into the list, replacing an older entry of the same raid
function history.upsert(list, entry)
    for index, existing in ipairs(list) do
        if existing.id == entry.id then
            list[index] = entry
            return list
        end
    end
    list[#list + 1] = entry
    table.sort(list, function(a, b) return (a.id or 0) < (b.id or 0) end)
    return list
end

local function add(map, other)
    for key, value in pairs(other or {}) do
        if type(value) == "number" then map[key] = (map[key] or 0) + value end
    end
end

-- Totals over all raids, for the Overall page
function history.overall(list)
    local total = {
        raids = #list, extracted = 0, kia = 0, kills = 0, ratedKills = 0, hits = 0, shots = 0, shotHits = 0, -- ratedKills: of raids that know their hits
        headshots = 0, damageDealt = 0, damageTaken = 0, healed = 0, distance = 0,
        raidTime = 0, loot = 0, combatTime = 0, bleedings = 0, fractures = 0, medicalUsed = 0, tasks = 0, operations = 0, operationsKnown = false, longestKill = nil,
        hitsTaken = {}, hitsDealt = {}, killZones = {}, factions = {}, bosses = {},
    }
    for _, raid in ipairs(list) do
        if raid.outcome == "kia" then total.kia = total.kia + 1
        elseif raid.outcome ~= "unfinished" then total.extracted = total.extracted + 1 end
        for _, key in ipairs({ "kills", "hits", "headshots", "damageDealt", "damageTaken", "healed",
            "distance", "raidTime", "loot", "tasks", "operations", "combatTime", "bleedings", "fractures", "medicalUsed" }) do
            total[key] = total[key] + (raid[key] or 0)
        end
        if raid.armor then
            total.armor = total.armor or { hits = 0, loss = 0 }
            total.armor.hits = total.armor.hits + (raid.armor.hits or 0)
            total.armor.loss = total.armor.loss + (raid.armor.loss or 0)
        end
        if raid.operations then total.operationsKnown = true end
        -- Accuracy only from raids that counted shots
        if not raid.hitsUnknown then total.ratedKills = total.ratedKills + (raid.kills or 0) end
        if (raid.shots or 0) > 0 and not raid.hitsUnknown then
            total.shots = total.shots + raid.shots
            total.shotHits = total.shotHits + (raid.hits or 0)
        end
        if raid.longestKill and (not total.longestKill or raid.longestKill > total.longestKill) then
            total.longestKill = raid.longestKill
        end
        add(total.hitsTaken, raid.hitsTaken)
        add(total.hitsDealt, raid.hitsDealt)
        add(total.killZones, raid.killZones)
        add(total.factions, raid.factions)
        add(total.bosses, raid.bosses)
    end
    if total.shots > 0 then total.accuracy = math.min(100, math.floor(total.shotHits / total.shots * 100 + 0.5)) end
    if total.hits > 0 then total.headshotRate = math.floor(total.headshots / total.hits * 100 + 0.5) end
    total.finished = total.extracted + total.kia
    if total.finished > 0 then total.survival = math.floor(total.extracted / total.finished * 100 + 0.5) end
    return total
end

-- The durability of a piece when new is the same in every raid, but not every
-- raid knows it (a worn rig looked worn down by 100 %)
function history.shareFull(list)
    local full = {}
    local function each(fn)
        for _, raid in ipairs(list) do
            for _, piece in ipairs((raid.armor or {}).pieces or {}) do if piece.item then fn(piece) end end
        end
    end
    each(function(piece) if piece.full then full[piece.item] = math.max(full[piece.item] or 0, piece.full) end end)
    each(function(piece) piece.full = full[piece.item] end)
end

-- Weapons over all raids, most kills first, for the Weapon Stats page;
-- also the ammunition and the medical items used (most used first)
function history.weapons(list)
    local byName, ammo, medical, armor = {}, {}, {}, {}
    local ammoHits, ammoKills, ammoWeaponHits, ammoWeaponKills = {}, {}, {}, {}
    local ammoBandHits, ammoBandKills = {}, {}
    for _, raid in ipairs(list) do
        for _, piece in ipairs((raid.armor or {}).pieces or {}) do
            local entry = armor[piece.item]
            if not entry then
                entry = { item = name(piece.item), hits = 0, loss = 0 }
                armor[piece.item] = entry
            end
            entry.hits, entry.loss = entry.hits + (piece.hits or 0), entry.loss + (piece.loss or 0)
            if piece.full then entry.full = math.max(entry.full or 0, piece.full) end
        end
        for _, entry in ipairs(raid.medical or {}) do
            medical[entry.item] = (medical[entry.item] or 0) + (entry.count or 0)
        end
        for _, weapon in ipairs(raid.weapons or {}) do
            local entry = byName[weapon.weapon]
            if not entry then
                entry = { weapon = weapon.weapon, shots = 0, hits = 0, kills = 0, headshots = 0, damage = 0, ratedShots = 0, ratedKills = 0, zones = {} }
                byName[weapon.weapon] = entry
            end
            for _, key in ipairs({ "shots", "hits", "kills", "headshots", "damage" }) do
                entry[key] = entry[key] + (weapon[key] or 0)
            end
            if not raid.hitsUnknown then
                entry.ratedShots, entry.ratedKills = entry.ratedShots + (weapon.shots or 0), entry.ratedKills + (weapon.kills or 0)
            end
            add(entry.zones, weapon.zones)
            if weapon.longestKill and (not entry.longestKill or weapon.longestKill > entry.longestKill) then
                entry.longestKill = weapon.longestKill
            end
        end
        add(ammo, raid.ammo)
        add(ammoHits, raid.ammoHits)
        add(ammoWeaponHits, raid.ammoWeaponHits)
        add(ammoBandHits, raid.ammoBandHits)
        if not raid.hitsUnknown then -- kills per hit
            add(ammoKills, raid.ammoKills)
            add(ammoWeaponKills, raid.ammoWeaponKills)
            add(ammoBandKills, raid.ammoBandKills)
        end
    end
    -- ammunition that hit, but whose shots were not recorded (early
    -- raids). A grenade is its own weapon and stays with the weapons
    for key in pairs(ammoWeaponHits) do
        local id, weapon = key:match("^(.-)|(.+)$")
        if id and id ~= weapon and not ammo[id] then ammo[id] = 0 end
    end
    local list2 = {}
    for _, entry in pairs(byName) do
        if entry.ratedShots > 0 then entry.accuracy = math.min(100, math.floor(entry.hits / entry.ratedShots * 100 + 0.5)) end
        list2[#list2 + 1] = entry
    end
    table.sort(list2, function(a, b)
        if a.kills ~= b.kills then return a.kills > b.kills end
        return a.shots > b.shots
    end)
    local ammoList = {}
    for id, shots in pairs(ammo) do
        local hits, kills = ammoHits[id] or 0, ammoKills[id] or 0
        local byWeapon = {}
        for key, weaponHits in pairs(ammoWeaponHits) do
            local ammoId, weapon = key:match("^(.-)|(.+)$")
            if ammoId == id then
                byWeapon[#byWeapon + 1] = { weapon = name(weapon), hits = weaponHits, kills = ammoWeaponKills[key] or 0 } -- without ID_
            end
        end
        table.sort(byWeapon, function(a, b)
            if a.hits ~= b.hits then return a.hits > b.hits end
            return a.weapon < b.weapon
        end)
        local bands = {}
        for _, band in ipairs({ "close", "medium", "far" }) do
            bands[band] = { hits = ammoBandHits[id .. "|" .. band] or 0, kills = ammoBandKills[id .. "|" .. band] or 0 }
        end
        ammoList[#ammoList + 1] = { ammo = name(id), shots = shots > 0 and shots or nil, bands = bands, hits = hits, kills = kills,
            lethality = hits > 0 and kills / hits or nil, byWeapon = byWeapon }
    end
    table.sort(ammoList, function(a, b)
        if (a.shots or 0) ~= (b.shots or 0) then return (a.shots or 0) > (b.shots or 0) end
        if a.hits ~= b.hits then return a.hits > b.hits end
        return a.ammo < b.ammo
    end)
    local medicalList = {}
    for id, count in pairs(medical) do medicalList[#medicalList + 1] = { item = name(id), count = count } end
    table.sort(medicalList, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.item < b.item
    end)
    local armorList = {}
    for _, entry in pairs(armor) do armorList[#armorList + 1] = entry end
    table.sort(armorList, function(a, b) return a.loss > b.loss end)
    return list2, ammoList, medicalList, armorList
end

-- Mean of the last `n` values up to each index (nil values are skipped);
-- nil where none of them has a value
function history.movingAverage(values, n, count)
    local out = {}
    for index = 1, count or #values do
        local sum, used = 0, 0
        for k = math.max(1, index - n + 1), index do
            if type(values[k]) == "number" then sum, used = sum + values[k], used + 1 end
        end
        out[index] = used > 0 and sum / used or nil
    end
    return out
end

-- When which personal best fell, over the raid list in order.
-- The same values as records.lua: the first raid only sets the bests.
-- Returns { { key, value, before, raid = index } }, newest first.
history.MIN_SHOTS_FOR_ACCURACY = 30
history.MIN_KILLS = 20 -- for the fewest hits per kill, as in records.lua
function history.recordHistory(list)
    local best, out = {}, {}
    for index, raid in ipairs(list or {}) do
        local values = {
            longestKill = raid.longestKill,
            mostKills = raid.kills,
            fewestHits = (raid.kills or 0) >= history.MIN_KILLS and (raid.hits or 0) > 0 and raid.hits / raid.kills or nil,
            bestAccuracy = (raid.shots or 0) >= history.MIN_SHOTS_FOR_ACCURACY and raid.accuracy or nil,
        }
        for _, key in ipairs({ "longestKill", "mostKills", "fewestHits", "bestAccuracy" }) do
            local value = values[key]
            if type(value) == "number" and value > 0 and (best[key] == nil or value > best[key] and key ~= "fewestHits"
                or key == "fewestHits" and value < best[key] - 1e-6) then
                if index > 1 then out[#out + 1] = { key = key, value = value, before = best[key], raid = index } end
                best[key] = value
            end
        end
    end
    table.sort(out, function(a, b)
        if a.raid ~= b.raid then return a.raid > b.raid end
        return a.key < b.key
    end)
    return out
end

-- Comparison with your average ------------------------------------
-- Means over the raids in `list` other than the one with id `exceptId`,
-- each only from raids that have the value (accuracy: raids with shots).
-- nil below COMPARE_MIN raids, so a few early raids give no arrows.
history.COMPARE_MIN = 3
function history.averages(list, exceptId)
    local sums, counts, raids = {}, {}, 0
    local function add(key, value)
        if type(value) == "number" then
            sums[key], counts[key] = (sums[key] or 0) + value, (counts[key] or 0) + 1
        end
    end
    for _, raid in ipairs(list or {}) do
        if (exceptId == nil or raid.id ~= exceptId) and raid.outcome ~= "unfinished" then
            raids = raids + 1
            add("kills", raid.kills)
            if (raid.shots or 0) > 0 then add("accuracy", raid.accuracy) end
            if not raid.hitsUnknown then add("headshots", raid.headshots) end
            add("longestKill", raid.longestKill)
            add("loot", raid.loot)
            if (raid.kills or 0) > 0 and not raid.hitsUnknown then add("hitsPerKill", (raid.hits or 0) / raid.kills) end
            add("damageTaken", raid.damageTaken)
        end
    end
    if raids < history.COMPARE_MIN then return nil end
    local out = { raids = raids }
    for key, sum in pairs(sums) do
        if counts[key] >= history.COMPARE_MIN then out[key] = sum / counts[key] end
    end
    return out
end

-- Above or below the average by more than 10 % (and more than `slack`,
-- for small counts): { up = bool, good = bool }, else nil (about average)
function history.trend(value, average, higherIsBetter, slack)
    if type(value) ~= "number" or type(average) ~= "number" then return nil end
    local difference = value - average
    -- near the average: a flat mark, so you see it was compared
    if math.abs(difference) <= math.max(math.abs(average) * 0.1, slack or 0) then return { flat = true } end
    local up = difference > 0
    return { up = up, good = up == (higherIsBetter ~= false) }
end

history.seconds = seconds
-- Kill distances of all raids as a histogram with a step that fits the data:
-- the smallest of STEPS that gives at most MAX_BINS columns up to the
-- farthest kill. A few far kills (beyond 1.5 times the 95th percentile, with
-- at least 10 kills) share one last column "from +", so they do not stretch
-- the chart. Step and columns always come from all kills, so the axis stays
-- when maps are switched off; `hidden` (map key -> true) only removes kills
-- from the counts and the median. Raids without a recorded map (before
-- 0.9) have the map key "?". Returns nil without kills, else
-- { step, bins = { { from, to, count } }, overflow = { from, count } or nil,
--   median (nil if nothing is shown), total (shown kills),
--   maps = { { key, kills } } by kills, most first }
-- 50 columns: narrow columns, 5 m steps up to 245 m
local STEPS, MAX_BINS = { 5, 10, 20, 25, 50, 100, 250 }, 50
local function median(sorted)
    local n = #sorted
    if n == 0 then return nil end
    return n % 2 == 1 and sorted[(n + 1) / 2] or (sorted[n / 2] + sorted[n / 2 + 1]) / 2
end

-- range: { from, to } or { from } zooms on the kills in it,
-- with finer steps (down to 1 m); the axis then starts at `from`
local ZOOM_STEPS = { 1, 2, 5, 10, 20, 25, 50, 100, 250 }
function history.killDistances(list, hidden, range)
    hidden = hidden or {}
    local function within(d) return not range or (d >= range.from and (not range.to or d < range.to)) end
    local all, shown, perMap, refs = {}, {}, {}, {}
    for raidIndex, raid in ipairs(list or {}) do
        local key = raid.map or "?"
        for killIndex, kill in ipairs(raid.killList or {}) do
            if type(kill.distance) == "number" and within(kill.distance) then
                all[#all + 1] = kill.distance
                perMap[key] = (perMap[key] or 0) + 1
                if not hidden[key] then
                    shown[#shown + 1] = kill.distance
                    -- which kill it is, for the list under a clicked column
                    refs[#refs + 1] = { distance = kill.distance, raid = raidIndex, kill = killIndex }
                end
            end
        end
    end
    local n = #all
    if n == 0 then return nil end
    table.sort(all)
    table.sort(shown)
    local base = range and range.from or 0
    local limit = (range and range.to) and (range.to - base - 1e-6) or (all[n] - base)
    local p95 = all[math.max(1, math.ceil(n * 0.95))] - base
    local capped = not (range and range.to) and n >= 10 and limit > p95 * 1.5
    if capped then limit = p95 * 1.5 end
    local steps = range and ZOOM_STEPS or STEPS
    local step = steps[#steps]
    for _, candidate in ipairs(steps) do
        if math.floor(limit / candidate) + 1 <= MAX_BINS then
            step = candidate
            break
        end
    end
    local count = math.floor(limit / step) + 1
    local bins = {}
    for index = 1, count do bins[index] = { from = base + (index - 1) * step, to = base + index * step, count = 0, kills = {} } end
    -- the overflow column exists if any kill is beyond the bins, shown or not
    local overflow = (capped and all[n] >= base + count * step) and { from = base + count * step, count = 0, kills = {} } or nil
    for _, ref in ipairs(refs) do
        local index = math.floor((ref.distance - base) / step) + 1
        local bin = index <= count and bins[index] or overflow or bins[count]
        bin.count = bin.count + 1
        bin.kills[#bin.kills + 1] = ref
    end
    local maps = {}
    for key, kills in pairs(perMap) do maps[#maps + 1] = { key = key, kills = kills } end
    table.sort(maps, function(x, y)
        if x.kills ~= y.kills then return x.kills > y.kills end
        return x.key < y.key
    end)
    return { step = step, bins = bins, overflow = overflow, median = median(shown), total = #shown, maps = maps,
        from = base }
end

return history
