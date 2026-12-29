-- Buying and selling on the auction house, one confirmed batch at a time.
--
-- Nothing is sent until a plan made by :plan_buy or :plan_sell is handed to
-- :start, which the window only does from its Confirm button. A batch never
-- bids above the plan's highest price, never pays a higher listing fee than
-- the plan showed, sends one request and waits for the answer before the
-- next, and stops for good on anything unexpected. An unanswered request is
-- never sent again. A bid or listing can still be answered after the batch has
-- given up, so that answer is still counted, and no new batch starts until it
-- comes or you clear it.
--
-- Request (0x04E) and reply (0x04C) layouts are from the server's handler
-- (packet_system.cpp, SmallPacket0x04E). Offsets count from the 4 byte header.

local ahdb = require('lib.ah')

local M = {}

M.SPACING = 3         -- seconds between requests
M.TIMEOUT = 15        -- seconds to wait for a reply
M.LIST_WAIT = 2       -- seconds for your listings to arrive after the list reply
M.LIST_RETRY = 6      -- the server answers the list request once every 5 seconds
M.LIST_TRIES = 3
M.SLOTS = 7           -- listings one character may have
M.MAX_BUY = 99        -- purchases in one batch
M.MAX_PRICE = 999999999
M.BIDS = 5            -- most bids for one purchase, lowest first
M.RANGE = 6           -- yalms from where you opened the auction house

local ASK, LIST, OPEN, SLOT, LOT, BID = 0x04, 0x05, 0x02, 0x0C, 0x0B, 0x0E

local function u16(data, off)
    local a, b = data:byte(off + 1, off + 2)
    return (a or 0) + (b or 0) * 256
end

local function u32(data, off)
    return u16(data, off) + u16(data, off + 2) * 65536
end

local function byte(data, off) return data:byte(off + 1) or 0 end

local function request(action, slot)
    local b = {}
    for i = 1, 60 do b[i] = 0 end
    b[1], b[2] = 0x4E, 0x1E
    b[0x04 + 1], b[0x05 + 1] = action, slot or 0
    return b
end

local function put(b, off, value, size)
    for i = 0, size - 1 do
        b[off + i + 1] = value % 256
        value = math.floor(value / 256)
    end
end

-- The quantity byte is 1 for a single item and 0 for a stack.
function M.buy_packet(slot, price, item, stack)
    local b = request(BID, slot)
    put(b, 0x08, price, 4)
    put(b, 0x0C, item, 2)
    put(b, 0x10, stack and 0 or 1, 1)
    return b
end

function M.ask_packet(price, inv, item, stack)
    local b = request(ASK)
    put(b, 0x08, price, 4)
    put(b, 0x0C, inv, 1)
    put(b, 0x0E, item, 2)
    put(b, 0x10, stack and 0 or 1, 1)
    return b
end

function M.lot_packet(slot, price, inv, stack)
    local b = request(LOT, slot)
    put(b, 0x08, price, 4)
    put(b, 0x0C, inv, 1)
    put(b, 0x10, stack and 0 or 1, 1)
    return b
end

function M.list_packet() return request(LIST) end

local Trader = {}
Trader.__index = Trader

-- env: send(bytes), now(), say(text), gil(), free_slots(), position() -> x, y,
-- zone(), idle(), find(item, count, exact) -> inventory slot,
-- holds(slot, item, count, exact)
function M.trader(env)
    return setmetatable({ env = env, active = false, status = nil, menu = nil }, Trader)
end

-- The game told the client that the auction house menu is open.
function Trader:menu_opened()
    local x, y = self.env.position()
    self.menu = { zone = self.env.zone(), x = x, y = y }
end

function Trader:at_ah()
    local menu = self.menu
    if not menu or menu.zone ~= self.env.zone() then
        return false, 'open the auction house menu first'
    end
    local x, y = self.env.position()
    if math.abs(x - menu.x) > M.RANGE or math.abs(y - menu.y) > M.RANGE then
        return false, 'you walked away from the auction house; open its menu again'
    end
    return true
end

local function whole(value, low, high)
    return type(value) == 'number' and value == math.floor(value) and value >= low and value <= high
end

function M.plan_buy(item, name, stack, count, bid, max)
    if not whole(count, 1, M.MAX_BUY) then return nil, ('buy from 1 to %d at a time'):format(M.MAX_BUY) end
    if not whole(max, 1, M.MAX_PRICE) then return nil, 'set the highest price you will pay' end
    if not whole(bid, 1, M.MAX_PRICE) then bid = max end
    if bid > max then return nil, 'the first bid is above your highest price' end
    return { kind = 'buy', item = item, name = name, stack = stack, count = count,
        bid = bid, max = max, total = count * max }
