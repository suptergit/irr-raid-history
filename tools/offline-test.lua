-- Offline test with a fake UE4SS and UMG API. Run from the repository root:
--   lua5.4 tools/offline-test.lua
-- Plays a short raid (shots, hits, a kill, the player's death, the summary)
-- and checks the recorded events and the report widgets that were built.
-- Writes a raid-*.json next to the mod (ignored by git).

local MOD = "Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/main.lua"
local logLines = {}
print = function(s) logLines[#logLines + 1] = s; io.write(s) end

-- Engine objects ------------------------------------------------------------
local nextAddr = 100
local function obj(name, class, extra)
    nextAddr = nextAddr + 1
    local o = { _addr = nextAddr, _name = name, _class = class }
    o.IsValid = function() return true end
    o.GetFullName = function() return class .. " " .. name end
    o.GetAddress = function() return o._addr end
    o.GetFName = function() return { ToString = function() return name:match("([^%.:/]+)$") end } end
    o.GetClass = function() return { GetFName = function() return { ToString = function() return class end } end } end
    o.GetOuter = function() return o._outer end
    o.IsA = function() return o._actor == true end
    for k, v in pairs(extra or {}) do o[k] = v end
    return o
end
local function fname(s) return { ToString = function() return s end } end
local function vec(x, y, z) return { X = x, Y = y, Z = z } end

-- UMG widgets: every call is recorded, unknown methods fail -------------------
local created, calls = {}, {}
local METHODS = {
    common = { "SetVisibility", "GetVisibility", "SetColorAndOpacity", "GetParent", "GetCachedGeometry", "RemoveFromParent", "SetRenderOpacity" },
    Spacer = {},
    TextBlock = { "SetText", "SetFont", "SetShadowOffset", "SetShadowColorAndOpacity" },
    Image = {},
    SizeBox = { "SetWidthOverride", "SetHeightOverride", "SetContent" },
    Border = { "SetBrushColor", "SetPadding", "SetContent" },
    ScrollBox = { "AddChild" },
    VerticalBox = { "AddChildToVerticalBox" },
    HorizontalBox = { "AddChildToHorizontalBox" },
    CanvasPanel = { "AddChildToCanvas", "GetChildrenCount", "GetChildAt" },
    Overlay = { "AddChildToOverlay", "GetChildrenCount", "GetChildAt" },
    ScaleBox = { "SetStretch", "SetStretchDirection", "SetContent" },
}
local SLOT_METHODS = { "SetPadding", "SetVerticalAlignment", "SetHorizontalAlignment", "SetAlignment",
    "SetAutoSize", "SetPosition", "SetSize", "SetAnchors", "SetOffsets", "SetZOrder" }
local function slot(kind)
    local s = obj("Slot", kind)
    for _, m in ipairs(SLOT_METHODS) do s[m] = function(_, v) calls[#calls + 1] = kind .. ":" .. m; if m == "SetPadding" then s._top = v.Top end end end
    return s
end
local function widget(kind)
    local w = obj("W", kind)
    w._visibility = 0
    w._children = {}
    local allowed = {}
    for _, m in ipairs(METHODS.common) do allowed[m] = true end
    for _, m in ipairs(METHODS[kind] or {}) do allowed[m] = true end
    setmetatable(w, { __index = function(_, key)
        if allowed[key] then
            return function(self, value)
                calls[#calls + 1] = kind .. ":" .. key
                if key == "SetVisibility" then self._visibility = value end
                if key == "SetRenderOpacity" then
                    rawset(self, "_opacities", rawget(self, "_opacities") or {})
                    self._opacities[#self._opacities + 1] = value
                end
                if key == "GetVisibility" then return self._visibility end
                if key == "GetChildrenCount" then return #self._children end
                if key == "GetParent" then return self._parent end
                if key == "GetCachedGeometry" then return { _w = self } end
                if key == "SetWidthOverride" then self._width = value end
                if key == "SetHeightOverride" then self._height = value end
                if key == "SetText" then self._text = value end
                if key == "RemoveFromParent" and self._parent then
                    for i, child in ipairs(self._parent._children) do
                        if child == self then table.remove(self._parent._children, i); break end
                    end
                    self._parent = nil
                end
                if key:find("^AddChild") or key == "SetContent" then
                    self._children[#self._children + 1] = value
                    if type(value) == "table" and rawget(value, "_children") then value._parent = self end
                    local made = slot(kind .. "Slot")
                    if type(value) == "table" and rawget(value, "_children") then rawset(value, "_slot", made) end
                    return made
                end
            end
        end
        error("unknown method " .. kind .. ":" .. tostring(key), 2)
    end })
    created[#created + 1] = w
    return w
end
function StaticConstructObject(class, outer)
    assert(outer, "outer missing")
    return widget(class._umg)
end
function FText(s) return { _text = s } end

-- World ---------------------------------------------------------------------
local pawn = obj("/Game/Maps/Q.Q:PersistentLevel.BP_IRR_PlayerCharacter_C_1", "BP_IRR_PlayerCharacter_C", { _actor = true })
local pc = obj("/Game/Maps/Q.Q:PersistentLevel.PC_1", "PlayerController", { Pawn = pawn })
package.preload.UEHelpers = function() return { GetPlayerController = function() return pc end } end
local bot = obj("/Game/Maps/Q.Q:PersistentLevel.BP_IRR_AI_BaseCharacter_VLF_C_7", "BP_IRR_AI_BaseCharacter_VLF_C", { _actor = true })
local ak = obj("/Game/Maps/Q.Q:PersistentLevel.BP_AK-74M_C_5", "BP_AK-74M_C", { _actor = true })
local akDef = obj("/Game/Items/ID_AK-74M.ID_AK-74M", "IRRItemDefinition")
local ammo = obj("/Game/Items/ID_545x39_PS.ID_545x39_PS", "IRRItemDefinition")
local function dmg(t, inst, part, bone, d)
    return { DamageTime = t, DamageInstigator = inst, DamageInstigatorLocation = vec(0, 0, 0),
        ImpactLocation = vec(3390, 0, 0), ImpactBodyPart = part, ImpactBoneName = fname(bone),
        Damage = d, DamageItemDefinition = akDef, AmmoItemDefinition = ammo, DamageCauser = ak }
end
local botAttr = obj("/Game/Q.BP_VLF_C_7.Health", "SimpleGameplayAttribute_Health", { LastDamageData = dmg(0), bIsDead = false })
botAttr._outer = bot
local playerAttr = obj("/Game/Q.BP_Player_C_1.Health", "SimpleGameplayAttribute_Health", {
    LastDamageData = dmg(0), bIsDead = false, CurrentData = { BaseValue = 100 } })
-- Item ability and a bleeding of the local player, for the recorded-only probes
local quickHeal = obj("/Game/Q.SGA_QuickHeal_C_1", "SGA_QuickHeal_C", { Instigator = pawn, bActive = false,
    InventoryItem = { ItemDefinition = obj("/Game/Items/ID_Bandage.ID_Bandage", "IRRItemDefinition") } })
-- ForcedSeverity as userdata like the game's TrivialObject (lost a raid in 0.35.0)
local bleeding = obj("/Game/Q.Wounded_1", "SimpleGameplayEffect_Wounded", { Instigator = pawn, bIsHeavy = true, ForcedSeverity = io.stdout })
local probeObjects = {}
-- 0.35.3: the effect lies in the ability component's ActiveEffects, gives a tag, has a bleed rate
bleeding.LightBleedRate, bleeding.Name = 0.5, { ToString = function() return "Bleeding" end }
bleeding.GrantedGameplayTags = { GameplayTags = setmetatable({ { TagName = { ToString = function() return "Status.Bleeding" end } } },
    { __index = { GetArrayNum = function(self) return #self end } }) }
bleeding.AbilityComponent = obj("/Game/Q.AbilityComponent_1", "BP_GameplayAbilityComponent_C", {})
bleeding.AbilityComponent.ActiveEffects = setmetatable({ bleeding }, { __index = { GetArrayNum = function(self) return #self end } })
-- Raid map (0.30.0): the world manager with the game's clock and the weather
-- (an array of structs, 1-based), one minimap volume of the map
local function array(items) return setmetatable(items, { __index = { GetArrayNum = function(self) return #self end } }) end
local gameClock = { Hours = 21, Minutes = 30, Seconds = 0 }
-- 0.34.0: the weather actor and its settings (a preset with name and icon)
local rainSettings = obj("/Game/ThirdParty/UltraDynamicSky/Blueprints/Weather_Effects/Weather_Presets/Rain.Rain", "UDS_Weather_Settings_C", {
    ["User Friendly Name"] = fname("Rain"),
    ["Icon Texture"] = { ToSoftObjectPath = function() return { ToString = function() return "/Game/ThirdParty/UltraDynamicSky/Textures/Icons/Weather/Rain.Rain" end } end } })
probeObjects.BP_IRR_UDS_DynamicWeather_C = { obj("/Game/Maps/Q.Q:PersistentLevel.BP_IRR_UDS_DynamicWeather_C_1", "BP_IRR_UDS_DynamicWeather_C",
    { ["As UDS Weather Settings"] = rainSettings }) }
probeObjects.IRRWorldManager = { obj("/Game/Maps/Q.Q:PersistentLevel.WM_1", "IRRWorldManager", {
    RuntimeDayTime = gameClock, WorldSaveGame = obj("/Game/Maps/Q.Q:WSG_1", "IRRWorldSaveGame", { bLendLoadout = true }),
    MapStateArray = array({ { MapTag = { TagName = fname("Map.Quarry") }, ActiveWeatherIndex = 2 } }) }) }
probeObjects.IRRMiniMapVolume = { obj("/Game/Maps/Q.Q:PersistentLevel.BP_IRRMiniMapVolume_C_1", "BP_IRRMiniMapVolume_C", {
    MapTexture = obj("/Game/Blueprints/MissionSystem/Textures/Minimaps/T_LVL_Quarry_Minimap_X.T_LVL_Quarry_Minimap_X", "Texture2D"),
    K2_GetActorLocation = function() return vec(100000, -50000, 2000) end,
    K2_GetActorRotation = function() return { Pitch = 0, Yaw = 90, Roll = 0 } end,
    GetActorScale3D = function() return vec(1, 1, 1) end,
    MapSize = 250000, MapHeight = 10000, MapMargins = { X = 0.05, Y = 0.05 }, MapPriority = 0,
    TriggerCategory = { TagName = fname("Map.Quarry") } }) }
local pawnX = 0
pawn.K2_GetActorLocation = function() return vec(pawnX, 0, 0) end
playerAttr._outer = pawn
local gs = obj("/Game/Maps/Q.Q:PersistentLevel.GS_1", "GS_InGameGamestate_C")

local function tb(s) return obj("TB", "TextBlock", { GetText = function() return { ToString = function() return s end } end, Font = { Size = 18, FontObject = {}, TypefaceFontName = fname("Bold") } }) end
local summary
local summaryRoot = widget("CanvasPanel")
local world = { GS_InGameGamestate_C = gs }
function FindFirstOf(c) if c == "W_IRR_RaidSummary_C" then return summary end return world[c] end
function FindAllOf(c)
    if c == "SimpleGameplayAttribute_Health" then return { botAttr, playerAttr } end
    return probeObjects[c]
end
-- Cached geometry: absolute boxes, empty until the summary has been laid out
local laidOut = false
local slate = {
    -- Before the first layout pass the game reports NaN, as seen in 0.7.0
    GetLocalSize = function(_, g)
        if not laidOut then return { X = 0 / 0, Y = 0 / 0 } end
        local b = g._w._abs
        return { X = b[3], Y = b[4] }
    end,
    LocalToAbsolute = function(_, g, p) local b = g._w._abs; return { X = b[1] + p.X, Y = b[2] + p.Y } end,
    AbsoluteToLocal = function(_, g, a) local b = g._w._abs; return { X = a.X - b[1], Y = a.Y - b[2] } end,
}
function StaticFindObject(path)
    if path:find("SlateBlueprintLibrary") then return slate end
    -- 0.37.5: frame times, every 50th frame slow
    if path:find("Default__GameplayStatics") then
        return { IsValid = function() return true end, GetWorldDeltaSeconds = function()
            FRAMES = (FRAMES or 0) + 1
            return FRAMES % 50 == 0 and 0.05 or 0.016
        end }
    end
    if path:find("KismetInternationalizationLibrary") then
        return { GetCurrentLanguage = function() return { ToString = function() return TEST_LANGUAGE end } end }
    end
    return { _umg = path:match("^/Script/UMG%.(.+)$") }
end
function ExecuteInGameThread(f) f() end
-- Game-thread loops as in UE4SS 3.0.1 (0.9.9: no LoopAsync any more)
local loop, frameLoop
function LoopAsync() error("LoopAsync must not be used when the game-thread loops exist") end
function LoopInGameThreadWithDelay(_, f) loop = f end
function LoopInGameThreadAfterFrames(frames, f) if frames == 1 then frameLoop = f end end
local function frame() if frameLoop then frameLoop() end end
Key = { F8 = "F8", F9 = "F9", F10 = "F10", F11 = "F11", OEM_ONE = "OE", OEM_FOUR = "UE", OEM_SEVEN = "AE", SPACE = "SPACE", RETURN = "RETURN", LEFT_ARROW = "LEFT", RIGHT_ARROW = "RIGHT" }; ModifierKey = { CONTROL = "CTRL" }
local keys = {}
function RegisterKeyBind(k, modifiers, f) keys[k] = f or modifiers end
local hooks = {}
function RegisterHook(p, f) hooks[p] = f end
local newObject = {}
function NotifyOnNewObject(path, f) newObject[path] = f end
function ForEachUObject() end
-- Loop ticks are 100 ms. os.time follows the same fake clock; os.clock is
-- made to run 8x too fast, like CPU time of a busy game, to catch its use.
local clock = 0
local realTime, realDate = os.time, os.date
local epoch = realTime()
os.time = function(t) if t then return realTime(t) end return epoch + math.floor(clock) end
os.clock = function() return clock * 8 end
local function tick(n) for _ = 1, n do clock = clock + 0.1; loop(); frame(); frame(); frame() end end -- 30 frames a second
local mapHooks = {}
function RegisterLoadMapPreHook(f) mapHooks.pre = f end
function RegisterLoadMapPostHook(f) mapHooks.post = f end

local tracer = obj("/Game/Items/ID_545x39_PS.ID_545x39_PS", "IRRItemDefinition")
local weaponComponent = obj("WC", "BP_WeaponComponent_C", {
    CharacterRef = pawn, GetOwner = function() return ak end, Bullet = { BulletDefinition = tracer },
})
-- An AI enemy's weapon: locally controlled on the host too, must not count
local botWeapon = obj("WC2", "BP_WeaponComponent_C", {
    CharacterRef = bot, GetOwner = function() return obj("/Game/Q.BP_AK-103_C_9", "BP_AK-103_C", {}) end,
})
bot.IsLocallyControlled = function() return true end
local function fire(component) hooks["/Script/Test_C.WeaponComponent:SpawnCosmeticBullet_MC"]({ get = function() return component end }) end
local function shoot() fire(weaponComponent) end

-- 0.37.3: the player's inventory: a rifle with a magazine in it, two bandages, a USB stick
local function gearItem(id, uid, mother, count, durability)
    local function guid(n) return { A = n or 0, B = 0, C = 0, D = 0 } end
    return { ItemDefinition = obj("/Game/Items/" .. id .. "/" .. id .. "." .. id, "IRRItemDefinition"), ItemUID = guid(uid),
        MotherUID = guid(mother), SlotIndex = 4, Count = count, bQuestItem = io.stdout, -- userdata, as the game may give
        CurrentStats = array({ { Tag = { TagName = fname("Inventory.Stats.Durability") }, Value = durability, MaxValue = -1 } }) }
end
local carried = array({ gearItem("ID_AK-74M", 1, nil, 1, 89.47), gearItem("ID_AK_Mag", 2, 1, 1), gearItem("ID_Bandage", 3, nil, 2),
    gearItem("ID_USB", 4, nil, 1) })
-- 0.37.6: the game's own names; one is no text at all
carried[1].ItemDefinition.ItemStats = array({ { Value = 95, StatItemConfig = obj("/Game/S.S", "StatItemConfig", { StatTag = { TagName = fname("Inventory.Stats.Durability") } }) } })
carried[3].ItemDefinition.ItemAppearance = { Name = fname("Field Bandage"), Abbreviation = fname("Bandage!") }
carried[4].ItemDefinition.ItemAppearance = { Name = io.stdout }
pawn.BP_InventoryComponent = obj("/Game/Maps/Q.Q:PersistentLevel.BP_IRR_PlayerCharacter_C_1.Inv", "BP_InventoryComponent_C",
    { MainContainers = array({ { ContainerItems = carried }, { ContainerItems = array({}) } }) })

-- Raid ------------------------------------------------------------------------
TEST_LANGUAGE = "de-DE"
RAIDHISTORY_TEST = {} -- gives the test the storage functions of the Data page
dofile(MOD)
tick(25)
for _ = 1, 5 do shoot() end
for _ = 1, 7 do fire(botWeapon) end
botAttr.LastDamageData = dmg(10.5, pawn, 5, "thigh_l", 25); tick(1)
botAttr.LastDamageData = dmg(11.0, pawn, 0, "head", 80)
botAttr.bIsDead = true; botAttr.DeathData = botAttr.LastDamageData; tick(1)
playerAttr.LastDamageData = dmg(20, bot, 2, "spine_01", 30); playerAttr.CurrentData.BaseValue = 70; tick(1)
-- Bandage: the ability runs, health rises by 25, a bleeding appears; the player walks 12 m
probeObjects.SimpleGameplayAbility_QuickHeal = { quickHeal }
-- 0.41.0: an effect the game frees before the check after 3 s must not be touched
-- again (crash 2026-12-20 16:31)
local freed, touched = obj("/Game/Q.Wounded_2", "SimpleGameplayEffect_Wounded", { Instigator = pawn }), false
probeObjects.SimpleGameplayEffect_Wounded = setmetatable({ bleeding, freed }, { __index = { free = function(self)
    self[2] = nil
    for key in pairs(freed) do freed[key] = nil end
    setmetatable(freed, { __index = function() touched = true end })
end } })
tick(21)
probeObjects.SimpleGameplayEffect_Wounded:free()
quickHeal.bActive = true; tick(1)
playerAttr.CurrentData.BaseValue = 95; tick(1)
quickHeal.bActive = false
-- 0.33.2: a key used on a door 1 m away: logged at the start and the end
local keyUse = obj("/Game/Q.SGA_UseItem_C_1", "SGA_UseItem_C", { Instigator = pawn, bActive = false,
    InventoryItem = { ItemDefinition = obj("/Game/Items/ID_Bunker_Large_Safe_key.ID_Bunker_Large_Safe_key", "IRRItemDefinition") } })
local door = obj("/Game/Maps/Q.Q:PersistentLevel.BP_Door_Master_C_3", "BP_Door_Master_C", { ["Open?"] = false,
    KeyTag = { TagName = fname("Item.Key.Safe") }, K2_GetActorLocation = function() return vec(pawnX + 100, 0, 0) end })
probeObjects.SimpleGameplayAbility_UseItem = { keyUse }
probeObjects.BP_Door_Master_C = { door }
tick(20)
keyUse.bActive = true; tick(1)
door["Open?"] = true; tick(5)
keyUse.bActive = false; tick(1)
-- 0.35.2: health falls without a hit, so the bleeding was real
playerAttr.CurrentData.BaseValue = 90; tick(3)
-- 0.35.6: a terminal used for 5 s and hacked
local terminalActor = obj("/Game/Maps/Q.Q:PersistentLevel.BP_Terminal_C_1", "BP_Terminal_C",
    { _actor = true, K2_GetActorLocation = function() return vec(1500, 200, 30) end })
local terminal = obj("/Game/Maps/Q.Q:PersistentLevel.BP_Terminal_C_1.IRRTerminalComponent", "IRRTerminalComponent", { _outer = terminalActor })
-- 0.35.9: found anew every 2 s, not in the first 20 s of the raid; a
-- template (_GEN_VARIABLE) is never read
local template = obj("/Game/Q.BP_Terminal_C:IRRTerminalComponent_GEN_VARIABLE", "IRRTerminalComponent", { InteractingActor = pawn })
probeObjects.IRRTerminalComponent = { template, terminal }
-- 0.50.12: a second player joins, walks along and shoots
local mateX = 0
local mate = obj("/Game/Maps/Q.Q:PersistentLevel.BP_IRR_PlayerCharacter_C_2", "BP_IRR_PlayerCharacter_C", { _actor = true,
    PlayerState = obj("/Game/Maps/Q.Q:PersistentLevel.PS_2", "IRRPlayerState", { PlayerId = 257, bIsHost = false, PlayerNamePrivate = fname("Buddy") }),
    K2_GetActorLocation = function() mateX = mateX + 100; return vec(mateX, 0, 0) end })
probeObjects.BP_IRR_PlayerCharacter_C = { pawn, mate }
tick(210)
fire(obj("WC3", "BP_WeaponComponent_C", { CharacterRef = mate }))
terminal.InteractingActor = pawn; tick(40)
terminal.ActiveHacker = pawn; tick(40)
-- 0.37.2: away from it the hack runs on, a visit in between is the same session
terminal.InteractingActor = nil; tick(60)
terminal.InteractingActor = pawn; tick(30)
terminal.InteractingActor = nil; tick(30)
assert(not table.concat(logLines, "\n"):find("Terminal use ended", 1, true), "the hack must run on without the player")
-- one bandage used, the USB stick left, a watch found
carried[3].Count = 1
carried[4] = gearItem("ID_Watch", 5, nil, 1)
-- 0.40.0: the game says so
hooks["/Script/Test_C.InventoryComponent:HandleItemUpdated"]({ get = function() return pawn.BP_InventoryComponent end })
terminal.bPowerOn = false; tick(160) -- switched off: over, the hacker stays set
probeObjects.IRRTerminalComponent = nil
for _ = 1, 4 do pawnX = pawnX + 300; tick(10) end
playerAttr.LastDamageData = dmg(21, bot, 1, "spine_03", 90)
RAIDHISTORY_TEST.raid().resources = { start = { Metal = 900, Oil = 50 }, last = { Metal = 1200, Oil = 50 } } -- 0.43.0
playerAttr.bIsDead = true; playerAttr.DeathData = playerAttr.LastDamageData; tick(1)

-- Extract: the raid map unloads, the summary map loads
tick(30)
mapHooks.pre(); tick(20)
world.GS_InGameGamestate_C = nil
mapHooks.post()
-- Summary tree as logged in game: Overlay_0 > Overlay Content > ScaleBox > layout panel
-- (a CanvasPanel here) holding the headline and the row of raid values
local function gameWidget(kind, parent, abs, children)
    return obj("G", kind, {
        GetParent = function() return parent end,
        GetChildrenCount = function() return children or 0 end,
        GetCachedGeometry = function(self) return { _w = self } end,
        _abs = abs,
    })
end
local contentOverlay = gameWidget("Overlay", summaryRoot, { 0, 0, 1920, 1080 }, 1)
local scaleBox = gameWidget("ScaleBox", contentOverlay, { 0, 0, 1920, 1080 }, 1)
-- As logged in 0.7.0: the raid values sit in a VerticalBox inside an Overlay
local stage = widget("Overlay"); stage._parent = scaleBox; stage._abs = { 0, 0, 1920, 1080 }
local column = gameWidget("VerticalBox", stage, { 400, 100, 1120, 800 }, 4)
-- As logged in 0.21.2: the headline sits in its own VerticalBox (VerticalBox_96)
local headBox = widget("VerticalBox"); headBox._parent = column
local headline = gameWidget("WidgetSwitcher", headBox, { 600, 150, 720, 60 }, 2)
local valueRow = gameWidget("HorizontalBox", column, { 560, 480, 800, 90 }, 5)
local raidTimeItem = gameWidget("W_IRR_RaidSummaryItem_C", valueRow, { 760, 480, 150, 90 }, 0)
raidTimeItem.Title = tb("Raid Time"); raidTimeItem.Value = tb("00:01:10")
local lootItem = gameWidget("W_IRR_RaidSummaryItem_C", valueRow, { 1210, 480, 150, 90 }, 0)
local killsItem = gameWidget("W_IRR_RaidSummaryItem_C", valueRow, { 560, 480, 150, 90 }, 0)
-- Death detail, collapsed after an extraction: must not count
local eliminatorItem = gameWidget("W_IRR_RaidSummaryItem_C", column, { 0, 900, 150, 90 }, 0)
eliminatorItem.GetVisibility = function() return 1 end
-- 0.37.3: another pawn at the summary, its inventory must not become the raid's end
pawn.BP_InventoryComponent.MainContainers = array({ { ContainerItems = array({ gearItem("ID_Stash", 9, nil, 1) }) } })
summary = obj("/Game/UI/W_IRR_RaidSummary.W_IRR_RaidSummary_C_0", "W_IRR_RaidSummary_C", {
    WidgetTree = { RootWidget = summaryRoot },
    RaidTime = tb("00:01:10"),
    SuccessSwitcher = headline,
    W_IRR_RaidSummaryItem = raidTimeItem,
    W_IRR_RaidSummaryItem_1 = lootItem,
    W_IRR_RaidSummaryItem_2 = killsItem,
    W_IRR_RaidSummaryItem_4 = eliminatorItem,
})
-- The game creates the summary: its strip's room is kept free in the next
-- frame, before the strip is built, so the headline does not slide up later
local born = newObject["/Game/Blueprints/UICore/Widgets/Misc/W_IRR_RaidSummary.W_IRR_RaidSummary_C"]
assert(born, "no notification for the raid summary")
born(summary)
frame()
assert(#headBox._children == 1 and headBox._children[1]._visibility == 2 and headBox._children[1]._height == 370,
    "the strip's room must be kept free (hidden, full height) from the first frame")
local room = headBox._children[1]
-- The player closes the summary after under a second
local shownAfter
for step = 1, 9 do
    tick(1)
    if shownAfter then laidOut = true end
    if not shownAfter and table.concat(logLines):find("Report shown", 1, true) then shownAfter = step * 100 end
end
summary = nil
tick(30)
assert(shownAfter and shownAfter <= 800, "report later than 0.8 s after the map load: " .. tostring(shownAfter))
local saved = table.concat(logLines):match("Saved %d+ events to [^\n]+%(report%)")
assert(saved, "raid not saved when the report was shown")
for name in io.popen('ls "' .. MOD:match("^(.*/)Scripts/") .. '"'):lines() do
    if name:match("^raid%-.*%.json$") then
        local f = io.open(MOD:match("^(.*/)Scripts/") .. name); local data = f:read("a"); f:close()
        assert(data:find('"clock": ' .. (epoch + 2), 1, true) or data:find('"clock": ' .. (epoch + 3), 1, true),
            "event times are not in real seconds")
    end
end

-- Checks -----------------------------------------------------------------------
do -- 0.50.12: the second player is in the raid, their shot is not the player's
    local raid = RAIDHISTORY_TEST.raid()
    assert(raid.coop and #raid.mates == 1 and raid.mates[1].name == "Buddy" and raid.mates[1].shots == 1, "co-op player missing")
    assert(#raid.mateTrack > 20 and raid.shotCount == 5, "co-op way: " .. #raid.mateTrack .. ", own shots " .. raid.shotCount)
end
local all = table.concat(logLines)
assert(not all:find("failed", 1, true) and not all:find("unavailable", 1, true), "an error was logged")
assert(all:find("Report shown: 1 kills, 2 hits, 5 shots", 1, true), "report not shown")
assert(#headBox._children == 1 and #stage._children == 0, "strip not added below the headline in its VerticalBox")
assert(headBox._children[1] ~= room, "the kept room must give way to the strip")
assert(all:find("Report placed under the headline", 1, true), "strip not placed in the game's layout")
assert(not all:find("could not join", 1, true), "strip fell back to blind placement")
local strip = headBox._children[1]
assert(strip._visibility == 3 and strip._width == 2100 and strip._height == 370, "strip size or visibility wrong")
-- it fades in: from 0, rising every frame, up to 1
local fades = rawget(strip, "_opacities") or {}
for _ = 1, 30 do frame() end
assert(fades[1] == 0 and fades[#fades] == 1 and #fades >= 10, "the strip must fade in from 0 to 1: " .. #fades)
for i = 2, #fades do assert(fades[i] >= fades[i - 1], "the fade must only rise") end
local texts = {}
for _, w in ipairs(created) do if rawget(w, "_text") then texts[#texts + 1] = w._text._text end end
local joined = table.concat(texts, "\n")
for _, expected in ipairs({ "ERHALTENE TREFFER · 2", "VERTEILTE TREFFER · 2", "TREFFER / KILL", "2.00",
    "SCHADEN ERLITTEN", "120%", "GEHEILT", "25%", "TREFFERQUOTE", "40%", "2 VON 5 SCHÜSSEN", "34 m" }) do
    assert(joined:find(expected, 1, true), "missing text: " .. expected)
end
assert(not touched, "a freed effect was read")
-- Saved raid file: 12 m walked (whole seconds sampled), 25 HP healed
local modDir = MOD:match("^(.*/)Scripts/")
local savedFile
for name in io.popen('ls "' .. modDir .. '"'):lines() do
    if name:match("^raid%-.*%.json$") then savedFile = modDir .. name end
end
local handle = io.open(savedFile); local saved = handle:read("a"); handle:close()
local moved = tonumber(saved:match('"distance": ([%d%.]+)'))
assert(moved and moved >= 9 and moved <= 12, "distance wrong: " .. tostring(moved))
assert(tonumber(saved:match('"healed": ([%d%.]+)')) == 25, "healing wrong")
assert(saved:find('"kind": "terminal"', 1, true) and saved:find('"hacked": true', 1, true)
    and saved:find('"terminal": "BP_Terminal_C_1"', 1, true), "terminal use not saved")
assert(saved:find('"kind": "item-use"', 1, true) and saved:find('"item": "ID_Bandage"', 1, true), "item use not saved")
assert(saved:find('"shotCount": 5', 1, true), "enemy shots were counted")
-- 0.50.0: effects, terminals and the weather are no longer logged, only saved
assert(select(2, saved:gsub('"kind": "terminal"', "")) == 1, "only the placed terminal, once")
assert(saved:find('"active": true', 1, true) and saved:find('"granted": "Status.Bleeding"', 1, true)
    and saved:find('"LightBleedRate": 0.5', 1, true) and saved:find('"check":', 1, true), "effect values not saved")
assert(saved:find('"heavy": true', 1, true) and saved:find('"confirmed": true', 1, true), "bleeding not saved or not confirmed")
assert(saved:find('"name": "Rain"', 1, true), "weather name not saved")
do -- 0.37.3: what was carried at the start and at the end
    local record = dofile(MOD:match("^(.*/)main%.lua$") .. "json.lua")(saved)
    local kept = assert(record.inventory, "inventory not recorded")
    assert(kept.names and kept.names.ID_Bandage.name == "Field Bandage" and kept.names.ID_Bandage.short == "Bandage!",
        "the game's item names not recorded")
    assert(kept.names["ID_AK-74M"].max == 95, "full durability not read from the definition")
    assert(type(kept.names.ID_USB) == "table" and kept.names.ID_USB.name == nil, "a name that is no text must stay out")
    local function ids(list) local out = {}; for k, item in ipairs(list) do out[k] = item.id .. " " .. item.n end; return table.concat(out, ", ") end
    assert(ids(kept.start) == "ID_AK-74M 1, ID_AK_Mag 1, ID_Bandage 2, ID_USB 1", "start: " .. ids(kept.start))
    assert(ids(kept.last) == "ID_AK-74M 1, ID_AK_Mag 1, ID_Bandage 1, ID_Watch 1", "end: " .. ids(kept.last))
    assert(kept.start[2].mother == kept.start[1].uid and not kept.start[1].mother, "the magazine sits in the rifle")
    assert(kept.start[1].dur == 89.5 and not kept.start[2].dur and not kept.start[1].quest, "durability, no quest item")
    assert(kept.paths["ID_AK-74M"] == "/Game/Items/ID_AK-74M/ID_AK-74M.ID_AK-74M" and kept.paths.ID_Watch, "asset paths for the icons")
    assert(kept.startAt >= 3 and kept.startAt <= 6, "the start must be read at once: " .. kept.startAt)
    assert(not all:find("Weapon photos failed", 1, true) and not all:find("Weapon photos not kept", 1, true), "weapon photos failed")
end
assert(saved:find('"ID_545x39_PS": 5', 1, true), "ammo per type not recorded")
-- Raid map (0.30.0): the way every 3 s with the game's clock, the minimap volume, positions of hits
assert(saved:find('"startTime": 77400', 1, true), "world not saved")
assert(saved:find('"track": [', 1, true) and saved:find('"g": 77400', 1, true), "track with game time missing")
assert(saved:find('T_LVL_Quarry_Minimap_X', 1, true) and saved:find('"size": 250000', 1, true), "minimap volume not saved")
assert(saved:find('"at": [', 1, true) and saved:find('"from": [', 1, true), "positions of hits missing")
local points = 0
for _ in saved:gmatch('"t": %d+') do points = points + 1 end
assert(points >= 3, "too few track points: " .. points)
-- First raid: bests stored silently
local recordsFile = io.open(modDir .. "records.json"); local bests = recordsFile:read("a"); recordsFile:close()
assert(bests:find('"raids": 1', 1, true) and bests:find('"mostKills": 1', 1, true), "records.json not written")
os.remove(modDir .. "records.json")
do -- 0.37.8: walking, healing and shooting in the hideout stay out of the last raid
    local last = RAIDHISTORY_TEST.raid()
    local before = string.format("%.1f m, %.0f HP, %d shots, %d events", last.distance, last.healed, last.shotCount, #last.events)
    local x, health = pawnX, playerAttr.CurrentData.BaseValue
    for step = 1, 5 do
        pawnX, playerAttr.CurrentData.BaseValue = x + step * 1000, health - 40 + step * 8
        shoot(); tick(12)
    end
    pawnX, playerAttr.CurrentData.BaseValue = x, health
    local after = string.format("%.1f m, %.0f HP, %d shots, %d events", last.distance, last.healed, last.shotCount, #last.events)
    assert(before == after, "the hideout ran into the last raid: " .. before .. " -> " .. after)
    assert(RAIDHISTORY_TEST.encode({ 0 / 0, math.huge, 1 }):gsub("%s", "") == "[null,null,1]", "nan and inf are no JSON numbers")
end
-- Missions completed in the hideout (0.29.11, backlog no. 20): one goes to
-- the raid that did one of its objectives, one with no such raid to hideout.json
do
    local decode = dofile(MOD:match("^(.*/)main%.lua$") .. "json.lua")
    local function name(value) return { ToString = function() return value end } end
    local function hideoutMission(a, title)
        local m = { UID = { A = a, B = 2, C = 3, D = 4 }, state = 1, setup = {
            MissionInfo = { Title = name(title), Hint = name("") }, XPReward = 0,
            Faction = { TagName = name("Mission.Faction.VLF") },
            GetClass = function() return { GetFName = function() return name("IRRTaskSetup") end } end } }
        m.GetMissionState = function(self) return self.state end
        m.GetMissionSetup = function(self) return self.setup end
        m.GetFullName = function() return "IRRMissionData /Game/Hideout.IRRMissionData_" .. a end
        m.IsValid, m.setup.IsValid = function() return true end, function() return true end
        return m
    end
    local supplies, paperwork = hideoutMission(31, "MISSING SUPPLIES"), hideoutMission(32, "PAPERWORK")
    probeObjects.IRRMissionData = { supplies, paperwork }
    -- the raid did an objective of MISSING SUPPLIES (as written at its summary since 0.29.11)
    local historyFile = io.open(modDir .. "history.json"); local list = decode(historyFile:read("a")); historyFile:close()
    local raidFile = modDir .. os.date("raid-%Y%m%d-%H%M%S.json", list[1].id)
    local f = io.open(raidFile); local text = f:read("a"); f:close()
    local record = decode(text)
    assert(type(record) == "table", "raid file unreadable")
    text = text:gsub("^{", '{"objectivesDone": [{"id": "x", "mission": "0000001f-00000002-00000003-00000004", "text": "Kill all enemies near the docks."}], ', 1)
    f = io.open(raidFile, "w"); f:write(text); f:close()
    list[1].objectiveMissions = { "0000001f-00000002-00000003-00000004" }
    historyFile = io.open(modDir .. "history.json", "w"); historyFile:write(RAIDHISTORY_TEST.encode and RAIDHISTORY_TEST.encode(list) or "[]"); historyFile:close()
    tick(110) -- first poll (every 10 s since 0.35.12) in the hideout: the states of this visit
    supplies.state, paperwork.state = 2, 2
    tick(110)
    local log = table.concat(logLines)
    assert(log:find("Hideout mission MISSING SUPPLIES added to the raid of", 1, true), "mission not added to its raid")
    assert(log:find("Hideout mission PAPERWORK kept in hideout.json", 1, true), "mission without a raid not kept")
    historyFile = io.open(modDir .. "history.json"); list = decode(historyFile:read("a")); historyFile:close()
    local missionsOfRaid = list[1].missions or {}
    assert(#missionsOfRaid == 1 and missionsOfRaid[1].title == "MISSING SUPPLIES" and missionsOfRaid[1].hideout,
        "the raid entry must list the hideout mission")
    local hideoutFile = io.open(modDir .. "hideout.json"); local kept = decode(hideoutFile:read("a")); hideoutFile:close()
    assert(#kept == 1 and kept[1].mission.title == "PAPERWORK" and kept[1].date, "hideout.json wrong")
    tick(110) -- nothing new: no second entry
    hideoutFile = io.open(modDir .. "hideout.json"); kept = decode(hideoutFile:read("a")); hideoutFile:close()
    assert(#kept == 1, "hideout mission counted twice")
    assert(not table.concat(logLines):find("Hideout missions failed", 1, true), "hideout check failed")
    probeObjects.IRRMissionData = nil
    print("offline-test ok: hideout missions to their raid and to hideout.json")
end
-- Summary closed above; reopen state for the toggle check
-- Keys only queue their action; the next frame runs it
assert(not keys.F8 and not keys.F10, "Ctrl+F8 and Ctrl+F10 are gone since 1.0.1")
-- Data page (0.25.1): export, reset with backup, import merge and replace
local storage = RAIDHISTORY_TEST.storage
assert(storage, "storage functions missing")
assert(storage.summary().raids == 1, "summary must count the saved raid")
local exportedOk, exportName, exportCount = storage.export()
assert(exportedOk and exportCount == 1 and exportName:match("^export%-%d+%-%d+%.json$"), "export failed: " .. tostring(exportName))
local function exists(name) local f = io.open(modDir .. name); if f then f:close() end; return f ~= nil end
assert(exists(exportName), "export file missing")
local resetOk, backupName = storage.reset()
assert(not exists("hideout.json"), "reset must delete the hideout missions as well")
assert(resetOk and exists(backupName) and backupName:match("^backup%-"), "reset must write a backup first")
assert(storage.summary().raids == 0 and not io.open(savedFile) and not exists("history.json"), "reset must delete the raids")
local listed = {}
for _, file in ipairs(storage.files()) do listed[file.name] = file end
assert(listed[exportName] and listed[backupName] and listed[backupName].kind == "backup", "exports must be listed")
local merged, result = storage.import(exportName, "merge")
assert(merged and result.added == 1 and storage.summary().raids == 1, "merge must bring the raid back")
assert(io.open(savedFile) and exists("records.json"), "merge must write the raid file and the bests")
local again, result2 = storage.import(exportName, "merge")
assert(again and result2.added == 0 and result2.skipped == 1, "a second merge must skip the raid")
local replaced, result3 = storage.import(backupName, "replace")
assert(exists("hideout.json"), "the hideout missions must come back with the export") -- 0.37.8
assert(RAIDHISTORY_TEST.raid() == nil, "the last raid must not come back after a replace")
do
    local empty = io.open(modDir .. "import.json", "w")
    empty:write('{"format": "irr-raid-history-export", "version": 2, "raids": [], "entries": []}'); empty:close()
    local ok, why = storage.import("import.json", "replace")
    assert(not ok and why:find("no raids", 1, true) and storage.summary().raids == 1, "an empty file must not replace anything: " .. tostring(why))
    os.remove(modDir .. "import.json")
end
assert(replaced and result3.added == 1 and result3.backup and storage.summary().raids == 1, "replace failed")
assert(not storage.import("../history.json", "merge") and not storage.import("history.json", "merge"),
    "only export files may be imported")
for name in pairs({ [exportName] = 1, [backupName] = 1, [result3.backup] = 1, ["exports.json"] = 1 }) do
    os.remove(modDir .. name)
end
-- Review 0.25.3: a cut-off file raises an error instead of hanging
local decodeJson = dofile(MOD:match("^(.*/)main%.lua$") .. "json.lua")
for _, broken in ipairs({ '[{"a', '[{"a": 1', '[{"a": 1,', '{"a" 1}', '' }) do
    assert(not pcall(decodeJson, broken), "broken JSON must raise an error: " .. broken)
end
-- a raid the evaluation cannot read comes back from the entry saved with it
local entry = { id = 1700000000, date = "2023-11-14 22:13", map = "Quarry", kills = 3, raidTime = 60 }
local handmade = io.open(modDir .. "import.json", "w")
-- the format name from before 0.37.0: old exports must still import
handmade:write('{"format": "irr-raid-history-export", "version": 2, "raids": [{"startedAt": 1700000000, "events": "broken"}], ',
    '"entries": [{"id": 1700000000, "date": "2023-11-14 22:13", "map": "Quarry", "kills": 3, "raidTime": 60}]}')
handmade:close()
local fallbackOk, fallback = storage.import("import.json", "merge")
assert(fallbackOk and fallback.added == 1 and storage.summary().raids == 2, "the saved entry must stand in for a raid file")
os.remove(modDir .. "import.json")
os.remove(modDir .. os.date("raid-%Y%m%d-%H%M%S.json", 1700000000))
-- an unreadable history.json: kept under another name, Reset refuses
local raidCount = storage.summary().raids
local historyFile = io.open(modDir .. "history.json"); local historyText = historyFile:read("a"); historyFile:close()
local cut = io.open(modDir .. "history.json", "w"); cut:write(historyText:sub(1, 40)); cut:close()
local refused, reason = storage.reset()
assert(not refused and tostring(reason):find("unreadable", 1, true), "Reset must refuse an unreadable history")
assert(io.open(savedFile), "the raid file must survive a refused reset")
local kept
for name in io.popen('ls "' .. modDir .. '"'):lines() do if name:match("^history%-corrupt%-") then kept = name end end
assert(kept, "the unreadable history must be kept")
os.remove(modDir .. kept)
-- deleting an export (0.25.4): only listed files, and it leaves the list
local spareOk, spare = storage.export()
assert(spareOk and exists(spare), "export for the delete test")
local raidName = savedFile:match("([^/]+)$")
assert(not storage.delete(raidName) and exists(raidName), "only exports may be deleted")
assert(storage.delete(spare) == true and not exists(spare), "export not deleted")
for _, file in ipairs(storage.files()) do assert(file.name ~= spare, "deleted export still listed") end
os.remove(modDir .. "exports.json")
-- written through a temporary file, none left behind
for name in io.popen('ls "' .. modDir .. '"'):lines() do assert(not name:match("%.tmp$"), "temporary file left: " .. name) end
print("offline-test ok: data page export, reset with backup, merge and replace, broken files (review 0.25.3, " .. raidCount .. " raids)")

-- 0.50.0: no measurements in the log any more
tick(610)
assert(not table.concat(logLines):find("Perf", 1, true) and not table.concat(logLines):find("Frames (60", 1, true), "a measurement is still logged")
print("\noffline-test ok: report " .. shownAfter .. " ms after the map load, " .. #created .. " widgets, " .. #calls .. " widget calls\n")

-- 0.39.1: the summary's work is spread over frames, one step each; what must
-- be on disk runs at once on a map change, the rest is dropped
do
    local all = table.concat(logLines)
    assert(not all:find("Summary step failed", 1, true), "a summary step failed")
    local later, ran = RAIDHISTORY_TEST.later, {}
    later.add("strip", function() ran[#ran + 1] = "strip" end)
    later.add("raid file", function() ran[#ran + 1] = "raid"; later.add("history file", function() ran[#ran + 1] = "history" end, true) end, true)
    later.flush()
    assert(table.concat(ran, ",") == "raid,history" and #later.steps == 0, "flush must save everything: " .. table.concat(ran, ","))
    print("offline-test ok: summary steps")
end
-- 0.43.0: the resources on the raid summary and in the history
do
    local found, name = false, false
    for _, widget in ipairs(created) do
        local said = rawget(widget, "_text") and widget._text._text
        if said == "+300" then found = true end
        if said == "Metal" then name = true end
    end
    assert(found and name, "the strip must show +300 Metal")
    assert(not table.concat(logLines):find("Report failed", 1, true), "report failed")
    print("offline-test ok: resources on the raid summary")
end
-- 0.50.8: a deadly fall reads "Fall" on the strip, not "Own fire" and "?" (28.12.2026)
do
    local test = RAIDHISTORY_TEST
    local damage = { damage = 100, bodyPart = "RightFoot", bone = "foot_r", at = { 0, 0, 0 }, distance = 1110.9,
        instigator = "BP_IRR_PlayerCharacter_C_1", instigatorClass = "BP_IRR_PlayerCharacter_C", instigatorIsLocal = true, time = 188 }
    local function strip(hit, language)
        local model = test.report.build({ startedAt = 1000, startClock = 1000, events = {
            { kind = "hit", clock = 1160, targetIsLocal = true, damage = hit },
            { kind = "death", clock = 1160, targetIsLocal = true, damage = hit } } })
        local from, said = #created, {}
        summary = obj("/Game/UI/W_IRR_RaidSummary.W_IRR_RaidSummary_C_9", "W_IRR_RaidSummary_C", { WidgetTree = { RootWidget = summaryRoot },
            SuccessSwitcher = headline, W_IRR_RaidSummaryItem = raidTimeItem, W_IRR_RaidSummaryItem_1 = lootItem, W_IRR_RaidSummaryItem_2 = killsItem })
        test.ui.show(summary, model, test.texts(language), 0)
        summary = nil
        for k = from + 1, #created do if rawget(created[k], "_text") then said[created[k]._text._text or ""] = true end end
        return said
    end
    local fall = strip(damage, "en")
    assert(fall["KILLED BY"] and fall["Fall"] and not fall["Own fire"] and not fall["?"], "a deadly fall on the strip")
    assert(strip(damage, "de")["Sturz"], "a deadly fall in German")
    damage.weapon, damage.damageType = "ID_MP5", "Default__BP_BulletDamage_C"
    local own = strip(damage, "en")
    assert(own["Own fire"] and not own["Fall"], "own fire stays own fire")
    print("offline-test ok: a deadly fall on the strip")
end

-- 0.50.9: the strip keeps clear of the game's values, whatever the faction bars
-- take (a user's screenshot with 3 bars), and follows bars that come later
do
    local ui, test = RAIDHISTORY_TEST.ui, RAIDHISTORY_TEST
    -- the game's values, in units below the headline's box
    for bars = 0, 3 do for _, dead in ipairs({ false, true }) do
        local values = 651 - 84 * bars - (dead and 55 or 0)
        local top, height = ui.room(bars, dead)
        assert(top >= 16 and top + height <= values - 28, "strip in the values: " .. bars .. " bars, dead " .. tostring(dead))
        assert(height >= 285 and (bars == 3 or height == 370), "strip too small: " .. height)
    end end
    local top, height = ui.room(0, false)
    assert(top == 120 and height == 370, "without bars the strip stays where it was")

    local function bar(visibility, class) return obj("/Game/UI/Bar", class or "W_IRR_RaidSummaryFactionItem_C", { _visibility = visibility, GetVisibility = function(self) return self._visibility end }) end
    -- the third still collapsed, the level bar in the same box does not count
    local children = { bar(3), bar(3), bar(1), bar(3, "W_IRR_RaidSummaryLevel_C") }
    local box = obj("/Game/UI/Box", "VerticalBox", { GetVisibility = function() return 0 end,
        GetChildrenCount = function() return #children end, GetChildAt = function(_, i) return children[i + 1] end })
    local model = test.report.build({ startedAt = 1000, startClock = 1000, events = {} })
    summary = obj("/Game/UI/W_IRR_RaidSummary.W_IRR_RaidSummary_C_10", "W_IRR_RaidSummary_C", { WidgetTree = { RootWidget = summaryRoot },
        SuccessSwitcher = headline, W_IRR_RaidSummaryItem = raidTimeItem, W_IRR_RaidSummaryItem_1 = lootItem, FactionProgressBox = box })
    local own = summary
    summary = nil
    ui.show(own, model, test.texts("en"), 5)
    local strip = headBox._children[#headBox._children]
    ui.update(own)
    local top2, height2 = ui.room(2, false)
    assert(strip._height == height2 and strip._slot._top == top2, "two bars at first")
    children[3]._visibility = 3
    ui.update(own)
    for _ = 1, 30 do ui.fade() end
    local top3, height3 = ui.room(3, false)
    assert(strip._height == height3 and strip._slot._top == top3, "the strip must follow the third bar")
    children[3]._visibility = 1
    ui.update(nil) -- no summary any more: nothing may be read
    ui.update(obj("/Game/UI/Other", "W_IRR_RaidSummary_C", {}))
    for _ = 1, 30 do ui.fade() end
    assert(strip._height == height3, "only the strip's own summary counts")
    ui.forget()
    print("offline-test ok: the strip keeps clear of the faction bars")
end

-- 0.50.0: no test keys any more, SPACE plays the raid map
assert(not keys.AE and not keys.OE and not keys.UE and keys.SPACE, "test keys left, or SPACE not registered")
keys.SPACE() -- nothing shown: must not fail

-- 0.42.0: a raid the game did not get to finish is recovered when the mod loads
do
    local saved = io.open(modDir .. "raid-running.json", "w")
    saved:write('{ "startedAt": 1700001000, "snapshotAt": 1700001600, "map": "LVL_Quarry", "events": [], "track": [], "shotCount": 0, "healed": 0, "distance": 5 }')
    saved:close()
    local before = storage.summary().raids
    RAIDHISTORY_TEST.recover()
    assert(storage.summary().raids == before + 1, "the unfinished raid is not in the history")
    assert(not exists("raid-running.json"), "the file of the running raid must go")
    local file = assert(io.open(modDir .. "history.json")); local text = file:read("a"); file:close()
    assert(text:find('"outcome": "unfinished"', 1, true) and text:find('"raidTime": 600', 1, true), "outcome or time missing")
    RAIDHISTORY_TEST.recover() -- nothing there: nothing happens
    assert(storage.summary().raids == before + 1)
    print("offline-test ok: unfinished raid recovered")
end
