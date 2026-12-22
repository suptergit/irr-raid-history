--[[
Personal bests across raids, kept in records.json next to the raid files.
Pure Lua: main.lua reads and writes the file, this module only compares.

A value counts as a new record when it beats the stored best. The very
first raid sets the bests without calling them records.
]]

local records = {}

local MIN_SHOTS_FOR_ACCURACY = 30 -- a few lucky shots are no accuracy record
records.MIN_KILLS = 20 -- for the fewest hits per kill: 1.00 is easy with a few kills
records.LOWER = { fewestHits = true } -- here the lower value wins

-- Values of one raid that can become a personal best
local function valuesOf(model)
    return {
        longestKill = model.longestKill,
        mostKills = #model.kills,
        fewestHits = #model.kills >= records.MIN_KILLS and (model.hits or 0) > 0 and model.hits / #model.kills or nil,
        bestAccuracy = model.shots >= MIN_SHOTS_FOR_ACCURACY and model.accuracy or nil,
    }
end

function records.better(key, value, best)
    if type(best) ~= "number" then return true end
    if records.LOWER[key] then return value < best - 1e-6 end
    return value > best
end

-- Returns the updated bests and the set of records beaten in this raid
function records.compare(old, model)
    old = type(old) == "table" and old or {}
    local updated, beaten = {}, {}
    for key, value in pairs(old) do updated[key] = value end
    local earlierRaids = tonumber(old.raids) or 0
    updated.raids = earlierRaids + 1
    for key, value in pairs(valuesOf(model)) do
        if type(value) == "number" and value > 0 and records.better(key, value, old[key]) then
            updated[key] = value
            if earlierRaids > 0 then beaten[key] = true end
        end
    end
    return updated, beaten
end

return records
