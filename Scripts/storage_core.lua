local Core = {}

Core.Key = {
    occupied = "Occupied_7_0F396F8C4E8A3B8E24C3BF9D4E366AAC",
    root = "RootIndex_4_31C49987405FF01267287D9E3381FC5E",
    cell = "SelfIndex_2_277281E743D41F5A7B4963B58ABB6819",
    item = "Item_10_95D912F14C7740665FD844AF7EA87327",
    region = "Clump_20_922CE17A46021E681A570DA71995DFBE",
    blocked = "Blocked_22_0B9BF07643B17CAA9644048ED6E763D9",
    id = "ID_2_84C2CB8945979246059C568DCD463423",
    amount = "Amount_5_62DB2267439500D86A52E0B2266494D2",
    rotated = "Rotated_18_66B00C8648A7E3BEB56C4282929D015D",
    quick = "QuickBindIndex_16_7A1D8FC742EA4742106A33A874F67F34",
    columns = "ContainerColumns_14_F97E5A5744D6545EC3C5FD967C512BF1",
    containerName = "ContainerName_12_EE9C9F0B4A29370B9E8EF09A188E8C15",
    slotInventory = "InvComponent_5_A1D58E004822DA933B61B28C627EDF23",
    slotIndex = "Index_4_ABD9C3F64229CF5D88D6FC8CCDD577B6",
    name = "Name_126_D03100674B3BD75EEF9FD9A1E4F9CC34",
    weight = "Weight_7_794436A247BB7BC85C7BF3BC8B1D13BA",
    maxStack = "MaxStack_18_C57243124FFDE0AB28797AA6F2C1E5F5",
    allowStacking = "AllowStacking_48_02CFD0D74B05709E8E432E824709C714",
    uiDetails = "UIDetails_63_DCA69CE34B9042F4D9EA6C862C26A705",
    quickIcon = "QuickSlotIcon_6_8F55469A4AFC1173708BB6B10A469E4B",
}
local Key = Core.Key

Core.CATEGORIES = {
    { key = "all", label = "All items" },
    { key = "weapons", label = "Weapons", prefixes = { "Weapon", "Magazine", "Attachment" } },
    { key = "ammo", label = "Ammo", prefixes = { "Ammo" } },
    { key = "gear", label = "Gear", prefixes = { "Equipment" } },
    { key = "tools", label = "Tools", prefixes = { "Holdable" } },
    { key = "medical", label = "Medical", prefixes = { "Consumable" } },
    { key = "food", label = "Food & drink", prefixes = { "Food", "Drink", "Plant" } },
    { key = "resources", label = "Resources", prefixes = { "Resource" } },
    { key = "trade", label = "Trade goods" },
    { key = "building", label = "Building", prefixes = { "BuildPart" } },
    { key = "artifacts", label = "Artifacts", prefixes = { "Artifact" } },
    { key = "other", label = "Other" },
}
local T = require("lang")
for _, category in ipairs(Core.CATEGORIES) do category.label = T(category.label) end
Core.MIXED = T("Mixed")
local PREFIX_CATEGORY, TRADE_INDEX = {}, nil
for index, category in ipairs(Core.CATEGORIES) do
    for _, prefix in ipairs(category.prefixes or {}) do PREFIX_CATEGORY[prefix] = index end
    if category.key == "trade" then TRADE_INDEX = index end
end

local EXCLUDED_OWNERS = { BP_DungeonDoor_C = true }

local function callIsValid(object) return object:IsValid() end

function Core.valid(object)
    if object == nil then return false end
    local ok, result = pcall(callIsValid, object)
    return ok and result == true
end
local valid = Core.valid

