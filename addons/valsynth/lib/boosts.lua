-- Everything besides skill, day, moon and rings that changes a synth.
-- "server" numbers are what DSP's code applies. "retail" numbers are BG Wiki's: DSP's code has no
-- effect for them (the rusk scripts are empty), so a server has to have added them itself.
local M = {}

M.KUPO_MASQUE = 25645
M.FOOD_BUFF = 251

-- success: flat percent added to each craft's success (server). skillup: percent (server).
-- hq: the HQ chance is multiplied by 1 + hq/100. loss: ingredient loss by 1 - loss/100. (retail)
M.FOODS = {
    { id = 5782, name = 'Sugar Rusk', hq = 1, loss = 2 },
    { id = 5783, name = 'Chocolate Rusk', hq = 2, loss = 4 },
    { id = 6066, name = 'Tiny Rusk', hq = 2, loss = 4 },
    { id = 5784, name = 'Coconut Rusk', hq = 3, loss = 6 },
    { id = 5779, name = 'Cherry Macaron', success = 3, skillup = 3 },
    { id = 5780, name = 'Coffee Macaron', success = 5, skillup = 5 },
    { id = 5781, name = 'Kitron Macaron', success = 7, skillup = 7 },
}

function M.food(id)
    for _, f in ipairs(M.FOODS) do
        if f.id == id then return f end
    end
end

-- What a food does, in words.
function M.describe(f)
    if f.hq then return ('%s (HQ x%.2f, loss x%.2f; retail)'):format(f.name, 1 + f.hq / 100, 1 - f.loss / 100) end
    return ('%s (success +%d%%, skill-up +%d%%)'):format(f.name, f.success, f.skillup)
end

-- Guild support and craft belts: skill added by the imagery effect.
M.SUPPORT = { 0, 1, 3 }
M.SUPPORT_ITEMS = 'No support\0Free support +1 (2 min)\0Advanced support or craft belt +3\0'

-- Key items that lower ingredient loss inside your own Mog House, in percentage points.
M.AURAS = { 0, 5, 7.5, 10 }
M.AURA_ITEMS = 'No moghancement\0Elemental Moghancement (crystal element)\0Moglification\0Mega Moglification\0'

M.ARTISAN = 20 -- Super Kupower Artisan's Advantage: percent off ingredient loss, with +3 support

-- Worn rings that stop HQ in every craft (DSP gives them all eight anti-HQ mods).
M.NO_HQ_RINGS = { [27591] = 'Orvail Ring', [28587] = "Artificer's Ring" }

return M
