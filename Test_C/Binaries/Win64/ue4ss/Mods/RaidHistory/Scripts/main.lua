-- IRR Raid History. GPL-3.0-or-later, with an additional permission for the
-- developers of Incursion: Red River: see LICENSE and LICENSE-EXCEPTION.md.
--[[
IRR Raid History for Incursion: Red River

Records every hit, shot and death of a raid. Shows a strip on the game's raid
summary (body maps of hits taken and dealt, damage, healing, accuracy, longest
kill) and stats pages in the Intel Center (raid list, overall,
weapons).

Files:
  main.lua    recording, raid detection, keys (this file)
  report.lua  turns the recorded events into the report numbers
  ui.lua      builds the strip on the raid summary
  texts.lua   English and German texts
  records.lua personal bests (records.json)
  history.lua one entry per raid and totals (history.json)
  stats_ui.lua the stats pages in the Intel Center
  raidmap.lua the replay on the map
  bright.lua   corrects the brightness of the weapon photos
  gearview.lua Loadout and Loot & Lost, gear_icons.lua icons with names of their own
  triggers.lua the game's signals for a changed inventory and a new item picture
  photos.lua  saves the weapon photos of the open inventory
  avatars.lua saves the Steam pictures of the group, for the Raid List
  missions.lua mission and objective states before and after a raid
  search.lua  the mission search on Overall
  silhouette.lua the soldier of the body maps (images/)
  prices.lua  sell values of items (vendor table)
  resources.lua resources collected in a raid
  running.lua the raid in progress, kept against a crash
  coop.lua    the other players of a co-op raid
  hits.lua    hits the game does not tell: of a guest, and of two bullets at once
  json.lua    JSON reader

Sources, taken from the game's usmap:
  SimpleGameplayAttribute_Health   LastDamageData, LastInstigatedDamageData,
                                   DeathData, bIsDead
  IRRDamageData                    DamageInstigator, DamageCauser,
                                   DamageItemDefinition, AmmoItemDefinition,
                                   ImpactLocation, DamageInstigatorLocation,
                                   ImpactBoneName, ImpactBodyPart, DamageTime,
                                   Damage
  W_IRR_RaidSummary_C              Kills, LootValue, RaidTime, Eliminator, bone,
                                   W_IRR_RaidSummaryItem ... _6

Output:
  UE4SS.log, lines starting with [RaidHistory]
  raid-YYYYMMDD-HHMMSS.json in this mod's folder, one file per raid
  history.json, records.json in this mod's folder

Keys:
  Left, Right  switch the pages of STATS in the Intel Center
  SPACE     starts or pauses the replay of the raid map
  Backspace, mouse back: one step back within STATS
  Enter     in the mission search: turns the text into a filter
  ESC       leaves the search field
]]

local UEHelpers = require("UEHelpers")

local MOD = "RaidHistory"
local VERSION = "1.1.1"

local POLL_MS = 100         -- how often the health attributes are read
local REFRESH_MS = 2000     -- how often new attributes and raids are looked for
local SUMMARY_POLL_MS = 200 -- how often the raid summary is looked for
local SUMMARY_READ_MS = 2000 -- the game's summary values are read this long after it opened
local SETTLE_MS = 500       -- wait after a map change before the summary is looked for
local STATS_POLL_MS = 400   -- how often the Intel Center is looked for, outside raids only

-- Loop time in milliseconds. os.clock() is CPU time of the whole game process
-- and runs faster than real time, so it must not be used for waiting.
local nowMs = 0
local lastPlayerHitMs -- when the local player was last hit (bleeding check)

-- EIRRBodyPart, in enum order
local BODY_PARTS = {
    [0] = "Head", "Thorax", "Stomach", "RightArm", "LeftArm",
    "RightLeg", "LeftLeg", "RightFoot", "LeftFoot",
}

local SUMMARY_FIELDS = {
    "Kills", "LootValue", "RaidTime", "Eliminator", "bone",
    "CompletedTasks", "CompletedOperations", "OperationSuccess", "Weapon",
}

------------------------------------------------------------------------------
-- Small helpers. Every engine access is wrapped, a failed read returns nil.
------------------------------------------------------------------------------

local modDir = debug.getinfo(1, "S").source:match("^@(.*[/\\])Scripts[/\\]") or ""

local function log(message)
    print("[" .. MOD .. "] " .. message .. "\n")
end

local function try(fn)
    local ok, value = pcall(fn)
    if ok then return value end
end

local function valid(object)
    return object ~= nil and try(function() return object:IsValid() end) == true
end

local function field(object, key)
    if object == nil then return nil end
    return try(function() return object[key] end)
end

local function fullName(object)
    if not valid(object) then return nil end
    return try(function() return object:GetFullName() end)
end

-- "BP_Enemy_C /Game/Maps/Quarry.Quarry:PersistentLevel.BP_Enemy_C_123" -> "BP_Enemy_C_123"
local function shortName(object)
    local name = fullName(object)
    return name and name:match("([^%.:/ ]+)$")
end

local function className(object)
    if not valid(object) then return nil end
    return try(function() return object:GetClass():GetFName():ToString() end)
end

local function nameText(value)
    if value == nil then return nil end
    return try(function() return value:ToString() end) or tostring(value)
end

local function widgetText(widget)
    return try(function() return widget:GetText():ToString() end)
end

local function address(object)
    if not valid(object) then return nil end
    return try(function() return object:GetAddress() end)
end

local function round(value, digits)
    if type(value) ~= "number" then return nil end
    local factor = 10 ^ (digits or 0)
    return math.floor(value * factor + 0.5) / factor
end

------------------------------------------------------------------------------
-- Report modules
------------------------------------------------------------------------------

local scriptDir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
local report = dofile(scriptDir .. "report.lua")
local silhouette = dofile(scriptDir .. "silhouette.lua")({ log = log, try = try, valid = valid, dir = modDir .. "images/" })
local ui = dofile(scriptDir .. "ui.lua")({ log = log, try = try, valid = valid, className = className, silhouette = silhouette })
local textsFor = dofile(scriptDir .. "texts.lua")
local records = dofile(scriptDir .. "records.lua")
local history = dofile(scriptDir .. "history.lua")
local raidmap = dofile(scriptDir .. "raidmap.lua")({ log = log, try = try, valid = valid })
raidmap.realEffect = report.realEffect
raidmap.boss = report.boss
raidmap.noKiller, ui.noKiller = report.noKiller, report.noKiller
local gearview = dofile(scriptDir .. "gearview.lua")({ log = log, try = try, valid = valid, dir = modDir, scripts = scriptDir, field = field })
gearview.box = dofile(scriptDir .. "bright.lua").box
local statsUi = dofile(scriptDir .. "stats_ui.lua")({ log = log, try = try, valid = valid, className = className,
    silhouette = silhouette, raidmap = raidmap, gearview = gearview, search = dofile(scriptDir .. "search.lua") })
ui.resources = dofile(scriptDir .. "resources.lua")({ log = log, try = try, valid = valid, field = field,
    pawn = function()
        local controller = try(function() return UEHelpers.GetPlayerController() end)
        return valid(controller) and field(controller, "Pawn") or nil
    end })
statsUi.resources, statsUi.noKiller, statsUi.sideName = ui.resources, report.noKiller, report.sideName
local decodeJson = dofile(scriptDir .. "json.lua")
local missions = dofile(scriptDir .. "missions.lua")({ log = log, try = try, valid = valid })

local function gameLanguage()
    return try(function()
        local library = StaticFindObject("/Script/Engine.Default__KismetInternationalizationLibrary")
        return library:GetCurrentLanguage():ToString()
    end)
end

------------------------------------------------------------------------------
-- Who is the local player?
------------------------------------------------------------------------------

-- kept for one poll (100 ms). Asking for the player's
-- controller searches all controllers; isLocal ran it for every shot of every
-- AI and every probed object. Only addresses are kept, never the objects.
local localCache, localCacheAt
local function localAddresses()
    if localCache and localCacheAt == nowMs then return localCache end
    local result = {}
    local controller = try(function() return UEHelpers.GetPlayerController() end)
    if valid(controller) then
        result[address(controller)] = true
        local pawn = field(controller, "Pawn")
        if valid(pawn) then result[address(pawn)] = true end
    end
    localCache, localCacheAt = result, nowMs
    return result
end

local function isLocal(object)
    local key = address(object)
    return key ~= nil and localAddresses()[key] == true
end

------------------------------------------------------------------------------
-- IRRDamageData -> plain Lua table
------------------------------------------------------------------------------

-- The character's faction as the game tags it (IRRBaseCharacter.Faction, a
-- GameplayTag), e.g. for enemies of the plain BP_IRR_AI_BaseCharacter_C class
-- that have no faction in their class name: bosses, spies, other targets
local function factionTag(character)
    local tag = try(function() return character.Faction.TagName:ToString() end)
    if type(tag) == "string" and tag ~= "" and tag ~= "None" then return tag end
    return nil
end

-- What the game's AI knows about an enemy (IRRAIBaseCharacter.AICharacterInfo,
-- three FNames): allegiance (its real side, also for the plain
-- BP_IRR_AI_BaseCharacter_C of convoys and airdrops), bot type and role.
-- Read once when a character is first seen, and for the player's attacker.
local function aiInfo(character)
    local info, any = {}, false
    for key, name in pairs({ allegiance = "Allegiance", bot = "BotTypeId", role = "RoleId" }) do
        local value = try(function() return character.AICharacterInfo[name]:ToString() end)
        if type(value) == "string" and value ~= "" and value ~= "None" then info[key], any = value, true end
    end
    if not any then return nil end
    return info
end

local function readDamage(data)
    local time = field(data, "DamageTime")
    if type(time) ~= "number" then return nil end

    local distance = try(function()
        local from, to = data.DamageInstigatorLocation, data.ImpactLocation
        local dx, dy, dz = from.X - to.X, from.Y - to.Y, from.Z - to.Z
        return math.sqrt(dx * dx + dy * dy + dz * dz) / 100 -- Unreal units are cm
    end)
    local part = field(data, "ImpactBodyPart")
    local instigator = field(data, "DamageInstigator")
    -- where the hit landed and where the shooter
    -- stood, in metres, for the raid map
    local function metresAt(key)
        return try(function()
            local v = data[key]
            return { round(v.X / 100, 1), round(v.Y / 100, 1), round(v.Z / 100, 1) }
        end)
    end

    return {
        time = round(time, 3),
        damage = round(field(data, "Damage"), 2),
        bodyPart = BODY_PARTS[part] or tostring(part),
        bone = nameText(field(data, "ImpactBoneName")),
        distance = round(distance, 1),
        instigator = shortName(instigator),
        instigatorClass = className(instigator),
        instigatorIsLocal = isLocal(instigator),
        causer = shortName(field(data, "DamageCauser")),
        weapon = shortName(field(data, "DamageItemDefinition")),
        ammo = shortName(field(data, "AmmoItemDefinition")),
        damageType = shortName(field(data, "DamageType")),
        at = metresAt("ImpactLocation"), -- 0,0,0 for a fall
        from = metresAt("DamageInstigatorLocation"),
    }
end

------------------------------------------------------------------------------
-- Raid state
------------------------------------------------------------------------------

local raid          -- the current or last raid; it stays after the raid for the mission checks
local inRaid = false -- an in-raid game state exists; the Intel Center is not looked for then
-- Only a running raid takes values: `raid` stays set in the hideout,
-- and walking, healing and shooting there ran into the last raid
local function recording() return raid ~= nil and inRaid and not raid.reportShown end
local tracked = {}  -- health attributes by address
local playerHealth  -- the local player's health at the last poll (effect states)
-- armour reading, see sampleArmor
local equipment          -- the local player's equipment component
local armorCheckAt       -- os.time() of the next armour read after a hit
local armorTries = 0     -- reads at the raid start without a result
local armorPlaces = {}   -- uid -> where the worn piece lives in its inventory
local gameState     -- address of the in-raid game state

