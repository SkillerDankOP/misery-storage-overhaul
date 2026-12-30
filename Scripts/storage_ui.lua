local Core = require("storage_core")
local MiseryUI = require("MiseryUI")
local T = require("lang")

local UI = {}
local valid, try = Core.valid, Core.try
local arrow

UI.owned = {}
local ownedSince, OWNED_SWEEP = 0, 256

function UI.own(widget)
    if not valid(widget) then return widget end
    ownedSince = ownedSince + 1
    if ownedSince >= OWNED_SWEEP then
        ownedSince = 0
        for address, owned in pairs(UI.owned) do
            if not valid(owned.widget) then UI.owned[address] = nil end
        end
    end
    UI.owned[widget:GetAddress()] = { widget = widget, name = MiseryUI.nameOf(widget) }
    return widget
end

local function isOwned(widget)
    local owned = UI.owned[widget:GetAddress()]
    return owned ~= nil and owned.name == MiseryUI.nameOf(widget)
end

local function skipOwned(extra)
    return function(node, name, kind)
        if valid(node) and isOwned(node) then return true end
        return extra and extra(node, name, kind) or false
    end
end
UI.skipOwned = skipOwned

function UI.allAlive(record, depth)
    depth = depth or 3
    for _, value in pairs(record) do
        if type(value) == "userdata" and not valid(value) then return false end
        if type(value) == "table" and depth > 1 and not UI.allAlive(value, depth - 1) then return false end
    end
    return true
end

function UI.clone(source, outer, options, map)
    options = options or {}
    options.skip = skipOwned(options.skip)
    return MiseryUI.clone(source, outer, options, map)
end
UI.find = MiseryUI.find
UI.treeRoot = MiseryUI.treeRoot
UI.copySlot = MiseryUI.copySlot
UI.structValue = MiseryUI.structValue
UI.children = MiseryUI.children
UI.clear = MiseryUI.clear
UI.copyStyle = MiseryUI.copyStyle

function UI.panelHeaderBox(panel)
    if not valid(panel) then return nil end
    local header = try(function() return panel.SizeBox_1 end)
    if valid(header) then return header end
    local root = MiseryUI.treeRoot(panel)
    return root and MiseryUI.find(root, "SizeBox_1") or nil
end

function UI.panelPlate(owner, panel)
    local header = UI.panelHeaderBox(panel)
    if not header then return nil end
    local plate, map = UI.clone(header, owner, { leaf = { EquipmentTitleHorizontal = true } })
    local row = map.EquipmentTitleHorizontal
    if not valid(plate) or not valid(row) then return nil end
    return plate, row, map
end

function UI.panelHeaderSteps(owner, panel, title, count)
    local header = UI.panelHeaderBox(panel)
    if not header then return nil end
    local steps = MiseryUI.cloneSteps(header, owner, { skip = skipOwned() })
    return function(budget)
        local done, plate, map = steps(budget)
        if not done then return false end
        MiseryUI.setText(map.EquipmentTitleText, title)
        MiseryUI.setText(map.WeightText, count or "")
        MiseryUI.setText(map.WeightText_1, "")
        return true, plate
    end
end

function UI.windowPlate(window)
    local header = try(function() return window.HeaderArea end)
    if not valid(header) then return nil end
    local plate, map = UI.clone(header, window, { leaf = { HorizontalBox_1 = true } })
    local row = map.HorizontalBox_1
    if not valid(plate) or not valid(row) then return nil end
    return plate, row
end

function UI.make(owner, name)
    local class = StaticFindObject("/Script/UMG." .. name)
    if not valid(class) or not valid(owner) then return nil end
    return StaticConstructObject(class, owner, 0, 0, 0, nil, false, false, nil)
end

function UI.arrowTexture()
    if valid(arrow) then return arrow end
    local path = "/Game/Icons/Survival/64x64/T_Arrow_64x64.T_Arrow_64x64"
    arrow = StaticFindObject(path)
    if not valid(arrow) and type(LoadAsset) == "function" then arrow = try(function() return LoadAsset(path) end) end
    return arrow
end

