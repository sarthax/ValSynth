-- Which recipes can still raise a craft, and how fast: DSP's doSynthSkillUp with Valhalla's rates.
-- No game API calls in here.
local recipedb = require('lib.recipedb')
local odds = require('lib.odds')

local M = {}

local CHANCE_MULTIPLIER = 2.6 -- craft_chance_multiplier
M.RATE = 2.5           -- Valhalla: skill-up rate, on the size of each skill-up
M.EXP_PER_TENTH = 100  -- Valhalla: EXP for each 0.1 skill gained
local LARGEST = 9      -- DSP never gives more than 0.9 at once
-- The chance of one more tenth, by how hard the recipe is: tier 1..5.
local MORE = { 0.2, 0.3, 0.5, 0.7, 0.9 }

local function tier(diff)
    if diff >= 10 then return 5 end
    if diff >= 8 then return 4 end
    if diff >= 5 then return 3 end
    if diff >= 3 then return 2 end
    return 1
end

-- Average size of one skill-up, in tenths.
function M.amount(diff)
    local total, reach, t = 1, 1, tier(diff)
    for _ = 1, 4 do
        reach = reach * (MORE[t] or 0)
        total, t = total + reach, t - 1
    end
    return total
end

-- Average skill gained per synth, in levels. diff: recipe level minus your level without gear.
-- success: chance the synth works, 0-1. bonus: skill-up percent from food.
function M.gain(diff, level, success, bonus)
    if diff <= 0 or diff > 15 then return 0 end
    local chance = diff * (CHANCE_MULTIPLIER - math.log(1.2 + math.floor(level / 10))) / 10 + (bonus or 0) / 100
    chance = math.max(0, math.min(chance, 1))
    local tried = success * chance
    -- A break can still teach, at half the chance. DSP stops that past 5 levels up; the Valhalla
    -- forum guide says it happens at any level.
    tried = tried + (1 - success) * chance / 2
    return tried * math.min(M.amount(diff) * M.RATE, LARGEST) / 10
end

-- EXP that goes with a skill gain in levels.
function M.exp(gain) return gain * 10 * M.EXP_PER_TENTH end

-- The level cap the next rank test lifts (10, 20 ... 100), or nil when there is none left.
-- rank: the guild rank if the game gives it, 0 = cap 10.
function M.next_cap(level, rank)
    local cap = rank and (rank + 1) * 10 or math.max(10, math.ceil(level / 10) * 10)
    if cap <= 100 then return cap end
end

-- Recipes by what they make (synth) and by what they break (desynth), the easiest of each.
function M.index(db)
    local made, broken = {}, {}
    local function keep(t, id, r)
        if not t[id] or recipedb.level(r) < recipedb.level(t[id]) then t[id] = r end
    end
    for _, r in ipairs(db.list) do
        if r.desynth then keep(broken, r.ingredients[1], r) else keep(made, r.results[1], r) end
    end
    return made, broken
end

-- ctx: skill_of(craft), has_keyitem(id), gear(recipe) -> { [craft] = bonus }, count_of(id),
--      success and skillup (percent, from food), use_hq_crystal, materials_only.
-- Returns rows { recipe, level, diff, success, gain, can }, fastest first.
function M.plan(db, craft, ctx)
    local rows, level = {}, ctx.skill_of(craft)
    local skills = {}
    for i = 1, 8 do skills[i] = ctx.skill_of(i) end
    for _, r in ipairs(db.list) do
        local diff = r.skills[craft] - level
        if r.skills[craft] > 0 and diff > 0 and diff <= 15 and not r.desynth and not r.level_unknown
            and (r.keyitem == 0 or ctx.has_keyitem(r.keyitem)) then
            local can = recipedb.craftable(r, ctx.count_of, ctx.use_hq_crystal)
            if can > 0 or not ctx.materials_only then
                local c = odds.chances(r, { skill = skills, bonus = ctx.gear(r), success = ctx.success })
                if c.ok then
                    rows[#rows + 1] = { recipe = r, level = r.skills[craft], diff = diff, success = c.success,
                        gain = M.gain(diff, level, c.success / 100, ctx.skillup), can = can }
                end
            end
        end
    end
    table.sort(rows, function (a, b)
        if a.gain ~= b.gain then return a.gain > b.gain end
        if (a.can > 0) ~= (b.can > 0) then return a.can > 0 end
        return a.recipe.id < b.recipe.id
    end)
    return rows
end

return M
