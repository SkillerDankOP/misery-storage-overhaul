local Core = require("storage_core")
local Markers = require("storage_markers")
local T = require("lang")

local Searched = {}
local valid, try = Core.valid, Core.try

local SCAN_PER_STEP, RESCAN_SECONDS, REFRESH_SECONDS, CREATES_PER_STEP, OPACITY, DISCOVERY_MARGIN = 40, 5, 60, 1, 0.6, 1500
local UNSEARCHED_OPACITY, SEE_SECONDS = 0.4, 0.2

local state = { slot = nil, keys = {}, opened = {}, scan = nil, scannedAt = -100, list = {}, active = {} }

local function load()
    local world = Core.loadedWorld()
    if state.slot == world then return end
    for _, marker in pairs(state.active) do Markers.destroy(marker) end
    state.slot, state.keys, state.active, state.list, state.scannedAt = world, {}, {}, {}, -100
end

local function lootOwner(inventory)
    local owner = valid(inventory) and try(function() return inventory:GetOwner() end)
    if not valid(owner) or not Core.worldLoot(owner) then return nil end
    return owner
end

function Searched.noteOpened(inventory)
    if valid(inventory) then state.opened[#state.opened + 1] = inventory end
end

local function record()
    if #state.opened == 0 then return end
    load()
    local changed = false
    for _, inventory in ipairs(state.opened) do
        local owner = lootOwner(inventory)
        local key = owner and Core.containerKey(owner)
        if key and not state.keys[key] then
            state.keys[key] = true
            changed = true
        end
    end
    state.opened = {}
    if changed then state.scannedAt = -100 end
end

local spawnKey
local LOOT_CLASSES = {
    BP_Buffet_World_C = true, BP_CabinetWorld_C = true, BP_CarMaster_C = true, BP_CuboardWorld_C = true,
    BP_DeadBodyCivil_C = true, BP_DeadBodyMil_C = true, BP_FridgeWorld_C = true, BP_NightStandWorld_C = true,
    BP_SafeWrold_C = true, BP_ScafWorld_C = true, BP_StashStart_C = true, BP_Tent_Start_C = true,
    BP_WordrobeWorld_C = true, BP_GarbageWorld_C = true,
}
local FURNITURE_SLOTS = 4

local function lootable(inventory, owner)
    local class = Core.className(owner)
    if spawnKey == nil then
        spawnKey = false
        pcall(function()
            local class = inventory:GetClass()
            while valid(class) and not spawnKey do
                class:ForEachProperty(function(property)
                    if property:GetFName():ToString() == "RandomItemSpawning" then
                        property:GetStruct():ForEachProperty(function(field)
                            local name = field:GetFName():ToString()
                            if name:find("^SpawnRandomItems_") then spawnKey = name end
                        end)
                    end
                end)
                class = class:GetSuperStruct()
            end
        end)
    end
    if LOOT_CLASSES[class] then return true end
    if spawnKey and try(function() return inventory.RandomItemSpawning[spawnKey] end) == true then
        LOOT_CLASSES[class] = true
        return true
    end
    if (try(function() return inventory.Inventory:GetArrayNum() end) or 0) > FURNITURE_SLOTS then return true end
    return (try(function() return inventory.ItemCount end) or 0) > 0
end

local function scanner(here, reach, unsearched)
    local candidates, position, list = Core.allInventories(), 1, {}
    return function()
        local last = math.min(#candidates, position + SCAN_PER_STEP - 1)
        for index = position, last do
            local inventory = candidates[index]
            local known = valid(inventory) and Core.known(inventory)
            local spot = known and known.spot
            local inReach = spot and (spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2 <= reach * reach
            if inReach and Core.classified(known, inventory).loot then
                local owner, key = known.owner, known.key
                if key and (state.keys[key] or (unsearched and lootable(inventory, owner))) then
                    list[#list + 1] = { inventory = inventory, owner = owner, key = key, spot = spot, unsearched = not state.keys[key] }
                end
            end
        end
        position = last + 1
        if position <= #candidates then return nil end
        return list
    end
end

local function labelFor(entry)
    if entry.unsearched then return T("Not searched"), nil end
    local _, items = Core.capture(entry.inventory)
    if not items or #items == 0 then return T("Empty"), nil end
    local best, size = nil, 0
    for _, item in ipairs(items) do
        if (item.w or 1) * (item.h or 1) > size then best, size = item.id, (item.w or 1) * (item.h or 1) end
    end
    return T("Searched: %d left", #items), best
end

local function setShown(marker, visible)
    if marker.shown == visible or not valid(marker.component) then return end
    marker.shown = visible
    pcall(function() marker.component:SetVisibility(visible, true) end)
end

function Searched.debug()
    local keys, active = 0, 0
    for _ in pairs(state.keys) do keys = keys + 1 end
    for _ in pairs(state.active) do active = active + 1 end
    return { slot = state.slot, searched = keys, nearby = #state.list, indicators = active }
end

function Searched.clear()
    for key, marker in pairs(state.active) do
        Markers.destroy(marker)
        state.active[key] = nil
    end
end

function Searched.step(settings, menuOpen)
    record()
    if not settings.searched then
        if next(state.active) then Searched.clear() end
        return
    end
    if menuOpen then
        for _, marker in pairs(state.active) do setShown(marker, false) end
        return
    end
    load()
    Core.hookContents()
    local unsearched = settings.unsearched == true
    if next(state.keys) == nil and not unsearched then return end
    local player = Core.playerInventory()
    local pawn = player and try(function() return player.SGKCharacter end)
    local here = valid(pawn) and try(function() return pawn:K2_GetActorLocation() end)
    if not here then return end
    if state.scan then
        local ok, list = pcall(state.scan)
        if not ok then
            if not state.scanFailed then print("[MiseryStorage] searched scan failed: " .. tostring(list) .. "\n") end
            state.scan, state.scanFailed, state.scannedAt = nil, true, os.clock()
            return
        end
        if list then state.list, state.scan, state.scannedAt = list, nil, os.clock() end
        return
    end
    if os.clock() - state.scannedAt > RESCAN_SECONDS then
        state.scan = scanner(here, settings.marker_distance * 100 + DISCOVERY_MARGIN, unsearched)
        return
    end
    local reach = settings.marker_distance * 100
    local created, refreshed, seen = 0, 0, {}
    for _, entry in ipairs(state.list) do
        local spot = entry.spot
        local near = (spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2 <= reach * reach
        if near and valid(entry.owner) and valid(entry.inventory) then
            seen[entry.key] = true
            local marker = state.active[entry.key]
            if marker and not valid(marker.component) then
                Markers.destroy(marker)
                state.active[entry.key], marker = nil, nil
            end
            if not marker and created < CREATES_PER_STEP then
                marker = Markers.create(entry)
                created = created + 1
                if marker then state.active[entry.key] = marker end
            end
            if marker and marker.unsearched ~= entry.unsearched and valid(marker.widget) then
                marker.unsearched, marker.at = entry.unsearched, nil
                pcall(function() marker.widget:SetRenderOpacity(entry.unsearched and UNSEARCHED_OPACITY or OPACITY) end)
            end
            local version = marker and Core.contentVersion(entry.inventory)
            local due = marker and (not marker.at or marker.version ~= version or os.clock() - marker.at > REFRESH_SECONDS)
            if due and (entry.unsearched or refreshed == 0) then
                if not entry.unsearched then refreshed = 1 end
                marker.at, marker.version = os.clock(), version
                Markers.apply(marker, labelFor(entry))
            end
            if marker and os.clock() - (marker.seenAt or -100) >= SEE_SECONDS then
                marker.seenAt = os.clock()
                setShown(marker, Core.canSee(entry.owner))
            end
        end
    end
    for key, marker in pairs(state.active) do
        if not seen[key] or not valid(marker.component) then
            Markers.destroy(marker)
            state.active[key] = nil
        end
    end
end

return Searched
