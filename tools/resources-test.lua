-- Resources collected in a raid (0.42.1). lua5.4 tools/resources-test.lua, from the repository root
local S = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local function try(f) local ok, v = pcall(f); if ok then return v end end
local yes = function() return true end
local function named(n) return { ToString = function() return n end } end
local kindOf, calls, have = "IntProperty", 0, { Concrete = 100, Food = 0, Metal = 900, Oil = 50 }
local function property(name, class)
    return { GetFName = function() return named(name) end, GetClass = function() return { GetFName = function() return named(class) end } end }
end
StaticFindObject = function(path)
    if path:find(":", 1, true) then
        return { IsValid = yes, ForEachProperty = function(_, f) f(property("ResourceTag", "StructProperty")); f(property("ReturnValue", kindOf)) end }
    end
    return { IsValid = yes, ResourceTag = { kind = path:match("([^_]+)$") } }
end
FindAllOf = function() return nil end
local component = { IsValid = yes, GetAmount = function(_, tag) calls = calls + 1; return have[tag.kind] end }
local logs, there = {}, true
local function load()
    return dofile(S .. "resources.lua")({ log = function(m) logs[#logs + 1] = m end, try = try, valid = function(o) return o ~= nil and o ~= false and o.IsValid ~= nil end,
        field = function(o, k) return o[k] end, pawn = function() return there and { IsValid = yes, BP_ResourceComponent = component } or nil end })
end
local resources, ms = load(), 0
local function run(raid, seconds) for _ = 1, seconds * 10 do ms = ms + 100; resources.poll(raid, ms) end end
local raid = {}
run(raid, 4); assert(not raid.resources and calls == 0, "not before the raid has settled")
run(raid, 8); assert(raid.resources.start.Metal == 900, "start")
have.Metal, have.Concrete = 1200, 200
run(raid, 6)
local history = dofile(S .. "history.lua")
local list = history.resources(raid)
assert(#list == 2 and list[1].kind == "Concrete" and list[1].n == 100 and list[2].kind == "Metal" and list[2].n == 300, "collected, in order")
assert(raid.resources.start.Metal == 900, "the start stays")
there = false; run(raid, 12)
assert(raid.resources.last.Metal == 1200, "the last amounts stay when the player is gone")
there = true
local second = {}; run(second, 12); assert(second.resources.start.Metal == 1200, "the next raid has its own start")
-- marked on the map, but the store is full: counted once each
local function mark(n, tag, amount, done) return { IsValid = yes, GetFullName = function() return "R" .. n end, ["Collected?"] = done, Amount = amount, ["Resource Tag"] = { TagName = named(tag) } } end
local map = { mark(1, "Resource.Metal", 300, true), mark(2, "Resource.Oil", 100, false) }
FindAllOf = function(kind) return kind == "BP_ResourceActor_C" and map or nil end
run(second, 20)
list = history.resources(second)
assert(#list == 1 and list[1].kind == "Metal" and list[1].n == 300, "marked")
map[2]["Collected?"] = true; have.Oil = 150; run(second, 12)
list = history.resources(second)
assert(#list == 2 and list[2].kind == "Oil" and list[2].n == 100, "marked and credited must not count twice")
-- other parameters than expected: never called
kindOf, calls, resources = "StructProperty", 0, load()
local third = {}; run(third, 30); assert(calls == 0 and not third.resources, "GetAmount must not be called")
assert(history.resources({}) == nil and history.resources({ resources = { start = { Metal = 5 }, last = { Metal = 5 } } }) == nil, "older raids, nothing collected")
print("resources-test ok")
