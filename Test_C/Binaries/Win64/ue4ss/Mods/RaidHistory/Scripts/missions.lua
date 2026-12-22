--[[
Missions and operations completed in a raid.

The game keeps one IRRMissionData object per mission (task or operation),
with MissionState (EIRRMissionState: NotStarted, InProgress, Completed,
Failed, Archived), a fixed UID and GetMissionSetup() -> IRRMissionSetup
(title in MissionInfo.Title, faction tag in Faction; an operation's setup is
an IRROperationSetup, a task's an IRRTaskSetup).

The mod notes the state of every mission in the hideout before a raid and
compares it at the summary screen, and once more back in the hideout (in
case the game sets the state only there). Missions that turned Completed
(or Failed) in between belong to this raid.

Only single objects are read (FindAllOf, one property or function each).
The game's TArrays of missions are not touched: reading such an array
crashed the game in 0.9.10.
]]

local missions = {}

local log, try, valid
local STATE_NAMES = { [0] = "notStarted", [1] = "inProgress", [2] = "completed", [3] = "failed", [4] = "archived" }

local function guid(object)
    local uid = try(function() return object.UID end)
    if not uid then return nil end
    local parts = {}
    for _, key in ipairs({ "A", "B", "C", "D" }) do
        local value = try(function() return uid[key] end)
        if type(value) ~= "number" then return nil end
        parts[#parts + 1] = string.format("%08x", value % 4294967296)
    end
    return table.concat(parts, "-")
end

local function stateOf(object)
    local state = try(function() return object:GetMissionState() end)
    if type(state) ~= "number" then state = try(function() return object.MissionState end) end
    return type(state) == "number" and STATE_NAMES[state] or nil
end

-- uid -> state name of every mission the game has loaded
function missions.states()
    local result, count = {}, 0
    for _, object in ipairs(FindAllOf("IRRMissionData") or {}) do
        local name = try(function() return object:GetFullName() end) or ""
        if valid(object) and not name:find("Default__", 1, true) then
            local uid = guid(object)
            local state = stateOf(object)
            if uid and state then
                result[uid] = state
                count = count + 1
            end
        end
    end
    return result, count
end

-- The briefing in the game's rich text (<strong>…</>), cut to `limit`
-- characters: never inside a tag, and every tag still open at the
-- cut is closed again after the "...", so the text stays well formed
function missions.cutRichText(value, limit)
    if type(value) ~= "string" or #value <= limit then return value end
    local cut = value:sub(1, limit)
    local lastOpen = cut:match(".*()<")
    if lastOpen and not cut:find(">", lastOpen, true) then cut = cut:sub(1, lastOpen - 1) end
    -- no half UTF-8 character at the end
    while #cut > 0 and cut:byte(#cut) >= 0x80 and cut:byte(#cut) < 0xC0 do cut = cut:sub(1, -2) end
    if #cut > 0 and cut:byte(#cut) >= 0xC0 then cut = cut:sub(1, -2) end
    local open = 0
    for tag in cut:gmatch("<([^>]*)>") do
        if tag:sub(1, 1) == "/" then open = math.max(0, open - 1)
        elseif tag:sub(-1) ~= "/" then open = open + 1 end
    end
    return cut .. "..." .. string.rep("</>", open)
end

-- Title, faction and kind of the mission with this uid (read only for the few that changed)
local function describe(uid)
    for _, object in ipairs(FindAllOf("IRRMissionData") or {}) do
        if valid(object) and guid(object) == uid then
            local setup = try(function() return object:GetMissionSetup() end)
            if not valid(setup) then return { uid = uid } end
            local title = try(function() return setup.MissionInfo.Title:ToString() end)
                or try(function() return tostring(setup.MissionInfo.Title) end)
            local faction = try(function() return setup.Faction.TagName:ToString() end)
            local class = try(function() return setup:GetClass():GetFName():ToString() end) or ""
            -- details for the Raid List: XP, reputation, type, hint
            local xp = try(function() return setup.XPReward end)
            local missionType = try(function() return setup.MissionType.TagName:ToString() end)
            local hint = try(function() return setup.MissionInfo.Hint:ToString() end)
            -- story missions, and what the mission is about: the
            -- briefing's text lines (a TArray of structs, read by index, at most 3)
            local story = try(function() return setup.bStoryMission end) == true
            local lines = {}
            local briefingCount = try(function() return setup.MissionInfo.Briefing.Text:GetArrayNum() end) or 0
            for index = 1, math.min(briefingCount, 3) do
                local line = try(function() return setup.MissionInfo.Briefing.Text[index].Text:ToString() end)
                if type(line) == "string" and line ~= "" then lines[#lines + 1] = line end
            end
            local briefing = #lines > 0 and table.concat(lines, " ") or nil
            if briefing and #briefing > 400 then briefing = missions.cutRichText(briefing, 397) end
            -- FactionRewards is a TArray of structs on a data asset, read by
            -- index (a few entries at most), never iterated
            local loyalty = {}
            local count = try(function() return setup.FactionRewards:GetArrayNum() end) or 0
            for index = 1, math.min(count, 3) do
                local tag = try(function() return setup.FactionRewards[index].Faction.TagName:ToString() end)
                local value = try(function() return setup.FactionRewards[index].Loyalty end)
                if tag and type(value) == "number" and value ~= 0 then
                    loyalty[#loyalty + 1] = { faction = tag:match("([^%.]+)$"), value = value }
                end
            end
            return {
                uid = uid,
                title = title,
                faction = faction and faction:match("([^%.]+)$") or nil, -- Mission.Faction.UICS -> UICS
                kind = class:find("Operation", 1, true) and "operation" or "task",
                xp = type(xp) == "number" and xp > 0 and xp or nil,
                type = missionType and missionType:match("([^%.]+)$") or nil,
                hint = hint ~= "" and hint or nil,
                story = story or nil,
                briefing = briefing,
                loyalty = #loyalty > 0 and loyalty or nil,
            }
        end
    end
    return { uid = uid }
end

-- Missions that turned completed or failed between `before` and now.
-- `known` (uid -> true) skips missions already recorded for this raid.
function missions.changes(before, known)
    local now = missions.states()
    local done, failed = {}, {}
    for uid, state in pairs(now) do
        local was = before and before[uid]
        if not (known and known[uid]) and state ~= was then
            if state == "completed" or (state == "archived" and was ~= "completed") then
                done[#done + 1] = describe(uid)
            elseif state == "failed" then
                failed[#failed + 1] = describe(uid)
            end
        end
    end
    return done, failed
end

-- the state of every objective, by its id, with
-- the uid of its mission (the outer chain IRRMissionSequence < IRRMissionData,
-- log 0.29.3). Templates in the data assets (< IRRTaskSetup) have no mission
-- and are left out. The objects exist once per controller (hideout, lobby,
-- in game); an objective counts as done if any copy is done.
local HIDEOUT_KINDS = { "SellItem", "DeliverItem", "TradeInItem", "UpgradeHideoutUnit" }
local function missionOf(object)
    local outer = try(function() return object:GetOuter() end)
    for _ = 1, 3 do
        if not valid(outer) then return nil end
        local class = try(function() return outer:GetClass():GetFName():ToString() end) or ""
        if class == "IRRMissionData" then return guid(outer) end
        outer = try(function() return outer:GetOuter() end)
    end
end
function missions.objectiveStates()
    local result, count = {}, 0
    for _, object in ipairs(FindAllOf("IRRMissionObjective") or {}) do
        local full = try(function() return object:GetFullName() end) or ""
        if valid(object) and not full:find("Default__", 1, true) then
            local mission = missionOf(object)
            local id = mission and try(function()
                local value = object.ObjectiveId
                local parts = {}
                for _, key in ipairs({ "A", "B", "C", "D" }) do
                    parts[#parts + 1] = string.format("%08x", value[key] % 4294967296)
                end
                return table.concat(parts, "-")
            end)
            if id then
                local entry = result[id]
                if not entry then
                    local class = try(function() return object:GetClass():GetFName():ToString() end) or ""
                    local hideout = false
                    for _, kind in ipairs(HIDEOUT_KINDS) do
                        if class:find(kind, 1, true) then hideout = true end
                    end
                    entry = { mission = mission, done = false, hideout = hideout,
                        text = try(function() return object.Description:ToString() end) }
                    result[id] = entry
                    count = count + 1
                end
                if try(function() return object.bCompleted end) == true then entry.done = true end
            end
        end
    end
    return result, count
end

-- Objectives done between two snapshots: { id, mission, text, hideout }
function missions.objectivesDone(before, now)
    local done = {}
    for id, entry in pairs(now or {}) do
        local was = before and before[id]
        if entry.done and not (was and was.done) then
            done[#done + 1] = { id = id, mission = entry.mission, text = entry.text, hideout = entry.hideout or nil }
        end
    end
    table.sort(done, function(a, b) return tostring(a.text) < tostring(b.text) end)
    return done
end

-- The mission uids of some objectives (a raid's objectivesDone)
function missions.uidsOf(objectives)
    local uids = {}
    for _, objective in ipairs(objectives or {}) do uids[#uids + 1] = objective.mission end
    return uids
end


return function(helpers)
    log, try, valid = helpers.log, helpers.try, helpers.valid
    return missions
end
