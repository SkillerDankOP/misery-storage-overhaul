local Core = require("storage_core")

local Kits = {}

local LIMIT, NAME_LIMIT = 8, 30
local state = { list = nil }

local function path() return Core.dataPath("kits.txt") end

local function load()
    if state.list then return state.list end
    state.list = {}
    local file = io.open(path(), "r")
    if not file then return state.list end
    local current
    for line in file:lines() do
        local name = line:match("^kit%s+(.-)%s*$")
        if name and name ~= "" then
            current = { name = name, items = {} }
            state.list[#state.list + 1] = current
        elseif current then
            local id, count = line:match("^(%S+)%s+(%d+)%s*$")
            if id then current.items[id] = (current.items[id] or 0) + tonumber(count) end
        end
    end
    file:close()
    return state.list
end

local function store()
    local lines = {}
    for _, kit in ipairs(load()) do
        lines[#lines + 1] = "kit " .. kit.name
        local ids = {}
        for id in pairs(kit.items) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do lines[#lines + 1] = id .. " " .. kit.items[id] end
    end
    local file = io.open(path(), "w")
    if not file then return false end
    file:write(table.concat(lines, "\n"), "\n")
    file:close()
    return true
end

function Kits.list() return load() end

function Kits.find(name)
    for index, kit in ipairs(load()) do
        if kit.name:lower() == name:lower() then return kit, index end
    end
end

function Kits.carried()
    local counts = {}
    for _, own in ipairs(Core.ownInventories()) do
        local _, items = Core.capture(own.inventory)
        for _, item in ipairs(items or {}) do counts[item.id] = (counts[item.id] or 0) + item.amount end
    end
    return counts
end

function Kits.clean(name)
    name = (name or ""):gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if utf8.len(name) and utf8.len(name) > NAME_LIMIT then name = name:sub(1, utf8.offset(name, NAME_LIMIT + 1) - 1) end
    return name
end

function Kits.save(name, items)
    name = Kits.clean(name)
    if name == "" or next(items) == nil then return false, "empty" end
    local list = load()
    local kit = Kits.find(name)
    if kit then
        kit.items = items
    else
        if #list >= LIMIT then return false, "full" end
        list[#list + 1] = { name = name, items = items }
    end
    return store()
end

function Kits.remove(name)
    local _, index = Kits.find(name)
    if not index then return false end
    table.remove(load(), index)
    return store()
end

function Kits.diff(kit, carried)
    local missing, kinds, extra = {}, 0, 0
    for id, want in pairs(kit.items) do
        local have = carried[id] or 0
        if have < want then
            missing[id] = want - have
            kinds = kinds + 1
        end
    end
    for id in pairs(carried) do
        if not kit.items[id] then extra = extra + 1 end
    end
    return missing, kinds, extra
end

function Kits.full() return #load() >= LIMIT end

function Kits.reset() state.list = nil end

return Kits
