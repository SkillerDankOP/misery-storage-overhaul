local Core = require("storage_core")

local Jobs = {}
local current = nil
local valid = Core.valid

function Jobs.busy() return current ~= nil end

function Jobs.start(stepper, report, label)
    if current then return false end
    current = { stepper = stepper, report = report or function() end, label = label or "job" }
    current.report("WORKING")
    return true
end

function Jobs.cancel(reason)
    if not current then return end
    local job = current
    current = nil
    job.report(reason or "STOPPED")
end

function Jobs.tick()
    if not current then return end
    local job = current
    local ok, status, detail = pcall(job.stepper)
    if not ok then
        print("[MiseryStorage] " .. job.label .. " error: " .. tostring(status) .. "\n")
        current = nil
        job.report("STOPPED")
        return
    end
    if status == "done" then
        current = nil
        job.report(detail or "DONE")
    elseif status == "failed" then
        print("[MiseryStorage] " .. job.label .. " stopped: " .. tostring(detail) .. "\n")
        current = nil
        job.report("STOPPED")
    end
end

local function placed(step)
    local state = Core.rootState(step.to, step.toRoot)
    return state and state.occupied and state.root == step.toRoot and state.id == step.id and state.rotated == step.rotated
end

local function combinedTotal(step)
    local total = Core.totalOf(step.from, step.id)
    if step.to:GetAddress() ~= step.from:GetAddress() then total = total + Core.totalOf(step.to, step.id) end
    return total
end

-- WHY: a co-op guest sees each move only after a round trip, and the game's slot redraws arrive apart from the
-- data; waiting by time and pausing after each move keeps a guest's moves as far apart as a player's own.
local CONFIRM_SECONDS, GUEST_CONFIRM_SECONDS, GUEST_SETTLE_SECONDS = 1, 8, 0.3
Jobs.GUEST_SETTLE_SECONDS = GUEST_SETTLE_SECONDS

function Jobs.confirmSeconds(guest) return guest and GUEST_CONFIRM_SECONDS or CONFIRM_SECONDS end

function Jobs.sequence(player, steps, options)
    options = options or {}
    local guest = Core.guest()
    local limit = Jobs.confirmSeconds(guest)
    local index, sentAt, before, skipped, readyAt = 1, nil, nil, 0, 0
    return function()
        local step = steps[index]
        if not step then
            local message = options.doneMessage
            if type(message) == "function" then message = message(#steps - skipped, skipped) end
            return "done", message
        end
        if not valid(player) or not valid(step.from) or not valid(step.to) then return "failed", "inventory vanished" end
        local now = os.clock()
        if not sentAt then
            if now < readyAt then return "running" end
            if Jobs.stopAt == index then
                Jobs.stopAt = nil
                if options.onAbort then options.onAbort(index) end
                return "failed", "stopped for a test at step " .. index
            end
            local source = Core.rootState(step.from, step.fromRoot)
            if not (source and source.occupied and source.root == step.fromRoot and source.id == step.id) then
                if options.onAbort then options.onAbort(index) end
                return "failed", "source changed at step " .. index .. " (" .. step.id .. ")"
            end
            if step.kind == "stack" then
                before = { total = combinedTotal(step), amount = source.amount }
            elseif step.kind == "split" then
                if (source.amount or 0) // 2 ~= step.amount then
                    if options.onAbort then options.onAbort(index) end
                    return "failed", string.format("split of %s expected %d, stack holds %s", step.id, step.amount * 2, tostring(source.amount))
                end
                before = { amount = source.amount }
            end
            step.fromRotated = source.rotated == true
            player:ServerMoveItem(Core.slot(step.from, step.fromRoot), Core.slot(step.to, step.toRoot), step.rotated == true, step.kind == "split", 0)
            Core.touch(step.from)
            Core.touch(step.to)
            sentAt = now
        end
        local finished = false
        if step.kind == "split" then
            local landed = Core.rootState(step.to, step.toRoot)
            local source = Core.rootState(step.from, step.fromRoot)
            finished = landed and landed.occupied and landed.root == step.toRoot and landed.id == step.id and landed.amount == step.amount
                and source and source.amount == before.amount - step.amount
        elseif step.kind == "stack" then
            local total = combinedTotal(step)
            if total ~= before.total then
                if options.onAbort then options.onAbort(index) end
                return "failed", "stack total changed for " .. step.id
            end
            local source = Core.rootState(step.from, step.fromRoot)
            finished = not (source and source.occupied and source.root == step.fromRoot and source.id == step.id and source.amount == before.amount)
        else
            finished = placed(step)
        end
        if finished then
            index, sentAt = index + 1, nil
            if guest then readyAt = now + GUEST_SETTLE_SECONDS end
            if options.onStep then options.onStep(index - 1, #steps) end
        elseif now - sentAt > limit then
            if step.optional or options.onRefused then
                if options.onRefused then options.onRefused(step) end
                print(string.format("[MiseryStorage] refused %s -> %s@%d, skipped\n", step.id, Core.containerName(step.to), step.toRoot))
                index, sentAt, skipped = index + 1, nil, skipped + 1
                if guest then readyAt = now + GUEST_SETTLE_SECONDS end
            else
                if options.onAbort then options.onAbort(index) end
                local landed = Core.rootState(step.to, step.toRoot) or {}
                return "failed", string.format("move not confirmed at step %d (%s -> %s@%d%s, found %s@%s)", index, step.id,
                    Core.containerName(step.to), step.toRoot, step.rotated and " rotated" or "", tostring(landed.id), tostring(landed.root))
            end
        end
        return "running"
    end
end

return Jobs
