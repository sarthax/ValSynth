-- Synthesis packet building and parsing. Offsets are 0-based from the packet header.
local M = {}

local function u8(data, off) return data:byte(off + 1) or 0 end
local function u16(data, off) return u8(data, off) + u8(data, off + 1) * 256 end
local function u32(data, off) return u16(data, off) + u16(data, off + 2) * 65536 end
M.u8, M.u16, M.u32 = u8, u16, u32

-- The check byte the game client puts at 0x04 of an outgoing synth request.
function M.check_byte(crystal, first_item, count)
    local c = crystal
    if c >= 6506 and c < 6514 then c = c - 2410
    elseif c >= 4238 and c < 4246 then c = c - 142 end
    return ((c + 3) * (first_item + 7) * (count + 5)) % 127
end

-- items: ingredient ids in ascending order; slots: matching inventory indexes.
function M.build_synth(crystal, crystal_slot, items, slots)
    assert(#items >= 1 and #items <= 8 and #items == #slots, 'bad ingredient list')
    local buf = {}
    for i = 1, 36 do buf[i] = 0 end
    local function put8(off, v) buf[off + 1] = v % 256 end
    local function put16(off, v) put8(off, v); put8(off + 1, math.floor(v / 256)) end
    put8(0x04, M.check_byte(crystal, items[1], #items))
    put16(0x06, crystal)
    put8(0x08, crystal_slot)
    put8(0x09, #items)
    for i = 1, #items do
        put16(0x0A + (i - 1) * 2, items[i])
        put8(0x1A + (i - 1), slots[i])
    end
    return buf
end

function M.parse_synth(data)
    local count = math.min(u8(data, 0x09), 8)
    local items = {}
    for i = 1, count do items[i] = u16(data, 0x0A + (i - 1) * 2) end
    return { check = u8(data, 0x04), crystal = u16(data, 0x06), items = items }
end

-- 0x030: synth animation. result: 0 normal, 1 break, 2+ high quality.
function M.parse_animation(data)
    return { player = u32(data, 0x04), result = u8(data, 0x0C) }
end

-- 0x06F: own synth result.
function M.parse_result(data)
    local lost = {}
    for i = 0, 7 do
        local id = u16(data, 0x0A + i * 2)
        if id ~= 0 then lost[#lost + 1] = id end
    end
    -- The crafts the recipe uses, as skill ids 49 (Woodworking) to 56 (Cooking).
    local skills = {}
    for i = 0, 3 do
        local id = u8(data, 0x1A + i)
        if id >= 49 and id <= 56 then skills[#skills + 1] = id end
    end
    return { result = u8(data, 0x04), qty = u8(data, 0x06), item = u16(data, 0x08), lost = lost, skills = skills }
end

-- 0x029: basic message. Message 38 is a skill gain: param = skill id, value = tenths.
function M.parse_message(data)
    return { sender = u32(data, 0x04), param = u32(data, 0x0C), value = u32(data, 0x10), message = u16(data, 0x18) % 32768 }
end

-- 0x017: chat. mode 3 = tell; gm = sent by a GM.
function M.parse_chat(data)
    return { mode = u8(data, 0x04), gm = u8(data, 0x05) % 2 == 1 or u8(data, 0x04) == 12 }
end

return M
