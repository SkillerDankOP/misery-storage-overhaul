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

function Core.valid(object)
    if object == nil then return false end
    local ok, result = pcall(function() return object:IsValid() end)
    return ok and result == true
end
local valid = Core.valid

function Core.try(fn)
    local ok, result = pcall(fn)
    if ok then return result end
end
local try = Core.try

function Core.isInstance(object)
    if not valid(object) then return false end
    local name = try(function() return object:GetFullName() end) or ""
    return not name:find("Default__", 1, true)
end
local isInstance = Core.isInstance

function Core.className(object)
    if not valid(object) then return "" end
    local class = try(function() return object:GetClass() end)
    return valid(class) and (try(function() return class:GetFName():ToString() end) or "") or ""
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

Core.playerInventory = Hub.player

function Core.ownInventories()
    local list, seen = {}, {}
    for _, panel in ipairs(FindAllOf("BP_InventoryPanel_C") or {}) do
        if isInstance(panel) and try(function() return panel:IsVisible() end) == true then
            local inventory = try(function() return panel.InventoryComponent end)
            if valid(inventory) and not seen[inventory:GetAddress()] then
                local ownerClass = Core.className(try(function() return inventory:GetOwner() end))
                if ownerClass == "BP_SGKController_C" or ownerClass == "BP_GlobalInventoryManager_C" then
                    seen[inventory:GetAddress()] = true
                    list[#list + 1] = { inventory = inventory, panel = panel }
                end
            end
        end
    end
    table.sort(list, function(a, b)
        local ay = try(function() return a.panel:GetParent():GetChildIndex(a.panel) end) or 0
        local by = try(function() return b.panel:GetParent():GetChildIndex(b.panel) end) or 0
        return ay < by
    end)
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
    local name = try(function() return inventory.InventoryDetails[Key.containerName]:ToString() end)
    if name and name ~= "" then return name end
    return T("Container")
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

function Core.scanner(radiusMeters)
    local player = Core.playerInventory()
    local pawn = player and try(function() return player.SGKCharacter end)
    local here = valid(pawn) and location(pawn)
    local scan = {
        here = here, radius = radiusMeters, position = 1, list = {},
        candidates = here and (FindAllOf("BP_MasterInventory_C") or {}) or {},
    }
    function scan.step(budget)
        local last = math.min(#scan.candidates, scan.position + budget - 1)
        for index = scan.position, last do
            local inventory = scan.candidates[index]
            if valid(inventory) and Core.className(inventory) == "BP_MasterInventory_C" then
                local owner = try(function() return inventory:GetOwner() end)
                local spot = valid(owner) and location(owner)
                if spot then
                    local distance = math.sqrt((spot.X - here.X) ^ 2 + (spot.Y - here.Y) ^ 2 + (spot.Z - here.Z) ^ 2) / 100
                    if distance <= scan.radius and Core.playerPlaced(owner) then
                        scan.list[#scan.list + 1] = {
                            inventory = inventory, owner = owner, key = Core.containerKey(owner),
                            name = Core.containerName(inventory), distance = distance,
                        }
                    end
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

function Core.slot(inventory, index)
    return { [Key.slotInventory] = inventory, [Key.slotIndex] = index }
end

function Core.dataPath(name)
    return Hub.dataPath(name)
end

local function saveSlot()
    local slot = Hub.slot()
    return slot and (slot:gsub("[^%w_%-]", "_")) or "default"
end

Core.saveSlot = saveSlot

local RENDER_TOLERANCE = 0.3

function Core.canSee(owner)
    return try(function() return owner:WasRecentlyRendered(RENDER_TOLERANCE) end) ~= false
end

function Core.loadedWorld()
    local slot, player = Hub.slot(), Hub.player()
    if not slot or not player then return "none" end
    return player:GetAddress() .. ":" .. slot
end

local function keyedStore(prefix)
    local store = { slot = nil, values = {}, checked = -100 }
    local function path() return Core.dataPath(prefix .. "-" .. store.slot .. ".txt") end
    function store.load()
        if store.slot and os.clock() - store.checked < 5 then return end
        store.checked = os.clock()
        local slot = saveSlot()
        if store.slot == slot then return end
        store.slot, store.values = slot, {}
        local file = io.open(path(), "r")
        if not file then return end
        for line in file:lines() do
            local key, value = line:match("^(.-)=(.-)%s*$")
            if key and value ~= "" then store.values[key] = value end
        end
        file:close()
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
        local file = io.open(path(), "w")
        if file then
            file:write(table.concat(lines, "\n"), "\n")
            file:close()
        end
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

function Core.setRole(key, role)
    roles.set(key, role ~= "none" and role or nil)
end

function Core.customName(key)
    return names.get(key)
end

function Core.setCustomName(key, name)
    local clean = tostring(name or ""):gsub("[%c=]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local length = utf8.len(clean)
    if length and length > NAME_LIMIT then clean = clean:sub(1, utf8.offset(clean, NAME_LIMIT + 1) - 1) end
    names.set(key, clean ~= "" and clean or nil)
end

local locks = { slot = nil, values = {}, checked = -100, version = 0 }
local OWN_OWNERS = { BP_SGKController_C = true, BP_GlobalInventoryManager_C = true }

local function locksPath() return Core.dataPath("locks-" .. locks.slot .. ".txt") end

local function loadLocks()
    if locks.slot and os.clock() - locks.checked < 5 then return end
    locks.checked = os.clock()
    local slot = saveSlot()
    if locks.slot == slot then return end
    locks.slot, locks.values, locks.version = slot, {}, locks.version + 1
    local file = io.open(locksPath(), "r")
    if not file then return end
    for line in file:lines() do
        local bag, index = line:match("^(.-)|(%d+)%s*$")
        if bag then
            locks.values[bag] = locks.values[bag] or {}
            locks.values[bag][tonumber(index)] = true
        end
    end
    file:close()
end

local function saveLocks()
    local lines = {}
    for bag, cells in pairs(locks.values) do
        for index in pairs(cells) do lines[#lines + 1] = bag .. "|" .. index end
    end
    table.sort(lines)
    local file = io.open(locksPath(), "w")
    if file then
        file:write(table.concat(lines, "\n"), "\n")
        file:close()
    end
end

function Core.isOwn(inventory)
    return valid(inventory) and OWN_OWNERS[Core.className(try(function() return inventory:GetOwner() end))] == true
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
