local Core = require("storage_core")

local Locks = {}
local valid, try = Core.valid, Core.try

local CLICK_FUNCTION = "/Game/SurvivalGameKitV2/Blueprints/Widgets/BP_InventoryItemIcon.BP_InventoryItemIcon_C:OnMouseButtonDown"
local TOGGLE_BUTTON = "MiddleMouseButton"
local HIT_TEST_INVISIBLE, HIDDEN = 3, 2
local TINT = { R = 0.85, G = 0.62, B = 0.25, A = 0.7 }
local CLEAR = { R = 1.0, G = 1.0, B = 1.0, A = 0.0 }
local PRUNE_SECONDS = 1.5

local state = { pending = {}, tinted = {}, cells = {}, hooked = false }

function Locks.hook()
    if state.hooked then return true end
    if not valid(StaticFindObject(CLICK_FUNCTION)) then return false end
    local input = StaticFindObject("/Script/Engine.Default__KismetInputLibrary")
    if not valid(input) then return false end
    state.hooked = pcall(function()
        RegisterHook(CLICK_FUNCTION, function(context, _, event)
            local key = try(function() return input:PointerEvent_GetEffectingButton(event:get()).KeyName:ToString() end)
            if key == TOGGLE_BUTTON then state.pending[#state.pending + 1] = context:get() end
        end)
    end)
    return state.hooked
end

function Locks.process()
    if #state.pending == 0 then return false end
    local changed = false
    for _, icon in ipairs(state.pending) do
        local inventory = valid(icon) and try(function() return icon.GridInven end)
        local root = valid(icon) and try(function() return icon.ItemIndex end)
        if Core.isOwn(inventory) and type(root) == "number" then
            local _, items = Core.capture(inventory)
            for _, item in ipairs(items or {}) do
                if item.root == root then
                    Core.setLocked(inventory, item.cells, not Core.itemLocked(Core.lockedCells(inventory), item))
                    changed = true
                end
            end
        end
    end
    state.pending = {}
    return changed
end

local function cellMap(grid)
    local address = grid:GetAddress()
    local cached = state.cells[address]
    local count = try(function() return grid.InvCells:GetArrayNum() end) or 0
    if cached and cached.count == count then return cached.map end
    local map = {}
    pcall(function()
        grid.InvCells:ForEach(function(_, wrapped)
            local cell = wrapped:get()
            local index = valid(cell) and try(function() return cell.CellIndex end)
            if type(index) == "number" then map[index] = cell end
        end)
    end)
    state.cells[address] = { count = count, map = map }
    return map
end

local function tint(cell, on)
    local image = try(function() return cell.CellTint end)
    if not valid(image) then return end
    local address = image:GetAddress()
    if on then
        state.tinted[address] = image
        pcall(function() image:SetColorAndOpacity(TINT) end)
        pcall(function() image:SetVisibility(HIT_TEST_INVISIBLE) end)
    elseif state.tinted[address] then
        state.tinted[address] = nil
        pcall(function() image:SetColorAndOpacity(CLEAR) end)
        pcall(function() image:SetVisibility(HIDDEN) end)
    end
end

local function prune(inventory, locked)
    if next(locked) == nil then return end
    local address = inventory:GetAddress()
    state.prunedAt = state.prunedAt or {}
    if os.clock() - (state.prunedAt[address] or -100) < PRUNE_SECONDS then return end
    state.prunedAt[address] = os.clock()
    local _, items = Core.capture(inventory)
    if not items then return end
    local filled = {}
    for _, item in ipairs(items) do
        for _, index in ipairs(item.cells or { item.root }) do filled[index] = true end
    end
    state.emptySeen = state.emptySeen or {}
    local seen, empty = state.emptySeen[address] or {}, {}
    local now = {}
    for index in pairs(locked) do
        if not filled[index] then
            if seen[index] then empty[#empty + 1] = index else now[index] = true end
        end
    end
    state.emptySeen[address] = now
    if #empty > 0 then Core.setLocked(inventory, empty, false) end
end

function Locks.refresh(panels)
    state.applied = state.applied or {}
    for _, entry in ipairs(panels) do
        if valid(entry.inventory) and Core.isOwn(entry.inventory) then prune(entry.inventory, Core.lockedCells(entry.inventory)) end
    end
    local version = Core.lockVersion()
    for _, entry in ipairs(panels) do
        local grid = try(function() return entry.panel.GridWidget end)
        local inventory = entry.inventory
        if valid(grid) and Core.isOwn(inventory) then
            local locked = Core.lockedCells(inventory)
            local map = cellMap(grid)
            local key = version .. ":" .. inventory:GetAddress() .. ":" .. state.cells[grid:GetAddress()].count
            if state.applied[grid:GetAddress()] ~= key then
                state.applied[grid:GetAddress()] = key
                for index, cell in pairs(map) do
                    if valid(cell) then tint(cell, locked[index] == true) end
                end
            else
                for index in pairs(locked) do
                    local cell = map[index]
                    if valid(cell) then tint(cell, true) end
                end
            end
        end
    end
end

return Locks
