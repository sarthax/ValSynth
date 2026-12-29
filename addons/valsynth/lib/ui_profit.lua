-- The Profit tab: what you can craft to make money, what each recipe costs and earns, and the
-- cheapest way to skill up.
local imgui = require('imgui')
local recipedb = require('lib.recipedb')
local odds = require('lib.odds')
local skillup = require('lib.skillup')
local boosts = require('lib.boosts')
local profit = require('lib.profit')
local ahdb = require('lib.ah')
local trade_ui = require('lib.ui_trade')
local money_of = require('lib.money')

local M = {}

local function text(s) imgui.TextUnformatted(s) end

local mode, craft_filter, category_filter, sort_by = { 0 }, { 0 }, { 0 }, { 0 }
local search, server = { '' }, nil
local materials_only, complete_only, use_ah = { false }, { true }, { true }
local use_owned, few_sales, include_unable = { true }, { false }, { false }
local max_listed = { 2 }
local fast, fast_rate = { true }, { 3 }
local TOP = 10 -- recipes whose items "fetch for the list" asks about
local rows, hidden, key, at = {}, {}, nil, 0
local categories, category_items, categories_of = {}, nil, nil

local mode_items = 'Money makers\0Cheapest skill-up\0'
local sort_items = 'Most profit\0Sells fastest\0Least listed\0'
local craft_items = 'All crafts\0' .. table.concat(recipedb.crafts, '\0') .. '\0'

-- Crystals are never sold by NPCs, so they do not count as a gap on their own.
local function incomplete(money)
    for _, list in ipairs({ money.unknown, money.estimated }) do
        for _, id in ipairs(list) do
            if id < 4096 or id > 4103 then return true end
        end
    end
    return false
end

local function gil(v)
    return ('%d'):format(v < 0 and -math.floor(-v + 0.5) or math.floor(v + 0.5))
end

local function nothing() end

-- The prices the boxes call for. any: count an item that has sold even once.
local function market(app, any)
    local min = (any or few_sales[1]) and 1 or nil
    return {
        buy = use_ah[1] and app.market.buy or nothing,
        sell = use_ah[1] and function (id) return app.market.sell(id, min) end or nothing,
        owned = use_owned[1] and app.total_supply or nil,
    }
end

-- Sales of an item, singles and stacks together: how many are known and how many a week.
local function velocity(app, id)
    local n, rate = 0, 0
    local h = app.ah_history[id]
    for _, size in ipairs({ 'one', 'stack' }) do
        local s = h and ahdb.summary(h[size], os.time())
        if s then n, rate = n + s.n, rate + s.rate end
    end
    return n, rate
end

-- Selling quickly enough that how many are listed does not matter.
local function fast_mover(app, id)
    if not fast[1] then return false end
    local _, rate = velocity(app, id)
    return rate >= math.max(1, fast_rate[1])
end

local function wanted(app, id)
    local n = app.scan:listed(id)
    return n ~= nil and (n <= max_listed[1] or fast_mover(app, id))
end

-- Traded on the auction house, but its sales have not been asked for yet.
local function unchecked(app, id)
    local e = app.item_info[id]
    return use_ah[1] and e ~= nil and (e.ah or 0) > 0 and app.ah_history[id] == nil
end

local function unchecked_materials(app, r)
    local cluster = recipedb.cluster_of(r.crystal)
    if unchecked(app, r.crystal) and (not cluster or unchecked(app, cluster)) then return true end
    for _, id in ipairs(r.ingredients) do
        if unchecked(app, id) then return true end
    end
    return false
end

-- A material nobody is selling and no NPC sells.
local function unobtainable(app, id)
    if app.scan:listed(id) ~= 0 then return false end
    local e = app.item_info[id]
    if e and (e.shop > 0 or e.guild > 0) then return false end
    return not (use_owned[1] and app.total_supply(id) > 0)
end

local function missing_materials(app, r)
    local cluster = recipedb.cluster_of(r.crystal)
    if unobtainable(app, r.crystal) and (not cluster or unobtainable(app, cluster)) then return true end
    for _, id in ipairs(r.ingredients) do
        if unobtainable(app, id) then return true end
    end
    return false
