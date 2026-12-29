-- "Scan the auction house": stock counts for whole categories, then the sale history of what the
-- recipes make (scarce first), then of what those are made from. It only reads. No game API calls in here.
local M = {}

M.PAUSE = 0.5         -- between categories
M.BATCH = 100         -- most items one press asks the history of, for results and for materials
M.FRESH = 12 * 3600   -- history this new is not asked for again

local Scan = {}
Scan.__index = Scan

-- env: now() (seconds, for pauses), open(category) -> search query, fetch(ids), left() -> history
-- requests still waiting, halt() stops them, say(text)
-- stock[item] = { one, stack, category }
function M.new(env)
    return setmetatable({ env = env, stock = {}, version = 0 }, Scan)
end

function Scan:busy() return self.phase ~= nil end

function Scan:status()
    if self.phase == 'stock' then
        return ('Counting what is listed: category %d of %d.'):format(self.at, #self.categories)
    elseif self.phase then
        local what = self.phase == 'results' and 'things you could sell' or 'their materials'
        return ('Getting sale history of %s: %d request(s) left.'):format(what, self.env.left())
    end
    return self.said
end

-- plan: results() and materials(), each the item ids to ask the history of.
function Scan:start(categories, plan)
    if #categories == 0 then
        self.said = 'No auction house category to scan with these filters.'
        return
    end
    self.plan = plan
    self.categories, self.at, self.phase, self.query, self.next_at = categories, 1, 'stock', nil, 0
    self.said, self.more = nil, false
end

function Scan:stop(why)
    if not self.phase then return end
    if self.query then self.query:close() end
    if why and self.phase ~= 'stock' then self.env.halt() end
    self.phase, self.query = nil, nil
    self.said = why and ('Scan stopped: ' .. why .. '.') or 'Scan finished.'
    if not why and self.more then self.said = self.said .. ' There is more to check: scan again.' end
    self.env.say(self.said)
end

-- The first M.BATCH of the ids; the rest are left for the next scan.
function Scan:ask(ids)
    local out = {}
    for i = 1, math.min(#ids, M.BATCH) do out[i] = ids[i] end
    if #ids > #out then self.more = true end
    if #out > 0 then self.env.fetch(out) end
end

function Scan:tick()
    if not self.phase then return end
    local now = self.env.now()
    if self.phase == 'stock' then
        local category = self.categories[self.at]
        if not self.query then
            if now < self.next_at then return end
            self.query = self.env.open(category)
        end
        if not self.query:tick(now) then return end
        local q = self.query
        self.query = nil
        if q.error then return self:stop(q.error) end
        for _, item in ipairs(q.items) do
            self.stock[item.id] = { one = item.one, stack = item.stack or 0, category = category }
        end
        self.version, self.next_at = self.version + 1, now + M.PAUSE
        self.at = self.at + 1
        if self.at > #self.categories then
            self.scanned_at = now
            self.phase = 'results'
            self:ask(self.plan.results())
        end
    elseif self.env.left() == 0 then
        if self.phase == 'results' then
            self.phase = 'materials'
            self:ask(self.plan.materials())
        else
            self:stop()
        end
    end
end

-- How many are listed, singles and stacks together; nil when not scanned.
function Scan:listed(id)
    local s = self.stock[id]
    if s then return s.one + s.stack, s end
end

return M
