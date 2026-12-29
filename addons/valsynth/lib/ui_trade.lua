-- The window that buys or lists one item: fill it in, review, confirm.
local imgui = require('imgui')
local ahdb = require('lib.ah')
local profit = require('lib.profit')
local trade = require('lib.trade')

local M = {}

local function text(s) imgui.TextUnformatted(s) end

local form
local focus = false -- bring the window to the front on the next frame

-- What it sold for lately, to start the fields with.
local function recent(app, id, stack)
    local h = app.ah_history[id]
    local s = h and ahdb.summary(h[stack and 'stack' or 'one'], os.time())
    return s and s.price or 0
end

local function defaults(app)
    local price = recent(app, form.item, form.stack[1])
    form.bid[1], form.max[1], form.price[1] = price, price, price
    form.plan, form.why = nil, nil
end

-- kind is 'buy' or 'sell'.
function M.open(app, kind, id)
    local stacks = app.stack_of(id) > 1
    form = { kind = kind, item = id, stack = { false }, count = { 1 }, bid = { 0 }, max = { 0 }, price = { 0 },
        stacks = stacks }
    -- Start with the size that has a price, singles first.
    if stacks and recent(app, id, false) == 0 and recent(app, id, true) > 0 then form.stack[1] = true end
    defaults(app)
    focus = true
end

local function number(label, value, width)
    imgui.SetNextItemWidth(width or 140)
    if imgui.InputInt(label, value) then form.plan, form.why = nil, nil end
end

local function make_plan(app)
    local id, stack = form.item, form.stack[1]
    if form.kind == 'buy' then
        return trade.plan_buy(id, app.name_of(id), stack, form.count[1], form.bid[1], form.max[1])
    end
    if not app.can_auction(id) then return nil, 'this item cannot be sold at the auction house' end
    return trade.plan_sell(id, app.name_of(id), stack, form.count[1], form.price[1], app.stack_of(id))
end

-- A note when an NPC is the better deal.
local function npc_note(app, plan)
    local size = plan.stack and app.stack_of(plan.item) or 1
    if plan.kind == 'buy' then
        local price, source = profit.buy(app.item_info, {}, plan.item)
        if source == 'NPC' and plan.max > price * size then
            return ('An NPC sells these for about %d gil.'):format(price * size)
        end
    else
        local value = profit.sell(app.item_info, {}, plan.item)
        if value and value * size > plan.price then
            return ('An NPC pays about %d gil for this, more than your price.'):format(math.floor(value * size))
        end
    end
end

local function draw_confirm(app, plan)
    local what = ('%d x %s (%s)'):format(plan.count, plan.name, plan.stack and 'stack' or 'single')
    local label
    if plan.kind == 'buy' then
        text(('Buy up to %s: first bid %d, never more than %d each.'):format(what, plan.bid, plan.max))
        text(('At most %d gil in all. You pay what you bid, even if it was listed for less.'):format(plan.total))
        label = ('Confirm: spend up to %d gil##trade'):format(plan.total)
    else
        text(('List %s at %d gil each.'):format(what, plan.price))
        text(('Listing fees: %d gil each, at most %d gil in all. Fees are not returned.'):format(plan.fee,
            plan.total))
        label = ('Confirm: list, fees up to %d gil##trade'):format(plan.total)
    end
    local note = npc_note(app, plan)
    if note then text(note) end
    if imgui.Button(label) then
        local ok, why = app.confirm_trade(plan)
        if ok then
            form = nil
        else
            form.why = why
        end
        return
    end
    imgui.SameLine()
    if imgui.Button('Cancel##trade') then form.plan = nil end
end

local function draw_body(app)
    local trader = app.trader
    if trader.active then
        text('Auction house: ' .. trader.status)
        if imgui.Button('Stop##trade') then trader:stop('you pressed Stop') end
    elseif form then
        text(('%s %s at the auction house'):format(form.kind == 'buy' and 'Buy' or 'Sell',
            app.name_of(form.item)))
        local at, why = trader:at_ah()
        if not at then text('To do this, ' .. why .. '.') end
        if trader.late then
            text(trader.status)
            if imgui.Button('Clear##trade') then trader:clear() end
        end
        if form.stacks and imgui.Checkbox('Whole stacks##trade', form.stack) then defaults(app) end
        number(form.kind == 'buy' and 'How many to buy##trade' or 'How many to list##trade', form.count, 100)
        if form.kind == 'buy' then
            number('First bid each##trade', form.bid)
            number('Highest price each##trade', form.max)
        else
            number('Price each##trade', form.price)
        end
        local sold = recent(app, form.item, form.stack[1])
        text(sold > 0 and ('Recent sales: about %d gil.'):format(sold)
            or 'No recent sales known; get the AH history to see some.')
        if form.why then text('Not yet: ' .. form.why .. '.') end
        if form.plan then
            draw_confirm(app, form.plan)
        else
            if imgui.Button('Review##trade') then
                local plan, problem = make_plan(app)
                problem = problem or trader:blocked(plan)
                form.plan, form.why = not problem and plan or nil, problem
            end
            imgui.SameLine()
            if imgui.Button('Close##trade') then form = nil end
        end
    else
        text('Auction house: ' .. trader.status)
        if imgui.Button('Clear##trade') then trader:clear() end
    end
end

-- A window of its own, so it is in front of you wherever the Buy or Sell button was.
function M.draw(app)
    local trader = app.trader
    if not form and not trader.status then return end
    if focus then
        imgui.SetNextWindowFocus()
        focus = false
    end
    local open = { true }
    if imgui.Begin('ValSynth: auction house##vstrade', open, ImGuiWindowFlags_AlwaysAutoResize) then
        draw_body(app)
    end
    imgui.End()
    -- Closing it does not stop a purchase that is running; the window comes back until it ends.
    if not open[1] and not trader.active then
        form = nil
        trader:clear()
    end
end

return M
