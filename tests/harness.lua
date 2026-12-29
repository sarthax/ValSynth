-- Fake Ashita environment, enough to load the whole addon outside the game.
local H = { clock = 100, printed = {}, sent = {}, events = {}, drawn = {}, pos = { 0, 0 }, status = 0, zone = 230 }
local root, scratch = ...
os.clock = function () return H.clock end
local real_time = os.time
os.time = function (...) return H.unix or real_time(...) end

package.path = root .. '/addons/valsynth/?.lua;' .. package.path

function T(t) return t end
function string.args(s)
    local out = {}
    for w in s:gmatch('%S+') do out[#out + 1] = w end
    return out
end

local Msg = {}
Msg.__index = Msg
function Msg:append(x) return setmetatable({ s = self.s .. ' ' .. x.s }, Msg) end
package.loaded.common = true
package.loaded.chat = {
    header = function (s) return setmetatable({ s = s }, Msg) end,
    message = function (s) return setmetatable({ s = s }, Msg) end,
}
print = function (m) H.printed[#H.printed + 1] = type(m) == 'table' and m.s or tostring(m) end
package.loaded.settings = { load = function (d) H.options = d; return d end, save = function () end, register = function () end }

ImGuiCond_FirstUseEver = 4
ImGuiTableFlags_Borders, ImGuiTableFlags_RowBg, ImGuiTableFlags_Resizable, ImGuiTableFlags_ScrollY = 1, 2, 4, 8
ImGuiTableColumnFlags_WidthFixed, ImGuiTableColumnFlags_WidthStretch = 1, 2
ImGuiSelectableFlags_SpanAllColumns, ImGuiCol_Text = 1, 0
ImGuiTabItemFlags_SetSelected = 2
local imgui = setmetatable({}, { __index = function () return function () return false end end })
function imgui.Begin() return true end
function imgui.BeginTabBar() return true end
function imgui.BeginTabItem(name, _, flags)
    if flags == ImGuiTabItemFlags_SetSelected then H.tab_selected = name end
    return H.tab == nil or H.tab == name
end
function imgui.CollapsingHeader(label)
    H.drawn[#H.drawn + 1] = label
    return H.collapsed ~= true
end
function imgui.BeginChild() return true end
function imgui.BeginTable() return true end
function imgui.IsItemHovered() return H.hover == true end
function imgui.PushStyleColor() H.coloured = (H.coloured or 0) + 1 end
function imgui.TextUnformatted(s) H.drawn[#H.drawn + 1] = s end
function imgui.Selectable(label) H.drawn[#H.drawn + 1] = label
    return H.click == true
end
function imgui.Button(label) return H.press == label end
function imgui.SmallButton(label) return H.press == label end
package.loaded.imgui = imgui

-- item id -> count, held one stack per slot
H.bag, H.bags = {}, {}
H.names = {}
local function slots()
    local out = {}
    for _, s in ipairs(H.bag) do out[#out + 1] = s end
    return out
end
H.plugins, H.raised = {}, {}
H.worn, H.commands = {}, {} -- equipment slot -> bag position
local inv = {
    GetEquippedItem = function (_, slot) return { Index = H.worn[slot] or 0 } end,
    GetContainerCountMax = function () return 30 end,
    GetContainerItem = function (_, bag, i)
        local s
        if bag == 0 and i == 0 then return { Id = 65535, Count = H.gil or 0, Flags = 0 } end
        if bag == 0 then s = slots()[i] else s = (H.bags[bag] or {})[i] end
        if not s then return { Id = 0, Count = 0, Flags = 0 } end
        return { Id = s[1], Count = s[2], Flags = s[3] or 0 }
    end,
}
H.skill = 60
local player = {
    GetCraftSkill = function () return { GetSkill = function () return H.skill end } end,
    HasKeyItem = function () return true end,
    GetBuffs = function () return H.buffs or {} end,
    GetStatusTimers = function () return H.timers or {} end,
}
local entity = {
    GetLocalPositionX = function () return H.pos[1] end,
    GetLocalPositionY = function () return H.pos[2] end,
    GetStatus = function () return H.status end,
    SetLocalPositionYaw = function (_, _, yaw) H.yaw, H.turns = yaw, (H.turns or 0) + 1 end,
    SetLastPositionYaw = function () end,
    SetHeading = function () end,
}
local party = {
    GetMemberTargetIndex = function () return 1024 end,
    GetMemberServerId = function () return 4242 end,
    GetMemberName = function () return 'Tester' end,
    GetMemberZone = function () return H.zone end,
}
AshitaCore = {
    GetMemoryManager = function ()
        return {
            GetInventory = function () return inv end, GetPlayer = function () return player end,
            GetEntity = function () return entity end, GetParty = function () return party end,
        }
    end,
    GetResourceManager = function ()
        return { GetItemById = function (_, id) return { Name = { H.names[id] or ('item' .. id) } } end }
    end,
    GetChatManager = function ()
        return { QueueCommand = function (_, _, text) H.commands[#H.commands + 1] = text end }
    end,
    GetPacketManager = function ()
        return { AddOutgoingPacket = function (_, id, bytes) H.sent[#H.sent + 1] = { id = id, bytes = bytes } end }
    end,
    GetInstallPath = function () return scratch .. '/' end,
    GetPluginManager = function ()
        return {
            Get = function (_, name) return H.plugins[name] end,
            RaiseEvent = function (_, name, bytes) H.raised[#H.raised + 1] = { name = name, bytes = bytes } end,
        }
    end,
}
ashita = {
    misc = { open_url = function (url) H.opened = url end, play_sound = function (path) H.sound = path end },
    events = { register = function (name, _, fn) H.events[name] = fn end },
    fs = { create_directory = function () end },
}
addon = { path = root .. '/addons/valsynth' }
return H
