local Plan = {}

function Plan.dims(item, rotated)
    if rotated then return item.h, item.w end
    return item.w, item.h
end

function Plan.cells(grid, root, width, height)
    local column, row = root % grid.columns, root // grid.columns
    if column + width > grid.columns then return nil end
    local region = grid.region[root]
    local list = {}
    for dy = 0, height - 1 do
        for dx = 0, width - 1 do
            local index = (row + dy) * grid.columns + column + dx
            if index >= grid.size or grid.blocked[index] or grid.region[index] ~= region then return nil end
            list[#list + 1] = index
        end
    end
    return list
end

local function fits(grid, occupancy, root, width, height, ignore, reserved)
    local list = Plan.cells(grid, root, width, height)
    if not list then return nil end
    for _, index in ipairs(list) do
        local holder = occupancy[index]
        if (holder ~= nil and holder ~= ignore) or (reserved and reserved[index]) then return nil end
    end
    return list
end

local function orientations(item)
    if item.w == item.h then return { item.rotated } end
    return { item.rotated, not item.rotated }
end

function Plan.findFree(grid, occupancy, item)
    for root = 0, grid.size - 1 do
        for _, rotated in ipairs(orientations(item)) do
            local width, height = Plan.dims(item, rotated)
            local list = fits(grid, occupancy, root, width, height, nil, nil)
            if list then return root, rotated, list end
        end
    end
end

function Plan.layout(grid, ordered)
    local occupancy, targets = {}, {}
    for _, item in ipairs(ordered) do
        local best
        for _, rotated in ipairs(orientations(item)) do
            local width, height = Plan.dims(item, rotated)
            for root = 0, grid.size - 1 do
                if not best or root < best.root then
                    if fits(grid, occupancy, root, width, height, nil, nil) then
                        best = { root = root, rotated = rotated }
                        break
                    end
                else
                    break
                end
            end
        end
        if not best then return nil, item end
        local width, height = Plan.dims(item, best.rotated)
        for _, index in ipairs(Plan.cells(grid, best.root, width, height)) do occupancy[index] = item.key end
        targets[item.key] = best
    end
    return targets
end

local function place(state, item, gridName, root, rotated)
    local grid = state.grids[gridName]
    local width, height = Plan.dims(item, rotated)
    for _, index in ipairs(Plan.cells(grid, root, width, height)) do state.occupancy[gridName][index] = item.key end
    state.where[item.key] = { grid = gridName, root = root, rotated = rotated }
end

local function lift(state, item)
    local spot = state.where[item.key]
    local occupancy = state.occupancy[spot.grid]
    for index, holder in pairs(occupancy) do
        if holder == item.key then occupancy[index] = nil end
    end
end

local function findSpot(state, item, gridName, reserved)
    local grid = state.grids[gridName]
    for _, rotated in ipairs(orientations(item)) do
        local width, height = Plan.dims(item, rotated)
        for root = grid.size - 1, 0, -1 do
            if fits(grid, state.occupancy[gridName], root, width, height, item.key, reserved) then return root, rotated end
        end
    end
end

function Plan.moves(main, items, targets, buffers)
    local state = { grids = { main = main }, occupancy = { main = {} }, where = {}, byKey = {} }
    local bufferNames = {}
    for index, buffer in ipairs(buffers or {}) do
        local name = "buffer" .. index
        state.grids[name] = buffer.grid
        state.occupancy[name] = {}
        bufferNames[#bufferNames + 1] = name
        for cell, holder in pairs(buffer.occupied or {}) do state.occupancy[name][cell] = holder end
    end
    for _, item in ipairs(items) do
        state.byKey[item.key] = item
        place(state, item, "main", item.root, item.rotated)
    end

    local moves, reserved = {}, {}
    local function move(item, gridName, root, rotated)
        local from = state.where[item.key]
        lift(state, item)
        moves[#moves + 1] = {
            key = item.key, id = item.id, fromGrid = from.grid, fromRoot = from.root,
            toGrid = gridName, toRoot = root, rotated = rotated,
        }
        place(state, item, gridName, root, rotated)
    end

    local ordered = {}
    for _, item in ipairs(items) do ordered[#ordered + 1] = item end
    table.sort(ordered, function(a, b) return targets[a.key].root < targets[b.key].root end)

    for _, item in ipairs(ordered) do
        local target = targets[item.key]
        local spot = state.where[item.key]
        if not (spot.grid == "main" and spot.root == target.root and spot.rotated == target.rotated) then
            local width, height = Plan.dims(item, target.rotated)
            local targetCells = Plan.cells(main, target.root, width, height)
            local blocked = {}
            for _, index in ipairs(targetCells) do blocked[index] = true end
            local avoid = {}
            for index in pairs(reserved) do avoid[index] = true end
            for index in pairs(blocked) do avoid[index] = true end
            local blockers, seen = {}, {}
            for _, index in ipairs(targetCells) do
                local holder = state.occupancy.main[index]
                if holder and holder ~= item.key and not seen[holder] then
                    seen[holder] = true
                    blockers[#blockers + 1] = state.byKey[holder]
                end
            end
            local function park(subject, extraAvoid)
                local mask = {}
                for index in pairs(avoid) do mask[index] = true end
                for index in pairs(extraAvoid or {}) do mask[index] = true end
                local root, rotated = findSpot(state, subject, "main", mask)
                if root then move(subject, "main", root, rotated); return true end
                for _, name in ipairs(bufferNames) do
                    root, rotated = findSpot(state, subject, name, nil)
                    if root then move(subject, name, root, rotated); return true end
                end
                return false
            end

            local function snapshot()
                local copy = { occupancy = {}, where = {}, count = #moves }
                for name, cells in pairs(state.occupancy) do
                    copy.occupancy[name] = {}
                    for index, holder in pairs(cells) do copy.occupancy[name][index] = holder end
                end
                for key, spot in pairs(state.where) do copy.where[key] = spot end
                return copy
            end

            local function restore(copy)
                state.occupancy, state.where = copy.occupancy, copy.where
                for index = #moves, copy.count + 1, -1 do moves[index] = nil end
            end

            local function makeRoom(subject)
                for _, rotated in ipairs(orientations(subject)) do
                    local w, h = Plan.dims(subject, rotated)
                    for root = main.size - 1, 0, -1 do
                        local candidate = fits(main, {}, root, w, h, nil, avoid)
                        if candidate then
                            local occupants, known, usable = {}, {}, true
                            for _, index in ipairs(candidate) do
                                local holder = state.occupancy.main[index]
                                if holder == item.key then usable = false end
                                if holder and holder ~= subject.key and not known[holder] then
                                    known[holder] = true
                                    occupants[#occupants + 1] = state.byKey[holder]
                                end
                            end
                            if usable and #occupants > 0 then
                                local saved = snapshot()
                                local spot = {}
                                for _, index in ipairs(candidate) do spot[index] = true end
                                local ok = true
                                for _, occupant in ipairs(occupants) do
                                    if not park(occupant, spot) then ok = false; break end
                                end
                                if ok and fits(main, state.occupancy.main, root, w, h, subject.key, nil) then
                                    move(subject, "main", root, rotated)
                                    return true
                                end
                                restore(saved)
                            end
                        end
                    end
                end
                return false
            end

            for _, blocker in ipairs(blockers) do
                if not park(blocker, nil) and not makeRoom(blocker) then
                    return nil, "no room to move " .. blocker.id .. " aside"
                end
            end
            if not fits(main, state.occupancy.main, target.root, width, height, item.key, nil) then
                return nil, "target for " .. item.id .. " could not be cleared"
            end
            move(item, "main", target.root, target.rotated)
        end
        for _, index in ipairs(Plan.cells(main, target.root, Plan.dims(item, target.rotated))) do reserved[index] = true end
    end
    return moves
end

function Plan.takeAmount(source, want, bagCell, scratchCell)
    local ops, pool, current, dest, remaining = {}, {}, source, nil, want
    local function intoDest(pile)
        if dest then
            ops[#ops + 1] = { kind = "stack", from = pile, to = dest }
            dest.amount = dest.amount + pile.amount
        else
            local cell = bagCell()
            if not cell then return false end
            dest = { cell = cell, amount = pile.amount }
            ops[#ops + 1] = { kind = "place", from = pile, to = dest }
        end
        pile.amount = 0
        return true
    end
    while remaining > 0 and current do
        local amount = current.amount
        local half = amount // 2
        if amount <= remaining then
            if not intoDest(current) then break end
            remaining = remaining - amount
            current = table.remove(pool)
        elseif half <= remaining then
            local cell = bagCell()
            if not cell then break end
            local piece = { cell = cell, amount = half }
            ops[#ops + 1] = { kind = "split", from = current, to = piece, amount = half }
            current.amount = amount - half
            if dest then
                ops[#ops + 1] = { kind = "stack", from = piece, to = dest }
                dest.amount, piece.amount = dest.amount + half, 0
            else
                dest = piece
            end
            remaining = remaining - half
        else
            local cell = scratchCell()
            if not cell then break end
            local piece = { cell = cell, amount = half }
            ops[#ops + 1] = { kind = "split", from = current, to = piece, amount = half }
            current.amount = amount - half
            pool[#pool + 1] = current
            current = piece
        end
    end
    local leftovers, home = {}, nil
    if current and current.amount > 0 then leftovers[#leftovers + 1] = current end
    for _, pile in ipairs(pool) do if pile.amount > 0 then leftovers[#leftovers + 1] = pile end end
    for _, pile in ipairs(leftovers) do if pile == source then home = pile end end
    home = home or leftovers[1]
    for _, pile in ipairs(leftovers) do
        if pile ~= home then
            ops[#ops + 1] = { kind = "stack", from = pile, to = home }
            home.amount, pile.amount = home.amount + pile.amount, 0
        end
    end
    return ops, want - remaining, dest
end

return Plan
