local Core = require("storage_core")
local UI = require("storage_ui")
local Jobs = require("storage_jobs")
local Plan = require("sortplan")
local Overview = require("storage_overview")
local Modal = require("MiseryModal")
local Markers = require("storage_markers")
local Locks = require("storage_locks")
local Crafting = require("storage_crafting")
local Searched = require("storage_searched")
local Kits = require("storage_kits")
local T = require("lang")

local TAG = "[MiseryStorage] "
local function log(message) print(TAG .. message .. "\n") end
local valid, try, isInstance = Core.valid, Core.try, Core.isInstance
local CATEGORIES = Core.CATEGORIES

local settings = Hub.settings({
    title = "Storage",
    translate = T,
    {
        key = "sort_mode", label = "Sort by", type = "choice", default = "category",
        choices = {
            { value = "category", label = "Category" }, { value = "name", label = "Name" },
            { value = "size", label = "Size" }, { value = "weight", label = "Weight" },
        },
    },
    { key = "merge_stacks", label = "Merge stacks", type = "toggle", default = true },
    { key = "use_pockets", label = "Use own bags", type = "toggle", default = true },
    { key = "dim_opacity", label = "Filter dimming", type = "number", min = 0.05, max = 0.6, step = 0.05, default = 0.2, display = "percent" },
    { key = "base_radius", label = "Base radius (m)", type = "number", min = 10, max = 300, step = 10, default = 60 },
    {
        key = "deposit_range", label = "Deposit range (m)", type = "number", min = 0, max = 300, step = 5, default = 0,
        description = "0 reaches every container in the base radius",
    },
    { key = "deposit_matching", label = "Deposit to same items", type = "toggle", default = true },
    { key = "deposit_anywhere", label = "Deposit leftovers anywhere", type = "toggle", default = true },
    {
        key = "markers", label = "Container markers", type = "choice", default = "all",
        choices = { { value = "all", label = "Roles and guesses" }, { value = "roles", label = "Roles only" }, { value = "off", label = "Off" } },
    },
    { key = "marker_distance", label = "Marker distance (m)", type = "number", min = 2, max = 30, step = 1, default = 8 },
    { key = "searched", label = "Mark searched loot", type = "toggle", default = true },
    { key = "unsearched", label = "Mark loot not searched yet", type = "toggle", default = true },
    { key = "overview_at_base", label = "Open the storage list at base", type = "toggle", default = true },
})

local ROLES = { { key = "none", label = T("No role") } }
for index = 2, #CATEGORIES - 1 do ROLES[#ROLES + 1] = { key = CATEGORIES[index].key, label = CATEGORIES[index].label } end
local function roleIndex(key)
    for index, role in ipairs(ROLES) do if role.key == key then return index end end
    return 1
end

local COMPARE = {
    category = function(a, b) return a.category < b.category end,
    name = function(a, b) return a.name < b.name end,
    size = function(a, b) return a.w * a.h > b.w * b.h end,
    weight = function(a, b) return a.weight > b.weight end,
}

local function annotate(items)
    for _, item in ipairs(items) do
        item.category = Core.categoryOf(item.id)
        item.name = Core.displayName(item.id):lower()
        item.weight = Core.unitWeight(item.id) * item.amount
    end
end

