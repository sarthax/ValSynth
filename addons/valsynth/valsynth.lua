addon.name    = 'valsynth'
addon.author  = 'sarthax'
addon.version = '0.26.0'
addon.desc    = 'Recipe lookup, attended repeat crafting, profit, auction house batches and statistics.'

require('common')
local chat = require('chat')
local settings = require('settings')
local recipedb = require('lib.recipedb')
local profit = require('lib.profit')
local ahdb = require('lib.ah')
local trade = require('lib.trade')
local search = require('lib.search')
local Scan = require('lib.scan')
local geardb = require('lib.geardb')
local boosts = require('lib.boosts')
local Food = require('lib.food')
local learn = require('lib.learn')
local chain = require('lib.chain')
local packet = require('lib.packet')
local stats = require('lib.stats')
local store = require('lib.store')
local vana = require('lib.vana')
local Runner = require('lib.runner')
local ui = require('lib.ui')
local chatlog = require('lib.chatlog')

local defaults = T{
    stop_on_move = true,
    stop_on_tell = true,
    stop_on_break = false,
    use_hq_crystal = false,
    use_clusters = false,
    announce = true,
    hide_desynth = true,
    delay = 4,
    day_goal = 'any',
    moon_goal = 'any',
    moon_limit = 25,
    facing_goal = 'any',
    auto_turn = true,
    anti_hq_rings = false,
    restore_rings = true,
    craft_gear = false,
    calc_day = true,
    calc_moon = true,
    calc_facing = true,
    food = 0,
    use_masque = false,
    search_server = '',
    stop_sound = true,
    -- The window as you left it.
    win_tab = 'Recipes',
    win_search = '',
    win_by = 0,
    win_craft = 0,
    win_min = 0,
    win_max = 0,
    win_have = false,
    win_within = false,
    win_favorites = false,
    win_selected = 0,
}

local app = { options = settings.load(defaults), stats = {}, sessions = {}, prices = {}, favorites = {},
    item_info = {}, price_version = 0, ah_history = {},
    queue = { items = {}, running = false } }
local state = { pending = nil, last = nil, owner = nil, dir = nil, stats_ok = true, previous = {}, ours = {}, skip = {} }

local icons = require('lib.icons')

local function say(text)
    print(chat.header(addon.name):append(chat.message(text)))
end

local function memory() return AshitaCore:GetMemoryManager() end
local function my_index() return memory():GetParty():GetMemberTargetIndex(0) end
local function my_id() return memory():GetParty():GetMemberServerId(0) end

function app.name_of(id)
    local item = AshitaCore:GetResourceManager():GetItemById(id)
    if item and item.Name[1] then return item.Name[1] end
    return '#' .. tostring(id)
end

function app.log_name_of(id)
    local item = AshitaCore:GetResourceManager():GetItemById(id)
    return item and item.LogNameSingular and item.LogNameSingular[1] or nil
end

function app.open_url(url)
    ashita.misc.open_url(url)
end

