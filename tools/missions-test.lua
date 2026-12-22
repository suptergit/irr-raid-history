-- Checks missions.lua: which missions a raid completed or failed, from the
-- mission states before and after. Run from the repository root:
--   lua5.4 tools/missions-test.lua
local SCRIPTS = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"

local function guid(a) return { A = a, B = 2, C = 3, D = 4 } end
local function setup(title, faction, class)
    return {
        MissionInfo = { Title = { ToString = function() return title end },
            Hint = { ToString = function() return title == "OPR_205_RR" and "Search the quarry office" or "" end } },
        XPReward = title == "OPR_205_RR" and 250 or 0,
        MissionType = { TagName = { ToString = function() return "Mission.Type.Recon" end } },
        -- a TArray of structs: read by index, 1-based
        FactionRewards = title == "OPR_205_RR" and setmetatable({
            { Faction = { TagName = { ToString = function() return "Mission.Faction.UICS" end } }, Loyalty = 2 },
            { Faction = { TagName = { ToString = function() return "Mission.Faction.IGC" end } }, Loyalty = -0.5 },
        }, { __index = { GetArrayNum = function(self) return 2 end } }) or nil,
        Faction = { TagName = { ToString = function() return "Mission.Faction." .. faction end } },
        GetClass = function()
            return { GetFName = function() return { ToString = function() return class end } end }
        end,
    }
end
local function mission(a, state, title, faction, class)
    local m = { UID = guid(a), state = state, setup = setup(title, faction, class) }
    m.GetMissionState = function(self) return self.state end
    m.GetMissionSetup = function(self) return self.setup end
    m.GetFullName = function() return "IRRMissionData /Game/Hideout.IRRMissionData_" .. a end
    return m
end

-- 0 NotStarted, 1 InProgress, 2 Completed, 3 Failed, 4 Archived
local objects = {
    mission(1, 1, "RECONNAISSANCE - QUARRY", "IGC", "IRRTaskSetup"),
    mission(2, 1, "OPR_205_RR", "UICS", "IRROperationSetup"),
    mission(3, 1, "DIRTY WORK", "VLF", "IRRTaskSetup"),
    mission(4, 1, "EASY JOB", "VLF", "IRRTaskSetup"),
    { GetFullName = function() return "IRRMissionData /Script/IRR.Default__IRRMissionData" end },
}
function FindAllOf(name) return name == "IRRMissionData" and objects or {} end