function UI.text(owner, template, label, opacity)
    local block = UI.make(owner, "TextBlock")
    if not valid(block) then return nil end
    if valid(template) then
        local font = MiseryUI.structValue(template, "Font", "font")
        local color = MiseryUI.structValue(template, "ColorAndOpacity", "slateColor")
        if font ~= nil then pcall(function() block:SetFont(font) end) end
        if color ~= nil then pcall(function() block:SetColorAndOpacity(color) end) end
    end
    pcall(function() block:SetRenderOpacity(opacity or 0.7) end)
    pcall(function() block:SetText(FText(T(label))) end)
    return block
end

local LIGHT_TEXT = "/Game/SurvivalGameKitV2/Blueprints/Widgets/BP_NoServers.BP_NoServers_C:WidgetTree.TextBlock_34"
local TONES = { tool = { R = 0.8, G = 0.76, B = 0.65, A = 1 }, active = { R = 0.98, G = 0.72, B = 0.28, A = 1 } }
local REST_OPACITY, light = 0.85, nil

function UI.lightTemplate()
    if valid(light) then return light end
    local known = StaticFindObject(LIGHT_TEXT)
    if valid(known) then
        light = known
        return known
    end
    for _, block in ipairs(FindAllOf("TextBlock") or {}) do
        if Core.isInstance(block) then
            local material = try(function() return block.Font.FontMaterial:GetFName():ToString() end)
            local font = try(function() return block.Font.FontObject:GetFName():ToString() end)
            if material == "T_UI_Text_Mat" and font == "Oldtimer-GOPpg_Font" then
                light = block
                return block
            end
        end
    end
end

function UI.tone(block, name)
    local color = TONES[name] or TONES.tool
    if valid(block) then pcall(function() block:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end) end
end

function UI.toolText(owner, template, label)
    local block = UI.text(owner, UI.lightTemplate() or template, label, REST_OPACITY)
    local size = valid(template) and try(function() return template.Font.Size end)
    if valid(block) and type(size) == "number" then
        pcall(function()
            local font = block.Font
            font.Size = size
            block:SetFont(font)
        end)
    end
    UI.tone(block, "tool")
    return block
end

function UI.button(owner, template)
    local button = UI.make(owner, "Button")
    if not valid(button) then return nil end
    local templateStyle = valid(template) and MiseryUI.structValue(template, "WidgetStyle", "buttonStyle")
    if templateStyle then pcall(function() button:SetStyle(templateStyle) end) end
    local style = button.WidgetStyle
    for _, state in ipairs({ "Normal", "Hovered", "Pressed", "Disabled" }) do
        pcall(function() style[state].DrawAs = 0 end)
    end
    pcall(function()
        style.NormalPadding = { Left = 2, Top = 0, Right = 2, Bottom = 0 }
        style.PressedPadding = { Left = 2, Top = 0, Right = 2, Bottom = 0 }
    end)
    pcall(function() button:SetStyle(button.WidgetStyle) end)
    pcall(function() button.IsFocusable = false end)
    return button
end

function UI.overlayButton(owner, styleTemplate, content)
    local overlay = UI.make(owner, "Overlay")
    local button = UI.button(owner, styleTemplate)
    local contentSlot = overlay:AddChildToOverlay(content)
    pcall(function() contentSlot:SetHorizontalAlignment(0) end)
    pcall(function() contentSlot:SetVerticalAlignment(2) end)
    local buttonSlot = overlay:AddChildToOverlay(button)
    pcall(function() buttonSlot:SetHorizontalAlignment(0) end)
    pcall(function() buttonSlot:SetVerticalAlignment(0) end)
    return overlay, button
end

function UI.textButton(owner, styleTemplate, textTemplate, label)
    local text = UI.toolText(owner, textTemplate, label)
    local root, button = UI.overlayButton(owner, styleTemplate, text)
    return { root = root, button = button, text = text }
end

function UI.arrowButton(owner, styleTemplate, angle)
    local button = UI.button(owner, styleTemplate)
    local image = UI.make(owner, "Image")
    local texture = UI.arrowTexture()
    if valid(image) and valid(texture) then
        pcall(function() image:SetBrushFromTexture(texture, false) end)
        pcall(function() image:SetDesiredSizeOverride({ X = 20, Y = 20 }) end)
        pcall(function() image:SetColorAndOpacity(TONES.tool) end)
        pcall(function() image:SetRenderOpacity(REST_OPACITY) end)
        button:SetContent(image)
    end
    pcall(function() button:SetRenderTransformAngle(angle) end)
    return { button = button, image = image }
