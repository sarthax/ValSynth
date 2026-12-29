-- Recipes learned from synth results. No game API calls in here.
local recipedb = require('lib.recipedb')

local M = {}

M.first_id = 900000

local function join(list) return table.concat(list, ',') end

-- A database line. A ninth field '?' means the skill levels are not known.
function M.line(r)
    local line = table.concat({ r.id, r.desynth and 0 or 1, r.keyitem or 0, join(r.skills),
        join({ r.crystal, r.hqcrystal }), join(r.ingredients), join(r.results), join(r.qty) }, ';')
    return r.level_unknown and (line .. ';?') or line
end

local function copy(r)
    local out = {}
    for k, v in pairs(r) do
        if type(v) == 'table' then
            out[k] = {}
            for i, x in ipairs(v) do out[k][i] = x end
        else
            out[k] = v
        end
    end
    return out
end

local function listed(r, item, qty)
    for i = 1, 4 do
        if r.results[i] == item and r.qty[i] == qty then return true end
    end
    return false
end

-- A recipe nobody listed: all four results start as the one seen.
local function new_recipe(db, attempt, outcome)
    local element = recipedb.element_of(attempt.crystal)
    if not element or #attempt.items == 0 then return nil end
    local id = M.first_id
    while db.by_id[id] do id = id + 1 end
    -- The server says which crafts took part, not the levels they need.
    local skills, any = { 0, 0, 0, 0, 0, 0, 0, 0 }, false
    for _, skill in ipairs(outcome.skills or {}) do skills[skill - 48], any = 1, true end
    if not any then return nil end
    local ingredients = {}
    for i, v in ipairs(attempt.items) do ingredients[i] = v end
    table.sort(ingredients)
    return { id = id, desynth = false, keyitem = 0, skills = skills, crystal = 4095 + element,
        hqcrystal = 4237 + element, ingredients = ingredients, level_unknown = true,
        results = { outcome.item, outcome.item, outcome.item, outcome.item },
        qty = { outcome.qty, outcome.qty, outcome.qty, outcome.qty } }
end

-- What a finished synth teaches: the recipe to save, or nil if it matched what is known.
-- attempt: recipe (may be nil), crystal, items. outcome: success, item, qty, skills, animation.
function M.observe(db, attempt, outcome)
    if not outcome.success or outcome.item == 0 then return nil end
    local known, animation = attempt.recipe, outcome.animation
    if not known then return new_recipe(db, attempt, outcome) end
    local nq = animation == 0
    if nq then
        if known.results[1] == outcome.item and known.qty[1] == outcome.qty then return nil end
    elseif listed(known, outcome.item, outcome.qty) or not animation then
        return nil
    end
    local r = copy(known)
    -- The server does not say which HQ tier it was: take the first tier still unseen, else HQ1.
    local slot = 1
    if not nq then
        slot = 2
        for i = 2, 4 do
            if r.results[i] == r.results[1] and r.qty[i] == r.qty[1] then slot = i; break end
        end
    end
    r.results[slot], r.qty[slot] = outcome.item, outcome.qty
    return r
end

-- The learned file's lines with this recipe added or replaced.
function M.merge(lines, recipe)
    local out, done, line = {}, false, M.line(recipe)
    for _, old in ipairs(lines) do
        if tonumber(old:match('^(%d+);')) == recipe.id then
            if not done then out[#out + 1] = line end
            done = true
        else
            out[#out + 1] = old
        end
    end
    if not done then out[#out + 1] = line end
    return out
end

return M
