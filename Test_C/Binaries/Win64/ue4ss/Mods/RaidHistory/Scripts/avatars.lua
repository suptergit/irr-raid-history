--[[
The Steam pictures of the players. The game shows them in the group bar at the
top right (W_IRR_PartyPlayer_C); the mod saves each once per session as
avatar-<key>.png, so the Raid List can show who was in a raid later. The key
is made from the player's name, the name itself is in no file name.

The picture is a plain texture, which the engine cannot write to a file. It is
drawn into a render target with the engine's material for widgets in the
world, and that is saved (like the weapon photos). In the hideout only.
Widgets and textures are looked up anew every time and never kept.
]]

return function(deps)
    local log, try, valid, field, dir = deps.log, deps.try, deps.valid, deps.field, deps.dir
    local avatars = {}
    local EVERY = 5000 -- ms between two looks at the group bar
    local SIZE = 64
    local RGBA8_SRGB = 3 -- ETextureRenderTargetFormat
    local MATERIAL = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque_OneSided.Widget3DPassThrough_Opaque_OneSided"
    local TEMP = "avatar-new.png"
    local wait, saved, tries, off, told = 0, {}, {}, false, {}

    local function once(message)
        if not told[message] then told[message] = true; log(message) end
    end

    function avatars.file(name)
        local a, b = 5381, 52711
        for k = 1, #name do
            local byte = name:byte(k)
            a, b = (a * 33 + byte) & 0xffffffff, (b * 31 + byte) & 0xffffffff
        end
        return string.format("avatar-%08x%08x.png", a, b)
    end

    local function exists(name)
        local file = io.open(dir .. name, "rb")
        if not file then return false end
        file:close()
        return true
    end

    -- The picture of one entry of the bar. The game's own icons (an empty
    -- place, a picture still loading) lie under /Game/, a Steam picture is in
    -- no package.
    local function pictureOf(widget)
        local button = field(widget, "W_IRR_Button_Small")
        if not valid(button) then return nil end
        for _, find in ipairs({ function() return button.Icon.Brush.ResourceObject end,
            function() return button.IconBrush.ResourceObject end,
            function() return button.WidgetContent.Brush.ResourceObject end }) do
            local texture = try(find)
            local name = valid(texture) and try(function() return texture:GetFullName() end) or ""
            if name:find("^Texture2D") and name:find("/Engine/Transient", 1, true) then return texture end
        end
    end

    local function save(texture, name)
        local context = deps.context()
        local library = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        local materials = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
        local parent = StaticFindObject(MATERIAL)
        if not valid(parent) then parent = try(function() return LoadAsset(MATERIAL) end) end
        if not (valid(context) and valid(library) and valid(materials) and valid(parent)) then return false, "no material" end
        local material = materials:CreateDynamicMaterialInstance(context, parent, FName("None"), 0)
        if not valid(material) then return false, "no material instance" end
        material:SetTextureParameterValue(FName("SlateUI"), texture)
        material:SetVectorParameterValue(FName("TintColorAndOpacity"), { R = 1, G = 1, B = 1, A = 1 })
        local target = library:CreateRenderTarget2D(context, SIZE, SIZE, RGBA8_SRGB, { R = 0, G = 0, B = 0, A = 1 }, false, false)
        if not valid(target) then return false, "no render target" end
        os.remove(dir .. TEMP)
        local ok, problem = pcall(function()
            library:DrawMaterialToRenderTarget(context, target, material)
            library:ExportRenderTarget(context, target, dir, TEMP)
        end)
        pcall(function() library:ReleaseRenderTarget2D(target) end)
        if not ok then return false, problem end
        local file = io.open(dir .. TEMP, "rb")
        if not file then return false, "no file" end
        local png = file:read("a")
        file:close()
        -- the material leaves the picture transparent
        local solid, why = deps.opaque(png)
        file = solid and io.open(dir .. TEMP, "wb")
        if not file then return false, why end
        file:write(solid)
        file:close()
        os.remove(dir .. name)
        return os.rename(dir .. TEMP, dir .. name)
    end

    -- On every poll in the hideout; at most one picture per look
    function avatars.poll(ms)
        if off then return end
        wait = wait - ms
        if wait > 0 then return end
        wait = EVERY
        local ok, problem = pcall(function()
            for _, widget in ipairs(FindAllOf("W_IRR_PartyPlayer_C") or {}) do
                local state = valid(widget) and field(widget, "OwningPlayerState")
                local name = valid(state) and try(function() return state.DisplayName:ToString() end)
                if type(name) == "string" and name ~= "" and not saved[name] and (tries[name] or 0) < 3 then
                    local texture = pictureOf(widget)
                    if texture then
                        tries[name] = (tries[name] or 0) + 1
                        local done, why = save(texture, avatars.file(name))
                        if done then
                            saved[name] = true
                            log("Player picture saved")
                        else
                            once("Player picture not saved: " .. tostring(why))
                        end
                        return
                    end
                    once("Player picture: none in the group bar yet")
                end
            end
        end)
        if not ok then
            off = true -- not again in this session
            log("Player pictures failed: " .. tostring(problem))
        end
    end

    -- For one list: name -> texture or nil. A texture counts only while the
    -- list is built, so the reader is made anew each time.
    function avatars.reader(context)
        local found = {}
        return function(name)
            if type(name) ~= "string" or name == "" then return nil end
            if found[name] == nil then
                local file, texture = avatars.file(name), nil
                if exists(file) then
                    local library = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
                    texture = valid(library) and try(function() return library:ImportFileAsTexture2D(context, dir .. file) end)
                end
                found[name] = valid(texture) and texture or false
            end
            return found[name] or nil
        end
    end

    return avatars
end
