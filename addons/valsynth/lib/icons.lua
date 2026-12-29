-- Item icons, read from the game's own item files. The icon stored there is not a picture file (a
-- flag byte and a 16 letter name come before the bitmap), so it is rewritten as one for Direct3D.
local M = {}

-- First id, last id and ROM file of each run of items.
local FILES = {
    { 0, 4095, '118/106' }, { 4096, 8191, '118/107' }, { 8192, 8703, '118/110' }, { 8704, 10239, '301/115' },
    { 10240, 16383, '118/109' }, { 16384, 23039, '118/108' }, { 23040, 28671, '286/73' },
    { 28672, 29695, '217/21' },
}
local RECORD, ICON_AT = 0xC00, 0x280

-- The file holding an item and where its icon block starts in it.
function M.locate(id)
    for _, f in ipairs(FILES) do
        if id >= f[1] and id <= f[2] then return f[3], (id - f[1]) * RECORD + ICON_AT end
    end
    return nil
end

-- Item files are stored with the bits of every byte rotated.
function M.decode(bytes)
    return (bytes:gsub('.', function (c)
        local b = c:byte()
        return string.char(math.floor(b / 32) + b * 8 % 256)
    end))
end

-- A 32 bit TGA from a decoded icon block: flag 0x91, name, 40 byte bitmap header, 256 colors
-- (blue, green, red, alpha out of 128), then 32 rows of 32 pixels from the bottom up.
function M.tga(block)
    if not block or #block < 2105 or block:byte(1) ~= 0x91 or block:byte(32) ~= 8 then return nil end
    local colors = {}
    for i = 0, 255 do
        local at = 58 + i * 4
        local blue, green, red, alpha = block:byte(at, at + 3)
        colors[i] = string.char(blue, green, red, math.min(255, alpha * 2))
    end
    local out = { string.char(0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 32, 0, 32, 0, 32, 8) }
    for i = 1082, 2105 do out[#out + 1] = colors[block:byte(i)] end
    return table.concat(out)
end

local ffi, device
local cache = {}
local setup_error
local drawn, draw_error = 0, nil

local ok, why = pcall(function ()
    ffi = require('ffi')
    device = require('d3d8').get_device()
end)
if not ok then setup_error = tostring(why) end

-- The folder the game runs from, where its item files are.
local folder
local function game_folder()
    if folder then return folder end
    pcall(ffi.cdef, 'void* __stdcall GetModuleHandleA(const char* name);')
    pcall(ffi.cdef, 'unsigned long __stdcall GetModuleFileNameA(void* module, char* name, unsigned long size);')
    local module = ffi.C.GetModuleHandleA('FFXiMain.dll')
    local name = ffi.new('char[520]')
    local length = ffi.C.GetModuleFileNameA(module, name, 519)
    folder = ffi.string(name, length):match('^(.*[\\/])')
    return folder
end

-- note(text), if given, hears about each step, for /vs icons.
local function load(id, note)
    note = note or function () end
    local rom, at = M.locate(id)
    if not rom then note('no item file holds item ' .. id) return false end
    local path = game_folder() .. 'ROM\\' .. rom:gsub('/', '\\') .. '.DAT'
    local file = io.open(path, 'rb')
    if not file then note('cannot open ' .. path) return false end
    file:seek('set', at + 4)
    local block = file:read(2105)
    file:close()
    local picture = M.tga(block and M.decode(block))
    if not picture then note('no picture for item ' .. id .. ' in ' .. path) return false end
    note(('item %d read from %s'):format(id, path))
    local out = ffi.new('IDirect3DTexture8*[1]')
    local C = ffi.C
    local result = C.D3DXCreateTextureFromFileInMemoryEx(device, picture, #picture, 0xFFFFFFFF, 0xFFFFFFFF, 1, 0,
        C.D3DFMT_A8R8G8B8, C.D3DPOOL_MANAGED, C.D3DX_DEFAULT, C.D3DX_DEFAULT, 0, nil, nil, out)
    if result ~= C.S_OK then
        note('making the texture failed, code ' .. tostring(result))
        return false
    end
    local texture = require('d3d8').gc_safe_release(ffi.cast('IDirect3DTexture8*', out[0]))
    local pointer = tonumber(ffi.cast('uint32_t', texture))
    note(('texture made at 0x%X'):format(pointer))
    return { texture = texture, pointer = pointer }
end

-- The ImGui texture id for an item, or nil.
function M.get(id)
    if setup_error or not id or id == 0 then return nil end
    local entry = cache[id]
    if entry == nil then
        local good, value = pcall(load, id)
        entry = good and value or false
        cache[id] = entry
    end
    return entry and entry.pointer or nil
end

-- Draws the icon and stays on the same line; a failure is kept for /vs icons.
function M.draw(imgui, id, size)
    local pointer = M.get(id)
    if not pointer then return end
    local good, problem = pcall(imgui.Image, pointer, { size, size })
    if good then drawn = drawn + 1 else draw_error = tostring(problem) end
    imgui.SameLine()
end

-- Tries one item from the start, saying how far it gets.
function M.diagnose(id, say)
    if setup_error then say('setting up graphics failed: ' .. setup_error) return end
    say('graphics set up, device ' .. tostring(device))
    local good, value = pcall(load, id, say)
    if not good then say('error: ' .. tostring(value)) end
    say(('%d icons drawn since loading%s'):format(drawn, draw_error and ('; drawing failed: ' .. draw_error) or ''))
end

return M
