local Core = require("storage_core")
local MiseryUI = require("MiseryUI")
local T = require("lang")

local UI = {}
local valid, try = Core.valid, Core.try
local arrow

UI.owned = {}

function UI.own(widget)
    if valid(widget) then UI.owned[widget:GetAddress()] = true end
    return widget
end

local function skipOwned(extra)
    return function(node, name, kind)
        if valid(node) and UI.owned[node:GetAddress()] then return true end
        return extra and extra(node, name, kind) or false
    end
end
UI.skipOwned = skipOwned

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

function UI.panelPlate(owner, panel)
    local root = MiseryUI.treeRoot(panel)
    local header = root and MiseryUI.find(root, "SizeBox_1")
    if not header then return nil end
    local plate, map = UI.clone(header, owner, { leaf = { EquipmentTitleHorizontal = true } })
    local row = map.EquipmentTitleHorizontal
    if not valid(plate) or not valid(row) then return nil end
    return plate, row, map
end

function UI.panelHeader(owner, panel, title, count)
    local root = MiseryUI.treeRoot(panel)
    local header = root and MiseryUI.find(root, "SizeBox_1")
    if not header then return nil end
    local plate, map = UI.clone(header, owner)
    MiseryUI.setText(map.EquipmentTitleText, title)
    MiseryUI.setText(map.WeightText, count or "")
    MiseryUI.setText(map.WeightText_1, "")
    return plate, map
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
        pcall(function() block:SetFont(template.Font) end)
        pcall(function() block:SetColorAndOpacity(template.ColorAndOpacity) end)
    end
    pcall(function() block:SetRenderOpacity(opacity or 0.7) end)
    pcall(function() block:SetText(FText(T(label))) end)
    return block
end

function UI.button(owner, template)
    local button = UI.make(owner, "Button")
    if not valid(button) then return nil end
    if valid(template) then pcall(function() button:SetStyle(template.WidgetStyle) end) end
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
    local text = UI.text(owner, textTemplate, label)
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
        pcall(function() image:SetColorAndOpacity({ R = 0.16, G = 0.16, B = 0.16, A = 0.85 }) end)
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
    local text = UI.text(owner, textTemplate, label)
    pcall(function() text:SetJustification(1) end)
    local textSlot = box:SetContent(text)
    pcall(function() textSlot:SetHorizontalAlignment(2) end)
    local nextButton = UI.arrowButton(owner, styleTemplate, 90)
    slot = row:AddChildToHorizontalBox(nextButton.button)
    pcall(function() slot:SetVerticalAlignment(2) end)
    return { root = row, back = back, next = nextButton, text = text }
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

function UI.addCentered(row, widget)
    local slot = row:AddChildToHorizontalBox(widget)
    pcall(function() slot:SetVerticalAlignment(2) end)
    return slot
end

local function slotSettings(child)
    local settings = {}
    pcall(function()
        local slot = child.Slot
        settings.size = slot.Size
        settings.padding = slot.Padding
        settings.horizontal = slot.HorizontalAlignment
        settings.vertical = slot.VerticalAlignment
    end)
    return settings
end

local function applySlot(slot, settings)
    if not valid(slot) then return end
    if settings.size then pcall(function() slot:SetSize(settings.size) end) end
    if settings.padding then pcall(function() slot:SetPadding(settings.padding) end) end
    if settings.horizontal ~= nil then pcall(function() slot:SetHorizontalAlignment(settings.horizontal) end) end
    if settings.vertical ~= nil then pcall(function() slot:SetVerticalAlignment(settings.vertical) end) end
end

function UI.insertAt(panel, index, widget)
    UI.own(widget)
    local inserted = try(function() return panel:InsertChildAt(index, widget) end)
    if valid(inserted) and try(function() return panel:GetChildIndex(widget) end) == index then return inserted end
    if valid(inserted) then pcall(function() panel:RemoveChild(widget) end) end
    local count = try(function() return panel:GetChildrenCount() end) or 0
    local moved = {}
    for position = index, count - 1 do
        local child = try(function() return panel:GetChildAt(position) end)
        if valid(child) then moved[#moved + 1] = { widget = child, settings = slotSettings(child) } end
    end
    for position = count - 1, index, -1 do pcall(function() panel:RemoveChildAt(position) end) end
    local slot = panel:AddChild(widget)
    for _, entry in ipairs(moved) do applySlot(panel:AddChild(entry.widget), entry.settings) end
    return slot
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
    pcall(function() text:SetRenderOpacity(over and 1.0 or (base or 0.7)) end)
end

function UI.hoverArrow(entry)
    if not entry or not valid(entry.button) or not valid(entry.image) then return end
    local over = try(function() return entry.button:IsHovered() end) == true
    local shade = over and 0.05 or 0.16
    pcall(function() entry.image:SetColorAndOpacity({ R = shade, G = shade, B = shade, A = over and 1.0 or 0.85 }) end)
end

function UI.setText(block, label)
    if valid(block) then pcall(function() block:SetText(FText(T(label))) end) end
end

return UI
