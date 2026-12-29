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

-- Both wikis go straight to the page when the title matches, and search when it does not.
function M.bgwiki(title) return 'https://www.bg-wiki.com/index.php?search=' .. encode(title) .. '&go=Go' end
function M.fandom(title) return 'https://ffxiclopedia.fandom.com/wiki/Special:Search?go=Go&search=' .. encode(title) end

-- The Valhalla database uses the same item and recipe numbers as DSP.
function M.item(id) return VALHALLA .. 'item_display.php?id=' .. id end
function M.synth(id) return VALHALLA .. 'synth_display.php?id=' .. id end

return M
