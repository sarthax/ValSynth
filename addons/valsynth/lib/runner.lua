-- The crafting loop. It sends one synth at a time and stops on anything unexpected.
--
-- env: now(), inventory() -> { {index, id, count, flags}, ... }, free_slots(), send(bytes),
--      command(text), has_keyitem(id), skill_of(craft), position() -> x, y, status(), zone(), say(text),
--      day_wait(recipe) -> nil if the chosen day and moon are now, else what is being waited for,
--      face_wait(recipe) -> nil if facing the chosen way, else what to do,
--      gear_wait(recipe) -> nil if the gear the synth calls for is on, else what is being done and
--      whether it can never succeed, stopped(reason) (optional) once crafting has stopped
local packet = require('lib.packet')
local recipedb = require('lib.recipedb')

local M = {}
local Runner = {}
Runner.__index = Runner

M.TIMEOUT = 45      -- seconds without a result before giving up (never resends blind)
M.MIN_INTERVAL = 11 -- DSP refuses a new synth within 10 seconds of the last one
M.MOVE_LIMIT = 0.5
M.CLUSTER_WAIT = 8   -- seconds for a used cluster to turn into crystals before looking again
M.CLUSTER_SETTLE = 4 -- and for the item use to finish before the synth

function M.new(env, options)
    return setmetatable({ env = env, options = options, active = false, remaining = 0, done = 0 }, Runner)
end

local function counts(inventory)
    local n = {}
    for _, it in ipairs(inventory) do
        if it.flags == 0 then n[it.id] = (n[it.id] or 0) + it.count end
    end
    return n
end

-- Opens a cluster when the crystals have run out. True while there is something to wait for (or
-- crafting has just been stopped), so no synth goes out on this tick.
function Runner:open_cluster(now)
    local env, recipe = self.env, self.recipe
    local inventory = env.inventory()
    local have, needs = counts(inventory), recipedb.needs(recipe)
    local crystal = recipe.crystal
    local cluster = recipedb.cluster_of(crystal)
    local opening = self.opening
    if (have[crystal] or 0) > (needs[crystal] or 0) then
        if not opening then return false end
        self.opening = nil
        self.next_at = math.max(self.next_at, now + M.CLUSTER_SETTLE)
        return true
    end
    -- A cluster the recipe itself uses is not spare.
    if not opening and (not self.options.use_clusters or not cluster
        or (have[cluster] or 0) <= (needs[cluster] or 0)) then
        return false
    end
    local name = env.name_of(cluster)
    if opening then
        if now - opening.at < M.CLUSTER_WAIT then return true end
        -- Never use a second one unless the first is plainly still there.
        if (have[cluster] or 0) < opening.had then
            self:stop('no crystals came out of the ' .. name)
            return true
        end
        if opening.tries >= 3 then
            self:stop('could not use the ' .. name)
            return true
        end
    end
    -- Don't open one for a synth that is short of something else.
    for id, n in pairs(needs) do
        if (have[id] or 0) < n then
            self:stop('out of ' .. env.name_of(id))
            return true
        end
    end
    -- The crystals take a slot and the result needs another, unless this empties the cluster's own.
    local last = false
    for _, it in ipairs(inventory) do
        if it.id == cluster and it.flags == 0 then
            last = it.count == 1
            break
        end
    end
    if env.free_slots() < (last and 1 or 2) then
        self:stop('your inventory is too full to open a ' .. name)
        return true
    end
    env.say(('Using a %s for more crystals.'):format(name))
    env.command(('/item "%s" <me>'):format(name))
    self.opening = { at = now, had = have[cluster], tries = (opening and opening.tries or 0) + 1 }
    return true
end

-- Pick inventory slots for one synth. Returns crystal id, crystal slot, ingredient slots; or nil, reason.
function M.allocate(recipe, inventory, use_hq_crystal, name_of)
    local used = {}
    local function take(id)
        for _, it in ipairs(inventory) do
            if it.id == id and it.flags == 0 and it.count - (used[it.index] or 0) > 0 then
                used[it.index] = (used[it.index] or 0) + 1
                return it.index
            end
        end
    end
    local crystal = recipe.crystal
    local cslot = take(crystal)
    if not cslot and use_hq_crystal then
        crystal = recipe.hqcrystal
        cslot = take(crystal)
    end
    if not cslot then return nil, 'out of ' .. name_of(recipe.crystal) end
    local slots = {}
    for i, id in ipairs(recipe.ingredients) do
        slots[i] = take(id)
        if not slots[i] then return nil, 'out of ' .. name_of(id) end
    end
    return crystal, cslot, slots
end