local function ordered(items, mode)
    annotate(items)
    local primary = COMPARE[mode] or COMPARE.category
    local list = {}
    for _, item in ipairs(items) do list[#list + 1] = item end
    table.sort(list, function(a, b)
        if primary(a, b) then return true end
        if primary(b, a) then return false end
        if a.category ~= b.category then return a.category < b.category end
        if a.name ~= b.name then return a.name < b.name end
        if a.amount ~= b.amount then return a.amount > b.amount end
        return a.root < b.root
    end)
    return list
end

local function bySize(items)
    local list = {}
    for _, item in ipairs(items) do list[#list + 1] = item end
    table.sort(list, function(a, b)
        if a.category ~= b.category then return a.category < b.category end
        if a.w * a.h ~= b.w * b.h then return a.w * a.h > b.w * b.h end
        return a.root < b.root
    end)
    return list
end

local function copyOccupancy(occupied)
    local copy = {}
    for index, holder in pairs(occupied or {}) do copy[index] = holder end
    return copy
end

local function markCells(occupancy, cells, key)
    for _, index in ipairs(cells) do occupancy[index] = key end
end

local function mergePair(items, skip)
    local groups = {}
    for _, item in ipairs(items) do
        local limit = Core.maxStack(item.id)
        if limit > 1 and item.amount < limit and not skip[item.id] then
            groups[item.id] = groups[item.id] or {}
            table.insert(groups[item.id], item)
        end
    end
    for id, stacks in pairs(groups) do
        if #stacks > 1 then
            table.sort(stacks, function(a, b)
                if a.amount ~= b.amount then return a.amount > b.amount end
                return a.root < b.root
            end)
            return id, stacks[#stacks], stacks[1]
        end
    end
end

local returnedCount = 0

local function holds(inventory, root, id)
    local state = valid(inventory) and Core.rootState(inventory, root)
    return state ~= nil and state.occupied and state.root == root and state.id == id
end

-- WHY: a stopped sort may leave items parked in the player's bags while the container has no free cell for them;
-- undoing the finished moves newest first frees each item's old cell before the item goes back into it.
local function undoStepper(player, steps, failedIndex, guest, detail)
    local limit, position, current, readyAt = Jobs.confirmSeconds(guest), failedIndex - 1, nil, 0
    return function()
        if not valid(player) then return "failed", detail end
        local now = os.clock()
        if current then
            if not holds(current.from, current.fromRoot, current.id) and now - current.sentAt <= limit then return "running" end
            current, readyAt = nil, guest and now + Jobs.GUEST_SETTLE_SECONDS or 0
        end
        if now < readyAt then return "running" end
        while position >= 1 do
            local step = steps[position]
            position = position - 1
            if holds(step.to, step.toRoot, step.id) and valid(step.from) then
                player:ServerMoveItem(Core.slot(step.to, step.toRoot), Core.slot(step.from, step.fromRoot), step.fromRotated == true, false, 0)
                Core.touch(step.to)
                Core.touch(step.from)
                current = { from = step.from, fromRoot = step.fromRoot, id = step.id, sentAt = now }
                returnedCount = returnedCount + 1
                return "running"
            end
        end
        return "failed", detail
    end
end

local function unlocked(inventory, items)
    local locked = Core.lockedCells(inventory)
    if next(locked) == nil then return items end
    local list = {}
    for _, item in ipairs(items) do
        if not Core.itemLocked(locked, item) then list[#list + 1] = item end
    end
    return list
end

local function sortStepper(target, player)
    local phase = settings.merge_stacks and "merge" or "plan"
    local skip, mergeSteps, pending, sequence, readyAt, aborted = {}, 0, nil, nil, 0, nil
    local guest = Core.guest()
    local limit = Jobs.confirmSeconds(guest)
    return function()
        if not valid(target) then return "failed", "container vanished" end
        if phase == "merge" then
            local grid, captured = Core.capture(target)
            if not grid then return "failed", captured end
            local items = unlocked(target, captured)
            local now = os.clock()
            if pending then
                local total = 0
                for _, item in ipairs(items) do if item.id == pending.id then total = total + item.amount end end
                if total ~= pending.total then return "failed", "merge changed the total of " .. pending.id end
                local source = Core.rootState(target, pending.from)
                local moved = not (source and source.occupied and source.root == pending.from and source.id == pending.id and source.amount == pending.amount)
                if moved then pending = nil
                elseif now - pending.sentAt > limit then skip[pending.id] = true; pending = nil
                else return "running" end
                if guest then readyAt = now + Jobs.GUEST_SETTLE_SECONDS end
            end
            if now < readyAt then return "running" end
            mergeSteps = mergeSteps + 1
            local id, source, destination = mergePair(items, skip)
            if not id or mergeSteps > 200 then phase = "plan"; return "running" end
            local total = 0
            for _, item in ipairs(items) do if item.id == id then total = total + item.amount end end
            if not valid(player) then return "failed", "player vanished" end
            pending = { id = id, from = source.root, amount = source.amount, total = total, sentAt = now }
            player:ServerMoveItem(Core.slot(target, source.root), Core.slot(target, destination.root), source.rotated, false, 0)
            Core.touch(target)
            return "running"
        elseif phase == "plan" then
            local grid, captured = Core.capture(target)
            if not grid then return "failed", captured end
            local items = unlocked(target, captured)
            Core.blockLocked(grid, target)
            if #items < 2 then return "done", "SORTED" end
            local buffers, inventories = {}, { main = target }
            if settings.use_pockets then
                for _, own in ipairs(Core.ownInventories()) do
                    if own.inventory:GetAddress() ~= target:GetAddress() then
                        local bufferGrid, _, occupied = Core.capture(own.inventory)
                        if bufferGrid then
                            Core.blockLocked(bufferGrid, own.inventory)
                            buffers[#buffers + 1] = { grid = bufferGrid, occupied = occupied }
                            inventories["buffer" .. #buffers] = own.inventory
                        end
                    end
                end
            end
            local targets = Plan.layout(grid, ordered(items, settings.sort_mode)) or Plan.layout(grid, bySize(items))
            if not targets then return "done", "NO FIT" end
            local moves, problem = Plan.moves(grid, items, targets, buffers)
            if not moves then log("plan failed: " .. tostring(problem)); return "done", "NO ROOM" end
            if #moves == 0 then return "done", "SORTED" end
            local steps = {}
            for _, move in ipairs(moves) do
                steps[#steps + 1] = {
                    kind = "place", from = inventories[move.fromGrid], fromRoot = move.fromRoot,
                    to = inventories[move.toGrid], toRoot = move.toRoot, rotated = move.rotated, id = move.id,
                }
            end
            log(string.format("sorting %d items with %d moves (%s)", #items, #moves, settings.sort_mode))
            sequence = Jobs.sequence(player, steps, {
                doneMessage = "SORTED",
                onAbort = function(index) aborted = { steps = steps, index = index } end,
            })
            phase = "moves"
            return "running"
        end
        local status, detail = sequence()
        if status == "failed" and aborted then
            log("sort stopped (" .. tostring(detail) .. "); undoing its moves")
            sequence, phase = undoStepper(player, aborted.steps, aborted.index, guest, detail), "undo"
            aborted = nil
            return "running"
        end
        return status, detail
    end
end

local refused = {}
local function refusalKey(kind, id, inventory, key) return kind .. "|" .. id .. "|" .. (key or inventory:GetAddress()) end
local function rememberRefusal(step) refused[refusalKey(step.kind, step.id, step.to, step.toKey)] = true end
local function isRefused(kind, id, inventory, key) return refused[refusalKey(kind, id, inventory, key)] == true end

local function topUp(steps, item, from, targets, onTouch)
    local limit = Core.maxStack(item.id)
    if limit <= 1 then return false end
    for _, target in ipairs(targets) do
        for _, stack in ipairs(target.items) do
            if item.amount <= 0 then return true end
            local room = limit - stack.amount
            if stack ~= item and stack.id == item.id and room > 0 and not isRefused("stack", item.id, target.entry.inventory, target.entry.key) then
                steps[#steps + 1] = { kind = "stack", from = from, fromRoot = item.root, to = target.entry.inventory, toKey = target.entry.key, toRoot = stack.root, rotated = stack.rotated, id = item.id }
                local moved = math.min(room, item.amount)
                stack.amount, item.amount = stack.amount + moved, item.amount - moved
                if onTouch then onTouch(target) end
            end
        end
    end
    return item.amount <= 0
end

local CAPTURES_PER_FRAME, SCAN_PER_FRAME = 12, 100

local function scanThen(build)
    local scan, following, list, snaps, position = nil, nil, nil, {}, 1
    return function()
        if following then return following() end
        if not list then
            list = Core.cachedContainers(settings.base_radius)
            if not list then
                scan = scan or Core.scanner(settings.base_radius)
                if not scan.here then return "failed", "no player position" end
                if not scan.step(SCAN_PER_FRAME) then return "running" end
                Core.remember(scan.list, settings.base_radius)
                list = scan.list
            end
            return "running"
        end
        if position <= #list then
            local last = math.min(#list, position + CAPTURES_PER_FRAME - 1)
            for index = position, last do
                local entry = list[index]
                if valid(entry.inventory) then
                    local grid, items, occupied = Core.capture(entry.inventory)
                    if grid then snaps[entry] = { grid = grid, items = items, occupied = occupied } end
                end
            end
            position = last + 1
            return "running"
        end
        local stepper, message = build(list, snaps)
        if not stepper then return "done", message end
        following = stepper
        return "running"
    end
end

local function snapshot(snaps, entry)
    local snap = snaps and snaps[entry]
    if snap then return snap.grid, snap.items, snap.occupied end
    return Core.capture(entry.inventory)
end

local function depositPlan(base, snaps, keep, pick)
    local containers = {}
    local here = Core.playerLocation()
    for _, entry in ipairs(base) do
        local grid, items, occupied = snapshot(snaps, entry)
        if grid and (settings.deposit_range <= 0 or Core.metersBetween(entry.owner, here) <= settings.deposit_range) then
            containers[#containers + 1] = {
                entry = entry, grid = grid, items = items, occupancy = copyOccupancy(occupied),
                role = Core.roleOf(entry.key), holds = {},
            }
            for _, item in ipairs(items) do containers[#containers].holds[item.id] = true end
        end
    end
    local carried = {}
    for _, own in ipairs(Core.ownInventories()) do
        local grid, items = Core.capture(own.inventory)
        local locked = Core.lockedCells(own.inventory)
        if grid then
            for _, item in ipairs(items) do
                if item.quick < 0 and not Core.itemLocked(locked, item) and not (keep and keep[item.id])
                    and (not pick or pick(item, own.inventory)) then
                    item.inventory = own.inventory
                    carried[#carried + 1] = item
                end
            end
        end
    end
    annotate(carried)
    table.sort(carried, function(a, b)
        if a.category ~= b.category then return a.category < b.category end
        return a.name < b.name
    end)
    local steps, counter = {}, 0
    for _, item in ipairs(carried) do
        local first = #steps + 1
        local done = topUp(steps, item, item.inventory, containers)
        if not done then
            local roleKey = CATEGORIES[item.category].key
            local candidates = {}
            for _, container in ipairs(containers) do
                if container.role == roleKey then candidates[#candidates + 1] = container end
            end
            if settings.deposit_matching then
                for _, container in ipairs(containers) do
                    if container.role ~= roleKey and container.holds[item.id] then candidates[#candidates + 1] = container end
                end
            end
            if settings.deposit_anywhere then
                for _, container in ipairs(containers) do
                    if container.role == "none" and not container.holds[item.id] then candidates[#candidates + 1] = container end
                end
            end
            for _, container in ipairs(candidates) do
                local root, rotated, cells
                if not isRefused("place", item.id, container.entry.inventory, container.entry.key) then
                    root, rotated, cells = Plan.findFree(container.grid, container.occupancy, item)
                end
                if root then
                    counter = counter + 1
                    markCells(container.occupancy, cells, "deposit" .. counter)
                    container.items[#container.items + 1] = { id = item.id, amount = item.amount, root = root, rotated = rotated }
                    container.holds[item.id] = true
                    steps[#steps + 1] = {
                        kind = "place", from = item.inventory, fromRoot = item.root, to = container.entry.inventory,
                        toKey = container.entry.key, toRoot = root, rotated = rotated, id = item.id,
                    }
                    done = true
                    break
                end
            end
        end
        item.partial = not done
        for index = first, #steps do steps[index].unit = item end
    end
    return steps, #carried
end

local function splitSteps(record, place, stack, want, bags, counter)
    local container = place.source.inventory
    local grid, _, occupied = Core.capture(container)
    local occupancy = copyOccupancy(occupied)
    local function claim(target, targetGrid, targetOccupancy)
        if isRefused("place", stack.id, target) then return nil end
        local root, rotated, cells = Plan.findFree(targetGrid, targetOccupancy, stack)
        if not root then return nil end
        counter = counter + 1
        markCells(targetOccupancy, cells, "split" .. counter)
        return { inventory = target, root = root, rotated = rotated }
    end
    local function bagCell()
        for _, bag in ipairs(bags) do
            local cell = claim(bag.inventory, bag.grid, bag.occupancy)
            if cell then return cell end
        end
    end
    local function scratchCell()
        return (grid and claim(container, grid, occupancy)) or bagCell()
    end
    local source = { cell = { inventory = container, root = stack.root, rotated = stack.rotated }, amount = stack.amount }
    local ops, taken = Plan.takeAmount(source, want, bagCell, scratchCell)
    local steps = {}
    for _, op in ipairs(ops) do
        steps[#steps + 1] = {
            kind = op.kind, from = op.from.cell.inventory, fromRoot = op.from.cell.root, to = op.to.cell.inventory,
            toRoot = op.to.cell.root, rotated = op.to.cell.rotated, id = record.id, amount = op.amount,
        }
    end
    return steps, taken, counter
end

local function takePlan(record, place, amount)
    local own = Core.ownInventories()
    local bags = {}
    for _, entry in ipairs(own) do
        local grid, items, occupied = Core.capture(entry.inventory)
        if grid then
            bags[#bags + 1] = {
                inventory = entry.inventory, grid = Core.blockLocked(grid, entry.inventory),
                items = unlocked(entry.inventory, items), occupancy = copyOccupancy(occupied),
            }
        end
    end
    local steps, counter = {}, 0
    local limit = Core.maxStack(record.id)
    local remaining = math.min(amount or place.amount, place.amount)
    local stacks = {}
    for _, stack in ipairs(place.stacks) do stacks[#stacks + 1] = stack end
    table.sort(stacks, function(a, b) return a.amount > b.amount end)
    local used = {}
    for _, stack in ipairs(stacks) do
        if remaining <= 0 then break end
        if stack.amount > remaining then goto continue end
        used[stack] = true
        remaining = remaining - stack.amount
        local done = false
        if limit > 1 then
            for _, bag in ipairs(bags) do
                for _, held in ipairs(bag.items) do
                    if not done and held.id == stack.id and held.amount + stack.amount <= limit
                        and not isRefused("stack", stack.id, bag.inventory) then
                        steps[#steps + 1] = {
                            kind = "stack", from = place.source.inventory, fromRoot = stack.root, to = bag.inventory,
                            toRoot = held.root, rotated = held.rotated, id = stack.id,
                        }
                        held.amount = held.amount + stack.amount
                        done = true
                    end
                end
                if done then break end
            end
        end
        if not done then
            for _, bag in ipairs(bags) do
                local root, rotated, cells
                if not isRefused("place", stack.id, bag.inventory) then
                    root, rotated, cells = Plan.findFree(bag.grid, bag.occupancy, stack)
                end
                if root then
                    counter = counter + 1
                    markCells(bag.occupancy, cells, "take" .. counter)
                    bag.items[#bag.items + 1] = { id = stack.id, amount = stack.amount, root = root, rotated = rotated }
                    steps[#steps + 1] = {
                        kind = "place", from = place.source.inventory, fromRoot = stack.root, to = bag.inventory,
                        toRoot = root, rotated = rotated, id = stack.id,
                    }
                    done = true
                    break
                end
            end
        end
        if not done then remaining = remaining + stack.amount end
        ::continue::
    end
    if remaining > 0 and limit > 1 then
        local partial
        for _, stack in ipairs(stacks) do
            if not used[stack] and stack.amount > remaining and (not partial or stack.amount < partial.amount) then partial = stack end
        end
        if partial then
            local more, taken
            more, taken, counter = splitSteps(record, place, partial, remaining, bags, counter)
            for _, step in ipairs(more) do steps[#steps + 1] = step end
            remaining = remaining - taken
        end
    end
    return steps, remaining
end

local function removeItem(occupancy, item)
    for index, holder in pairs(occupancy) do
        if holder == item.key then occupancy[index] = nil end
    end
end

local function guessedRole(items)
    local index = Core.classify(items)
    if index and index > 1 and index < #CATEGORIES then return CATEGORIES[index].key end
    return "none"
end

local function consolidationHomes(byRole)
    local homes = {}
    for role, list in pairs(byRole) do
        if #list > 1 then
            local best = {}
            for _, container in ipairs(list) do
                local totals = {}
                for _, item in ipairs(container.items) do
                    if CATEGORIES[item.category].key == role then totals[item.id] = (totals[item.id] or 0) + item.amount end
                end
                for id, total in pairs(totals) do
                    if not best[id] or total > best[id].total then best[id] = { container = container, total = total } end
                end
            end
            homes[role] = {}
            for id, found in pairs(best) do homes[role][id] = found.container end
        end
    end
    return homes
end

local function needsSort(container)
    local items = unlocked(container.entry.inventory, container.items)
    if #items < 2 then return false end
    if settings.merge_stacks and mergePair(items, {}) then return true end
    local grid = { columns = container.grid.columns, size = container.grid.size, region = container.grid.region, blocked = {} }
    for index in pairs(container.grid.blocked) do grid.blocked[index] = true end
    Core.blockLocked(grid, container.entry.inventory)
    local targets = Plan.layout(grid, ordered(items, settings.sort_mode)) or Plan.layout(grid, bySize(items))
    if not targets then return false end
    for _, item in ipairs(items) do
        local target = targets[item.key]
        if target.root ~= item.root or target.rotated ~= item.rotated then return true end
    end
    return false
end

local function tidyPlan(base, snaps, byContents)
    local containers, byRole = {}, {}
    for _, entry in ipairs(base) do
        local grid, items, occupied = snapshot(snaps, entry)
        if grid then
            local role = byContents and guessedRole(items) or Core.roleOf(entry.key)
            local container = { entry = entry, grid = grid, items = items, occupancy = copyOccupancy(occupied), role = role }
            annotate(items)
            containers[#containers + 1] = container
            if container.role ~= "none" then
                byRole[container.role] = byRole[container.role] or {}
                table.insert(byRole[container.role], container)
            end
        end
    end
    if next(byRole) == nil then return nil, "NO ROLES" end
    local function nearer(a, b) return a.entry.distance < b.entry.distance end
    table.sort(containers, function(a, b)
        local aRole, bRole = a.role ~= "none", b.role ~= "none"
        if aRole ~= bRole then return aRole end
        return nearer(a, b)
    end)
    local general = {}
    for _, container in ipairs(containers) do
        if container.role == "none" then general[#general + 1] = container end
    end
    for _, list in pairs(byRole) do table.sort(list, nearer) end
    local homes = consolidationHomes(byRole)
    local steps, touched, counter = {}, {}, 0
    local function touch(container) touched[container] = true end
    local function moveItem(source, item, targets)
        if topUp(steps, item, source.entry.inventory, targets, touch) then return true end
        for _, target in ipairs(targets) do
            local root, rotated, cells
            if not isRefused("place", item.id, target.entry.inventory, target.entry.key) then
                root, rotated, cells = Plan.findFree(target.grid, target.occupancy, item)
            end
            if root then
                counter = counter + 1
                markCells(target.occupancy, cells, "tidy" .. counter)
                target.items[#target.items + 1] = { id = item.id, amount = item.amount, root = root, rotated = rotated, category = item.category, planned = true }
                steps[#steps + 1] = { kind = "place", from = source.entry.inventory, fromRoot = item.root, to = target.entry.inventory, toKey = target.entry.key, toRoot = root, rotated = rotated, id = item.id }
                touch(target)
                return true
            end
        end
        return false
    end
    for _, source in ipairs(containers) do
        for _, item in ipairs(source.items) do
            if not item.planned and item.amount > 0 then
                local roleKey = CATEGORIES[item.category].key
                local home = homes[roleKey] and homes[roleKey][item.id]
                local targets
                if source.role == roleKey then
                    if home and home ~= source then targets = { home } end
                elseif byRole[roleKey] then
                    targets = {}
                    if home then targets[1] = home end
                    for _, target in ipairs(byRole[roleKey]) do
                        if target ~= home then targets[#targets + 1] = target end
                    end
                elseif source.role ~= "none" then
                    targets = general
                end
                if targets and #targets > 0 then
                    local before = #steps
                    if moveItem(source, item, targets) then removeItem(source.occupancy, item) end
                    if #steps > before then touch(source) end
                end
            end
        end
    end
    local sortTargets = {}
    for _, container in ipairs(containers) do
        if container.role ~= "none" and (touched[container] or needsSort(container)) then
            sortTargets[#sortTargets + 1] = container.entry.inventory
        end
    end
    if #steps == 0 then
        local roled, items = 0, 0
        for _, container in ipairs(containers) do
            if container.role ~= "none" then roled = roled + 1 end
            items = items + #container.items
        end
        log(string.format("tidy: nothing to move (%d of %d containers captured, %d with roles, %d items)", #containers, #base, roled, items))
    end
    return steps, sortTargets
end

local function chain(factories, doneMessage)
    local index, current = 1, nil
    return function()
        if not current then
            local factory = factories[index]
            if not factory then return "done", type(doneMessage) == "function" and doneMessage() or doneMessage end
            current = factory()
        end
        local status, detail = current()
        if status == "running" then return "running" end
        if status == "failed" then return "failed", detail end
        current, index = nil, index + 1
        return "running"
    end
end

local ui = { windows = {}, panels = {}, failed = {}, building = {}, viewed = {}, column = nil, filter = 1, applied = false, frame = 0, flashes = {} }

local function noteViewed(inventory)
    if valid(inventory) then ui.viewed[inventory:GetAddress()] = inventory end
end

local function touchViewed()
    for address, inventory in pairs(ui.viewed) do
        Core.touch(inventory)
        ui.viewed[address] = nil
    end
end

local function flash(text, message, restore, frames)
    if not valid(text) then return end
    UI.setText(text, message)
    ui.flashes[text:GetAddress()] = { text = text, restore = restore, frames = frames or 120 }
end

local function reporter(text, restore)
    return function(message)
        if message == "WORKING" then
            UI.setText(text, "WORKING")
            ui.flashes[text:GetAddress()] = nil
        else
            flash(text, message, restore, 120)
            if Overview.isOpen() then Overview.refresh(settings.base_radius, ui.filter) end
        end
    end
end

local function setFilter(index)
    ui.filter = (index - 1) % #CATEGORIES + 1
    local label, tone = CATEGORIES[ui.filter].label, ui.filter == 1 and "tool" or "active"
    local texts = { ui.column and ui.column.filter.text, Overview.filterText() }
    for _, entry in pairs(ui.windows) do texts[#texts + 1] = entry.filter.text end
    for _, text in pairs(texts) do
        UI.setText(text, label)
        UI.tone(text, tone)
    end
    if Overview.isOpen() then Overview.render(ui.filter) end
    ui.applied = false
end

local function countInView()
    local counts, seen = {}, {}
    local function add(inventory)
        if not valid(inventory) or seen[inventory:GetAddress()] then return end
        seen[inventory:GetAddress()] = true
        for _, item in ipairs(select(2, Core.capture(inventory)) or {}) do
            local category = Core.categoryOf(item.id)
            counts[category] = (counts[category] or 0) + 1
        end
    end
    for _, own in ipairs(Core.ownInventories()) do add(own.inventory) end
    for _, entry in pairs(ui.windows) do add(entry.inventory) end
    return counts
end

local function pickFilter()
    if ui.filter ~= 1 then return setFilter(1) end
    local base = Overview.counts()
    local counts, choices = base or countInView(), {}
    for index, category in ipairs(CATEGORIES) do
        if index > 1 and counts[index] then choices[#choices + 1] = { label = string.format("%s (%d)", category.label, counts[index]), value = index } end
    end
    if #choices == 0 then return end
    Modal.open({
        title = T("Filter"),
        subtitle = base and T("Counts are kinds of items in base storage.") or T("Counts are items in your bags and the open container."),
        choices = choices, value = 1, instant = true,
        confirm = T("Close"), cancel = false,
        onConfirm = function(index) setFilter(index) end,
    })
end

local DIM_PER_TICK, DIM_GRID_TICKS = 16, 30
local dimming = { grids = {}, counts = {}, icons = {}, cursor = 1, listedAt = -100 }

local function iconCount(grid)
    return try(function() return grid.InvItemIcons:GetArrayNum() end) or 0
end

local function listIcons()
    dimming.grids, dimming.counts, dimming.icons, dimming.cursor = {}, {}, {}, 1
    for _, grid in ipairs(FindAllOf("BP_InventoryGrid_C") or {}) do
        if Core.shown(grid) then
            dimming.grids[#dimming.grids + 1] = grid
            dimming.counts[#dimming.counts + 1] = iconCount(grid)
            pcall(function()
                grid.InvItemIcons:ForEach(function(_, wrapped)
                    local icon = wrapped:get()
                    if valid(icon) then dimming.icons[#dimming.icons + 1] = icon end
                end)
            end)
        end
    end
    dimming.listedAt = ui.frame
end

local function dimIcon(icon, dim)
    if not valid(icon) then return end
    local opacity = 1.0
    if ui.filter ~= 1 then
        local id = try(function() return icon.LastItem[Core.Key.id]:ToString() end)
        if id and id ~= "None" and Core.categoryOf(id) ~= ui.filter then opacity = dim end
    end
    if try(function() return icon:GetRenderOpacity() end) ~= opacity then pcall(function() icon:SetRenderOpacity(opacity) end) end
end

local function gridsChanged()
    for index, grid in ipairs(dimming.grids) do
        if not valid(grid) or iconCount(grid) ~= dimming.counts[index] then return true end
    end
    return false
end

local function applyFilter()
    local dim = settings.dim_opacity
    local full = not ui.applied or gridsChanged()
    if full or ui.frame - dimming.listedAt >= DIM_GRID_TICKS then
        local before = #dimming.grids
        listIcons()
        full = full or #dimming.grids ~= before
    end
    local icons = dimming.icons
    if full then
        for _, icon in ipairs(icons) do dimIcon(icon, dim) end
    elseif #icons > 0 then
        for _ = 1, math.min(DIM_PER_TICK, #icons) do
            if dimming.cursor > #icons then dimming.cursor = 1 end
            dimIcon(icons[dimming.cursor], dim)
            dimming.cursor = dimming.cursor + 1
        end
    end
    ui.applied = true
end

local function startSort(target, text)
    local player = Core.playerInventory()
    if not valid(player) or not valid(target) then return end
    local report = reporter(text, "SORT")
    local function track(message)
        if message ~= "WORKING" then ui.sorts = message end
        report(message)
    end
    if not Jobs.start(sortStepper(target, player), track, "sort") then flash(text, "BUSY", "SORT", 60) end
end

local function startDeposit(text)
    local player = Core.playerInventory()
    if not valid(player) then return end
    if Jobs.busy() then flash(text, "BUSY", "DEPOSIT", 60) return end
    Jobs.start(scanThen(function(base, snaps)
        local steps, carried = depositPlan(base, snaps)
        if carried == 0 then return nil, "NOTHING" end
        if #steps == 0 then return nil, "NO ROOM" end
        local last, units, failed = {}, 0, 0
        for index, step in ipairs(steps) do
            if not last[step.unit] and not step.unit.partial then units = units + 1 end
            last[step.unit] = index
        end
        log(string.format("deposit %d of %d carried items in %d moves", units, carried, #steps))
        return Jobs.sequence(player, steps, {
            onRefused = function(step)
                rememberRefusal(step)
                if steps[last[step.unit]] == step and not step.unit.partial then failed = failed + 1 end
            end,
            doneMessage = function()
                local stored = units - failed
                if stored == carried then return T("STORED %d", stored) end
                return T("STORED %d/%d", stored, carried)
            end,
        })
    end), reporter(text, "DEPOSIT"), "deposit")
end

local function ownItem(inventory, root)
    if not valid(inventory) then return nil end
    local address = inventory:GetAddress()
    for _, own in ipairs(Core.ownInventories()) do
        if own.inventory:GetAddress() == address then
            local _, items = Core.capture(inventory)
            for _, item in ipairs(items or {}) do
                if item.root == root then return item end
            end
        end
    end
end

local function storable(id, inventory, root)
    local item = ownItem(inventory, root)
    return item ~= nil and item.id == id and item.quick < 0 and not Core.itemLocked(Core.lockedCells(inventory), item)
end

local function startStore(id, inventory, root)
    local player = Core.playerInventory()
    if not valid(player) or not valid(inventory) then return end
    local name = Core.displayName(id)
    if Jobs.busy() then Hub.notify(T("Storage is busy")) return end
    local address = inventory:GetAddress()
    Jobs.start(scanThen(function(base, snaps)
        local steps = depositPlan(base, snaps, nil, function(item, from)
            return item.root == root and item.id == id and from:GetAddress() == address
        end)
        if #steps == 0 then return nil, "NO ROOM" end
        log("store " .. id .. " from " .. Core.containerName(inventory) .. "@" .. root)
        return Jobs.sequence(player, steps, {
            onRefused = rememberRefusal,
            doneMessage = function(stored) return stored > 0 and "STORED" or "NO ROOM" end,
        })
    end), function(message)
        if message == "WORKING" then return end
        if message == "STORED" then
            Hub.notify(T("Stored %s", name))
        elseif message == "NO ROOM" then
            Hub.notify(T("No room for %s", name))
        else
            Hub.notify(T("Could not store %s", name))
        end
        if Overview.isOpen() then Overview.refresh(settings.base_radius, ui.filter) end
    end, "store")
end

local storeAction = Hub.actions and Hub.actions.item({ id = "store", label = T("STORE"), when = storable, run = startStore })

local function startTake(record, place, amount)
    local player = Core.playerInventory()
    if not valid(player) or Jobs.busy() or not valid(place.source.inventory) then return end
    local steps, missing = takePlan(record, place, amount)
    if #steps == 0 then log("take: no room in own bags"); return end
    if missing > 0 then log(string.format("take: %d of %s will not fit", missing, record.id)) end
    local dependent = false
    for _, step in ipairs(steps) do if step.kind == "split" then dependent = true end end
    local options = { doneMessage = "TAKEN" }
    if not dependent then options.onRefused = rememberRefusal end
    Jobs.start(Jobs.sequence(player, steps, options), function(message)
        if message ~= "WORKING" and Overview.isOpen() then Overview.refresh(settings.base_radius, ui.filter) end
    end, "take")
end

local function stacksOf(inventory, id)
    local _, items = Core.capture(inventory)
    local stacks, amount = {}, 0
    for _, item in ipairs(items or {}) do
        if item.id == id then
            stacks[#stacks + 1] = item
            amount = amount + item.amount
        end
    end
    return stacks, amount
end

local function holdsItem(snaps, entry, id)
    local _, items = snapshot(snaps, entry)
    for _, item in ipairs(items or {}) do
        if item.id == id then return true end
    end
    return false
end

local function takeFactory(player, entry, id, want)
    return function()
        local still = want - Crafting.carried(id)
        if still <= 0 or not valid(entry.inventory) then return function() return "done" end end
        local stacks, amount = stacksOf(entry.inventory, id)
        if amount == 0 then return function() return "done" end end
        local steps = takePlan({ id = id }, { source = entry, stacks = stacks, amount = amount }, still)
        local dependent = false
        for _, step in ipairs(steps) do if step.kind == "split" then dependent = true end end
        return Jobs.sequence(player, steps, { onRefused = not dependent and rememberRefusal or nil })
    end
end

local function startPull(request)
    local player = Core.playerInventory()
    if not valid(player) or Jobs.busy() then return end
    Jobs.start(scanThen(function(base, snaps)
        local crafts = math.huge
        for _, cost in ipairs(request.costs) do
            cost.carried = Crafting.carried(cost.id)
            crafts = math.min(crafts, cost.carried // cost.amount)
        end
        local factories, wanted = {}, 0
        for _, cost in ipairs(request.costs) do
            local target = (crafts + 1) * cost.amount
            if cost.carried < target then
                wanted = wanted + 1
                for _, entry in ipairs(base) do
                    if holdsItem(snaps, entry, cost.id) then factories[#factories + 1] = takeFactory(player, entry, cost.id, target) end
                end
            end
        end
        if wanted == 0 then return nil, "NOTHING" end
        if #factories == 0 then return nil, "NOT IN BASE" end
        log(string.format("pull for %s: %d materials from %d stacks", request.name, wanted, #factories))
        return chain(factories, "TAKEN")
    end), function(message)
        if message ~= "WORKING" then
            log("pull " .. request.name .. ": " .. message)
            Crafting.invalidate()
        end
    end, "pull")
end

local function startPack(kit, text)
    local player = Core.playerInventory()
    if not valid(player) then return end
    if Jobs.busy() then flash(text, "BUSY", "KITS", 60) return end
    Jobs.start(scanThen(function(base, snaps)
        local factories = {}
        local away = depositPlan(base, snaps, kit.items)
        if #away > 0 then factories[1] = function() return Jobs.sequence(player, away, { onRefused = rememberRefusal }) end end
        local carried, wanted, sources = Kits.carried(), 0, 0
        for id, want in pairs(kit.items) do
            if (carried[id] or 0) < want then
                wanted = wanted + 1
                for _, entry in ipairs(base) do
                    if holdsItem(snaps, entry, id) then
                        factories[#factories + 1] = takeFactory(player, entry, id, want)
                        sources = sources + 1
                    end
                end
            end
        end
        if #factories == 0 then return nil, wanted > 0 and "NOT IN BASE" or "PACKED" end
        log(string.format("pack %s: put away %d, take %d kinds from %d stacks", kit.name, #away, wanted, sources))
        return chain(factories, function()
            local _, kinds = Kits.diff(kit, Kits.carried())
            if kinds == 0 then return "PACKED" end
            return T("%d MISSING", kinds)
        end)
    end), reporter(text, "KITS"), "pack")
end

local NEW_KIT, DELETE_KIT = "\1new", "\1delete"

local function askKitName(text)
    Modal.open({
        title = T("Save kit"),
        text = T("Name this kit. It remembers everything in your bags now. Use a kit's name to replace it."),
        input = { value = "", hint = T("Expedition") },
        confirm = T("Save"), cancel = T("Cancel"),
        onConfirm = function(name)
            local ok, problem = Kits.save(name, Kits.carried())
            if ok then
                ui.lastKit = Kits.clean(name)
                flash(text, "SAVED", "KITS", 90)
            else
                flash(text, problem == "full" and "FULL" or "EMPTY", "KITS", 90)
            end
        end,
    })
end

local function askKitDelete(text)
    local choices = {}
    for _, kit in ipairs(Kits.list()) do choices[#choices + 1] = { label = kit.name, value = kit.name } end
    if #choices == 0 then return end
    Modal.open({
        title = T("Delete kit"),
        text = T("Pick the kit to delete."),
        choices = choices,
        confirm = T("Delete"), cancel = T("Cancel"),
        onConfirm = function(name)
            if Kits.remove(name) then flash(text, "DELETED", "KITS", 90) end
        end,
    })
end

local function askKits(text)
    local list = Kits.list()
    local carried = Kits.carried()
    local choices = {}
    for _, kit in ipairs(list) do choices[#choices + 1] = { label = kit.name, value = kit.name } end
    if not Kits.full() then choices[#choices + 1] = { label = T("Save what I carry as a kit"), value = NEW_KIT } end
    if #list > 0 then choices[#choices + 1] = { label = T("Delete a kit"), value = DELETE_KIT } end
    local selected = ui.lastKit and Kits.find(ui.lastKit) and ui.lastKit or nil
    Modal.open({
        title = T("Kits"),
        text = T("Pack makes your bags match a kit: items not in it go to base storage, missing items come out of it. Locked items stay put."),
        choices = choices, value = selected,
        format = function(value)
            if value == NEW_KIT then return T("Save the items in your bags under a name") end
            if value == DELETE_KIT then return T("Choose a kit to delete") end
            local kit = Kits.find(value)
            if not kit then return "" end
            local _, kinds, extra = Kits.diff(kit, carried)
            if kinds == 0 and extra == 0 then return T("You carry this kit") end
            return T("To take: %d. To put away: %d.", kinds, extra)
        end,
        confirm = T("OK"), cancel = T("Close"),
        onConfirm = function(value)
            if value == NEW_KIT then
                askKitName(text)
            elseif value == DELETE_KIT then
                askKitDelete(text)
            else
                local kit = Kits.find(value or "")
                if kit then
                    ui.lastKit = kit.name
                    startPack(kit, text)
                end
            end
        end,
    })
end

local function tidyJob(player, steps, sortTargets)
    local factories = {}
    if #steps > 0 then factories[1] = function() return Jobs.sequence(player, steps, { onRefused = rememberRefusal }) end end
    for _, inventory in ipairs(sortTargets) do
        factories[#factories + 1] = function() return sortStepper(inventory, player) end
    end
    return chain(factories, "TIDIED")
end

local function startTidy(text, skipConfirm, byContents)
    local player = Core.playerInventory()
    if not valid(player) then return end
    if Jobs.busy() then flash(text, "BUSY", "TIDY", 60) return end
    Jobs.start(scanThen(function(base, snaps)
        local steps, sortTargets = tidyPlan(base, snaps, byContents)
        if not steps and sortTargets == "NO ROLES" and not byContents and not skipConfirm then
            local asked = Modal.open({
                title = T("Tidy"),
                text = T("No container has a role yet. Give containers a role with the arrows in their toolbar, or tidy by what each container mostly holds now."),
                confirm = T("By contents"), cancel = T("Cancel"),
                onConfirm = function() startTidy(text, false, true) end,
            })
            if asked then return nil, "TIDY" end
        end
        if not steps then return nil, sortTargets end
        if #steps == 0 and #sortTargets == 0 then return nil, "TIDY ALREADY" end
        local moved, seen = 0, {}
        for _, step in ipairs(steps) do
            local key = step.from:GetAddress() .. ":" .. step.fromRoot
            if not seen[key] then seen[key], moved = true, moved + 1 end
        end
        log(string.format("tidy: %d items in %d moves, %d containers to sort", moved, #steps, #sortTargets))
        if skipConfirm then return tidyJob(player, steps, sortTargets) end
        local opened = Modal.open({
            title = T("Tidy"),
            text = T("Move %d items to where they belong, then sort %d containers?", moved, #sortTargets),
            confirm = T("Tidy"), cancel = T("Cancel"),
            onConfirm = function()
                if Jobs.busy() then flash(text, "BUSY", "TIDY", 60) return end
                Jobs.start(tidyJob(player, steps, sortTargets), reporter(text, "TIDY"), "tidy")
            end,
        })
        if not opened then return tidyJob(player, steps, sortTargets) end
        return nil, "TIDY"
    end), reporter(text, "TIDY"), "tidy")
end

local function openPlace(place)
    local player = Core.playerInventory()
    local inventory = place.source.container.inventory
    if valid(player) and valid(inventory) then player:ServerOpenContainerWindow(inventory, false) end
end

local function labelWidth(template, labels)
    local size = try(function() return template.Font.Size end) or 20
    local longest = 0
    for _, label in ipairs(labels) do longest = math.max(longest, utf8.len(label) or #label) end
    return math.ceil(longest * size * 0.62)
end

local COLUMNS_FIELD, NARROW_COLUMNS, TITLE_SECONDS, TICK_SECONDS = "ContainerColumns_14_F97E5A5744D6545EC3C5FD967C512BF1", 8, 1, 1 / 120
local FILTER_LABELS, ROLE_LABELS = {}, {}
for _, category in ipairs(CATEGORIES) do FILTER_LABELS[#FILTER_LABELS + 1] = category.label end
for _, role in ipairs(ROLES) do ROLE_LABELS[#ROLE_LABELS + 1] = role.label end

local function filterSelector(owner, style, template)
    local selector = UI.selector(owner, style, template, labelWidth(template, FILTER_LABELS), CATEGORIES[ui.filter].label)
    if ui.filter ~= 1 then UI.tone(selector.text, "active") end
    return selector
end

-- WHY: building a whole toolbar in one frame cost 22 to 25 ms on a container open; each stage below
-- runs on its own frame, keeping its widgets in the build table until the last stage inserts them.
local WINDOW_STAGES = {
    function(b)
        local window = b.window
        b.title = try(function() return window.InventoryName end)
        b.close = try(function() return window.Button_81 end)
        b.header = try(function() return window.OverlayWidget end)
        local column = valid(b.header) and try(function() return b.header:GetParent() end)
        b.inventory = try(function() return window.InventoryComponent end)
        if not valid(b.title) or not valid(b.close) or not valid(column) or not valid(b.inventory) then return false end
    end,
    function(b)
        b.bar, b.row = UI.windowPlate(b.window)
        if not b.bar then return false end
    end,
    function(b)
        b.filter = filterSelector(b.window, b.close, b.title)
        UI.addCentered(b.row, b.filter.root)
        UI.addCentered(b.row, UI.spacer(b.window, false))
    end,
    function(b)
        local owner = try(function() return b.inventory:GetOwner() end)
        b.key = valid(owner) and Core.containerKey(owner) or nil
        local columns = try(function() return b.inventory.InventoryDetails[COLUMNS_FIELD] end)
        b.buttons = b.row
        if type(columns) == "number" and columns <= NARROW_COLUMNS then
            b.second, b.buttons = UI.windowPlate(b.window)
            if not b.second then b.second, b.buttons = nil, b.row end
        end
    end,
    function(b)
        b.role = UI.selector(b.window, b.close, b.title, labelWidth(b.title, ROLE_LABELS), ROLES[roleIndex(Core.roleOf(b.key))].label)
        b.buttons = UI.shareRow(b.window, b.buttons, b.role.root, 0.55)
    end,
    function(b)
        b.rename = UI.textButton(b.window, b.close, b.title, "NAME")
        UI.addCentered(b.buttons, b.rename.root)
        UI.addCentered(b.buttons, UI.spacer(b.window, false))
    end,
    function(b)
        b.sort = UI.textButton(b.window, b.close, b.title, "SORT")
        UI.addCentered(b.buttons, b.sort.root)
    end,
    function(b)
        local layer = UI.layerBelow(b.window, b.header, { b.bar, b.second })
        if not layer then return false end
        return {
            window = b.window, bar = b.bar, second = b.second, layer = layer, inventory = b.inventory, key = b.key,
            filter = b.filter, role = b.role, rename = b.rename, sort = b.sort, down = {},
        }
    end,
}

local function buildPanelSort(panel)
    local weight = try(function() return panel.WeightText end)
    local style = try(function() return panel.HideViewButton end)
    local row = valid(weight) and try(function() return weight:GetParent() end)
    if not valid(row) or not valid(style) then return nil end
    local sort = UI.textButton(panel, style, weight, "SORT")
    local index = try(function() return row:GetChildIndex(weight) end) or 2
    local slot = UI.insertAt(row, index, sort.root)
    if not valid(slot) then return nil end
    pcall(function() slot:SetPadding({ Left = 0, Top = 0, Right = 14, Bottom = 0 }) end)
    pcall(function() slot:SetVerticalAlignment(2) end)
    return { panel = panel, sort = sort, down = {} }
end

local function buildColumnToolbar(hud)
    local list = try(function() return hud.BP_CharacterInvList end)
    local own = Core.ownInventories()[1]
    local panel = own and own.panel
    if not valid(panel) then
        for _, candidate in ipairs(FindAllOf("BP_InventoryPanel_C") or {}) do
            if Core.shown(candidate) then panel = candidate break end
        end
    end
    if not valid(list) or not valid(panel) then return nil end
    local tree = try(function() return list.WidgetTree end)
    local titleBlock
    local pending = { valid(tree) and try(function() return tree.RootWidget end) or nil }
    while #pending > 0 do
        local widget = table.remove(pending)
        if valid(widget) then
            if try(function() return widget:GetFName():ToString() end) == "TextBlock_187" then titleBlock = widget break end
            local count = try(function() return widget:GetChildrenCount() end) or 0
            for index = 0, count - 1 do pending[#pending + 1] = try(function() return widget:GetChildAt(index) end) end
        end
    end
    local column = valid(titleBlock) and try(function() return titleBlock:GetParent() end)
    local text, style = try(function() return panel.WeightText end), try(function() return panel.HideViewButton end)
    if not valid(column) or not valid(text) or not valid(style) then return nil end
    local bar, row, plateMap = UI.panelPlate(list, panel)
    if not bar then return nil end
    local filter = filterSelector(list, style, text)
    row = UI.shareRow(list, row, filter.root, 0.42)
    local kits = UI.textButton(list, style, text, "KITS")
    UI.addCentered(row, kits.root)
    local kitsGap = UI.spacer(list, false)
    UI.addCentered(row, kitsGap)
    local deposit = UI.textButton(list, style, text, "DEPOSIT")
    UI.addCentered(row, deposit.root)
    local depositGap = UI.spacer(list, false)
    UI.addCentered(row, depositGap)
    local storage = UI.textButton(list, style, text, "STORAGE")
    UI.addCentered(row, storage.root)
    local panelPadding = UI.structValue(try(function() return panel.Slot end), "Padding", "margin")
    local layer = UI.layerBelow(list, titleBlock, { bar })
    if not layer then return nil end
    if panelPadding then
        pcall(function() bar.Slot:SetPadding({ Left = panelPadding.Left, Top = 0, Right = panelPadding.Right, Bottom = 0 }) end)
    end
    return {
        hud = hud, list = list, root = bar, layer = layer, bar = plateMap.EquipmentTitleBorder or bar,
        filter = filter, kits = kits, deposit = deposit, storage = storage, down = {},
        baseOnly = { kits.root, kitsGap, deposit.root, depositGap },
    }
end

local function playerHud()
    local player = Core.playerInventory()
    local hud = valid(player) and try(function() return player.PlayerHUD end)
    if valid(hud) then return hud end
end

local PLAYER_OWNERS = { BP_SGKController_C = true, BP_GlobalInventoryManager_C = true }

local function containerPanels()
    local list = {}
    for _, shown in ipairs(Core.shownPanels()) do
        if valid(shown.owner) and not PLAYER_OWNERS[shown.ownerClass] then list[#list + 1] = { panel = shown.panel, inventory = shown.inventory } end
    end
    return list
end

local CONTAINER_STAGES = {
    function(b)
        local panel = b.window
        b.title = try(function() return panel.EquipmentTitleText end)
        b.text, b.style = try(function() return panel.WeightText end), try(function() return panel.HideViewButton end)
        b.header = UI.panelHeaderBox(panel)
        local column = valid(b.header) and try(function() return b.header:GetParent() end)
        if not valid(b.title) or not valid(b.text) or not valid(b.style) or not valid(column) then return false end
    end,
    function(b)
        b.bar, b.row = UI.panelPlate(b.window, b.window)
        if not b.bar then return false end
    end,
    function(b)
        b.second, b.buttons = UI.panelPlate(b.window, b.window)
        if not b.second then return false end
    end,
    function(b)
        b.filter = filterSelector(b.window, b.style, b.text)
        UI.addCentered(b.row, b.filter.root)
    end,
    function(b)
        local owner = try(function() return b.inventory:GetOwner() end)
        b.key = valid(owner) and Core.containerKey(owner) or nil
        b.role = UI.selector(b.window, b.style, b.text, labelWidth(b.text, ROLE_LABELS), ROLES[roleIndex(Core.roleOf(b.key))].label)
        b.buttons = UI.shareRow(b.window, b.buttons, b.role.root, 0.55)
    end,
    function(b)
        b.rename = UI.textButton(b.window, b.style, b.text, "NAME")
        UI.addCentered(b.buttons, b.rename.root)
        UI.addCentered(b.buttons, UI.spacer(b.window, false))
    end,
    function(b)
        b.sort = UI.textButton(b.window, b.style, b.text, "SORT")
        UI.addCentered(b.buttons, b.sort.root)
    end,
    function(b)
        local stack = UI.stackInside(b.window, b.header, { b.bar, b.second })
        if not stack then return false end
        return {
            window = b.window, title = b.title, bar = b.bar, second = b.second, stack = stack, inventory = b.inventory, key = b.key,
            filter = b.filter, role = b.role, rename = b.rename, sort = b.sort, down = {},
        }
    end,
}

local KEEP_ON_RESTART = { window = true, stages = true, inventory = true }

local function stepBuild(build)
    if not valid(build.window) then return false end
    if build.at > 1 and not UI.allAlive(build) then
        for key in pairs(build) do
            if not KEEP_ON_RESTART[key] then build[key] = nil end
        end
        build.at = 1
    end
    local result = build.stages[build.at](build)
    if result == false then return false end
    build.at = build.at + 1
    if build.at > #build.stages then return result or false end
end

local function markTitle(entry, force)
    if not force and os.clock() - (entry.titleAt or -100) < TITLE_SECONDS then return end
    entry.titleAt = os.clock()
    local title = entry.title or try(function() return entry.window.InventoryName end)
    local inventory = try(function() return entry.window.InventoryComponent end)
    if not valid(title) or not valid(inventory) then return end
    if inventory:GetAddress() ~= entry.inventory:GetAddress() then
        local owner = try(function() return inventory:GetOwner() end)
        entry.inventory, entry.key = inventory, valid(owner) and Core.containerKey(owner) or nil
        UI.setText(entry.role.text, ROLES[roleIndex(Core.roleOf(entry.key))].label)
    end
    local _, items = Core.capture(inventory)
    local label = Core.markedName(Core.containerName(inventory), entry.key, items)
    if try(function() return title:GetText():ToString() end) ~= label then UI.setText(title, label) end
end

local profile = { labels = {}, times = {}, count = 0, last = 0 }
local function mark(label)
    local count = profile.count + 1
    profile.labels[count], profile.times[count], profile.count = label, os.clock(), count
end

local function dropStale(address)
    local entry = ui.windows[address]
    if entry and (not valid(entry.bar) or (entry.layer and not valid(entry.layer.layer)) or (entry.stack and not valid(entry.stack.stack))) then
        ui.windows[address] = nil
    end
end

local function advanceBuild(address, window, stages, inventory, stepped)
    local build = ui.building[address]
    if not build then
        build = { window = window, stages = stages, at = 1, inventory = inventory }
        ui.building[address] = build
    end
    if stepped then return end
    local result = stepBuild(build)
    if result == nil then return end
    ui.building[address] = nil
    if result then ui.windows[address] = result; ui.applied = false else ui.failed[address] = true end
end

local function sync()
    local alive, built, stepped = {}, false, false
    for _, window in ipairs(FindAllOf("BP_ContainerWindow_C") or {}) do
        if Core.shown(window) then
            local address = window:GetAddress()
            alive[address] = true
            dropStale(address)
            if not ui.windows[address] and not ui.failed[address] then
                advanceBuild(address, window, WINDOW_STAGES, nil, stepped)
                built, stepped = true, true
            end
            if ui.windows[address] then markTitle(ui.windows[address]) end
            local inventory = try(function() return window.InventoryComponent end)
            noteViewed(inventory)
            Searched.noteOpened(inventory)
        end
    end
    for _, found in ipairs(containerPanels()) do
        local address = found.panel:GetAddress()
        alive[address] = true
        dropStale(address)
        if not ui.windows[address] and not ui.failed[address] then
            advanceBuild(address, found.panel, CONTAINER_STAGES, found.inventory, stepped)
            built, stepped = true, true
        end
        if ui.windows[address] then markTitle(ui.windows[address]) end
        noteViewed(found.inventory)
        Searched.noteOpened(found.inventory)
    end
    for address, entry in pairs(ui.windows) do
        if not alive[address] or not valid(entry.window) then ui.windows[address] = nil else UI.fitLayer(entry.layer) end
    end
    if ui.column then UI.fitLayer(ui.column.layer) end
    for address in pairs(ui.failed) do
        if not alive[address] then ui.failed[address] = nil end
    end
    for address in pairs(ui.building) do
        if not alive[address] then ui.building[address] = nil end
    end
    mark("windows")
    local panelsAlive = {}
    local owned = Core.ownInventories()
    ui.owned = owned
    Locks.hook()
    Crafting.hook()
    Locks.refresh(owned)
    for _, own in ipairs(owned) do
        local address = own.panel:GetAddress()
        panelsAlive[address] = true
        if not ui.panels[address] then
            local entry = buildPanelSort(own.panel)
            if entry then entry.inventory = own.inventory; ui.panels[address] = entry end
            built = true
        else
            ui.panels[address].inventory = own.inventory
        end
    end
    for address, entry in pairs(ui.panels) do
        if not panelsAlive[address] or not valid(entry.panel) then ui.panels[address] = nil end
    end
    mark("panels")
    local building = next(ui.building) ~= nil
    local hud = playerHud()
    if not hud then return building end
    if not Overview.isBuiltFor(hud) then
        if built then return true end
        local made = Overview.build(hud, filterSelector)
        mark("overview")
        if made then return true end
    end
    if not ui.column or not valid(ui.column.list) or ui.column.hud:GetAddress() ~= hud:GetAddress() then
        if built then return true end
        if ui.column then UI.removeLayer(ui.column.layer) end
        ui.column = buildColumnToolbar(hud)
        mark("column")
    end
    return building
end

local function toggleOverview()
    if ui.auto then ui.auto.dismissed = Overview.isOpen() end
    if Overview.isOpen() then Overview.hide() else Overview.show(settings.base_radius, ui.filter) end
end

local VISIBLE, COLLAPSED = 0, 1

local function stepBase(justOpened)
    if justOpened then ui.base = { decided = false } end
    local base = ui.base
    if not base or base.decided then return end
    local list = Core.cachedContainers(settings.base_radius)
    if not list then
        base.scan = base.scan or Core.scanner(settings.base_radius)
        if not base.scan.here then
            base.decided, base.scan = true, nil
            return
        end
        if not base.scan.step(SCAN_PER_FRAME) then return end
        Core.remember(base.scan.list, settings.base_radius)
        list = base.scan.list
    end
    base.decided, base.scan = true, nil
    local zone = type(Hub.zone) == "function" and Hub.zone() or nil
    ui.atBase = #list > 0 or (zone ~= nil and zone.base == true)
end

local function showBaseButtons()
    local column = ui.column
    local shown = ui.atBase ~= false
    if not column or not valid(column.list) or column.baseShown == shown then return end
    column.baseShown = shown
    column.baseVisibility = column.baseVisibility or {}
    for index, widget in ipairs(column.baseOnly) do
        if valid(widget) then
            column.baseVisibility[index] = column.baseVisibility[index] or try(function() return widget:GetVisibility() end) or VISIBLE
            pcall(function() widget:SetVisibility(shown and column.baseVisibility[index] or COLLAPSED) end)
        end
    end
end

local function stepAutoOverview(justOpened)
    if justOpened then ui.auto = settings.overview_at_base and {} or nil end
    local auto = ui.auto
    local hud = auto and playerHud()
    if not hud or not Overview.isBuiltFor(hud) then return end
    if not (ui.base and ui.base.decided) then return end
    if not auto.decided then
        auto.decided = true
        if not ui.atBase then ui.auto = nil return end
    end
    local screen = Hub.layout and Hub.layout.screen and Hub.layout.screen()
    local containers = next(ui.windows) ~= nil or (screen and screen.container) == true or Overview.anchorInUse()
    if containers then
        if auto.shown and Overview.isOpen() then Overview.hide() end
        auto.shown = false
    elseif not auto.dismissed and not Overview.isOpen() then
        Overview.show(settings.base_radius, ui.filter)
        auto.shown = true
    end
end

local function isHovered(widget) return widget:IsHovered() end

local function hovered(widget)
    return valid(widget) and select(2, pcall(isHovered, widget)) == true
end

local function attended(entry, bar, second)
    local over = hovered(bar) or hovered(second)
    local active = over or entry.wasOver
    entry.wasOver = over
    return active
end

local function askTake(record, place)
    local total = place.amount
    local hud = playerHud()
    if total <= 1 or not hud then return startTake(record, place, total) end
    local opened = Modal.open(hud, {
        title = T("Take"),
        text = record.name .. "\n" .. place.source.label,
        range = { min = 1, max = total, value = total },
        presets = {
            { label = T("ONE"), value = 1 },
            { label = T("HALF"), value = math.max(1, total // 2) },
            { label = T("ALL"), value = total },
        },
        format = function(value) return string.format("%d / %d", value, total) end,
        confirm = T("Take"), cancel = T("Cancel"),
        onConfirm = function(value) startTake(record, place, value) end,
    })
    if not opened then startTake(record, place, total) end
end

local function renamed(entry, name)
    Core.setCustomName(entry.key, name)
    markTitle(entry, true)
    if Overview.isOpen() then Overview.refresh(settings.base_radius, ui.filter) end
end

local function askName(entry)
    if not entry.key then return end
    Modal.open(playerHud(), {
        title = T("Name"),
        text = T("Name this container. Leave it empty to go back to the default name."),
        input = { value = Core.customName(entry.key) or "", hint = Core.containerName(entry.inventory) },
        confirm = T("Save"), cancel = T("Cancel"),
        onConfirm = function(name) renamed(entry, name) end,
    })
end

local function pollControls()
    if Modal.isOpen() then return end
    for _, entry in pairs(ui.windows) do
        if valid(entry.window) and attended(entry, entry.bar, entry.second) then
            if UI.pressed(entry.down, "pick", entry.filter.pick) then pickFilter() end
            UI.hoverText(entry.filter.pick, entry.filter.text)
            if UI.pressed(entry.down, "fb", entry.filter.back.button) then setFilter(ui.filter - 1) end
            if UI.pressed(entry.down, "fn", entry.filter.next.button) then setFilter(ui.filter + 1) end
            local current = roleIndex(Core.roleOf(entry.key))
            local changed
            if UI.pressed(entry.down, "rb", entry.role.back.button) then changed = (current - 2) % #ROLES + 1 end
            if UI.pressed(entry.down, "rn", entry.role.next.button) then changed = current % #ROLES + 1 end
            if changed then
                Core.setRole(entry.key, ROLES[changed].key)
                UI.setText(entry.role.text, ROLES[changed].label)
                markTitle(entry, true)
            end
            if UI.pressed(entry.down, "sort", entry.sort.button) then startSort(entry.inventory, entry.sort.text) end
            if UI.pressed(entry.down, "rename", entry.rename.button) then askName(entry) end
            UI.hoverText(entry.sort.button, entry.sort.text)
            UI.hoverText(entry.rename.button, entry.rename.text)
            UI.hoverArrow(entry.filter.back) UI.hoverArrow(entry.filter.next)
            UI.hoverArrow(entry.role.back) UI.hoverArrow(entry.role.next)
        end
    end
    for _, entry in pairs(ui.panels) do
        if valid(entry.panel) and attended(entry, entry.sort.button) then
            if UI.pressed(entry.down, "sort", entry.sort.button) then startSort(entry.inventory, entry.sort.text) end
            UI.hoverText(entry.sort.button, entry.sort.text)
        end
    end
    local column = ui.column
    if column and valid(column.list) and attended(column, column.bar) then
        if UI.pressed(column.down, "pick", column.filter.pick) then pickFilter() end
        UI.hoverText(column.filter.pick, column.filter.text)
        if UI.pressed(column.down, "fb", column.filter.back.button) then setFilter(ui.filter - 1) end
        if UI.pressed(column.down, "fn", column.filter.next.button) then setFilter(ui.filter + 1) end
        if UI.pressed(column.down, "kits", column.kits.button) then askKits(column.kits.text) end
        if UI.pressed(column.down, "deposit", column.deposit.button) then startDeposit(column.deposit.text) end
        if UI.pressed(column.down, "storage", column.storage.button) then toggleOverview() end
        UI.hoverText(column.kits.button, column.kits.text)
        UI.hoverText(column.deposit.button, column.deposit.text)
        UI.hoverText(column.storage.button, column.storage.text)
        UI.hoverArrow(column.filter.back) UI.hoverArrow(column.filter.next)
    end
    ui.overviewHandlers = ui.overviewHandlers or {
        filter = function(direction) setFilter(ui.filter + direction) end,
        pick = pickFilter,
        rerender = function() Overview.render(ui.filter) end,
        open = openPlace,
        take = askTake,
        tidy = startTidy,
    }
    Overview.poll(ui.overviewHandlers)
end

local function tickFlashes()
    for address, entry in pairs(ui.flashes) do
        entry.frames = entry.frames - 1
        if entry.frames <= 0 then
            UI.setText(entry.text, entry.restore)
            ui.flashes[address] = nil
        end
    end
end

local CATALOG_PER_FRAME = 20

local function reportSlow(start)
    local total = (os.clock() - start) * 1000
    if total >= 4 and os.clock() - profile.last > 1 then
        profile.last = os.clock()
        local parts, previous = {}, start
        for index = 1, profile.count do
            parts[#parts + 1] = string.format("%s=%.1f", profile.labels[index], (profile.times[index] - previous) * 1000)
            previous = profile.times[index]
        end
        log(string.format("slow frame %.1fms: %s", total, table.concat(parts, " ")))
    end
    profile.count = 0
end

local WORLD_SECONDS = 0.08
local function inventoryOpen(player) return player.InventoryOpen end

local function tick()
    local start = os.clock()
    Core.newFrame()
    Jobs.tick()
    mark("jobs")
    tickFlashes()
    local player = Core.playerInventory()
    local open = valid(player) and select(2, pcall(inventoryOpen, player)) == true
    if not ui.catalogReady then
        ui.catalogReady = Core.warmCatalog(CATALOG_PER_FRAME)
        mark("catalog")
        reportSlow(start)
        return
    end
    ui.markerFrame = (ui.markerFrame or 0) + 1
    if ui.markerFrame % 30 == 0 then
        local world = Core.loadedWorld()
        if world ~= ui.refusedWorld then ui.refusedWorld, refused = world, {} end
    end
    local switched = open ~= ui.wasOpen
    if switched or start - (ui.markersAt or -100) >= WORLD_SECONDS or (not open and Markers.busy()) then
        ui.markersAt = start
        Markers.step(settings, open)
        mark("markers")
    end
    if switched or start - (ui.searchedAt or -100) >= WORLD_SECONDS then
        ui.searchedAt = start
        Searched.step(settings, open)
        mark("searched")
    end
    local justOpened = open and not ui.wasOpen
    ui.wasOpen = open
    if not open then
        if next(ui.viewed) then touchViewed() end
        ui.auto = nil
        if ui.filter ~= 1 then setFilter(1) end
        if Overview.isOpen() then Overview.hide(true) end
        if Modal.isOpen() then Modal.close() end
        mark("closed")
        reportSlow(start)
        return
    end
    ui.frame = ui.frame + 1
    if ui.frame % 15 == 1 or ui.syncPending then ui.syncPending = sync() mark("sync") end
    if Locks.process() and ui.owned then Locks.refresh(ui.owned) end
    for _, request in ipairs(Crafting.takeRequests()) do startPull(request) end
    Crafting.step(settings.base_radius)
    mark("crafting")
    pollControls()
    mark("poll")
    stepBase(justOpened)
    showBaseButtons()
    stepAutoOverview(justOpened)
    mark("auto")
    if not ui.applied or ui.filter ~= 1 then applyFilter() mark("filter") end
    reportSlow(start)
end

local COMMAND_FILE = Core.dataPath("command.txt")
local function pollCommand()
    local file = io.open(COMMAND_FILE, "r")
    if not file then return end
    local command = (file:read("a") or ""):gsub("%s+$", "")
    file:close()
    os.remove(COMMAND_FILE)
    local verb, argument = command:match("^(%S+)%s*(.*)$")
    if verb == "sort" then
        for _, entry in pairs(ui.windows) do startSort(entry.inventory, entry.sort.text) return end
        log("command sort: no container window")
    elseif verb == "filter" then
        setFilter(tonumber(argument) or 1)
    elseif verb == "guest" then
        Core.forceGuest = argument == "on"
        log("command guest " .. tostring(Core.forceGuest))
    elseif verb == "stopat" then
        Jobs.stopAt = tonumber(argument)
        log("command stopat " .. tostring(Jobs.stopAt))
    elseif verb == "pick" then
        pickFilter()
    elseif verb == "fold" then
        Overview.fold(tonumber(argument))
        Overview.render(ui.filter)
    elseif verb == "order" then
        Overview.switchOrder()
        Overview.render(ui.filter)
    elseif verb == "deposit" then
        if ui.column then startDeposit(ui.column.deposit.text) end
    elseif verb == "storage" then
        toggleOverview()
    elseif verb == "kits" then
        if ui.column then askKits(ui.column.kits.text) end
    elseif verb == "kitsave" then
        log("kitsave " .. tostring(Kits.save(argument, Kits.carried())))
    elseif verb == "kitpack" then
        local kit = Kits.find(argument)
        if kit and ui.column then startPack(kit, ui.column.kits.text) else log("command kitpack: no kit or toolbar") end
    elseif verb == "kitdelete" then
        log("kitdelete " .. tostring(Kits.remove(argument)))
    elseif verb == "confirm" then
        Modal.confirm()
    elseif verb == "choose" then
        Modal.choose(argument)
    elseif verb == "tidy" then
        local text = Overview.tidyText()
        if text then startTidy(text, argument == "now", argument == "contents") end
    elseif verb == "roleroomy" then
        local best, bestFree = nil, -1
        for _, entry in ipairs(Core.cachedContainers(settings.base_radius) or {}) do
            local grid, _, occupied = Core.capture(entry.inventory)
            if entry.key and grid then
                local free = grid.size
                for _ in pairs(grid.blocked) do free = free - 1 end
                for _ in pairs(occupied or {}) do free = free - 1 end
                if free > bestFree then best, bestFree = entry, free end
            end
        end
        if best then
            Core.setRole(best.key, argument)
            log(string.format("role %s on %s (%d free cells)", argument, best.key, bestFree))
        end
    elseif verb == "role" then
        for _, entry in pairs(ui.windows) do
            Core.setRole(entry.key, argument)
            UI.setText(entry.role.text, ROLES[roleIndex(argument)].label)
            markTitle(entry, true)
        end
    elseif verb == "name" then
        for _, entry in pairs(ui.windows) do renamed(entry, argument) end
    elseif verb == "lockcell" then
        local bag = Core.ownInventories()[1]
        if bag then Core.setLocked(bag.inventory, { tonumber(argument) or 0 }, true) end
        log("command lockcell " .. tostring(argument) .. ": " .. (bag and "locked" or "no open bag"))
    elseif verb == "askname" then
        for _, entry in pairs(ui.windows) do askName(entry) return end
    elseif verb == "expand" then
        Overview.expand(argument)
        Overview.render(ui.filter, true)
    elseif verb == "row" then
        if not Overview.pressRow(argument) then log("command row: no row " .. argument) end
    elseif verb == "scroll" then
        Overview.scrollTo(tonumber(argument) or 0)
    elseif verb == "take" or verb == "open" or verb == "ask" then
        local id, index, amount = argument:match("^(%S+)%s*(%d*)%s*(%d*)$")
        local record, place = Overview.findPlace(id or "", tonumber(index) or 1)
        if not place then
        elseif verb == "take" then startTake(record, place, tonumber(amount))
        elseif verb == "ask" then askTake(record, place)
        else openPlace(place) end
    elseif verb == "pull" then
        local found, problem = Crafting.requestAt(tonumber(argument) or 1)
        if not found then log("command pull: " .. problem) end
    elseif verb == "annotate" then
        if not Crafting.annotateAt(tonumber(argument) or 1) then log("command annotate: no listing") end
    elseif verb == "search" then
        Overview.setQuery(argument)
    elseif verb == "menustore" then
        log("menustore " .. tostring(storeAction ~= nil and storeAction.press()))
    elseif verb == "cancel" then
        Modal.close()
    elseif verb == "lock" then
        local bag, root = argument:match("^(.-)%s+(%d+)$")
        for _, own in ipairs(Core.ownInventories()) do
            if Core.containerName(own.inventory) == bag then
                for _, item in ipairs(select(2, Core.capture(own.inventory)) or {}) do
                    if item.root == tonumber(root) then
                        Core.setLocked(own.inventory, item.cells, not Core.itemLocked(Core.lockedCells(own.inventory), item))
                    end
                end
            end
        end
        if ui.owned then Locks.refresh(ui.owned) end
    end
    log("command " .. command)
end

LoopInGameThreadWithDelay(500, function() pcall(pollCommand) end)
LoopInGameThreadAfterFrames(1, function()
    local now = os.clock()
    if now - (ui.tickAt or -100) < TICK_SECONDS then return end
    ui.tickAt = now
    local ok, problem = pcall(tick)
    if not ok and not ui.reported then
        ui.reported = true
        log("tick failed: " .. tostring(problem))
    end
end)
Hub.onUnload(function()
    local function remove(widget)
        if valid(widget) then pcall(function() widget:RemoveFromParent() end) end
    end
    for _, entry in pairs(ui.windows) do
        if entry.layer then UI.removeLayer(entry.layer) elseif entry.stack then UI.unstack(entry.stack) end
    end
    for _, entry in pairs(ui.panels) do remove(entry.sort.root) end
    if ui.column then UI.removeLayer(ui.column.layer) end
    Overview.destroy()
    Searched.clear()
    log("removed " .. Markers.clear() .. " markers")
end)
local function sharedItem(id)
    return {
        id = id, name = Core.displayName(id), category = Core.CATEGORIES[Core.categoryOf(id)].key,
        weight = Core.unitWeight(id), maxStack = Core.maxStack(id),
    }
end

local function sharedContainers(radius)
    local list = {}
    for _, entry in ipairs(Core.baseContainers(tonumber(radius) or settings.base_radius)) do
        local inventory = entry.inventory
        list[#list + 1] = {
            key = entry.key, name = Core.customName(entry.key) or entry.name, role = Core.roleOf(entry.key),
            distance = entry.distance,
            items = function()
                local found = {}
                if not valid(inventory) then return found end
                local _, items = Core.capture(inventory)
                for _, item in ipairs(items or {}) do
                    local details = sharedItem(item.id)
                    details.amount = item.amount
                    found[#found + 1] = details
                end
                return found
            end,
        }
    end
    return list
end

local function debugState()
    local windows, windowItems = 0, 0
    for _, entry in pairs(ui.windows) do
        windows = windows + 1
        windowItems = windowItems + #(select(2, Core.capture(entry.inventory)) or {})
    end
    local locks, bagItems = 0, 0
    for _, bag in ipairs(Core.ownInventories()) do
        for _ in pairs(Core.lockedCells(bag.inventory)) do locks = locks + 1 end
        bagItems = bagItems + #(select(2, Core.capture(bag.inventory)) or {})
    end
    return {
        markers = Markers.debug(), searched = Searched.debug(), toolbars = windows, locks = locks, slot = Core.saveSlot(),
        overview = Overview.debug(), filter = ui.filter, kits = #Kits.list(), atBase = ui.atBase,
        baseButtons = ui.column and ui.column.baseShown, carried = Kits.carried(),
        actions = Hub.actions and Hub.actions.debug(), guest = Core.guest(), busy = Jobs.busy(), sorts = ui.sorts, returned = returnedCount, windowItems = windowItems, bagItems = bagItems,
    }
end

if Hub.share then Hub.share({ places = Core.places, containers = sharedContainers, item = sharedItem, debug = debugState }) end
log("START radius=" .. settings.base_radius)
