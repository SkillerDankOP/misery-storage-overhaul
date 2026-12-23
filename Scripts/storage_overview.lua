local Core = require("storage_core")
local UI = require("storage_ui")
local T = require("lang")

local Overview = {}
local valid, try = Core.valid, Core.try

local STEP_SECONDS, HEADER_WIDGETS_PER_STEP = 0.001, 4

local state = {
    hud = nil, root = nil, list = nil, scroll = nil, summary = nil, filter = nil, tidy = nil, open = false,
    expanded = nil, rows = {}, index = nil, edges = {}, worker = nil, rowFont = 18,
    folded = {}, headers = {}, byAmount = false, order = nil,
}

local function bodyText(owner, label, scale, shade)
    local block = UI.text(owner, UI.lightTemplate() or state.t.plateText, label, 1.0)
    if not valid(block) then return nil end
    pcall(function()
        local font = block.Font
        font.Size = math.max(8, math.floor(state.rowFont * (scale or 1) + 0.5))
        block:SetFont(font)
    end)
    local value = shade or 0.7
    pcall(function() block:SetColorAndOpacity({ SpecifiedColor = { R = value, G = value, B = value, A = 1 }, ColorUseRule = 0 }) end)
    return block
end

local function icon(owner, id)
    local texture = Core.icon(id)
    local image = UI.make(owner, "Image")
    if not valid(image) then return nil end
    local side = math.floor(state.rowFont * 1.5 + 0.5)
    if valid(texture) then pcall(function() image:SetBrushFromTexture(texture, false) end) end
    pcall(function() image:SetDesiredSizeOverride({ X = side, Y = side }) end)
    if not valid(texture) then pcall(function() image:SetOpacity(0) end) end
    return image
end

local SCAN_PER_FRAME = 250