end

function UI.selector(owner, styleTemplate, textTemplate, width, label)
    local row = UI.make(owner, "HorizontalBox")
    local back = UI.arrowButton(owner, styleTemplate, -90)
    local slot = row:AddChildToHorizontalBox(back.button)
    pcall(function() slot:SetVerticalAlignment(2) end)
    local box = UI.make(owner, "SizeBox")
    box:SetWidthOverride(width)
    slot = row:AddChildToHorizontalBox(box)
    pcall(function() slot:SetVerticalAlignment(2) end)
    local text = UI.toolText(owner, textTemplate, label)
    pcall(function() text:SetJustification(1) end)
    local content, pick = UI.overlayButton(owner, styleTemplate, text)
    local textSlot = box:SetContent(content)
    pcall(function() textSlot:SetHorizontalAlignment(0) end)
    local nextButton = UI.arrowButton(owner, styleTemplate, 90)
    slot = row:AddChildToHorizontalBox(nextButton.button)
    pcall(function() slot:SetVerticalAlignment(2) end)
    return { root = row, back = back, next = nextButton, text = text, pick = pick }
end

function UI.spacer(owner, fillWidth)
    local spacer = UI.make(owner, "Spacer")
    if not fillWidth then pcall(function() spacer:SetSize({ X = 12, Y = 1 }) end) end
    return spacer
end

function UI.addFill(row, widget)
    local slot = row:AddChildToHorizontalBox(widget)
    pcall(function() slot:SetSize({ SizeRule = 1, Value = 1.0 }) end)
    return slot
end

local function addFitted(owner, row, widget, share, alignment)
    local box = UI.make(owner, "ScaleBox")
    if not valid(box) then return UI.addFill(row, widget) end
    pcall(function()
        box:SetStretch(2)
        box:SetStretchDirection(1)
    end)
    local inner = box:AddChild(widget)
    pcall(function()
        inner:SetHorizontalAlignment(alignment)
        inner:SetVerticalAlignment(2)
    end)
    local slot = row:AddChildToHorizontalBox(box)
    pcall(function()
        slot:SetSize({ SizeRule = 1, Value = share })
        slot:SetVerticalAlignment(2)
    end)
end

function UI.shareRow(owner, row, left, share)
    local right = UI.make(owner, "HorizontalBox")
    if not valid(right) then return row end
    addFitted(owner, row, left, share, 1)
    addFitted(owner, row, right, 1 - share, 3)
    return right
end

function UI.addCentered(row, widget)
    local slot = row:AddChildToHorizontalBox(widget)
    pcall(function() slot:SetVerticalAlignment(2) end)
    return slot
end

local function slotSettings(child)
    local settings = {}
    local slot = valid(child) and try(function() return child.Slot end)
    if not valid(slot) then return settings end
    settings.size = MiseryUI.structValue(slot, "Size", "childSize")
    settings.padding = MiseryUI.structValue(slot, "Padding", "margin")
    settings.horizontal = try(function() return slot.HorizontalAlignment end)
    settings.vertical = try(function() return slot.VerticalAlignment end)
    return settings
end

local function applySlot(slot, settings)
    if not valid(slot) then return end
    if settings.size then pcall(function() slot:SetSize(settings.size) end) end
    if settings.padding then pcall(function() slot:SetPadding(settings.padding) end) end
    if settings.horizontal ~= nil then pcall(function() slot:SetHorizontalAlignment(settings.horizontal) end) end
    if settings.vertical ~= nil then pcall(function() slot:SetVerticalAlignment(settings.vertical) end) end
end

local userWidget

local function holdsUserWidget(widget)
    userWidget = valid(userWidget) and userWidget or StaticFindObject("/Script/UMG.UserWidget")
    if not valid(widget) or not valid(userWidget) then return true end
    if try(function() return widget:IsA(userWidget) end) ~= false then return true end
    local count = try(function() return widget:GetChildrenCount() end) or 0
    for index = 0, count - 1 do
        if holdsUserWidget(try(function() return widget:GetChildAt(index) end)) then return true end
    end
    return false