local logs = {}
local missions = dofile(SCRIPTS .. "missions.lua")({
    log = function(m) logs[#logs + 1] = m end,
    try = function(fn) local ok, v = pcall(fn); if ok then return v end end,
    valid = function(o) return type(o) == "table" end,
})

local before, count = missions.states()
assert(count == 4, "expected 4 missions, the default object skipped; got " .. tostring(count))

-- During the raid: the operation and one task are completed, one task fails
objects[2].state = 2
objects[1].state = 2
objects[3].state = 3
local done, failed = missions.changes(before, {})
table.sort(done, function(a, b) return a.title < b.title end)
assert(#done == 2 and #failed == 1, "changes: " .. #done .. " done, " .. #failed .. " failed")
assert(done[1].title == "OPR_205_RR" and done[1].kind == "operation" and done[1].faction == "UICS", "operation")
assert(done[2].title == "RECONNAISSANCE - QUARRY" and done[2].kind == "task" and done[2].faction == "IGC", "task")
assert(failed[1].title == "DIRTY WORK", "failed mission")
-- details (0.21.3): XP, type, hint and reputation; none where the setup has none
assert(done[1].xp == 250 and done[1].type == "Recon" and done[1].hint == "Search the quarry office", "operation details")
assert(#done[1].loyalty == 2 and done[1].loyalty[1].faction == "UICS" and done[1].loyalty[2].value == -0.5, "reputation")
assert(done[2].xp == nil and done[2].hint == nil and done[2].loyalty == nil, "task without details")

-- Already recorded missions are not added again (re-check in the hideout)
local known = { [done[1].uid] = true, [done[2].uid] = true, [failed[1].uid] = true }
local again = missions.changes(before, known)
assert(#again == 0, "re-check added known missions")

-- Back in the hideout the game archives the completed task: nothing new
objects[1].state = 4
assert(#missions.changes(before, known) == 0, "archiving a recorded mission counted twice")

-- A mission completed only after the summary (set by the game in the hideout)
objects[4].state = 2
local late = missions.changes(before, known)
assert(#late == 1 and late[1].title == "EASY JOB", "late completion not found")

-- Briefing cut (0.29.7): never inside a tag, open tags closed again
local long = "The <strong>UICS</> said: <italic>" .. string.rep("x", 20) .. " <strongitalic>DALIA SLOAN</> and more</>"
local cut = missions.cutRichText(long, 50)
assert(not cut:find("<strongitali", 1, true) or cut:find("<strongitalic>", 1, true), "cut inside a tag: " .. cut)
local opens, closes = 0, 0
for tag in cut:gmatch("<([^>]*)>") do if tag:sub(1, 1) == "/" then closes = closes + 1 else opens = opens + 1 end end
assert(opens == closes and cut:find("...", 1, true), "tags not balanced after the cut: " .. cut)
assert(missions.cutRichText("short", 50) == "short", "short text changed")

-- Objectives (0.29.3, backlog no. 20): one log line each, later only changes
local sequence = { GetFullName = function() return "IRRMissionSequence /Game/Hideout.Seq_1" end,
    GetOuter = function() return objects[2] end,
    GetClass = function() return { GetFName = function() return { ToString = function() return "IRRMissionSequence" end } end } end }
local function objective(a, class, description, done)
    return { ObjectiveId = guid(a), bCompleted = done, bOptional = false, bShared = false,
        Description = { ToString = function() return description end },
        ProgressVariable = { Value = 0 }, TargetVariable = { Value = 1 },
        OwningMissionSequence = sequence,
        GetAddress = function() return "objective " .. a end,
        GetOuter = function() return sequence end,
        GetFullName = function() return class .. " /Game/Hideout.Objective_" .. a end,
        GetClass = function() return { GetFName = function() return { ToString = function() return class end } end } end }
end
local field = objective(11, "BP_IRRObjective_InvestigateArea_C", "Kill all enemies near the docks.", false)
local deliver = objective(12, "BP_IRRObjective_DeliverItem_C", "Buy Missing Supplies and turn them in.", false)
local objectives = { field, deliver }
function FindAllOf(name)
    if name == "IRRMissionData" then return objects end
    if name == "IRRMissionObjective" then return objectives end
    return {}
end
field.bCompleted = true

-- Objective states with their mission (0.29.11, backlog no. 20)
objects[2].GetClass = function() return { GetFName = function() return { ToString = function() return "IRRMissionData" end } end } end
field.bCompleted = false
local before, count = missions.objectiveStates()
assert(count == 2, "objective states: " .. tostring(count))
local fieldId, deliverId
for id, entry in pairs(before) do
    if entry.hideout then deliverId = id else fieldId = id end
end
assert(fieldId and deliverId, "the deliver objective must count as a hideout objective")
assert(before[fieldId].mission == "00000002-00000002-00000003-00000004", "mission of an objective: " .. tostring(before[fieldId].mission))
field.bCompleted = true
local after = missions.objectiveStates()
local done = missions.objectivesDone(before, after)
assert(#done == 1 and done[1].id == fieldId and not done[1].hideout, "field objective done in the raid")
assert(#missions.objectivesDone(after, after) == 0, "nothing new done")
assert(missions.uidsOf(done)[1] == before[fieldId].mission, "uids of the objectives")
-- a template in a data asset (outer IRRTaskSetup) has no mission and is left out
local template = objective(13, "BP_IRRObjective_Kill_C", "Template", true)
template.GetOuter = function() return { GetClass = function() return { GetFName = function() return { ToString = function() return "IRRTaskSetup" end } end } end, GetOuter = function() return nil end } end
objectives[#objectives + 1] = template
local _, withTemplate = missions.objectiveStates()
assert(withTemplate == 2, "template objective counted")

print("missions-test ok: completed task and operation, failed mission, re-check without duplicates, objectives logged, objective states")
