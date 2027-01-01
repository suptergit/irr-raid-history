--[[
Hits dealt that the game does not tell. OnBulletImpact_MC names the target and
the bone of every bullet, CurrentData the health of an enemy, DeathData the
whole hit of a kill.

Guest of a co-op raid: the game keeps LastDamageData of the enemies on the host
only, so a guest had 0 hits. An own impact on a character is a hit; its damage
is what the health falls by within WAIT (shared, when several bullets struck
since the last look). The last hit of an own kill is the one of DeathData,
exact in everything. Grenades that do not kill cannot be seen this way.

Alone or as the host: LastDamageData holds only the last hit, and the mod looks
ten times a second. Of two bullets in between the first was lost (raid of
29.12.: 20 of 24 hits seen). Its impact is known, so it is added (hits.taken);
an impact without a hit of the game at the same time does not count.
]]

return function(deps)
    local log, try, valid, field = deps.log, deps.try, deps.valid, deps.field
    local shortName, className, now = deps.shortName, deps.className, deps.now
    local hits = {}

    local WAIT = 600 -- ms from the impact to the fall of the health
    local DYING = 1500 -- ms from health 0 to the death
    -- bone -> zone, the game's own (every hit of 1.0.7 and before: one zone per bone)
    local ZONES = {
        head = "Head", neck_01 = "Head", neck_02 = "Head",
        spine_03 = "Thorax", spine_04 = "Thorax", spine_05 = "Thorax", clavicle_l = "Thorax", clavicle_r = "Thorax",
        upperarm_l = "Thorax", upperarm_r = "Thorax",
        pelvis = "Stomach", spine_01 = "Stomach", spine_02 = "Stomach", lowerarm_l = "Stomach", lowerarm_r = "Stomach",
        hand_l = "LeftArm", hand_r = "RightArm", thigh_l = "LeftLeg", thigh_r = "RightLeg", calf_l = "LeftLeg", calf_r = "RightLeg",
        foot_l = "LeftFoot", foot_r = "RightFoot", ball_l = "LeftFoot", ball_r = "RightFoot",
    }
    function hits.zoneOf(bone) return ZONES[tostring(bone):lower()] end

    local current, guest, real -- the raid; joined someone else's; real hits arrive after all
    local pending, dead        -- target name -> its impacts not settled yet; names of the dead
    local ammoOf               -- weapon actor -> the round it fired last
    local frame, hooked, off = 0, false, false

    local counts               -- impacts, for the log
    local function count(key) counts[key] = (counts[key] or 0) + 1 end

    function hits.frame() frame = frame + 1 end
    function hits.shot(causer, ammo) if ammoOf then ammoOf[causer] = ammo end end
    function hits.guest() return guest == true end

    -- What was struck: the character itself or the one wearing the piece
    local function characterOf(result)
        local function strong(weak) return try(function() return weak:get() end) or try(function() return weak:Get() end) end
        local actor = strong(field(field(result, "HitObjectHandle"), "ReferenceObject"))
        if not valid(actor) then
            local component = strong(field(result, "Component"))
            actor = valid(component) and try(function() return component:GetOwner() end) or nil
        end
        for _ = 1, 3 do
            if not valid(actor) then return nil end
            local class = className(actor) or "?"
            if class:find("Character", 1, true) then return actor, class end
            actor = try(function() return actor:GetOwner() end)
        end
    end

    -- `who`: "own" or "mate"
    local function impact(weapon, who, parameter)
        local result = parameter:get()
        count(who)
        local target = characterOf(result)
        local name = target and shortName(target)
        if not name or dead[name] then return end
        count(who .. " on characters")
        local list = pending[name] or {}
        pending[name] = list
        local bone = try(function() return result.BoneName:ToString() end)
        local causer = shortName(try(function() return weapon:GetOwner() end))
        local last = list[#list]
        local again = last and last.frame == frame and last.causer == causer or false
        if again then return end -- one bullet through two zones, or pellets
        local function metres(v) return v and { deps.round(v.X / 100, 1), deps.round(v.Y / 100, 1), deps.round(v.Z / 100, 1) } end
        list[#list + 1] = { own = who == "own", ms = now(), frame = frame, bone = bone, causer = causer,
            at = try(function() return metres(result.ImpactPoint) end),
            from = who == "own" and try(function() return metres(deps.pawn():K2_GetActorLocation()) end) or nil,
            ammo = ammoOf[causer or ""] }
    end

    local function hook()
        if hooked then return end
        hooked = true
        local ok, problem = pcall(RegisterHook, "/Script/Test_C.WeaponComponent:OnBulletImpact_MC", function(context, _, result)
            if off or not current or not deps.recording() then return end
            local done, why = pcall(function()
                local weapon = context:get()
                local character = valid(weapon) and field(weapon, "CharacterRef")
                if not valid(character) then return end
                local who = deps.isLocal(character) and "own" or deps.isMate(character) and "mate"
                if who then impact(weapon, who, result) end
            end)
            if not done then
                off = true -- not again in this session
                log("Impacts not read: " .. tostring(why))
            end
        end)
        if not ok then log("Impacts unavailable: " .. tostring(problem)) end
    end

    -- Once a second in a raid
    function hits.sample(raid, controller)
        if raid ~= current then
            current, guest, real, pending, dead, ammoOf = raid, nil, false, {}, {}, {}
            counts = {}
            hook()
        end
        if guest == nil and valid(controller) then
            local authority = try(function() return controller:HasAuthority() end)
            if type(authority) == "boolean" then
                guest = not authority
                raid.guest = guest or nil
            end
        end
    end

    local function emit(entry, damage)
        if real or off then return end
        current.hitsWorkedOut = (current.hitsWorkedOut or 0) + 1
        deps.addHit(entry, damage)
    end

    -- The impacts on one character become hits; `fall`: the health they took together
    local function settle(entry, fall)
        local list = pending[entry.name]
        pending[entry.name] = nil
        for k, struck in ipairs(list or {}) do
            if struck.own then
                local at, from = struck.at, struck.from
                local pawn = deps.pawn()
                emit(entry, {
                    time = deps.round(struck.ms / 1000 + k / 1000, 3), damage = deps.round(fall / #list, 2),
                    bodyPart = hits.zoneOf(struck.bone), bone = struck.bone,
                    distance = at and from and deps.round(math.sqrt((at[1] - from[1]) ^ 2 + (at[2] - from[2]) ^ 2 + (at[3] - from[3]) ^ 2), 1) or nil,
                    instigator = shortName(pawn), instigatorClass = className(pawn), instigatorIsLocal = true,
                    causer = struck.causer, weapon = struck.causer and struck.causer:gsub("^BP_", "ID_"):gsub("_C_%d+$", "") or nil,
                    ammo = struck.ammo, at = at, from = from, workedOut = true,
                })
            end
        end
    end

    -- Alone or as the host, before a hit of the game is written down: the other
    -- impacts since the last look are hits it has overwritten
    function hits.taken(entry, attribute, hit)
        if not current or off or guest ~= false or entry.isLocal then return end
        local health = try(function() return attribute.CurrentData.BaseValue end)
        local before = entry.hitHealth
        entry.hitHealth = type(health) == "number" and health or nil
        local list = pending[entry.name]
        if not list then return end
        if hit.instigatorIsLocal then
            local found
            for k = #list, 1, -1 do
                if list[k].own and (not found or list[k].bone == hit.bone and list[found].bone ~= hit.bone) then found = k end
            end
            if found then table.remove(list, found) end
        end
        local fall = before and entry.hitHealth and before - math.max(0, health) or 0
        settle(entry, math.max(0, fall - (hit.damage or 0)))
    end

    -- On every poll of a living character other than the player; `hit`: a real
    -- one was just read. True when its health is gone: ask whether it is dead.
    function hits.watch(entry, attribute, hit)
        if not current or off or entry.isLocal then return false end
        local ms = now()
        if hit and hit.instigatorIsLocal then
            real = guest or real -- the game does tell a guest: its word counts from here
        end
        local list = pending[entry.name]
        entry.hitTurn = (entry.hitTurn or 0) + 1
        if not list and entry.hitTurn % 4 ~= 1 then return false end -- they are many
        local health = try(function() return attribute.CurrentData.BaseValue end)
        if type(health) ~= "number" then return false end
        if not guest then
            -- alone: hits.taken has settled what came with a hit of the game;
            -- an impact that is still here after another look took nothing
            if list and ms - list[#list].ms >= 200 then pending[entry.name] = nil end
            entry.hitHealth = health
            return false
        end
        local fall = entry.hitHealth and entry.hitHealth - health or 0
        if fall > 0.05 and health > 0.05 then
            if list then settle(entry, fall)
            else entry.looseFall = { amount = fall, ms = ms } end -- its impact may still come
        elseif health <= 0.05 then
            if fall > 0.05 then entry.lastFall = fall end
            if list and ms - list[1].ms > DYING then settle(entry, 0) end
            entry.hitHealth = health
            return list ~= nil
        elseif list and ms - list[1].ms >= WAIT then
            local loose = entry.looseFall
            settle(entry, loose and math.abs(list[1].ms - loose.ms) <= WAIT and loose.amount or 0)
            entry.looseFall = nil
        end
        entry.hitHealth = health
        return false
    end

    -- Before the death itself is written down
    function hits.death(entry, damage)
        if not current or off or entry.isLocal then return end
        if not guest then
            pending[entry.name] = nil
            if not tostring(entry.class or ""):find("Player", 1, true) then dead[entry.name or ""] = true end
            return
        end
        local own = damage and damage.instigatorIsLocal
        local list = pending[entry.name]
        if list and own then -- the last own impact is the kill
            for k = #list, 1, -1 do
                if list[k].own then table.remove(list, k) break end
            end
        end
        local left = entry.hitHealth and entry.hitHealth > 0.05 and entry.hitHealth or entry.lastFall or 0
        if list then settle(entry, math.max(0, left - (own and damage.damage or 0))) end
        if own then
            local last = {}
            for key, value in pairs(damage) do last[key] = value end
            emit(entry, last)
        end
        entry.hitHealth, entry.lastFall = nil, nil
        if not tostring(entry.class or ""):find("Player", 1, true) then dead[entry.name or ""] = true end
    end

    -- The end of a raid
    function hits.report(raid)
        if raid ~= current or not counts then return end
        local parts = {}
        for key, n in pairs(counts) do parts[#parts + 1] = key .. " " .. n end
        table.sort(parts)
        log("Hits worked out (" .. (guest and "guest" or "alone or host") .. "): " .. (raid.hitsWorkedOut or 0)
            .. " | impacts: " .. table.concat(parts, ", "))
    end

    return hits
end