end

-- Everything a recipe buys and sells, each once. Crystals are also traded as clusters.
local function items_of(recipes)
    local out, seen = {}, {}
    local function add(id)
        if id and id > 0 and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    for _, r in ipairs(recipes) do
        add(r.crystal)
        add(recipedb.cluster_of(r.crystal))
        for _, id in ipairs(r.ingredients) do add(id) end
        for _, id in ipairs(r.results) do add(id) end
    end
    return out
end

-- The chances with your skill, gear, food and ring option; day, moon and facing are left out.
local function chancer(app)
    local skills = {}
    for i = 1, 8 do skills[i] = app.skill_of(i) end
    local food = boosts.food(app.options.food)
    local gear = {}
    return function (r)
        -- Gear only depends on which crafts a recipe uses, so work it out once for each set.
        local set, rings = {}, {}
        for i = 1, 8 do
            set[i] = r.skills[i] > 0 and '1' or '0'
            rings[i] = app.options.anti_hq_rings and r.skills[i] > 0
        end
        set = table.concat(set)
        gear[set] = gear[set] or app.gear_bonus(r)
        return odds.chances(r, { skill = skills, bonus = gear[set], rings = rings,
            success = food and food.success })
    end, skills, food
end

local function usable(app, r)
    return not r.level_unknown and (r.keyitem == 0 or app.has_keyitem(r.keyitem))
        and not (r.desynth and app.options.hide_desynth)
end

local function matching(app, text)
    return money_of.matches(app.db.list, app.item_info, { craft = craft_filter[1],
        category = categories[category_filter[1]] or 0, text = text, name_of = app.name_of,
        usable = function (r) return usable(app, r) end })
end

local function has_materials(app, r)
    return not materials_only[1] or recipedb.craftable(r, app.total_supply, app.options.use_hq_crystal) > 0
end

local function skill_ups(app)
    local chances, skills, food = chancer(app)
    local craft, mk = craft_filter[1], market(app)
    local out = {}
    if craft == 0 then return out end
    local level = skills[craft]
    for _, r in ipairs(matching(app, search[1])) do
        local diff = r.skills[craft] - level
        if diff > 0 and diff <= 15 and not r.desynth and has_materials(app, r) then
            local c = chances(r)
            local gain = c.ok and skillup.gain(diff, level, c.success / 100, food and food.skillup) or 0
            if gain > 0 then
                local money = profit.synth(app.item_info, app.prices, r, c, mk)
                if not (complete_only[1] and incomplete(money)) then
                    out[#out + 1] = { recipe = r, level = recipedb.level(r), money = money,
                        per_level = profit.per_level(money.profit, gain) }
                end
            end
        end
    end
    table.sort(out, function (a, b)
        if a.per_level ~= b.per_level then return a.per_level < b.per_level end
        return a.recipe.id < b.recipe.id
    end)
    return out
end