end

function M.plan_sell(item, name, stack, count, price, size)
    if not whole(count, 1, M.SLOTS) then return nil, ('list from 1 to %d at a time'):format(M.SLOTS) end
    if not whole(price, 1, M.MAX_PRICE) then return nil, 'set a selling price' end
    if stack and size < 2 then return nil, 'this item does not stack' end
    local fee = ahdb.fee(price, stack)
    return { kind = 'sell', item = item, name = name, stack = stack, count = count,
        price = price, size = stack and size or 1, fee = fee, total = fee * count }
end

-- Why the plan cannot start now, or nil.
function Trader:blocked(plan)
    local env = self.env
    if self.active then return 'a batch is already running' end
    if self.late then
        return 'the last request has no answer yet; check your inventory and sales status, then press Clear'
    end
    local ok, why = self:at_ah()
    if not ok then return why end
    if not env.idle() then return 'you are busy' end
    if plan.kind == 'buy' then
        if env.gil() < plan.bid then return 'not enough gil' end
        if env.free_slots() < 1 then return 'your inventory is full' end
    else
        if not env.find(plan.item, plan.size, plan.stack) then
            return plan.stack and 'no full stack in your inventory' or 'none in your inventory'
        end
        if env.gil() < plan.fee then return 'not enough gil for the listing fee' end
    end
    return nil
end

function Trader:start(plan)
    local why = self:blocked(plan)
    if why then return false, why end
    self.plan, self.active, self.done, self.spent = plan, true, 0, 0
    self.zone = self.env.zone()
    self.x, self.y = self.env.position()
    self.waiting, self.next_at = nil, self.env.now()
    self.price = plan.bid
    self.listed, self.slots, self.tries = nil, {}, 0
    self.status = plan.kind == 'buy' and 'Buying...' or 'Reading your listings...'
    return true
end

function Trader:summary()
    local plan = self.plan
    local what = plan.kind == 'buy' and 'Bought' or 'Listed'
    local money = plan.kind == 'buy' and 'spent' or 'fees'
    return ('%s %d of %d %s%s, %s %d gil'):format(what, self.done, plan.count, plan.name,
        plan.stack and ' (stack)' or '', money, self.spent)
end

function Trader:stop(reason)
    if not self.active then return end
    -- A bid or a listing that is on its way can still go through.
    local what = self.waiting and self.waiting.what
    if what == 'bid' or what == 'lot' then self.late = { what = what, price = self.price } end
    self.active, self.waiting = false, nil
    self.status = self:summary() .. (reason and ('. Stopped: ' .. reason) or '.')
    if self.late then
        self.status = self.status .. (' The last %s may still go through.'):format(what == 'bid' and 'bid' or 'listing')
    end
    self.env.say(self.status)
end

-- Forget the result shown, and any answer still owed.
function Trader:clear()
    self.status, self.late = nil, nil
end

local function is_bid_reply(data, item, price)
    return byte(data, 0x04) == BID and u16(data, 0x0C) == item and u32(data, 0x08) == price
end

-- The answer to a request the batch had stopped waiting for.
local function late_reply(self, data)
    local late, result = self.late, byte(data, 0x06)
    if late.what == 'bid' then
        if not is_bid_reply(data, self.plan.item, late.price) then return end
    elseif byte(data, 0x04) ~= LOT then
        return
    end
    self.late = nil
    local note = 'it did not go through'
    if result == 1 then
        self.done = self.done + 1
        self.spent = self.spent + (late.what == 'bid' and late.price or self.fee)
        note = 'it did go through'
    end
    self.status = ('%s. The answer came late: %s.'):format(self:summary(), note)
    self.env.say(self.status)
end

local function send(self, what, bytes)
    local now = self.env.now()
    self.waiting = { what = what, at = now }
    self.env.send(bytes)
end

local function next_request(self)
    self.waiting = nil
    self.next_at = self.env.now() + M.SPACING
    if self.done >= self.plan.count then self:stop(nil) end
end

