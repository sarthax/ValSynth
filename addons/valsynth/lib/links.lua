-- Web pages for items and recipes. Nothing is fetched by the addon: a click opens your browser.
local M = {}

local VALHALLA = 'https://db.valhalla.group/'

local function encode(s)
    return (s:gsub('[^%w%-%._ ]', function (c) return ('%%%02X'):format(c:byte()) end):gsub(' ', '+'))
end

-- The title to search for, from the client's item name and its full log name. Short names are
-- sometimes abbreviated ("Dst. Water"); the log name is not, but starts "flask of" for some items.
function M.title(name, log_name)
    if name:find('%.') and log_name and log_name ~= '' then
        name = log_name:gsub('^%a+ of ', '')
    end
    return (name:gsub(' %+%d$', ''))
end

-- BG-Wiki pages live at /ffxi/<Title_With_Underscores>. The address is case-sensitive and log names
-- are lower case, so each word is capitalised apart from the joining words.
local SMALL = { of = true, the = true, ['and'] = true, de = true, ['in'] = true, on = true }
function M.bgwiki(title)
    local page = title:gsub('()(%a[%a\']*)', function (at, word)
        if at > 1 and SMALL[word] then return word end
        return word:sub(1, 1):upper() .. word:sub(2)
    end)
    page = page:gsub(' ', '_'):gsub('[^%w%-%._:]', function (c) return ('%%%02X'):format(c:byte()) end)
    return 'https://www.bg-wiki.com/ffxi/' .. page
end
function M.fandom(title) return 'https://ffxiclopedia.fandom.com/wiki/Special:Search?go=Go&search=' .. encode(title) end

-- The Valhalla database uses the same item and recipe numbers as DSP.
function M.item(id) return VALHALLA .. 'item_display.php?id=' .. id end
function M.synth(id) return VALHALLA .. 'synth_display.php?id=' .. id end

return M