function Core.try(fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then return result end
end
local try = Core.try

-- WHY: every UFunction call or object read allocates about 250 bytes of shared Lua garbage, but flag checks
-- allocate none: CDOs and their subobjects carry these flags, and widgets loaded from assets are never shown.
local DEFAULT_FLAGS, LOADED_FLAG = 0x10 | 0x20 | 0x40000, 0x80000
local function hasFlags(object, flags) return object:HasAnyFlags(flags) end
local function fullName(object) return object:GetFullName() end

function Core.isInstance(object)
    if not valid(object) then return false end
    if select(2, pcall(hasFlags, object, DEFAULT_FLAGS)) == false then return true end
    local ok, name = pcall(fullName, object)
    return not (ok and name or ""):find("Default__", 1, true)
end
local isInstance = Core.isInstance

local function isVisible(widget) return widget:IsVisible() end

function Core.shown(widget)
    return isInstance(widget) and select(2, pcall(hasFlags, widget, LOADED_FLAG)) ~= true
        and select(2, pcall(isVisible, widget)) == true
end

local classNames = {}
local function classOf(object) return object:GetClass() end
local function nameOf(class) return class:GetFName():ToString() end

function Core.className(object)
    if not valid(object) then return "" end
    local ok, class = pcall(classOf, object)
    if not ok or not valid(class) then return "" end
    local address = class:GetAddress()
    local name = classNames[address]
    if not name then
        local named, text = pcall(nameOf, class)
        if not named then return "" end
        name = text
        classNames[address] = name
    end
    return name
end

local catalog = {}
local loading = nil
local TRADE_FROM = { resources = true, building = true, other = true }
local SOLD_WORDS = { "sold to", "продать" }

function Core.categoryOf(id)
    local prefix = id:match("^([^_]+)_")
    local index = PREFIX_CATEGORY[prefix or ""] or #Core.CATEGORIES
    if catalog.trade and catalog.trade[id] and TRADE_FROM[Core.CATEGORIES[index].key] then return TRADE_INDEX end
    return index
end

local function detailKeys(instance)
    local keys = {}
    pcall(function()
        instance:GetClass():ForEachProperty(function(property)
            if property:GetFName():ToString() ~= "CachedItemDetails" then return end
            property:GetInner():GetStruct():ForEachProperty(function(field)
                local name = field:GetFName():ToString()
                if name:find("^VendorDetails_") then
                    keys.vendor = name
                    field:GetStruct():ForEachProperty(function(inner)
                        local innerName = inner:GetFName():ToString()
                        if innerName:find("^SellPrice_") then keys.sell = innerName end
                        if innerName:find("^BuyPrice_") then keys.buy = innerName end
                    end)
                elseif name:find("^Description_") then
                    keys.description = name
                end
            end)
        end)
    end)
    return keys
end

local function tradeGood(row, keys)
    if keys.vendor and keys.sell and keys.buy then
        local sell = try(function() return row[keys.vendor][keys.sell] end) or 0
        local buy = try(function() return row[keys.vendor][keys.buy] end) or 0
        if sell > 0 and buy == 0 then return true end
    end
    local text = keys.description and (try(function() return row[keys.description]:ToString() end) or ""):lower() or ""
    for _, word in ipairs(SOLD_WORDS) do
        if text:find(word, 1, true) then return true end
    end
    return false
end

local function startCatalog()
    local instance = FindFirstOf("BP_SGKGameInstance_C")
    if not valid(instance) then return false end
    local pending = {}
    pcall(function()
        instance.CachedItemIDToDetailsIndex:ForEach(function(key, value)
            pending[#pending + 1] = { key:get():ToString(), value:get() + 1 }
        end)
    end)
    loading = {
        details = instance.CachedItemDetails, pending = pending, position = 1, names = {}, weights = {}, stacks = {}, icons = {}, trade = {},
        keys = detailKeys(instance),
    }
    return true
end

function Core.warmCatalog(budget)
    if catalog.names then return true end
    if not loading and not startCatalog() then return false end
    local work = loading
    local last = math.min(#work.pending, work.position + (budget or math.huge) - 1)
    for index = work.position, last do
        local id, position = work.pending[index][1], work.pending[index][2]
        local row = try(function() return work.details[position] end)
        if row then
            work.names[id] = try(function() return row[Key.name]:ToString() end) or id
            work.weights[id] = try(function() return row[Key.weight] end) or 0
            local stacking = try(function() return row[Key.allowStacking] end)
            work.stacks[id] = stacking == false and 1 or (try(function() return row[Key.maxStack] end) or 1)
            work.icons[id] = try(function() return row[Key.uiDetails][Key.quickIcon] end)
            if tradeGood(row, work.keys) then work.trade[id] = true end
        end
    end
    work.position = last + 1
    if work.position <= #work.pending then return false end
    catalog.names, catalog.weights, catalog.stacks, catalog.icons = work.names, work.weights, work.stacks, work.icons
    catalog.trade = work.trade
    loading = nil
    return true
end

function Core.loadCatalog()
    return Core.warmCatalog(math.huge)
end

function Core.icon(id)
    Core.loadCatalog()
    local icon = catalog.icons and catalog.icons[id]
    if valid(icon) then return icon end
end

function Core.displayName(id)
    Core.loadCatalog()
    return (catalog.names and catalog.names[id]) or id
end

function Core.unitWeight(id)
    Core.loadCatalog()
    return (catalog.weights and catalog.weights[id]) or 0
end

function Core.maxStack(id)
    Core.loadCatalog()
    return (catalog.stacks and catalog.stacks[id]) or 1
end

function Core.capture(inventory)
    if not valid(inventory) then return nil, "inventory gone" end
    local columns = try(function() return inventory.InventoryDetails[Key.columns] end)
    if type(columns) ~= "number" or columns <= 0 then return nil, "unknown grid width" end
    local grid = { columns = columns, size = 0, blocked = {}, region = {} }
    local roots, cells, occupied = {}, {}, {}
    local ok, problem = pcall(function()
        inventory.Inventory:ForEach(function(_, wrapped)
            local slot = wrapped:get()
            local index = slot[Key.cell]
            grid.size = math.max(grid.size, index + 1)
            grid.region[index] = slot[Key.region] or 0
            if slot[Key.blocked] then grid.blocked[index] = true end
            if slot[Key.occupied] then
                local root = slot[Key.root]
                occupied[index] = "k" .. root
                cells[root] = cells[root] or {}
                table.insert(cells[root], index)
                if root == index then
                    local data = slot[Key.item]
                    roots[#roots + 1] = {
                        root = root, id = data[Key.id]:ToString(), amount = tonumber(data[Key.amount]) or 1,
                        rotated = data[Key.rotated] == true, quick = tonumber(data[Key.quick]) or -1,
                    }
                end
            end
        end)
    end)
    if not ok then return nil, tostring(problem) end
    local items = {}
    for _, entry in ipairs(roots) do
        local list = cells[entry.root]
        local minX, maxX, minY, maxY = columns, -1, math.huge, -1
        for _, index in ipairs(list) do
            local x, y = index % columns, index // columns
            minX, maxX, minY, maxY = math.min(minX, x), math.max(maxX, x), math.min(minY, y), math.max(maxY, y)
        end
        local width, height = maxX - minX + 1, maxY - minY + 1
        if width * height ~= #list or entry.id == "None" or entry.id == "" then return nil, "unreadable item layout" end
        local baseW, baseH = width, height
        if entry.rotated then baseW, baseH = height, width end
        items[#items + 1] = {
            key = "k" .. entry.root, id = entry.id, amount = entry.amount, root = entry.root, rotated = entry.rotated,
            quick = entry.quick, w = baseW, h = baseH, cells = list,
        }
    end
    return grid, items, occupied
end

function Core.rootState(inventory, index)
    if not valid(inventory) then return nil end
    local found
    pcall(function()
        inventory.Inventory:ForEach(function(_, wrapped)
            if found then return end
            local slot = wrapped:get()
            if slot[Key.cell] == index then
                local data = slot[Key.item]
                found = {
                    occupied = slot[Key.occupied] == true, root = slot[Key.root],
                    id = data and try(function() return data[Key.id]:ToString() end),
                    rotated = data and data[Key.rotated] == true,
                    amount = data and tonumber(data[Key.amount]),
                }
            end
        end)
    end)
    return found
end

function Core.totalOf(inventory, id)
    local total = 0
    pcall(function()
        inventory.Inventory:ForEach(function(_, wrapped)
            local slot = wrapped:get()
            if slot[Key.occupied] and slot[Key.root] == slot[Key.cell] then
                local data = slot[Key.item]
                if data[Key.id]:ToString() == id then total = total + (tonumber(data[Key.amount]) or 0) end
            end
        end)
    end)
    return total
end

-- WHY: inventory update hooks fire inside the mod's own ServerMoveItem calls and nested UE4SS hook dispatch
-- crashes natively; markers redraw only with the menu closed, so moves and menu closes bump versions instead.
local versions = {}

function Core.touch(inventory)
    if not valid(inventory) then return end
    local address = inventory:GetAddress()
    versions[address] = (versions[address] or 0) + 1
end

function Core.contentVersion(inventory)
    return versions[inventory:GetAddress()] or 0
end

Core.playerInventory = Hub.player

local frame = { panels = nil, own = nil, shown = nil, owned = {}, names = {} }

function Core.newFrame()
    frame.panels, frame.own, frame.shown = nil, nil, nil
    if next(frame.owned) then frame.owned = {} end
    if next(frame.names) then frame.names = {} end
end

function Core.panels()
    frame.panels = frame.panels or FindAllOf("BP_InventoryPanel_C") or {}
    return frame.panels
end

local function panelInventory(panel) return panel.InventoryComponent end
local function ownerOf(inventory) return inventory:GetOwner() end

function Core.shownPanels()
    if frame.shown then return frame.shown end
    local list = {}
    for _, panel in ipairs(Core.panels()) do
        if Core.shown(panel) then
            local ok, inventory = pcall(panelInventory, panel)
            inventory = ok and inventory or nil
            local owner = nil
            if valid(inventory) then
                local found, actor = pcall(ownerOf, inventory)
                owner = found and actor or nil
            end
            list[#list + 1] = { panel = panel, inventory = inventory, owner = owner, ownerClass = Core.className(owner) }
        end
    end
    frame.shown = list
    return list
end

function Core.ownInventories()
    if frame.own then return frame.own end
    local list, seen = {}, {}
    for _, shown in ipairs(Core.shownPanels()) do
        local inventory = shown.inventory
        if valid(inventory) and not seen[inventory:GetAddress()] then
            if shown.ownerClass == "BP_SGKController_C" or shown.ownerClass == "BP_GlobalInventoryManager_C" then
                seen[inventory:GetAddress()] = true
                list[#list + 1] = { inventory = inventory, panel = shown.panel }
            end
        end
    end
    for _, entry in ipairs(list) do
        local parent = try(function() return entry.panel:GetParent() end)
        entry.order = valid(parent) and try(function() return parent:GetChildIndex(entry.panel) end) or 0
    end
    table.sort(list, function(a, b) return a.order < b.order end)
    frame.own = list
    return list
end

local function location(actor)
    return try(function() return actor:K2_GetActorLocation() end)
end

function Core.playerLocation()
    local player = Core.playerInventory()
    local pawn = player and try(function() return player.SGKCharacter end)
    return valid(pawn) and location(pawn) or nil
end

function Core.metersBetween(actor, here)
    local spot = valid(actor) and location(actor)
    if not spot or not here then return math.huge end
    return math.sqrt((spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2) / 100
end

function Core.containerKey(actor)
    local spot = location(actor)
    if not spot then return nil end
    return string.format("%s@%d,%d,%d", Core.className(actor), math.floor(spot.X / 10 + 0.5), math.floor(spot.Y / 10 + 0.5), math.floor(spot.Z / 10 + 0.5))
end

function Core.containerName(inventory)
    local address = valid(inventory) and inventory:GetAddress()
    local cached = address and frame.names[address]
    if cached then return cached end
    local name = try(function() return inventory.InventoryDetails[Key.containerName]:ToString() end)
    if not name or name == "" then name = T("Container") end
    if address then frame.names[address] = name end
    return name
end

local STORAGE_CLASS = "/Game/SurvivalGameKitV2/Blueprints/BuildParts/BP_MasterStorageBuildPart.BP_MasterStorageBuildPart_C"
local storageCache = nil

local function isStorage(owner)
    if not valid(storageCache) then storageCache = StaticFindObject(STORAGE_CLASS) end
    return valid(storageCache) and valid(owner) and not EXCLUDED_OWNERS[Core.className(owner)]
        and try(function() return owner:IsA(storageCache) end) == true
end

local function hasOwners(owner)
    local count = try(function() return owner.Owners:GetArrayNum() end) or try(function() return #owner.Owners end) or 0
    return count > 0
end

local function generated(owner)
    return (try(function() return owner:GetFullName() end) or ""):find("/WorldGeneration/", 1, true) ~= nil
end

function Core.playerPlaced(owner)
    return isStorage(owner) and not generated(owner) and hasOwners(owner)
end

function Core.worldLoot(owner)
    return isStorage(owner) and (generated(owner) or not hasOwners(owner))
end

local INVENTORIES_SECONDS, UNOWNED_SECONDS, SPOT_SECONDS = 5, 30, 10
local inventories = { list = nil, at = -100 }
local known = { world = nil, entries = {} }

local function sameWorld()
    local world = Core.loadedWorld()
    if known.world ~= world then known.world, known.entries, inventories.list = world, {}, nil end
end

function Core.allInventories()
    sameWorld()
    if not inventories.list or os.clock() - inventories.at > INVENTORIES_SECONDS then
        inventories.list, inventories.at = FindAllOf("BP_MasterInventory_C") or {}, os.clock()
    end
    return inventories.list
end

function Core.known(inventory)
    sameWorld()
    local address = inventory:GetAddress()
    local entry = known.entries[address]
    if entry and entry.owner and valid(entry.owner) then
        if os.clock() - entry.at > SPOT_SECONDS then entry.spot, entry.at = location(entry.owner) or entry.spot, os.clock() end
        return entry
    end
    if entry and not entry.owner and os.clock() - entry.at < UNOWNED_SECONDS then return entry end
    entry = { at = os.clock() }
    if Core.className(inventory) == "BP_MasterInventory_C" then
        local owner = try(function() return inventory:GetOwner() end)
        local spot = valid(owner) and location(owner)
        if spot then entry.owner, entry.spot = owner, spot end
    end
    known.entries[address] = entry
    return entry
end

function Core.classified(entry, inventory)
    if entry.placed == nil and entry.owner then
        entry.placed, entry.loot = Core.playerPlaced(entry.owner), Core.worldLoot(entry.owner)
        entry.key, entry.name = Core.containerKey(entry.owner), Core.containerName(inventory)
    end
    return entry
end

function Core.scanner(radiusMeters)
    local player = Core.playerInventory()
    local pawn = player and try(function() return player.SGKCharacter end)
    local here = valid(pawn) and location(pawn)
    local scan = {
        here = here, radius = radiusMeters, position = 1, list = {},
        candidates = here and Core.allInventories() or {},
    }
    function scan.step(budget)
        local last = math.min(#scan.candidates, scan.position + budget - 1)
        for index = scan.position, last do
            local inventory = scan.candidates[index]
            local entry = valid(inventory) and Core.known(inventory)
            local spot = entry and entry.spot
            if spot then
                local distance = math.sqrt((spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2) / 100
                if distance <= scan.radius and Core.classified(entry, inventory).placed then
                    scan.list[#scan.list + 1] = {
                        inventory = inventory, owner = entry.owner, key = entry.key, name = entry.name, distance = distance,
                    }
                end
            end
        end
        scan.position = last + 1
        if scan.position > #scan.candidates then
            table.sort(scan.list, function(a, b) return a.distance < b.distance end)
            return true
        end
        return false
    end
    return scan
end

local cache = { list = nil, radius = nil, at = -100 }

function Core.remember(list, radiusMeters)
    cache.list, cache.radius, cache.at = list, radiusMeters, os.clock()
end

function Core.cachedContainers(radiusMeters)
    if cache.list and cache.radius == radiusMeters and os.clock() - cache.at < 10 then
        local alive = {}
        for _, entry in ipairs(cache.list) do
            if valid(entry.inventory) then alive[#alive + 1] = entry end
        end
        return alive
    end
end

function Core.baseContainers(radiusMeters)
    local cached = Core.cachedContainers(radiusMeters)
    if cached then return cached end
    local scan = Core.scanner(radiusMeters)
    scan.step(math.huge)
    Core.remember(scan.list, radiusMeters)
    return scan.list
end

local guestOf = { address = nil, guest = false }
Core.forceGuest = false

function Core.guest()
    if Core.forceGuest then return true end
    local player = Core.playerInventory()
    if not valid(player) then return false end
    local address = player:GetAddress()
    if guestOf.address ~= address then
        local kismet = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        local server = valid(kismet) and try(function() return kismet:IsServer(player) end)
        guestOf.address, guestOf.guest = address, server == false
    end
    return guestOf.guest
end

function Core.slot(inventory, index)
    return { [Key.slotInventory] = inventory, [Key.slotIndex] = index }
end

function Core.dataPath(name)
    return Hub.dataPath(name)
end

local rawSlot, cleanSlot = nil, "default"
local function saveSlot()
    local slot = Hub.slot()
    if slot ~= rawSlot then rawSlot, cleanSlot = slot, slot and (slot:gsub("[^%w_%-]", "_")) or "default" end
    return cleanSlot
end

Core.saveSlot = saveSlot

local RENDER_TOLERANCE = 0.3

local function rendered(owner) return owner:WasRecentlyRendered(RENDER_TOLERANCE) end

function Core.canSee(owner)
    local ok, result = pcall(rendered, owner)
    return not ok or result ~= false
end

local world = { address = nil, slot = nil, name = "none" }

function Core.loadedWorld()
    local slot, player = Hub.slot(), Hub.player()
    if not slot or not player then return "none" end
    local address = player:GetAddress()
    if address ~= world.address or slot ~= world.slot then world.address, world.slot, world.name = address, slot, address .. ":" .. slot end
    return world.name
end

local function keyedStore(prefix)
    local store = { slot = nil, values = {} }
    local function name() return prefix .. "-" .. store.slot .. ".txt" end
    function store.load()
        local slot = saveSlot()
        if store.slot == slot then return end
        store.slot, store.values = slot, {}
        for line in (Hub.readData(name()) or ""):gmatch("[^\r\n]+") do
            local key, value = line:match("^(.-)=(.-)%s*$")
            if key and value ~= "" then store.values[key] = value end
        end
    end
    function store.get(key)
        if not key then return nil end
        store.load()
        return store.values[key]
    end
    function store.set(key, value)
        if not key then return end
        store.load()
        store.values[key] = value
        local lines = {}
        for name, entry in pairs(store.values) do lines[#lines + 1] = name .. "=" .. entry end
        table.sort(lines)
        if not Hub.writeData(name(), table.concat(lines, "\n") .. "\n") then print("[MiseryStorage] could not write " .. name() .. "\n") end
    end
    return store
end

local roles, names = keyedStore("roles"), keyedStore("names")
local NAME_LIMIT = 40

function Core.classify(items)
    local cells, total = {}, 0
    for _, item in ipairs(items or {}) do
        local size = (item.w or 1) * (item.h or 1)
        local category = Core.categoryOf(item.id)
        cells[category] = (cells[category] or 0) + size
        total = total + size
    end
    local best, bestCells = nil, 0
    for category, count in pairs(cells) do
        if count > bestCells then best, bestCells = category, count end
    end
    if best and bestCells * 2 >= total then return best end
end

function Core.markedName(name, key, items)
    local custom = names.get(key)
    if custom then return custom end
    local role = Core.roleOf(key)
    for index, category in ipairs(Core.CATEGORIES) do
        if index > 1 and category.key == role then return name .. ": " .. category.label end
    end
    local guess = Core.classify(items)
    if guess then return name .. " (" .. Core.CATEGORIES[guess].label .. ")" end
    return name
end

function Core.roleOf(key)
    return roles.get(key) or "none"
end

function Core.places()
    roles.load()
    names.load()
    local found = {}
    local function add(key)
        if found[key] then return end
        local x, y, z = key:match("@(%-?%d+),(%-?%d+),(%-?%d+)$")
        if not x then return end
        found[key] = { X = tonumber(x) * 10, Y = tonumber(y) * 10, Z = tonumber(z) * 10, role = roles.values[key], name = names.values[key] }
    end
    for key in pairs(roles.values) do add(key) end
    for key in pairs(names.values) do add(key) end
    local list = {}
    for _, place in pairs(found) do list[#list + 1] = place end
    return list
end

local labelVersions = {}

function Core.labelVersion(key)
    return key and labelVersions[key] or 0
end

local function relabel(key)
    if key then labelVersions[key] = (labelVersions[key] or 0) + 1 end
end

function Core.setRole(key, role)
    roles.set(key, role ~= "none" and role or nil)
    relabel(key)
end

function Core.customName(key)
    return names.get(key)
end

function Core.setCustomName(key, name)
    local clean = tostring(name or ""):gsub("[%c=]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local length = utf8.len(clean)
    if length and length > NAME_LIMIT then clean = clean:sub(1, utf8.offset(clean, NAME_LIMIT + 1) - 1) end
    names.set(key, clean ~= "" and clean or nil)
    relabel(key)
end

local locks = { slot = nil, values = {}, version = 0 }
local OWN_OWNERS = { BP_SGKController_C = true, BP_GlobalInventoryManager_C = true }

local function locksName() return "locks-" .. locks.slot .. ".txt" end

local function loadLocks()
    local slot = saveSlot()
    if locks.slot == slot then return end
    locks.slot, locks.values, locks.version = slot, {}, locks.version + 1
    for line in (Hub.readData(locksName()) or ""):gmatch("[^\r\n]+") do
        local bag, index = line:match("^(.-)|(%d+)%s*$")
        if bag then
            locks.values[bag] = locks.values[bag] or {}
            locks.values[bag][tonumber(index)] = true
        end
    end
end

local function saveLocks()
    local lines = {}
    for bag, cells in pairs(locks.values) do
        for index in pairs(cells) do lines[#lines + 1] = bag .. "|" .. index end
    end
    table.sort(lines)
    if not Hub.writeData(locksName(), table.concat(lines, "\n") .. "\n") then print("[MiseryStorage] could not write " .. locksName() .. "\n") end
end

function Core.isOwn(inventory)
    if not valid(inventory) then return false end
    local address = inventory:GetAddress()
    local own = frame.owned[address]
    if own == nil then
        local ok, owner = pcall(ownerOf, inventory)
        own = OWN_OWNERS[Core.className(ok and owner or nil)] == true
        frame.owned[address] = own
    end
    return own
end

function Core.lockVersion()
    loadLocks()
    return locks.version
end

function Core.lockedCells(inventory)
    if not Core.isOwn(inventory) then return {} end
    loadLocks()
    return locks.values[Core.containerName(inventory)] or {}
end

function Core.itemLocked(locked, item)
    for _, index in ipairs(item.cells or { item.root }) do
        if locked[index] then return true end
    end
    return false
end

function Core.setLocked(inventory, cells, locked)
    if not Core.isOwn(inventory) then return end
    loadLocks()
    local bag = Core.containerName(inventory)
    locks.values[bag] = locks.values[bag] or {}
    for _, index in ipairs(cells) do locks.values[bag][index] = locked or nil end
    if next(locks.values[bag]) == nil then locks.values[bag] = nil end
    locks.version = locks.version + 1
    saveLocks()
end

function Core.blockLocked(grid, inventory)
    for index in pairs(Core.lockedCells(inventory)) do grid.blocked[index] = true end
    return grid
end

return Core