-- Call every frame.
function Trader:tick()
    if not self.active then return end
    local env, plan = self.env, self.plan
    local now = env.now()
    if env.zone() ~= self.zone then return self:stop('you changed zones') end
    local x, y = env.position()
    if math.abs(x - self.x) > 1 or math.abs(y - self.y) > 1 then return self:stop('you moved') end

    local waiting = self.waiting
    if waiting then
        if waiting.what == 'list' and waiting.answered then
            if now - waiting.answered < M.LIST_WAIT then return end
            local listed = 0
            for _ in pairs(self.slots) do listed = listed + 1 end
            self.listed, self.waiting = listed, nil
            self.next_at = now
            if listed >= M.SLOTS then return self:stop('all your listing slots are in use') end
            self.status = 'Selling...'
        elseif now - waiting.at > M.TIMEOUT then
            return self:stop('no reply from the server (try closing the auction menu)')
        end
        return
    end
    if now < self.next_at then return end
    if not env.idle() then return self:stop('you are busy') end

    if plan.kind == 'buy' then
        if env.free_slots() < 1 then return self:stop('your inventory is full') end
        if env.gil() < self.price then return self:stop('not enough gil') end
        send(self, 'bid', M.buy_packet(0x07, self.price, plan.item, plan.stack))
    elseif not self.listed then
        self.tries = self.tries + 1
        self.slots = {}
        send(self, 'list', M.list_packet())
    else
        if self.listed >= M.SLOTS then return self:stop('all your listing slots are in use') end
        local inv = env.find(plan.item, plan.size, plan.stack)
        if not inv then
            return self:stop(plan.stack and 'no more full stacks' or 'no more in your inventory')
        end
        if env.gil() < plan.fee then return self:stop('not enough gil for the listing fee') end
        self.inv = inv
        send(self, 'ask', M.ask_packet(plan.price, inv, plan.item, plan.stack))
    end
end

-- Give it every incoming 0x04C.
function Trader:receive(data)
    if #data < 0x11 then return end
    local action, result = byte(data, 0x04), byte(data, 0x06)
    if action == OPEN then
        if result == 1 then self:menu_opened() end
        return
    end
    if not self.active then
        if self.late then late_reply(self, data) end
        return
    end
    local plan, waiting = self.plan, self.waiting

    if action == SLOT and plan.kind == 'sell' and not self.listed then
        if byte(data, 0x14) ~= 0 and byte(data, 0x05) < M.SLOTS then self.slots[byte(data, 0x05)] = true end
        return
    end
    if not waiting then return end

    if action == BID and waiting.what == 'bid' then
        -- Someone else's reply (a bid you placed by hand) does not match.
        if not is_bid_reply(data, plan.item, self.price) then return end
        self.waiting = nil -- answered, so nothing is owed if this stops the batch
        if result == 0x01 then
            self.done, self.spent = self.done + 1, self.spent + self.price
            self.status = self:summary()
            next_request(self)
        elseif result == 0xC5 then
            if self.price >= plan.max then
                return self:stop(('nothing listed at %d gil or less'):format(plan.max))
            end
            local step = math.max(1, math.ceil((plan.max - plan.bid) / (M.BIDS - 1)))
            self.price = math.min(plan.max, self.price + step)
            self.status = ('No sale; bidding %d...'):format(self.price)
            next_request(self)
        else
            self:stop('the server cannot sell you this (full inventory, or a rare item you own)')
        end
    elseif action == LIST and waiting.what == 'list' then
        if result == 1 then
            waiting.answered = self.env.now()
        elseif self.tries >= M.LIST_TRIES then
            self:stop('the server would not send your listings')
        else
            self.waiting = nil
            self.next_at = self.env.now() + M.LIST_RETRY
        end
    elseif action == ASK and waiting.what == 'ask' then
        if result ~= 1 or byte(data, 0x07) ~= 2 then return self:stop('the server refused the item') end
        if u16(data, 0x0E) ~= plan.item or byte(data, 0x0C) ~= self.inv
            or byte(data, 0x10) ~= (plan.stack and 0 or 1) then
            return
        end
        local fee = u32(data, 0x08)
        if fee > plan.fee then
            return self:stop(('the listing fee is %d gil, more than the %d shown'):format(fee, plan.fee))
        end
        if self.env.gil() < fee then return self:stop('not enough gil for the listing fee') end
        -- The server lists whatever is in the slot, so look again.
        if not self.env.holds(self.inv, plan.item, plan.size, plan.stack) then
            return self:stop('your inventory changed')
        end
        self.fee = fee
        send(self, 'lot', M.lot_packet(self.listed, plan.price, self.inv, plan.stack))
    elseif action == LOT and waiting.what == 'lot' then
        self.waiting = nil
        if result ~= 1 then return self:stop('the server did not list the item') end
        self.done, self.spent = self.done + 1, self.spent + self.fee
        self.listed = self.listed + 1
        self.status = self:summary()
        next_request(self)
    end
end

return M
