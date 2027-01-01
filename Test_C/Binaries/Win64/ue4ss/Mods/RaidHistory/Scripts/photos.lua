--[[
Weapon photos for the Loadout. Weapons have no icon file: the game
photographs each one with its attachments and shows the picture in its
inventory cells (W_InventoryItem_C.IconTexture, a render target). While an
inventory is open, this module saves these pictures, one at a time:

  photo-<item>-<uid>.png    the latest photo of one weapon
  photo-<item>.png          the latest photo of a carried weapon of this kind
  photo-<item>-c<key>.png   the weapon with exactly these attachments

The last one is what a raid shows: its key comes from the attachments in the
raid file (gearview.photoKey), so a raid keeps its picture when the weapon is
rebuilt later. `keep` writes it when the inventory of a raid was read.
Widgets and render targets are looked up for every sweep and never kept.

The engine writes the photos too dark; bright.lua corrects the files in the
hideout, a few milliseconds per frame. In a raid saving one costs up to
0.1 s, so there only a weapon without a photo of its attachments is saved.
]]

return function(deps)
    local log, valid, field, dir, gearview, clock = deps.log, deps.valid, deps.field, deps.dir, deps.gearview, deps.now
    local bright = deps.bright
    local photos = {}
    local dark = {}       -- photos to correct: { png, files = { name = true } }
    local want = {}       -- uid -> true: this weapon of the raid has no photo as it is now
    -- ms: is an inventory open; between sweeps (other weapons scroll into
    -- view); with more to save or a new picture ready
    local CHECK, SWEEP, NEXT = 1000, 5000, 300
    local EMPTY = 6000    -- bytes: a picture without a weapon is smaller (weapons: 32 kB and more)
    local TEMP = "photo-new.png"
    local known = {}      -- uid -> { target, drawn, saved, unused }: what was saved in this session
    local wait, open = 0, false
    local drawn = 0       -- counts the pictures the game has finished: carried weapons are saved again

    local function size(name)
        local file = io.open(dir .. name, "rb")
        if not file then return nil end
        local bytes = file:seek("end")
        file:close()
        return bytes
    end

    local function copy(from, to)
        local source = io.open(dir .. from, "rb")
        local bytes = source and source:read("a")
        if source then source:close() end
        local target = bytes and io.open(dir .. to, "wb")
        if not target then return false end
        target:write(bytes)
        target:close()
        return true
    end

    -- The files in `names` hold this photo of the engine. A file belongs to the
    -- newest photo only.
    local function correct(png, names)
        local files = {}
        for _, name in ipairs(names) do
            for k = #dark, 1, -1 do
                dark[k].files[name] = nil
                if not next(dark[k].files) then table.remove(dark, k) end
            end
            files[name] = true
        end
        dark[#dark + 1] = { png = png, files = files }
    end
    local function holder(name)
        for _, job in ipairs(dark) do if job.files[name] then return job end end
    end

    -- A photo is about to be shown: one of an earlier session may still be dark
    function photos.check(name)
        if not bright or holder(name) then return end
        local file = io.open(dir .. name, "rb")
        if not file then return end
        local png = file:read(64)
        if png and not bright.is(png) then
            png = png .. (file:read("a") or "")
            correct(png, { name })
        end
        file:close()
    end

    -- In the hideout, on every frame: up to 3 ms of correcting
    function photos.work()
        local job = dark[1]
        if not job then return end
        local started = os.clock()
        if not job.run then job.run = bright.job(job.png) end
        local ok, png, problem
        repeat
            ok, png, problem = coroutine.resume(job.run)
        until coroutine.status(job.run) == "dead" or os.clock() - started >= 0.003
        if coroutine.status(job.run) ~= "dead" then return end
        table.remove(dark, 1)
        if not ok or not png then
            log("Weapon photo not corrected: " .. tostring(ok and problem or png))
            return
        end
        for name in pairs(job.files) do
            local file = io.open(dir .. "photo-bright.tmp", "wb")
            if file then
                file:write(png)
                file:close()
                os.remove(dir .. name)
                os.rename(dir .. "photo-bright.tmp", dir .. name)
            end
        end
    end

    -- The weapons in the open inventory; in a raid only the player's own. The
    -- game has a limited number of render targets and uses them again: one
    -- that two items show belongs to neither for sure.
    local function onScreen(read, own)
        local found, users = {}, {}
        for _, widget in ipairs(FindAllOf("W_InventoryItem_C") or {}) do
            local item = valid(widget) and field(widget, "ContainerItem")
            local uid = item and read.uid(field(item, "ItemUID"))
            local icon = uid and uid:find("[1-9a-f]") and field(widget, "IconTexture")
            if valid(icon) then
                local target = icon:GetAddress()
                if users[target] == nil then users[target] = uid elseif users[target] ~= uid then users[target] = false end
                local path = (read.fullName(field(item, "ItemDefinition")) or ""):match("(/%S+)$")
                if path and gearview.kindOf(gearview.placeOf(path, field(item, "ItemDefinition"))) == "weapon" and (not own or own[uid])
                    -- only a render target can be written to a file by the engine
                    and (read.className(icon) or ""):find("RenderTarget", 1, true) then
                    found[#found + 1] = { icon = icon, target = target, uid = uid,
                        id = path:match("([^%.:/]+)$"), worn = field(widget, "bEquipped") == true }
                end
            end
        end
        local sure = {}
        for _, weapon in ipairs(found) do
            if users[weapon.target] then sure[#sure + 1] = weapon end
        end
        return sure
    end

    local function save(weapon, read)
        local entry = known[weapon.uid] or {}
        known[weapon.uid] = entry
        entry.target, entry.drawn = weapon.target, drawn
        local library = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        local context = read.context()
        if not valid(library) or not valid(context) then return end
        os.remove(dir .. TEMP)
        local ok, problem = pcall(function() library:ExportRenderTarget(context, weapon.icon, dir, TEMP) end)
        local bytes = size(TEMP)
        if not bytes or bytes < EMPTY then
            os.remove(dir .. TEMP)
            if not entry.failed then
                entry.failed = true
                log("Weapon photo: nothing usable for " .. weapon.id .. " (" .. (ok and tostring(bytes) .. " bytes" or tostring(problem)) .. ")")
            end
            return
        end
        local name = "photo-" .. weapon.id .. "-" .. weapon.uid .. ".png"
        os.remove(dir .. name)
        if not os.rename(dir .. TEMP, dir .. name) then return end
        entry.unused, entry.saved = true, clock()
        local names = { name }
        if weapon.worn and copy(name, "photo-" .. weapon.id .. ".png") then names[2] = "photo-" .. weapon.id .. ".png" end
        if bright then
            local file = io.open(dir .. name, "rb")
            if file then
                correct(file:read("a"), names)
                file:close()
            end
        end
        if photos.onSaved then photos.onSaved() end
    end

    -- How urgent a photo is: never saved or redrawn elsewhere, then the
    -- carried ones if the game has made new pictures; nil = not needed now
    local function urgency(weapon, own)
        if own and not want[weapon.uid] then return nil end
        local entry = known[weapon.uid]
        if not entry or entry.target ~= weapon.target then return weapon.worn and 3 or 2 end
        if weapon.worn and entry.drawn ~= drawn then return 1 end
    end

    local function sweep(read, own, closing)
        local due = {}
        for k, weapon in ipairs(onScreen(read, own)) do
            local rank = urgency(weapon, own)
            if rank then due[#due + 1] = { rank = rank, k = k, weapon = weapon } end
        end
        table.sort(due, function(a, b)
            if a.rank ~= b.rank then return a.rank > b.rank end
            return a.k < b.k
        end)
        for k = 1, math.min(#due, closing and 3 or 1) do save(due[k].weapon, read) end
        return #due > 1
    end

    -- On every poll. `own`: the uids of the player's items in a raid, else nil
    function photos.poll(ms, read, own)
        wait = wait - ms
        if wait > 0 then return end
        wait = CHECK
        local controller = read.context()
        local cursor = valid(controller) and field(controller, "bShowMouseCursor") == true
        if cursor then
            open = true
            wait = sweep(read, own, false) and NEXT or SWEEP
        elseif open then
            open = false
            sweep(read, own, true) -- just closed: its cells may still be there
        end
    end

    -- The game has finished a picture (triggers.lua); also called when a photo
    -- of the weapon as it is now is missing
    function photos.redrawn()
        drawn = drawn + 1
        if open then wait = math.min(wait, NEXT) end
    end

    -- A map change: the render targets are new ones. Saved files stay.
    function photos.forget()
        open, wait, want = false, CHECK, {}
        for _, entry in pairs(known) do entry.target = nil end
    end

    -- The inventory of a raid was read: the photo of each weapon under its
    -- attachments. At the start the latest photo counts, later only one taken
    -- since the inventory last changed (`changedAt`, ms).
    function photos.keep(list, paths, atStart, changedAt, looks)
        local again = false
        want = {}
        for _, node in ipairs(gearview.weapons(list, paths, looks)) do
            local uid, id = node.item.uid, node.item.id
            local latest = uid and ("photo-" .. id .. "-" .. uid .. ".png")
            local name = gearview.photoKey(node) .. ".png"
            local entry = known[uid or ""]
            local missing = not size(name)
            local wanted
            if atStart then wanted = entry and entry.saved and (missing or entry.unused) -- never one of an earlier session
            else
                wanted = missing and entry and entry.saved and entry.saved > (changedAt or 0)
                again = again or (missing and not wanted)
            end
            if latest and wanted and size(latest) and copy(latest, name) then
                if entry then entry.unused = nil end
                local job = holder(latest)
                if job then job.files[name] = true end
            elseif missing and uid then
                want[uid] = true
            end
        end
        if again and open then photos.redrawn() end
    end

    return photos
end