local function indexSource(index, source)
    if not valid(source.inventory) then return end
    local grid, list = Core.capture(source.inventory)
    if not grid then return end
    if not source.nested then source.label = Core.markedName(source.container.name, source.container.key, list) end
    for _, item in ipairs(list) do
        local record = index.byId[item.id]
        if not record then
            record = { id = item.id, name = Core.displayName(item.id), category = Core.categoryOf(item.id), total = 0, places = {}, placeIndex = {} }
            index.byId[item.id] = record
            index.items[#index.items + 1] = record
        end
        record.total = record.total + item.amount
        local key = source.inventory:GetAddress()
        local place = record.placeIndex[key]
        if not place then
            place = { source = source, amount = 0, stacks = {} }
            record.placeIndex[key] = place
            record.places[#record.places + 1] = place
        end
        place.amount = place.amount + item.amount
        place.stacks[#place.stacks + 1] = item
    end
end

local function finishIndex(index)
    table.sort(index.items, function(a, b)
        if a.category ~= b.category then return a.category < b.category end
        return a.name:lower() < b.name:lower()
    end)
    for _, record in ipairs(index.items) do
        table.sort(record.places, function(a, b) return a.source.container.distance < b.source.container.distance end)
    end
end

local function indexWorker(radius)
    local work = { phase = "scan", scan = Core.scanner(radius), sources = {}, position = 1, index = { items = {}, byId = {} } }
    return function()
        if work.phase == "scan" then
            if work.scan.step(SCAN_PER_FRAME) then
                Core.remember(work.scan.list, radius)
                work.index.containers = work.scan.list
                local byInventory = {}
                for _, entry in ipairs(work.scan.list) do
                    if valid(entry.inventory) then
                        byInventory[entry.inventory:GetAddress()] = entry
                        work.sources[#work.sources + 1] = { inventory = entry.inventory, container = entry, label = entry.name }
                    end
                end
                for _, nested in ipairs(FindAllOf("BP_MasterItemInventory_C") or {}) do
                    local parent = valid(nested) and try(function() return nested.ParentInventory end)
                    local container = valid(parent) and byInventory[parent:GetAddress()]
                    if container then
                        work.sources[#work.sources + 1] = { inventory = nested, container = container, nested = true, label = (Core.customName(container.key) or container.name) .. " / " .. Core.containerName(nested) }
                    end
                end
                work.phase = "capture"
            end
            return false
        end
        local started = os.clock()
        while work.position <= #work.sources do
            indexSource(work.index, work.sources[work.position])
            work.position = work.position + 1
            if os.clock() - started >= STEP_SECONDS then break end
        end
        if work.position > #work.sources then
            finishIndex(work.index)
            return true, work.index
        end
        return false
    end
end

local function templates(hud)
    local list = try(function() return hud.BP_CharacterInvList end)
    local own = Core.ownInventories()[1]
    local panel = own and own.panel
    if not valid(panel) then
        for _, candidate in ipairs(FindAllOf("BP_InventoryPanel_C") or {}) do
            if Core.shown(candidate) then panel = candidate break end
        end
    end
    if not valid(list) or not valid(panel) then return nil end
    local lock = try(function() return hud.BP_CodeLockPanel end)
    return {
        textBox = valid(lock) and try(function() return lock.TextBox end) or nil,
        list = list, panel = panel, listRoot = UI.treeRoot(list),
        plateText = try(function() return panel.WeightText end),
        buttonStyle = try(function() return panel.HideViewButton end),
        anchor = try(function() return hud.BP_ExtCharacterEquipment end),
    }
end

local BACKGROUNDS = { "BackgroundImageNormal", "BackgroundImageHovered", "BackgroundImageFocused", "BackgroundImageReadOnly" }

local function searchBox(hud, t)
    local plate, row = UI.panelPlate(hud, t.panel)
    local box = plate and UI.make(hud, "EditableTextBox")
    if not valid(box) then return nil end
    if valid(t.textBox) then UI.copyStyle(box, t.textBox) end
    local model = UI.toolText(hud, t.plateText, "")
    local font = UI.structValue(model or t.plateText, "Font", "font")
    pcall(function()
        local style = box.WidgetStyle
        for _, key in ipairs(BACKGROUNDS) do style[key].DrawAs = 0 end
        style.Padding = { Left = 0, Top = 0, Right = 0, Bottom = 0 }
        if font then
            pcall(function() style.TextStyle.Font = font end)
            pcall(function() style.Font = font end)
        end
        box.WidgetStyle = style
    end)
    local color = UI.structValue(model or t.plateText, "ColorAndOpacity", "slateColor")
    if color then pcall(function() box:SetForegroundColor(color.SpecifiedColor) end) end
    pcall(function() box:SetHintText(FText(T("SEARCH"))) end)
    pcall(function() box:SetJustification(0) end)
    local slot = UI.addFill(row, box)
    local title = try(function() return t.panel.EquipmentTitleText end)
    if not valid(title) then
        local panelRoot = UI.treeRoot(t.panel)
        title = panelRoot and UI.find(panelRoot, "EquipmentTitleText")
    end
    local inset = title and UI.structValue(try(function() return title.Slot end), "Padding", "margin")
    if inset then pcall(function() slot:SetPadding(inset) end) end
    local order = UI.textButton(hud, t.buttonStyle, t.plateText, state.byAmount and "BY AMOUNT" or "BY NAME")
    UI.addCentered(row, order.root)
    return { plate = plate, box = box, order = order }
end

-- WHY: the whole overview took 8 ms in the frame after the first inventory open; each stage runs on its
-- own frame and the tree joins the HUD canvas only in the last one, so a half-built overview never shows.
local BUILD_STAGES = {
    function(b)
        local t = templates(b.hud)
        if not t or not valid(t.anchor) or not t.listRoot then return false end
        b.canvas = try(function() return t.anchor:GetParent() end)
        if not valid(b.canvas) then return false end
        b.t = t
    end,
    function(b)
        local root, map = UI.clone(b.t.listRoot, b.hud, {
            leaf = { VerticalBox_114 = true },
            skip = function(_, name) return name == "HorizontalBox_Hints" end,
        })
        b.root, b.map, b.title, b.list = root, map, map.TextBlock_187, map.VerticalBox_114
        if not valid(root) or not valid(b.title) or not valid(b.list) then return false end
        pcall(function() b.title:SetText(FText(T("Storage"))) end)
    end,
    function(b)
        b.bar, b.row = UI.panelPlate(b.hud, b.t.panel)
        if not b.bar then return end
        b.filter = b.makeFilter(b.hud, b.t.buttonStyle, b.t.plateText)
        b.row = UI.shareRow(b.hud, b.row, b.filter.root, 0.5)
    end,
    function(b)
        if not b.bar then return end
        b.summary = UI.toolText(b.hud, b.t.plateText, "")
        UI.addCentered(b.row, b.summary)
        UI.addCentered(b.row, UI.spacer(b.hud, false))
        b.tidy = UI.textButton(b.hud, b.t.buttonStyle, b.t.plateText, "TIDY")
        UI.addCentered(b.row, b.tidy.root)
    end,
    function(b)
        if not b.bar then return end
        local column = try(function() return b.title:GetParent() end)
        local index = (try(function() return column:GetChildIndex(b.title) end) or 1) + 1
        local slot = UI.insertAt(column, index, b.bar)
        local scrollArea = try(function() return column:GetChildAt(index + 1) end)
        if valid(scrollArea) then UI.copySlot(slot, scrollArea) end
        local padding = UI.structValue(try(function() return b.t.panel.Slot end), "Padding", "margin")
        if padding then pcall(function() slot:SetPadding(padding) end) end
        pcall(function() slot:SetSize({ SizeRule = 0, Value = 1.0 }) end)
        b.column, b.index = column, index
    end,
    function(b)
        if not b.bar then return end
        b.search = searchBox(b.hud, b.t)
        if b.search then
            local searchSlot = UI.insertAt(b.column, b.index + 1, b.search.plate)
            UI.copySlot(searchSlot, b.bar)
        end
    end,
    function(b)
        local t = b.t
        state.hud, state.t = b.hud, t
        state.rowFont = math.floor((try(function() return t.plateText.Font.Size end) or 20) * 0.9 + 0.5)
        state.filter, state.summary, state.tidy, state.search = b.filter, b.summary, b.tidy, b.search
        local slot = b.canvas:AddChildToCanvas(b.root)
        pcall(function() slot:SetZOrder(0) end)
        state.slot, state.root, state.list = slot, b.root, b.list
        state.scroll = b.map.ScrollBox_DeckControls or b.map.ScrollBox
        b.root:SetVisibility(1)
    end,
}

function Overview.build(hud, makeFilter)
    local b = state.building
    if not b or not valid(b.hud) or b.hud:GetAddress() ~= hud:GetAddress() then
        b = { hud = hud, at = 1 }
        state.building = b
    end
    b.makeFilter = makeFilter
    if b.at > 1 and not UI.allAlive(b) then
        state.building = nil
        return false
    end
    if BUILD_STAGES[b.at](b) == false then
        state.building = nil
        return false
    end
    b.at = b.at + 1
    if b.at > #BUILD_STAGES then state.building = nil end
    return true
end

function Overview.isBuiltFor(hud)
    return valid(state.root) and valid(state.hud) and valid(hud) and state.hud:GetAddress() == hud:GetAddress()
end

local function follow()
    local anchor = state.t and state.t.anchor
    if valid(anchor) and valid(state.slot) then UI.copySlot(state.slot, anchor) end
end

local function addLine(widget, padding)
    local slot = state.list:AddChildToVerticalBox(widget)
    if padding then pcall(function() slot:SetPadding(padding) end) end
    return slot
end

local function actionButton(line, label)
    local text = bodyText(state.hud, label, 0.9, 0.85)
    pcall(function() text:SetRenderOpacity(0.7) end)
    local root, button = UI.overlayButton(state.hud, state.t.buttonStyle, text)
    local slot = UI.addCentered(line, root)
    pcall(function() slot:SetPadding({ Left = state.rowFont * 0.8, Top = 0, Right = 0, Bottom = 0 }) end)
    return { root = root, button = button, text = text }
end

local function placeLines(entry)
    local hud, inset = state.hud, state.rowFont * 0.6
    local lines = {}
    for _, place in ipairs(entry.record.places) do
        local line = UI.make(hud, "HorizontalBox")
        local label = bodyText(hud, string.format("%s  %dm  x%d", place.source.label, math.floor(place.source.container.distance + 0.5), place.amount), 0.85, 0.6)
        pcall(function() label:SetTextOverflowPolicy(1) end)
        local labelSlot = UI.addFill(line, label)
        pcall(function() labelSlot:SetVerticalAlignment(2) end)
        local open, take = actionButton(line, "OPEN"), actionButton(line, "TAKE")
        lines[#lines + 1] = { place = place, open = open, take = take, down = {}, root = line }
    end
    return lines, { Left = inset * 2 + state.rowFont * 1.5, Top = 0, Right = inset * 2, Bottom = inset * 0.25 }
end

local function collapse(entry)
    for _, line in ipairs(entry.places or {}) do
        if valid(line.root) then pcall(function() line.root:RemoveFromParent() end) end
    end
    entry.places = nil
end

local function toggle(entry)
    local id = entry.record.id
    for _, other in ipairs(state.rows) do
        if other.places then collapse(other) end
    end
    if state.expanded == id then
        state.expanded = nil
        return true
    end
    state.expanded = id
    local index = try(function() return state.list:GetChildIndex(entry.root) end)
    if type(index) ~= "number" or index < 0 then return false end
    local lines, padding = placeLines(entry)
    local widgets = {}
    for _, line in ipairs(lines) do widgets[#widgets + 1] = line.root end
    local slots = UI.insertAll(state.list, index + 1, widgets)
    if not slots then return false end
    for _, slot in ipairs(slots) do pcall(function() slot:SetPadding(padding) end) end
    entry.places = lines
    return true
end

local function scrollOffset()
    return valid(state.scroll) and try(function() return state.scroll:GetScrollOffset() end) or 0
end

local function byAmount(a, b)
    if a.category ~= b.category then return a.category < b.category end
    if a.total ~= b.total then return a.total > b.total end
    return a.name:lower() < b.name:lower()
end

local function sortedItems()
    if not state.byAmount then return state.index.items end
    if state.order and state.order.index == state.index then return state.order end
    local list = { index = state.index }
    for position, record in ipairs(state.index.items) do list[position] = record end
    table.sort(list, byAmount)
    state.order = list
    return list
end

local function addRecord(record, inset)
    local hud = state.hud
    local row = UI.make(hud, "HorizontalBox")
    local image = icon(hud, record.id)
    if image then
        local imageSlot = UI.addCentered(row, image)
        pcall(function() imageSlot:SetPadding({ Left = 0, Top = 0, Right = inset, Bottom = 0 }) end)
    end
    local name = bodyText(hud, record.name, 1, 0.8)
    pcall(function() name:SetTextOverflowPolicy(1) end)
    local nameSlot = UI.addFill(row, name)
    pcall(function() nameSlot:SetVerticalAlignment(2) end)
    UI.addCentered(row, bodyText(hud, T("x%d  in %d", record.total, #record.places), 1, 0.6))
    local rowRoot, button = UI.overlayButton(hud, state.t.buttonStyle, row)
    UI.glow(button)
    addLine(rowRoot, { Left = inset, Top = inset * 0.25, Right = inset * 2, Bottom = 0 })
    local entry = { record = record, button = button, down = {}, root = rowRoot }
    state.rows[#state.rows + 1] = entry
    if state.expanded == record.id then
        local lines, padding = placeLines(entry)
        for _, line in ipairs(lines) do addLine(line.root, padding) end
        entry.places = lines
    end
end

local function renderWorker(filter, keepScroll)
    local hud = state.hud
    local inset = state.rowFont * 0.6
    local keep = keepScroll and scrollOffset() or 0
    local shownCategory, built, count, position = nil, 0, {}, 1
    local records = {}
    local query = (state.query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local foldable = filter == 1 and query == ""
    for _, record in ipairs(sortedItems()) do
        if (filter == 1 or record.category == filter) and (query == "" or record.name:lower():find(query, 1, true)) then
            local seen = count[record.category] or 0
            count[record.category] = seen + 1
            if seen == 0 or not (foldable and state.folded[record.category]) then records[#records + 1] = record end
        end
    end
    UI.clear(state.list)
    state.rows, state.headers = {}, {}
    UI.setText(state.summary, T("%d IN BASE", #(state.index.containers or {})))
    local heading
    return function()
        local started = os.clock()
        while position <= #records do
            local record = records[position]
            if record.category ~= shownCategory then
                local tally = tostring(count[record.category])
                if foldable then tally = tally .. (state.folded[record.category] and "  +" or "  -") end
                heading = heading or UI.panelHeaderSteps(hud, state.t.panel, Core.CATEGORIES[record.category].label, tally)
                local done, header = true, nil
                if heading then done, header = heading(HEADER_WIDGETS_PER_STEP) end
                if not done then return false end
                heading, shownCategory = nil, record.category
                if header and foldable then
                    local button
                    header, button = UI.overlayButton(hud, state.t.buttonStyle, header)
                    UI.glow(button)
                    state.headers[#state.headers + 1] = { button = button, category = record.category, down = {} }
                end
                if header then addLine(header, { Left = 0, Top = inset, Right = 0, Bottom = inset * 0.5 }) end
                if foldable and state.folded[record.category] then
                    position, built = position + 1, built + 1
                    goto continue
                end
                if os.clock() - started >= STEP_SECONDS then break end
            end
            position = position + 1
            addRecord(record, inset)
            built = built + 1
            if os.clock() - started >= STEP_SECONDS then break end
            ::continue::
        end
        if keep > 0 and valid(state.scroll) then pcall(function() state.scroll:SetScrollOffset(keep) end) end
        if position > #records then
            if built == 0 then
                local empty = query ~= "" and "Nothing matches" or "Nothing stored here"
                addLine(bodyText(hud, empty, 1, 0.6), { Left = inset, Top = inset, Right = 0, Bottom = 0 })
            end
            return true
        end
        return false
    end
end

function Overview.render(filter, keepScroll)
    if not valid(state.list) or not state.index then return end
    state.worker = renderWorker(filter, keepScroll)
end

function Overview.refresh(radius, filter)
    UI.setText(state.summary, "SCANNING")
    local began = os.clock()
    local indexing = indexWorker(radius)
    state.worker = function()
        local done, index = indexing()
        if not done then return false end
        state.index = index
        state.worker = renderWorker(filter, true)
        print(string.format("[MiseryStorage] overview indexed in %.0fms (spread over frames)\n", (os.clock() - began) * 1000))
        return false
    end
end

function Overview.step()
    local worker = state.worker
    if not worker then return end
    local ok, done = pcall(worker)
    if not ok then
        print("[MiseryStorage] overview error: " .. tostring(done) .. "\n")
        state.worker = nil
    elseif done and state.worker == worker then
        state.worker = nil
    end
end

function Overview.show(radius, filter)
    if not valid(state.root) then return end
    follow()
    local anchor = state.t and state.t.anchor
    if valid(anchor) and state.anchorVisibility == nil then
        state.anchorVisibility = try(function() return anchor:GetVisibility() end)
        pcall(function() anchor:SetVisibility(1) end)
    end
    state.root:SetVisibility(4)
    state.open = true
    Overview.refresh(radius, filter)
end

-- WHY: the anchor is the external equipment panel (mannequins); restoring it after the game closed the
-- inventory left that panel on screen with no way to close it, so a closing inventory keeps the game's state.
function Overview.hide(inventoryClosed)
    if valid(state.root) then state.root:SetVisibility(1) end
    local anchor = state.t and state.t.anchor
    if not inventoryClosed and valid(anchor) and state.anchorVisibility ~= nil then
        local previous = state.anchorVisibility
        pcall(function() anchor:SetVisibility(previous) end)
    end
    state.anchorVisibility, state.worker, state.open = nil, nil, false
end

function Overview.destroy()
    Overview.hide()
    if valid(state.root) then pcall(function() state.root:RemoveFromParent() end) end
    state.root = nil
end

function Overview.isOpen() return state.open and valid(state.root) end

function Overview.anchorInUse()
    local anchor = state.t and state.t.anchor
    return not Overview.isOpen() and Core.shown(anchor)
end

function Overview.debug()
    local items = {}
    for index, record in ipairs(state.index and state.index.items or {}) do
        if index > 60 then break end
        items[#items + 1] = { id = record.id, total = record.total, places = #record.places }
    end
    return {
        open = Overview.isOpen(), rows = #state.rows, expanded = state.expanded, working = state.worker ~= nil,
        scroll = valid(state.scroll) and try(function() return state.scroll:GetScrollOffset() end) or nil,
        children = valid(state.list) and try(function() return state.list:GetChildrenCount() end) or nil,
        items = items,
    }
end

function Overview.expand(id) state.expanded = id end

function Overview.pressRow(id)
    for _, entry in ipairs(state.rows) do
        if entry.record.id == id then return toggle(entry) end
    end
    return false
end

function Overview.scrollTo(offset)
    if valid(state.scroll) then pcall(function() state.scroll:SetScrollOffset(offset) end) end
end

function Overview.tidyText() return state.tidy and state.tidy.text end

function Overview.findPlace(id, index)
    if not state.index then return nil end
    for _, record in ipairs(state.index.items) do
        if record.id == id then return record, record.places[index or 1] end
    end
end

function Overview.setQuery(text)
    state.query = text or ""
    if state.search and valid(state.search.box) then pcall(function() state.search.box:SetText(FText(state.query)) end) end
    if Overview.isOpen() then state.queryChanged = true end
end

local function pollQuery(actions)
    local box = state.search and state.search.box
    if valid(box) then
        local text = try(function() return box:GetText():ToString() end)
        if text and text ~= (state.query or "") then
            state.query = text
            state.queryChanged = true
        end
    end
    if state.queryChanged then
        state.queryChanged = false
        actions.rerender()
    end
end

function Overview.filterText() return state.filter and state.filter.text end

function Overview.counts()
    if not Overview.isOpen() or not state.index then return nil end
    local counts = {}
    for _, record in ipairs(state.index.items) do counts[record.category] = (counts[record.category] or 0) + 1 end
    return counts
end

function Overview.fold(category) state.folded[category] = not state.folded[category] or nil end

function Overview.switchOrder()
    state.byAmount = not state.byAmount
    if state.search and state.search.order then UI.setText(state.search.order.text, state.byAmount and "BY AMOUNT" or "BY NAME") end
end

function Overview.poll(actions)
    if not Overview.isOpen() then return end
    Overview.step()
    if state.filter then
        if UI.pressed(state.edges, "filterBack", state.filter.back.button) then actions.filter(-1) end
        if UI.pressed(state.edges, "filterNext", state.filter.next.button) then actions.filter(1) end
        if UI.pressed(state.edges, "filterPick", state.filter.pick) then actions.pick() end
        UI.hoverArrow(state.filter.back)
        UI.hoverArrow(state.filter.next)
        UI.hoverText(state.filter.pick, state.filter.text)
    end
    local order = state.search and state.search.order
    if order then
        if UI.pressed(state.edges, "order", order.button) then
            Overview.switchOrder()
            actions.rerender()
        end
        UI.hoverText(order.button, order.text)
    end
    if state.tidy then
        if UI.pressed(state.edges, "tidy", state.tidy.button) then actions.tidy(state.tidy.text) end
        UI.hoverText(state.tidy.button, state.tidy.text)
    end
    if state.index then pollQuery(actions) end
    if state.worker then return end
    local hovered = try(function() return state.root:IsHovered() end) ~= false
    if not hovered and not state.edges.listDown then return end
    state.edges.listDown = false
    for _, header in ipairs(state.headers) do
        if UI.pressed(header.down, "fold", header.button) then
            Overview.fold(header.category)
            actions.rerender()
            return
        end
        if header.down.fold then state.edges.listDown = true end
    end
    for _, entry in ipairs(state.rows) do
        if UI.pressed(entry.down, "row", entry.button) then
            if not toggle(entry) then actions.rerender() end
            return
        end
        if entry.down.row then state.edges.listDown = true end
        for _, line in ipairs(entry.places or {}) do
            if UI.pressed(line.down, "open", line.open.button) then actions.open(line.place) end
            if UI.pressed(line.down, "take", line.take.button) then actions.take(entry.record, line.place) end
            UI.hoverText(line.open.button, line.open.text, 0.7)
            UI.hoverText(line.take.button, line.take.text, 0.7)
        end
    end
end

return Overview
