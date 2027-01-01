-- The raid in progress, saved once a minute (0.42.0).
-- lua5.4 tools/running-test.lua [raid file], from the repository root
local S = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/"
local decode = dofile(S .. "json.lua")
local function json(v)
    if type(v) == "table" then
        local out = {}
        if #v > 0 then for _, item in ipairs(v) do out[#out + 1] = json(item) end; return "[" .. table.concat(out, ",") .. "]" end
        for k, item in pairs(v) do out[#out + 1] = json(tostring(k)) .. ":" .. json(item) end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return type(v) == "string" and string.format("%q", v) or tostring(v)
end
local files, logs = {}, {}
os.remove = function(path) files[path] = nil end
local running = dofile(S .. "running.lua")({ json = json, path = "run", log = function(m) logs[#logs + 1] = m end,
    writeAtomic = function(path, text) files[path] = text; return true end,
    readJson = function(path)
        if not files[path] then return nil, "missing" end
        local ok, value = pcall(decode, files[path])
        if ok then return value, "ok" end
        return nil, "corrupt"
    end })
local raid = { startedAt = 1000, map = "Q", events = {}, track = {}, shots = {}, healed = 5, inventory = { start = { { id = "a" } } } }
for k = 1, 250 do raid.events[k] = { kind = "hit", n = k } end
local ms = 0
local function run(seconds)
    local written, polls = 0, 0
    for _ = 1, seconds * 10 do ms = ms + 100; if running.poll(raid, ms) then written = written + 1 end end
    return written
end
assert(run(59) == 0 and not files.run, "not before a minute")
-- events added while it is being written must not break it
ms = ms + 1000; running.poll(raid, ms)
assert(not files.run, "a long raid must be spread over polls")
raid.events[251] = { kind = "late" }
assert(run(2) == 1 and files.run, "saved after a minute")
local back = decode(files.run)
assert(#back.events == 251 and back.events[250].n == 250 and back.healed == 5 and back.inventory.start[1].id == "a" and back.snapshotAt, "content")
assert(run(180) == 3, "once a minute")
-- 0.44.1: a kill is safe after 10 s at most, a long fight costs one save in 10 s
for k = 1, 500 do raid.track[k] = { t = k } end
run(60)
raid.events[#raid.events + 1] = { kind = "kill" }
raid.track[500].s = 5 -- the last point may still change
raid.track[501] = { t = 501 }
run(12)
back = decode(files.run)
assert(back.events[#back.events].kind == "kill" and #back.track == 501 and back.track[500].s == 5 and back.track[1].t == 1, "a kill must be saved soon")
local saves = 0
for _ = 1, 60 do raid.events[#raid.events + 1] = { kind = "hit" }; saves = saves + run(1) end
assert(saves >= 5 and saves <= 6, "in a fight every 10 s: " .. saves)
for _ = 1, 2 do raid.events[#raid.events] = nil end
run(12)
while #raid.events > 251 do raid.events[#raid.events] = nil end
run(12)
local record = running.recover()
assert(record.unfinished and record.startedAt == 1000 and #record.events == 251, "recovered")
running.forget()
assert(running.recover() == nil, "nothing left")
raid = { startedAt = 2000, events = {} } -- the next raid starts its own minute
assert(run(59) == 0 and run(3) == 1 and decode(files.run).startedAt == 2000, "next raid")
files.run = "{ broken"
assert(running.recover() == nil and not files.run, "a broken file is dropped")
print("running-test ok")