end

function UI.insertAll(panel, index, widgets)
    if not valid(panel) then return nil end
    for _, widget in ipairs(widgets) do
        if not valid(widget) then return nil end
    end
    local count = try(function() return panel:GetChildrenCount() end) or 0
    local moved = {}
    for position = index, count - 1 do
        local child = try(function() return panel:GetChildAt(position) end)
        if holdsUserWidget(child) then return nil end
        moved[#moved + 1] = { widget = child, settings = slotSettings(child) }
    end
    for position = count - 1, index, -1 do pcall(function() panel:RemoveChildAt(position) end) end
    local slots = {}
    for _, widget in ipairs(widgets) do
        UI.own(widget)
        slots[#slots + 1] = panel:AddChild(widget)
    end
    for _, entry in ipairs(moved) do applySlot(panel:AddChild(entry.widget), entry.settings) end
    return slots
end

function UI.insertAt(panel, index, widget)
    local slots = UI.insertAll(panel, index, { widget })
    return slots and slots[1]
end

local SELF_HIT_ONLY, NO_HIT, TOP = 4, 3, 1

local function desiredHeight(widget)
    pcall(function() widget:ForceLayoutPrepass() end)
    return try(function() return widget:GetDesiredSize().Y end) or 0
end

local layers, original = {}, {}

local function clearLayers(overlay)
    local key = overlay:GetAddress()
    if layers[key] then UI.removeLayer(layers[key]) end
    for _, child in ipairs(MiseryUI.children(overlay)) do
        if isOwned(child) then pcall(function() child:RemoveFromParent() end) end
    end
end

function UI.layerBelow(owner, anchor, rows)
    for _, row in ipairs(rows) do
        if not valid(row) then return nil end
    end
    local column = valid(anchor) and try(function() return anchor:GetParent() end)
    local overlay = valid(column) and try(function() return column:GetParent() end)
    if not valid(overlay) or Core.className(overlay) ~= "Overlay" then return nil end
    clearLayers(overlay)
    local layer = UI.make(owner, "VerticalBox")
    if not valid(layer) then return nil end
    pcall(function() layer:SetVisibility(SELF_HIT_ONLY) end)
    local ghosts = {}
    local last = try(function() return column:GetChildIndex(anchor) end) or -1
    for index = 0, last do
        local child = try(function() return column:GetChildAt(index) end)
        local ghost = UI.make(owner, "Spacer")
        if not valid(child) or not valid(ghost) then return nil end
        pcall(function() ghost:SetVisibility(NO_HIT) end)
        applySlot(layer:AddChildToVerticalBox(ghost), { padding = slotSettings(child).padding })
        ghosts[#ghosts + 1] = { source = child, ghost = ghost }
    end
    for _, row in ipairs(rows) do layer:AddChildToVerticalBox(row) end
    local slot = overlay:AddChildToOverlay(layer)
    MiseryUI.copySlot(slot, column)
    pcall(function() slot:SetVerticalAlignment(TOP) end)
    local following = try(function() return column:GetChildAt(last + 1) end)
    local spaced = valid(following) and following or anchor
    local base = original[spaced:GetAddress()] or {}
    original[spaced:GetAddress()] = base
    base.padding = base.padding or slotSettings(spaced).padding or { Left = 0, Top = 0, Right = 0, Bottom = 0 }
    local handle = { layer = layer, spaced = spaced, below = spaced ~= anchor, ghosts = ghosts, rows = rows, padding = base.padding, room = -1 }
    if valid(following) and Core.className(following) == "SizeBox" and try(function() return following.bOverride_HeightOverride end) == true then
        handle.squeeze = following
        base.height = base.height or try(function() return following.HeightOverride end)
        handle.squeezeBase, handle.base = base.height, base
    end
    layers[overlay:GetAddress()], handle.overlay = handle, overlay:GetAddress()
    UI.own(layer)
    UI.fitLayer(handle)
    return handle
end

function UI.fitLayer(handle)
    if not handle or not valid(handle.layer) or not valid(handle.spaced) then return end
    for _, entry in ipairs(handle.ghosts) do
        if valid(entry.source) and valid(entry.ghost) then
            local height = desiredHeight(entry.source)
            if height ~= entry.height then
                entry.height = height
                pcall(function() entry.ghost:SetSize({ X = 1, Y = height }) end)
            end
        end
    end
    local room = 0
    for _, row in ipairs(handle.rows) do
        local margin = slotSettings(row).padding
        room = room + desiredHeight(row) + (margin and (margin.Top + margin.Bottom) or 0)
    end
    local squeeze = handle.squeeze
    if valid(squeeze) then
        local height = try(function() return squeeze.HeightOverride end)
        if type(height) == "number" and (handle.squeezeBase == nil or (handle.squeezed and height ~= handle.squeezed)) then
            handle.squeezeBase = height
            if handle.base then handle.base.height = height end
        end
        if handle.squeezeBase and (room ~= handle.room or height ~= handle.squeezed) then
            handle.squeezed = math.max(0, handle.squeezeBase - room)
            pcall(function() squeeze:SetHeightOverride(handle.squeezed) end)
        end
    end
    if room == handle.room then return end
    handle.room = room
    local base = handle.padding
    local top, bottom = base.Top + (handle.below and room or 0), base.Bottom + (handle.below and 0 or room)
    pcall(function() handle.spaced.Slot:SetPadding({ Left = base.Left, Top = top, Right = base.Right, Bottom = bottom }) end)
end

function UI.removeLayer(handle)
    if not handle then return end
    if layers[handle.overlay] == handle then layers[handle.overlay] = nil end
    if valid(handle.layer) then pcall(function() handle.layer:RemoveFromParent() end) end
    if valid(handle.spaced) then pcall(function() handle.spaced.Slot:SetPadding(handle.padding) end) end
    if valid(handle.squeeze) and handle.squeezeBase then pcall(function() handle.squeeze:SetHeightOverride(handle.squeezeBase) end) end
end

function UI.stackInside(owner, box, rows)
    for _, row in ipairs(rows) do
        if not valid(row) then return nil end
    end
    local content = valid(box) and try(function() return box:GetChildAt(0) end)
    if not valid(content) or isOwned(content) or holdsUserWidget(content) then return nil end
    local stack = UI.make(owner, "VerticalBox")
    if not valid(stack) then return nil end
    pcall(function() box:RemoveChildAt(0) end)
    stack:AddChildToVerticalBox(content)
    for _, row in ipairs(rows) do stack:AddChildToVerticalBox(row) end
    box:AddChild(stack)
    UI.own(stack)
    return { box = box, stack = stack, content = content }
end

function UI.unstack(handle)
    if not handle or not valid(handle.box) or not valid(handle.content) then return end
    pcall(function() handle.stack:RemoveFromParent() end)
    pcall(function() handle.box:AddChild(handle.content) end)
end

function UI.pressed(state, key, button)
    local down = valid(button) and try(function() return button:IsPressed() end) == true
    local edge = down and not state[key]
    state[key] = down
    return edge
end

function UI.hoverText(button, text, base)
    if not valid(button) or not valid(text) then return end
    local over = try(function() return button:IsHovered() end) == true
    pcall(function() text:SetRenderOpacity(over and 1.0 or (base or REST_OPACITY)) end)
end

function UI.hoverArrow(entry)
    if not entry or not valid(entry.button) or not valid(entry.image) then return end
    local over = try(function() return entry.button:IsHovered() end) == true
    pcall(function() entry.image:SetRenderOpacity(over and 1.0 or REST_OPACITY) end)
end

function UI.glow(button)
    pcall(function()
        local style = button.WidgetStyle
        for state, alpha in pairs({ Hovered = 0.12, Pressed = 0.2 }) do
            style[state].DrawAs = 3
            style[state].TintColor = { SpecifiedColor = { R = 1, G = 0.95, B = 0.8, A = alpha }, ColorUseRule = 0 }
        end
        button:SetStyle(button.WidgetStyle)
    end)
end

function UI.setText(block, label)
    if valid(block) then pcall(function() block:SetText(FText(T(label))) end) end
end

return UI