function Runner:stop(reason)
    if not self.active then return end
    self.active = false
    self.waiting = false
    self.env.say(('Stopped after %d synth(s): %s'):format(self.done, reason))
    if self.env.stopped then self.env.stopped(reason) end
end

function Runner:start(recipe, count)
    local env = self.env
    if self.active then return false, 'already crafting; /vs stop first' end
    if self.check_failed then
        return false, 'the check byte did not match your own client; see /vs check'
    end
    count = math.max(1, math.min(math.floor(count or 1), 999))
    if recipe.keyitem ~= 0 and not env.has_keyitem(recipe.keyitem) then
        return false, 'you do not have the required key item'
    end
    if not recipedb.odds(recipe, env.skill_of).ok then
        return false, 'your skill is more than 15 levels below this recipe'
    end
    self.recipe, self.remaining, self.done = recipe, count, 0
    self.active, self.waiting, self.holding = true, false, nil
    self.opening = nil
    self.x, self.y = env.position()
    self.zone = env.zone()
    self.next_at = math.max(env.now(), (self.sent_at or -1000) + M.MIN_INTERVAL)
    return true
end

function Runner:moved()
    local x, y = self.env.position()
    return math.abs(x - self.x) > M.MOVE_LIMIT or math.abs(y - self.y) > M.MOVE_LIMIT
end

-- Call every frame. Returns the attempt that was sent, if any.
function Runner:tick()
    if not self.active then return nil end
    local env = self.env
    local now = env.now()
    if env.zone() ~= self.zone then return self:stop('you changed zones') end
    if self.holding ~= 'facing' and self.options.stop_on_move and self:moved() then return self:stop('you moved') end
    if self.waiting then
        if now - self.sent_at > M.TIMEOUT then self:stop('no result from the server') end
        return nil
    end
    local wait, holding = env.day_wait(self.recipe), 'time'
    if not wait then
        local fatal
        wait, fatal = env.gear_wait(self.recipe)
        holding = 'gear'
        -- Never craft without the rings that were asked for: an HQ cannot be undone.
        if fatal then return self:stop(wait) end
    end
    if not wait then
        wait, holding = env.face_wait(self.recipe), 'facing'
    end
    if wait then
        if self.holding ~= holding then env.say('Waiting: ' .. wait .. '. Stay at the keyboard; /vs stop cancels.') end
        self.holding = holding
        -- Turning can shift you a step, so movement is allowed while only the facing is wrong.
        if holding == 'facing' then self.x, self.y = env.position() end
        return nil
    end
    if self.holding then
        self.holding = nil
        self.next_at = math.max(self.next_at, now)
        env.say('Conditions are right, starting.')
    end
    if now < self.next_at then return nil end
    if env.status() ~= 0 then
        if now - self.next_at > 15 then return self:stop('your character is not idle') end
        return nil
    end
    if self:open_cluster(now) then return nil end
    if env.free_slots() < 1 then return self:stop('your inventory is full') end
    local crystal, cslot, slots = M.allocate(self.recipe, env.inventory(), self.options.use_hq_crystal, env.name_of)
    if not crystal then return self:stop(cslot) end
    local bytes = packet.build_synth(crystal, cslot, self.recipe.ingredients, slots)
    self.sent_at, self.sent_bytes, self.waiting = now, bytes, true
    env.send(bytes)
    return { recipe = self.recipe, crystal = crystal, items = self.recipe.ingredients, key = self.recipe.key }
end

-- A synth started by someone else also counts for the server's cooldown.
function Runner:note_synth()
    self.sent_at, self.sent_bytes = self.env.now(), nil
end

-- True when an outgoing packet is the one this runner just sent.
function Runner:is_own(data)
    if not self.sent_bytes or self.env.now() - self.sent_at > 3 then return false end
    for i = 5, #self.sent_bytes do
        if data:byte(i) ~= self.sent_bytes[i] then return false end
    end
    return true
end

-- result: the 0x06F result byte.
function Runner:on_result(result)
    if not self.active or not self.waiting then return end
    self.waiting = false
    if result ~= 0 and result ~= 1 then
        local why = { [2] = 'the synth was interrupted', [3] = 'the server does not know this recipe',
                      [4] = 'the synth was cancelled', [5] = 'the server refused the crystal',
                      [6] = 'your skill is too low', [7] = 'you already hold that rare item' }
        return self:stop(why[result] or ('the server answered with code ' .. result))
    end
    self.done = self.done + 1
    self.remaining = self.remaining - 1
    if self.remaining <= 0 then return self:stop('finished') end
    if result == 1 and self.options.stop_on_break then return self:stop('the synth broke') end
    self.next_at = math.max(self.env.now() + self.options.delay, self.sent_at + M.MIN_INTERVAL)
end

return M
