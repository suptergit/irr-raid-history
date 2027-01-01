--[[
The raid being played, saved once a minute, and 10 s after the last save if
something happened since: after a crash
only the last seconds are missing. The raid goes to raid-running.json in
small pieces over several polls, so it costs no frame time that shows. Once
the raid is in the history the file is deleted; if the mod finds one when it
loads, the game ended in the middle of that raid, and it becomes a raid with
the outcome "unfinished".
]]

return function(deps)
    local json, writeAtomic, readJson, path, log = deps.json, deps.writeAtomic, deps.readJson, deps.path, deps.log
    local running = {}
    local EVERY, SOON, PIECES = 60000, 10000, 40 -- ms between two saves, with new events; list items per poll
    local job, raidOfJob, nextAt, savedAt, events
    local way = {} -- the points of the ways (own, mates) as text, per list: they no longer change, only the last one may

    -- On every poll in a raid; `now` in ms. True when a file was written.
    function running.poll(raid, now)
        if raid ~= raidOfJob then raidOfJob, job, nextAt, savedAt, events, way = raid, nil, now + EVERY, now, #(raid.events or {}), {} end
        if not job then
            local count = #(raid.events or {})
            if now < nextAt and (count == events or now < savedAt + SOON) then return false end
            nextAt, savedAt, events = now + EVERY, now, count
            local keys = {}
            for key in pairs(raid) do keys[#keys + 1] = key end
            table.sort(keys)
            job = { keys = keys, k = 1, i = 1, out = { '"snapshotAt": ' .. os.time() }, items = {} }
        end
        local work = 0
        while job.k <= #job.keys do
            local key = job.keys[job.k]
            local value = raid[key]
            if type(value) == "table" and #value > 0 then -- events, the way: the long lists
                while job.i <= #value do
                    if work >= PIECES then return false end
                    local texts = (key == "track" or key == "mateTrack") and (way[key] or {}) or nil
                    if texts then way[key] = texts end
                    local known = texts and texts[job.i]
                    local text = known or json(value[job.i])
                    if texts and job.i < #value then texts[job.i] = text end
                    job.items[#job.items + 1], work = text, work + (known and 0.05 or 1)
                    job.i = job.i + 1
                end
                job.out[#job.out + 1] = json(key) .. ": [\n" .. table.concat(job.items, ",\n") .. "\n]"
            else
                if work >= PIECES then return false end
                if value ~= nil then job.out[#job.out + 1] = json(key) .. ": " .. json(value) end
                work = work + (type(value) == "table" and PIECES / 2 or 1)
            end
            job.k, job.i, job.items = job.k + 1, 1, {}
        end
        local ok, problem = writeAtomic(path, "{\n" .. table.concat(job.out, ",\n") .. "\n}\n")
        job = nil
        if not ok and not running.failed then
            running.failed = true
            log("Raid in progress not saved: " .. tostring(problem))
        end
        return ok
    end

    function running.forget()
        os.remove(path)
        os.remove(path .. ".tmp")
    end

    -- The raid the game did not get to finish, or nil
    function running.recover()
        local record, status = readJson(path)
        if status == "corrupt" then
            log("The raid in progress could not be read, it is dropped")
            running.forget()
        end
        if type(record) ~= "table" or type(record.startedAt) ~= "number" then return nil end
        record.unfinished, record.saved, record.savedBecause = true, true, "recovered"
        return record
    end

    return running
end
