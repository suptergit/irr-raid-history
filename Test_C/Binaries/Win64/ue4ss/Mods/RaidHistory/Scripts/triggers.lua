--[[
The game says when something changed, measured in the
raid of 2026-12-20 16:04:

  InventoryComponent:HandleItemUpdated      every change of an inventory: looted,
      dropped, moved, reloaded, about 5 times a shot (17 shots/s), and
      thousands of times while a map loads, also for the AI
  ItemSnapComponent:OnCaptureItemFinished   a new picture of an item is ready

The hooks only leave a note; the poll reads later. So a burst costs no more
than one change.
]]

return function(deps)
    local log, address, now = deps.log, deps.address, deps.now
    local triggers = {
        own = nil,       -- address of the player's inventory component (main.lua)
        changed = false, -- the player's inventory changed since it was last read
        changedAt = 0,   -- and when (ms)
        onPicture = nil, -- called when a picture is ready
        works = false,   -- false: read by the clock as before
    }

    local function hook(path, action)
        local ok, problem = pcall(RegisterHook, "/Script/Test_C." .. path, function(context) pcall(action, context) end)
        if not ok then log("Trigger " .. path .. " not available: " .. tostring(problem)) end
        return ok
    end

    function triggers.start()
        triggers.works = hook("InventoryComponent:HandleItemUpdated", function(context)
            if triggers.own and address(context:get()) == triggers.own then
                triggers.changed, triggers.changedAt = true, now()
            end
        end)
        triggers.pictures = hook("ItemSnapComponent:OnCaptureItemFinished", function()
            if triggers.onPicture then triggers.onPicture() end
        end)
    end

    -- Is it time to read the inventory? `readAt`: when it was last read (ms).
    -- After a change once it has been quiet for a second, in a fight every 5 s,
    -- and once a minute in case a change came without a trigger.
    local QUIET, BUSY, SAFETY, CLOCK = 1000, 5000, 60000, 15000
    function triggers.due(readAt)
        local since = now() - readAt
        if not triggers.works then return since >= CLOCK end
        if triggers.changed and (now() - triggers.changedAt >= QUIET or since >= BUSY) then return true end
        return since >= SAFETY
    end

    return triggers
end
