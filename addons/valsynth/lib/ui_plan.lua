-- The Odds calculator and the Calendar of coming Vana'diel days.
local imgui = require('imgui')
local recipedb = require('lib.recipedb')
local odds = require('lib.odds')
local vana = require('lib.vana')
local boosts = require('lib.boosts')

local M = {}

local function text(s) imgui.TextUnformatted(s) end

local food_items = { 'No food' }
for _, f in ipairs(boosts.FOODS) do food_items[#food_items + 1] = boosts.describe(f) end
food_items = table.concat(food_items, '\0') .. '\0'
local day_items = 'Now\0' .. table.concat(vana.DAYS, '\0') .. '\0'
local facing_items = 'As I face now\0No effect\0' .. table.concat(recipedb.FACINGS, '\0') .. '\0'
local COLOURS = {
    { 1.0, 0.45, 0.35, 1.0 }, { 0.85, 0.75, 0.3, 1.0 }, { 0.45, 0.6, 1.0, 1.0 }, { 0.4, 0.85, 0.45, 1.0 },
    { 0.6, 0.85, 1.0, 1.0 }, { 0.85, 0.5, 0.95, 1.0 }, { 0.95, 0.95, 0.95, 1.0 }, { 0.65, 0.65, 0.65, 1.0 },
}
local TIERS = { 'NQ', 'HQ1', 'HQ2', 'HQ3' }

-- What you have chosen in the calculator. Skill, gear and rings start over with each recipe.
local calc = { day = 0, moon_now = true, moon = { 50 }, facing = 0, success = { 0 }, synths = { 12 },
    food = 0, aura = 0, artisan = { false }, rusk = { true } }

local function reset(app, r)
    calc.id, calc.skill, calc.bonus, calc.rings, calc.support = r.id, {}, {}, {}, {}
    calc.food = 0
    for n, f in ipairs(boosts.FOODS) do
        if f.id == app.options.food then calc.food = n end
    end
    local bonus = app.gear_bonus(r)
    for i = 1, 8 do
        if r.skills[i] > 0 then
            calc.skill[i] = { app.skill_of(i) }
            calc.bonus[i] = { bonus[i] or 0 }
            calc.rings[i] = { false }
            calc.support[i] = 0
        end
    end
    if app.options.anti_hq_rings then
        for _, craft in ipairs(recipedb.main_crafts(r)) do calc.rings[craft][1] = true end
    end
    calc.worn_ring = app.no_hq_ring()
    if calc.worn_ring then
        for _, ring in pairs(calc.rings) do ring[1] = true end
    end
end

-- The calculator's settings as odds.chances takes them, for one day and moon. Effects the server
-- does not apply are left out.
local function settings(app, day, moon, food)
    local o = { skill = {}, bonus = {}, rings = {}, success = calc.success[1], loss_cut = {} }
    food = food or boosts.FOODS[calc.food]
    for i, v in pairs(calc.skill) do
        local support = boosts.SUPPORT[calc.support[i] + 1]
        o.skill[i], o.bonus[i], o.rings[i] = v[1], calc.bonus[i][1] + support, calc.rings[i][1]
        if support >= 3 and calc.artisan[1] then o.loss_cut[1] = boosts.ARTISAN end
    end
    if food then
        o.success = o.success + (food.success or 0)
        if food.hq and calc.rusk[1] then
            o.hq_food = food.hq
            o.loss_cut[#o.loss_cut + 1] = food.loss
        end
    end
    o.aura = boosts.AURAS[calc.aura + 1]
    if app.options.calc_day then o.day = day end
    if app.options.calc_moon then o.moon = moon end
    if app.options.calc_facing and calc.facing ~= 1 then
        o.facing = calc.facing == 0 and app.facing() or recipedb.FACINGS[calc.facing - 1]
    end
    return o
end

local function chosen_day_moon()
    local now = vana.at(0)
    return calc.day == 0 and now.day or calc.day - 1, calc.moon_now and now.moon or calc.moon[1]
end

local function server_toggle(app, label, key)
    local v = { app.options[key] }
    if imgui.Checkbox(label, v) then
        app.options[key] = v[1]
        app.save_options()
    end
end

local function table_flags()
    return bit.bor(ImGuiTableFlags_Borders, ImGuiTableFlags_RowBg, ImGuiTableFlags_Resizable, ImGuiTableFlags_ScrollY)
end

local function columns(names)
    imgui.TableSetupScrollFreeze(0, 1)
    for _, name in ipairs(names) do imgui.TableSetupColumn(name, ImGuiTableColumnFlags_WidthStretch) end
    imgui.TableHeadersRow()
end

local function cells(values)
    for _, v in ipairs(values) do
        imgui.TableNextColumn()
        text(v)
    end
end

local function pct(v) return ('%.1f%%'):format(v) end

local function day_name(day, label)
    imgui.PushStyleColor(ImGuiCol_Text, COLOURS[day + 1])
    text(label or vana.DAYS[day + 1])
    imgui.PopStyleColor(1)
end

local function inputs(app, r)
    for i = 1, 8 do
        if r.skills[i] > 0 then
            imgui.SetNextItemWidth(90)
            imgui.InputInt(('%s skill (needs %s)##s%d'):format(recipedb.crafts[i],
                r.level_unknown and '?' or r.skills[i], i), calc.skill[i])
            imgui.SameLine()
            imgui.SetNextItemWidth(90)
            imgui.InputInt(('+ gear##g%d'):format(i), calc.bonus[i])
            imgui.SameLine()
            imgui.Checkbox(('Anti-HQ ring##r%d'):format(i), calc.rings[i])
            local support = { calc.support[i] }
            imgui.SetNextItemWidth(260)
            if imgui.Combo(('Guild support##u%d'):format(i), support, boosts.SUPPORT_ITEMS) then
                calc.support[i] = support[1]
            end
        end
    end
    local food = { calc.food }
    imgui.SetNextItemWidth(340)
    if imgui.Combo('Food##calc', food, food_items) then calc.food = food[1] end
    imgui.Checkbox('Count rusk HQ and loss bonuses (retail; not in DSP server code)', calc.rusk)
    local aura = { calc.aura }
    imgui.SetNextItemWidth(340)
    if imgui.Combo('In your Mog House##calc', aura, boosts.AURA_ITEMS) then calc.aura = aura[1] end
    imgui.Checkbox("Artisan's Advantage active (needs +3 support)", calc.artisan)
    imgui.SetNextItemWidth(90)
    imgui.InputInt('Other extra success %', calc.success)
    if calc.worn_ring then text('Your ' .. calc.worn_ring .. ' stops every HQ.') end
    if imgui.Button('Use my skill and gear') then reset(app, r) end

    local day = { calc.day }
    imgui.SetNextItemWidth(170)
    if imgui.Combo('Day##calc', day, day_items) then calc.day = day[1] end
    imgui.SameLine()
    local now = { calc.moon_now }
    if imgui.Checkbox('Moon now', now) then calc.moon_now = now[1] end
    if not calc.moon_now then
        imgui.SameLine()
        imgui.SetNextItemWidth(90)
        imgui.InputInt('Moon %', calc.moon)
        calc.moon[1] = math.max(0, math.min(calc.moon[1], 100))
    end
    local facing = { calc.facing }
    imgui.SetNextItemWidth(170)
    if imgui.Combo('Facing##calc', facing, facing_items) then calc.facing = facing[1] end
    text('The server applies:')
    imgui.SameLine()
    server_toggle(app, 'day', 'calc_day')
    imgui.SameLine()
    server_toggle(app, 'moon', 'calc_moon')
    imgui.SameLine()
    server_toggle(app, 'facing', 'calc_facing')
end

function M.draw_odds(app, r)
    if not r then
        text('Pick a recipe on the Recipes tab to see its chances here.')
        return
    end
    if calc.id ~= r.id then reset(app, r) end
    text(app.name_of(r.results[1]) .. (r.desynth and ' (desynth)' or ''))
    if r.level_unknown then
        text('Learned from a synth: the skill level it needs is not known.')
        return
    end
    if r.desynth then text('DSP rolls a desynth like a synth; retail succeeds far less often.') end
    inputs(app, r)
    imgui.Separator()

    local day, moon = chosen_day_moon()
    local result = odds.chances(r, settings(app, day, moon))
    day_name(day, ('%s, moon %d%%'):format(vana.DAYS[day + 1], moon))
    if not result.ok then text('More than 15 levels above your skill: the server will refuse it.') end
    for _, c in ipairs(result.crafts) do
        text(('%s: %d against %d, difficulty %.2f, success %.1f%%'):format(recipedb.crafts[c.craft],
            c.have, c.need, c.diff, c.success))
    end

    imgui.SetNextItemWidth(90)
    imgui.InputInt('Synths to plan for', calc.synths)
    calc.synths[1] = math.max(1, math.min(calc.synths[1], 9999))
    if imgui.BeginTable('chances', 4, table_flags(), { 0, 150 }) then
        columns({ 'Result', 'Chance', 'Expected', 'Items' })
        for i, tier in ipairs(TIERS) do
            local chance = result[({ 'nq', 'hq1', 'hq2', 'hq3' })[i]]
            local n = calc.synths[1] * chance / 100
            imgui.TableNextRow()
            cells({ tier, pct(chance), ('%.1f'):format(n),
                ('%.0f x %s'):format(n * r.qty[i], app.name_of(r.results[i])) })
        end
        imgui.TableNextRow()
        cells({ 'Break', pct(result.breaks), ('%.1f'):format(calc.synths[1] * result.breaks / 100), '' })
        imgui.EndTable()
    end
    text(('Success %s, any HQ %s'):format(pct(result.success), pct(result.hq)))
    text(('On a break each ingredient is lost %s of the time.'):format(pct(result.loss)))

    imgui.Separator()
    text('Each food, on the chosen day:')
    if imgui.BeginTable('foods', 4, table_flags(), { 0, 215 }) then
        columns({ 'Food', 'Break', 'Any HQ', 'Lost on a break' })
        for n = 0, #boosts.FOODS do
            local f = boosts.FOODS[n]
            local x = odds.chances(r, settings(app, day, moon, f or {}))
            imgui.TableNextRow()
            cells({ f and f.name or 'No food', pct(x.breaks), ('%.2f%%'):format(x.hq), pct(x.loss) })
        end
        imgui.EndTable()
    end

    imgui.Separator()
    text('Every day at this moon:')
    if imgui.BeginTable('days', 7, table_flags(), { 0, 215 }) then
        columns({ 'Day', 'Break', 'NQ', 'HQ', 'HQ1', 'HQ2', 'HQ3' })
        for d = 0, 7 do
            local x = odds.chances(r, settings(app, d, moon))
            imgui.TableNextRow()
            imgui.TableNextColumn()
            day_name(d)
            cells({ pct(x.breaks), pct(x.nq), pct(x.hq), pct(x.hq1), pct(x.hq2), pct(x.hq3) })
        end
        imgui.EndTable()
    end
end

local plan_day, plan_moon, plan_rows = { 0 }, { 0 }, { 40 }
local goals = { 'any', 'hq', 'safe' }
for _, name in ipairs(vana.DAYS) do goals[#goals + 1] = name end
local goal_items = 'Every day\0HQ days\0Fewer-break days\0' .. table.concat(vana.DAYS, '\0') .. '\0'
local moons = { 'any', 'hq', 'safe' }

-- Coming days that pass the filters, soonest first. Four moons is plenty to find them.
function M.coming(app, r, unix)
    local goal, moon = goals[plan_day[1] + 1], moons[plan_moon[1] + 1]
    if not r and (goal == 'hq' or goal == 'safe') then goal = 'any' end
    local out = {}
    for ahead = 0, 84 * 4 - 1 do
        local e = vana.at(ahead, unix)
        if recipedb.day_matches(r, e.day, goal, vana.DAYS)
            and recipedb.moon_matches(e.moon, moon, app.options.moon_limit) then
            out[#out + 1] = e
            if #out >= plan_rows[1] then break end
        end
    end
    return out
end

function M.draw_calendar(app, r)
    if r and calc.id ~= r.id then reset(app, r) end
    if r and r.level_unknown then r = nil end
    text(r and ('Chances for %s, with the settings on the Odds tab. Click a time to look closer.'):format(
        app.name_of(r.results[1])) or 'Pick a recipe on the Recipes tab to see its chances for each day.')
    imgui.SetNextItemWidth(160)
    imgui.Combo('Days', plan_day, goal_items)
    imgui.SameLine()
    imgui.SetNextItemWidth(160)
    imgui.Combo('Moons', plan_moon, ('Any moon\0Within %d%% of new\0Within %d%% of full\0'):format(
        app.options.moon_limit, app.options.moon_limit))
    imgui.SetNextItemWidth(90)
    imgui.InputInt('Rows', plan_rows)
    plan_rows[1] = math.max(8, math.min(plan_rows[1], 200))

    local names = { 'Starts', 'Day', 'Moon' }
    if r then
        for _, name in ipairs({ 'Break', 'NQ', 'HQ', 'HQ1', 'HQ2', 'HQ3' }) do names[#names + 1] = name end
    end
    if not imgui.BeginTable('calendar', #names, table_flags(), { 0, 0 }) then return end
    columns(names)
    local now = os.time()
    for n, e in ipairs(M.coming(app, r, now)) do
        imgui.TableNextRow()
        imgui.TableNextColumn()
        local when = e.start <= now and 'now' or os.date('%a %H:%M', e.start)
        if imgui.Selectable(('%s##day%d'):format(when, n), false, ImGuiSelectableFlags_SpanAllColumns) then
            calc.day, calc.moon_now, calc.moon[1] = e.day + 1, false, e.moon
        end
        imgui.TableNextColumn()
        day_name(e.day)
        cells({ ('%d%% %s'):format(e.moon, e.moon == 0 and 'new' or e.moon == 100 and 'full'
            or e.waxing and 'waxing' or 'waning') })
        if r then
            local x = odds.chances(r, settings(app, e.day, e.moon))
            cells({ pct(x.breaks), pct(x.nq), pct(x.hq), pct(x.hq1), pct(x.hq2), pct(x.hq3) })
        end
    end
    imgui.EndTable()
end

return M
