local Core = require("storage_core")
local T = require("lang")

local Crafting = {}
local valid, try, isInstance = Core.valid, Core.try, Core.isInstance

local LISTING = "/Game/SurvivalGameKitV2/Blueprints/Widgets/BP_CraftingListing.BP_CraftingListing_C"
local MENUS = { "BP_ExtCraftingMenu_C", "BP_CraftingMenu_C" }
local LISTS = { "CraftingRecipeList", "ScrollBox_179" }
local PULL_BUTTON = "MiddleMouseButton"
local Key = {
    cost = "ItemCost_21_27A61614462A4CE9010DEEBFACCDD122",
    item = "Item_2_75DA1F3645FDA366094190A853658F2B",
    amount = "Amount_5_9BB6E2444CD3AA340121BA986DA11205",
}
local CAPTURES_PER_STEP, SCAN_PER_STEP, REFRESH_SECONDS, MENU_SECONDS, ANNOTATE_SECONDS = 2, 20, 5, 1, 0.25

local state = {
    hooked = false, pending = {}, menu = nil, menuAt = -100, totals = nil, refresh = nil, refreshedAt = -100,
    annotatedAt = -100, originals = {},
}

function Crafting.hook()
    if state.hooked then return true end
    local click = LISTING .. ":OnMouseButtonDown"
    if not valid(StaticFindObject(click)) then return false end
    local input = StaticFindObject("/Script/Engine.Default__KismetInputLibrary")
    if not valid(input) then return false end
    state.hooked = pcall(function()
        RegisterHook(click, function(context, _, event)
            local key = try(function() return input:PointerEvent_GetEffectingButton(event:get()).KeyName:ToString() end)
            if key == PULL_BUTTON then state.pending[#state.pending + 1] = context:get() end
        end)
    end)
    return state.hooked
end

function Crafting.costs(listing)
    local list = {}
    pcall(function()
        listing.CraftingRecipe[Key.cost]:ForEach(function(_, wrapped)
            local cost = wrapped:get()
            local id = cost[Key.item].RowName:ToString()
            local amount = tonumber(cost[Key.amount]) or 0
            if id ~= "None" and amount > 0 then list[#list + 1] = { id = id, amount = amount } end
        end)
    end)
    return list
end

function Crafting.carried(id)
    local total = 0
    for _, own in ipairs(Core.ownInventories()) do total = total + Core.totalOf(own.inventory, id) end
    return total
end

function Crafting.takeRequests()
    local requests = {}
    for _, listing in ipairs(state.pending) do
        if valid(listing) then
            local costs = Crafting.costs(listing)
            if #costs > 0 then requests[#requests + 1] = { costs = costs, name = try(function() return listing.CraftingRecipeRowName:ToString() end) or "?" } end
        end
    end
    state.pending = {}
    return requests
end

local function listings(menu)
    for _, name in ipairs(LISTS) do
        local list = try(function() return menu[name] end)
        if valid(list) and (try(function() return list:GetChildrenCount() end) or 0) > 0 then return list end
    end
end

local function usable(menu)
    return valid(menu) and try(function() return menu:IsVisible() end) == true and listings(menu) ~= nil
end

local function findMenu()
    if usable(state.menu) then return state.menu end
    if os.clock() - state.menuAt < MENU_SECONDS then return nil end
    state.menuAt, state.menu = os.clock(), nil
    for _, class in ipairs(MENUS) do
        for _, menu in ipairs(FindAllOf(class) or {}) do
            local live = (try(function() return menu:GetFullName() end) or ""):find("/Engine/Transient", 1, true)
            if live and isInstance(menu) and usable(menu) then
                state.menu = menu
                return menu
            end
        end
    end
end

function Crafting.requestAt(index)
    state.menuAt = -100
    local menu = findMenu()
    if not menu then return false, "no crafting menu" end
    local list = listings(menu)
    local listing = list and try(function() return list:GetChildAt(index - 1) end)
    if not valid(listing) then return false, "no listing " .. index end
    state.pending[#state.pending + 1] = listing
    return true
end

local function refresher(radius)
    local scan, list, position, totals = nil, nil, 1, {}
    return function()
        if not list then
            list = Core.cachedContainers(radius)
            if not list then
                if not scan then
                    scan = Core.scanner(radius)
                    return not scan.here
                end
                if not scan.step(SCAN_PER_STEP) then return false end
                Core.remember(scan.list, radius)
                list = scan.list
            end
            return false
        end
        local last = math.min(#list, position + CAPTURES_PER_STEP - 1)
        for index = position, last do
            local entry = list[index]
            if valid(entry.inventory) then
                local _, items = Core.capture(entry.inventory)
                for _, item in ipairs(items or {}) do totals[item.id] = (totals[item.id] or 0) + item.amount end
            end
        end
        position = last + 1
        if position <= #list then return false end
        state.totals = totals
        return true
    end
end

function Crafting.invalidate()
    state.refreshedAt = -100
end

local function original(widget)
    local current = try(function() return widget:GetText():ToString() end) or ""
    local record = state.originals[widget:GetAddress()]
    if record and record.shown == current then return record.base end
    state.originals[widget:GetAddress()] = { base = current }
    return current
end

local function setText(widget, text)
    state.originals[widget:GetAddress()].shown = text
    if try(function() return widget:GetText():ToString() end) ~= text then pcall(function() widget:SetText(FText(text)) end) end
end

local function annotate(listing)
    local tip = try(function() return listing.Tooltip end)
    local list = valid(tip) and try(function() return tip.RecipeCostList end)
    if not valid(list) then return end
    local costs = Crafting.costs(listing)
    local count = try(function() return list:GetChildrenCount() end) or 0
    local parts, missing, available = {}, false, false
    for index, cost in ipairs(costs) do
        local entry = index <= count and try(function() return list:GetChildAt(index - 1) end)
        local name = valid(entry) and try(function() return entry.CraftingName end)
        if valid(name) then
            local carried = Crafting.carried(cost.id)
            local stored = state.totals and state.totals[cost.id]
            local line = stored and T("%d carried, %d in base", carried, stored) or T("%d carried", carried)
            parts[#parts + 1] = line
            if carried < cost.amount then missing = true end
            if stored and stored > 0 then available = true end
            setText(name, original(name) .. "\n" .. line)
        end
    end
    local description = try(function() return tip.CraftingDescriptionText end)
    if valid(description) then
        local text = original(description)
        if available then text = text .. "\n\n" .. T("Middle-click: take materials for one more from base storage") end
        if missing and not available and state.totals then text = text .. "\n\n" .. T("Not enough in base storage") end
        setText(description, text)
    end
end

function Crafting.annotateAt(index)
    state.menuAt = -100
    local menu = findMenu()
    local list = menu and listings(menu)
    local listing = list and try(function() return list:GetChildAt(index - 1) end)
    if not valid(listing) then return false end
    annotate(listing)
    return true
end

function Crafting.step(radius)
    local menu = findMenu()
    if not menu then return end
    if state.refresh then
        if state.refresh() then state.refresh, state.refreshedAt = nil, os.clock() end
    elseif os.clock() - state.refreshedAt > REFRESH_SECONDS then
        state.refresh = refresher(radius)
    end
    if os.clock() - state.annotatedAt < ANNOTATE_SECONDS then return end
    state.annotatedAt = os.clock()
    local list = listings(menu)
    local count = list and (try(function() return list:GetChildrenCount() end) or 0) or 0
    for index = 0, count - 1 do
        local listing = try(function() return list:GetChildAt(index) end)
        local button = valid(listing) and try(function() return listing.Button_0 end)
        if valid(button) and try(function() return button:IsHovered() end) == true then annotate(listing) end
    end
end

return Crafting
