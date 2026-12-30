-- What a synth costs and earns. No game API calls in here.
-- One price of your own per item (prices.lua), used for buying and selling, goes over the DSP ones.
-- market, when given, adds auction house prices: market.buy(id) and market.sell(id) -> price, info.
-- market.owned(id), when given, is how many you hold: those cost only what an NPC would pay you.
local recipedb = require('lib.recipedb')

local M = {}

-- The lines of data/prices.txt: id;stacksize;npc_sell;shop_price;shop_kind;shop_where;guild_price;ah_category
function M.load(lines)
    local data = {}
    if not lines then return data end
    for line in lines do
        local id, stack, sell, shop, kind, where, guild, ah =
            line:match('^(%d+);(%d+);(%d+);(%d+);([^;]*);([^;]*);(%d+);?(%d*)')
        if id then
            data[tonumber(id)] = { stack = tonumber(stack), sell = tonumber(sell), shop = tonumber(shop),
                fame = kind == 'f', where = where, guild = tonumber(guild),
                ah = tonumber(ah) or 0 }
        end
    end
    return data
end

-- Lay the player's own item data over the shipped table. Same columns as data/prices.txt; an empty or
-- missing column keeps the shipped value. Returns the lines that could not be read.
function M.override(data, lines)
    local bad = {}
    if not lines then return bad end
    local keys = { 'stack', 'sell', 'shop', 'fame', 'where', 'guild', 'ah' }
    for line in lines do
        line = line:gsub('^\239\187\191', ''):gsub('%s+$', '')
        if line ~= '' and line:sub(1, 1) ~= '#' then
            local cols = {}
            for col in (line .. ';'):gmatch('([^;]*);') do cols[#cols + 1] = col:match('^%s*(.-)%s*$') end
            local id, set, ok = cols[1]:match('^%d+$') and tonumber(cols[1]), {}, #cols > 1 and #cols <= 8
            for i, key in ipairs(keys) do
                local v = cols[i + 1]
                if v and v ~= '' then
                    if key == 'fame' then set.fame = v == 'f'
                    elseif key == 'where' then set.where = v
                    elseif v:match('^%d+$') then set[key] = tonumber(v)
                    else ok = false end
                end
            end
            if id and ok then
                local item = data[id] or { stack = 1, sell = 0, shop = 0, fame = false, where = '', guild = 0, ah = 0 }
                for key, v in pairs(set) do item[key] = v end
                data[id] = item
            else
                bad[#bad + 1] = line
            end
        end
    end
    return bad
end

-- What one costs you and where from: 'yours', 'cluster', 'NPC', 'guild', 'AH', 'AH cluster' or 'owned'.
-- nil when there is no price for it. An AH price also returns what it was worked out from.
function M.buy(data, prices, id, market, need)
    if prices[id] then return prices[id], 'yours' end
    local cluster = recipedb.cluster_of(id)
    if cluster and prices[cluster] then return prices[cluster] / recipedb.PER_CLUSTER, 'cluster' end
    local price, source, info
    local e = data[id]
    if e then
        if e.shop > 0 then price, source = e.shop, 'NPC' end
        if e.guild > 0 and (not price or e.guild < price) then price, source = e.guild, 'guild' end
    end
    if market then
        local ah, from = market.buy(id)
        if ah and (not price or ah < price) then price, source, info = ah, 'AH', from end
        if cluster then
            ah, from = market.buy(cluster)
            if ah and (not price or ah / recipedb.PER_CLUSTER < price) then
                price, source, info = ah / recipedb.PER_CLUSTER, 'AH cluster', from
            end
        end
    end
    if market and market.owned and market.owned(id) >= (need or 1) then
        local resale = e and e.sell or 0
        if not price or resale < price then price, source, info = resale, 'owned' end
    end
    return price, source, info
end

-- What one is worth when sold: your price, else the better of an NPC and the auction house.
-- nil when it cannot be sold.
function M.sell(data, prices, id, market)
    if prices[id] then return prices[id], 'yours' end
    local value, source, info
    local e = data[id]
    if e and e.sell > 0 then value, source = e.sell, 'NPC' end
    if market then
        local ah, from = market.sell(id)
        if ah and (not value or ah > value) then value, source, info = ah, 'AH', from end
    end
    return value, source, info
end

-- Average gil for one attempt. chances: from odds.chances.
-- An ingredient nobody sells is costed at what you could sell it for (listed in estimated);
-- one with no value at all counts as free (listed in unknown).
function M.synth(data, prices, recipe, chances, market)
    local out = { cost = 0, revenue = 0, estimated = {}, unknown = {}, unsold = {} }
    local seen = {}
    local function note(list, id)
        if not seen[id] then
            seen[id] = true
            list[#list + 1] = id
        end
    end
    local needs = recipedb.needs(recipe)
    local function price_in(id)
        local price = M.buy(data, prices, id, market, needs[id])
        if price then return price end
        price = M.sell(data, prices, id, market)
        note(price and out.estimated or out.unknown, id)
        return price or 0
    end
    -- The crystal always goes; ingredients survive a break unless the loss roll takes them.
    local used = chances.success / 100 + chances.breaks / 100 * chances.loss / 100
    out.cost = price_in(recipe.crystal)
    for _, id in ipairs(recipe.ingredients) do out.cost = out.cost + price_in(id) * used end
    for tier, percent in ipairs({ chances.nq, chances.hq1, chances.hq2, chances.hq3 }) do
        local id = recipe.results[tier]
        local value, source = M.sell(data, prices, id, market)
        if value then
            -- Some of the income counts on a buyer at the auction house.
            if source == 'AH' and percent > 0 then out.ah = true end
            out.revenue = out.revenue + percent / 100 * recipe.qty[tier] * value
        elseif percent > 0 then
            note(out.unsold, id)
        end
    end
    out.profit = out.revenue - out.cost
    local result = data[recipe.results[1]]
    out.stack = result and result.stack or 1
    -- The synths that fill one stack of the normal result.
    out.stack_synths = math.ceil(out.stack / recipe.qty[1])
    out.stack_profit = out.profit * out.stack_synths
    return out
end

-- Gil paid for each whole skill level; negative when the synths pay for themselves.
function M.per_level(profit, gain)
    if gain > 0 then return -profit / gain end
end

return M
