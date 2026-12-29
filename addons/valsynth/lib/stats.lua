-- Per-recipe statistics. No game API calls in here.
local M = {}

local RESULT_NAMES = { 'NQ', 'HQ1', 'HQ2', 'HQ3' }

local function bump(t, key, n)
    key = tostring(key)
    t[key] = (t[key] or 0) + (n or 1)
end

function M.entry(store, key, recipe_id)
    local e = store[key]
    if not e then
        e = { recipe_id = recipe_id or 0, attempts = 0, NQ = 0, HQ1 = 0, HQ2 = 0, HQ3 = 0, breaks = 0,
              made = {}, used = {}, lost = {}, skillups = {}, days = {} }
        store[key] = e
    end
    if recipe_id then e.recipe_id = recipe_id end
    return e
end

-- Which tier the result was: 1 = NQ, 2..4 = HQ1..HQ3.
function M.tier(recipe, item, qty, animation)
    if not recipe then return (animation or 0) >= 2 and 2 or 1 end
    local first, last = 1, 4
    if animation == 0 then last = 1 elseif animation and animation >= 2 then first = 2 end
    for i = first, last do
        if recipe.results[i] == item and recipe.qty[i] == qty then return i end
    end
    for i = 1, 4 do
        if recipe.results[i] == item and recipe.qty[i] == qty then return i end
    end
    return (animation or 0) >= 2 and 2 or 1
end

-- Record a finished synth. attempt: key, recipe (may be nil), crystal, items, day.
-- outcome: success (bool), item, qty, lost (list), animation.
function M.record(store, attempt, outcome)
    local e = M.entry(store, attempt.key, attempt.recipe and attempt.recipe.id)
    e.attempts = e.attempts + 1
    bump(e.used, attempt.crystal)
    local label
    if outcome.success then
        label = RESULT_NAMES[M.tier(attempt.recipe, outcome.item, outcome.qty, outcome.animation)]
        e[label] = e[label] + 1
        bump(e.made, outcome.item, outcome.qty)
        for _, id in ipairs(attempt.items) do bump(e.used, id) end
    else
        label = 'Break'
        e.breaks = e.breaks + 1
        for _, id in ipairs(outcome.lost) do
            bump(e.used, id)
            bump(e.lost, id)
        end
    end
    if attempt.day then
        local d = e.days[attempt.day] or { n = 0, hq = 0, breaks = 0 }
        e.days[attempt.day] = d
        d.n = d.n + 1
        if label == 'Break' then d.breaks = d.breaks + 1 elseif label ~= 'NQ' then d.hq = d.hq + 1 end
    end
    return label
end

function M.skillup(store, key, craft, tenths)
    bump(M.entry(store, key).skillups, craft, tenths)
end

function M.value(items, price_of)
    local total, unpriced = 0, 0
    for id, n in pairs(items) do
        local p = price_of(tonumber(id))
        if p then total = total + p * n else unpriced = unpriced + 1 end
    end
    return total, unpriced
end

-- value_of prices what was made, cost_of what was used (the same prices unless given).
function M.summary(e, value_of, cost_of)
    local hq = e.HQ1 + e.HQ2 + e.HQ3
    local made, m1 = M.value(e.made, value_of)
    local used, m2 = M.value(e.used, cost_of or value_of)
    local skill = 0
    for _, v in pairs(e.skillups) do skill = skill + v end
    return {
        attempts = e.attempts,
        hq = hq,
        hq_rate = e.attempts > 0 and hq * 100 / e.attempts or 0,
        break_rate = e.attempts > 0 and e.breaks * 100 / e.attempts or 0,
        skill = skill / 10,
        made_gil = made,
        used_gil = used,
        profit = made - used,
        unpriced = m1 + m2,
    }
end

-- Everything in a store added up.
function M.totals(store, value_of, cost_of)
    local t = { attempts = 0, NQ = 0, HQ1 = 0, HQ2 = 0, HQ3 = 0, breaks = 0, hq = 0, skill = 0,
                profit = 0, unpriced = 0, made_gil = 0, used_gil = 0 }
    for _, e in pairs(store) do
        local s = M.summary(e, value_of, cost_of)
        for _, k in ipairs({ 'attempts', 'NQ', 'HQ1', 'HQ2', 'HQ3', 'breaks' }) do t[k] = t[k] + e[k] end
        for _, k in ipairs({ 'hq', 'skill', 'profit', 'unpriced', 'made_gil', 'used_gil' }) do t[k] = t[k] + s[k] end
    end
    return t
end

return M
