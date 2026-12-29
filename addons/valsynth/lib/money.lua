-- "What can I craft to make money": which recipes to look at, which categories and items a scan
-- has to ask about. No game API calls in here.
local recipedb = require('lib.recipedb')

local M = {}

-- The auction house categories, by the number the server gives them.
M.CATEGORIES = { 'Hand-to-Hand', 'Daggers', 'Swords', 'Great Swords', 'Axes', 'Great Axes', 'Scythes',
    'Polearms', 'Katana', 'Great Katana', 'Clubs', 'Staves', 'Ranged', 'Instruments', 'Ammunition',
    'Shields', 'Head', 'Body', 'Hands', 'Legs', 'Feet', 'Neck', 'Waist', 'Earrings', 'Rings', 'Back',
    [28] = 'White Magic', [29] = 'Black Magic', [30] = 'Summoning', [31] = 'Ninjutsu', [32] = 'Songs',
    [33] = 'Medicines', [34] = 'Furnishings', [35] = 'Crystals', [36] = 'Cards', [37] = 'Cursed Items',
    [38] = 'Smithing materials', [39] = 'Goldsmithing materials', [40] = 'Clothcraft materials',
    [41] = 'Leathercraft materials', [42] = 'Bonecraft materials', [43] = 'Woodworking materials',
    [44] = 'Alchemy materials', [45] = 'Geomancy', [46] = 'Misc.', [47] = 'Fishing Gear',
    [48] = 'Pet Items', [49] = 'Ninja Tools', [50] = 'Beast-made', [51] = 'Fish', [52] = 'Meat & Eggs',
    [53] = 'Seafood', [54] = 'Vegetables', [55] = 'Soups', [56] = 'Breads & Rice', [57] = 'Sweets',
    [58] = 'Drinks', [59] = 'Ingredients', [60] = 'Dice', [61] = 'Automatons', [62] = 'Grips',
    [63] = 'Alchemy 2', [64] = 'Misc. 2', [65] = 'Misc. 3' }

local function category_of(data, id) return data[id] and data[id].ah or 0 end

-- The categories any recipe result is listed in, in the server's order.
function M.result_categories(recipes, data)
    local seen, out = {}, {}
    for _, r in ipairs(recipes) do
        local c = category_of(data, r.results[1])
        if c > 0 and M.CATEGORIES[c] then seen[c] = true end
    end
    for c = 1, 65 do
        if seen[c] then out[#out + 1] = c end
    end
    return out
end

-- f: craft (0 = all), category (0 = all), text (part of a result's name), name_of(id), usable(recipe)
function M.matches(recipes, data, f)
    local out, text = {}, (f.text or ''):lower()
    for _, r in ipairs(recipes) do
        if (f.craft == 0 or r.skills[f.craft] > 0)
            and (f.category == 0 or category_of(data, r.results[1]) == f.category) and f.usable(r) then
            local named = text == ''
            for _, id in ipairs(named and {} or r.results) do
                if f.name_of(id):lower():find(text, 1, true) then
                    named = true
                    break
                end
            end
            if named then out[#out + 1] = r end
        end
    end
    return out
end

local function each_material(r, fn)
    fn(r.crystal)
    local cluster = recipedb.cluster_of(r.crystal)
    if cluster then fn(cluster) end
    for _, id in ipairs(r.ingredients) do fn(id) end
end

-- The categories a scan of these recipes has to count: what they make and what they use.
function M.scan_categories(recipes, data)
    local seen, out = {}, {}
    local function add(id)
        local c = category_of(data, id)
        if c > 0 and not seen[c] then
            seen[c] = true
            out[#out + 1] = c
        end
    end
    for _, r in ipairs(recipes) do
        add(r.results[1])
        each_material(r, add)
    end
    table.sort(out)
    return out
end

-- Every result with no fresh history: a sale is needed to price it and to tell how fast it moves,
-- however many are listed. rank(recipe) says what to ask first (lowest), then the scarcest.
function M.results_to_check(recipes, data, listed, rank, fresh)
    local best, out = {}, {}
    for _, r in ipairs(recipes) do
        local id = r.results[1]
        if category_of(data, id) > 0 and not fresh(id) then
            local n = rank(r)
            if not best[id] then out[#out + 1] = id end
            if not best[id] or n < best[id] then best[id] = n end
        end
    end
    table.sort(out, function (a, b)
        if best[a] ~= best[b] then return best[a] < best[b] end
        local x, y = listed(a) or 1e9, listed(b) or 1e9
        if x ~= y then return x < y end
        return a < b
    end)
    return out
end

-- For recipes whose result has sold: the materials and HQ results still to ask about. Recipes
-- for which first(recipe) is true come first, and among each lot what no NPC sells, because only
-- the auction house can price it.
function M.materials(recipes, data, sold, fresh, first)
    local seen, out = {}, {}
    for pass = 1, 2 do
        local needed, others = {}, {}
        local function add(id)
            if seen[id] or category_of(data, id) == 0 or fresh(id) then return end
            seen[id] = true
            local e = data[id]
            local list = (e.shop > 0 or e.guild > 0) and others or needed
            list[#list + 1] = id
        end
        for _, r in ipairs(recipes) do
            local early = not first or first(r) == true
            if early == (pass == 1) and sold(r.results[1]) then
                each_material(r, add)
                for tier = 2, 4 do add(r.results[tier]) end
            end
        end
        for _, list in ipairs({ needed, others }) do
            for _, id in ipairs(list) do out[#out + 1] = id end
        end
    end
    return out
end

return M