local hideoutMissions -- latest mission states seen in the hideout
-- objective states seen in the hideout (id -> state),
-- and the mission states of this hideout visit, to find missions that are
-- completed in the hideout itself (turning in items)
local hideoutObjectives
local hideoutBaseline
local objectivesBefore -- objective states when the raid started (kept out of the raid file)

local function newRaid()
    raid = {
        mod = MOD .. " " .. VERSION,
        startedAt = os.time(),
        startClock = os.time(),
        map = try(function() return UEHelpers.GetWorld():GetFName():ToString() end),
        events = {},
        shots = {},      -- shots per weapon actor
        shotCount = 0,
        healed = 0,      -- health points the local player got back
        ammo = {},       -- shots per ammunition type
        distance = 0,    -- metres the local player moved
        summary = nil,
        saved = false,
        -- mission states in the hideout before the raid (uid -> state), see missions.lua
        missionsBefore = hideoutMissions,
        missionsDone = {}, missionsFailed = {},
    }
    hideoutBaseline, objectivesBefore = nil, hideoutObjectives
    tracked = {}
    playerHealth = nil
    equipment, armorCheckAt, armorTries = nil, nil, 0
    armorPlaces = {}
    log("Raid started")
end

local function addEvent(kind, owner, damage, extra)
    if not raid then return end
    local event = {
        kind = kind,
        target = owner.name,
        targetClass = owner.class,
        targetFaction = owner.factionTag,
        targetAi = owner.ai,
        targetIsLocal = owner.isLocal,
        clock = os.time(),
        damage = damage,
    }
    for key, value in pairs(extra or {}) do event[key] = value end
    raid.events[#raid.events + 1] = event
end

------------------------------------------------------------------------------
-- JSON output
------------------------------------------------------------------------------

local function json(value, indent)
    indent = indent or ""
    local kind = type(value)
    if kind == "nil" then return "null" end
    if kind == "number" and (value ~= value or value == math.huge or value == -math.huge) then return "null" end -- no JSON numbers
    if kind == "boolean" or kind == "number" then return tostring(value) end
    -- a game object (userdata) in the raid made "#value" throw and
    -- lost a whole raid; anything that is not plain data is written as text.
    if kind ~= "string" and kind ~= "table" then value, kind = tostring(value), "string" end
    if kind == "string" then
        if not value:find('[%c"\\]') then return '"' .. value .. '"' end
        return '"' .. value:gsub('[%c"\\]', function(c)
            return string.format("\\u%04x", c:byte())
        end) .. '"'
    end
    local inner = indent .. "  "
    local parts = {}
    if #value > 0 then
        for _, item in ipairs(value) do parts[#parts + 1] = inner .. json(item, inner) end
        return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
    end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    for _, key in ipairs(keys) do
        parts[#parts + 1] = inner .. json(key) .. ": " .. json(value[key], inner)
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

local updateHistory -- defined below saveRaid

-- Writes a whole file through a temporary file: a crash while
-- writing leaves the old file or the finished .tmp, never half a file.
-- Windows cannot rename onto an existing file, so the old one goes first;
-- readJson below takes the .tmp when the file itself is missing.
local function writeAtomic(path, content)
    local temp = path .. ".tmp"
    local file, problem = io.open(temp, "w")
    if not file then return false, tostring(problem) end
    local written, writeProblem = file:write(content)
    local closed, closeProblem = file:close()
    if not written or not closed then
        os.remove(temp)
        return false, tostring(writeProblem or closeProblem)
    end
    os.remove(path)
    local moved, moveProblem = os.rename(temp, path)
    if not moved then return false, tostring(moveProblem) end
    return true
end

-- Reads a JSON file: value and "ok", or nil and "missing" or "corrupt"
local function readJson(path)
    local file = io.open(path, "r")
    if not file then
        -- a crash between removing the old file and renaming the new one
        local temp = io.open(path .. ".tmp", "r")
        if not temp then return nil, "missing" end
        temp:close()
        os.rename(path .. ".tmp", path)
        file = io.open(path, "r")
        if not file then return nil, "missing" end
    end
    local ok, value = pcall(decodeJson, file:read("a"))
    file:close()
    if ok and value ~= nil then return value, "ok" end
    return nil, "corrupt"
end

-- Work that may wait a frame: the raid summary stood still for
-- 0.28 s because everything ran in the frame it appeared in. One step runs per
-- frame; a step that returns true goes on in the next. Steps that write files
-- are marked `must` and run at once when the map changes.
local later = { steps = {} }
function later.add(name, run, must) later.steps[#later.steps + 1] = { name = name, run = run, must = must } end
function later.run(step)
    local ok, again = pcall(step.run)
    if not ok then log("Summary step failed (" .. step.name .. "): " .. tostring(again)) end
    return ok and again == true
end
function later.frame()
    local step = later.steps[1]
    if not step then return end
    if not later.run(step) then table.remove(later.steps, 1) end
end
function later.flush()
    while #later.steps > 0 do -- saving the raid adds the history as a step
        local step = table.remove(later.steps, 1)
        if step.must then for _ = 1, 10000 do if not later.run(step) then break end end end
    end
end

-- `spread`: the history is updated in the next frames (raid summary)
later.running = dofile(scriptDir .. "running.lua")({ json = json, writeAtomic = writeAtomic, readJson = readJson,
    path = modDir .. "raid-running.json", log = log })
-- the Steam pictures of the players, for the Raid List
later.bright = dofile(scriptDir .. "bright.lua")
later.avatars = dofile(scriptDir .. "avatars.lua")({ log = log, try = try, valid = valid, field = field, dir = modDir,
    opaque = later.bright.opaque,
    context = function() return try(function() return UEHelpers.GetPlayerController() end) end })
statsUi.avatars = later.avatars
later.coop = dofile(scriptDir .. "coop.lua")({ log = log, try = try, valid = valid, field = field, address = address,
    shortName = shortName, round = round })
later.hits = dofile(scriptDir .. "hits.lua")({ log = log, try = try, valid = valid, field = field, shortName = shortName,
    className = className, round = round, recording = recording, isLocal = isLocal, isMate = later.coop.isMate,
    now = function() return nowMs end, addHit = function(entry, damage) addEvent("hit", entry, damage) end,
    pawn = function() return try(function() return UEHelpers.GetPlayerController().Pawn end) end })

local function saveRaid(reason, spread)
    if not raid then return end
    raid.savedBecause = reason
    local path = modDir .. os.date("raid-%Y%m%d-%H%M%S.json", raid.startedAt)
    local written, problem = writeAtomic(path, json(raid) .. "\n")
    if not written then
        log("Could not write " .. path:match("[^/\\]+$") .. ": " .. tostring(problem))
        return
    end
    raid.saved = true
    log("Saved " .. #raid.events .. " events to " .. path:match("[^/\\]+$") .. " (" .. reason .. ")")
    if spread then
        local record = raid
        -- written in pieces, a few raids per frame
        local goOn
        later.add("history file", function()
            if goOn then return goOn() end
            goOn = later.historyWriter(record)
            return true
        end, true)
        return
    end
    local updated, problem2 = pcall(function() updateHistory(raid) end)
    if not updated then log("History not updated: " .. tostring(problem2)) end
end

------------------------------------------------------------------------------
-- history.json: one compact entry per raid for the Intel Center stats
------------------------------------------------------------------------------

local historyPath = modDir .. "history.json"

-- The list and "ok", "missing" or "corrupt". A broken file is kept under
-- another name, so it is not overwritten by the next raid and the
-- raid files it lists can still be found.
local function readHistory()
    local list, status = readJson(historyPath)
    if status == "ok" and type(list) == "table" then return list, "ok" end
    if status == "corrupt" or status == "ok" then
        local kept = modDir .. os.date("history-corrupt-%Y%m%d-%H%M%S.json")
        os.rename(historyPath, kept)
        log("history.json unreadable, kept as " .. kept:match("[^/\\]+$") .. ", starting a new history")
        return {}, "corrupt"
    end
    return {}, "missing"
end

later.read = readHistory -- saveRaid stands above it

local function writeHistory(list)
    later.preloaded = nil
    local ok, problem = writeAtomic(historyPath, json(list) .. "\n")
    if not ok then log("Could not write history.json: " .. tostring(problem)) end
    return ok, problem
end

-- `later.list`: the history as read a moment ago for the summary
updateHistory = function(record)
    local list = later.list or readHistory()
    later.list = nil
    if writeHistory(history.upsert(list, history.summarize(record, report.build(record)))) and (record ~= raid or not inRaid or raid.reportShown) then
        later.running.forget()
    end
end

-- the history for the raid summary is read when the raid starts, while
-- the map is still coming up, and kept until it is written elsewhere
function later.take()
    local list = later.preloaded or readHistory()
    return list
end
function later.historyWriter(record)
    local list = history.upsert(later.take(), history.summarize(record, report.build(record)))
    later.list, later.preloaded = nil, list
    local parts, index = {}, 1
    return function()
        for _ = 1, 6 do
            if index > #list then break end
            parts[index], index = "  " .. json(list[index], "  "), index + 1
        end
        if index <= #list then return true end
        local ok, problem = writeAtomic(historyPath, "[\n" .. table.concat(parts, ",\n") .. "\n]\n")
        if ok then later.running.forget() else log("Could not write history.json: " .. tostring(problem)) end
        return false
    end
end

-- When the mod loads: a raid the game did not get to finish
function later.recover()
    local record = later.running.recover()
    if not record then return end
    local path = modDir .. os.date("raid-%Y%m%d-%H%M%S.json", record.startedAt)
    local whole = readJson(path) -- saved, but the crash came before the history
    if type(whole) == "table" then
        record = whole
    else
        local ok, problem = writeAtomic(path, json(record) .. "\n")
        if not ok then log("Unfinished raid not saved: " .. tostring(problem)) return end
    end
    updateHistory(record)
    log(string.format("Raid of %s recovered%s: %d events", os.date("%Y-%m-%d %H:%M", record.startedAt),
        record.unfinished and " (unfinished)" or "", #(record.events or {})))
end

-- Since 0.13.1 every kill keeps its hits per body zone (the body map of a
-- selected kill), since 0.14.2 the player's death too (the killer's hits).
-- Older entries are built again from their raid files, once.
local function needsUpgrade(entry)
    if (entry.rev or 0) < history.REVISION then return true end -- a newer evaluation
    local kills = entry.killList or {}
    if #kills > 0 and kills[1].zones == nil then return true end
    return entry.death ~= nil and entry.death.zones == nil
end

local function upgradeHistory()
    local list = readHistory()
    local upgraded = 0
    for index, entry in ipairs(list) do
        if entry.id and needsUpgrade(entry) then
            local file = io.open(modDir .. os.date("raid-%Y%m%d-%H%M%S.json", entry.id), "r")
            if file then
                local ok, record = pcall(decodeJson, file:read("a"))
                file:close()
                local built, fresh = false, nil
                if ok and type(record) == "table" then
                    built, fresh = pcall(function() return history.summarize(record, report.build(record)) end)
                end
                if built and type(fresh) == "table" then
                    list[index] = fresh
                    upgraded = upgraded + 1
                end
            end
        end
    end
    if upgraded > 0 then
        writeHistory(list)
        log("History: " .. upgraded .. " raids rebuilt from their raid files")
    end
end

local function readRecords()
    local bests = readJson(modDir .. "records.json")
    return type(bests) == "table" and bests or {}
end

------------------------------------------------------------------------------
-- Export, import and reset
-- An export is one file in the mod folder with every raid file and every
-- history entry. exports.json lists the exports
-- the mod wrote; a file named import.json is offered as well.
------------------------------------------------------------------------------

local EXPORT_FORMAT = "irr-raid-history-export"
local exportsPath = modDir .. "exports.json"

local function raidPath(id) return modDir .. os.date("raid-%Y%m%d-%H%M%S.json", id) end

local function readJsonFile(path)
    local value = readJson(path)
    return value
end

local function writeJsonFile(path, value) return writeAtomic(path, json(value) .. "\n") end
-- what the raid map keeps over restarts: its legend open or not, the event kinds hidden
raidmap.settings = {
    read = function() return readJson(modDir .. "settings.json") end,
    write = function(value) return writeJsonFile(modDir .. "settings.json", value) end,
}

local function fileSize(path)
    local file = io.open(path, "rb")
    if not file then return 0 end
    local size = file:seek("end") or 0
    file:close()
    return size
end

local function exists(path)
    local file = io.open(path, "r")
    if file then file:close() return true end
    return false
end

local function readExports()
    local list = readJsonFile(exportsPath)
    return type(list) == "table" and list or {}
end

-- One file with every history entry and every raid file (format 2, 0.25.3:
-- the entries of raids with a file as well, so a raid the evaluation can no
-- longer read is not lost on the way back). Returns ok, name, count.
local function exportAll(prefix)
    local list, status = readHistory()
    if status == "corrupt" then return false, "history.json was unreadable" end
    local raids = {}
    for _, entry in ipairs(list) do
        local record = entry.id and readJsonFile(raidPath(entry.id))
        if type(record) == "table" then raids[#raids + 1] = record end
    end
    local stem = os.date((prefix or "export") .. "-%Y%m%d-%H%M%S")
    local name, counter = stem .. ".json", 1
    while exists(modDir .. name) do -- two in one second
        counter = counter + 1
        name = stem .. "-" .. counter .. ".json"
    end
    local ok, problem = writeJsonFile(modDir .. name, { format = EXPORT_FORMAT, version = 2, mod = VERSION,
        exported = os.time(), raids = raids, entries = list,
        hideout = readJsonFile(modDir .. "hideout.json") }) -- missions done in the hideout
    if not ok then
        log("Export failed: " .. tostring(problem))
        return false, problem
    end
    local exports = readExports()
    exports[#exports + 1] = { name = name, raids = #list, exported = os.time(), kind = prefix or "export" }
    writeJsonFile(exportsPath, exports)
    log("Exported " .. #list .. " raids (" .. #raids .. " raid files) to " .. name)
    return true, name, #list
end

-- A backup that was read back and holds every raid, or nil and the reason
-- (nothing is deleted on a short or unreadable backup)
local function verifiedBackup()
    local ok, name, count = exportAll("backup")
    if not ok then return nil, name end
    local back = readJsonFile(modDir .. name)
    if type(back) ~= "table" or #(back.entries or {}) ~= count
        or (exists(modDir .. "hideout.json") and type(back.hideout) ~= "table") then
        log("Backup " .. name .. " incomplete, nothing deleted")
        return nil, "backup incomplete"
    end
    return name
end

-- Personal bests again from the history (after an import or a reset)
local function rebuildRecords(list)
    local bests
    for _, entry in ipairs(list) do
        local kills = {}
        for index = 1, entry.kills or 0 do kills[index] = true end
        bests = records.compare(bests, { longestKill = entry.longestKill, kills = kills,
            hits = entry.hits, shots = entry.shots or 0, accuracy = entry.accuracy })
    end
    if bests then writeJsonFile(modDir .. "records.json", bests) else os.remove(modDir .. "records.json") end
end

local function deleteAll(list)
    local removed = 0
    for _, entry in ipairs(list) do
        if entry.id and os.remove(raidPath(entry.id)) then removed = removed + 1 end
    end
    os.remove(historyPath)
    os.remove(modDir .. "records.json")
    os.remove(modDir .. "hideout.json")
    return removed
end

-- The raids of an export file: { id, entry, record } each, checked before
-- anything is changed. Entries come from the evaluation of the raid file,
-- else from the entry saved with it.
local function bundleRaids(bundle)
    local saved = {}
    for _, entry in ipairs(bundle.entries or {}) do
        if type(entry) == "table" and type(entry.id) == "number" then saved[entry.id] = entry end
    end
    local out, used, skipped = {}, {}, 0
    for _, record in ipairs(bundle.raids or {}) do
        local id = type(record) == "table" and record.startedAt
        if type(id) == "number" and not used[id] then
            local built, entry = pcall(function() return history.summarize(record, report.build(record)) end)
            if not (built and type(entry) == "table") then entry = saved[id] end
            if entry then
                out[#out + 1] = { id = id, entry = entry, record = record }
                used[id] = true
            else
                skipped = skipped + 1
            end
        else
            skipped = skipped + 1
        end
    end
    for id, entry in pairs(saved) do
        if not used[id] then
            out[#out + 1] = { id = id, entry = entry }
            used[id] = true
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out, skipped
end

local storage = {}

local sizes = {} -- raid file sizes by id: a raid file does not change once the raid is over
function storage.summary()
    local list = readHistory()
    local bytes = fileSize(historyPath)
    for _, entry in ipairs(list) do
        if entry.id then
            sizes[entry.id] = sizes[entry.id] or fileSize(raidPath(entry.id))
            bytes = bytes + sizes[entry.id]
        end
    end
    return { raids = #list, first = list[1] and list[1].date, last = list[#list] and list[#list].date, bytes = bytes }
end

function storage.export() return exportAll("export") end

-- Files that can be imported: the mod's exports that still exist, newest first, and import.json
function storage.files()
    local out = {}
    local exports = readExports()
    for index = #exports, 1, -1 do
        local entry = exports[index]
        if type(entry) == "table" and entry.name and exists(modDir .. entry.name) then
            out[#out + 1] = { name = entry.name, raids = entry.raids, exported = entry.exported, kind = entry.kind }
        end
    end
    if exists(modDir .. "import.json") then out[#out + 1] = { name = "import.json", kind = "import" } end
    return out
end

-- Deletes an export, a backup or import.json; only names the Data
-- page lists. Returns true, or false and the reason.
function storage.delete(name)
    local listed = false
    for _, file in ipairs(storage.files()) do if file.name == name then listed = true end end
    if not listed then return false, "not an export of this mod" end
    local removed, problem = os.remove(modDir .. name)
    if not removed then return false, tostring(problem) end
    local kept = {}
    for _, entry in ipairs(readExports()) do
        if type(entry) == "table" and entry.name ~= name and entry.name and exists(modDir .. entry.name) then
            kept[#kept + 1] = entry
        end
    end
    writeJsonFile(exportsPath, kept)
    log("Deleted " .. name)
    return true
end

-- mode "merge": raids not there yet are added; "replace": a backup first, then only the file's raids
function storage.import(name, mode)
    if type(name) ~= "string" or name:find("[/\\]") or not name:match("%.json$") then return false, "bad name" end
    local bundle = readJsonFile(modDir .. name)
    if type(bundle) ~= "table" or bundle.format ~= EXPORT_FORMAT then return false, "not an export" end
    local incoming, skipped = bundleRaids(bundle)
    local list, status = readHistory()
    if status == "corrupt" then return false, "history.json was unreadable" end
    local backup
    if mode == "replace" then
        -- an empty file would only delete everything
        if #incoming == 0 then return false, "no raids in the file" end
        if raid and not raid.saved then
            pcall(saveRaid, "replace")
            list = readHistory()
        end
        local made, problem = verifiedBackup()
        if not made then return false, problem end
        backup = made
        deleteAll(list)
        list = {}
        raid = nil -- the last raid must not be written back
    end
    local have = {}
    for _, entry in ipairs(list) do if entry.id then have[entry.id] = true end end
    local added, failed = 0, 0
    for _, item in ipairs(incoming) do
        if item.record and not exists(raidPath(item.id)) then
            -- also a raid that is in the history but lost its file (merge)
            if not writeJsonFile(raidPath(item.id), item.record) then failed = failed + 1 end
        end
        if have[item.id] then
            skipped = skipped + 1
        else
            list = history.upsert(list, item.entry)
            have[item.id], added = true, added + 1
        end
    end
    local written, problem = writeHistory(list)
    if not written then
        return false, "history.json not written (" .. tostring(problem) .. ")" .. (backup and (", backup " .. backup) or "")
    end
    -- missions done in the hideout: those not there yet
    if type(bundle.hideout) == "table" and #bundle.hideout > 0 then
        local path = modDir .. "hideout.json"
        local done, known = readJsonFile(path), {}
        if type(done) ~= "table" then done = {} end
        local function key(item) return tostring(item.at) .. tostring(type(item.mission) == "table" and item.mission.title) end
        for _, item in ipairs(done) do known[key(item)] = true end
        for _, item in ipairs(bundle.hideout) do
            if type(item) == "table" and not known[key(item)] then done[#done + 1], known[key(item)] = item, true end
        end
        writeJsonFile(path, done)
    end
    sizes = {}
    rebuildRecords(list)
    log("Imported " .. name .. " (" .. tostring(mode) .. "): " .. added .. " added, " .. skipped .. " skipped" ..
        (failed > 0 and (", " .. failed .. " raid files not written") or "") .. (backup and (", backup " .. backup) or ""))
    return true, { added = added, skipped = skipped, backup = backup, raids = #list, failed = failed }
end

function storage.reset()
    -- a raid whose summary was never seen is saved first, so it is in the backup
    if raid and not raid.saved then pcall(saveRaid, "reset") end
    local list, status = readHistory()
    if status == "corrupt" then return false, "history.json was unreadable" end
    local backup, problem = verifiedBackup()
    if not backup then return false, problem end
    local removed = deleteAll(list)
    raid = nil -- the last raid must not be written back by the mission re-check
    sizes = {}
    log("Reset: " .. removed .. " raid files deleted, backup " .. backup)
    return true, backup
end

-- Only for tools/offline-test.lua, which sets RAIDHISTORY_TEST before loading the mod
if RAIDHISTORY_TEST then
    RAIDHISTORY_TEST.storage, RAIDHISTORY_TEST.encode = storage, json
    RAIDHISTORY_TEST.raid = function() return raid end
    RAIDHISTORY_TEST.recover = later.recover
    RAIDHISTORY_TEST.later = later
    RAIDHISTORY_TEST.ui, RAIDHISTORY_TEST.report, RAIDHISTORY_TEST.texts = ui, report, textsFor
end

local recordCache = {} -- the raid file last shown on the raid map
-- Everything the stats pages show
local function statsData()
    local list = readHistory()
    local hideoutDone = readJson(modDir .. "hideout.json")
    history.shareFull(list)
    local weapons, ammo, medical, armor = history.weapons(list)
    return { list = list, overall = history.overall(list), weapons = weapons, ammo = ammo, medical = medical, armor = armor, records = readRecords(),
        -- the kill distances, without the maps switched off on the chart
        killDistances = function(hidden, range) return history.killDistances(list, hidden, range) end,
        -- weapons and ammunition of some raids (Weapon Stats of the selected raid)
        weaponsOf = function(raids) return history.weapons(raids) end,
        -- when which personal best fell
        recordHistory = function(raids) return history.recordHistory(raids or list) end,
        -- totals of some raids: Overall without the maps switched off
        overallOf = function(raids) return history.overall(raids) end,
        -- your average without one raid, for the arrows in its detail
        averages = function(exceptId) return history.averages(list, exceptId) end,
        trend = history.trend, storage = storage,
        -- the whole raid file, for the raid map; the last one is kept
        raidRecord = function(id)
            if not id then return nil end
            if recordCache.id ~= id then recordCache.id, recordCache.record = id, readJson(raidPath(id)) end
            return recordCache.record
        end,
        -- missions completed in the hideout without a raid
        hideoutDone = type(hideoutDone) == "table" and hideoutDone or {} }
end

------------------------------------------------------------------------------
-- Health attributes: find them, then watch them
------------------------------------------------------------------------------

local actorClass

local function ownerOf(attribute)
    actorClass = actorClass or StaticFindObject("/Script/Engine.Actor")
    local object = attribute
    for _ = 1, 6 do
        object = try(function() return object:GetOuter() end)
        if not valid(object) then return nil end
        if try(function() return object:IsA(actorClass) end) then return object end
    end
end

-- Current health points of a health attribute (SimpleGameplayAttribute.CurrentData)
local function readHealth(attribute)
    local value = try(function() return attribute.CurrentData.BaseValue end)
    return type(value) == "number" and value or nil
end

local function refreshTracked()
    local all = FindAllOf("SimpleGameplayAttribute_Health")
    if not all then return end
    for _, attribute in ipairs(all) do
        local key = address(attribute)
        -- the name only for attributes not known yet
        if key and not tracked[key] and not (fullName(attribute) or ""):find("Default__", 1, true) then
            local owner = ownerOf(attribute)
            local last = readDamage(field(attribute, "LastDamageData"))
            do -- the damage is shown in percent of 100; does everyone have 100?
                local kind, most = className(owner) or "?", try(function() return attribute.CurrentData.MaxValue end)
                report.mostHealth = report.mostHealth or {}
                if type(most) == "number" and report.mostHealth[kind] ~= most then
                    report.mostHealth[kind] = most
                    log(string.format("Full health: %s %.0f (now %s)", kind, most, tostring(readHealth(attribute))))
                end
            end
            tracked[key] = {
                attribute = attribute,
                name = shortName(owner) or shortName(attribute),
                class = className(owner),
                factionTag = factionTag(owner),
                ai = aiInfo(owner),
                isLocal = isLocal(owner),
                lastTime = last and last.time,
                dead = field(attribute, "bIsDead") == true,
                health = readHealth(attribute),
            }
        end
    end
end

local function pollTracked()
    if not raid then return end
    for key, entry in pairs(tracked) do
        local attribute = entry.attribute
        if entry.finished then
            -- a dead bot stays dead: not read any more (0.25.2, the poll grew
            -- with every body in the raid, to 14 ms after 20 minutes)
        elseif not valid(attribute) then
            tracked[key] = nil
        else
            -- A new DamageTime means a new hit. Two hits in the same frame
            -- (shotgun pellets) would look like one.
            -- Only the time is read on every poll, the whole hit only when it changed.
            local damageData = field(attribute, "LastDamageData")
            local damageTime = field(damageData, "DamageTime")
            damageTime = type(damageTime) == "number" and round(damageTime, 3) or nil
            local taken = damageTime and damageTime ~= entry.lastTime and readDamage(damageData) or nil
            if taken and taken.time ~= entry.lastTime then
                entry.lastTime = taken.time
                -- the attacker's faction tag only for new hits on the player, not every poll
                if entry.isLocal then
                    local attacker = field(field(attribute, "LastDamageData"), "DamageInstigator")
                    taken.instigatorFaction = factionTag(attacker)
                    taken.instigatorAi = aiInfo(attacker)
                end
                later.hits.taken(entry, attribute, taken) -- hits this one has overwritten come first
                addEvent("hit", entry, taken)
                -- the armour is read again a second later: did a piece catch it?
                if entry.isLocal then armorCheckAt, lastPlayerHitMs = os.time() + 1, nowMs end
            end

            -- a bot's death comes with a hit; without one asked on every
            -- fifth poll only (the poll costs most where many bots are)
            entry.turn = (entry.turn or 0) + 1
            local dead = entry.dead
            local dying = not entry.dead and later.hits.watch(entry, attribute, taken)
            if entry.isLocal or entry.dead or taken or dying or entry.turn % 5 == 0 then dead = field(attribute, "bIsDead") == true end

            -- Healing: every rise of the local player's health while alive.
            -- A revive also raises health; it is a revive, not healing.
            if entry.isLocal then
                local health = readHealth(attribute)
                if health and entry.health and health > entry.health + 0.01 and not dead and not entry.dead then
                    local amount = health - entry.health
                    raid.healed = raid.healed + amount
                    -- one heal event per treatment: rises within 5 s add up
                    local last = raid.events[raid.lastHeal or 0]
                    if last and last.kind == "heal" and os.time() - last.until_ <= 5 then
                        last.amount, last.until_ = last.amount + amount, os.time()
                    else
                        raid.events[#raid.events + 1] = { kind = "heal", amount = amount, clock = os.time(), until_ = os.time() }
                        raid.lastHeal = #raid.events
                    end
                end
                -- a bleeding counts once health falls without a hit; the
                -- game makes Wounded objects also when its roll fails
                if health and entry.health and health < entry.health - 0.5 and not dead
                    and nowMs - (lastPlayerHitMs or -1e9) > 2000 then
                    for index = #raid.events, 1, -1 do
                        local event = raid.events[index]
                        if (event.clock or 0) < os.time() - 120 then break end
                        if event.kind == "effect" and event.effect == "Wounded" and not event.confirmed then
                            event.confirmed = true
                        end
                    end
                end
                entry.health = health
                playerHealth = health
            end

            if dead and not entry.dead then
                local death = readDamage(field(attribute, "DeathData"))
                if death and entry.isLocal then
                    local killer = field(field(attribute, "DeathData"), "DamageInstigator")
                    death.instigatorFaction = factionTag(killer)
                    death.instigatorAi = aiInfo(killer)
                end
                later.hits.death(entry, death) -- a guest: the last hit first
                addEvent("death", entry, death)
            elseif entry.dead and not dead then
                addEvent("revived", entry, nil, { revivedBy = shortName(field(attribute, "RevivedBy")) })
            end
            entry.dead = dead
            -- players (you, team mates) can be revived, bots cannot
            if dead and not entry.isLocal and not tostring(entry.class or ""):find("Player", 1, true) then
                entry.finished = true
            end
        end
    end
end

------------------------------------------------------------------------------
-- Items used, bleedings, fractures, terminals and the distance moved
------------------------------------------------------------------------------

-- SGA_UseMedic_C: every medical item (bandage, splint, injector, ...), its
-- item in the field Item; UseItem only covers keys, bombs and the like
local ABILITY_CLASSES = { "SimpleGameplayAbility_UseItem", "SimpleGameplayAbility_QuickHeal",
    "SGA_UseMedic_C", "SGA_UseMedic_Revive_Syringe_C" }
local EFFECT_CLASSES = { "SimpleGameplayEffect_Wounded", "SimpleGameplayEffect_Fractured" }

local abilities = {}  -- local player's item abilities by address: { object, kind, active }
local effects = {}    -- effects already counted, by address
local terminals = {}  -- terminal sessions by component address: { using = event } (no objects kept)
local terminalsFailed -- logged once
local effectChecks = {} -- address -> { event, due }: effects looked at again 3 s after they appeared

-- The game makes a bleeding and a fracture object on many hits
-- (BleedingChance, FractureChance), also when the roll fails. These fields,
-- at first sight and 3 s later, go into the raid file; a real one is `active`
-- (report.realEffect).
local function effectState(object)
    local function handle(name) return tostring((try(function() return object[name].Handle end))) end
    local function plain(name)  -- engine values come back as userdata
        local value = field(object, name)
        if value == nil or type(value) == "number" or type(value) == "boolean" then return value end
        return tostring((try(function() return value:ToString() end) or value))
    end
    local state = { valid = valid(object) == true, ability = valid(field(object, "AbilityComponent")) == true,
        tick = handle("TickTimerHandle"), timer = handle("DurationTimerHandle"),
        duration = plain("Duration"), part = plain("FracturedBodyPart"),
        severity = plain("ForcedSeverity"), health = playerHealth and math.floor(playerHealth + 0.5) or nil }
    -- every value of the effect (usmap)
    for _, name in ipairs({ "DurationMagnitude", "TickInterval", "EffectMagnitude", "BleedingChance", "LightBleedRate",
        "HeavyBleedRate", "HeavyWoundDamageThreshold", "FractureChance", "FractureDamageThreshold", "bIsHeavy",
        "StackingBehaviour" }) do
        local value = plain(name)
        if value ~= nil then state[name] = type(value) == "number" and round(value, 3) or value end
    end
    state.name = try(function() return object.Name:ToString() end)
    -- the tags the effect gives the character while it acts (a struct with an array of tags)
    try(function()
        local tags, names = object.GrantedGameplayTags.GameplayTags, {}
        for index = 1, math.min(tags:GetArrayNum(), 8) do names[#names + 1] = tags[index].TagName:ToString() end
        state.granted = table.concat(names, " ")
    end)
    -- is it among the effects the player's ability component runs? (objects, read by index)
    try(function()
        local component, own = object.AbilityComponent, address(object)
        local active = component.ActiveEffects
        local count = active:GetArrayNum()
        state.activeCount, state.active = count, false
        local names = {}
        for index = 1, math.min(count, 16) do
            local other = active[index]
            if address(other) == own then state.active = true end
            names[#names + 1] = (className(other) or "?"):gsub("^SimpleGameplayEffect_", "")
        end
        state.activeList = table.concat(names, " ")
    end)
    return state
end
local lastLocation    -- local pawn location at the last distance sample

local function ownerActor(object)
    local instigator = field(object, "Instigator")
    if valid(instigator) then return instigator end
    return ownerOf(object)
end

local function itemName(item)
    for _, candidate in ipairs({
        function() return item.ItemDefinition end,
        function() return item.ItemData.ItemDefinition end,
        function() return item end,
    }) do
        local name = shortName(try(candidate))
        if name then return name end
    end
end

local function refreshProbes()
    for _, kind in ipairs(ABILITY_CLASSES) do
        for _, object in ipairs(FindAllOf(kind) or {}) do
            local key = address(object)
            if key and not abilities[key] and not (fullName(object) or ""):find("Default__", 1, true)
                and isLocal(ownerActor(object)) then
                abilities[key] = { object = object, kind = kind, active = false }
            end
        end
    end
    -- an effect is never kept, only its address and name. The game frees
    -- it within seconds, reading a kept one crashed the raid of 2026-12-20 16:24.
    local present = {}
    for _, kind in ipairs(EFFECT_CLASSES) do
        for _, object in ipairs(FindAllOf(kind) or {}) do
            local key = address(object)
            local name = key and fullName(object) or ""
            if name ~= "" then present[key] = name end
            local check = effectChecks[key]
            if check and check.name == name and nowMs >= check.due then
                effectChecks[key] = nil
                local okState, later = pcall(effectState, object)
                check.event.check = okState and later or nil
            end
            if name ~= "" and effects[key] ~= name and not name:find("Default__", 1, true) then
                effects[key] = name
                local owner = ownerActor(object)
                if isLocal(owner) then
                    local part = field(object, "FracturedBodyPart")
                    raid.events[#raid.events + 1] = {
                        kind = "effect", effect = kind:gsub("^SimpleGameplayEffect_", ""),
                        heavy = field(object, "bIsHeavy") == true or nil,
                        bodyPart = type(part) == "number" and BODY_PARTS[part] or nil,
                        clock = os.time(),
                    }
                    local event = raid.events[#raid.events]
                    local okState, seen = pcall(effectState, object)
                    event.seen = okState and seen or nil
                    effectChecks[key] = { name = name, event = event, due = nowMs + 3000 }
                end
            end
        end
    end
    for key, check in pairs(effectChecks) do
        if present[key] ~= check.name then effectChecks[key] = nil end
    end
end

-- A terminal session of the local player: starts when the game names them its
-- InteractingActor. it goes on while the hack they started runs by
-- itself (the siren sounds, 5 minutes away from the terminal),
-- until the terminal is off or its hack over. A later visit belongs to it.
local function terminalHacking(component, hacker)
    if field(component, "bPowerOn") == false then return false end
    return valid(hacker) and isLocal(hacker) or field(component, "bHacking") == true or field(component, "Hacking?") == true
end
local function terminalPlace(component)
    return try(function()
        local at = ownerOf(component):K2_GetActorLocation()
        return { round(at.X / 100, 1), round(at.Y / 100, 1), round(at.Z / 100, 1) }
    end)
end
local terminalsAt -- when terminals are read next (nowMs)
local function pollTerminals()
    -- never kept between polls (crash 0.35.8 while Delta loaded: the
    -- map streams its cells in and out, a kept component was freed and read
    -- afterwards). Found anew every 2 s and read at once; not in the first 20 s.
    if not terminalsAt then terminalsAt = nowMs + 20000 end
    if nowMs < terminalsAt then return end
    terminalsAt = nowMs + 2000
    local seen = {}
    for _, object in ipairs(FindAllOf("IRRTerminalComponent") or {}) do
        local key = address(object)
        local name = key and fullName(object) or ""
        if key and not name:find("Default__", 1, true) and not name:find("_GEN_VARIABLE", 1, true) then
            seen[key] = true
            local entry = terminals[key] or {}
            terminals[key] = entry
            local user, hacker = field(object, "InteractingActor"), field(object, "ActiveHacker")
            local mine = valid(user) and isLocal(user)
            local hacking = terminalHacking(object, hacker)
            if mine and not entry.using then
                local terminalName = shortName(ownerOf(object))
                entry.using = { kind = "terminal", clock = os.time(), until_ = os.time(), at = terminalPlace(object), terminal = terminalName }
                raid.events[#raid.events + 1] = entry.using
            end
            if entry.using then
                entry.using.until_ = os.time()
                if hacking then entry.using.hacked = true end
                if not mine and not hacking then entry.using = nil end
            end
        end
    end
    -- a terminal gone with its map cell ends its session
    for key, entry in pairs(terminals) do
        if not seen[key] then terminals[key] = nil end
    end
end

local function pollProbes()
    local okTerminals, terminalProblem = pcall(pollTerminals)
    if not okTerminals and not terminalsFailed then
        terminalsFailed = true
        log("Terminal poll failed: " .. tostring(terminalProblem))
    end
    for key, entry in pairs(abilities) do
        if not valid(entry.object) then
            abilities[key] = nil
        else
            local active = field(entry.object, "bActive") == true
            if active and not entry.active then
                local item = itemName(field(entry.object, "InventoryItem")) or itemName(field(entry.object, "Item"))
                local event = {
                    kind = "item-use", ability = entry.kind:gsub("^SimpleGameplayAbility_", ""):gsub("^SGA_", ""):gsub("_C$", ""),
                    item = item, clock = os.time(),
                }
                event.medical = report.isMedical(event) or nil
                raid.events[#raid.events + 1] = event
            end
            entry.active = active
        end
    end
end

------------------------------------------------------------------------------
-- Armour: the worn items with a protection stat (helmet, plate
-- carrier, armoured rig) and their durability, read from the local
-- player's equipment component (RepEquipmentData: slot + item with
-- CurrentStats { Tag, Value, MaxValue }). Read at the raid start and about a
-- second after each hit on the player: an item that lost durability caught
-- that hit. Only single fields and indexed reads, at most once a second.
------------------------------------------------------------------------------

local function tagName(tag)
    return try(function() return tag.TagName:ToString() end)
end

local function arrayCount(array)
    local count = try(function() return array:GetArrayNum() end) or try(function() return #array end)
    return type(count) == "number" and count or 0
end

local function localEquipment()
    if valid(equipment) then return equipment end
    equipment = nil
    for _, kind in ipairs({ "BP_EquipmentComponent_C", "EquipmentComponent" }) do
        for _, component in ipairs(FindAllOf(kind) or {}) do
            if not (fullName(component) or ""):find("Default__", 1, true)
                and (isLocal(field(component, "Character")) or isLocal(ownerOf(component))) then
                equipment = component
                return equipment
            end
        end
    end
end

-- The equipment component's copy (RepEquipmentData) does not change during a
-- raid; the live values come from the item in its inventory.
-- the worn piece in its inventory (the copy's ItemInventoryComp, else
-- the pawn's BP_InventoryComponent): MainContainers[c].ContainerItems[i] with
-- the same ItemUID, searched once per raid and piece, then read in place.
-- Indexed reads of data structs only, no function calls into the game.
gearview.tagName = tagName -- defined after the module is loaded
local function guidText(id)
    return try(function()
        return string.format("%08x-%08x-%08x-%08x", id.A % 4294967296, id.B % 4294967296,
            id.C % 4294967296, id.D % 4294967296)
    end)
end
local function durabilityOf(item)
    local stats = field(item, "CurrentStats")
    for statIndex = 1, math.min(arrayCount(stats), 32) do
        local stat = try(function() return stats[statIndex] end)
        local tag = (stat and tagName(field(stat, "Tag")) or ""):lower()
        local value, max = field(stat, "Value"), field(stat, "MaxValue")
        if type(value) == "number" and tag:find("durab", 1, true) and not tag:find("burn", 1, true) then
            return value, type(max) == "number" and max > 0 and max or nil
        end
    end
end
local function inventoryDurability(piece)
    if not piece.uid then return nil, "no uid" end
    local place = armorPlaces[piece.uid]
    if place and valid(place.inventory) then
        local item = try(function() return place.inventory.MainContainers[place.c].ContainerItems[place.i] end)
        if item and guidText(field(item, "ItemUID")) == piece.uid then
            return durabilityOf(item)
        end
        armorPlaces[piece.uid] = nil
    end
    local inventories = {}
    if valid(piece.inventory) then inventories[#inventories + 1] = piece.inventory end
    local controller = try(function() return UEHelpers.GetPlayerController() end)
    local pawn = valid(controller) and field(controller, "Pawn") or nil
    local own = valid(pawn) and field(pawn, "BP_InventoryComponent") or nil
    if valid(own) then inventories[#inventories + 1] = own end
    for _, inventory in ipairs(inventories) do
        local containers = field(inventory, "MainContainers")
        for c = 1, math.min(arrayCount(containers), 40) do
            local items = try(function() return containers[c].ContainerItems end)
            for i = 1, math.min(arrayCount(items), 120) do
                local item = try(function() return items[i] end)
                if item and guidText(field(item, "ItemUID")) == piece.uid then
                    armorPlaces[piece.uid] = { inventory = inventory, c = c, i = i }
                    return durabilityOf(item)
                end
            end
        end
    end
    return nil, #inventories == 0 and "no inventory" or "not in the inventory"
end

-- { [slot] = { slot, item, durability, max, armor, protection } } of the worn armour
local function readArmor()
    local component = localEquipment()
    if not component then return nil, "no equipment component" end
    local list = field(component, "RepEquipmentData")
    local count = arrayCount(list)
    if count == 0 then
        list = field(component, "LocEquipmentData")
        count = arrayCount(list)
    end
    local result, found = {}, 0
    for index = 1, math.min(count, 24) do
        local entry = try(function() return list[index] end)
        local item = entry and field(entry, "Item")
        local slot = entry and tagName(field(entry, "Slot")) or ("slot " .. index)
        local stats = item and field(item, "CurrentStats")
        local piece = { slot = slot, item = shortName(field(item, "ItemDefinition")) }
        -- where the live item lives (the copy itself stays frozen)
        piece.uid = try(function()
            local id = item.ItemUID
            return string.format("%08x-%08x-%08x-%08x", id.A % 4294967296, id.B % 4294967296,
                id.C % 4294967296, id.D % 4294967296)
        end)
        piece.inventory = field(item, "ItemInventoryComp")
        local protective = false
        for statIndex = 1, math.min(arrayCount(stats), 32) do
            local stat = try(function() return stats[statIndex] end)
            local tag = stat and tagName(field(stat, "Tag")) or ""
            local value, max = field(stat, "Value"), field(stat, "MaxValue")
            local lower = tag:lower()
            if type(value) == "number" then
                if lower:find("durab", 1, true) and not lower:find("burn", 1, true) then
                    -- the game gives -1 for "no maximum": no max then
                    piece.durability, piece.max = value, type(max) == "number" and max > 0 and max or nil
                elseif lower:find("armor", 1, true) or lower:find("armour", 1, true) then
                    piece.armor, protective = value, true
                elseif lower:find("protection", 1, true) then
                    piece.protection, protective = value, true
                end
            end
        end
        if protective then
            result[slot] = piece
            found = found + 1
        end
    end
    -- the live values from the item in its inventory replace the frozen copy
    for _, piece in pairs(result) do
        local okInv, value, max = pcall(inventoryDurability, piece)
        if okInv and type(value) == "number" then piece.durability, piece.max = value, max or piece.max end
        piece.inventory = nil -- not stored in the raid file
    end
    return result, found
end

-- Called once a second in a raid
local function sampleArmor()
    if not raid.armor then
        -- the start: every 5 s until the equipment is known, at most 2 minutes
        if armorTries >= 24 then return end
        armorTries = armorTries + 1
        if armorTries % 5 ~= 1 then return end
        local pieces, found = readArmor()
        if pieces and found > 0 then raid.armor = { start = pieces, last = pieces } end
        return
    end
    if not armorCheckAt or os.time() < armorCheckAt then return end
    armorCheckAt = nil
    local pieces = readArmor()
    if not pieces then return end
    local last = raid.armor.last or {}
    for slot, piece in pairs(pieces) do
        local before = last[slot]
        if before and before.item == piece.item and before.durability and piece.durability
            and piece.durability < before.durability - 0.001 then
            local loss = before.durability - piece.durability
            -- the latest hit on the player caught by this piece
            for index = #raid.events, math.max(1, #raid.events - 40), -1 do
                local event = raid.events[index]
                if event.kind == "hit" and event.targetIsLocal and os.time() - (event.clock or 0) <= 4 then
                    event.armorItem, event.armorSlot = piece.item, slot
                    event.armorLoss = (event.armorLoss or 0) + loss
                    break
                end
            end
            raid.events[#raid.events + 1] = { kind = "armor", slot = slot, item = piece.item, loss = loss,
                durability = piece.durability, max = piece.max, clock = os.time() }
        end
    end
    raid.armor.last = pieces
end

------------------------------------------------------------------------------
-- Inventory: everything the player carries at
-- the raid start and at its end, for the loadout and what was looted or lost.
-- The pawn's BP_InventoryComponent holds it as one list, also what sits in the
-- rig, the backpack or on a weapon (MotherUID), the way the armour is found.
-- Read anew each time, nothing kept: raid.inventory = { start, startAt, last, lastAt, paths }
------------------------------------------------------------------------------

local gear = { SETTLE = 3, STEP = 24 }

-- read in steps, some items on every
-- poll, instead of all at once (3 to 11 ms in the log). Every step looks for
-- the inventory anew; an item that moved meanwhile is counted once (ItemUID).
-- { id, uid, mother, c, slot, n, dur, quest }; returns true when done, else
-- nil, and why it cannot be read
function gear.step(job)
    local controller = try(function() return UEHelpers.GetPlayerController() end)
    local pawn = valid(controller) and field(controller, "Pawn") or nil
    local inventory = valid(pawn) and field(pawn, "BP_InventoryComponent") or nil
    if not valid(inventory) then return nil, valid(pawn) and "no inventory" or "no pawn" end
    gear.triggers.own = address(inventory)
    local function uid(value)
        local text = guidText(value)
        return text and text:find("[1-9a-f]") and text or nil
    end
    local containers = field(inventory, "MainContainers")
    local last, work = math.min(arrayCount(containers), 60), 0
    while job.c <= last do
        local items = try(function() return containers[job.c].ContainerItems end)
        local count = math.min(arrayCount(items), 200)
        work = work + 1
        while job.i <= count do
            if work >= gear.STEP then return nil end
            work = work + 4
            local item = try(function() return items[job.i] end)
            local definition = item and field(item, "ItemDefinition")
            local path = (fullName(definition) or ""):match("(/%S+)$")
            local id = path and path:match("([^%.:/]+)$")
            local key = item and uid(field(item, "ItemUID"))
            if id and #job.list < 800 and not (key and job.seen[key]) then
                if key then job.seen[key] = true end
                -- as the game shows it, in the game's language
                job.names[id] = job.names[id] or gearview.look(definition, path)
                local durability, full = durabilityOf(item)
                job.paths[id] = path -- its icon lies beside it
                local amount, slot = field(item, "Count"), field(item, "SlotIndex")
                job.list[#job.list + 1] = { id = id, uid = key, mother = uid(field(item, "MotherUID")), c = job.c,
                    slot = type(slot) == "number" and slot or nil, n = type(amount) == "number" and amount or nil,
                    dur = round(durability, 1), max = round(full, 1), quest = field(item, "bQuestItem") == true or nil }
            end
            job.i = job.i + 1
        end
        job.c, job.i = job.c + 1, 1
        if work >= gear.STEP and job.c <= last then return nil end
    end
    if #job.list == 0 then return nil, "empty" end
    return true
end

-- Weapon photos: taken on every poll while an inventory is open,
-- kept for the raid when its inventory was read
gear.photos = dofile(scriptDir .. "photos.lua")({ log = log, valid = valid, field = field, dir = modDir, gearview = gearview, bright = later.bright,
    now = function() return nowMs end })
-- The game's own signals
gear.triggers = dofile(scriptDir .. "triggers.lua")({ log = log, address = address, now = function() return nowMs end })
gear.triggers.onPicture = function() gear.photos.redrawn() end
gear.triggers.start()
gearview.onPhoto = function(path) pcall(gear.photos.check, path:match("[^/\\]+$")) end
-- a new photo in a raid: read the inventory again, so it is kept under its attachments
gear.photos.onSaved = function() if inRaid then gear.triggers.changed = true end end
function gear.keepPhotos(list, paths, atStart, looks)
    gear.own = {}
    for _, item in ipairs(list) do if item.uid then gear.own[item.uid] = true end end
    local ok, problem = pcall(gear.photos.keep, list, paths, atStart, gear.triggers.changedAt, looks)
    if not ok then log("Weapon photos not kept: " .. tostring(problem)) end
end
function gear.pollPhotos()
    if gear.photosOff then return end
    local ok, problem = pcall(gear.photos.poll, POLL_MS, { fullName = fullName, className = className, uid = guidText,
        context = function() return try(function() return UEHelpers.GetPlayerController() end) end },
        inRaid and (gear.own or {}) or nil)
    if not ok then
        gear.photosOff = true -- not again in this session
        log("Weapon photos failed: " .. tostring(problem))
    end
end

-- On every poll in a raid (next read, problem and job are kept in
-- `gear`, not in the raid file). On the raid summary the inventory is gone
--, so the last one read in the raid is its end.
function gear.sample()
    if gear.raid ~= raid then
        gear.raid, gear.next, gear.problem, gear.job, gear.own = raid, gear.SETTLE, nil, nil, nil
    end
    local now = os.time() - raid.startClock
    if not gear.job then
        if not gear.next then return end -- gave up in this raid
        if now < gear.next then return end
        local known = raid.inventory
        -- the first read after the start comes soon, so short raids have an end too
        if known and not gear.triggers.due(gear.readAt or 0) and (known.last or nowMs - gear.readAt < 15000) then return end
        -- right after the map change `inRaid` may still say yes
        if not valid(FindFirstOf("GS_InGameGamestate_C")) then return end
        -- changes from here on are for the next read
        gear.triggers.changed, gear.readAt = false, nowMs
        gear.job = { c = 1, i = 1, list = {}, seen = {}, at = now, steps = 0,
            paths = raid.inventory and raid.inventory.paths or {},
            names = raid.inventory and raid.inventory.names or {} }
    end
    local job = gear.job
    job.steps = job.steps + 1
    local done, problem = gear.step(job)
    if not done and not problem and job.steps < 200 then return end -- goes on with the next poll
    gear.job = nil
    local known, list = raid.inventory, job.list
    gear.next = now
    if not done then gear.next, gear.triggers.changed = now + 3, true end -- again in 3 s
    if done and not known then
        raid.inventory = { start = list, startAt = job.at, paths = job.paths, names = job.names }
        gear.keepPhotos(list, job.paths, true, job.names)
    elseif done then
        known.last, known.lastAt = list, job.at
        gear.keepPhotos(list, job.paths, false, job.names)
    elseif not gear.problem then
        gear.problem = problem or "too many steps"
        log("Inventory not read: " .. gear.problem)
    end
end

local function sampleDistance()
    local controller = try(function() return UEHelpers.GetPlayerController() end)
    local pawn = valid(controller) and field(controller, "Pawn")
    local location = valid(pawn) and try(function() return pawn:K2_GetActorLocation() end)
    if not location then lastLocation = nil return end
    local point = { X = location.X, Y = location.Y, Z = location.Z }
    if lastLocation then
        local dx, dy, dz = point.X - lastLocation.X, point.Y - lastLocation.Y, point.Z - lastLocation.Z
        local metres = math.sqrt(dx * dx + dy * dy + dz * dz) / 100
        -- More than 30 m in one second is a teleport or respawn, not movement
        if metres < 30 then raid.distance = raid.distance + metres end
    end
    lastLocation = point
end

------------------------------------------------------------------------------
-- The game's raid summary
------------------------------------------------------------------------------

local summarySeen

local function describeWidget(widget)
    if not valid(widget) then return nil end
    local text = widgetText(widget)
    if text then return text end
    -- Custom widgets: collect the text of their usual child fields
    local result = { class = className(widget) }
    -- (LeadingZeros / FollowingNumbers: the game's number display, e.g. "00" + "1" completed operations)
    for _, key in ipairs({ "Title", "Value", "ItemName_1", "IRRTextBlock_0", "IRRTextBlock_1", "LeadingZeros", "FollowingNumbers" }) do
        local child = field(widget, key)
        result[key] = widgetText(child) or (type(child) ~= "userdata" and child or nil)
    end
    return result
end

local function readSummary(widget)
    local summary = { class = className(widget), fields = {}, items = {} }
    for _, key in ipairs(SUMMARY_FIELDS) do
        summary.fields[key] = describeWidget(field(widget, key))
    end
    for index = 0, 6 do
        local key = index == 0 and "W_IRR_RaidSummaryItem" or ("W_IRR_RaidSummaryItem_" .. index)
        summary.items[key] = describeWidget(field(widget, key))
    end
    return summary
end

-- Personal bests: read records.json, compare with this raid, write it back
local function updateRecords(model)
    local path = modDir .. "records.json"
    local old, status = readJson(path)
    if status == "corrupt" then log("records.json unreadable, starting new bests") end
    local updated, beaten = records.compare(old, model)
    local written, problem = writeAtomic(path, json(updated) .. "\n")
    if not written then log("Could not write records.json: " .. tostring(problem)) end
    local names = {}
    for key in pairs(beaten) do names[#names + 1] = key end
    table.sort(names)
    if #names > 0 then log("New records: " .. table.concat(names, ", ")) end
    return beaten, names
end

local function showReport()
    raid.reportShown = true -- from here on nothing is recorded
    pcall(later.hits.report, raid)
    local record, model, since = raid, nil, nowMs
    later.add("history", function() later.list = later.take() end)
    later.add("values", function()
        model = report.build(record)
        local beaten, names = updateRecords(model)
        model.newRecords = beaten
        model.resources = history.resources(record)
        record.newRecords = names
        -- arrows against your average of the earlier raids; read
        -- before this raid goes into the history
        local average = history.averages(later.list or readHistory(), record.startedAt)
        if not average then return end
        model.trends = {
            hitsPerKill = #model.kills > 0 and history.trend(model.hits / #model.kills, average.hitsPerKill, false, 0.1) or nil,
            damageTaken = history.trend(model.damageTaken, average.damageTaken, false, 20),
            accuracy = model.shots > 0 and history.trend(model.accuracy, average.accuracy, true, 2) or nil,
            headshots = history.trend(model.headshots, average.headshots, true, 1),
            longestKill = history.trend(model.longestKill, average.longestKill, true, 10),
        }
    end)
    local function summaryWidget()
        local widget = FindFirstOf("W_IRR_RaidSummary_C") -- taken anew in every step
        return valid(widget) and widget or nil
    end
    later.add("images", function()
        local widget = summaryWidget()
        return widget ~= nil and silhouette.prepare(widget, 3)
    end)
    later.add("strip", function()
        local widget = summaryWidget()
        if not widget or not model then return end
        local language = gameLanguage()
        local ok, problem = pcall(ui.show, widget, model, textsFor(language), math.floor((nowMs - since) / SUMMARY_POLL_MS))
        if not ok then log("Report failed (language " .. tostring(language) .. "): " .. tostring(problem)) end
    end)
    -- On disk even if the summary is closed at once: a map change runs it
    later.add("raid file", function() saveRaid("report", true) end, true)
end

-- Runs every SUMMARY_POLL_MS. The report is built in the same moment the
-- game's summary appears; the game's own values are read a little later,
-- when its count-up animations are done, and only go to the log and file.
-- Missions completed or failed since the raid started, added to the raid
local function recordMissions(where)
    if not raid or not raid.missionsBefore then return false end
    local known = {}
    for _, entry in ipairs(raid.missionsDone) do known[entry.uid] = true end
    for _, entry in ipairs(raid.missionsFailed) do known[entry.uid] = true end
    local done, failed = missions.changes(raid.missionsBefore, known)
    for _, entry in ipairs(done) do raid.missionsDone[#raid.missionsDone + 1] = entry end
    for _, entry in ipairs(failed) do raid.missionsFailed[#raid.missionsFailed + 1] = entry end
    for _, entry in ipairs(done) do
        log("Mission completed (" .. where .. "): " .. tostring(entry.title))
    end
    for _, entry in ipairs(failed) do log("Mission failed (" .. where .. "): " .. tostring(entry.title)) end
    if where == "summary" and objectivesBefore and not raid.objectivesDone then
        -- the objectives on the map done in this raid; a mission
        -- that is completed later in the hideout belongs to this raid then
        local okStates, now = pcall(missions.objectiveStates)
        if okStates and now then
            raid.objectivesDone = {}
            for _, objective in ipairs(missions.objectivesDone(objectivesBefore, now)) do
                if not objective.hideout then raid.objectivesDone[#raid.objectivesDone + 1] = objective end
            end
        end
    end
    return #done + #failed > 0
end

-- a mission completed in the hideout (items
-- turned in) goes to the latest raid that did one of its objectives on the
-- map; a mission with no such raid is kept in hideout.json with its date.
local function contains(list, value)
    for _, item in ipairs(list or {}) do if item == value then return true end end
    return false
end
local function assignHideoutMission(entry)
    entry.hideout, entry.completedAt = true, os.time()
    if raid and raid.saved and contains(missions.uidsOf(raid.objectivesDone), entry.uid) then
        raid.missionsDone[#raid.missionsDone + 1] = entry
        saveRaid("hideout mission")
        log("Hideout mission " .. tostring(entry.title) .. " added to the last raid")
        return
    end
    local list = readHistory()
    for index = #list, 1, -1 do
        local item = list[index]
        if item.id and contains(item.objectiveMissions, entry.uid) then
            local path = raidPath(item.id)
            local record = readJson(path)
            if type(record) == "table" then
                record.missionsDone = record.missionsDone or {}
                record.missionsDone[#record.missionsDone + 1] = entry
                local written = writeAtomic(path, json(record) .. "\n")
                if written then
                    list[index] = history.summarize(record, report.build(record))
                    writeHistory(list)
                    log("Hideout mission " .. tostring(entry.title) .. " added to the raid of " .. tostring(item.date))
                    return
                end
            end
        end
    end
    local path = modDir .. "hideout.json"
    local done = readJson(path)
    if type(done) ~= "table" then done = {} end
    done[#done + 1] = { at = entry.completedAt, date = os.date("%Y-%m-%d %H:%M", entry.completedAt), mission = entry }
    writeAtomic(path, json(done) .. "\n")
    log("Hideout mission " .. tostring(entry.title) .. " kept in hideout.json (no raid did one of its objectives)")
end
local function checkHideoutMissions(states)
    if not hideoutBaseline then hideoutBaseline = states return end
    local known = {}
    for _, entry in ipairs(raid and raid.missionsDone or {}) do known[entry.uid] = true end
    local done = missions.changes(hideoutBaseline, known)
    hideoutBaseline = states
    for _, entry in ipairs(done) do
        if entry.uid then assignHideoutMission(entry) end
    end
end

local function checkSummary()
    if not raid then return end
    local widget = FindFirstOf("W_IRR_RaidSummary_C")
    if not valid(widget) then
        summarySeen = nil
        return
    end
    if not raid.reportShown then
        -- Wait until the summary's own widgets exist, normally the same frame
        if not valid(try(function() return widget.WidgetTree.RootWidget end)) then return end
        showReport()
    end
    -- Moves the strip into the gap once the game's layout is known
    local placed, problem = pcall(ui.update, widget)
    if not placed then log("Report placement failed: " .. tostring(problem)) end
    if raid.summary then return end
    summarySeen = summarySeen or nowMs
    if nowMs - summarySeen < SUMMARY_READ_MS then return end
    raid.summary = readSummary(widget)
    later.add("missions", function() recordMissions("summary") end, true)
    later.add("raid file", function() saveRaid("summary", true) end, true)
end

------------------------------------------------------------------------------
-- Shots: every fired round of the local player, for the hit rate
------------------------------------------------------------------------------

local function onShot(context)
    if not recording() then return end
    local weapon = try(function() return context:get() end)
    if not valid(weapon) then return end
    -- Only the player's own character. IsLocallyControlled() is not enough:
    -- on the host it is also true for every AI enemy, whose shots were
    -- counted up to 0.5.0.
    local character = field(weapon, "CharacterRef")
    if not isLocal(character) then later.coop.shot(character) return end
    -- Same name as the DamageCauser of the hits, e.g. BP_AK-74M_C_2147370651
    local key = shortName(try(function() return weapon:GetOwner() end)) or "unknown"
    raid.shots[key] = (raid.shots[key] or 0) + 1
    raid.shotCount = raid.shotCount + 1
    -- Loaded round, e.g. ID_556x45_TRC, read the way the Tracer mod reads it
    local ammo = shortName(try(function() return weapon.Bullet.BulletDefinition end)) or "unknown"
    raid.ammo[ammo] = (raid.ammo[ammo] or 0) + 1
    later.hits.shot(key, ammo)
end

local shotHookOk, shotHookProblem = pcall(RegisterHook,
    "/Script/Test_C.WeaponComponent:SpawnCosmeticBullet_MC", function(context)
        local ok, problem = pcall(onShot, context)
        if not ok then log("Shot not counted: " .. tostring(problem)) end
    end)
if not shotHookOk then log("Shot counter unavailable: " .. tostring(shotHookProblem)) end

------------------------------------------------------------------------------
-- Raid start: a new in-raid game state
------------------------------------------------------------------------------

local function checkRaid()
    local state = FindFirstOf("GS_InGameGamestate_C")
    local key = valid(state) and address(state) or nil
    inRaid = key ~= nil
    if key and key ~= gameState then
        if raid and not raid.saved then
            raid.unfinished = true -- left without a raid summary
            saveRaid("next raid started")
        end
        gameState = key
        summarySeen = nil
        newRaid()
        later.preloaded = nil
        later.preloaded = later.take()
    end
end

-- Work for the game thread: all of the mod's Lua runs there. The key
-- callbacks just queue their action, the frame loop at the end of this file
-- runs it (a second thread on the one Lua state crashed UE4SS).
local queued = {}
local function runInGame(action) queued[#queued + 1] = action end

-- Texts in the game's language, looked up at most every 10 s
local cachedTexts, textsAt = nil, -1e9
local function currentTexts()
    if not cachedTexts or nowMs - textsAt > 10000 then
        cachedTexts, textsAt = textsFor(gameLanguage()), nowMs
    end
    return cachedTexts
end
statsUi.setup(statsData, currentTexts)

-- Intel Center stats: the arrow keys switch pages
for _, binding in ipairs({ { "LEFT_ARROW", -1 }, { "RIGHT_ARROW", 1 } }) do
    local key, step = Key[binding[1]], binding[2]
    if key then
        RegisterKeyBind(key, function()
            runInGame(function()
                if statsUi.typing() then return end -- the cursor in the search field
                local ok, problem = pcall(statsUi.turn, step)
                if not ok then log("Stats page failed: " .. tostring(problem)) end
            end)
        end)
    else
        log("Key " .. binding[1] .. " unknown to this UE4SS, stats pages cannot be switched")
    end
end

-- Back on the STATS pages: Backspace and, if this UE4SS knows it,
-- the mouse's back button
for _, name in ipairs({ "BACKSPACE", "XBUTTON_ONE" }) do
    local key = Key[name]
    if key then
        local bound = pcall(RegisterKeyBind, key, function()
            runInGame(function()
                if statsUi.typing() then return end -- deleting in the search field
                local ok, problem = pcall(statsUi.back)
                if not ok then log("Stats back failed: " .. tostring(problem)) end
            end)
        end)
        if not bound then log("Key " .. name .. " could not be bound, use the Back button") end
    else
        log("Key " .. name .. " unknown to this UE4SS, use the Back button")
    end
end

-- SPACE: play / pause the raid map
if Key.SPACE then
    pcall(RegisterKeyBind, Key.SPACE, function()
        runInGame(function()
            if statsUi.typing() then return end
            local ok, problem = pcall(statsUi.playPause)
            if not ok then log("Raid map play key failed: " .. tostring(problem)) end
        end)
    end)
end

-- ESC: out of the search field
if Key.ESCAPE then
    pcall(RegisterKeyBind, Key.ESCAPE, function()
        runInGame(function()
            pcall(statsUi.searchEscape)
        end)
    end)
end
-- Enter: the text of the missions' search field becomes a filter
for _, name in ipairs({ "RETURN", "ENTER" }) do
    if Key[name] then
        local bound = pcall(RegisterKeyBind, Key[name], function()
            runInGame(function()
                local ok, problem = pcall(statsUi.searchCommit)
                if not ok then log("Search filter failed: " .. tostring(problem)) end
            end)
        end)
        if not bound then log("Key " .. name .. " could not be bound, no search filters") end
        break
    end
end

------------------------------------------------------------------------------
-- Loops
------------------------------------------------------------------------------

------------------------------------------------------------------------------
-- Map changes
--
-- When a map unloads, the health attributes of its characters and the
-- widgets of its screens are destroyed. Reading them afterwards crashed the
-- game (access violation in UE4SS once the raid summary map had loaded). So
-- every engine object is dropped on a map change, without calling it, and
-- the loops pause until the new map has settled. The recorded raid stays.
------------------------------------------------------------------------------

local pausedUntil, worldAddress, worldSeen = 0, nil, false
local loading = false      -- between the load-map pre and post hooks
local summaryReadyAt = 0   -- nowMs from which the summary may be looked for

local skyActor, weatherActor -- of the current map only, see skyTime and weatherNow
local function forgetObjects(pauseSeconds)
    later.flush() -- the raid goes to disk before the map is gone
    later.list, later.preloaded = nil, nil
    -- nothing of the old map may be touched again (sky, weather and worn gear were kept)
    skyActor, weatherActor, equipment, armorPlaces = nil, nil, nil, {}
    tracked = {}
    abilities, effects, lastLocation, effectChecks, lastPlayerHitMs, terminals, terminalsAt = {}, {}, nil, {}, nil, {}, nil
    inRaid = false
    summarySeen = nil
    pcall(ui.forget)
    pcall(statsUi.forget)
    pcall(gear.photos.forget)
    -- Health polling waits for the map to settle. The summary check only
    -- needs a short pause: it finds a fresh widget of the new map.
    pausedUntil = os.time() + pauseSeconds
    summaryReadyAt = nowMs + SETTLE_MS
end

if RegisterLoadMapPreHook then
    pcall(RegisterLoadMapPreHook, function()
        loading = true
        forgetObjects(60)
    end)
end
if RegisterLoadMapPostHook then
    pcall(RegisterLoadMapPostHook, function()
        loading = false
        forgetObjects(2)
    end)
end

-- Fallback for map changes the load-map hooks did not report
local function worldChanged()
    local world = try(function() return UEHelpers.GetWorld() end)
    local key = valid(world) and address(world) or nil
    if key == worldAddress then return false end
    local hadWorld = worldSeen
    worldAddress, worldSeen = key, true
    if hadWorld then
        forgetObjects(2)
        return true
    end
    return false
end

------------------------------------------------------------------------------
-- Raid map: the way the player went, every second, with
-- the game's clock; the map's minimap volumes and the weather once per raid
------------------------------------------------------------------------------

local TRACK_EVERY = 1 -- distance samples (1 s each) per track point; 1 s (3 s was too coarse zoomed in)
local world = {}      -- per raid: tries, samples, manager

local function dayTime(manager)
    return try(function()
        local time = manager.RuntimeDayTime
        return time.Hours * 3600 + time.Minutes * 60 + time.Seconds
    end)
end

local function firstReal(className)
    for _, object in ipairs(FindAllOf(className) or {}) do
        local name = try(function() return object:GetFullName() end) or ""
        if valid(object) and not name:find("Default__", 1, true) then return object end
    end
end

-- the time of day on the map comes from its sky (Ultra Dynamic Sky,
-- "Time of Day" 0-2400, hours times 100). Found once per raid, then a field.
local function skyTime()
    if not (skyActor and valid(skyActor)) then skyActor = firstReal("Ultra_Dynamic_Sky_C") end
    if not skyActor then return nil end
    local value = field(skyActor, "Time of Day")
    if type(value) ~= "number" then return nil end
    return math.floor(value / 100 * 3600 + 0.5) % 86400
end

-- The weather of every map the world manager keeps (an array of structs,
-- read by index like the equipment, at most 12)
local function weatherOf(manager)
    local states = {}
    try(function()
        local array = manager.MapStateArray
        local count = math.min(array:GetArrayNum(), 12)
        for index = 1, count do
            local state = array[index]
            states[#states + 1] = { map = state.MapTag.TagName:ToString(), weather = state.ActiveWeatherIndex }
        end
    end)
    return states
end

-- the weather of this map by name. The raid's weather actor
-- (BP_IRR_UDS_DynamicWeather_C) points to its settings (UDS_Weather_Settings_C,
-- presets like /Game/ThirdParty/UltraDynamicSky/.../Weather_Presets/Rain) with
-- "User Friendly Name" and "Icon Texture". Fields only, no calls.
local function weatherNow()
    if not (weatherActor and valid(weatherActor)) then weatherActor = firstReal("BP_IRR_UDS_DynamicWeather_C") end
    if not weatherActor then return nil end
    local settings = field(weatherActor, "As UDS Weather Settings")
    -- empty in the raid of test 0.35.1; Ultra Dynamic Weather keeps
    -- the weather it shows in "Weather"
    if not valid(settings) then settings = field(weatherActor, "Weather") end
    local entry = {}
    if valid(settings) then
        entry.preset = shortName(settings)
        entry.name = try(function() return settings["User Friendly Name"]:ToString() end)
        entry.icon = try(function() return settings["Icon Texture"]:ToSoftObjectPath():ToString() end)
            or try(function() return settings["Icon Texture"]:ToString() end)
    end
    -- the preset the game replicates, as a path (also without settings)
    entry.replicated = try(function() return weatherActor.ReplicatedWeather.AssetPath.AssetName:ToString() end)
        or try(function() return weatherActor.ReplicatedWeather:ToString() end)
    local function share(name)
        local value = field(weatherActor, name)
        return type(value) == "number" and round(value, 2) or nil
    end
    entry.cloud, entry.rain = share("Cloud Coverage"), share("Rain")
    if not (entry.preset or entry.replicated) then return nil end
    return entry
end

local function metres(value)
    if not value then return nil end
    return try(function() return { round(value.X / 100, 1), round(value.Y / 100, 1), round(value.Z / 100, 1) } end)
end

-- Texture, place and size of each minimap volume of the raid map: what the
-- raid map in STATS needs to put world positions on the game's minimap
local function minimapVolumes()
    local volumes = {}
    for _, volume in ipairs(FindAllOf("IRRMiniMapVolume") or {}) do
        local name = try(function() return volume:GetFullName() end) or ""
        if valid(volume) and not name:find("Default__", 1, true) and #volumes < 12 then
            local entry = {
                texture = try(function() return volume.MapTexture:GetFullName() end),
                at = metres(try(function() return volume:K2_GetActorLocation() end)),
                yaw = try(function() return round(volume:K2_GetActorRotation().Yaw, 2) end),
                scale = try(function() local s = volume:GetActorScale3D() return { round(s.X, 3), round(s.Y, 3), round(s.Z, 3) } end),
                size = try(function() return round(volume.MapSize, 2) end),
                height = try(function() return round(volume.MapHeight, 2) end),
                margins = try(function() return { round(volume.MapMargins.X, 3), round(volume.MapMargins.Y, 3) } end),
                priority = try(function() return volume.MapPriority end),
                category = try(function() return volume.TriggerCategory.TagName:ToString() end),
            }
            -- the box of the volume (out parameters, filled by UE4SS)
            try(function()
                local origin, extent = {}, {}
                volume:GetActorBounds(false, origin, extent, false)
                entry.boundsAt, entry.extent = metres(origin), metres(extent)
            end)
            volumes[#volumes + 1] = entry
        end
    end
    return volumes
end

-- Once per raid, a few seconds in (the actors must be loaded): clock,
-- weather and minimap volumes, into raid.world
local function sampleWorld()
    if raid.world or world.tries >= 10 then return end
    world.tries = world.tries + 1
    local manager = firstReal("IRRWorldManager")
    if not manager then return end
    world.manager = manager
    raid.world = { startTime = dayTime(manager), weather = weatherOf(manager), volumes = minimapVolumes() }
    -- a provided loadout ("lend loadout" in the game's own words)
    local save = field(manager, "WorldSaveGame")
    local lent = valid(save) and field(save, "bLendLoadout")
    raid.lent = lent == true or nil
    local okSky, sky = pcall(skyTime)
    raid.world.skyTime = okSky and sky or nil
    local okNow, now = pcall(weatherNow)
    raid.world.weatherNow = okNow and now or nil
end

local function recordTrack()
    if not raid or raid.summary or not lastLocation then return end
    if world.raid ~= raid then world = { raid = raid, tries = 0, samples = 0 } end
    local okWorld, worldProblem = pcall(sampleWorld)
    if not okWorld then
        world.tries = 10
        log("World failed: " .. tostring(worldProblem))
    end
    world.samples = world.samples + 1
    if world.samples % TRACK_EVERY ~= 0 then return end
    raid.track = raid.track or {}
    if #raid.track >= 7200 then return end -- 2 hours
    local point = {
        t = os.time() - (raid.startClock or os.time()),
        x = round(lastLocation.X / 100, 1), y = round(lastLocation.Y / 100, 1), z = round(lastLocation.Z / 100, 1),
    }
    -- standing still: a point only every 15 s, keeps the raid file small
    local previous = raid.track[#raid.track]
    if previous then
        if point.t <= previous.t then return end
        local dx, dy, dz = point.x - previous.x, point.y - previous.y, point.z - previous.z
        if dx * dx + dy * dy + dz * dz < 0.25 and point.t - previous.t < 15 then return end
    end
    if world.manager and valid(world.manager) then point.g = dayTime(world.manager) end
    -- the sky's time once, with the first clock: it gives the map's time zone
    if raid.world and raid.world.skyTime and point.g and not world.zoned then
        local okSky, sky = pcall(skyTime)
        if okSky and sky then point.s, world.zoned = sky, true end
    end
    raid.track[#raid.track + 1] = point
    -- the weather again every minute; changes are kept with their time
    if world.manager and raid.world and world.samples % 60 == 0 and valid(world.manager) then
        local now = weatherOf(world.manager)
        local okDetail, detail = pcall(weatherNow)
        detail = okDetail and detail or nil
        local lastChange = raid.weatherChanges and raid.weatherChanges[#raid.weatherChanges]
        local last = lastChange and lastChange.weather or raid.world.weather
        local lastDetail = lastChange and lastChange.now or raid.world.weatherNow
        local function presetOf(entry) return entry and (entry.preset or entry.replicated) end
        if json(now) ~= json(last) or presetOf(detail) ~= presetOf(lastDetail) then
            raid.weatherChanges = raid.weatherChanges or {}
            raid.weatherChanges[#raid.weatherChanges + 1] = { t = point.t, g = point.g, weather = now, now = detail }
        end
    end
end

local sinceRefresh, sinceSummary, sinceDistance, sinceStats = REFRESH_MS, 0, 0, 0
local sinceMissions = 0

local function poll()
        nowMs = nowMs + POLL_MS
        if loading or worldChanged() then return end

        -- Raid summary: checked often and right after a map change
        sinceSummary = sinceSummary + POLL_MS
        -- in the raid once a second (0.9 ms a search, 300 a
        -- minute before); the strip is placed 0.4 s after it was found anyway
        local summaryEvery = (inRaid and not (raid and raid.reportShown)) and 1000 or SUMMARY_POLL_MS
        if sinceSummary >= summaryEvery and nowMs >= summaryReadyAt then
            sinceSummary = 0
            local ok, problem = pcall(checkSummary)
            if not ok then log("Summary check failed: " .. tostring(problem)) end
            sinceStats = sinceStats + SUMMARY_POLL_MS
            if not inRaid then
                sinceMissions = sinceMissions + SUMMARY_POLL_MS
                -- every 10 s (10-38 ms each, a hitch every 5 s)
                if sinceMissions >= 10000 then
                    sinceMissions = 0
                    local ok2, states, count = pcall(missions.states)
                    if ok2 and count and count > 0 then
                        hideoutMissions = states
                        local okStates, objectives = pcall(missions.objectiveStates)
                        if okStates and objectives then hideoutObjectives = objectives end
                        -- back from a raid: the game may set mission states only now
                        if raid and raid.saved and raid.missionsBefore and not raid.missionsRechecked then
                            raid.missionsRechecked = true
                            local found, more = pcall(recordMissions, "hideout")
                            if found and more then saveRaid("missions") end
                        end
                        -- missions completed here in the hideout
                        local okHideout, hideoutProblem = pcall(checkHideoutMissions, states)
                        if not okHideout then log("Hideout missions failed: " .. tostring(hideoutProblem)) end
                    end
                end
            end
            if not inRaid and sinceStats >= STATS_POLL_MS then
                sinceStats = 0
                local ticked, tickProblem = pcall(statsUi.tick)
                if not ticked then log("Stats tick failed: " .. tostring(tickProblem)) end
            end
        end

        -- Raids and health attributes: paused while a new map settles
        if os.time() < pausedUntil then return end
        -- the searches take turns, one a poll, not all in the same frame
        sinceRefresh = sinceRefresh + POLL_MS
        local turn
        if sinceRefresh >= REFRESH_MS then sinceRefresh, turn = 0, "raid"
        elseif sinceRefresh == POLL_MS then turn = raid and "tracked"
        elseif sinceRefresh == 2 * POLL_MS then turn = raid and "probes" end
        if turn then
            local ok, problem = pcall(function()
                local before = raid
                if turn == "raid" then
                    checkRaid()
                end
                if turn == "tracked" or raid ~= before then -- a new raid at once
                    refreshTracked()
                end
            end)
            if not ok then log("Refresh failed: " .. tostring(problem)) end
            if turn == "probes" then
                local probed, probeProblem = pcall(refreshProbes)
                if not probed then log("Probe refresh failed: " .. tostring(probeProblem)) end
            end
        end
        gear.pollPhotos()
        if not inRaid then later.avatars.poll(POLL_MS) end
        if recording() then
            local ok, problem = pcall(pollTracked)
            if not ok then log("Poll failed: " .. tostring(problem)) end
        end
        if recording() then
            local probed, probeProblem = pcall(pollProbes)
            if not probed then log("Probe poll failed: " .. tostring(probeProblem)) end
            sinceDistance = sinceDistance + POLL_MS
            if sinceDistance >= 1000 then
                sinceDistance = 0
                local moved, moveProblem = pcall(sampleDistance)
                if not moved then log("Distance failed: " .. tostring(moveProblem)) end
                if inRaid then pcall(later.hits.sample, raid, try(function() return UEHelpers.GetPlayerController() end)) end
                if inRaid and not later.coopFailed then -- goes on after the own death
                    local met, meetProblem = pcall(later.coop.sample, raid, try(function() return UEHelpers.GetPlayerController() end),
                        os.time() - (raid.startClock or os.time()))
                    if not met then later.coopFailed = true; log("Co-op failed: " .. tostring(meetProblem)) end
                end
                if inRaid then
                    local tracked, trackProblem = pcall(recordTrack)
                    if not tracked then log("Track failed: " .. tostring(trackProblem)) end
                end
            elseif sinceDistance == 500 then
                local armored, armorProblem = pcall(sampleArmor)
                if not armored then log("Armor failed: " .. tostring(armorProblem)) end
            elseif inRaid and not raid.reportShown then
                local geared, gearProblem = pcall(gear.sample)
                if not geared then
                    gear.next, gear.job = nil, nil -- no further try in this raid
                    log("Inventory failed: " .. tostring(gearProblem))
                end
                local counted, countProblem = pcall(ui.resources.poll, raid, nowMs)
                if not counted and not gear.resourcesFailed then
                    gear.resourcesFailed = true
                    log("Resources failed: " .. tostring(countProblem))
                end
                local kept, keepProblem = pcall(later.running.poll, raid, nowMs)
                if not kept and not later.running.failed then
                    later.running.failed = true
                    log("Raid in progress not saved: " .. tostring(keepProblem))
                end
            end
        end
end

-- Every POLL_MS in the game thread
-- The raid summary is created: the frame loop keeps the strip's room free
-- (up to 30 frames); the object itself is not touched here
if NotifyOnNewObject then
    pcall(NotifyOnNewObject, "/Game/Blueprints/UICore/Widgets/Misc/W_IRR_RaidSummary.W_IRR_RaidSummary_C",
        function() ui.born = 30 end)
end

LoopInGameThreadWithDelay(POLL_MS, function()
    local ok, problem = pcall(poll)
    if not ok then log("Poll loop failed: " .. tostring(problem)) end
end)

-- Hover and clicks of the stats navigation, every frame
if LoopInGameThreadAfterFrames then
    local lastFrameProblem
    LoopInGameThreadAfterFrames(1, function()
        -- Actions queued by the keys
        if #queued > 0 then
            local actions = queued
            queued = {}
            for _, action in ipairs(actions) do
                local done, failed = pcall(action)
                if not done then log("Key action failed: " .. tostring(failed)) end
            end
        end
        -- the summary was just created: keep the strip's room free at once
        if ui.born and raid and not raid.reportShown then
            ui.born = ui.born - 1
            local summary = FindFirstOf("W_IRR_RaidSummary_C")
            local ok, done = pcall(ui.reserve, summary)
            if (ok and done) or ui.born <= 0 then ui.born = nil end
        end
        pcall(ui.fade) -- the strip fades in
        later.frame()
        later.hits.frame()
        if not inRaid and not loading and not gear.photosOff then
            local corrected, why = pcall(gear.photos.work)
            if not corrected then gear.photosOff = true; log("Weapon photos failed: " .. tostring(why)) end
        end
        local ok, problem = pcall(statsUi.frame)
        if not ok and tostring(problem) ~= lastFrameProblem then
            lastFrameProblem = tostring(problem)
            log("Stats frame failed: " .. lastFrameProblem)
        end
        return false
    end)
else
    log("LoopInGameThreadAfterFrames missing: this mod needs UE4SS 4.0.0, keys, STATS and the summary steps stay off")
end

do
    local okRecover, recoverProblem = pcall(later.recover)
    if not okRecover then log("Unfinished raid not recovered: " .. tostring(recoverProblem)) end
    local ok, problem = pcall(upgradeHistory)
    if not ok then log("History upgrade failed: " .. tostring(problem)) end
end
log("Version " .. VERSION .. " loaded" .. ", game thread only")
