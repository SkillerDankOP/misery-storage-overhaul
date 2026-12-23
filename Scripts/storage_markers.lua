local Core = require("storage_core")

local Markers = {}
local valid, try = Core.valid, Core.try

local ENTRY_CLASS = "/Game/SurvivalGameKitV2/Blueprints/Widgets/BP_InteractContextMenuEntry.BP_InteractContextMenuEntry_C"
local VISIBLE, HIDDEN = 4, 2
local ENTRIES_PER_STEP, PREPARE_REACH = 24, 2.5
local SCAN_PER_STEP = 20
local RESCAN_SECONDS, RETRY_SECONDS, WORLD_CHECK_SECONDS, SETTLE_SECONDS = 30, 2, 1, 20
local REFRESH_SECONDS, LOOK_SECONDS, SEE_SECONDS, PLATES_SECONDS = 60, 0.1, 0.1, 3

local state = { active = {}, info = {}, scan = nil, list = {}, scannedAt = -100 }
local libraries = {}

local function library(name)
    local found = libraries[name]
    if valid(found) then return found end
    found = StaticFindObject(name)
    libraries[name] = found
    return found
end

local function lookTarget()
    if os.clock() - (state.lookAt or -100) < LOOK_SECONDS then return state.look end
    state.lookAt, state.look = os.clock(), nil
    if state.lookAt - (state.platesAt or -100) >= PLATES_SECONDS then state.platesAt, state.plates = state.lookAt, FindAllOf("BP_ItemName_C") or {} end
    for _, plate in ipairs(state.plates) do
        if Core.shown(plate) then
            local actor = try(function() return plate.LastActor end)
            if valid(actor) then
                state.look = actor:GetAddress()
                return state.look
            end
        end
    end
end

local function center(owner)
    local origin, extent = {}, {}
    pcall(function() owner:GetActorBounds(false, origin, extent, false) end)
    if type(origin.Z) == "number" then return { X = origin.X, Y = origin.Y, Z = origin.Z } end
    return try(function() return owner:K2_GetActorLocation() end)
end

local function dominant(items, category)
    local counts, best, bestCount = {}, nil, 0
    for _, item in ipairs(items or {}) do
        if not category or Core.categoryOf(item.id) == category then
            counts[item.id] = (counts[item.id] or 0) + (item.w or 1) * (item.h or 1)
            if counts[item.id] > bestCount then best, bestCount = item.id, counts[item.id] end
        end
    end
    return best
end

local function decorate(widget, iconId)
    local border = try(function() return widget.Unselected end)
    local text = try(function() return widget.TextBlock_86 end)
    if not valid(border) or not valid(text) then return end
    pcall(function() widget.Selected:SetVisibility(1) end)
    local outer = widget
    local row = StaticConstructObject(StaticFindObject("/Script/UMG.HorizontalBox"), outer, 0, 0, 0, nil, false, false, nil)
    local image = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), outer, 0, 0, 0, nil, false, false, nil)
    if not valid(row) or not valid(image) then return end
    border:SetContent(row)
    local imageSlot = row:AddChildToHorizontalBox(image)
    local textSlot = row:AddChildToHorizontalBox(text)
    pcall(function() imageSlot:SetVerticalAlignment(2) end)
    pcall(function() textSlot:SetVerticalAlignment(2) end)
    local size = try(function() return text.Font.Size end) or 16
    pcall(function() image:SetDesiredSizeOverride({ X = size * 1.4, Y = size * 1.4 }) end)
    pcall(function() imageSlot:SetPadding({ Left = 0, Top = 0, Right = size * 0.4, Bottom = 0 }) end)
    return image
end