local function inventory()
    local inv = memory():GetInventory()
    local out = {}
    for i = 1, inv:GetContainerCountMax(0) do
        local item = inv:GetContainerItem(0, i)
        if item and item.Id ~= 0 and item.Id ~= 65535 and item.Count > 0 then
            out[#out + 1] = { index = i, id = item.Id, count = item.Count, flags = item.Flags }
        end
    end
    return out
end

-- Counted once per frame at most; the recipe list asks for many items.
local counts, counts_at = {}, -1
function app.count_of(id)
    if os.clock() - counts_at > 0.5 then
        counts, counts_at = {}, os.clock()
        for _, item in ipairs(inventory()) do
            if item.flags == 0 then counts[item.id] = (counts[item.id] or 0) + item.count end
        end
    end
    return counts[id] or 0
end

-- Like count_of, but with the clusters option a crystal also counts what its clusters hold.
local function with_clusters(count_of, id)
    local n = count_of(id)
    local cluster = app.options.use_clusters and recipedb.cluster_of(id)
    if cluster then n = n + count_of(cluster) * recipedb.PER_CLUSTER end
    return n
end
function app.supply_of(id) return with_clusters(app.count_of, id) end

-- Satchel, Sack and Case can be reached anywhere; Safe, Storage, Locker and Safe 2 only at home.
local CARRIED, HOME = { 5, 6, 7 }, { 1, 2, 4, 9 }
local stored, stored_at = {}, -1
function app.stored_of(id)
    if os.clock() - stored_at > 1 then
        stored, stored_at = {}, os.clock()
        local inv = memory():GetInventory()
        for where, bags in ipairs({ CARRIED, HOME }) do
            for _, bag in ipairs(bags) do
                for i = 1, inv:GetContainerCountMax(bag) do
                    local item = inv:GetContainerItem(bag, i)
                    if item and item.Id ~= 0 and item.Id ~= 65535 and item.Count > 0 and item.Flags == 0 then
                        local n = stored[item.Id] or { 0, 0 }
                        stored[item.Id] = n
                        n[where] = n[where] + item.Count
                    end
                end
            end
        end
    end
    local n = stored[id]
    if not n then return 0, 0 end
    return n[1], n[2]
end

function app.total_of(id)
    local bags, home = app.stored_of(id)
    return app.count_of(id) + bags + home
end

-- "have 3, 12 in bags, 5 at home"
function app.have_text(id)
    local bags, home = app.stored_of(id)
    local s = 'have ' .. app.count_of(id)
    if bags > 0 then s = s .. (', %d in bags'):format(bags) end
    if home > 0 then s = s .. (', %d at home'):format(home) end
    return s
end

-- What Bellhop could bring over so the inventory holds these amounts: { {id, n}, ... }.
function app.fetchable(wants)
    local out = {}
    local function ask(id, n, need)
        local bags, home = app.stored_of(id)
        n = math.max(0, math.min(n, bags + home))
        if n > 0 then out[#out + 1] = { id = id, n = n, need = need } end
        return n
    end
    for id, need in pairs(wants) do
        local short = need - app.supply_of(id)
        local cluster = app.options.use_clusters and recipedb.cluster_of(id)
        if cluster and short > 0 then
            -- Clusters first, to save room; loose crystals for whatever they can't cover.
            local n = math.ceil(short / recipedb.PER_CLUSTER)
            short = short - ask(cluster, n, app.count_of(cluster) + n) * recipedb.PER_CLUSTER
        end
        if short > 0 then ask(id, short, need) end
    end
    table.sort(out, function (a, b) return a.id < b.id end)
    return out
end

function app.skill_of(craft) return memory():GetPlayer():GetCraftSkill(craft):GetSkill() end
-- Guild rank in a craft (0 lets you reach 10), or nil if the client does not say.
function app.rank_of(craft)
    local ok, rank = pcall(function () return memory():GetPlayer():GetCraftSkill(craft):GetRank() end)
    if ok and type(rank) == 'number' then return rank end
end
function app.total_supply(id) return with_clusters(app.total_of, id) end
function app.has_keyitem(id) return memory():GetPlayer():HasKeyItem(id) end
function app.price_of(id) return app.prices[id] end
-- Your own price for an item; 0 or less takes it away.
function app.set_price(id, gil)
    app.prices[id] = gil > 0 and gil or nil
    app.price_version = app.price_version + 1
    if state.prices_ok then store.save(state.dir .. 'prices.lua', app.prices) end
end
function app.save_options() settings.save() end

local function stack_of(id)
    local e = app.item_info[id]
    return e and e.stack or 1
end

-- Auction house prices from the history fetched so far, for the Profit tab.
app.market = {
    buy = function (id) return ahdb.buy(app.ah_history, id, stack_of(id), os.time()) end,
    sell = function (id, min) return ahdb.sell(app.ah_history, id, stack_of(id), os.time(), min) end,
}

-- When the chosen day and moon next come for this recipe: seconds from now (0 = now), day name, moon %.
function app.next_time(recipe)
    local o = app.options
    local seconds, day, moon = vana.next(function (d, m)
        return recipedb.day_matches(recipe, d, o.day_goal, vana.DAYS)
            and recipedb.moon_matches(m, o.moon_goal, o.moon_limit)
    end)
    if not seconds then return nil end
    return seconds, vana.DAYS[day + 1], moon
end

function app.day_wait(recipe)
    local seconds, name, moon = app.next_time(recipe)
    if not seconds then return 'that day never falls in that moon' end
    if seconds > 0 then return ('%s, moon %d%% (in %s)'):format(name, moon, vana.duration(seconds)) end
end

-- The way you face, from the last position update the client sent: the same byte the server uses.
function app.facing()
    return state.rotation and recipedb.facing(state.rotation)
end

function app.wanted_facing(recipe)
    local goal = app.options.facing_goal
    if goal == 'any' then return nil end
    if goal == 'best' then return recipedb.best_facing(recipe) end
    return goal
end

local function turn_to(facing)
    local entity, index, yaw = memory():GetEntity(), my_index(), recipedb.yaw_of(facing)
    entity:SetLocalPositionYaw(index, yaw)
    entity:SetLastPositionYaw(index, yaw)
    entity:SetHeading(index, yaw)
end

-- With auto-turn, turns the character and waits for a position update to confirm it. After three
-- tries that did not take, asks the player to turn instead.
function app.face_wait(recipe)
    local wanted, now = app.wanted_facing(recipe), app.facing()
    if not wanted or wanted == now then
        state.turn = nil
        return nil
    end
    local by_hand = ('turn to face %s (you face %s)'):format(wanted, now or 'an unknown way')
    if not app.options.auto_turn or memory():GetEntity():GetStatus(my_index()) ~= 0 then return by_hand end
    local turn = state.turn
    if not turn or turn.wanted ~= wanted then
        turn = { wanted = wanted, tries = 0, at = -1000 }
        state.turn = turn
    end
    if os.clock() - turn.at >= 2 then
        if turn.tries < 3 then
            turn.tries, turn.at = turn.tries + 1, os.clock()
            turn_to(wanted)
        elseif not turn.gave_up then
            turn.gave_up = true
            say('Auto-turn did not work; ' .. by_hand .. '.')
        end
    end
    if turn.gave_up then return by_hand end
    return 'turning to face ' .. wanted
end

-- Where rings can be equipped from: inventory and the wardrobes.
local EQUIP_CONTAINERS = { 0, 8, 10, 11, 12, 13, 14, 15, 16 }
local RING_SLOTS = { 13, 14 }
local SLOT_INDEX = { sub = 1, head = 4, body = 5, hands = 6, neck = 9 }
local RESTORE_SLOTS = { 'sub', 'head', 'body', 'hands', 'neck', 'ring1', 'ring2' }

local function owned_items()
    local inv, out = memory():GetInventory(), {}
    for _, container in ipairs(EQUIP_CONTAINERS) do
        for i = 1, inv:GetContainerCountMax(container) do
            local item = inv:GetContainerItem(container, i)
            if item and item.Id ~= 0 and item.Id ~= 65535 and item.Count > 0 then out[item.Id] = true end
        end
    end
    return out
end

local function worn_in(slot)
    local inv = memory():GetInventory()
    local equipped = inv:GetEquippedItem(slot)
    if equipped and equipped.Index % 256 ~= 0 then
        local item = inv:GetContainerItem(math.floor(equipped.Index / 256) % 256, equipped.Index % 256)
        return item and item.Id
    end
end

local function worn_rings()
    local out = {}
    for n, slot in ipairs(RING_SLOTS) do out[n] = worn_in(slot) end
    return out
end

-- The anti-HQ rings this recipe will use from what you own.
app.gear_slots = geardb.SLOTS
function app.rings_for(recipe) return recipedb.rings_for(recipe, owned_items()) end

local function idle() return memory():GetEntity():GetStatus(my_index()) == 0 end

-- What is in each gear slot ValSynth may change, { slot = item id }.
local function worn_gear()
    local rings = worn_rings()
    local out = { ring1 = rings[1], ring2 = rings[2] }
    for _, slot in ipairs(geardb.SLOTS) do out[slot] = worn_in(SLOT_INDEX[slot]) end
    return out
end

-- What must change for this synth: the wanted anti-HQ rings and no other ones, plus skill gear.
-- A ring slot with an unwanted one gets what it had before, or is emptied.
local function gear_changes(rings, gear)
    local worn, taken, changes, missing = worn_gear(), {}, {}, {}
    for i, id in ipairs(rings) do
        if worn.ring1 == id and not taken.ring1 then taken.ring1 = true
        elseif worn.ring2 == id and not taken.ring2 then taken.ring2 = true
        else missing[#missing + 1] = { id = id, slot = 'ring' .. i, other = 'ring' .. (3 - i) } end
    end
    for _, m in ipairs(missing) do
        local slot = taken[m.slot] and m.other or m.slot
        taken[slot] = true
        changes[#changes + 1] = { slot = slot, id = m.id, wanted = true, worn = worn[slot] }
    end
    for _, slot in ipairs({ 'ring1', 'ring2' }) do
        if not taken[slot] and recipedb.is_anti_hq(worn[slot]) then
            changes[#changes + 1] = { slot = slot, id = state.previous[slot] or false, worn = worn[slot] }
        end
    end
    for _, slot in ipairs(geardb.SLOTS) do
        local id = gear[slot]
        if id and worn[slot] ~= id and not state.skip[id] then
            changes[#changes + 1] = { slot = slot, id = id, wanted = true, worn = worn[slot] }
        end
    end
    return changes
end

local function change_names(changes)
    local names = {}
    for _, c in ipairs(changes) do
        names[#names + 1] = c.wanted and app.name_of(c.id) or (c.slot .. ' back')
    end
    return table.concat(names, ' and ')
end

-- Sends the equip commands. The last try empties a slot whose old item will not go back.
local function equip(changes, last_try)
    for _, c in ipairs(changes) do
        if c.wanted then
            local ours = state.ours[c.slot] or {}
            state.ours[c.slot] = ours
            if not ours[c.worn] and not recipedb.is_anti_hq(c.worn) then state.previous[c.slot] = c.worn or false end
            ours[c.id] = true
        end
        local command = '/equip ' .. c.slot
        if c.id and (c.wanted or not last_try) then command = ('%s "%s"'):format(command, app.name_of(c.id)) end
        AshitaCore:GetChatManager():QueueCommand(1, command)
    end
end

-- The anti-HQ rings and skill gear the options call for.
function app.wanted_gear(recipe)
    local rings = app.options.anti_hq_rings and app.rings_for(recipe) or {}
    local gear = app.options.craft_gear and geardb.best(recipe, owned_items()) or {}
    return rings, gear
end

-- What skill gear adds to each craft: what you wear, with what ValSynth would put on over it.
function app.gear_bonus(recipe)
    local worn = worn_gear()
    local _, gear = app.wanted_gear(recipe)
    local on = {}
    for _, slot in ipairs(geardb.SLOTS) do
        local id = gear[slot] or worn[slot]
        if id then on[id] = true end
    end
    local out = {}
    local weapon = worn_in(0)
    if weapon then on[weapon] = true end
    for _, list in ipairs({ geardb.ITEMS, geardb.WEAPONS }) do
        for _, item in ipairs(list) do
            local id, craft, bonus = item[1], item[3], item[4]
            if on[id] then out[craft] = (out[craft] or 0) + bonus end
        end
    end
    return out
end

-- The name of a worn ring that stops HQ in every craft, or nil.
function app.no_hq_ring()
    local rings = worn_rings()
    return boosts.NO_HQ_RINGS[rings[1] or 0] or boosts.NO_HQ_RINGS[rings[2] or 0]
end

-- Where the food buff is among your status effects, or nil.
local function food_slot()
    local buffs = memory():GetPlayer():GetBuffs()
    for i, id in pairs(buffs) do
        if id == boosts.FOOD_BUFF then return i end
    end
end

app.food = Food.new({
    now = os.clock,
    say = say,
    idle = idle,
    has_buff = function () return food_slot() ~= nil end,
    buff_timer = function ()
        local slot = food_slot()
        if not slot then return nil end
        local ok, timer = pcall(function () return memory():GetPlayer():GetStatusTimers()[slot] end)
        return ok and timer or nil
    end,
    count = function (id) return app.count_of(id) end,
    name_of = app.name_of,
    has_masque = function () return owned_items()[boosts.KUPO_MASQUE] == true end,
    head = function () return worn_in(SLOT_INDEX.head) end,
    wear_masque = function ()
        equip({ { slot = 'head', id = boosts.KUPO_MASQUE, wanted = true, worn = worn_in(SLOT_INDEX.head) } })
    end,
    head_back = function ()
        if worn_in(SLOT_INDEX.head) ~= boosts.KUPO_MASQUE then return end
        equip({ { slot = 'head', id = state.previous.head or false, worn = boosts.KUPO_MASQUE } })
    end,
    command = function (command) AshitaCore:GetChatManager():QueueCommand(1, command) end,
}, app.options)

-- Before a synth: equips what it calls for, takes off any anti-HQ ring it does not, and waits until
-- the client shows that. Gives up (the second value) rather than craft with the wrong rings; skill
-- gear that will not go on is left off instead.
function app.gear_wait(recipe)
    local eating, fatal = app.food:tick()
    if eating then return eating, fatal end
    local rings, gear = app.wanted_gear(recipe)
    if app.options.anti_hq_rings and #rings == 0 then
        local names = {}
        for _, craft in ipairs(recipedb.main_crafts(recipe)) do
            names[#names + 1] = app.name_of(recipedb.RINGS[craft])
        end
        return 'no anti-HQ ring for this recipe (' .. table.concat(names, ' or ') .. ')', true
    end
    local changes = gear_changes(rings, gear)
    if #changes == 0 then
        state.equip = nil
        return nil
    end
    local names = change_names(changes)
    if not idle() then return 'to change gear (' .. names .. ')' end
    local try = state.equip
    if not try or try.key ~= names then
        try = { key = names, tries = 0, at = -1000 }
        state.equip = try
    end
    if os.clock() - try.at >= 3 then
        if try.tries >= 3 then
            for _, c in ipairs(changes) do
                if c.slot:find('ring') then return 'could not equip ' .. names, true end
            end
            for _, c in ipairs(changes) do state.skip[c.id] = true end
            say('Could not equip ' .. names .. '; crafting without.')
            return nil
        end
        try.tries, try.at = try.tries + 1, os.clock()
        equip(changes, try.tries == 3)
    end
    return 'equipping ' .. names
end

-- The changes that undo what ValSynth put on; slots you have since changed are forgotten.
local function restore_changes()
    local worn, changes = worn_gear(), {}
    for _, slot in ipairs(RESTORE_SLOTS) do
        local previous = state.previous[slot]
        if previous ~= nil then
            local ours = state.ours[slot] or {}
            if recipedb.is_anti_hq(worn[slot]) or ours[worn[slot] or false] then
                changes[#changes + 1] = { slot = slot, id = previous, worn = worn[slot] }
            else
                state.previous[slot], state.ours[slot] = nil, nil
            end
        end
    end
    return changes
end

-- Called every frame after crafting stops, until your own gear is back.
local function restore_gear()
    local try = state.restore
    if not try or app.runner.active or os.clock() - try.at < 3 then return end
    -- Not while synthing or zoning; the inventory reads empty during a zone change.
    if not idle() or next(owned_items()) == nil then return end
    local changes = restore_changes()
    if #changes == 0 then
        state.restore = nil
    elseif try.tries >= 3 then
        state.restore = nil
        say('Could not put your gear back; change it yourself.')
    else
        try.tries, try.at = try.tries + 1, os.clock()
        equip(changes, try.tries == 3)
    end
end

-- A chain runs one step at a time through the runner: app.chain = { target, want, made, choices }.
local chain_step_ended, queue_step_ended, alert

local function crafting_stopped(reason)
    -- Stopped part way through eating: take the masque off, unless a GM stopped us.
    if app.food.stage and reason ~= 'a GM sent you a message' then app.food.env.head_back() end
    app.food:reset()
    local part_of_more = app.chain or app.queue.running
    chain_step_ended(reason)
    queue_step_ended(reason)
    -- A chain or a queue sounds once, when the whole of it ends.
    if not part_of_more then alert(reason) end
    -- After a GM message the addon does nothing further.
    if not app.options.restore_rings or reason == 'a GM sent you a message' then return end
    state.restore = { tries = 0, at = os.clock() - 2 }
end

app.runner = Runner.new({
    now = os.clock,
    say = say,
    inventory = inventory,
    name_of = app.name_of,
    skill_of = app.skill_of,
    has_keyitem = app.has_keyitem,
    day_wait = app.day_wait,
    face_wait = app.face_wait,
    gear_wait = app.gear_wait,
    command = function (command) AshitaCore:GetChatManager():QueueCommand(1, command) end,
    stopped = crafting_stopped,
    free_slots = function ()
        return memory():GetInventory():GetContainerCountMax(0) - #inventory()
    end,
    send = function (bytes) AshitaCore:GetPacketManager():AddOutgoingPacket(0x096, bytes) end,
    position = function ()
        local entity, index = memory():GetEntity(), my_index()
        return entity:GetLocalPositionX(index), entity:GetLocalPositionY(index)
    end,
    status = function () return memory():GetEntity():GetStatus(my_index()) end,
    zone = function () return memory():GetParty():GetMemberZone(0) end,
}, app.options)

local function read_lines(path)
    local f = io.open(path, 'r')
    if not f then return nil end
    local lines = {}
    for line in f:lines() do lines[#lines + 1] = line end
    f:close()
    local i = 0
    return function ()
        i = i + 1
        return lines[i]
    end
end

-- Learned recipes are shared by all characters.
local function learned_dir() return AshitaCore:GetInstallPath() .. 'config\\addons\\valsynth\\' end

-- Sale history is the same for every character. It only changes when you ask for it.
local function save_history()
    if not state.history_ok then return end
    ashita.fs.create_directory(learned_dir())
    store.save(learned_dir() .. 'ah.lua', app.ah_history)
end

local fetcher = ahdb.fetcher({
    send = function (bytes) AshitaCore:GetPluginManager():RaiseEvent(ahdb.REQUEST, bytes) end,
    store = function (id, stack, sales)
        local h = app.ah_history[id] or {}
        app.ah_history[id] = h
        h[stack and 'stack' or 'one'] = { at = os.time(), sales = sales }
        app.price_version = app.price_version + 1
    end,
    done = function (f, why)
        save_history()
        if why then return say(('AH history stopped after %d answer(s): %s.'):format(f.got, why)) end
        say(('AH history: %d answer(s).'):format(f.got))
    end,
})

local function load_history()
    local saved = store.load(learned_dir() .. 'ah.lua')
    state.history_ok = saved ~= nil
    if not saved then say('ah.lua is damaged; it will be left alone and no AH history saved to it.') end
    app.ah_history = saved or {}
end

-- Asks for the sales of these items: singles, and stacks of what stacks.
function app.ah_fetch(ids)
    local plugins = AshitaCore:GetPluginManager()
    if not plugins:Get(ahdb.PLUGIN) then
        AshitaCore:GetChatManager():QueueCommand(-1, '/load ' .. ahdb.PLUGIN)
        return say('Loading the ' .. ahdb.PLUGIN .. ' plugin; press the button again in a moment.')
    end
    local wants = {}
    for _, id in ipairs(ids) do
        wants[#wants + 1] = { id, stack = false }
        if stack_of(id) > 1 then wants[#wants + 1] = { id, stack = true } end
    end
    fetcher:add(wants)
end

-- Sale history recent enough that a scan need not ask again.
function app.history_fresh(id)
    local h = app.ah_history[id]
    local function fresh(s) return s ~= nil and os.time() - s.at < Scan.FRESH end
    return h ~= nil and fresh(h.one) and (stack_of(id) == 1 or fresh(h.stack))
end

-- What a material and a result are worth, for the estimates on the Stats tab.
function app.value_of(id)
    return (profit.sell(app.item_info, app.prices, id, app.market))
end
function app.cost_of(id)
    return profit.buy(app.item_info, app.prices, id, app.market) or app.value_of(id)
end

-- The sound for crafting that has ended on its own. Not for stops you asked for.
local QUIET = { ['you typed stop'] = true, ['you pressed Stop'] = true, ['addon unloaded'] = true,
    ['recipes reloaded'] = true, ['another synth was started'] = true }
function app.play_alert()
    pcall(function () ashita.misc.play_sound(addon.path .. '\\data\\alert.wav') end)
end
function alert(reason)
    if app.options.stop_sound and not QUIET[reason] then app.play_alert() end
end

-- Where the search server is: the address typed in the Profit tab, else the one the game was
-- started with, else the launcher's boot file, else Valhalla's public address. Only the server
-- name is read from those; the rest of them holds your login. Returns the host and its source.
local VALHALLA = '45.79.6.92'
local BOOT_FILES = { 'ValhallaLauncher.ini', 'ValhallaXI.ini' }
local detected

local function server_in(command)
    return type(command) == 'string' and command:match('%-%-server%s+([%w%.%-]+)') or nil
end

local function detect_server()
    local ok, command = pcall(function ()
        return AshitaCore:GetConfigurationManager():GetString('boot', 'ashita.boot', 'command')
    end)
    local host = ok and server_in(command)
    if host then return host, "from the game's start settings" end
    for _, name in ipairs(BOOT_FILES) do
        local f = io.open(AshitaCore:GetInstallPath() .. 'config\\boot\\' .. name, 'r')
        if f then
            host = server_in(f:read('*a'))
            f:close()
            if host then return host, 'from ' .. name end
        end
    end
    return VALHALLA, "Valhalla's address"
end

function app.search_server()
    if app.options.search_server ~= '' then return app.options.search_server, 'typed here' end
    if not detected then detected = { detect_server() } end
    return detected[1], detected[2]
end

app.say = say

local socket, scan_host
app.scan = Scan.new({
    now = os.clock,
    say = say,
    open = function (category) return search.query(socket, scan_host, search.PORT, category, os.clock()) end,
    fetch = function (ids) app.ah_fetch(ids) end,
    left = function () return fetcher:left() end,
    halt = function () app.ah_stop() end,
})

function app.start_scan(categories, plan)
    scan_host = app.search_server()
    local plugins = AshitaCore:GetPluginManager()
    if not plugins:Get(ahdb.PLUGIN) then
        AshitaCore:GetChatManager():QueueCommand(-1, '/load ' .. ahdb.PLUGIN)
        return false, 'Loading the ' .. ahdb.PLUGIN .. ' plugin; press Scan again in a moment.'
    end
    local ok, lib = pcall(require, 'socket.core')
    if not ok then return false, 'This Ashita has no socket library, so the auction house cannot be scanned.' end
    socket = lib
    app.scan:start(categories, plan)
    return true
end

function app.ah_left() return fetcher:left() end
function app.ah_stop()
    if fetcher:busy() then fetcher:finish('you stopped it') end
end

local function position()
    local entity, index = memory():GetEntity(), my_index()
    return entity:GetLocalPositionX(index), entity:GetLocalPositionY(index)
end

local NO_AUCTION = 0x0040

-- An inventory slot holding the item, not equipped or bazaared: a full stack of
-- exactly that size, or any of it for a single.
local function sellable(item, count, exact, slot)
    for _, held in ipairs(inventory()) do
        if (not slot or held.index == slot) and held.id == item and held.flags == 0
            and (exact and held.count == count or not exact and held.count >= count) then
            return held.index
        end
    end
end

local function gil()
    local item = memory():GetInventory():GetContainerItem(0, 0)
    return item and item.Count or 0
end

-- Buying and selling on the auction house. Only app.confirm_trade starts it.
app.trader = trade.trader({
    now = os.clock,
    say = say,
    idle = idle,
    gil = gil,
    position = position,
    zone = function () return memory():GetParty():GetMemberZone(0) end,
    free_slots = function ()
        return memory():GetInventory():GetContainerCountMax(0) - #inventory()
    end,
    find = sellable,
    holds = function (slot, item, count, exact) return sellable(item, count, exact, slot) ~= nil end,
    send = function (bytes) AshitaCore:GetPacketManager():AddOutgoingPacket(0x04E, bytes) end,
})

function app.stack_of(id) return stack_of(id) end

function app.can_auction(id)
    local item = AshitaCore:GetResourceManager():GetItemById(id)
    return item ~= nil and bit.band(item.Flags or 0, NO_AUCTION) == 0
end

function app.confirm_trade(plan)
    if app.crafting() or state.fetch then return false, 'stop crafting or fetching first' end
    return app.trader:start(plan)
end

-- The player's own files live in config, which updating the addon does not touch. Each is written once,
-- from its template, and only read after that.
local OVERRIDES_TEMPLATE = {
    '# Your recipe corrections. ValSynth never changes this file and updates do not replace it.',
    '# A line with an existing id replaces that recipe, a new id adds one, and -123 removes recipe 123.',
    '# id;type(1=synth,0=desynth);keyitem;wood,smith,gold,cloth,leather,bone,alch,cook;crystal,hqcrystal;ingredients;NQ,HQ1,HQ2,HQ3;quantities',
    '# Run /vs reload after editing.',
}
local PRICES_TEMPLATE = {
    '# Your item price corrections. ValSynth never changes this file and updates do not replace it.',
    '# id;stacksize;npc_sell;shop_price;shop_kind;shop_where;guild_price;ah_category',
    '# Leave a column empty to keep the shipped value. shop_kind is f when fame changes the price, else s.',
    '# 0 means no shop or guild sells it. Example, a shop price for item 4096: 4096;;;95;s;Where you buy it',
    '# The "my price" boxes in the Profit tab still go over everything here. Run /vs reload after editing.',
}

local function player_file(name, template, old)
    local path = learned_dir() .. name
    local f = io.open(path, 'r')
    if f then
        f:close()
        return read_lines(path)
    end
    ashita.fs.create_directory(learned_dir())
    f = io.open(path, 'w')
    if not f then
        say('Could not create ' .. path)
        return nil
    end
    -- Up to 0.25.0 corrections were kept inside the addon folder; carry them over.
    local earlier = old and read_lines(old)
    if earlier then
        for line in earlier do f:write(line, '\n') end
    else
        f:write(table.concat(template, '\n'), '\n')
    end
    f:close()
    return read_lines(path)
end

local function load_recipes()
    app.item_info = profit.load(read_lines(addon.path .. '/data/prices.txt'))
    local bad = profit.override(app.item_info, player_file('prices.txt', PRICES_TEMPLATE))
    if #bad > 0 then say(('%d line(s) in your prices.txt could not be read, first: %s'):format(#bad, bad[1])) end
    app.price_version = app.price_version + 1
    local base = read_lines(addon.path .. '/data/recipes.txt')
    if not base then say('data/recipes.txt is missing; no recipes loaded.') end
    -- Later layers win: DSP, the Valhalla database, what synths taught us, your corrections.
    app.db = recipedb.build(base, read_lines(addon.path .. '/data/valhalla.txt'),
        read_lines(learned_dir() .. 'learned.txt'),
        player_file('overrides.txt', OVERRIDES_TEMPLATE, addon.path .. '/data/overrides.txt'))
    if #app.db.bad > 0 then say(('%d recipe line(s) could not be read, first: %s'):format(#app.db.bad, app.db.bad[1])) end
end

local MAX_SESSIONS = 100

function app.save_stats()
    if state.stats_ok then store.save(state.dir .. 'stats.lua', app.stats) end
    if state.sessions_ok then store.save(state.dir .. 'sessions.lua', app.sessions) end
end

-- The session being recorded, started by the first synth that goes into it.
local function session()
    if not app.session then
        app.session = { started = os.date('%Y-%m-%d %H:%M'), entries = {} }
        app.sessions[#app.sessions + 1] = app.session
        while #app.sessions > MAX_SESSIONS do table.remove(app.sessions, 1) end
    end
    return app.session.entries
end

function app.new_session() app.session = nil end

function app.delete_session(at)
    if table.remove(app.sessions, at) == app.session then app.session = nil end
    app.save_stats()
end

-- Stats and prices are per character; load them once the character is known.
local function ensure_character()
    local name, id = memory():GetParty():GetMemberName(0), my_id()
    if not name or name == '' or id == 0 then return false end
    local owner = ('%s_%u'):format(name, id)
    if state.owner == owner then return true end
    state.owner, state.previous, state.ours, state.restore = owner, {}, {}, nil
    app.queue = { items = {}, running = false }
    state.dir = ('%sconfig\\addons\\valsynth\\%s\\'):format(AshitaCore:GetInstallPath(), owner)
    ashita.fs.create_directory(state.dir)
    local saved = store.load(state.dir .. 'stats.lua')
    state.stats_ok = saved ~= nil
    if not saved then say('stats.lua is damaged; it will be left alone and nothing new saved to it.') end
    app.stats = saved or {}
    local sessions = store.load(state.dir .. 'sessions.lua')
    state.sessions_ok = sessions ~= nil
    app.sessions, app.session = sessions or {}, nil
    local prices = store.load(state.dir .. 'prices.lua')
    state.prices_ok = prices ~= nil
    if not prices then say('prices.lua is damaged; it will be left alone and no price saved to it.') end
    app.prices = prices or {}
    app.price_version = app.price_version + 1
    local favorites = store.load(state.dir .. 'favorites.lua')
    state.favorites_ok = favorites ~= nil
    app.favorites = favorites or {}
    return true
end

local function set_pending(key, recipe, crystal, items)
    local day, moon = vana.now()
    state.pending = { key = key, recipe = recipe, crystal = crystal, items = items, day = day, moon = moon, at = os.clock() }
    state.last = state.pending
end

local function chain_over(why)
    local c = app.chain
    app.chain = nil
    if not c then return end
    say(('Chain ended: %s. Final synth done %d of %d time(s).'):format(why, c.made, c.want))
    if c.ran then alert(why) end
end

local function queue_over(why)
    local q = app.queue
    if not q.running then return end
    q.running, q.current = false, nil
    say(('Queue ended: %s. %d recipe(s) left in it.'):format(why, #q.items))
    if q.ran then alert(why) end
end

function queue_step_ended(reason)
    local q = app.queue
    local e = q.current
    if not q.running or not e then return end
    q.current = nil
    e.count = e.count - app.runner.done
    if e.count <= 0 then
        for i, other in ipairs(q.items) do
            if other == e then table.remove(q.items, i) break end
        end
    end
    if reason ~= 'finished' then return queue_over(reason) end
    if #q.items == 0 then return queue_over('finished') end
    q.next_at = os.clock() + 3
end

function chain_step_ended(reason)
    local c = app.chain
    if not c then return end
    if c.step == c.target.id then c.made = c.made + app.runner.done end
    c.step = nil
    if reason ~= 'finished' then return chain_over(reason) end
    if c.made >= c.want then return chain_over('finished') end
    c.next_at = os.clock() + 3 -- let the new items reach the bag
end

function app.crafting()
    return app.runner.active or app.chain ~= nil or app.queue.running
end

-- Stop crafting, whether a synth is running or a chain or queue is between steps.
function app.stop_crafting(reason)
    if app.runner.active then return app.runner:stop(reason) end
    chain_over(reason)
    queue_over(reason)
end

-- Stop everything.
function app.stop(reason)
    app.trader:stop(reason)
    -- A synth of your own has nothing to do with a scan, which only reads.
    if reason ~= 'another synth was started' then app.scan:stop(reason) end
    app.stop_crafting(reason)
end

function app.chain_ctx()
    return { count_of = app.supply_of, skill_of = app.skill_of, has_keyitem = app.has_keyitem }
end

-- Asks Bellhop for the items, one command a second.
function app.fetch(wants)
    if app.crafting() then return say('Stop crafting before fetching.') end
    if state.fetch then return say('Still fetching.') end
    local list = app.fetchable(wants)
    if #list == 0 then return say('Nothing to fetch.') end
    for _, e in ipairs(list) do e.expect = app.count_of(e.id) + e.n end
    state.fetch = { list = list, at = 1, next_at = os.clock() }
    say(('Asking Bellhop for %d item(s).'):format(#list))
end

local function fetch_tick()
    local f = state.fetch
    if not f or os.clock() < f.next_at then return end
    local e = f.list[f.at]
    if e then
        AshitaCore:GetChatManager():QueueCommand(-1, ('/bh get %d %d'):format(e.id, e.n))
        f.at, f.next_at = f.at + 1, os.clock() + (f.at == #f.list and 4 or 1)
        return
    end
    state.fetch = nil
    local short = {}
    for _, item in ipairs(f.list) do
        if app.count_of(item.id) < item.expect then short[#short + 1] = app.name_of(item.id) end
    end
    if #short == 0 then return say('Fetched.') end
    say('Did not arrive: ' .. table.concat(short, ', ') ..
        '. Check Bellhop is loaded and you have room; Safe, Storage and Locker only work at home.')
end

local function chain_next()
    local c = app.chain
    local times, plan = chain.feasible(app.db, c.target, c.want - c.made, app.chain_ctx(), c.choices,
        app.options.use_hq_crystal)
    if times == 0 then return chain_over('not enough materials for another') end
    local step = plan.steps[1]
    c.step = step.recipe.id
    state.turn, state.equip, state.skip = nil, nil, {}
    local ok, why = app.runner:start(step.recipe, step.times)
    if not ok then return chain_over(why) end
    c.ran = true
    say(('Chain: %s, %d synth(s); %d step(s) left.'):format(app.name_of(step.recipe.results[1]), step.times, #plan.steps))
end

local function chain_tick()
    local c = app.chain
    if not c or app.runner.active then return end
    if app.options.stop_on_move and app.runner:moved() then return chain_over('you moved') end
    -- Your own rings go back on between steps, so each step starts from them.
    if os.clock() < c.next_at or state.restore then return end
    chain_next()
end

function app.start_chain(target, want, choices)
    if not ensure_character() then return say('Character not loaded yet.') end
    if app.crafting() then return say('Already crafting; /vs stop first.') end
    if app.trader.active then return say('Buying or selling; /vs stop first.') end
    app.chain = { target = target, want = math.max(1, math.min(want, 999)), made = 0, choices = choices, next_at = 0 }
    state.restore = nil
    chain_next()
end

function app.queue_add(recipe, count)
    local items = app.queue.items
    count = math.max(1, math.min(math.floor(count), 999))
    local last = items[#items]
    if last and last.id == recipe.id and last ~= app.queue.current then
        last.count = math.min(last.count + count, 999)
    else
        items[#items + 1] = { id = recipe.id, count = count }
    end
end

-- The queue with each entry's recipe; entries whose recipe is gone are left out.
function app.queue_entries()
    local out = {}
    for i, e in ipairs(app.queue.items) do
        local r = app.db.by_id[e.id]
        if r then out[#out + 1] = { at = i, entry = e, recipe = r, count = e.count } end
    end
    return out
end

local function queue_next()
    local q = app.queue
    local e = q.items[1]
    local r = e and app.db.by_id[e.id]
    if not r then return queue_over(e and 'a queued recipe is no longer known' or 'finished') end
    state.turn, state.equip, state.skip = nil, nil, {}
    q.current = e
    local ok, why = app.runner:start(r, e.count)
    if not ok then return queue_over(why) end
    q.ran = true
    say(('Queue: %s, %d synth(s); %d recipe(s) after this.'):format(app.name_of(r.results[1]), e.count, #q.items - 1))
end

local function queue_tick()
    local q = app.queue
    if not q.running or app.runner.active then return end
    if q.ran and app.options.stop_on_move and app.runner:moved() then return queue_over('you moved') end
    if os.clock() < q.next_at or state.restore then return end
    queue_next()
end

function app.queue_start()
    if not ensure_character() then return say('Character not loaded yet.') end
    if app.crafting() then return say('Already crafting; /vs stop first.') end
    if app.trader.active then return say('Buying or selling; /vs stop first.') end
    if #app.queue.items == 0 then return say('The queue is empty.') end
    app.queue.running, app.queue.ran, app.queue.next_at = true, false, 0
    state.restore = nil
    queue_next()
end

function app.toggle_favorite(recipe)
    if not ensure_character() then return say('Character not loaded yet.') end
    app.favorites[recipe.id] = not app.favorites[recipe.id] or nil
    if state.favorites_ok then store.save(state.dir .. 'favorites.lua', app.favorites) end
end

function app.craft(recipe, count)
    if not ensure_character() then return say('Character not loaded yet.') end
    if app.chain then return say('A chain is running; /vs stop first.') end
    if app.queue.running then return say('The queue is running; /vs stop first.') end
    if app.trader.active then return say('Buying or selling; /vs stop first.') end
    state.turn, state.equip, state.restore, state.skip = nil, nil, nil, {}
    local ok, why = app.runner:start(recipe, count)
    if not ok then say('Not started: ' .. why) end
end

local function save_learned(recipe)
    local path, lines = learned_dir() .. 'learned.txt', {}
    local existing = read_lines(path)
    if existing then
        for line in existing do lines[#lines + 1] = line end
    end
    ashita.fs.create_directory(learned_dir())
    local f = io.open(path, 'w')
    if not f then return say('Could not save ' .. path) end
    f:write(table.concat(learn.merge(lines, recipe), '\n') .. '\n')
    f:close()
    load_recipes()
end

local function finish(result)
    local pending = state.pending
    state.pending = nil
    if not pending or (result.result ~= 0 and result.result ~= 1) or not ensure_character() then return end
    local outcome = {
        success = result.result == 0, item = result.item, qty = result.qty,
        lost = result.lost, skills = result.skills, animation = pending.animation,
    }
    local learned = learn.observe(app.db, pending, outcome)
    if learned then
        local new = not pending.recipe
        pending.recipe = learned
        save_learned(learned)
        say(('%s recipe: #%d %s'):format(new and 'Learned a new' or 'Corrected a', learned.id,
            app.name_of(learned.results[1])))
    end
    local label = stats.record(app.stats, pending, outcome)
    stats.record(session(), pending, outcome)
    app.save_stats()
    local made = result.result == 0 and app.name_of(result.item) or ''
    local lost = {}
    for _, id in ipairs(result.lost) do lost[#lost + 1] = app.name_of(id) end
    store.append_csv(state.dir .. 'history.csv', 'time,recipe,result,item,qty,lost,day,moon', {
        os.date('%Y-%m-%d %H:%M:%S'), pending.recipe and pending.recipe.id or pending.key, label,
        made, result.result == 0 and result.qty or 0, table.concat(lost, '; '), pending.day, pending.moon,
    })
    -- How far along a run of yours is; finish() runs before the runner counts this synth.
    local run, done, total = app.runner, nil, nil
    if run.active and run.waiting then done, total = run.done + 1, run.done + run.remaining end
    if result.result == 0 then
        print(chatlog.created(made, result.qty, label, done, total))
    else
        print(chatlog.broke(lost, done, total))
    end
end

local function find_recipe(text)
    local id = tonumber(text:match('^#(%d+)$'))
    if id then return app.db.by_id[id] end
    local rows = recipedb.search(app.db, { text = text, by = 'result',
        hide_desynth = app.options.hide_desynth, favorites = app.favorites }, app)
    if #rows == 0 then return nil end
    -- An exact name wins; among several, one you can make right now.
    local best
    for _, row in ipairs(rows) do
        local r = row.recipe
        if app.name_of(r.results[1]):lower() == text:lower() then
            if recipedb.craftable(r, app.supply_of, app.options.use_hq_crystal) > 0 then return r end
            best = best or r
        end
    end
    if best then return best end
    if #rows == 1 then return rows[1].recipe end
    say(('%d recipes match; use the window, or /vs craft #id:'):format(#rows))
    for i = 1, math.min(#rows, 8) do
        say(('  #%d %s'):format(rows[i].recipe.id, ui.label_of(app, rows[i].recipe)))
    end
    return nil, true
end

local function set_price(words, gil)
    local wanted = table.concat(words, ' '):lower()
    for _, r in ipairs(app.db.list) do
        for _, list in ipairs({ r.results, r.ingredients, { r.crystal, r.hqcrystal } }) do
            for _, id in ipairs(list) do
                if app.name_of(id):lower() == wanted then
                    if not ensure_character() then return say('Character not loaded yet.') end
                    app.set_price(id, gil)
                    if gil <= 0 then return say(('Your price for %s is removed.'):format(app.name_of(id))) end
                    return say(('%s is now %d gil.'):format(app.name_of(id), gil))
                end
            end
        end
    end
    say('No item in the recipe data is called "' .. wanted .. '".')
end

local function help()
    say('/vs - show or hide the window')
    say('/vs craft <result name or #id> [count]')
    say('/vs chain <result name or #id> [count] - make the parts first, then this')
    say('/vs last [count] - repeat your last synth')
    say('/vs stop')
    say('/vs day any|hq|safe|<day name> - which day to craft on')
    say('/vs moon any|hq|safe [percent] - which moon')
    say('/vs face any|best|n|ne|e|se|s|sw|w|nw - which way to face')
    say('/vs rings on|off - wear anti-HQ rings while crafting')
    say('/vs rings restore on|off - put your own gear back when crafting stops')
    say('/vs gear on|off - wear your best skill gear while crafting')
    say('/vs price <item name> <gil> - your own price; 0 removes it')
    say('/vs check | icons | reload | help')
end

ashita.events.register('command', 'valsynth_command', function (e)
    local args = e.command:args()
    local cmd = (args[1] or ''):lower()
    if cmd ~= '/vs' and cmd ~= '/valsynth' then return end
    e.blocked = true
    local sub = (args[2] or ''):lower()

    if sub == '' then
        ui.open[1] = not ui.open[1]
    elseif sub == 'stop' then
        if app.crafting() or app.trader.active or app.scan:busy() then app.stop('you typed stop') else say('Nothing is running.') end
    elseif sub == 'craft' and args[3] then
        local last = #args
        local count = 1
        if last > 3 and tonumber(args[last]) then
            count, last = tonumber(args[last]), last - 1
        end
        local text = table.concat(args, ' ', 3, last)
        local recipe, listed = find_recipe(text)
        if recipe then app.craft(recipe, count)
        elseif not listed then say('No recipe found for "' .. text .. '".') end
    elseif sub == 'chain' and args[3] then
        local last = #args
        local count = 1
        if last > 3 and tonumber(args[last]) then
            count, last = tonumber(args[last]), last - 1
        end
        local text = table.concat(args, ' ', 3, last)
        local recipe, listed = find_recipe(text)
        if recipe then app.start_chain(recipe, count, {})
        elseif not listed then say('No recipe found for "' .. text .. '".') end
    elseif sub == 'last' then
        if state.last and state.last.recipe then app.craft(state.last.recipe, tonumber(args[3]) or 1)
        else say('No known recipe to repeat yet.') end
    elseif sub == 'price' and #args >= 4 and tonumber(args[#args]) then
        if ensure_character() then
            local words = {}
            for i = 3, #args - 1 do words[#words + 1] = args[i] end
            set_price(words, tonumber(args[#args]))
        end
    elseif sub == 'day' then
        local wanted, goal = (args[3] or ''):lower(), nil
        for _, g in ipairs({ 'any', 'hq', 'safe' }) do
            if wanted == g then goal = g end
        end
        for _, name in ipairs(vana.DAYS) do
            if wanted == name:lower() then goal = name end
        end
        if goal then
            app.options.day_goal = goal
            app.save_options()
        end
        say('Craft on: ' .. app.options.day_goal .. (goal and '' or '. Choose any, hq, safe or a day name.'))
    elseif sub == 'moon' then
        local wanted, limit = (args[3] or ''):lower(), tonumber(args[4])
        local known = wanted == 'any' or wanted == 'hq' or wanted == 'safe'
        if known then
            app.options.moon_goal = wanted
            if limit then app.options.moon_limit = math.max(5, math.min(math.floor(limit), 50)) end
            app.save_options()
        end
        say(('Moon: %s, within %d%% of new or full%s'):format(app.options.moon_goal, app.options.moon_limit,
            known and '' or '. Choose any, hq or safe.'))
    elseif sub == 'face' then
        local wanted, goal = (args[3] or ''):upper(), nil
        if wanted == 'ANY' or wanted == 'BEST' then goal = wanted:lower() end
        for _, name in ipairs(recipedb.FACINGS) do
            if wanted == name then goal = name end
        end
        if goal then
            app.options.facing_goal = goal
            app.save_options()
        end
        say(('Face: %s (you face %s)%s'):format(app.options.facing_goal, app.facing() or 'unknown',
            goal and '' or '. Choose any, best or a compass direction.'))
    elseif sub == 'gear' then
        local wanted = (args[3] or ''):lower()
        if wanted == 'on' or wanted == 'off' then
            app.options.craft_gear = wanted == 'on'
            app.save_options()
        end
        say('Wear skill gear: ' .. (app.options.craft_gear and 'on' or 'off'))
    elseif sub == 'rings' then
        local key, wanted = 'anti_hq_rings', (args[3] or ''):lower()
        if wanted == 'restore' then key, wanted = 'restore_rings', (args[4] or ''):lower() end
        if wanted == 'on' or wanted == 'off' then
            app.options[key] = wanted == 'on'
            app.save_options()
        end
        say(('Anti-HQ rings: %s; put your own back afterwards: %s'):format(
            app.options.anti_hq_rings and 'on' or 'off', app.options.restore_rings and 'on' or 'off'))
    elseif sub == 'icons' then
        -- /vs icons [item id]: 4096 is the fire crystal.
        icons.diagnose(tonumber(args[3]) or 4096, say)
    elseif sub == 'check' then
        if app.runner.check_failed then say('Check byte: MISMATCH with your client. Crafting is disabled.')
        elseif app.runner.check_passed then say('Check byte: matches your client.')
        else say('Check byte: not verified yet. Start one synth from the game menu to verify it.') end
    elseif sub == 'reload' then
        app.stop('recipes reloaded')
        load_recipes()
        say(('%d recipes loaded.'):format(#app.db.list))
    else
        help()
    end
end)

ashita.events.register('packet_out', 'valsynth_out', function (e)
    if e.id == 0x015 then
        state.rotation = e.data:byte(0x15)
        return
    end
    if e.id ~= 0x096 or app.runner:is_own(e.data) then return end
    local synth = packet.parse_synth(e.data)
    if #synth.items == 0 then return end
    if not e.injected then
        if packet.check_byte(synth.crystal, synth.items[1], #synth.items) == synth.check then
            app.runner.check_passed = true
        else
            app.runner.check_failed = true
            say('The check byte does not match your client. Crafting is disabled; please report this.')
        end
    end
    app.stop('another synth was started')
    app.runner:note_synth()
    local key = recipedb.key(synth.crystal, synth.items)
    set_pending(key, app.db.by_key[key], synth.crystal, synth.items)
end)

ashita.events.register('packet_in', 'valsynth_in', function (e)
    if e.id == 0x04C then
        app.trader:receive(e.data)
    elseif e.id == 0x030 then
        local anim = packet.parse_animation(e.data)
        if anim.player ~= my_id() or not state.pending then return end
        state.pending.animation = anim.result
        if app.options.announce then
            local r = state.pending.recipe
            print(chatlog.start(anim.result, r and ui.label_of(app, r)))
        end
    elseif e.id == 0x06F then
        local result = packet.parse_result(e.data)
        finish(result)
        app.runner:on_result(result.result)
    elseif e.id == 0x029 then
        local m = packet.parse_message(e.data)
        if m.sender ~= my_id() then return end
        if m.message == 38 and m.param >= 49 and m.param <= 56 then
            local attempt = state.pending or state.last
            if attempt and os.clock() - attempt.at < 60 and ensure_character() then
                stats.skillup(app.stats, attempt.key, m.param - 48, m.value)
                stats.skillup(session(), attempt.key, m.param - 48, m.value)
                app.save_stats()
            end
        elseif (m.message == 94 or m.message == 316) and app.runner.waiting then
            state.pending = nil
            app.stop('the server refused the synth (wait longer, or not allowed here)')
        end
    elseif e.id == 0x017 then
        local c = packet.parse_chat(e.data)
        if c.gm then
            app.stop('a GM sent you a message')
        elseif c.mode == 3 and app.options.stop_on_tell then
            app.stop('you got a tell')
        end
    elseif e.id == 0x00A or e.id == 0x00B then
        state.pending = nil
        app.stop('you changed zones')
        app.trader.menu = nil
    end
end)

ashita.events.register('d3d_present', 'valsynth_present', function ()
    if not ensure_character() then return end
    chain_tick()
    queue_tick()
    fetch_tick()
    app.scan:tick()
    fetcher:tick(os.clock())
    app.trader:tick()
    local sent = app.runner:tick()
    restore_gear()
    if sent then set_pending(sent.key, sent.recipe, sent.crystal, sent.items) end
    ui.draw(app)
end)

settings.register('settings', 'valsynth_settings', function (s)
    if s then
        app.options = s
        app.runner.options = s
    end
end)

ashita.events.register('plugin_event', 'valsynth_plugin', function (e)
    if e.name == ahdb.RESPONSE or e.name == ahdb.STATUS then fetcher:receive(e.data) end
end)

ashita.events.register('unload', 'valsynth_unload', function ()
    if fetcher:busy() then save_history() end
    app.stop('addon unloaded')
    -- No more frames after this, so one attempt is all there is.
    if state.restore and idle() then equip(restore_changes(), false) end
    settings.save()
end)

load_recipes()
load_history()
ui.open[1] = false
say(('%d recipes loaded. /vs opens the window.'):format(#app.db.list))
