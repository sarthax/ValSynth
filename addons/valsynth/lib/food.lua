-- Keeps the chosen crafting food up, with the Kupo Masque to double how long it lasts: put the
-- masque on, wait out its use delay, eat, use the masque, take it off. No game API calls in here.
--
-- env: now(), idle(), has_buff(), buff_timer(), count(id), name_of(id), has_masque(), head(),
--      wear_masque(), head_back(), command(text), say(text)
local boosts = require('lib.boosts')

local M = {}
M.__index = M

local MASQUE_DELAY = 10   -- the masque's use delay is 8 seconds
local MASQUE_REUSE = 1800
local ACTION = 4          -- seconds to let an item use finish
local TRIES = 3

function M.new(env, options)
    return setmetatable({ env = env, options = options, stage = nil, at = 0, tries = 0, used_at = nil }, M)
end

function M:reset() self.stage, self.tries = nil, 0 end

local function go(self, stage)
    self.stage, self.at, self.tries = stage, self.env.now(), 0
end

local function item_command(self, id)
    self.env.command(('/item "%s" <me>'):format(self.env.name_of(id)))
end

-- True when the masque can be put to use now.
local function masque_wanted(self)
    return self.options.use_masque and self.env.has_masque()
        and (not self.used_at or self.env.now() - self.used_at >= MASQUE_REUSE)
end

local function finish(self, message)
    local env = self.env
    if message then env.say(message) end
    env.head_back()
    go(self, 'settle')
end

-- nil when crafting may go on; otherwise what is being done, and true if it cannot be done.
function M:tick()
    local env, o = self.env, self.options
    local food = boosts.food(o.food)
    if not food then self:reset(); return nil end
    local waited = env.now() - self.at
    if not self.stage then
        if env.has_buff() then return nil end
        if env.count(food.id) == 0 then return 'no ' .. food.name .. ' left', true end
        if not env.idle() then return 'to eat ' .. food.name end
        if masque_wanted(self) then
            env.wear_masque()
            go(self, 'masque')
        else
            go(self, 'eat')
            self.at = env.now() - ACTION
        end
        return 'eating ' .. food.name
    end
    if self.stage == 'masque' then
        if env.head() ~= boosts.KUPO_MASQUE then
            if waited < 3 then return 'putting on the Kupo Masque' end
            if self.tries >= TRIES then
                env.say('Could not equip the Kupo Masque; eating without it.')
                go(self, 'eat')
                self.at = env.now() - ACTION
                return 'eating ' .. food.name
            end
            env.wear_masque()
            self.tries, self.at = self.tries + 1, env.now()
            return 'putting on the Kupo Masque'
        end
        if waited < MASQUE_DELAY then return 'for the Kupo Masque to be ready' end
        go(self, 'eat')
        self.at = env.now() - ACTION
        return 'eating ' .. food.name
    end
    if self.stage == 'eat' then
        if env.has_buff() then
            if env.head() == boosts.KUPO_MASQUE and self.options.use_masque then
                go(self, 'use')
                return 'using the Kupo Masque'
            end
            finish(self)
            return 'eating ' .. food.name
        end
        if waited < ACTION then return 'eating ' .. food.name end
        if self.tries >= TRIES then
            finish(self)
            self.stage = nil
            return 'could not eat ' .. food.name, true
        end
        if env.idle() then
            item_command(self, food.id)
            self.tries, self.at = self.tries + 1, env.now()
        end
        return 'eating ' .. food.name
    end
    if self.stage == 'use' then
        local timer = env.buff_timer()
        if self.before and timer and timer > self.before then
            self.before, self.used_at = nil, env.now()
            finish(self, 'Kupo Masque used; the food will last twice as long.')
            return 'using the Kupo Masque'
        end
        if waited < ACTION then return 'using the Kupo Masque' end
        if self.tries >= TRIES then
            self.before = nil
            finish(self, 'Could not confirm the Kupo Masque worked (its 30 minute recast may still be running).')
            return 'using the Kupo Masque'
        end
        if env.idle() then
            self.before = self.before or timer
            item_command(self, boosts.KUPO_MASQUE)
            self.tries, self.at = self.tries + 1, env.now()
        end
        return 'using the Kupo Masque'
    end
    -- settle: let the last action finish before the synth.
    if waited < ACTION then return 'finishing eating' end
    self.stage = nil
    return nil
end

return M