local function create(entry)
    local player = Core.playerInventory()
    local pawn = player and try(function() return player.SGKCharacter end)
    local controller = valid(pawn) and try(function() return pawn.Controller end)
    local lib = library("/Script/UMG.Default__WidgetBlueprintLibrary")
    local class = library(ENTRY_CLASS)
    if not valid(controller) or not valid(lib) or not valid(class) then return nil end
    local widget = try(function() return lib:Create(pawn, class, controller) end)
    if not valid(widget) then return nil end
    local identity = { Translation = { X = 0, Y = 0, Z = 0 }, Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local component = try(function() return entry.owner:AddComponentByClass(library("/Script/UMG.WidgetComponent"), false, identity, false) end)
    if not valid(component) then return nil end
    pcall(function() component:SetCollisionEnabled(0) end)
    pcall(function() component:SetGenerateOverlapEvents(false) end)
    pcall(function()
        component:SetWidgetSpace(1)
        component:SetDrawAtDesiredSize(true)
        component:SetWidget(widget)
    end)
    local spot = center(entry.owner)
    if spot then pcall(function() component:K2_SetWorldLocation(spot, false, {}, false) end) end
    return { component = component, widget = widget, owner = entry.owner, image = decorate(widget), label = nil, icon = nil }
end

local function destroy(marker)
    if valid(marker.component) then pcall(function() marker.component:K2_DestroyComponent(marker.component) end) end
end

local function apply(marker, label, iconId)
    if marker.label ~= label and valid(marker.widget) then
        marker.label = label
        for _, name in ipairs({ "TextBlock_86", "TextBlock" }) do
            local block = try(function() return marker.widget[name] end)
            if valid(block) then pcall(function() block:SetText(FText(label)) end) end
        end
    end
    if marker.icon ~= iconId and valid(marker.image) then
        marker.icon = iconId
        local texture = iconId and Core.icon(iconId)
        if texture then
            pcall(function() marker.image:SetBrushFromTexture(texture, false) end)
            pcall(function() marker.image:SetVisibility(VISIBLE) end)
        else
            pcall(function() marker.image:SetVisibility(1) end)
        end
    end
end

Markers.create, Markers.apply, Markers.destroy = create, apply, destroy

function Markers.debug()
    local active = {}
    for _, marker in pairs(state.active) do
        active[#active + 1] = { label = marker.label, seeable = marker.seeable == true, shown = marker.shown == true }
    end
    local unlabeled = 0
    for _, info in pairs(state.info) do
        if not info.label then unlabeled = unlabeled + 1 end
    end
    return { scanned = #state.list, active = active, unlabeled = unlabeled, scanning = state.scan ~= nil }
end

function Markers.busy()
    return state.scan ~= nil or state.pending == true or (state.cursor or 1) > 1
end

function Markers.clear()
    local count = 0
    for key, marker in pairs(state.active) do
        destroy(marker)
        state.active[key] = nil
        count = count + 1
    end
    state.platesAt, state.plates = nil, {}
    return count
end

local function labelFor(entry, mode, items)
    local custom = Core.customName(entry.key)
    local role = Core.roleOf(entry.key)
    for index, category in ipairs(Core.CATEGORIES) do
        if index > 1 and category.key == role then return custom or category.label, index, true end
    end
    local guess = Core.classify(items)
    if custom then return custom, guess, true end
    if mode ~= "all" then return nil end
    if guess then return Core.CATEGORIES[guess].label, guess, false end
    if items and #items > 0 then return Core.MIXED, nil, false end
end

local function setShown(marker, visible)
    if marker.shown == visible or not valid(marker.component) then return end
    marker.shown = visible
    pcall(function() marker.component:SetVisibility(visible, true) end)
end

local function display(marker, address, looked)
    setShown(marker, marker.seeable ~= false and address ~= looked)
end

local function showAll(visible)
    if state.shown == visible then return end
    state.shown = visible
    for _, marker in pairs(state.active) do setShown(marker, visible) end
end

local function nearer(a, b) return (a.away or math.huge) < (b.away or math.huge) end

function Markers.step(settings, menuOpen)
    if settings.markers == "off" then
        if next(state.active) then Markers.clear() end
        return
    end
    if menuOpen then showAll(false) state.looked = false return end
    state.shown = nil
    if os.clock() - (state.worldAt or -100) > WORLD_CHECK_SECONDS then
        state.worldAt = os.clock()
        local world = Core.loadedWorld()
        if world ~= state.world then
            state.world, state.scannedAt, state.scan, state.loadedAt = world, -100, nil, os.clock()
            state.list, state.info, state.cursor = {}, {}, nil
            Markers.clear()
        end
    end
    local settling = os.clock() - (state.loadedAt or -100) < SETTLE_SECONDS
    local stale = #state.list == 0 or not valid(state.list[1].inventory)
    if not state.scan and os.clock() - state.scannedAt > ((stale or settling) and RETRY_SECONDS or RESCAN_SECONDS) then
        local cached = not settling and Core.cachedContainers(settings.base_radius)
        if cached then
            state.list, state.scannedAt = cached, os.clock()
        else
            state.scan = Core.scanner(settings.base_radius)
            return
        end
    end
    if state.scan then
        if not state.scan.here or state.scan.step(SCAN_PER_STEP) then
            state.list = state.scan.list or {}
            if state.scan.here then Core.remember(state.list, settings.base_radius) end
            state.scan, state.scannedAt = nil, os.clock()
        end
        return
    end
    local sweeping = not state.cursor or state.cursor == 1
    if sweeping or not state.here then state.here = Core.playerLocation() end
    local here = state.here
    if not here then return end
    local looked, created, refreshed = lookTarget(), 0, 0
    local reach = settings.marker_distance * 100
    local prepare = reach * PREPARE_REACH
    if sweeping then
        state.cursor, state.seen, state.pending = 1, {}, false
        for _, entry in ipairs(state.list) do
            entry.spot = entry.spot or (valid(entry.owner) and try(function() return entry.owner:K2_GetActorLocation() end))
            local spot = entry.spot
            entry.away = spot and (spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2 or math.huge
        end
        table.sort(state.list, nearer)
    end
    local seen = state.seen
    local last = math.min(#state.list, state.cursor + ENTRIES_PER_STEP - 1)
    for position = state.cursor, last do
        local entry = state.list[position]
        if valid(entry.owner) and valid(entry.inventory) then
            entry.spot = entry.spot or try(function() return entry.owner:K2_GetActorLocation() end)
            local spot = entry.spot
            local distance = spot and (spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2 or math.huge
            local near, ready = distance <= reach * reach, distance <= prepare * prepare
            entry.address = entry.address or entry.owner:GetAddress()
            local address = entry.address
            local existing = state.active[address]
            if existing and not valid(existing.component) then
                destroy(existing)
                state.active[address], existing = nil, nil
            end
            if existing then
                seen[address] = true
                if not near then
                    existing.seeable = false
                    display(existing, address, looked)
                end
            end
            if ready then
                local info = state.info[address]
                local version, labels = Core.contentVersion(entry.inventory), Core.labelVersion(entry.key)
                local due = not info or info.mode ~= settings.markers or info.version ~= version or info.labels ~= labels
                    or os.clock() - info.at > REFRESH_SECONDS
                if due and refreshed > 0 then state.pending = true end
                if due and refreshed == 0 then
                    refreshed = 1
                    local _, items = Core.capture(entry.inventory)
                    local label, category, assigned = labelFor(entry, settings.markers, items)
                    info = {
                        at = os.clock(), mode = settings.markers, version = version, labels = labels, label = label, assigned = assigned,
                        icon = label and dominant(items, category),
                    }
                    state.info[address] = info
                end
                local label, assigned = info and info.label, info and info.assigned
                if info and not label and state.active[address] then
                    destroy(state.active[address])
                    state.active[address], seen[address] = nil, nil
                end
                if label then
                    seen[address] = true
                    local marker = state.active[address]
                    if not marker and created == 0 then
                        marker = create(entry)
                        created = 1
                        state.active[address] = marker
                        if marker then
                            marker.seeable = false
                            display(marker, address, looked)
                        end
                    elseif not marker then
                        state.pending = true
                    end
                    if marker then
                        apply(marker, label, info.icon)
                        if marker.assigned ~= assigned and valid(marker.widget) then
                            marker.assigned = assigned
                            pcall(function() marker.widget:SetRenderOpacity(assigned and 1.0 or 0.7) end)
                        end
                        if near and os.clock() - (marker.seenAt or -100) >= SEE_SECONDS then
                            marker.seenAt, marker.visible = os.clock(), Core.canSee(entry.owner)
                        end
                        marker.seeable = near and marker.visible
                        display(marker, address, looked)
                    end
                end
            end
        end
    end
    if state.looked ~= looked then
        state.looked = looked
        for address, marker in pairs(state.active) do display(marker, address, looked) end
    end
    state.cursor = last + 1
    if state.cursor <= #state.list then return end
    for address, marker in pairs(state.active) do
        if not seen[address] or not valid(marker.owner) or not valid(marker.component) then
            destroy(marker)
            state.active[address] = nil
        end
    end
    state.cursor, state.seen = 1, {}
end

return Markers
