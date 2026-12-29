-- The chances of each result, worked out the way DSP's synthutils.cpp rolls them.
-- No game API calls in here.
local recipedb = require('lib.recipedb')

local M = {}

-- The element strong against each element, by day number.
local STRONG = { [0] = 2, 3, 5, 4, 0, 1, 7, 6 }
local LIGHTNING, LIGHTSDAY, DARKSDAY = 5, 6, 7
local HQ_BASE = { 0.015, 0.10, 0.30, 0.50 } -- by levels over the recipe: 0-10, 11-30, 31-50, 51+

-- o.skill[craft], o.bonus[craft]   levels, and what gear or imagery adds
-- o.day (0-7), o.moon (percent), o.facing (name)   each nil when it is to have no effect
-- o.rings[craft]   an anti-HQ ring covers that craft
-- o.success        extra success rate, percent
-- o.hq_food        the HQ chance is multiplied by 1 + hq_food/100
-- o.aura           points taken off ingredient loss (moghancement)
-- o.loss_cut       list of percents each taking that share off ingredient loss
-- Returns percentages of all attempts (breaks, nq, hq1, hq2, hq3, hq, success), ok (the server
-- accepts the synth) and crafts = { {craft, need, have, diff, success}, ... }.
function M.chances(recipe, o)
    local element = recipedb.element_day(recipe.crystal)
    local facing = o.facing and recipedb.facing_element(o.facing)
    local _, main = recipedb.level(recipe)
    local out = { ok = true, crafts = {} }
    local success, hq_rate, can_hq, hardest = 1, 0, true, 0
    for i = 1, 8 do
        local need = recipe.skills[i]
        if need > 0 then
            local skill = o.skill[i] or 0
            local have = skill + (o.bonus and o.bonus[i] or 0)
            -- The server refuses on skill alone, without gear.
            if need - skill > 15 then out.ok = false end
            local diff = need - have
            if element and o.day then
                if element == o.day then diff = diff - 1
                elseif STRONG[element] == o.day then diff = diff + 1
                elseif STRONG[o.day] == element or o.day == LIGHTSDAY then diff = diff - 1
                elseif o.day == DARKSDAY then diff = diff + 1 end
            end
            if o.moon then diff = diff - (o.moon - 50) / 50 end
            if element and facing then
                if element == facing then diff = diff - 0.5
                elseif STRONG[element] == facing then diff = diff + 0.5 end
            end

            local chance, tier = 0.95, nil
            local lightning = element == LIGHTNING and 0.2 or 0
            if diff <= 0 then
                if diff > -11 then tier, chance = 1, chance - lightning
                elseif diff > -31 then tier = 2
                elseif diff > -51 then tier = 3
                else tier = 4 end
            else
                chance = math.max(0.05, 0.95 - diff / 10 - lightning)
                can_hq = false
            end
            chance = chance + (o.success or 0) / 100
            if o.rings and o.rings[i] then
                chance = chance + 0.01
                can_hq = false
            end
            chance = math.max(0, math.min(chance, 0.99))
            success = success * chance
            hardest = math.max(hardest, diff)

            -- HQ is rolled when the main craft is reached; the server goes through the crafts in
            -- order, so a later craft that is too hard no longer takes it away.
            if i == main and tier and can_hq then
                local rate = HQ_BASE[tier]
                if o.moon then rate = rate * (1 - (o.moon - 50) / 150) end
                if element and o.day then
                    if element == o.day then rate = rate * 2 / 3
                    elseif STRONG[element] == o.day then rate = rate * 4 / 3
                    elseif STRONG[o.day] == element or o.day == LIGHTSDAY then rate = rate * 2 / 3
                    elseif o.day == DARKSDAY then rate = rate * 4 / 3 end
                end
                hq_rate = math.max(0, math.min(rate, 0.5))
            end
            out.crafts[#out.crafts + 1] = { craft = i, need = need, have = have, diff = diff, success = chance * 100 }
        end
    end
    hq_rate = hq_rate * (1 + (o.hq_food or 0) / 100)
    local hq = success * hq_rate * 100
    -- The chance each ingredient is lost when the synth breaks.
    local loss = math.max(0, 15 - (o.aura or 0) + hardest * 5)
    for _, cut in ipairs(o.loss_cut or {}) do loss = loss * (1 - cut / 100) end
    out.loss = math.min(loss, 100)
    out.success, out.breaks = success * 100, (1 - success) * 100
    out.hq, out.nq = hq, success * 100 - hq
    out.hq1, out.hq2, out.hq3 = hq * 12 / 16, hq * 3 / 16, hq / 16
    return out
end

return M
