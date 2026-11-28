local Core = require("storage_core")
local Markers = require("storage_markers")
local T = require("lang")

local Searched = {}
local valid, try = Core.valid, Core.try

local STORAGE_CLASS = "/Game/SurvivalGameKitV2/Blueprints/BuildParts/BP_MasterStorageBuildPart.BP_MasterStorageBuildPart_C"
local GENERATED = "/WorldGeneration/"
local SCAN_PER_STEP, RESCAN_SECONDS, REFRESH_SECONDS, CREATES_PER_STEP, OPACITY, DISCOVERY_MARGIN = 40, 5, 3, 1, 0.6, 1500

local state = { slot = nil, keys = {}, opened = {}, scan = nil, scannedAt = -100, list = {}, active = {} }

local function path() return Core.dataPath("searched-" .. state.slot .. ".txt") end

local function load()
    local slot = Core.saveSlot()
    if state.slot == slot then return end
    for _, marker in pairs(state.active) do Markers.destroy(marker) end
    state.slot, state.keys, state.active, state.list, state.scannedAt = slot, {}, {}, {}, -100
    local file = io.open(path(), "r")
    if not file then return end
    for line in file:lines() do
        local key = line:match("^(.-)%s*$")
        if key and key ~= "" then state.keys[key] = true end
    end
    file:close()
end

local function save()
    local lines = {}
    for key in pairs(state.keys) do lines[#lines + 1] = key end
    table.sort(lines)
    local file = io.open(path(), "w")
    if file then
        file:write(table.concat(lines, "\n"), "\n")
        file:close()
    end
end

local function lootOwner(inventory)
    local owner = valid(inventory) and try(function() return inventory:GetOwner() end)
    if not valid(owner) then return nil end
    local storage = StaticFindObject(STORAGE_CLASS)
    if not valid(storage) or try(function() return owner:IsA(storage) end) ~= true then return nil end
    if not (try(function() return owner:GetFullName() end) or ""):find(GENERATED, 1, true) then return nil end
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
    if changed then
        save()
        state.scannedAt = -100
    end
end

local function scanner(here, reach)
    local candidates, position, list = FindAllOf("BP_MasterInventory_C") or {}, 1, {}
    return function()
        local last = math.min(#candidates, position + SCAN_PER_STEP - 1)
        for index = position, last do
            local inventory = candidates[index]
            if valid(inventory) and Core.className(inventory) == "BP_MasterInventory_C" then
                local owner = try(function() return inventory:GetOwner() end)
                local spot = valid(owner) and try(function() return owner:K2_GetActorLocation() end)
                if spot and (spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2 <= reach * reach and lootOwner(inventory) then
                    local key = Core.containerKey(owner)
                    if key and state.keys[key] then list[#list + 1] = { inventory = inventory, owner = owner, key = key, spot = spot } end
                end
            end
        end
        position = last + 1
        if position <= #candidates then return nil end
        return list
    end
end

local function labelFor(entry)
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
    if next(state.keys) == nil then return end
    local player = Core.playerInventory()
    local pawn = player and try(function() return player.SGKCharacter end)
    local here = valid(pawn) and try(function() return pawn:K2_GetActorLocation() end)
    if not here then return end
    if state.scan then
        local list = state.scan()
        if list then state.list, state.scan, state.scannedAt = list, nil, os.clock() end
        return
    end
    if os.clock() - state.scannedAt > RESCAN_SECONDS then
        state.scan = scanner(here, settings.marker_distance * 100 + DISCOVERY_MARGIN)
        return
    end
    local reach = settings.marker_distance * 100
    local camera, viewer = Core.camera()
    local created, seen = 0, {}
    for _, entry in ipairs(state.list) do
        local spot = entry.spot
        local near = (spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2 <= reach * reach
        if near and valid(entry.owner) and valid(entry.inventory) then
            seen[entry.key] = true
            local marker = state.active[entry.key]
            if not marker and created < CREATES_PER_STEP then
                marker = Markers.create(entry)
                created = created + 1
                if marker then
                    pcall(function() marker.widget:SetRenderOpacity(OPACITY) end)
                    state.active[entry.key] = marker
                end
            end
            if marker and (not marker.at or os.clock() - marker.at > REFRESH_SECONDS) then
                marker.at = os.clock()
                Markers.apply(marker, labelFor(entry))
            end
            if marker then setShown(marker, Core.canSee(entry.owner, marker.component, camera, viewer)) end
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