-- Recipes that earn something: what they make is scarce or sells fast, and has sold for more than it costs to
-- make. A search shows every recipe by that name, earning or not.
local function money_makers(app)
    local chances = chancer(app)
    local mk, searching = market(app), search[1] ~= ''
    local out = {}
    local left = { loss = 0, stocked = 0, unscanned = 0, unsold = 0, few = 0, gap = 0, skill = 0, unchecked = 0 }
    local function consider(r)
        local id = r.results[1]
        local listed = app.scan:listed(id)
        local value, source = profit.sell(app.item_info, app.prices, id, mk)
        if not searching then
            if source ~= 'NPC' then
                -- Only the auction house is worth more than an NPC, and only if it is not full.
                if not listed then left.unscanned = left.unscanned + 1 return end
                if listed > max_listed[1] and not fast_mover(app, id) then
                    local why = fast[1] and unchecked(app, id) and 'unchecked' or 'stocked'
                    left[why] = left[why] + 1
                    return
                end
            end
            if not value then
                local why = unchecked(app, id) and 'unchecked' or velocity(app, id) > 0 and 'few' or 'unsold'
                left[why] = left[why] + 1
                return
            end
        end
        local c = chances(r)
        if not c.ok and not (searching or include_unable[1]) then left.skill = left.skill + 1 return end
        if not has_materials(app, r) then return end
        local money = profit.synth(app.item_info, app.prices, r, c, mk)
        if not searching then
            if complete_only[1] and incomplete(money) then
                local why = unchecked_materials(app, r) and 'unchecked' or 'gap'
                left[why] = left[why] + 1
                return
            end
            if money.profit <= 0 then
                -- Worth no more than the NPC price only as far as anyone has looked.
                local why = source == 'NPC' and unchecked(app, id) and 'unchecked' or 'loss'
                left[why] = left[why] + 1
                return
            end
        end
        local sales, rate = velocity(app, id)
        out[#out + 1] = { recipe = r, level = recipedb.level(r), money = money, listed = listed,
            sales = sales, rate = rate, able = c.ok, missing = missing_materials(app, r),
            unchecked = unchecked(app, id) }
    end
    for _, r in ipairs(matching(app, search[1])) do consider(r) end
    local order = sort_by[1]
    table.sort(out, function (a, b)
        if order == 1 and a.rate ~= b.rate then return a.rate > b.rate end
        if order == 2 and (a.listed or 1e9) ~= (b.listed or 1e9) then return (a.listed or 1e9) < (b.listed or 1e9) end
        if a.money.profit ~= b.money.profit then return a.money.profit > b.money.profit end
        return a.recipe.id < b.recipe.id
    end)
    return out, left
end

local function scan(app)
    local recipes, chances = {}, chancer(app)
    -- Everything the filters match is looked up, so the boxes can change without another scan;
    -- what you can make and could sell is asked first.
    recipes = matching(app, search[1])
    local function listed(id) return app.scan:listed(id) end
    local data, fresh = app.item_info, app.history_fresh
    local function scarce(id) return (listed(id) or 1e9) <= max_listed[1] end
    local ok, why = app.start_scan(money_of.scan_categories(recipes, data), {
        results = function ()
            return money_of.results_to_check(recipes, data, listed, function (r)
                return (scarce(r.results[1]) and 0 or 2) + (chances(r).ok and 0 or 1)
            end, fresh)
        end,
        materials = function ()
            return money_of.materials(recipes, data, function (id)
                return app.prices[id] ~= nil or velocity(app, id) > 0
            end, fresh, function (r) return chances(r).ok and wanted(app, r.results[1]) end)
        end,
    })
    if not ok then app.say(why) end
end

local function ago(t)
    local days = math.floor(math.max(0, os.time() - t) / 86400)
    return days == 0 and 'today' or days .. 'd ago'
end

local function ah_note(info)
    return ('AH %s %s, %d sale(s), last %s'):format(info.stack and 'stack' or 'single', gil(info.listing), info.n,
        ago(info.last))
end

local function listed_note(app, id)
    local n, s = app.scan:listed(id)
    if not n then return '' end
    return (' [listed: %d single, %d stack]'):format(s.one, s.stack)
end

local function buy_line(app, id, need)
    local price, source, info = profit.buy(app.item_info, app.prices, id, market(app), need)
    if not price then return 'no price' .. listed_note(app, id) end
    local e = app.item_info[id]
    local note = source
    if source == 'NPC' and e.where ~= '' then
        note = 'NPC: ' .. e.where .. (e.fame and '; more with low fame' or '')
    elseif source == 'guild' then
        note = 'guild, when restocked'
    elseif source == 'owned' then
        note = 'you have them; this is what an NPC would pay you'
    elseif source == 'AH' then
        note = ah_note(info)
    elseif source == 'AH cluster' then
        note = 'cluster, ' .. ah_note(info)
    end
    return ('%s (%s)'):format(gil(price), note) .. listed_note(app, id)
end

