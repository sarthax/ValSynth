-- The craft queue's combined shopping list. No game API calls in here.
local M = {}

-- entries: { { recipe, count }, ... } in the order they will be made. What an earlier entry makes
-- (its normal result) is used by a later one, so it is not asked for again.
-- Returns the list { {id, need, have, missing}, ... }, short items first, and { [id] = need }.
function M.shopping(entries, count_of, use_hq_crystal)
    local need, made, hq_of = {}, {}, {}
    local function take(id, n)
        local from = math.min(made[id] or 0, n)
        if from > 0 then made[id] = made[id] - from end
        if n > from then need[id] = (need[id] or 0) + n - from end
    end
    for _, e in ipairs(entries) do
        local r = e.recipe
        take(r.crystal, e.count)
        if use_hq_crystal then hq_of[r.crystal] = r.hqcrystal end
        for _, id in ipairs(r.ingredients) do take(id, e.count) end
        made[r.results[1]] = (made[r.results[1]] or 0) + e.count * r.qty[1]
    end
    local list = {}
    for id, n in pairs(need) do
        local have = count_of(id) + (hq_of[id] and count_of(hq_of[id]) or 0)
        list[#list + 1] = { id = id, need = n, have = have, missing = math.max(0, n - have) }
    end
    table.sort(list, function (a, b)
        if (a.missing > 0) ~= (b.missing > 0) then return a.missing > 0 end
        return a.id < b.id
    end)
    return list, need
end

return M
