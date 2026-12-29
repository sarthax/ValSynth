-- Vana'diel day and moon, same arithmetic as DSP's vana_time.cpp.
local M = {}
local BASE = 1009810800
local DAY_SECONDS = 3456
-- In server order: day and element numbers are these positions, counted from 0.
M.DAYS = { 'Firesday', 'Earthsday', 'Watersday', 'Windsday', 'Iceday', 'Lightningday', 'Lightsday', 'Darksday' }

-- Day number (0-7) and the real seconds left in it.
function M.day(unix)
    local elapsed = (unix or os.time()) - BASE
    return math.floor(elapsed / DAY_SECONDS) % 8, DAY_SECONDS - elapsed % DAY_SECONDS
end

-- Moon percentage on a day counted from BASE, and whether it is growing; it changes only when the
-- day does.
local function moon_of(day)
    local m = (day + 38) % 84 -- 886 years of offset plus the server's +26
    local percent
    if m >= 42 then percent = math.floor(100 * ((m - 42) / 42) + 0.5)
    else percent = math.floor(100 * (1 - m / 42) + 0.5) end
    return percent, m >= 42
end

function M.now(unix)
    local day = math.floor(((unix or os.time()) - BASE) / DAY_SECONDS)
    return M.DAYS[day % 8 + 1], (moon_of(day))
end

-- Real seconds until a day accepted by wanted(day, moon) begins (0 if it is one now), that day
-- and its moon. Days repeat every 8 and the moon every 84, so 168 days cover every pairing.
function M.next(wanted, unix)
    unix = unix or os.time()
    local _, left = M.day(unix)
    local today = math.floor((unix - BASE) / DAY_SECONDS)
    for ahead = 0, 167 do
        local day, moon = (today + ahead) % 8, (moon_of(today + ahead))
        if wanted(day, moon) then
            return ahead == 0 and 0 or left + (ahead - 1) * DAY_SECONDS, day, moon
        end
    end
end

-- The Vana'diel day in progress and the ones after it: ahead 0, 1, 2, ...
function M.at(ahead, unix)
    local number = math.floor(((unix or os.time()) - BASE) / DAY_SECONDS) + ahead
    local moon, waxing = moon_of(number)
    return { start = BASE + number * DAY_SECONDS, day = number % 8, moon = moon, waxing = waxing }
end

function M.duration(seconds)
    local minutes = math.ceil(seconds / 60)
    if minutes < 60 then return minutes .. 'm' end
    return ('%dh %02dm'):format(math.floor(minutes / 60), minutes % 60)
end

return M
