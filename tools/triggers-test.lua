-- The game's signals for a changed inventory and a new picture (0.40.0).
-- lua5.4 tools/triggers-test.lua, from the repository root
local hooks, ms = {}, 0
local function load()
    return dofile("Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/triggers.lua")({ log = function() end,
        address = function(o) return o.at end, now = function() return ms end })
end
RegisterHook = function(path, f) hooks[path:match("[^:]+$")] = f end
local triggers = load()
triggers.start()
triggers.own = 7
local function fire(at) hooks.HandleItemUpdated({ get = function() return { at = at } end }) end
assert(not triggers.due(0), "nothing changed")
for _ = 1, 5000 do fire(8) end -- the AI's inventories while a map loads
hooks.HandleItemUpdated({ get = function() error("gone") end }) -- must not reach the game
assert(not triggers.changed, "other inventories do not count")
ms = 10000; fire(7)
ms = 10500; assert(not triggers.due(9000), "not before it is quiet")
ms = 11000; assert(triggers.due(9000), "a second after the last change")
-- 900 rounds a minute for 20 s: a read every 5 s
local readAt, reads = 11000, 0
triggers.changed = false
for step = 1, 200 do
    ms = 11000 + step * 100
    fire(7)
    if triggers.due(readAt) then reads, readAt, triggers.changed = reads + 1, ms, false end
end
assert(reads == 4, "reads while shooting for 20 s: " .. reads)
triggers.changed = false
ms = readAt + 59000; assert(not triggers.due(readAt), "quiet: no read")
ms = readAt + 60000; assert(triggers.due(readAt), "once a minute anyway")
local pictures = 0
triggers.onPicture = function() pictures = pictures + 1 end
hooks.OnCaptureItemFinished({})
assert(pictures == 1, "a new picture must be reported")
RegisterHook = function() error("not found") end
triggers = load(); triggers.start(); ms = 0
assert(not triggers.works and not triggers.due(0), "by the clock")
ms = 15000; assert(triggers.due(0), "without triggers every 15 s")
print("triggers-test ok")
