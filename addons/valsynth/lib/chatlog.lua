-- Synth results in the chat log, spaced and coloured the way the craftmon addon does it.
local M = {}

local BAR = '\31\130=========================\31\07>>> '
local function colour(n, s) return '\31' .. string.char(n) .. s end

-- animation: the 0x030 result byte; name: what is being made, or nil.
function M.start(animation, name)
    local c, word = 5, 'High-Quality'
    if animation == 0 then c, word = 1, 'Normal Quality'
    elseif animation == 1 then c, word = 39, 'Break' end
    return BAR .. colour(c, word) .. (name and colour(1, '  ' .. name) or '')
end

local function progress(done, total)
    return total and total > 1 and colour(1, ('  (%d of %d)'):format(done, total)) or ''
end

function M.created(name, qty, tier, done, total)
    return BAR .. colour(1, 'Created: ') .. colour(36, ('%s x%d'):format(name, qty))
        .. (tier ~= 'NQ' and colour(5, '  ' .. tier) or '') .. progress(done, total)
end

function M.broke(lost, done, total)
    return BAR .. colour(39, 'Lost: ' .. (#lost > 0 and table.concat(lost, ', ') or 'only the crystal'))
        .. progress(done, total)
end

return M