local function sell_line(app, id)
    local value, source, info = profit.sell(app.item_info, app.prices, id, market(app))
    if not value then return 'no NPC buys it' .. listed_note(app, id) end
    if source == 'AH' then return ('%s after fee (%s)'):format(gil(value), ah_note(info)) .. listed_note(app, id) end
    return ('%s (%s)'):format(gil(value), source) .. listed_note(app, id)
end

-- The buttons that ask the auction house for its sale history.
local function draw_fetch(app, selected, shown)
    local left = app.ah_left()
    if left > 0 then
        text(('Asking the auction house... %d request(s) left.'):format(left))
        imgui.SameLine()
        if imgui.SmallButton('Stop##ah') then app.ah_stop() end
        return
    end
    local listed = {}
    for n = 1, math.min(#shown, TOP) do listed[n] = shown[n].recipe end
    if #listed > 0 and imgui.Button(('Get AH history: top %d listed'):format(#listed)) then
        app.ah_fetch(items_of(listed))
    end
    if selected then
        if #listed > 0 then imgui.SameLine() end
        if imgui.Button('Get AH history: this recipe') then app.ah_fetch(items_of({ selected })) end
    end
end

local function price_input(app, id)
    local v = { app.prices[id] or 0 }
    imgui.SetNextItemWidth(120)
    if imgui.InputInt('my price##p' .. id, v) then app.set_price(id, v[1]) end
end

local function trade_button(app, kind, id)
    imgui.SameLine()
    if imgui.SmallButton('Buy on AH##t' .. id) then trade_ui.open(app, kind, id) end
end

local function draw_prices(app, r)
    local chances = chancer(app)
    local c = chances(r)
    local money = profit.synth(app.item_info, app.prices, r, c, market(app))
    text(('Per synth: costs %s, sells for %s, profit %s gil. Success %.0f%%.'):format(gil(money.cost),
        gil(money.revenue), gil(money.profit), c.success))
    text(('Per stack of the normal result (%d synths): %s gil.'):format(money.stack_synths, gil(money.stack_profit)))
    if #money.unknown > 0 then text('Some ingredients have no price and count as free: set them below.') end
    if #money.estimated > 0 then text('Some ingredients have no buying price and count at their sale value.') end
    if money.ah then text('(AH) The income counts on someone buying at the auction house.') end

    text('Buy')
    local used, shown = recipedb.needs(r), {}
    local function ingredient(id, n)
        text(('  %d x %s: %s each'):format(n, app.name_of(id), buy_line(app, id, n)))
        price_input(app, id)
        trade_button(app, 'buy', id)
    end
    ingredient(r.crystal, 1)
    local cluster = recipedb.cluster_of(r.crystal)
    if cluster then
        text('  or ' .. app.name_of(cluster) .. ' (12 crystals)')
        trade_button(app, 'buy', cluster)
    end
    for _, id in ipairs(r.ingredients) do
        if not shown[id] then
            shown[id] = true
            ingredient(id, used[id])
        end
    end
    text('Sell')
    local listed = {}
    for i, percent in ipairs({ c.nq, c.hq1, c.hq2, c.hq3 }) do
        local id = r.results[i]
        text(('  %s %.1f%%: %d x %s: %s each'):format(({ 'NQ', 'HQ1', 'HQ2', 'HQ3' })[i], percent,
            r.qty[i], app.name_of(id), sell_line(app, id)))
        -- One box per item: tiers that share an item share its price.
        if not listed[id] then
            listed[id] = true
            if not shown[id] then
                price_input(app, id)
                imgui.SameLine()
            end
            if imgui.SmallButton('Sell on AH##t' .. id) then trade_ui.open(app, 'sell', id) end
        end
    end
end

local function box(label, value)
    imgui.Checkbox(label, value)
end

local function draw_filters(app)
    imgui.SetNextItemWidth(170)
    imgui.Combo('Show##profit', mode, mode_items)
    imgui.SameLine()
    imgui.SetNextItemWidth(140)
    imgui.Combo('Craft##profit', craft_filter, craft_items)
    if categories_of ~= app.db then
        categories_of, categories = app.db, money_of.result_categories(app.db.list, app.item_info)
        local names = {}
        for i, c in ipairs(categories) do names[i] = money_of.CATEGORIES[c] end
        category_items = 'All categories\0' .. table.concat(names, '\0') .. '\0'
    end
    imgui.SetNextItemWidth(200)
    imgui.Combo('AH category##profit', category_filter, category_items)
    imgui.SameLine()
    imgui.SetNextItemWidth(200)
    imgui.InputText('Search##profit', search, 64)
    box('Only what I have materials for (any bag)##profit', materials_only)
    box('Only recipes with every ingredient priced (crystals aside)', complete_only)
    box('Use AH history (selling needs ' .. ahdb.MIN_SELL_SALES .. ' sales in 90 days)', use_ah)
    box('Materials I already have cost what an NPC would pay for them##profit', use_owned)
    if mode[1] == 0 then
        box('Also trust items with only 1 or 2 sales (less sure)##profit', few_sales)
        box('Also show recipes above my skill##profit', include_unable)
        box('Fast sellers count however many are listed##profit', fast)
        imgui.SetNextItemWidth(100)
        imgui.InputInt('Fast means at least this many sales a week##profit', fast_rate)
        imgui.SetNextItemWidth(100)
        imgui.InputInt('Scarce means at most this many listed##profit', max_listed)
        imgui.SameLine()
        imgui.SetNextItemWidth(150)
        imgui.Combo('Sort##profit', sort_by, sort_items)
    end
end

local function draw_scan(app)
    local status = app.scan:status()
    if app.scan:busy() then
        text(status)
        imgui.SameLine()
        if imgui.SmallButton('Stop##scan') then app.scan:stop('you stopped it') end
        return
    end
    if imgui.Button('Scan the auction house##scan') then scan(app) end
    if app.scan.scanned_at then
        imgui.SameLine()
        text(('stock counted %d min ago'):format(math.floor((os.clock() - app.scan.scanned_at) / 60)))
    end
    if status then text(status) end
    local host, source = app.search_server()
    server = server or { host }
    imgui.SetNextItemWidth(200)
    if imgui.InputText('search server##profit', server, 64) then
        app.options.search_server = server[1]
        app.save_options()
    end
    imgui.SameLine()
    if server[1] == '' then text(('(blank: %s is used, %s)'):format(host, source))
    elseif server[1] == host then text('(' .. source .. ')') end
end

local function row_line(app, row)
    local r, money = row.recipe, row.money
    local line = ('%d  %s - '):format(row.level, app.name_of(r.results[1]))
    if row.per_level then
        line = line .. ('%s gil per level (per synth %s)'):format(gil(row.per_level), gil(money.profit))
    else
        line = line .. ('profit %s, per stack %s (cost %s)'):format(gil(money.profit), gil(money.stack_profit),
            gil(money.cost))
        if row.listed then line = line .. (', %d listed'):format(row.listed) end
        if row.sales > 0 then line = line .. (', %.1f sold/week'):format(row.rate) end
        if not row.able then line = line .. ' (need skill)' end
        if row.missing then line = line .. ' (a material is not listed)' end
        if row.unchecked then line = line .. ' (no sale history yet: scan)' end
    end
    if money.ah then line = line .. ' (AH)' end
    if incomplete(money) then line = line .. ' ~' end
    return line
end

local function left_out(left)
    local parts = {}
    for _, p in ipairs({ { 'loss', 'lose gil' }, { 'stocked', 'are well stocked' },
        { 'unsold', 'have no known sale' }, { 'few', 'have only 1 or 2 sales' },
        { 'gap', 'have an ingredient with no price' }, { 'skill', 'are above your skill' },
        { 'unscanned', 'are not scanned' },
        { 'unchecked', 'still need sale history (scan again)' } }) do
        if (left[p[1]] or 0) > 0 then parts[#parts + 1] = left[p[1]] .. ' ' .. p[2] end
    end
    if #parts > 0 then return 'Left out: ' .. table.concat(parts, ', ') .. '.' end
end

-- Returns the recipe now selected, and whether it has anything to show.
-- A row short enough for the left half of the window; the full line shows under the mouse.
local function short_line(app, row)
    local r = row.recipe
    local name = app.name_of(r.results[1])
    if row.per_level then return ('%d  %s  %s gil per level'):format(row.level, name, gil(row.per_level)) end
    local mark = row.able == false and ' (need skill)' or ''
    if (row.sales or 0) > 0 then mark = (', %.1f sold/week'):format(row.rate) .. mark end
    if row.listed then mark = (', %d listed'):format(row.listed) .. mark end
    return ('%d  %s: profit %s (%s per stack)%s'):format(row.level, name, gil(row.money.profit),
        gil(row.money.stack_profit), mark)
end

local function tooltip(line)
    if imgui.IsItemHovered() then imgui.SetTooltip((line:gsub('%%', '%%%%'))) end
end

-- detail(recipe) draws the picked recipe in the right half.
function M.draw(app, selected, detail)
    text('Scan to find what is scarce or selling fast on the auction house and sells for more than it costs to make.')
    text('The server says how many are listed, not the asking price; prices come from recent sales.')
    text('"my price" goes over all prices. ~ marks a gap.')
    draw_filters(app)
    if mode[1] == 0 then draw_scan(app) end

    local now = table.concat({ mode[1], craft_filter[1], category_filter[1], sort_by[1], search[1], max_listed[1],
        tostring(materials_only[1]), tostring(complete_only[1]), tostring(use_ah[1]), tostring(use_owned[1]),
        tostring(few_sales[1]), tostring(include_unable[1]), tostring(fast[1]), fast_rate[1], app.scan.version,
        app.options.food, tostring(app.options.anti_hq_rings), tostring(app.options.hide_desynth),
        app.price_version }, '/')
    if now ~= key or os.clock() > at + 5 then
        key, at = now, os.clock()
        if mode[1] == 1 then rows, hidden = skill_ups(app), {} else rows, hidden = money_makers(app) end
    end

    draw_fetch(app, selected, mode[1] == 1 and rows or {})
    local note = left_out(hidden)
    if note then text(note) end
    local split = imgui.BeginTable('profitsplit', 2, bit.bor(ImGuiTableFlags_Borders, ImGuiTableFlags_Resizable))
    if split then
        imgui.TableSetupColumn('Results', ImGuiTableColumnFlags_WidthStretch, 0.5)
        imgui.TableSetupColumn('Recipe', ImGuiTableColumnFlags_WidthStretch, 0.5)
        imgui.TableNextRow()
        imgui.TableNextColumn()
    end
    if mode[1] == 1 and craft_filter[1] == 0 then
        text('Pick a craft to see its cheapest skill-ups.')
    elseif #rows == 0 then
        if mode[1] == 1 then text('Nothing to show. Try unticking a box above.')
        elseif search[1] ~= '' then text('No recipe by that name with these filters.')
        elseif not app.scan.scanned_at then text('Press "Scan the auction house" to look for money makers.')
        else text('Nothing earns gil with these filters.') end
    else
        text(('%d recipe(s), best first%s.'):format(#rows, #rows > 100 and ', showing 100' or ''))
        imgui.BeginChild('profitrows', { 0, 360 }, true)
        for n, row in ipairs(rows) do
            if n > 100 then break end
            local r = row.recipe
            local line = row_line(app, row)
            if imgui.Selectable(short_line(app, row) .. '##pr' .. r.id, selected == r) then selected = r end
            tooltip(line)
        end
        imgui.EndChild()
    end
    if split then imgui.TableNextColumn() end
    if selected then
        imgui.BeginChild('profitside', { 0, 388 }, false)
        imgui.PushTextWrapPos(0)
        detail(selected)
        imgui.Separator()
        draw_prices(app, selected)
        imgui.PopTextWrapPos()
        imgui.EndChild()
    else
        text('Pick a recipe on the left.')
    end
    if split then imgui.EndTable() end
    return selected
end

return M
