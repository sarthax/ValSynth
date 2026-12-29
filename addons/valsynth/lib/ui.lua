-- The ImGui window: recipe lookup and crafting, statistics, options.
local imgui = require('imgui')
local recipedb = require('lib.recipedb')
local links = require('lib.links')
local learn = require('lib.learn')
local chain = require('lib.chain')
local queue = require('lib.queue')
local stats = require('lib.stats')
local icons = require('lib.icons')
local vana = require('lib.vana')
local boosts = require('lib.boosts')
local skillup = require('lib.skillup')
local guide = require('lib.guide')
local plan_ui = require('lib.ui_plan')
local profit_ui = require('lib.ui_profit')
local trade_ui = require('lib.ui_trade')

local M = {}

-- Unformatted, so a % in the text is shown as it is.
local function text(s) imgui.TextUnformatted(s) end

M.open = { true }
local search = { '' }
local level_min, level_max = { 0 }, { 0 }
local have, within, only_favorites = { false }, { false }, { false }
local craft_filter, search_by = { 0 }, { 0 }
local count = { 1 }
local selected, selected_stat = nil, nil
local results, total, refresh_at, db_seen = {}, 0, 0, nil

local craft_items = 'All crafts\0' .. table.concat(recipedb.crafts, '\0') .. '\0'
local by_keys = { 'any', 'result', 'ingredient' }
local facings = { 'any', 'best' }
for _, name in ipairs(recipedb.FACINGS) do facings[#facings + 1] = name end
local facing_items = 'Any way\0Crystal\'s element (fewer breaks)\0' .. table.concat(recipedb.FACINGS, '\0') .. '\0'
local goals = { 'any', 'hq', 'safe' }
for _, name in ipairs(vana.DAYS) do goals[#goals + 1] = name end
local goal_items = 'Any day\0Best HQ days\0Fewest breaks days\0' .. table.concat(vana.DAYS, '\0') .. '\0'

local function label_of(app, r)
    local name = app.name_of(r.results[1])
    if r.qty[1] > 1 then name = name .. ' x' .. r.qty[1] end
    if r.desynth then name = '[Desynth] ' .. name end
    return name
end
M.label_of = label_of

-- Draws the icon, if there is one, and stays on the same line.
local function icon(id, size)
    icons.draw(imgui, id, size)
end

local function item_line(id, size, s)
    icon(id, size)
    text(s)
end

local function wiki_title(app, id)
    return links.title(app.name_of(id), app.log_name_of(id))
end

-- Small "wiki" and "db" buttons after an item's line.
local back, show_recipe = {}, nil

-- The recipe to jump to for a crafted ingredient: one you have the skill for, else the first.
local function maker_of(app, id)
    local makers = chain.makers(app.db, id)
    for _, r in ipairs(makers) do
        if recipedb.odds(r, app.skill_of).ok then return r end
    end
    return makers[1]
end

local function item_links(app, id, from)
    local maker = from and maker_of(app, id)
    if maker and maker ~= from then
        imgui.SameLine()
        if imgui.SmallButton('make##' .. id) then
            back[#back + 1] = from.id
            show_recipe = maker
        end
    end
    imgui.SameLine()
    if imgui.SmallButton('wiki##' .. id) then app.open_url(links.bgwiki(wiki_title(app, id))) end
    imgui.SameLine()
    if imgui.SmallButton('db##' .. id) then app.open_url(links.item(id)) end
end

-- Shown only when something needed is in another bag.
local function fetch_button(app, wants, label)
    if #app.fetchable(wants) > 0 and not app.runner.active and not app.chain and imgui.Button(label) then
        app.fetch(wants)
    end
end

local function refresh(app)
    local filter = {
        text = search[1], by = by_keys[search_by[1] + 1], craft = craft_filter[1],
        min = level_min[1], max = level_max[1], have = have[1], within = within[1],
        use_hq_crystal = app.options.use_hq_crystal,
        hide_desynth = app.options.hide_desynth, favorites = app.favorites, only_favorites = only_favorites[1],
    }
    results, total = recipedb.search(app.db, filter, app, 200)
    refresh_at = 0
end

-- A drop-down that stores one of values in the named option.
local function choose(app, label, key, values, items)
    local index = 0
    for i, value in ipairs(values) do
        if value == app.options[key] then index = i - 1 end
    end
    local choice = { index }
    imgui.SetNextItemWidth(170)
    if imgui.Combo(label, choice, items) then
        app.options[key] = values[choice[1] + 1]
        app.save_options()
    end
end

-- A checkbox for an on/off option; true when it was just changed.
local function check(app, label, key)
    local v = { app.options[key] }
    if imgui.Checkbox(label, v) then
        app.options[key] = v[1]
        app.save_options()
        return true
    end
    return false
end

local function draw_rings(app)
    check(app, 'Wear anti-HQ rings (NQ only)', 'anti_hq_rings')
    check(app, 'Wear skill gear (aprons, torques, specs)', 'craft_gear')
    check(app, 'Put my own gear back when crafting stops', 'restore_rings')
end

-- The day, moon and facing controls, shared by the recipe view and the Options tab.
local function draw_day(app)
    choose(app, 'Craft on', 'day_goal', goals, goal_items)
end

local function draw_moon(app)
    choose(app, 'Moon', 'moon_goal', { 'any', 'hq', 'safe' }, 'Any moon\0Near new (HQ)\0Near full (fewer breaks)\0')
    if app.options.moon_goal ~= 'any' then
        local limit = { app.options.moon_limit }
        imgui.SetNextItemWidth(170)
        if imgui.InputInt('Within % of it', limit) then
            app.options.moon_limit = math.max(5, math.min(limit[1], 50))
            app.save_options()
        end
    end
end

local function draw_face(app)
    choose(app, 'Face', 'facing_goal', facings, facing_items)
    check(app, 'Turn me automatically', 'auto_turn')
end

-- A section that opens when clicked, so its title says what is set.
local function section(title, id)
    return imgui.CollapsingHeader(title .. '###' .. id)
end

local goal_names = { any = 'any day', hq = 'best HQ days', safe = 'fewest breaks days' }
local moon_names = { any = 'any moon', hq = 'near new moon', safe = 'near full moon' }
local face_names = { any = 'face any way', best = "face the crystal's element" }

local function timing_title(app)
    local o = app.options
    return ('Timing: %s, %s, %s'):format(goal_names[o.day_goal] or o.day_goal, moon_names[o.moon_goal] or o.moon_goal,
        face_names[o.facing_goal] or ('face ' .. o.facing_goal))
end

local function gear_title(app)
    local o, on = app.options, {}
    if o.anti_hq_rings then on[#on + 1] = 'anti-HQ rings' end
    if o.craft_gear then on[#on + 1] = 'skill gear' end
    if o.restore_rings then on[#on + 1] = 'restore mine' end
    return 'Gear: ' .. (#on > 0 and table.concat(on, ', ') or 'left as it is')
end

local function draw_timing(app, r)
    local seconds, name, moon = app.next_time(r)
    -- Waiting is worth seeing even with the section closed.
    if not seconds then
        text('That day never falls in that moon.')
    elseif seconds > 0 then
        text(('Next: %s, moon %d%% in %s'):format(name, moon, vana.duration(seconds)))
    end
    local wanted = app.wanted_facing(r)
    if wanted and wanted ~= app.facing() and not app.options.auto_turn then text('Turn to ' .. wanted .. ' first.') end
    if not section(timing_title(app), 'timing') then return end
    draw_day(app)
    local days = { hq = {}, safe = {} }
    for day, day_name in ipairs(vana.DAYS) do
        local effect = recipedb.day_effect(r, day - 1)
        if effect then table.insert(days[effect], day_name) end
    end
    text('HQ days: ' .. table.concat(days.hq, ', '))
    text('Fewer breaks: ' .. table.concat(days.safe, ', '))
    draw_moon(app)
    draw_face(app)
    text(('You face %s. Fewer breaks: %s'):format(app.facing() or '?', recipedb.best_facing(r) or '?'))
end

local function draw_gear(app, r)
    if section(gear_title(app), 'gear') then draw_rings(app) end
    local rings, gear = app.wanted_gear(r)
    local names = {}
    for _, id in ipairs(rings) do names[#names + 1] = app.name_of(id) end
    for _, slot in ipairs(app.gear_slots) do
        if gear[slot] then names[#names + 1] = app.name_of(gear[slot]) end
    end
    if #names > 0 then text('Will wear: ' .. table.concat(names, ', ')) end
    if app.options.anti_hq_rings and #rings == 0 then
        text('You have no anti-HQ ring for this recipe; it will not craft.')
    end
end

-- What the recipe takes and what it gives.
local function draw_materials(app, r)
    item_line(r.crystal, 20, ('%s  (%s)'):format(app.name_of(r.crystal), app.have_text(r.crystal)))
    item_links(app, r.crystal)
    local used, shown = recipedb.needs(r), {}
    for _, id in ipairs(r.ingredients) do
        if not shown[id] then
            shown[id] = true
            item_line(id, 20, ('%d x %s  (%s)'):format(used[id], app.name_of(id), app.have_text(id)))
            item_links(app, id, r)
        end
    end
    imgui.Separator()
    for i, tier in ipairs({ 'NQ', 'HQ1', 'HQ2', 'HQ3' }) do
        item_line(r.results[i], 20, ('%s: %s x%d'):format(tier, app.name_of(r.results[i]), r.qty[i]))
    end
end

-- How many, the buttons that start it, and the settings it runs with.
local function draw_craft(app, r)
    text(('You can make this %d time(s).'):format(recipedb.craftable(r, app.supply_of, app.options.use_hq_crystal)))
    imgui.SetNextItemWidth(90)
    imgui.InputInt('Count', count)
    count[1] = math.max(1, math.min(count[1], 999))
    if not app.crafting() then
        if imgui.Button('Craft') then app.craft(r, count[1]) end
        imgui.SameLine()
    end
    if imgui.Button('Add to queue') then app.queue_add(r, count[1]) end
    if not r.desynth then
        imgui.SameLine()
        if imgui.Button('Set as chain') then M.set_chain(r) end
    end
    local wants = { [r.crystal] = count[1] }
    for id, n in pairs(recipedb.needs(r)) do wants[id] = (wants[id] or 0) + n * count[1] end
    fetch_button(app, wants, ('Fetch materials for %d with Bellhop'):format(count[1]))
    draw_timing(app, r)
    draw_gear(app, r)
end

-- narrow: everything in one column, for a pane that is already half the window.
local function draw_detail(app, r, narrow)
    if #back > 0 then
        local previous = app.db.by_id[back[#back]]
        if previous and imgui.Button('Back to ' .. label_of(app, previous)) then
            table.remove(back)
            show_recipe = previous
        end
    end
    item_line(r.results[1], 32, label_of(app, r))
    if not narrow then imgui.SameLine() end
    if imgui.Button(app.favorites[r.id] and 'Remove favorite' or 'Add favorite') then
        app.toggle_favorite(r)
        refresh_at, db_seen = 0, nil
    end
    imgui.SameLine()
    if imgui.Button('BG Wiki') then app.open_url(links.bgwiki(wiki_title(app, r.results[1]))) end
    imgui.SameLine()
    if imgui.Button('FFXIclopedia') then app.open_url(links.fandom(wiki_title(app, r.results[1]))) end
    -- Recipes learned here have our own numbers, which the database does not know.
    if r.id < learn.first_id then
        imgui.SameLine()
        if imgui.Button('Valhalla DB') then app.open_url(links.synth(r.id)) end
    end
    local needs = {}
    for i = 1, 8 do
        if r.skills[i] > 0 then
            needs[#needs + 1] = ('%s %s (you %d)'):format(recipedb.crafts[i],
                r.level_unknown and '?' or r.skills[i], app.skill_of(i))
        end
    end
    text(table.concat(needs, ', '))
    if r.keyitem ~= 0 then
        text(app.has_keyitem(r.keyitem) and 'Key item: you have it' or 'Key item: MISSING')
    end
    local odds = recipedb.odds(r, app.skill_of)
    if r.level_unknown then
        text('Learned from a synth: the skill level it needs is not known.')
    elseif r.desynth and odds.ok then
        text('Desynthesis: no success estimate.')
    elseif odds.ok then
        local hq = app.options.anti_hq_rings and 0 or odds.hq
        text(('Success about %.0f%%, HQ about %.1f%% (before gear, day, moon, facing: see Odds)'):format(odds.success, hq))
    else
        text('More than 15 levels above you: the server will refuse it.')
    end
    if not narrow and imgui.BeginTable('detail', 2, ImGuiTableFlags_Borders) then
        imgui.TableNextRow()
        imgui.TableNextColumn()
        draw_materials(app, r)
        imgui.TableNextColumn()
        imgui.PushTextWrapPos(0)
        draw_craft(app, r)
        imgui.PopTextWrapPos()
        imgui.EndTable()
    else
        imgui.Separator()
        draw_materials(app, r)
        imgui.Separator()
        draw_craft(app, r)
    end
end

local chain_target, chain_choices, chain_count = nil, {}, { 1 }
local chain_view, chain_at = nil, 0

function M.set_chain(recipe)
    chain_target, chain_choices, chain_view = recipe, {}, nil
end

-- The plan is worked out again once a second, or as soon as you change something.
local function chain_plan(app, want)
    if not chain_view or chain_view.want ~= want or os.clock() > chain_at + 1 then
        local ctx, hq = app.chain_ctx(), app.options.use_hq_crystal
        chain_view = { want = want, plan = chain.plan(app.db, chain_target, want, ctx, chain_choices, hq),
            feasible = chain.feasible(app.db, chain_target, want, ctx, chain_choices, hq) }
        -- The same plan counting what is in other bags says what to bring over.
        local all = { count_of = app.total_supply, skill_of = ctx.skill_of, has_keyitem = ctx.has_keyitem }
        chain_view.wants = chain.from_stock(chain.plan(app.db, chain_target, want, all, chain_choices, hq))
        chain_at = os.clock()
    end
    return chain_view.plan, chain_view.feasible, chain_view.wants
end

-- Need, have and missing for each item.
local function draw_shopping(app, list, reasons)
    if imgui.BeginTable('shopping', 4, bit.bor(ImGuiTableFlags_Borders, ImGuiTableFlags_RowBg)) then
        imgui.TableSetupColumn('Item', ImGuiTableColumnFlags_WidthStretch)
        for _, name in ipairs({ 'Need', 'Have', 'Missing' }) do
            imgui.TableSetupColumn(name, ImGuiTableColumnFlags_WidthFixed, 60)
        end
        imgui.TableHeadersRow()
        for _, e in ipairs(list) do
            local why = reasons and reasons[e.id]
            imgui.TableNextRow()
            imgui.TableNextColumn()
            local bags, home = app.stored_of(e.id)
            item_line(e.id, 20, app.name_of(e.id) .. (why and (' (' .. why .. ')') or '')
                .. (bags + home > 0 and ('  [%s]'):format(app.have_text(e.id)) or ''))
            imgui.TableNextColumn()
            text(tostring(e.need))
            imgui.TableNextColumn()
            text(tostring(e.have))
            imgui.TableNextColumn()
            if e.missing > 0 then
                imgui.PushStyleColor(ImGuiCol_Text, { 1.0, 0.45, 0.35, 1.0 })
                text(tostring(e.missing))
                imgui.PopStyleColor(1)
            else
                text('-')
            end
        end
        imgui.EndTable()
    end
end

local function draw_chain(app)
    local running = app.chain
    if running then
        chain_target, chain_choices = running.target, running.choices
    elseif chain_target then
        chain_target = app.db.by_id[chain_target.id]
    end
    if not chain_target then
        text('Pick a recipe on the Recipes tab and press "Set as chain",')
        text('or type: /vs chain <name> [count]')
        return
    end
    item_line(chain_target.results[1], 32, label_of(app, chain_target))
    if running then
        text(('Final synth: %d of %d done.'):format(running.made, running.want))
    else
        imgui.SetNextItemWidth(90)
        imgui.InputInt('Times to make it', chain_count)
        chain_count[1] = math.max(1, math.min(chain_count[1], 999))
    end
    local want = running and math.max(1, running.want - running.made) or chain_count[1]
    local plan, feasible, wants = chain_plan(app, want)
    if running then
        if imgui.Button('Stop chain') then app.stop('you pressed Stop') end
    else
        text(('You have materials for %d of %d.'):format(feasible, want))
        if app.runner.active then
            text('Stop the current crafting before starting a chain.')
        elseif feasible == 0 then
            text('Nothing to start yet: see what is missing in the shopping list below.')
        elseif imgui.Button('Start chain') then
            app.start_chain(chain_target, chain_count[1], chain_choices)
        end
    end

    imgui.Separator()
    text(('The whole chain for %d, from scratch:'):format(want))
    for _, node in ipairs(chain.tree(app.db, chain_target, want, app.chain_ctx(), chain_choices)) do
        local r, how = node.recipe, 'buy or gather'
        if r then
            local level, craft = recipedb.level(r)
            how = ('%s %s, %d synth(s), %s'):format(recipedb.crafts[craft], r.level_unknown and '?' or level,
                node.synths, app.name_of(r.crystal))
            if node.why then how = how .. ' - ' .. node.why
            elseif node.depth > 0 and chain_choices[node.id] == false then how = how .. ' - you chose to buy it' end
        end
        if node.depth > 0 then imgui.Indent(node.depth * 24) end
        item_line(node.id, 20, ('%d x %s  (%s)  %s'):format(node.need, app.name_of(node.id),
            app.have_text(node.id), how))
        if node.depth > 0 then imgui.Unindent(node.depth * 24) end
    end

    imgui.Separator()
    text('Steps to craft now, in order (what you already carry is used first)')
    for i, step in ipairs(plan.steps) do
        local r = step.recipe
        local level, craft = recipedb.level(r)
        item_line(r.results[1], 20, ('%d. %s x%d  (%s %s, %d synth(s))'):format(i, app.name_of(r.results[1]),
            step.times * r.qty[1], recipedb.crafts[craft], r.level_unknown and '?' or level, step.times))
    end

    if #plan.parts > 0 then
        imgui.Separator()
        text('Parts that can be crafted')
        for _, id in ipairs(plan.parts) do
            local on = { chain_choices[id] ~= false }
            if imgui.Checkbox(('Craft %s (have %d)##part%d'):format(app.name_of(id), app.count_of(id), id), on) and not running then
                if on[1] then chain_choices[id] = nil else chain_choices[id] = false end
                chain_view = nil
            end
            local makers = chain.makers(app.db, id)
            if #makers > 1 and on[1] and not running then
                imgui.SameLine()
                if imgui.Button(('Other recipe (%d)##other%d'):format(#makers, id)) then
                    local at = 0
                    for i, r in ipairs(makers) do
                        if r.id == chain_choices[id] then at = i end
                    end
                    chain_choices[id] = makers[at % #makers + 1].id
                    chain_view = nil
                end
            end
        end
    end

    imgui.Separator()
    local list = chain.shopping(plan, app.supply_of, app.options.use_hq_crystal)
    local short = 0
    for _, e in ipairs(list) do
        if e.missing > 0 then short = short + 1 end
    end
    text(('Shopping list for %d: %s'):format(want,
        short == 0 and 'your inventory has everything.' or short .. ' item(s) short.'))
    draw_shopping(app, list, plan.reasons)

    fetch_button(app, wants, 'Fetch from other bags with Bellhop')
end

local function draw_queue(app)
    local entries = app.queue_entries()
    if #entries == 0 then
        text('The queue is empty. Pick a recipe, set the count and press "Add to queue".')
        return
    end
    local q = app.queue
    for _, e in ipairs(entries) do
        if q.running and e.entry == q.current then
            item_line(e.recipe.results[1], 20, ('%d. %s: crafting now'):format(e.at, label_of(app, e.recipe)))
        else
            item_line(e.recipe.results[1], 20, ('%d. %s, %d synth(s)'):format(e.at, label_of(app, e.recipe), e.count))
            imgui.SameLine()
            if imgui.SmallButton('Remove##q' .. e.at) then table.remove(q.items, e.at) end
        end
    end
    if not app.crafting() then
        if imgui.Button('Start queue') then app.queue_start() end
        imgui.SameLine()
        if imgui.Button('Clear queue') then q.items = {} end
    end
    imgui.Separator()
    local list, need = queue.shopping(entries, app.supply_of, app.options.use_hq_crystal)
    local short = 0
    for _, e in ipairs(list) do
        if e.missing > 0 then short = short + 1 end
    end
    text(('Shopping list for the queue: %s'):format(
        short == 0 and 'your inventory has everything.' or short .. ' item(s) short.'))
    draw_shopping(app, list)
    fetch_button(app, need, 'Fetch for the queue with Bellhop')
end

local tiers = { 'NQ', 'HQ1', 'HQ2', 'HQ3' }
local MATCH = { 1.0, 0.85, 0.3, 1.0 }

-- Every tier's name and quantity, and what goes in, for the row under the mouse.
local function row_tooltip(app, r)
    imgui.BeginTooltip()
    for i, tier in ipairs(tiers) do
        text(('%s: %s x%d'):format(tier, app.name_of(r.results[i]), r.qty[i]))
    end
    imgui.Separator()
    text(app.name_of(r.crystal))
    local used, shown = recipedb.needs(r), {}
    for _, id in ipairs(r.ingredients) do
        if not shown[id] then
            shown[id] = true
            text(('%d x %s'):format(used[id], app.name_of(id)))
        end
    end
    imgui.EndTooltip()
end

-- One row per recipe with a column for each result, so an HQ you searched for can be seen.
local function draw_list(app)
    local flags = bit.bor(ImGuiTableFlags_Borders, ImGuiTableFlags_RowBg, ImGuiTableFlags_Resizable,
        ImGuiTableFlags_ScrollY)
    if not imgui.BeginTable('recipes', 5, flags, { 0, 220 }) then return end
    imgui.TableSetupScrollFreeze(0, 1)
    imgui.TableSetupColumn('Level', ImGuiTableColumnFlags_WidthFixed, 80)
    for _, tier in ipairs(tiers) do imgui.TableSetupColumn(tier, ImGuiTableColumnFlags_WidthStretch) end
    imgui.TableHeadersRow()
    local wanted = search_by[1] ~= 2 and search[1]:lower() or ''
    for _, row in ipairs(results) do
        local r = row.recipe
        imgui.TableNextRow()
        imgui.TableNextColumn()
        local first = ('%s%3s %s%s##%d'):format(app.favorites[r.id] and '*' or '',
            r.level_unknown and '?' or row.level, recipedb.crafts[row.craft]:sub(1, 4),
            r.desynth and ' (D)' or '', r.id)
        if imgui.Selectable(first, selected == r, ImGuiSelectableFlags_SpanAllColumns) then selected = r end
        if imgui.IsItemHovered() then row_tooltip(app, r) end
        for i = 1, 4 do
            imgui.TableNextColumn()
            local name = app.name_of(r.results[i])
            local cell = r.qty[i] > 1 and (name .. ' x' .. r.qty[i]) or name
            local match = wanted ~= '' and name:lower():find(wanted, 1, true)
            icon(r.results[i], 16)
            if match then imgui.PushStyleColor(ImGuiCol_Text, MATCH) end
            text(cell)
            if match then imgui.PopStyleColor(1) end
        end
    end
    imgui.EndTable()
end

local function draw_recipes(app)
    local changed = db_seen ~= app.db
    if db_seen ~= app.db then
        if selected then selected = app.db.by_id[selected.id] end
        db_seen = app.db
    end
    imgui.SetNextItemWidth(200)
    changed = imgui.InputText('Search', search, 64) or changed
    imgui.SameLine()
    imgui.SetNextItemWidth(110)
    changed = imgui.Combo('##by', search_by, 'Anything\0Result\0Ingredient\0') or changed
    imgui.SetNextItemWidth(140)
    changed = imgui.Combo('##craft', craft_filter, craft_items) or changed
    imgui.SameLine()
    imgui.SetNextItemWidth(80)
    changed = imgui.InputInt('min', level_min) or changed
    imgui.SameLine()
    imgui.SetNextItemWidth(80)
    changed = imgui.InputInt('max', level_max) or changed
    changed = imgui.Checkbox('I have the materials', have) or changed
    imgui.SameLine()
    changed = imgui.Checkbox('Within my skill', within) or changed
    changed = imgui.Checkbox('Favorites only', only_favorites) or changed
    imgui.SameLine()
    local hide = { app.options.hide_desynth }
    if imgui.Checkbox('Hide desynths', hide) then
        app.options.hide_desynth = hide[1]
        app.save_options()
        changed = true
    end
    if changed or refresh_at == 0 and #results == 0 or (have[1] and os.clock() > refresh_at + 2) then
        refresh(app)
        refresh_at = os.clock()
    end
    text(('%d recipe(s)%s'):format(total, total > #results and ', showing the first ' .. #results or ''))
    draw_list(app)
    if selected then draw_detail(app, selected) end
end

local function stat_name(app, key, e)
    local r = app.db.by_id[e.recipe_id]
    if r then return label_of(app, r) end
    return 'Unknown recipe ' .. key
end

-- A button that has to be confirmed. Returns true once it is.
local armed
local function confirmed(label, question)
    if armed ~= label then
        if imgui.Button(label) then armed = label end
        return false
    end
    text(question)
    imgui.SameLine()
    local yes = imgui.Button('Yes##' .. label)
    imgui.SameLine()
    if imgui.Button('No##' .. label) or yes then armed = nil end
    return yes
end

local function summary_lines(t)
    text(('Materials used about %d gil, goods made about %d gil, net %d gil.'):format(t.used_gil, t.made_gil, t.profit))
    if t.unpriced > 0 then text('Some items have no price, so the gil figures are short of the truth.') end
end

local function totals_line(t)
    return ('%d synths - NQ %d, HQ %d (%.1f%%), break %d (%.1f%%), skill +%.1f, profit %d gil%s'):format(
        t.attempts, t.NQ, t.hq, t.attempts > 0 and t.hq * 100 / t.attempts or 0, t.breaks,
        t.attempts > 0 and t.breaks * 100 / t.attempts or 0, t.skill, t.profit,
        t.unpriced > 0 and ' (some items have no price)' or '')
end

local function draw_entry(app, e)
    local s = stats.summary(e, app.value_of, app.cost_of)
    local recipe, shared = app.db.by_id[e.recipe_id], false
    for i, tier in ipairs({ 'NQ', 'HQ1', 'HQ2', 'HQ3' }) do
        local what = ''
        if recipe then
            what = ('  (%s x%d)'):format(app.name_of(recipe.results[i]), recipe.qty[i])
            for j = 2, i - 1 do
                if recipe.results[j] == recipe.results[i] and recipe.qty[j] == recipe.qty[i] then shared = true end
            end
        end
        text(('%s: %d, %.1f%%%s'):format(tier, e[tier], e.attempts > 0 and e[tier] * 100 / e.attempts or 0, what))
    end
    text(('Break: %d, %.1f%%'):format(e.breaks, s.break_rate))
    if shared then text('HQ tiers that give the same item and number are counted as the lowest of them.') end
    text(('Skill gained: %.1f'):format(s.skill))
    text(('Profit: %d gil%s'):format(s.profit, s.unpriced > 0 and (' (%d item(s) have no price)'):format(s.unpriced) or ''))
    for _, group in ipairs({ { 'Made', e.made }, { 'Lost to breaks', e.lost } }) do
        for id, n in pairs(group[2]) do
            item_line(tonumber(id), 20, ('%s: %s x%d'):format(group[1], app.name_of(tonumber(id)), n))
        end
    end
    imgui.Separator()
    text('Prices (gil each)')
    local ids = {}
    for _, group in ipairs({ e.used, e.made }) do
        for id in pairs(group) do ids[tonumber(id)] = true end
    end
    for id in pairs(ids) do
        item_line(id, 20, ('%s: %s'):format(app.name_of(id), tostring(app.price_of(id) or '-')))
    end
    text('Set a price with: /vs price <item name> <gil>')
end

-- The recipes of one store, the totals, and the picked recipe. Returns the picked key.
local function draw_store(app, store)
    local keys = {}
    for k in pairs(store) do keys[#keys + 1] = k end
    table.sort(keys)
    local t = stats.totals(store, app.value_of, app.cost_of)
    text(totals_line(t))
    summary_lines(t)
    imgui.BeginChild('statlist', { 0, 180 }, true)
    for _, key in ipairs(keys) do
        local e = store[key]
        local line = ('%s: %d - NQ %d, HQ1 %d, HQ2 %d, HQ3 %d, break %d##%s'):format(stat_name(app, key, e),
            e.attempts, e.NQ, e.HQ1, e.HQ2, e.HQ3, e.breaks, key)
        if imgui.Selectable(line, selected_stat == key) then selected_stat = key end
    end
    imgui.EndChild()
    return selected_stat and store[selected_stat] and selected_stat or nil
end

local stats_view = 'session'
local VIEWS = { { 'session', 'This session' }, { 'all', 'All time' }, { 'past', 'Past sessions' } }

local function draw_stats(app)
    for i, view in ipairs(VIEWS) do
        if i > 1 then imgui.SameLine() end
        if imgui.RadioButton(view[2], stats_view == view[1]) then stats_view, armed = view[1], nil end
    end
    imgui.Separator()
    if stats_view == 'past' then
        if #app.sessions == 0 then return text('No sessions recorded yet.') end
        for i = #app.sessions, 1, -1 do
            local session = app.sessions[i]
            text(session.started .. (session == app.session and '  (current)' or ''))
            text('  ' .. totals_line(stats.totals(session.entries, app.value_of, app.cost_of)))
            if confirmed('Delete##session' .. i, 'Delete the session of ' .. session.started .. '?') then
                return app.delete_session(i)
            end
        end
        return
    end
    local session = stats_view == 'session'
    local store = session and (app.session and app.session.entries or {}) or app.stats
    if next(store) == nil then
        text(session and 'Nothing recorded in this session yet.'
            or 'Nothing recorded yet. Every synth is recorded, including ones you start yourself.')
        return
    end
    local key = draw_store(app, store)
    if session then
        if imgui.Button('Start a new session') then app.new_session() end
    elseif confirmed('Reset all', 'Delete the all-time figures for every recipe?') then
        for k in pairs(app.stats) do app.stats[k] = nil end
        app.save_stats()
        return
    end
    if not key then return end
    if confirmed('Delete this entry', 'Delete the figures for this recipe from this view?') then
        store[key] = nil
        app.save_stats()
        return
    end
    draw_entry(app, store[key])
end

local skill_craft, skill_materials = { 0 }, { false }
local skill_rows, skill_key, skill_at = {}, nil, 0

local skill_path = { false }
local index_db, index_made, index_broken

-- A guide line naming a recipe: click to see it below. id: what it makes, or breaks.
local function guide_recipe(app, label, id, desynth, key)
    local r = (desynth and index_broken or index_made)[id]
    if not r then return text('  ' .. label .. ' (not in the recipe list)') end
    local have = recipedb.craftable(r, app.total_supply, app.options.use_hq_crystal)
    local line = ('  %s - level %d, materials for %d##%s'):format(label, recipedb.level(r), have, key)
    if imgui.Selectable(line, selected == r) then selected = r end
end

-- The next rank test and the forum guide's way up, for one craft.
local function draw_guide(app, craft, level)
    if index_db ~= app.db or not index_made then
        index_db = app.db
        index_made, index_broken = skillup.index(app.db)
    end
    local rank = app.rank_of(craft)
    local cap = skillup.next_cap(level, rank)
    local info = guide[craft]
    if cap then
        local item = info.items[cap / 10]
        text(('Next rank test (lifts the cap of %d): %s. Hand in the normal quality item, from level %d.')
            :format(cap, item[1], cap - 2))
        if level >= cap then text(('You are at the cap: no skill until you hand in the %s.'):format(item[1])) end
        guide_recipe(app, 'Make ' .. item[1], item[2], false, 'ranktest')
    else
        text('No rank test left.')
    end
    imgui.Checkbox('Show the whole guide path', skill_path)
    if skill_path[1] then imgui.BeginChild('guidepath', { 0, 200 }, true) end
    local shown = false
    for n, step in ipairs(info.path) do
        -- Bands share their ends (10-20, 20-30): show the first one you have not finished.
        local here = not shown and (level < step[2] or n == #info.path)
        shown = shown or here
        if here or skill_path[1] then
            text(('%s %d-%d. %s'):format(here and 'Guide, you are here:' or 'Levels', step[1], step[2], step[4]))
            for i, made in ipairs(step[3]) do
                guide_recipe(app, (made[3] and 'Desynth ' or 'Make ') .. made[1], made[2], made[3],
                    'guide' .. n .. '_' .. i)
            end
        end
    end
    if skill_path[1] then imgui.EndChild() end
end

local function draw_skillup(app)
    imgui.SetNextItemWidth(160)
    imgui.Combo('Craft##skillup', skill_craft, table.concat(recipedb.crafts, '\0') .. '\0')
    imgui.SameLine()
    imgui.Checkbox('Only what I have materials for (any bag)', skill_materials)
    local craft = skill_craft[1] + 1
    local level = app.skill_of(craft)
    text(('Valhalla: %gx skill-up, 4x fast crafting, %d EXP per 0.1 skill.'):format(skillup.RATE, skillup.EXP_PER_TENTH))
    draw_guide(app, craft, level)
    imgui.Separator()
    local food = boosts.food(app.options.food)
    local key = table.concat({ craft, level, tostring(skill_materials[1]), app.options.food }, '/')
    if key ~= skill_key or os.clock() > skill_at + 3 then
        skill_key, skill_at = key, os.clock()
        -- Gear only depends on which crafts a recipe uses, so work it out once for each set.
        local gear = {}
        skill_rows = skillup.plan(app.db, craft, {
            skill_of = app.skill_of, has_keyitem = app.has_keyitem, count_of = app.total_supply,
            materials_only = skill_materials[1], use_hq_crystal = app.options.use_hq_crystal,
            success = food and food.success, skillup = food and food.skillup,
            gear = function (r)
                local set = {}
                for i = 1, 8 do set[i] = r.skills[i] > 0 and '1' or '0' end
                set = table.concat(set)
                gear[set] = gear[set] or app.gear_bonus(r)
                return gear[set]
            end,
        })
    end
    text(('%s %d. Recipes up to 15 levels above you, fastest skill first%s.'):format(recipedb.crafts[craft], level,
        food and food.skillup and (', with ' .. food.name) or ''))
    if #skill_rows == 0 then return text('No recipe can raise it' .. (skill_materials[1] and ' with what you have.' or '.')) end
    imgui.BeginChild('skillrows', { 0, 220 }, true)
    for n, row in ipairs(skill_rows) do
        if n > 100 then break end
        local r = row.recipe
        local line = ('%d  %s - success %.0f%%, per 100 synths %.1f skill and %.0f EXP, materials for %d##su%d'):format(
            row.level, app.name_of(r.results[1]), row.success, row.gain * 100, skillup.exp(row.gain * 100),
            row.can, r.id)
        if imgui.Selectable(line, selected == r) then selected = r end
    end
    imgui.EndChild()
    if selected then draw_detail(app, selected) end
end

local food_choices = { 'None' }
for _, f in ipairs(boosts.FOODS) do food_choices[#food_choices + 1] = boosts.describe(f) end
food_choices = table.concat(food_choices, '\0') .. '\0'

local function draw_food(app)
    local o = app.options
    local at = { 0 }
    for n, f in ipairs(boosts.FOODS) do
        if f.id == o.food then at[1] = n end
    end
    imgui.SetNextItemWidth(340)
    if imgui.Combo('Eat before crafting', at, food_choices) then
        o.food = at[1] == 0 and 0 or boosts.FOODS[at[1]].id
        app.save_options()
    end
    if o.food ~= 0 then
        check(app, 'Use the Kupo Masque to double how long it lasts', 'use_masque')
        text(('You carry %d. Any food already active is left alone.'):format(app.count_of(o.food)))
    end
end

local function heading(s)
    imgui.Separator()
    text(s)
end

local function draw_options(app)
    local o = app.options
    text('Safety')
    check(app, 'Stop if I move', 'stop_on_move')
    check(app, 'Stop on a tell', 'stop_on_tell')
    check(app, 'Stop on a break', 'stop_on_break')
    text('A GM message, a zone change or a full inventory always stops crafting.')
    local delay = { o.delay }
    imgui.SetNextItemWidth(100)
    if imgui.InputInt('Seconds between synths', delay) then
        o.delay = math.max(2, math.min(delay[1], 60))
        app.save_options()
    end
    heading('Crystals')
    check(app, 'Use clusters when the crystals run out (1 cluster = 12)', 'use_clusters')
    check(app, 'Use HQ crystals when the normal ones run out', 'use_hq_crystal')
    heading('Gear')
    draw_rings(app)
    heading('Timing: wait to craft until')
    draw_day(app)
    draw_moon(app)
    draw_face(app)
    text(('You face %s. HQ and break days depend on the recipe: see its page.'):format(app.facing() or '?'))
    heading('Food')
    draw_food(app)
    heading('Chat, sound and lists')
    check(app, 'Show the result as the synth starts', 'announce')
    check(app, 'Play a sound when crafting finishes or stops', 'stop_sound')
    imgui.SameLine()
    if imgui.SmallButton('Play it') then app.play_alert() end
    if check(app, 'Hide desynths', 'hide_desynth') then db_seen = nil end
end

-- What is being crafted and the button that stops it, above every tab.
local function draw_status(app)
    local line
    local runner, running, q = app.runner, app.chain, app.queue
    if runner.active then
        local name = runner.recipe and label_of(app, runner.recipe) or '?'
        line = ('%s %s: %d done, %d to go'):format(runner.holding and 'Waiting to craft' or 'Crafting', name,
            runner.done, runner.remaining)
    end
    if running then
        line = ('Chain %d of %d done%s'):format(running.made, running.want, line and ('. ' .. line) or '')
    elseif q.running then
        line = ('Queue, %d recipe(s) left%s'):format(#q.items, line and ('. ' .. line) or '')
    end
    if not line then return end
    text(line)
    imgui.SameLine()
    if imgui.SmallButton('Stop##status') then app.stop_crafting('you pressed Stop') end
end

-- Window memory: the filters, the tab and the recipe come back after a reload.
local restored_for, open_tab, saved_at, dirty = nil, nil, 0, false
local FILTERS = { { 'win_search', search }, { 'win_by', search_by }, { 'win_craft', craft_filter },
    { 'win_min', level_min }, { 'win_max', level_max }, { 'win_have', have }, { 'win_within', within },
    { 'win_favorites', only_favorites } }

local function restore(app)
    local o = app.options
    if restored_for == o then return false end
    restored_for = o
    for _, f in ipairs(FILTERS) do
        if o[f[1]] ~= nil then f[2][1] = o[f[1]] end
    end
    selected = app.db.by_id[o.win_selected] or selected
    open_tab, db_seen, refresh_at, results = o.win_tab, app.db, 0, {}
    return true
end

local function remember(app, key, value)
    if app.options[key] ~= value then
        app.options[key] = value
        dirty = true
    end
end

local function save_window(app)
    for _, f in ipairs(FILTERS) do remember(app, f[1], f[2][1]) end
    remember(app, 'win_selected', selected and selected.id or 0)
    if dirty and os.clock() > saved_at + 3 then
        dirty, saved_at = false, os.clock()
        app.save_options()
    end
end

local function draw_profit(app)
    selected = profit_ui.draw(app, selected, function (r) draw_detail(app, r, true) end)
end

local TABS = {
    { 'Recipes', draw_recipes },
    { 'Skill-up', draw_skillup },
    { 'Profit', draw_profit },
    { 'Chain', draw_chain },
    { 'Queue', draw_queue },
    { 'Odds', function (app) plan_ui.draw_odds(app, selected) end },
    { 'Calendar', function (app) plan_ui.draw_calendar(app, selected) end },
    { 'Stats', draw_stats },
    { 'Options', draw_options },
}

function M.select(recipe) selected = recipe end

function M.draw(app)
    if not M.open[1] then return end
    imgui.SetNextWindowSize({ 900, 680 }, ImGuiCond_FirstUseEver)
    if imgui.Begin('ValSynth', M.open) then
        local restoring = restore(app)
        local day, moon = vana.now()
        text(('%s, moon %d%%'):format(day, moon))
        draw_status(app)
        if imgui.BeginTabBar('vstabs') then
            for _, tab in ipairs(TABS) do
                local flags = restoring and tab[1] == open_tab and (ImGuiTabItemFlags_SetSelected or 2) or 0
                if imgui.BeginTabItem(tab[1], nil, flags) then
                    -- The tab bar only switches on the next frame, so the first one is not recorded.
                    if not restoring then remember(app, 'win_tab', tab[1]) end
                    tab[2](app)
                    imgui.EndTabItem()
                end
            end
            imgui.EndTabBar()
        end
        if show_recipe then selected, show_recipe = show_recipe, nil end
        save_window(app)
    end
    imgui.End()
    trade_ui.draw(app)
end

return M
