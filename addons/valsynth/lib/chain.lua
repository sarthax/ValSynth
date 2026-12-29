-- Chain synths: what to craft, in what order, to end up with a recipe made N times.
-- No game API calls in here.
local recipedb = require('lib.recipedb')

local M = {}

local cache_db, cache

-- Synth recipes that give this item as their normal result.
function M.makers(db, item)
    if cache_db ~= db then
        cache_db, cache = db, {}
        for _, r in ipairs(db.list) do
            if not r.desynth then
                local list = cache[r.results[1]] or {}
                cache[r.results[1]] = list
                list[#list + 1] = r
            end
        end
    end
    return cache[item] or {}
end

-- Why this character cannot make the recipe, or nil.
local function barrier(r, ctx)
    if r.keyitem ~= 0 and not ctx.has_keyitem(r.keyitem) then return 'you lack the key item' end
    if not recipedb.odds(r, ctx.skill_of).ok then return 'your skill is too low' end
    return nil
end

-- The recipe to make an item with: your choice, else one you can do, using what you carry, lowest level.
local function pick(db, item, ctx, choice, visiting)
    local best, best_score
    for _, r in ipairs(M.makers(db, item)) do
        local score = (recipedb.level(r))
        for _, id in ipairs(r.ingredients) do
            if visiting[id] then score = score + 100000 end
            if ctx.count_of(id) == 0 then score = score + 1000 end
        end
        if barrier(r, ctx) then score = score + 10000000 end
        if choice == r.id then score = -1 end
        if not best_score or score < best_score then best, best_score = r, score end
    end
    return best
end

-- target: recipe; times: synths of it wanted. choices[item] is a recipe id, or false to not craft it.
-- Returns { steps = { {recipe, times}, ... } in crafting order, missing = { [item] = n },
--           reasons = { [item] = why it cannot be crafted }, parts = { item, ... } that have a recipe }.
function M.plan(db, target, times, ctx, choices, use_hq_crystal)
    local plan = { steps = {}, missing = {}, reasons = {}, parts = {} }
    local stock, steps, producer, part_seen = {}, {}, {}, {}
    local function have(id)
        if stock[id] == nil then stock[id] = ctx.count_of(id) end
        return stock[id]
    end
    local function take(id, n)
        local used = math.min(n, have(id))
        stock[id] = stock[id] - used
        return n - used
    end
    local function step_for(r)
        local step = steps[r.id]
        if not step then
            step = { recipe = r, times = 0, after = {} }
            steps[r.id] = step
        end
        return step
    end

    local make
    local visiting = {}

    local function need(id, n, parent)
        if #M.makers(db, id) > 0 and not part_seen[id] then
            part_seen[id] = true
            plan.parts[#plan.parts + 1] = id
        end
        local short = take(id, n)
        if producer[id] then parent.after[producer[id]] = true end
        if short == 0 then return end
        local r
        if choices[id] ~= false and not visiting[id] then r = pick(db, id, ctx, choices[id], visiting) end
        local why = r and barrier(r, ctx)
        if not r or why then
            plan.reasons[id] = why
            plan.missing[id] = (plan.missing[id] or 0) + short
            return
        end
        local runs = math.ceil(short / r.qty[1])
        visiting[id] = true
        make(r, runs)
        visiting[id] = nil
        producer[id] = r.id
        parent.after[r.id] = true
        stock[id] = stock[id] + runs * r.qty[1] - short
    end

    function make(r, runs)
        local step = step_for(r)
        step.times = step.times + runs
        for _, id in ipairs(r.ingredients) do need(id, runs, step) end
        local short = take(r.crystal, runs)
        if use_hq_crystal then short = take(r.hqcrystal, short) end
        if short > 0 then plan.missing[r.crystal] = (plan.missing[r.crystal] or 0) + short end
    end

    visiting[target.results[1]] = true
    make(target, times)

    local done = {}
    local function emit(id)
        if done[id] then return end
        done[id] = true
        local before = {}
        for other in pairs(steps[id].after) do before[#before + 1] = other end
        table.sort(before)
        for _, other in ipairs(before) do emit(other) end
        plan.steps[#plan.steps + 1] = steps[id]
    end
    emit(target.id)
    return plan
end

-- The whole chain from scratch, whatever you carry or can do: a flat list, each part followed by what it is made of.
-- { {depth, id, need, recipe, synths, why}, ... }; recipe is nil for what cannot be crafted, why says what stops you.
function M.tree(db, target, times, ctx, choices)
    local out, visiting = {}, {}
    local function add(id, need, depth, r)
        local node = { depth = depth, id = id, need = need, recipe = r }
        out[#out + 1] = node
        if not r then return end
        node.synths = depth == 0 and times or math.ceil(need / r.qty[1])
        node.why = barrier(r, ctx)
        local order, each = {}, {}
        for _, part in ipairs(r.ingredients) do
            if not each[part] then order[#order + 1] = part end
            each[part] = (each[part] or 0) + 1
        end
        visiting[id] = true
        for _, part in ipairs(order) do
            local sub
            if not visiting[part] and depth < 7 then sub = pick(db, part, ctx, choices[part] or nil, visiting) end
            add(part, each[part] * node.synths, depth + 1, sub)
        end
        visiting[id] = nil
    end
    add(target.results[1], times * target.qty[1], 0, target)
    return out
end

-- Everything the plan uses that it does not make: { {id, need, have, missing}, ... }, short items first.
function M.shopping(plan, count_of, use_hq_crystal)
    local need, made, hq_of = {}, {}, {}
    for _, step in ipairs(plan.steps) do made[step.recipe.results[1]] = true end
    local function add(id, n) need[id] = (need[id] or 0) + n end
    for _, step in ipairs(plan.steps) do
        local r = step.recipe
        add(r.crystal, step.times)
        if use_hq_crystal then hq_of[r.crystal] = r.hqcrystal end
        for _, id in ipairs(r.ingredients) do
            if not made[id] then add(id, step.times) end
        end
    end
    -- a loop of recipes can leave something both made and short
    for id, n in pairs(plan.missing) do need[id] = need[id] or n end
    local list = {}
    for id, n in pairs(need) do
        local have = count_of(id) + (hq_of[id] and count_of(hq_of[id]) or 0)
        list[#list + 1] = { id = id, need = n, have = have, missing = plan.missing[id] or 0 }
    end
    table.sort(list, function (a, b)
        if (a.missing > 0) ~= (b.missing > 0) then return a.missing > 0 end
        return a.id < b.id
    end)
    return list
end

-- What a plan takes from stock: everything its steps use, less what they make. { [item] = n }
function M.from_stock(plan)
    local n = {}
    local function add(id, k) n[id] = (n[id] or 0) + k end
    for _, step in ipairs(plan.steps) do
        add(step.recipe.crystal, step.times)
        for _, id in ipairs(step.recipe.ingredients) do add(id, step.times) end
    end
    for _, step in ipairs(plan.steps) do add(step.recipe.results[1], -step.times * step.recipe.qty[1]) end
    for id, k in pairs(n) do
        if k <= 0 then n[id] = nil end
    end
    return n
end

-- The most synths of the target, up to times, that need nothing you lack; and that plan.
function M.feasible(db, target, times, ctx, choices, use_hq_crystal)
    local low, high, best = 0, times, nil
    while low < high do
        local mid = math.ceil((low + high) / 2)
        local plan = M.plan(db, target, mid, ctx, choices, use_hq_crystal)
        if next(plan.missing) == nil then low, best = mid, plan else high = mid - 1 end
    end
    return low, best
end

return M
