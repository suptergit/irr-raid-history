--[[
Co-op: the other players of a raid and where they are, once a second, for the
raid map and the Raid List.

raid.mates     { { name, host, index, actors, shots }, ... }
raid.mateTrack { { m = index in mates, t, x, y, z }, ... } in time order
raid.coop      { host, authority, players, me = names of the own actors }

Alone nothing of it runs but one search every 5 s. No object is kept.
]]

return function(deps)
    local log, try, valid, field = deps.log, deps.try, deps.valid, deps.field
    local address, shortName = deps.address, deps.shortName
    local coop = {}

    local PLAYER = "BP_IRR_PlayerCharacter_C"
    local SETTLE, ALONE_EVERY = 20, 5 -- seconds
    local MAX_POINTS = 14400

    local current          -- the raid the state below belongs to
    local own, ownId       -- names of the own actors, the own player id
    local ids, byName      -- player id / actor name -> index in raid.mates
    local byAddress        -- address of a mate's pawn -> index, anew every second
    local last, ticks

    local function reset(raid)
        current, own, ownId, ids, byName, byAddress = raid, {}, nil, {}, {}, {}
        last, ticks = {}, 0
    end

    function coop.active() return current ~= nil and current.coop ~= nil end

    local function playerId(state)
        local id = valid(state) and field(state, "PlayerId")
        return type(id) == "number" and id > 0 and id or nil
    end

    local function begin(raid, controller, state)
        local authority = valid(controller) and try(function() return controller:HasAuthority() end)
        raid.mates, raid.mateTrack = {}, {}
        raid.coop = { host = valid(state) and field(state, "bIsHost") == true, authority = authority == true,
            players = 1 }
        log("Co-op raid: this player is the " .. (raid.coop.host and "host" or "guest")
            .. ", authority " .. tostring(raid.coop.authority))
    end

    -- Once a second in a raid; `clock` = seconds since its start
    function coop.sample(raid, controller, clock)
        if raid ~= current then reset(raid) end
        ticks = ticks + 1
        local ownPawn = valid(controller) and field(controller, "Pawn")
        local ownState = valid(controller) and field(controller, "PlayerState")
        -- after the own death the body is nobody's: its name is remembered
        if valid(ownPawn) then
            own[shortName(ownPawn) or ""] = true
            own[shortName(controller) or ""] = true
        end
        if raid.coop then -- who helped a mate up
            local names = {}
            for name in pairs(own) do if name ~= "" then names[#names + 1] = name end end
            table.sort(names)
            raid.coop.me = names
        end
        ownId = playerId(ownState) or ownId
        if clock < SETTLE or (not raid.coop and ticks % ALONE_EVERY ~= 0) then return end

        local present = {}
        byAddress = {}
        for _, pawn in ipairs(FindAllOf(PLAYER) or {}) do
            local full = valid(pawn) and try(function() return pawn:GetFullName() end) or ""
            local name = full ~= "" and shortName(pawn) or nil
            if name and not own[name] and not full:find("Default__", 1, true) and not full:find("_GEN_VARIABLE", 1, true) then
                local state = field(pawn, "PlayerState")
                local id = playerId(state)
                local index = id and ids[id] or byName[name]
                -- a pawn without a player that was never one's is no mate
                if not index and id and id ~= ownId then
                    if not raid.coop then begin(raid, controller, ownState) end
                    index = #raid.mates + 1
                    raid.mates[index] = { actors = {}, shots = 0 }
                    ids[id] = index
                    raid.coop.players = index + 1
                    log("Co-op: player " .. (index + 1) .. " found")
                end
                if index then
                    local mate = raid.mates[index]
                    if not byName[name] then
                        byName[name] = index
                        mate.actors[#mate.actors + 1] = name
                    end
                    -- the attacker of a hit may be the controller (known to the host only)
                    local steering = field(pawn, "Controller")
                    local steeringName = valid(steering) and shortName(steering)
                    if steeringName and not byName[steeringName] then
                        byName[steeringName] = index
                        mate.actors[#mate.actors + 1] = steeringName
                    end
                    if id and not mate.name then
                        local text = try(function() return state.PlayerNamePrivate:ToString() end)
                        if type(text) == "string" and text ~= "" then mate.name = text end
                        mate.host = field(state, "bIsHost") == true
                        local number = field(state, "PlayerIndex") -- the game's colour of the player
                        mate.index = type(number) == "number" and number or nil
                    end
                    byAddress[address(pawn)] = index
                    -- a body left behind counts only while the player has no other pawn
                    if id or not present[index] then
                        local at = try(function()
                            local v = pawn:K2_GetActorLocation()
                            return { v.X / 100, v.Y / 100, v.Z / 100 }
                        end)
                        if at then present[index] = at end
                    end
                end
            end
        end
        for index, at in pairs(present) do
            local before = last[index]
            local far = not before or (at[1] - before[1]) ^ 2 + (at[2] - before[2]) ^ 2 + (at[3] - before[3]) ^ 2 >= 0.25
            if #raid.mateTrack < MAX_POINTS and (far or clock - before.t >= 15) and not (before and clock <= before.t) then
                at.t = clock
                last[index] = at
                raid.mateTrack[#raid.mateTrack + 1] = { m = index, t = clock,
                    x = deps.round(at[1], 1), y = deps.round(at[2], 1), z = deps.round(at[3], 1) }
            end
        end
    end

    -- A round was fired by this character (not the own one)
    function coop.shot(character)
        if not coop.active() then return end
        local index = byAddress[address(character) or false]
        if index then current.mates[index].shots = current.mates[index].shots + 1 end
    end
    function coop.isMate(character) return coop.active() and byAddress[address(character) or false] ~= nil end

    return coop
end
