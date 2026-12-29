-- Recipe data: loading, lookup and search. No game API calls in here.
local M = {}

M.crafts = { 'Woodworking', 'Smithing', 'Goldsmithing', 'Clothcraft', 'Leathercraft', 'Bonecraft', 'Alchemy', 'Cooking' }
M.elements = { 'Fire', 'Ice', 'Wind', 'Earth', 'Lightning', 'Water', 'Light', 'Dark' }

-- Element index (1-8) of a crystal item id: normal, high quality, or the 6506 set.
function M.element_of(crystal)
    for _, base in ipairs({ 4096, 4238, 6506 }) do
        if crystal >= base and crystal < base + 8 then return crystal - base + 1 end
    end
    return nil
end

function M.key(crystal, ingredients)
    local sorted = {}
    for _, id in ipairs(ingredients) do
        if id ~= 0 then sorted[#sorted + 1] = id end
    end
    table.sort(sorted)
    return tostring(M.element_of(crystal) or crystal) .. ':' .. table.concat(sorted, ',')
end

local function numbers(text)
    local out = {}
    for n in text:gmatch('%d+') do out[#out + 1] = tonumber(n) end
    return out
end

function M.parse_line(line)
    local f = {}
    for part in (line .. ';'):gmatch('([^;]*);') do f[#f + 1] = part end
    if #f < 8 then return nil end
    local crystals = numbers(f[5])
    local recipe = {
        id = tonumber(f[1]), desynth = f[2] == '0', keyitem = tonumber(f[3]),
        skills = numbers(f[4]), crystal = crystals[1], hqcrystal = crystals[2],
        ingredients = numbers(f[6]), results = numbers(f[7]), qty = numbers(f[8]),
    }
    if not recipe.id or #recipe.skills ~= 8 or not recipe.crystal or #recipe.ingredients == 0
        or #recipe.results ~= 4 or #recipe.qty ~= 4 then
        return nil
    end
    table.sort(recipe.ingredients)
    recipe.level_unknown = f[9] == '?' or nil
    recipe.key = M.key(recipe.crystal, recipe.ingredients)
    return recipe
end

-- Build the database from layers of lines (iterators; nil is skipped), later layers winning.
-- A later line replaces the recipe with the same id (or adds one); "-123" deletes id 123.
function M.build(...)
    local by_id, order, bad, layer_of = {}, {}, {}, {}
    local function feed(lines, layer)
        for line in lines do
            line = line:gsub('%s+$', '')
            local removed = line:match('^%-(%d+)$')
            if removed then
                by_id[tonumber(removed)] = nil
            elseif line ~= '' and line:sub(1, 1) ~= '#' then
                local recipe = M.parse_line(line)
                if recipe then
                    if by_id[recipe.id] == nil then order[#order + 1] = recipe.id end
                    by_id[recipe.id], layer_of[recipe.id] = recipe, layer
                else
                    bad[#bad + 1] = line
                end
            end
        end
    end
    for layer = 1, select('#', ...) do
        local lines = select(layer, ...)
        if lines then feed(lines, layer) end
    end

    local db = { list = {}, by_key = {}, by_id = by_id, bad = bad }
    local seen = {}
    for _, id in ipairs(order) do
        local recipe = by_id[id]
        if recipe and not seen[id] then
            seen[id] = true
            db.list[#db.list + 1] = recipe
            -- The same crystal and ingredients: the later layer is the one the server uses.
            local other = db.by_key[recipe.key]
            if other == nil or layer_of[id] > layer_of[other.id] then db.by_key[recipe.key] = recipe end
        end
    end
    return db
end

function M.level(recipe)
    local best, craft = 0, 1
    for i = 1, 8 do
        if recipe.skills[i] > best then best, craft = recipe.skills[i], i end
    end
    return best, craft
end

-- How many of each item one synth consumes, crystal not included.
function M.needs(recipe)
    local out = {}
    for _, id in ipairs(recipe.ingredients) do out[id] = (out[id] or 0) + 1 end
    return out
end

-- A cluster is used as an item and becomes this many of its crystal. HQ crystals have none.
M.PER_CLUSTER = 12

function M.cluster_of(crystal)
    if crystal >= 4096 and crystal <= 4103 then return crystal + 8 end
end

-- How many synths the given counts allow.
function M.craftable(recipe, count_of, use_hq_crystal)
    local crystals = count_of(recipe.crystal)
    if use_hq_crystal then crystals = crystals + count_of(recipe.hqcrystal) end
    local best = crystals
    for id, n in pairs(M.needs(recipe)) do
        best = math.min(best, math.floor(count_of(id) / n))
    end
    return best
end

-- Recipe level against the character's level, following the DSP rules (no gear, day or moon).
-- Returns a table: ok (server accepts), success (percent), hq (percent, main craft only).
function M.odds(recipe, skill_of)
    local ok, success, can_hq, hq = true, 1, true, 0
    local _, main = M.level(recipe)
    local lightning = M.element_of(recipe.crystal) == 5
    for i = 1, 8 do
        local need = recipe.skills[i]
        if need > 0 then
            local diff = need - skill_of(i)
            if diff > 15 then ok = false end
            local chance
            if diff <= 0 then
                chance = 0.95
                if diff > -11 and lightning then chance = chance - 0.2 end
                if i == main then
                    if diff > -11 then hq = 1.5 elseif diff > -31 then hq = 10 elseif diff > -51 then hq = 30 else hq = 50 end
                end
            else
                chance = math.max(0.05, 0.95 - diff / 10 - (lightning and 0.2 or 0))
                can_hq = false
            end
            success = success * chance
        end
    end
    return { ok = ok, success = success * 100, hq = can_hq and hq or 0 }
end

-- The element strong against each element, by number (DSP synthutils.cpp).
local STRONG = { [0] = 2, 3, 5, 4, 0, 1, 7, 6 }
-- Crystals are not numbered like days: M.elements position -> day of the same element.
local DAY_OF = { 0, 4, 3, 1, 5, 2, 6, 7 }

-- The day number of a crystal's element, and of the element a facing belongs to.
function M.element_day(crystal) return DAY_OF[M.element_of(crystal) or 0] end

-- What a day (0-7) does to a synth with this crystal, in the server's order of checks:
-- 'hq' (HQ rate x4/3, recipe one level harder), 'safe' (one level easier, HQ rate x2/3) or nil.
function M.day_effect(recipe, day)
    local element = DAY_OF[M.element_of(recipe.crystal) or 0]
    if not element then return nil end
    if element == day then return 'safe' end
    if STRONG[element] == day then return 'hq' end
    if STRONG[day] == element or day == 6 then return 'safe' end
    if day == 7 then return 'hq' end
    return nil
end

-- goal: 'any', 'hq', 'safe' or a day name.
function M.day_matches(recipe, day, goal, day_names)
    if goal == 'hq' or goal == 'safe' then return M.day_effect(recipe, day) == goal end
    for i, name in ipairs(day_names) do
        if goal == name then return day == i - 1 end
    end
    return true
end

-- goal: 'any', 'hq' (moon at most limit %) or 'safe' (moon at least 100 - limit %).
function M.moon_matches(percent, goal, limit)
    if goal == 'hq' then return percent <= limit end
    if goal == 'safe' then return percent >= 100 - limit end
    return true
end

-- The eight facings, in the order of the server's sectors, and the day of each one's element.
M.FACINGS = { 'SE', 'S', 'SW', 'W', 'NW', 'N', 'NE', 'E' }
local FACING_ELEMENT = { 3, 1, 5, 2, 0, 7, 6, 4 }

function M.facing_element(name)
    for i, facing in ipairs(M.FACINGS) do
        if facing == name then return FACING_ELEMENT[i] end
    end
end

-- Facing name for a rotation byte, as synthutils.cpp divides them (SE also takes due east).
function M.facing(rotation)
    return M.FACINGS[math.floor(math.max(rotation - 16, 0) / 32) + 1]
end

-- Yaw in radians (-pi to pi) for the middle of a facing's sector. East is narrow and sits below 0,
-- because the server counts 0-15 as SE.
function M.yaw_of(facing)
    for i, name in ipairs(M.FACINGS) do
        if name == facing then
            local rotation = i == 8 and 248 or i * 32
            if rotation > 128 then rotation = rotation - 256 end
            return rotation * math.pi / 128
        end
    end
end

-- The facing of the crystal's own element, which makes the recipe half a level easier.
function M.best_facing(recipe)
    local element = DAY_OF[M.element_of(recipe.crystal) or 0]
    for i, e in ipairs(FACING_ELEMENT) do
        if e == element then return M.FACINGS[i] end
    end
end

-- Rings that stop a craft from HQing, in the order of M.crafts (Carpenter's ... Chef's), and the two
-- that stop every craft (Artificer's, Orvail). One matching ring blocks HQ for the whole synth.
M.RINGS = { 15819, 15820, 15821, 15822, 15823, 15824, 15825, 15826 }
M.ALL_RINGS = { 28587, 27591 }

-- True for a ring that blocks HQ.
function M.is_anti_hq(id)
    for _, list in ipairs({ M.RINGS, M.ALL_RINGS }) do
        for _, ring in ipairs(list) do
            if ring == id then return true end
        end
    end
    return false
end

-- The recipe's primary and secondary crafts (indices into M.crafts), highest requirement first.
function M.main_crafts(recipe)
    local out = {}
    for i = 1, 8 do
        if recipe.skills[i] > 0 then out[#out + 1] = i end
    end
    table.sort(out, function (a, b)
        if recipe.skills[a] ~= recipe.skills[b] then return recipe.skills[a] > recipe.skills[b] end
        return a < b
    end)
    return { out[1], out[2] }
end

-- The rings to wear for this recipe out of those owned (id -> true); empty if none would block HQ.
function M.rings_for(recipe, owned)
    local out = {}
    for _, craft in ipairs(M.main_crafts(recipe)) do
        if owned[M.RINGS[craft]] then out[#out + 1] = M.RINGS[craft] end
    end
    for _, id in ipairs(M.ALL_RINGS) do
        if #out == 0 and owned[id] then out[1] = id end
    end
    return out
end

-- filter: text, by ('any'|'result'|'ingredient'), craft (0 = all), min, max, have (bool), within (bool),
--         hide_desynth (bool), favorites (set of recipe ids: listed first), only_favorites (bool)
-- ctx: name_of(id), count_of(id), skill_of(craft)
function M.search(db, filter, ctx, limit)
    local out, total = {}, 0
    local text = (filter.text or ''):lower()
    local cache = db.names or {}
    db.names = cache
    local function lower_name(id)
        local n = cache[id]
        if not n then
            n = ctx.name_of(id):lower()
            cache[id] = n
        end
        return n
    end
    local function any_match(ids)
        for _, id in ipairs(ids) do
            if lower_name(id):find(text, 1, true) then return true end
        end
        return false
    end
    for _, r in ipairs(db.list) do
        local level, craft = M.level(r)
        local good = true
        if filter.craft and filter.craft > 0 then
            good = r.skills[filter.craft] > 0
            level = r.skills[filter.craft]
        end
        if filter.hide_desynth and r.desynth then good = false end
        if filter.only_favorites and not (filter.favorites and filter.favorites[r.id]) then good = false end
        if good and filter.min and level < filter.min then good = false end
        if good and filter.max and filter.max > 0 and level > filter.max then good = false end
        if good and filter.within and not M.odds(r, ctx.skill_of).ok then good = false end
        if good and text ~= '' then
            local by = filter.by or 'any'
            good = (by ~= 'ingredient' and any_match(r.results)) or (by ~= 'result' and any_match(r.ingredients))
        end
        if good and filter.have and M.craftable(r, ctx.supply_of or ctx.count_of, filter.use_hq_crystal) < 1 then good = false end
        if good then
            total = total + 1
            out[#out + 1] = { recipe = r, level = level, craft = craft }
        end
    end
    local fav = filter.favorites or {}
    table.sort(out, function (a, b)
        local fa, fb = fav[a.recipe.id] == true, fav[b.recipe.id] == true
        if fa ~= fb then return fa end
        if a.level ~= b.level then return a.level < b.level end
        return a.recipe.id < b.recipe.id
    end)
    if limit then
        for i = #out, limit + 1, -1 do out[i] = nil end
    end
    return out, total
end

return M
