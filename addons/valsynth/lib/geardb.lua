-- Skill gear from DSP item_mods.sql: { item id, slot, craft, bonus }. Weapons are left out, because
-- changing them loses TP.
local recipedb = require('lib.recipedb')

local M = {}

M.ITEMS = {
    { 14392, 'body', 1, 1 },
    { 14393, 'body', 2, 1 },
    { 14394, 'body', 3, 1 },
    { 14395, 'body', 4, 1 },
    { 14396, 'body', 5, 1 },
    { 14397, 'body', 6, 1 },
    { 14398, 'body', 7, 1 },
    { 14399, 'body', 8, 1 },
    { 11329, 'body', 1, 1 },
    { 11330, 'body', 2, 1 },
    { 11331, 'body', 3, 1 },
    { 11332, 'body', 4, 1 },
    { 11333, 'body', 5, 1 },
    { 11334, 'body', 6, 1 },
    { 11335, 'body', 7, 1 },
    { 11336, 'body', 8, 1 },
    { 10948, 'neck', 1, 2 },
    { 10949, 'neck', 2, 2 },
    { 10950, 'neck', 3, 2 },
    { 10951, 'neck', 4, 2 },
    { 10952, 'neck', 5, 2 },
    { 10953, 'neck', 6, 2 },
    { 10954, 'neck', 7, 2 },
    { 10955, 'neck', 8, 2 },
    { 14830, 'hands', 1, 1 },
    { 14831, 'hands', 2, 1 },
    { 14832, 'hands', 5, 1 },
    { 13945, 'head', 3, 1 },
    { 13946, 'head', 4, 1 },
    { 13947, 'head', 6, 1 },
    { 13948, 'head', 8, 1 },
    { 26424, 'sub', 1, 1 },
    { 26434, 'sub', 3, 1 },
    { 26439, 'sub', 4, 1 },
    { 26444, 'sub', 5, 1 },
    { 26449, 'sub', 6, 1 },
    { 26454, 'sub', 7, 1 },
    { 26459, 'sub', 8, 1 },
    { 26429, 'sub', 6, 1 },
}

-- Weapons that add skill. They count while you hold them but are never swapped in.
M.WEAPONS = {
    { 16924, 'main', 8, 3 }, -- Hocho
    { 17058, 'main', 7, 1 }, -- Caduceus
}

M.SLOTS = { 'sub', 'head', 'body', 'hands', 'neck' }

-- The best owned item for each slot, { slot = id }. The recipe's main craft counts most.
function M.best(recipe, owned)
    local _, main = recipedb.level(recipe)
    local out, score = {}, {}
    for _, item in ipairs(M.ITEMS) do
        local id, slot, craft, bonus = item[1], item[2], item[3], item[4]
        if owned[id] and recipe.skills[craft] > 0 then
            local value = bonus * (craft == main and 10 or 1)
            if value > (score[slot] or 0) then out[slot], score[slot] = id, value end
        end
    end
    return out
end

return M
