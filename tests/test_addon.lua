local root, scratch = ...
local H = assert(loadfile(root .. '/tests/harness.lua'))(root, scratch)
assert(loadfile(root .. '/addons/valsynth/valsynth.lua'))()

local packet = require('lib.packet')
local recipedb = require('lib.recipedb')
local store = require('lib.store')

local passed = 0
local function check(cond, what)
    if not cond then error('FAILED: ' .. what .. '\n' .. table.concat(H.printed, '\n'), 2) end
    passed = passed + 1
end
local function str(bytes) local t = {} for i, b in ipairs(bytes) do t[i] = string.char(b) end return table.concat(t) end
local function le16(v) return v % 256, math.floor(v / 256) end
local function le32(v) local a, b = le16(v % 65536); local c, d = le16(math.floor(v / 65536)); return a, b, c, d end
local function pkt(size, fields)
    local b = {}
    for i = 1, size do b[i] = 0 end
    for off, values in pairs(fields) do
        for i, v in ipairs(values) do b[off + i] = v end
    end
    return str(b)
end
local function incoming(id, data) H.events.packet_in({ id = id, data = data }) end
local function command(s)
    local e = { command = s }
    H.events.command(e)
    return e
end
local function frame() H.events.d3d_present() end
local function result(code, item, qty, lost)
    local f = { [4] = { code }, [6] = { qty or 0 }, [8] = { le16(item or 0) } }
    if lost then f[0x0A] = { le16(lost) } end
    incoming(0x06F, pkt(0x40, f))
end
local function animation(param) incoming(0x030, pkt(0x10, { [4] = { le32(4242) }, [0x0C] = { param } })) end
local function said(text)
    for _, line in ipairs(H.printed) do if line:find(text, 1, true) then return true end end
    return false
end

-- recipe 37: fire crystal, four ingredients
H.names[123] = 'test result'
H.names[4096] = 'fire crystal'
-- the same item split over two stacks must be allocated across both
H.bag = { { 4096, 12 }, { 651, 1 }, { 662, 1 }, { 708, 5 }, { 2418, 1 }, { 651, 2 }, { 662, 2 }, { 2418, 2 } }

check(command('/vs').blocked, '/vs is consumed')
command('/vs craft #37 2')
frame()
check(#H.sent == 1 and H.sent[1].id == 0x096, 'one synth sent')
local first = H.sent[1].bytes
check(#first == 36, 'packet size')
local parsed = packet.parse_synth(str(first))
check(parsed.crystal == 4096 and #parsed.items == 4, 'crystal and count')
check(parsed.items[1] == 651 and parsed.items[2] == 662 and parsed.items[3] == 708 and parsed.items[4] == 2418, 'sorted ingredients')
check(parsed.check == ((4096 + 3) * (651 + 7) * 9) % 127, 'check byte')
check(first[9] == 1 and first[0x1A + 1] == 2 and first[0x1A + 2] == 3, 'slot numbers')
H.events.packet_out({ id = 0x096, data = str(first), injected = true })
frame()
check(#H.sent == 1, 'waits for the result')

animation(2)
H.clock = H.clock + 6
result(0, 123, 1)
H.clock = H.clock + 4
frame()
check(#H.sent == 1, 'respects the 11 second interval')
H.clock = H.clock + 2
frame()
check(#H.sent == 2, 'sends the second synth')
animation(1)
result(1, 0, 0, 651)
check(said('finished'), 'stops when the count is done')

local saved = store.load(scratch .. '/config\\addons\\valsynth\\Tester_4242\\stats.lua')
local key = recipedb.key(4096, { 651, 662, 708, 2418 })
local e = saved and saved[key]
check(e and e.attempts == 2 and e.HQ1 == 1 and e.breaks == 1, 'stats saved')
check(e.lost['651'] == 1 and e.used['4096'] == 2, 'materials counted')

-- skill up right after
incoming(0x029, pkt(0x1C, { [4] = { le32(4242) }, [0x0C] = { le32(50) }, [0x10] = { le32(3) }, [0x18] = { 38 } }))
saved = store.load(scratch .. '/config\\addons\\valsynth\\Tester_4242\\stats.lua')
check(saved[key].skillups['2'] == 3, 'skill gain counted')

local function started(reason, disturb)
    H.clock = H.clock + 60
    H.pos, H.zone, H.status = { 0, 0 }, 230, 0
    H.printed = {}
    command('/vs craft #37 5')
    frame()
    local n = #H.sent
    disturb()
    H.clock = H.clock + 60
    frame()
    check(said(reason), 'stops: ' .. reason)
    check(#H.sent == n, 'no further synth after ' .. reason)
    incoming(0x00A, pkt(0x10, {}))
end
started('you moved', function () H.pos = { 3, 0 } end)
started('you got a tell', function () incoming(0x017, pkt(0x40, { [4] = { 3 } })) end)
started('a GM sent', function () incoming(0x017, pkt(0x40, { [4] = { 1 }, [5] = { 1 } })) end)
started('you changed zones', function () incoming(0x00A, pkt(0x10, {})) end)
started('no result from the server', function () end)
started('does not know this recipe', function () result(3) end)
started('refused the synth', function () incoming(0x029, pkt(0x1C, { [4] = { le32(4242) }, [0x18] = { 94 } })) end)
started('you typed stop', function () command('/vs stop') end)

-- in the addon: eats before the synth, then crafts
H.clock = H.clock + 600
local bag_before = H.bag
H.options.food, H.options.day_goal, H.options.moon_goal, H.options.facing_goal = 5784, 'any', 'any', 'any'
H.status, H.skill, H.buffs = 0, 60, {}
H.names[5784], H.names[4096] = 'Coconut Rusk', 'fire crystal'
H.bag = { { 4096, 12 }, { 651, 9 }, { 662, 9 }, { 708, 9 }, { 2418, 9 }, { 5784, 1 } }
H.commands, H.printed = {}, {}
local packets = #H.sent
local function ate()
    for _, c in ipairs(H.commands) do if c == '/item "Coconut Rusk" <me>' then return true end end
    return false
end
command('/vs craft #37')
for _ = 1, 12 do H.clock = H.clock + 1; frame() end
check(ate() and #H.sent == packets, 'the addon eats before it crafts')
H.buffs = { [0] = 251 }
for _ = 1, 30 do H.clock = H.clock + 1; frame() end
check(#H.sent == packets + 1, 'and crafts once fed')
command('/vs stop')

H.options.food, H.buffs, H.bag, H.skill = 0, nil, bag_before, 60
H.clock = H.clock + 60

-- clusters: opened when the crystals run out, never for a synth that cannot be made
H.clock = H.clock + 60
do
    local Runner, rdb = require('lib.runner'), require('lib.recipedb')
    check(rdb.cluster_of(4096) == 4104 and rdb.cluster_of(4103) == 4111 and rdb.cluster_of(4238) == nil, 'cluster ids')
    local bag, free, t, log = {}, 20, 1000, {}
    local r = { id = 1, crystal = 4096, hqcrystal = 4238, ingredients = { 651 }, keyitem = 0, key = 'k' }
    local odds = rdb.odds
    rdb.odds = function () return { ok = true } end
    local run = Runner.new({
        now = function () return t end, say = function (m) log[#log + 1] = m end,
        inventory = function ()
            local out = {}
            for i, e in ipairs(bag) do out[i] = { index = i, id = e[1], count = e[2], flags = 0 } end
            return out
        end,
        free_slots = function () return free end, send = function () log[#log + 1] = 'SYNTH' end,
        command = function (c) log[#log + 1] = c end, name_of = function (id) return 'i' .. id end,
        position = function () return 0, 0 end, status = function () return 0 end, zone = function () return 1 end,
        day_wait = function () end, gear_wait = function () end, face_wait = function () end,
    }, { use_clusters = true, delay = 4 })
    local function begin(items, slots)
        run:stop('reset')
        run.sent_at, bag, free, log, t = nil, items, slots or 20, {}, t + 100
        run:start(r, 1)
    end
    local function step(seconds) t = t + (seconds or 1); run:tick() end
    local function count(what)
        local n = 0
        for _, m in ipairs(log) do if m:find(what, 1, true) then n = n + 1 end end
        return n
    end
    begin({ { 4104, 3 }, { 651, 2 } })
    step(); step(); step()
    check(count('/item "i4104" <me>') == 1 and count('SYNTH') == 0, 'one cluster used, waiting for crystals')
    bag = { { 4104, 2 }, { 651, 2 }, { 4096, 12 } }
    step(); check(count('SYNTH') == 0, 'lets the item use finish')
    step(5); check(count('SYNTH') == 1 and count('/item') == 1, 'then synths')
    begin({ { 4104, 3 }, { 651, 2 } })
    for _ = 1, 40 do step() end
    check(count('/item') == 3 and count('could not use the i4104') == 1 and count('SYNTH') == 0, 'gives up')
    begin({ { 4104, 3 }, { 651, 2 } })
    step(); bag = { { 4104, 2 }, { 651, 2 } }
    for _ = 1, 20 do step() end
    check(count('/item') == 1 and count('no crystals came out') == 1, 'never a second on a guess')
    begin({ { 4104, 3 } }); step()
    check(count('/item') == 0 and count('out of i651') == 1, 'not opened without the ingredients')
    begin({ { 4104, 3 }, { 651, 2 } }, 1); step()
    check(count('/item') == 0 and count('too full') == 1, 'needs two slots')
    begin({ { 4104, 1 }, { 651, 2 } }, 1); step()
    check(count('/item') == 1, 'one slot is enough for the last cluster')
    run.options.use_clusters = false
    begin({ { 4104, 3 }, { 651, 2 } }); step()
    check(count('/item') == 0 and count('out of i4096') == 1, 'off by default')
    rdb.odds = odds

    -- in the addon: clusters count as crystals, and the chain tab starts a chain from the top
    local held = H.bag
    H.bag = { { 4104, 1 }, { 651, 9 }, { 662, 9 }, { 708, 9 }, { 2418, 9 } }
    H.options.use_clusters, H.names[4104] = true, 'Fire Cluster'
    H.commands, H.printed = {}, {}
    local packets = #H.sent
    command('/vs craft #37')
    H.clock = H.clock + 1; frame()
    check(H.commands[1] == '/item "Fire Cluster" <me>' and #H.sent == packets, 'the addon opens a cluster')
    H.bag[#H.bag + 1] = { 4096, 12 }
    for _ = 1, 8 do H.clock = H.clock + 1; frame() end
    check(#H.sent == packets + 1, 'and crafts with it')
    command('/vs stop')
    H.options.use_clusters, H.bag = false, held
end

-- missing materials, low skill
H.clock = H.clock + 60
local bag = H.bag
H.bag = { { 4096, 1 } }
H.printed = {}
command('/vs craft #37')
local n = #H.sent
frame()
check(said('out of') and #H.sent == n, 'missing ingredient')
H.bag = bag
H.skill = 0
H.printed = {}
command('/vs craft #37')
check(said('more than 15 levels'), 'skill gate')
H.skill = 60

-- flagged items (bazaar, equipped) are not used
H.clock = H.clock + 60
H.bag = { { 4096, 12, 5 }, { 651, 9 }, { 662, 9 }, { 708, 9 }, { 2418, 9 } }
H.printed = {}
command('/vs craft #37')
frame()
check(said('out of fire crystal'), 'flagged crystal skipped')
H.bag = bag

-- by name
H.clock = H.clock + 60
H.printed = {}
command('/vs craft test result')
frame()
check(#H.sent > n, 'craft by result name')
result(0, 123, 1)

-- waits for the day, then starts; pauses again when it ends
H.clock = H.clock + 60
H.unix = 1009810800 + 3456 * 8 * 100 -- start of a Firesday
check(require('lib.vana').day() == 0 and require('lib.vana').now() == 'Firesday', 'day number')
check(require('lib.vana').next(function (d) return d == 2 end) == 3456 * 2, 'seconds to a day')
command('/vs day hq')
H.pos, H.zone, H.status, H.printed = { 0, 0 }, 230, 0, {}
command('/vs stop')
command('/vs craft #37 3')
local before = #H.sent
frame()
H.clock = H.clock + 3000
frame()
check(#H.sent == before and said('Waiting: Watersday'), 'holds until the day')
H.unix = H.unix + 3456 * 2
frame()
check(#H.sent == before + 1, 'starts on the day')
H.unix = H.unix + 3456
result(0, 123, 1)
H.clock = H.clock + 60
frame()
check(#H.sent == before + 1, 'pauses when the day ends')
command('/vs day any')
frame()
check(#H.sent == before + 2, 'any day resumes')
command('/vs stop')
H.unix = nil
-- moon and facing
local vana = require('lib.vana')
check(recipedb.facing(0) == 'SE' and recipedb.facing(64) == 'S' and recipedb.facing(192) == 'N'
    and recipedb.facing(240) == 'E', 'facing sectors')
check(recipedb.best_facing({ crystal = 4096 }) == 'NW' and recipedb.best_facing({ crystal = 4097 }) == 'E', 'best facing')
check(recipedb.moon_matches(20, 'hq', 25) and not recipedb.moon_matches(20, 'safe', 25)
    and recipedb.moon_matches(80, 'safe', 25), 'moon goals')
local start = 1009810800 + 3456 * 8 * 100
local seconds, day, moon = vana.next(function (d, m) return d == 7 and m <= 5 end, start)
check(seconds and day == 7 and moon <= 5 and select(2, vana.now(start + seconds)) == moon, 'day and moon together')

local function turn(rotation) H.events.packet_out({ id = 0x015, data = pkt(0x20, { [0x14] = { rotation } }) }) end
H.clock = H.clock + 60
H.pos, H.printed = { 0, 0 }, {}
command('/vs face best')
turn(64)
command('/vs craft #37 2')
before = #H.sent
frame()
local function byte_of(yaw) return math.floor(yaw % (2 * math.pi) / (2 * math.pi) * 256 + 0.5) % 256 end
for _, name in ipairs(recipedb.FACINGS) do
    check(recipedb.facing(byte_of(recipedb.yaw_of(name))) == name, 'auto-turn yaw ' .. name)
end
check(H.turns == 1 and byte_of(H.yaw) == 160 and said('turning to face NW'), 'turns you')
H.pos = { 3, 0 } -- turning may move you a step
frame()
check(#H.sent == before and H.turns == 1, 'holds until the turn is confirmed')
for _ = 1, 5 do H.clock = H.clock + 2; frame() end
check(H.turns == 3 and said('Auto-turn did not work') and #H.sent == before, 'gives up after three tries')
turn(160)
frame()
check(#H.sent == before + 1, 'starts when facing')
command('/vs stop')
command('/vs face any')
command('/vs moon safe 10')
H.unix = start
local wait = 0
for d = 0, 167 do
    local _, m = vana.now(start + d * 3456)
    if m >= 90 then wait = d break end
end
H.unix = start + (wait + 40) * 3456 -- well past full
H.clock = H.clock + 60
H.printed = {}
command('/vs craft #37')
before = #H.sent
frame()
check(#H.sent == before and said('Waiting:'), 'holds for the moon')
H.unix = start + wait * 3456
frame()
check(#H.sent == before + 1, 'starts on the moon')
command('/vs stop')
command('/vs moon any')
H.unix = nil

-- the Options tab has the day, moon and facing settings
H.tab, H.drawn = 'Options', {}
frame()
local drawn = table.concat(H.drawn, '\n')
check(drawn:find('Timing: wait to craft until', 1, true) and drawn:find('You face', 1, true), 'options tab settings')
H.tab = nil

-- anti-HQ rings
local two = { skills = { 10, 0, 40, 5, 0, 0, 0, 0 } }
check(table.concat(recipedb.main_crafts(two), ',') == '3,1', 'primary and secondary crafts')
check(table.concat(recipedb.rings_for(two, { [15819] = true, [15821] = true }), ',') == '15821,15819', 'both rings')
check(table.concat(recipedb.rings_for(two, { [28587] = true }), ',') == '28587', 'all-craft ring')
check(#recipedb.rings_for(two, { [15826] = true }) == 0, 'no ring')

command('/vs rings on')
H.clock = H.clock + 60
H.printed, H.commands = {}, {}
command('/vs craft #37')
before = #H.sent
frame()
check(#H.sent == before and said('no anti-HQ ring'), 'will not craft without a ring')

local bag_size = #H.bag
H.names[15819] = "Carpenter's Ring"
for _, id in pairs(recipedb.RINGS) do H.bag[#H.bag + 1] = { id, 1 } end
H.clock = H.clock + 60
command('/vs craft #37')
frame()
check(#H.sent == before and #H.commands >= 1 and H.commands[1]:match('^/equip ring1 "'), 'equips first')
local craft = recipedb.main_crafts({ skills = { 1, 0, 0, 0, 0, 0, 0, 0 } })[1]
check(craft == 1, 'single craft')
local wanted = #H.commands
for i = bag_size + 1, #H.bag do
    if H.commands[1]:find(H.names[H.bag[i][1]] or ('item' .. H.bag[i][1]), 1, true) then H.worn[13] = i end
    if H.commands[2] and H.commands[2]:find(H.names[H.bag[i][1]] or ('item' .. H.bag[i][1]), 1, true) then H.worn[14] = i end
end
frame()
check(#H.sent == before + 1 and #H.commands == wanted, 'crafts once the rings are on')
command('/vs stop')
H.worn, H.commands, H.printed = {}, {}, {}
H.clock = H.clock + 60
command('/vs craft #37')
before = #H.sent
for _ = 1, 5 do frame(); H.clock = H.clock + 3 end
check(#H.sent == before and said('could not equip'), 'gives up if the ring will not go on')
-- your own rings come back
H.names[99] = 'Old Ring'
H.bag[#H.bag + 1] = { 99, 1 }
local old = #H.bag
local function at(id) for i = bag_size + 1, #H.bag do if H.bag[i][1] == id then return i end end end
local function idle_frames(n) for _ = 1, n do H.clock = H.clock + 3; frame() end end
idle_frames(2)
H.worn, H.commands = { [13] = old }, {}
H.clock = H.clock + 60
command('/vs craft #37')
frame()
check(H.commands[1] and H.commands[1]:match('^/equip ring1 '), 'swaps off your ring')
H.worn[13] = at(recipedb.RINGS[1])
frame()
H.commands = {}
command('/vs stop')
idle_frames(1)
check(H.commands[1] == '/equip ring1 "Old Ring"', 'puts your ring back')
H.worn[13] = old
idle_frames(3)
check(#H.commands == 1, 'restores once')
-- a new synth that does not call for them takes them off, even with restore off
command('/vs rings off')
command('/vs rings restore off')
H.worn, H.commands = { [14] = at(recipedb.RINGS[2]) }, {}
H.clock = H.clock + 60
command('/vs craft #37')
before = #H.sent
frame()
check(#H.sent == before and H.commands[1] == '/equip ring2', 'takes off an uncalled-for ring first')
H.worn = {}
frame()
check(#H.sent == before + 1, 'then crafts')
command('/vs stop')
idle_frames(2)
check(#H.commands == 1, 'nothing to restore')
command('/vs rings restore on')
while #H.bag > bag_size do table.remove(H.bag) end

-- skill gear: the best item per slot, then your own back
local geardb = require('lib.geardb')
local wood = { skills = { 20, 5, 0, 0, 0, 0, 0, 0 } }
local best = geardb.best(wood, { [14392] = true, [14393] = true, [10948] = true, [10949] = true })
check(best.body == 14392 and best.neck == 10948 and best.hands == nil, 'main craft gear wins')
H.names[10948], H.names[99] = 'Carver Torque', 'Old Neck'
H.bag[#H.bag + 1] = { 99, 1 }
H.bag[#H.bag + 1] = { 10948, 1 }
command('/vs gear on')
H.worn, H.commands = { [9] = bag_size + 1 }, {}
H.clock = H.clock + 60
command('/vs craft #37')
before = #H.sent
frame()
check(#H.sent == before and H.commands[1] == '/equip neck "Carver Torque"', 'equips skill gear first')
H.worn[9] = bag_size + 2
frame()
check(#H.sent == before + 1, 'crafts in the gear')
command('/vs stop')
H.commands = {}
idle_frames(1)
check(H.commands[1] == '/equip neck "Old Neck"', 'your own gear comes back')
H.worn[9] = bag_size + 1
idle_frames(2)
check(#H.commands == 1, 'gear restored once')
-- gear that will not go on is left off
H.worn, H.commands = {}, {}
H.clock = H.clock + 60
command('/vs craft #37')
before = #H.sent
for _ = 1, 4 do frame(); H.clock = H.clock + 3 end
frame()
check(#H.commands == 3 and #H.sent == before + 1, 'crafts without unequippable gear')
command('/vs stop')
idle_frames(2)
command('/vs gear off')
while #H.bag > bag_size do table.remove(H.bag) end

-- recipes learned from results
do
    local recipedb = require('lib.recipedb')
    local learn = require('lib.learn')
    local packet = require('lib.packet')
    local parsed = packet.parse_result(pkt(0x40, { [4] = { 0 }, [0x1A] = { 49 }, [0x1B] = { 53 } }))
    check(#parsed.skills == 2 and parsed.skills[1] == 49 and parsed.skills[2] == 53, 'result skills')

    local list = function (t) local i = 0 return function () i = i + 1 return t[i] end end
    local db = recipedb.build(list({ '1;1;0;5,0,0,0,0,0,0,0;4096,4238;10;20,21,22,23;1,1,1,1' }))
    local attempt = { crystal = 4239, items = { 31, 30 } }
    local new = learn.observe(db, attempt, { success = true, item = 40, qty = 1, skills = { 49, 53 }, animation = 2 })
    check(new.id == learn.first_id and new.level_unknown and new.skills[1] == 1 and new.skills[5] == 1
        and new.crystal == 4097 and new.hqcrystal == 4239, 'new recipe')
    local back = recipedb.parse_line(learn.line(new))
    check(back.level_unknown and back.key == recipedb.key(4097, { 30, 31 }), 'learned line reads back')
    check(learn.observe(db, attempt, { success = false, item = 0, qty = 0, skills = { 49 } }) == nil, 'a break teaches nothing')

    local nq = learn.observe(db, { recipe = back, crystal = 4097, items = { 30, 31 } },
        { success = true, item = 41, qty = 1, animation = 0 })
    check(nq.results[1] == 41 and nq.results[2] == 40, 'NQ replaces the placeholder')

    local known = db.by_id[1]
    local try = function (item, animation)
        return learn.observe(db, { recipe = known }, { success = true, item = item, qty = 1, animation = animation })
    end
    check(try(20, 0) == nil and try(22, 2) == nil and try(20, nil) ~= 1, 'matching results teach nothing')
    local fixed = try(50, 0)
    check(fixed.results[1] == 50 and fixed.id == 1 and known.results[1] == 20, 'corrected NQ')
    check(try(51, 2).results[2] == 51, 'corrected HQ')

    local lines = learn.merge(learn.merge({ '# note' }, new), nq)
    check(#lines == 2 and lines[2] == learn.line(nq), 'merge replaces by id')

    local layered = recipedb.build(list({ '1;1;0;5,0,0,0,0,0,0,0;4096,4238;10;20,20,20,20;1,1,1,1' }), nil,
        list({ '2;1;0;9,0,0,0,0,0,0,0;4096,4238;10;60,60,60,60;1,1,1,1' }))
    check(layered.by_key[recipedb.key(4096, { 10 })].id == 2, 'the later layer wins the combination')
end

-- a manual synth is recorded and verifies the check byte
H.clock = H.clock + 60
local manual = str(first)
H.events.packet_out({ id = 0x096, data = manual, injected = false })
H.printed = {}
command('/vs check')
check(said('matches your client'), 'check byte verified')
result(0, 123, 1)

-- an unknown hand synth is learned, saved and loaded
do
    local packet, store = require('lib.packet'), require('lib.store')
    local unknown = str(packet.build_synth(4096, 1, { 7001, 7002 }, { 2, 3 }))
    H.events.packet_out({ id = 0x096, data = unknown, injected = false })
    H.printed = {}
    animation(0)
    incoming(0x06F, pkt(0x40, { [4] = { 0 }, [6] = { 2 }, [8] = { le16(7003) }, [0x1A] = { 50 } }))
    check(said('Learned a new recipe: #900000'), 'says it learned')
    local f = io.open(scratch .. '/config\\addons\\valsynth\\learned.txt', 'r')
    check(f and f:read('*l') == '900000;1;0;0,1,0,0,0,0,0,0;4096,4238;7001,7002;7003,7003,7003,7003;2,2,2,2;?', 'learned file')
    if f then f:close() end
    H.printed = {}
    command('/vs craft #900000')
    check(not said('recipes match') and not said('Unknown'), 'learned recipe can be chosen')
    command('/vs stop')
    H.clock = H.clock + 60
    H.events.packet_out({ id = 0x096, data = unknown, injected = false })
    H.printed = {}
    animation(0)
    incoming(0x06F, pkt(0x40, { [4] = { 0 }, [6] = { 2 }, [8] = { le16(7003) }, [0x1A] = { 50 } }))
    check(not said('recipe: #'), 'nothing new the second time')
end

-- a chain: make the part, then the thing made from it
do
    local path = scratch .. '/config\\addons\\valsynth\\learned.txt'
    local f = io.open(path, 'a')
    f:write('910000;1;0;1,0,0,0,0,0,0,0;4096,4238;8000;8001,8001,8001,8001;1,1,1,1\n')
    f:write('910001;1;0;1,0,0,0,0,0,0,0;4096,4238;8001;8002,8002,8002,8002;1,1,1,1\n')
    f:close()
    command('/vs reload')
    H.clock = H.clock + 60
    H.bag, H.printed = { { 4096, 9 }, { 8000, 9 } }, {}
    local n = #H.sent
    local function run(frames) for _ = 1, frames do H.clock = H.clock + 4; frame() end end
    command('/vs chain #910001 2')
    run(1)
    check(#H.sent == n + 1 and said('Chain: item8001, 2 synth'), 'chain starts with the part')
    for _ = 1, 2 do
        animation(0)
        result(0, 8001, 1)
        H.bag[#H.bag + 1] = { 8001, 1 }
        run(4)
    end
    check(#H.sent == n + 3 and said('Chain: item8002, 2 synth'), 'then the final synth')
    for _ = 1, 2 do
        animation(0)
        result(0, 8002, 1)
        run(4)
    end
    check(#H.sent == n + 4 and said('Chain ended: finished. Final synth done 2 of 2'), 'chain finishes')

    H.printed = {}
    H.bag = { { 4096, 9 }, { 8000, 9 } }
    H.clock = H.clock + 60
    command('/vs chain #910001 1')
    run(1)
    animation(0)
    result(0, 8001, 1)
    H.bag[#H.bag + 1] = { 8001, 1 }
    n = #H.sent
    command('/vs stop')
    run(5)
    check(#H.sent == n and said('Chain ended: you typed stop'), 'stop between steps ends the chain')

    H.tab, H.click, H.press, H.drawn = 'Recipes', true, 'Set as chain', {}
    frame()
    H.tab, H.press, H.drawn = 'Chain', nil, {}
    frame()
    check(table.concat(H.drawn, '\n'):find('Steps to craft now') and table.concat(H.drawn, '\n'):find('Shopping list for') and table.concat(H.drawn, '\n'):find('The whole chain for'), 'chain tab draws')
    n = #H.sent
    H.clock, H.printed = H.clock + 60, {}
    require('lib.ui').set_chain({ id = 910001 })
    H.tab, H.press = 'Chain', 'Start chain'
    frame()
    H.tab, H.click, H.press = nil, nil, nil
    run(1)
    check(said('Chain:') and #H.sent == n + 1, 'Start chain button on the chain tab')
    command('/vs stop')
    H.bag = {}
end

local bad = manual:sub(1, 4) .. string.char((manual:byte(5) + 1) % 127) .. manual:sub(6)
H.events.packet_out({ id = 0x096, data = bad, injected = false })
H.printed = {}
command('/vs craft #37')
check(said('check byte did not match'), 'mismatch disables crafting')

-- every tab draws
command('/vs price test result 500')
for _, tab in ipairs({ 'Recipes', 'Stats', 'Options' }) do
    H.tab, H.click, H.drawn = tab, true, {}
    frame()
    frame()
    check(#H.drawn > 0, 'draws ' .. tab)
end
H.tab, H.click, H.drawn = 'Stats', true, {}
frame()
frame()
local shown = table.concat(H.drawn, '\n')
check(shown:find('NQ %d+, HQ1 %d+, HQ2 %d+, HQ3 %d+, break %d+') and shown:find('\nHQ3: %d+, ') and shown:find('\nBreak: %d+, '),
    'stats list every tier')
-- chain synths
do
    local recipedb, chain = require('lib.recipedb'), require('lib.chain')
    local list = function (t) local i = 0 return function () i = i + 1 return t[i] end end
    local function line(id, level, crystal, items, out, n)
        return ('%d;1;0;0,0,0,0,0,0,0,%d;%d,%d;%s;%d,%d,%d,%d;%d,%d,%d,%d'):format(id, level, crystal, crystal + 142,
            items, out, out, out, out, n, n, n, n)
    end
    -- beans (100) -> roasted (101) -> powder (102), two at a time -> coffee (103), with water (104)
    local db = recipedb.build(list({ line(1, 5, 4096, '100', 101, 1), line(2, 6, 4099, '101', 102, 2),
        line(3, 7, 4101, '102,104', 103, 1), line(4, 9, 4101, '105', 104, 1) }))
    local bag = { [100] = 10, [104] = 10, [4096] = 9, [4099] = 9, [4101] = 9 }
    local ctx = { count_of = function (i) return bag[i] or 0 end, skill_of = function () return 100 end,
        has_keyitem = function () return true end }
    local function steps(plan)
        local out = {}
        for i, s in ipairs(plan.steps) do out[i] = s.recipe.id .. 'x' .. s.times end
        return table.concat(out, ' ')
    end
    local plan = chain.plan(db, db.by_id[3], 4, ctx, {}, false)
    check(steps(plan) == '1x2 2x2 3x4' and next(plan.missing) == nil, 'chain order and counts: ' .. steps(plan))
    bag[102] = 3
    plan = chain.plan(db, db.by_id[3], 4, ctx, {}, false)
    check(steps(plan) == '1x1 2x1 3x4', 'carried parts are used first')
    bag[102], bag[104] = nil, 1
    plan = chain.plan(db, db.by_id[3], 2, ctx, {}, false)
    check(plan.missing[105] == 1 and plan.parts[1] ~= nil, 'a part of a part')
    local buy = {}
    for _, e in ipairs(chain.shopping(plan, ctx.count_of, false)) do buy[#buy + 1] = e end
    local function row(id)
        for _, e in ipairs(buy) do
            if e.id == id then return ('%d/%d/%d'):format(e.need, e.have, e.missing) end
        end
    end
    check(row(100) == '1/10/0' and row(105) == '1/0/1' and row(4101) == '3/9/0' and buy[1].id == 105
        and not row(103) and not row(101), 'shopping list: raw materials, carried and short')
    plan = chain.plan(db, db.by_id[3], 2, ctx, { [104] = false }, false)
    check(plan.missing[104] == 1 and plan.missing[105] == nil, 'told not to craft it')
    check(chain.feasible(db, db.by_id[3], 5, ctx, { [104] = false }, false) == 1, 'as many as the materials allow')
    local function tree(of, items, times)
        local out = {}
        for i, n in ipairs(chain.tree(of, items, times, ctx, {})) do
            out[i] = ('%d:%d:%d%s'):format(n.depth, n.id, n.need, n.why and '!' or '')
        end
        return table.concat(out, ' ')
    end
    bag[103], bag[102] = 50, 50
    check(tree(db, db.by_id[3], 4) == '0:103:4 1:102:4 2:101:2 3:100:2 1:104:4 2:105:4',
        'whole chain, whatever you carry: ' .. tree(db, db.by_id[3], 4))
    bag[103], bag[102] = nil, nil
    ctx.skill_of = function () return 0 end
    bag[104] = 0
    local hard = recipedb.build(list({ line(1, 50, 4096, '100', 101, 1), line(2, 50, 4099, '101', 102, 1),
        line(3, 7, 4101, '102', 103, 1) }))
    check(tree(hard, hard.by_id[3], 1) == '0:103:1 1:102:1! 2:101:1! 3:100:1', 'whole chain past what you can make')
    local low = recipedb.build(list({ line(1, 50, 4096, '100', 101, 1), line(3, 7, 4101, '101', 103, 1) }))
    plan = chain.plan(low, low.by_id[3], 1, ctx, {}, false)
    check(plan.missing[101] == 1 and plan.reasons[101] == 'your skill is too low' and #plan.steps == 1, 'too hard a part')
end

-- the recipe list shows every result tier and marks the one searched for
do
    H.tab, H.click, H.press, H.drawn, H.hover, H.coloured = 'Recipes', false, nil, {}, true, 0
    frame()
    local shown = table.concat(H.drawn, '\n')
    check(shown:find('item123', 1, true) and shown:find('HQ3: ', 1, true), 'results and tooltip in the list')
    H.hover = false
end

-- odds: the server's rolls
do
    local odds = require('lib.odds')
    local function near(a, b) return math.abs(a - b) < 0.001 end
    local r = recipedb.parse_line('9;1;0;50,0,0,0,0,0,0,0;4096,4238;10;20,21,22,23;1,1,1,1')
    local x = odds.chances(r, { skill = { 55 } })
    check(x.ok and near(x.success, 95) and near(x.breaks, 5), 'odds: 5 over, success 95')
    check(near(x.hq, 0.95 * 1.5) and near(x.nq + x.hq, 95), 'odds: tier 1 HQ 1.5%')
    check(near(x.hq1, x.hq * 0.75) and near(x.hq2, x.hq * 3 / 16) and near(x.hq3, x.hq / 16), 'odds: HQ split')
    x = odds.chances(r, { skill = { 45 } })
    check(near(x.success, 45) and x.hq == 0, 'odds: 5 under, 45% and no HQ')
    check(not odds.chances(r, { skill = { 34 }, bonus = { 10 } }).ok, 'odds: 16 under is refused even with gear')
    check(near(odds.chances(r, { skill = { 45 }, bonus = { 5 } }).success, 95), 'odds: gear counts')
    -- a fire crystal on Watersday: one level harder, HQ a third better; full moon eases and lowers HQ
    x = odds.chances(r, { skill = { 100 }, day = 2 })
    check(near(x.hq, 0.95 * 40), 'odds: weak day raises HQ')
    x = odds.chances(r, { skill = { 99 }, moon = 100 })
    check(near(x.hq, 0.95 * 30 * (1 - 50 / 150)), 'odds: full moon lowers HQ')
    check(near(odds.chances(r, { skill = { 50 }, day = 2 }).success, 85), 'odds: weak day makes it harder')
    check(near(odds.chances(r, { skill = { 50 }, facing = 'NW' }).crafts[1].diff, -0.5), 'odds: facing the element')
    x = odds.chances(r, { skill = { 100 }, rings = { true } })
    check(x.hq == 0 and near(x.success, 96), 'odds: ring stops HQ, adds 1%')
    -- the sub craft is checked after the main one here, so it does not take HQ away
    local two_crafts = recipedb.parse_line('10;1;0;50,20,0,0,0,0,0,0;4096,4238;10;20,21,22,23;1,1,1,1')
    x = odds.chances(two_crafts, { skill = { 100, 15 } })
    check(x.hq > 0 and near(x.success, 95 * 0.45), 'odds: later sub craft keeps HQ, both must succeed')
    local vana = require('lib.vana')
    local now = vana.at(0, 1700000000)
    local name, moon = vana.now(1700000000)
    check(vana.DAYS[now.day + 1] == name and now.moon == moon and now.start <= 1700000000
        and vana.at(1, 1700000000).start - now.start == 3456, 'calendar days match the clock')
end

-- the Odds and Calendar tabs draw
do
    local function drawn(part)
        for _, s in ipairs(H.drawn) do if s:find(part, 1, true) then return true end end
        return false
    end
    H.tab, H.click, H.press = 'Recipes', true, nil
    frame()
    H.click = false
    H.tab, H.drawn = 'Odds', {}
    frame()
    check(drawn('Every day at this moon') and drawn('Success '), 'odds tab draws')
    H.tab, H.drawn = 'Calendar', {}
    frame()
    check(drawn('now##day1') and drawn('Chances for'), 'calendar tab draws')
    H.tab = nil
end

-- overrides replace, add and delete
local lines = function (list) local i = 0 return function () i = i + 1 return list[i] end end
local base = { '1;1;0;5,0,0,0,0,0,0,0;4096,4238;10;20,20,20,20;1,1,1,1', '2;1;0;5,0,0,0,0,0,0,0;4097,4239;11;21,21,21,21;1,1,1,1' }
local db = recipedb.build(lines(base), lines({ '-2', '1;1;0;9,0,0,0,0,0,0,0;4096,4238;10;20,20,20,20;1,1,1,1', 'junk' }))
check(#db.list == 1 and db.by_id[1].skills[1] == 9 and db.by_id[2] == nil and #db.bad == 1, 'overrides')
-- favorites and desynths
local ctx = { name_of = function (i) return 'n' .. i end, count_of = function () return 0 end, skill_of = function () return 100 end }
local two = recipedb.build(lines({ '1;1;0;5,0,0,0,0,0,0,0;4096,4238;10;20,20,20,20;1,1,1,1',
    '2;1;0;9,0,0,0,0,0,0,0;4097,4239;11;21,21,21,21;1,1,1,1', '3;0;0;1,0,0,0,0,0,0,0;4100,4242;20;10,10,10,10;1,1,1,1' }))
local rows = recipedb.search(two, { hide_desynth = true, favorites = { [2] = true } }, ctx)
check(#rows == 2 and rows[1].recipe.id == 2 and rows[2].recipe.id == 1, 'favorites first, desynth hidden')
rows = recipedb.search(two, { only_favorites = true, favorites = { [3] = true } }, ctx)
check(#rows == 1 and rows[1].recipe.id == 3, 'favorites only')

-- the favorite button saves
H.tab, H.click, H.press = 'Recipes', true, 'Add favorite'
frame()
for label, part in pairs({ ['BG Wiki'] = 'bg-wiki.com', FFXIclopedia = 'fandom.com',
    ['Valhalla DB'] = 'synth_display.php?id=' }) do
    H.opened, H.press = nil, label
    frame()
    check(H.opened and H.opened:find(part, 1, true), label .. ' opens its page')
end
H.press = nil
local favorites = store.load(scratch .. '/config\\addons\\valsynth\\Tester_4242\\favorites.lua')
check(favorites and next(favorites) ~= nil, 'favorite saved')
-- days
local vana = require('lib.vana')
local fire, light, dark = { crystal = 4096 }, { crystal = 4102 }, { crystal = 4103 }
local function days(r, effect)
    local out = {}
    for d = 0, 7 do if recipedb.day_effect(r, d) == effect then out[#out + 1] = d end end
    return table.concat(out, ',')
end
check(days(fire, 'hq') == '2,7' and days(fire, 'safe') == '0,4,6', 'fire crystal days')
check(days(light, 'hq') == '7' and days(light, 'safe') == '6', 'light crystal days')
check(days({ crystal = 4098 }, 'hq') == '4,7', 'wind crystal: Iceday and Darksday')
check(days(dark, 'hq') == '6' and days(dark, 'safe') == '7', 'dark crystal days')

-- skill-up planner
local skillup = require('lib.skillup')
check(skillup.gain(0, 50, 1) == 0 and skillup.gain(16, 50, 1) == 0, 'no skill outside 1-15 levels')
check(math.abs(skillup.amount(1) - 1.2) < 1e-9, 'smallest skill-up averages 1.2 tenths')
check(skillup.gain(8, 50, 0.5) < skillup.gain(8, 50, 1), 'breaks cost skill')
check(skillup.gain(5, 50, 0.5) > skillup.gain(5, 50, 0.5, 0) - 1e-9 and skillup.gain(3, 50, 1, 5) > skillup.gain(3, 50, 1),
    'food adds skill-up')
local recipedb = require('lib.recipedb')
local small = recipedb.build((('1;1;0;65,0,0,0,0,0,0,0;4096,4238;651;10,10,10,10;1,1,1,1\n' ..
    '2;1;0;70,0,0,0,0,0,0,0;4096,4238;662;11,11,11,11;1,1,1,1\n' ..
    '3;1;0;40,0,0,0,0,0,0,0;4096,4238;708;12,12,12,12;1,1,1,1\n')):gmatch('[^\n]+'))
local rows = skillup.plan(small, 1, { skill_of = function () return 60 end, has_keyitem = function () return true end,
    gear = function () return {} end, count_of = function (id) return id == 662 and 0 or 5 end })
check(#rows == 2 and rows[1].gain >= rows[2].gain, 'only recipes above your level, fastest first')
rows = skillup.plan(small, 1, { skill_of = function () return 60 end, has_keyitem = function () return true end,
    gear = function () return {} end, materials_only = true,
    count_of = function (id) return id == 662 and 0 or 5 end })
check(#rows == 1 and rows[1].recipe.id == 1, 'materials filter')
check(skillup.gain(10, 50, 0) > 0, 'a break teaches at any level on Valhalla')
check(math.abs(skillup.gain(1, 0, 1) - 0.242 * 3 / 10) < 1e-3, 'skill-ups are 2.5 times as large')
check(skillup.exp(0.1) == 100, '100 EXP for each 0.1')
check(skillup.next_cap(0) == 10 and skillup.next_cap(10) == 10 and skillup.next_cap(11) == 20
    and skillup.next_cap(10, 1) == 20 and skillup.next_cap(100, 10) == nil, 'next rank test')
local guide = require('lib.guide')
local made = skillup.index(recipedb.build(io.lines(root .. '/addons/valsynth/data/recipes.txt'),
    io.lines(root .. '/addons/valsynth/data/valhalla.txt')))
for craft = 1, 8 do
    local info = guide[craft]
    check(#info.items == 10 and #info.path > 5, 'guide for craft ' .. craft)
    for _, item in ipairs(info.items) do check(made[item[2]], 'a recipe makes the rank test ' .. item[1]) end
end

-- other bags and Bellhop
local chain_lib = require('lib.chain')
local taken = chain_lib.from_stock(chain_lib.plan(small, small.by_id[1], 3,
    { count_of = function () return 0 end, skill_of = function () return 60 end,
      has_keyitem = function () return true end }, {}))
check(taken[651] == 3 and taken[4096] == 3, 'what a plan takes from stock')

-- web links
local links = require('lib.links')
check(links.title('Imperial Coffee +1', 'cup of Imperial coffee') == 'Imperial Coffee', 'HQ uses the plain page')
check(links.title('Dst. Water', 'flask of distilled water') == 'distilled water', 'abbreviated names use the log name')
check(links.title('Cloth of Gold', 'x') == 'Cloth of Gold', 'full names are kept')
check(links.bgwiki("Smith's Ring") == 'https://www.bg-wiki.com/ffxi/Smith%27s_Ring', 'encoded')
check(links.bgwiki('distilled water') == 'https://www.bg-wiki.com/ffxi/Distilled_Water', 'log names are capitalised')
check(links.bgwiki('Cloth of Gold') == 'https://www.bg-wiki.com/ffxi/Cloth_of_Gold', 'joining words stay lower case')
check(links.synth(1687) == 'https://db.valhalla.group/synth_display.php?id=1687', 'Valhalla synth page')

-- food, support and ingredient loss
local odds = require('lib.odds')
local boosts = require('lib.boosts')
local over = { crystal = 4096, skills = { 50, 0, 0, 0, 0, 0, 0, 0 } }
local plain = odds.chances(over, { skill = { 65 } })
local rusk = odds.chances(over, { skill = { 65 }, hq_food = 3, loss_cut = { 6 } })
check(math.abs(rusk.hq - plain.hq * 1.03) < 1e-9 and rusk.success == plain.success, 'rusk multiplies HQ only')
check(math.abs(plain.loss - 15) < 1e-9 and math.abs(rusk.loss - 14.1) < 1e-9, 'rusk cuts ingredient loss')
local hard = odds.chances(over, { skill = { 48 }, aura = 7.5, loss_cut = { 20 } })
check(math.abs(hard.loss - (15 - 7.5 + 10) * 0.8) < 1e-9, 'loss with levels short, aura and artisan')
check(odds.chances(over, { skill = { 48 }, success = 7 }).breaks < odds.chances(over, { skill = { 48 } }).breaks,
    'macaron success')
check(boosts.food(5784).name == 'Coconut Rusk' and boosts.food(0) == nil, 'food lookup')

-- eating, with the Kupo Masque
local Food = require('lib.food')
local w = { time = 0, buff = false, timer = 1000, head = 13945, sent = {}, have = 2 }
local eater = Food.new({
    now = function () return w.time end, idle = function () return true end,
    has_buff = function () return w.buff end, buff_timer = function () return w.timer end,
    count = function () return w.have end, name_of = function (id) return id == 25645 and 'Kupo Masque' or 'Coconut Rusk' end,
    has_masque = function () return true end, head = function () return w.head end,
    wear_masque = function () w.head = 25645 end, head_back = function () w.head = 13945 end,
    say = function () end,
    command = function (c)
        w.sent[#w.sent + 1] = c
        if c:find('Rusk') then w.buff, w.have = true, w.have - 1 else w.timer = w.timer + 500 end
    end,
}, { food = 5784, use_masque = true })
local function run(seconds)
    local last, fatal
    for _ = 1, seconds do
        w.time = w.time + 1
        last, fatal = eater:tick()
        if not last or fatal then break end
    end
    return last, fatal
end
check(eater:tick() and w.head == 25645 and #w.sent == 0, 'masque goes on first')
for _ = 1, 8 do w.time = w.time + 1; eater:tick() end
check(#w.sent == 0, 'waits out the use delay')
check(run(60) == nil, 'eating finishes')
check(w.sent[1] == '/item "Coconut Rusk" <me>' and w.sent[2] == '/item "Kupo Masque" <me>' and #w.sent == 2,
    'eats, then uses the masque')
check(w.head == 13945 and w.timer == 1500, 'head gear back')
check(eater:tick() == nil and #w.sent == 2, 'food still up: nothing to do')
w.buff = false
check(run(60) == nil and #w.sent == 3 and w.head == 13945, 'masque not used again within its recast')
w.buff, w.have = false, 0
local why, fatal = eater:tick()
check(fatal and why:find('no Coconut Rusk'), 'stops without food')

-- the odds and options tabs show the food
for _, tab in ipairs({ 'Odds', 'Options' }) do
    H.tab, H.drawn = tab, {}
    frame()
    check(#H.drawn > 0, tab .. ' draws with food chosen')
end
-- fetch from other bags, then sessions and deleting
H.tab, H.click, H.press = 'Recipes', nil, nil
command('/vs stop')
package.loaded['lib.ui'].open[1] = true
H.bag = { { 4096, 1 } }
H.bags = { [5] = { { 651, 4 } }, [1] = { { 662, 2 } } }
H.names[4096] = 'fire crystal'
H.clock = H.clock + 60
H.tab, H.commands, H.printed, H.press = 'Recipes', {}, {}, 'Fetch materials for 1 with Bellhop'
package.loaded['lib.ui'].select(recipedb.build(io.lines(root .. '/addons/valsynth/data/recipes.txt')).by_id[37])
frame()
H.press, H.click = nil, nil
for _ = 1, 12 do H.clock = H.clock + 2; frame() end
local asked = table.concat(H.commands, ';')
check(asked:find('/bh get 651 1', 1, true) and asked:find('/bh get 662 1', 1, true), 'asks Bellhop for what is stored')
check(not asked:find('/bh get 4096', 1, true), 'not for what you hold')
check(said('Did not arrive'), 'says when nothing came')
H.tab, H.click, H.drawn = 'Skill-up', nil, {}
frame()
local page = table.concat(H.drawn, '\n')
check(page:find('Next rank test (lifts the cap of 60)', 1, true), 'skill-up tab names the next rank test')
check(page:find('Guide, you are here:', 1, true), 'and the guide path for your level')
for _, choice in ipairs({ 'This session', 'All time', 'Past sessions' }) do
    H.tab, H.drawn = 'Stats', {}
    local radio = package.loaded.imgui.RadioButton
    package.loaded.imgui.RadioButton = function (label) return label == choice end
    frame(); frame()
    package.loaded.imgui.RadioButton = radio
    check(#H.drawn > 0, choice .. ' draws')
end
local shown
local function stats_frame(view, press)
    local radio = package.loaded.imgui.RadioButton
    if view ~= shown then
        shown = view
        package.loaded.imgui.RadioButton = function (label) return label == view end
        H.tab, H.press = 'Stats', nil
        frame()
        package.loaded.imgui.RadioButton = radio
    end
    H.tab, H.press, H.drawn = 'Stats', press, {}
    frame()
    H.press = nil
end
local session_file = scratch .. '/config\\addons\\valsynth\\Tester_4242\\sessions.lua'
local stats_file = scratch .. '/config\\addons\\valsynth\\Tester_4242\\stats.lua'
local sessions = store.load(session_file)
check(sessions and #sessions >= 1 and next(sessions[#sessions].entries), 'sessions saved')
stats_frame('All time', 'Reset all')
check(next(store.load(stats_file)), 'reset asks first')
stats_frame('All time', 'Yes##Reset all')
check(next(store.load(stats_file)) == nil, 'all time reset')
check(#store.load(session_file) == #sessions, 'sessions kept')
stats_frame('Past sessions', 'Delete##session' .. #sessions)
stats_frame('Past sessions', 'Yes##Delete##session' .. #sessions)
check(#store.load(session_file) == #sessions - 1, 'a session can be deleted')

-- profit: DSP prices, your own over them, and what a synth earns
local profit = require('lib.profit')
local function near(a, b) return math.abs(a - b) < 1e-6 end
local lines = { '# header', '10;12;3;0;;;0', '11;12;5;20;f;Someone, Somewhere;30', '12;12;0;50;s;A, B;40',
    '20;12;100;0;;;0', '21;1;500;0;;;0' }
local at = 0
local data = profit.load(function () at = at + 1 return lines[at] end)
check(data[11].shop == 20 and data[11].fame and data[11].guild == 30, 'price line read')
check(profit.buy(data, {}, 11) == 20 and select(2, profit.buy(data, {}, 12)) == 'guild', 'cheapest seller')
check(profit.buy(data, { [11] = 99 }, 11) == 99, 'your price goes over the NPC one')
check(profit.buy(data, {}, 10) == nil, 'nobody sells it')
check(profit.buy(data, { [4104] = 1200 }, 4096) == 100, 'a crystal from a priced cluster')
check(profit.sell(data, {}, 12) == nil and profit.sell(data, {}, 20) == 100, 'sale value')
local recipe = { crystal = 10, ingredients = { 11, 11 }, results = { 20, 21, 21, 21 }, qty = { 2, 1, 2, 3 } }
local chances = { success = 80, breaks = 20, loss = 50, nq = 70, hq1 = 6, hq2 = 3, hq3 = 1 }
local money = profit.synth(data, {}, recipe, chances)
check(near(money.cost, 3 + 2 * 20 * 0.9), 'cost counts the ingredients that survive a break')
check(near(money.revenue, 0.7 * 200 + 0.06 * 500 + 0.03 * 1000 + 0.01 * 1500), 'revenue over every tier')
check(near(money.profit, money.revenue - money.cost) and money.stack_synths == 6
    and near(money.stack_profit, money.profit * 6), 'per stack')
check(#money.estimated == 1 and money.estimated[1] == 10 and #money.unknown == 0, 'unsold crystal is an estimate')
check(profit.per_level(-30, 0.5) == 60 and profit.per_level(30, 0) == nil, 'cost per level')

-- the tab, in the addon
local imgui = package.loaded.imgui
local prices_file = scratch .. '/config\\addons\\valsynth\\Tester_4242\\prices.lua'
local input = imgui.InputInt
imgui.InputInt = function (label, v)
    if label == 'my price##p4096' then v[1] = 250 return true end
    return false
end
local function profit_frame(pick)
    local box, combo, click = imgui.Checkbox, imgui.Combo, H.click
    imgui.Checkbox = function (label, v)
        if label == 'Only recipes with every ingredient priced (crystals aside)' then v[1] = false end
        return false
    end
    imgui.Combo = function (label, v)
        if label == 'Show##profit' and pick then v[1] = pick[1] end
        if label == 'Craft##profit' and pick then v[1] = pick[2] end
        return false
    end
    H.tab, H.drawn, H.click = 'Profit', {}, true
    frame()
    imgui.Checkbox, imgui.Combo, H.click = box, combo, click
    return table.concat(H.drawn, '\n')
end
local shown_text = profit_frame({ 0, 0 })
check(shown_text:find('recipe(s), best first', 1, true) and shown_text:find('per stack', 1, true), 'profit list')
check(shown_text:find('Per synth: costs', 1, true), 'price breakdown of the picked recipe')
require('lib.ui').select({ id = 999999, crystal = 4096, hqcrystal = 0, ingredients = { 651 }, results = { 123, 123, 123, 123 },
    qty = { 1, 1, 1, 1 }, skills = { 0, 1, 0, 0, 0, 0, 0, 0 }, keyitem = 0 })
H.tab, H.drawn = 'Profit', {}
frame()
check(store.load(prices_file)[4096] == 250, 'a price typed in the tab is saved')
H.skill = 5
shown_text = profit_frame({ 1, 1 })
check(shown_text:find('gil per level', 1, true), 'skill-up costs')
check(profit_frame({ 1, 0 }):find('Pick a craft', 1, true), 'skill-up needs a craft')
H.skill = 60
command('/vs price fire crystal 75')
check(store.load(prices_file)[4096] == 75, 'price command saved')
command('/vs price fire crystal 0')
check(store.load(prices_file)[4096] == nil, 'zero removes a price')
imgui.InputInt = input

-- AH history through the bridge plugin: asking, reading the answer, and pricing from it
local ah = require('lib.ah')
local function u32(v) return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256,
    math.floor(v / 16777216) % 256) end
local function answer(request, item, stack, status, sales)
    local s = u32(1) .. u32(request) .. u32(item) .. u32(stack and 1 or 0) .. u32(status) .. u32(#sales)
    for _, sale in ipairs(sales) do s = s .. u32(sale[1]) .. u32(1) .. u32(sale[2]) .. string.rep('x', 32) end
    return s
end
local packed = ah.pack(0x56530001, 4096, true)
check(#packed == 20 and packed[1] == 1 and packed[5] == 1 and packed[8] == 0x56 and packed[10] == 16
    and packed[13] == 1, 'history request bytes')
local got = ah.parse(answer(7, 4096, false, 1, { { 1000, 250 } }))
check(got.request == 7 and got.item == 4096 and got.sales[1].p == 250 and got.sales[1].t == 1000, 'answer read')
check(ah.parse('short') == nil, 'short answer ignored')
local now = 100 * 86400
local history = { [5] = { one = { sales = { { t = now, p = 100 }, { t = now, p = 300 }, { t = now, p = 200 },
    { t = 1, p = 9999 } } }, stack = { sales = { { t = now, p = 1200 } } } } }
check(ah.buy(history, 5, 12, now) == 100, 'cheapest per item to buy, old sales ignored')
check(ah.sell(history, 5, 12, now) == 200 - 3, 'sale value after the fee; one stack sale is not enough')
check(ah.buy(history, 6, 12, now) == nil, 'no history, no price')
local market = { buy = function (id) if id == 11 or id == 10 then return 15, { n = 1 } end end,
    sell = function (id) if id == 12 or id == 20 then return 50, { n = 3 } end end }
check(profit.buy(data, {}, 11, market) == 15 and profit.buy(data, {}, 10, market) == 15, 'AH cheaper or only seller')
check(profit.sell(data, {}, 12, market) == 50 and profit.sell(data, {}, 20, market) == 100, 'NPC kept when better')
check(profit.buy(data, { [11] = 99 }, 11, market) == 99, 'your price goes over the AH')

H.raised, H.commands, H.plugins = {}, {}, {}
H.tab, H.drawn, H.press = 'Profit', {}, 'Get AH history: this recipe'
frame()
check(#H.raised == 0 and H.commands[#H.commands] == '/load AuctionHistoryBridge', 'loads the plugin first')
H.plugins.AuctionHistoryBridge = true
frame()
H.press = nil
frame()
check(#H.raised == 1 and H.raised[1].name == 'auction_history_request', 'one request at a time')
local function request_of(r) local b = r.bytes return b[5] + b[6] * 256 + b[7] * 65536 + b[8] * 16777216,
    b[9] + b[10] * 256, b[13] == 1 end
local function reply(status, sales)
    local request, item, stack = request_of(H.raised[#H.raised])
    H.events.plugin_event({ name = 'auction_history_response', data = answer(request, item, stack, status, sales) })
    return item, stack
end
H.events.plugin_event({ name = 'auction_history_response', data = answer(1, 4096, false, 1, {}) })
frame()
check(#H.raised == 1, 'another addon\'s answer is ignored and requests are spaced')
local first = reply(1, { { os.time(), 250 } })
for _ = 1, 40 do
    H.clock = H.clock + 3
    local n = #H.raised
    frame()
    if #H.raised == n then break end
    reply(3, {})
end
local history_file = scratch .. '/config\\addons\\valsynth\\ah.lua'
check(store.load(history_file)[first].one.sales[1].p == 250, 'history saved')
check(H.printed[#H.printed]:find('AH history:', 1, true), 'says when done')
H.press = 'Get AH history: this recipe'
frame()
H.press = nil
local before = #H.raised
for _ = 1, 3 do
    H.clock = H.clock + 3
    frame()
    reply(4, {})
end
check(H.printed[#H.printed]:find('use /sea once', 1, true), 'stops when the search server cannot be reached')
H.clock = H.clock + 3
frame()
check(#H.raised == before + 3, 'nothing more is asked after stopping')

-- Buying and selling on the auction house: nothing goes out without Confirm, limits hold.
local trade = require('lib.trade')
local function u32(b, off) return b[off + 1] + b[off + 2] * 256 + b[off + 3] * 65536 + b[off + 4] * 16777216 end
local function ah_reply(f)
    local fields = {}
    for off, v in pairs(f) do fields[off] = v end
    incoming(0x04C, pkt(0x3C, fields))
end
local function word(v) return { v % 256, math.floor(v / 256) % 256 } end
local sent0, wait
local function outs() return #H.sent - sent0 end
local function last_out() return H.sent[#H.sent].bytes end
local function tick_on(seconds) H.clock = H.clock + (seconds or 3); frame() end

check(trade.plan_buy(1, 'x', false, 100, 1, 1) == nil, 'batch size is capped')
check(trade.plan_buy(1, 'x', false, 1, 200, 100) == nil, 'first bid may not pass the limit')
check(trade.plan_buy(1, 'x', false, 3, 0, 100).total == 300, 'the total is count times the limit')
check(trade.plan_sell(1, 'x', false, 8, 100, 1) == nil, 'seven listings at most')
check(trade.plan_sell(1, 'x', true, 1, 100, 1) == nil, 'no stacks of what does not stack')

H.status, H.pos, H.gil, H.bag, H.tab = 0, { 0, 0 }, 10000, {}, 'Profit'
local app_table
do
    local vs_ui = require('lib.ui')
    local draw = vs_ui.draw
    vs_ui.draw = function (a) app_table = a; return draw(a) end
    frame()
    vs_ui.draw = draw
end

-- the player's own files in config
local config = scratch .. '/config\\addons\\valsynth\\'
local function slurp(path) local f = io.open(path, 'r') if not f then return nil end local t = f:read('*a') f:close() return t end
local function spit(path, text) local f = assert(io.open(path, 'w')) f:write(text) f:close() end
local function feed(list) local i = 0 return function () i = i + 1 return list[i] end end
check(slurp(config .. 'overrides.txt'):match('^# Your recipe') and slurp(config .. 'prices.txt'):match('^# Your item'),
    'player files are written on first load')
do
    local P = require('lib.profit')
    local items = P.load(feed({ '4096;12;3;0;;;0;35' }))
    local bad = P.override(items, feed({ '# note', '', '4096;;;95;s;My shop', '9999;;7', 'junk', '4096;x' }))
    check(items[4096].shop == 95 and items[4096].where == 'My shop' and items[4096].sell == 3
        and items[4096].stack == 12, 'a price override keeps the columns left empty')
    check(items[9999].sell == 7 and items[9999].stack == 1 and #bad == 2, 'a new item, and bad lines reported')
    spit(config .. 'prices.txt', '4096;;;95;s;My shop\n')
    spit(config .. 'overrides.txt', '999001;1;0;5,0,0,0,0,0,0,0;4096,4238;10;20,20,20,20;1,1,1,1\n')
    H.events.command({ command = '/vs reload' })
    check(app_table.db.by_id[999001] and app_table.item_info[4096].shop == 95, 'reload reads the player files')
    check(slurp(config .. 'prices.txt') == '4096;;;95;s;My shop\n', 'and leaves them as written')
    os.remove(config .. 'prices.txt') os.remove(config .. 'overrides.txt')
    H.events.command({ command = '/vs reload' })
end

local t = app_table.trader
sent0 = #H.sent
local plan = trade.plan_buy(640, 'ore', false, 2, 100, 180)
local ok, why = t:start(plan)
check(not ok and why:find('auction house menu', 1, true), 'needs the auction house menu')
ah_reply({ [4] = { 2 }, [6] = { 1 } })
H.pos = { 20, 0 }
check(not t:start(plan), 'and to be near it')
H.pos = { 0, 0 }
frame()
check(outs() == 0, 'nothing is sent before a start')
check(t:start(plan), 'starts at the auction house')
tick_on()
check(outs() == 1, 'one bid')
local b = last_out()
check(#b == 60 and b[1] == 0x4E and b[5] == 0x0E and b[6] == 7 and u32(b, 8) == 100 and b[13] == 640 % 256
    and b[14] == 2 and b[17] == 1, 'buy packet layout')
tick_on()
check(outs() == 1, 'waits for the reply')
local function bid_reply(result, price, item)
    ah_reply({ [4] = { 0x0E }, [6] = { result }, [8] = { le32(price) }, [0x0C] = word(item or 640) })
end
bid_reply(1, 999)
bid_reply(1, 100, 641)
check(t.done == 0, 'a reply for something else is ignored')
bid_reply(0xC5, 100)
tick_on()
check(outs() == 2 and u32(last_out(), 8) == 120, 'raises the bid after no sale')
bid_reply(1, 120)
check(t.done == 1 and t.spent == 120, 'counted')
tick_on()
check(u32(last_out(), 8) == 120, 'keeps the price that worked')
for _, price in ipairs({ 120, 140, 160 }) do bid_reply(0xC5, price); tick_on() end
check(u32(last_out(), 8) == 180, 'reaches the limit')
local n = outs()
bid_reply(0xC5, 180)
check(not t.active and t.status:find('180 gil or less', 1, true), 'stops at the limit')
tick_on()
check(outs() == n, 'and sends nothing more')

t:start(plan)
tick_on()
n = outs()
tick_on(16)
check(not t.active and t.status:find('no reply', 1, true) and outs() == n, 'no reply stops it, without resending')
check(t.status:find('may still go through', 1, true) and not t:start(plan), 'no new batch while an answer is owed')
bid_reply(1, 999)
check(t.done == 0, 'a late reply for something else is ignored')
bid_reply(1, 100)
check(t.done == 1 and t.spent == 100 and t.status:find('did go through', 1, true), 'a late success is counted')
tick_on()
check(outs() == n, 'and nothing more is sent')
t:start(plan)
tick_on()
tick_on(16)
bid_reply(0xC5, 100)
check(t.done == 0 and t.status:find('did not go through', 1, true), 'a late failure is reported')

t:start(plan)
tick_on()
H.pos = { 3, 0 }
tick_on()
check(not t.active and t.status:find('you moved', 1, true), 'moving stops it')
H.pos = { 0, 0 }
t:clear()
t:start(plan)
tick_on()
incoming(0x017, pkt(0x40, { [4] = { 1 }, [5] = { 1 } }))
check(not t.active and t.status:find('GM', 1, true), 'a GM message stops it')
t:clear()
t:start(plan)
command('/vs stop')
check(not t.active, '/vs stop stops it')

t:clear()
-- Selling: the listings are read first, then ask, check the fee, list.
H.bag = { { 650, 2 } }
local sale = trade.plan_sell(650, 'bar', false, 3, 1000, 12)
check(sale.fee == 11 and sale.total == 33, 'fee for a single')
check(t:start(sale), 'selling starts')
n = outs()
tick_on()
check(outs() == n + 1 and last_out()[5] == 0x05, 'reads your listings first')
ah_reply({ [4] = { 5 }, [6] = { 1 } })
for slot = 0, 4 do ah_reply({ [4] = { 0x0C }, [5] = { slot }, [6] = { 1 }, [0x14] = { 3 } }) end
tick_on()
frame()
check(outs() == n + 2 and last_out()[5] == 0x04 and last_out()[13] == 1 and u32(last_out(), 8) == 1000,
    'asks to sell from the right slot')
local function ask_reply(fee)
    ah_reply({ [4] = { 4 }, [6] = { 1 }, [7] = { 2 }, [8] = { le32(fee) }, [0x0C] = { 1 }, [0x0E] = word(650),
        [0x10] = { 1 } })
end
ask_reply(11)
b = last_out()
check(outs() == n + 3 and b[5] == 0x0B and b[6] == 5 and b[13] == 1 and b[17] == 1 and u32(b, 8) == 1000,
    'lists it at the price shown')
ah_reply({ [4] = { 0x0B }, [6] = { 1 } })
check(t.done == 1 and t.spent == 11, 'listed')
tick_on()
ask_reply(12)
check(not t.active and t.status:find('more than the 11 shown', 1, true) and outs() == n + 4,
    'a higher fee than shown is not paid')

t:start(sale)
tick_on()
ah_reply({ [4] = { 5 }, [6] = { 1 } })
for slot = 0, 6 do ah_reply({ [4] = { 0x0C }, [5] = { slot }, [6] = { 1 }, [0x14] = { 3 } }) end
n = outs()
tick_on()
check(not t.active and t.status:find('listing slots', 1, true) and outs() == n, 'seven listings is the limit')

t:start(sale)
tick_on()
ah_reply({ [4] = { 5 }, [6] = { 1 } })
tick_on()
frame()
H.bag = {}
n = outs()
ask_reply(11)
check(not t.active and outs() == n, 'does not list a slot that changed')

-- From the window: Review and Confirm are both needed.
H.bag, H.click, H.drawn = {}, false, {}
local trade_ui = require('lib.ui_trade')
require('lib.ui').open[1] = true
app_table.ah_history = { [640] = { one = { at = os.time(), sales = { { t = os.time(), p = 150 } } } } }
ah_reply({ [4] = { 2 }, [6] = { 1 } })
trade_ui.open(app_table, 'buy', 640)
n = outs()
frame()
check(outs() == n and not t.active, 'opening the panel sends nothing')
H.press = 'Review##trade'
frame()
H.press = nil
H.drawn = {}
tick_on()
check(outs() == n and not t.active, 'reviewing sends nothing')
check(table.concat(H.drawn, '\n'):find('never more than 150 each', 1, true), 'shows the limit before spending')
H.press = 'Confirm: spend up to 150 gil##trade'
frame()
H.press = nil
tick_on()
check(t.active and outs() == n + 1 and u32(last_out(), 8) == 150, 'Confirm starts the batch')
command('/vs craft whatever')
H.press = 'Stop##trade'
frame()
H.press = nil
check(not t.active, 'the Stop button works')
H.press = 'Clear##trade'
frame()
H.press = nil
check(t.status == nil, 'and the result can be cleared')

-- the search server: reading a category, and the Profit tab built on it
local search = require('lib.search')
local function hex(s) return (s:gsub('.', function (c) return ('%02x'):format(c:byte()) end)) end
check(hex(search.md5('')) == 'd41d8cd98f00b204e9800998ecf8427e'
    and hex(search.md5('abc')) == '900150983cd24fb0d6963f7d28e17f72', 'md5')
check(#search.request(38) == 52 and search.request(38) ~= search.request(39), 'category request')
local function reply_packet(items, last, total)
    local size = 24 + 10 * #items + 28
    local b = {}
    for i = 1, size do b[i] = 0 end
    local function put(at, ...) for i, v in ipairs({ ... }) do b[at + i] = v end end
    put(0, le16(size))
    put(4, ('IXFF'):byte(1, 4))
    put(10, last and 0x80 or 0, 0x95)
    put(14, le16(total))
    for i, item in ipairs(items) do
        local at = 24 + (i - 1) * 10
        put(at, le16(item[1]))
        put(at + 2, le32(item[2] % 4294967296))
        put(at + 6, le32(item[3] % 4294967296))
    end
    local d = str(b)
    d = d:sub(1, size - 20) .. search.md5(d:sub(9, size - 20)) .. d:sub(size - 3)
    return search.crypt(d, search.ANSWER_KEY, search.encipher)
end
local answered = search.decode(reply_packet({ { 640, 3, 1 }, { 651, 0, -1 } }, true, 2))
check(answered and answered.last and answered.total == 2 and #answered.items == 2 and answered.items[1].one == 3
    and answered.items[1].stack == 1 and answered.items[2].id == 651 and answered.items[2].stack == nil,
    'category answer read')
local spoiled = reply_packet({ { 640, 3, 1 } }, true, 1)
check(search.decode(spoiled:sub(1, 20) .. 'x' .. spoiled:sub(22)) == nil, 'a damaged answer is refused')

local function fake_socket(packets)
    local sock = { sent = 0, closed = 0 }
    function sock.select(_, w) return nil, w end
    function sock.tcp()
        local waiting = {}
        for i, p in ipairs(packets()) do waiting[i] = p end
        return { settimeout = function () end, connect = function () return nil, 'timeout' end,
            close = function () sock.closed = sock.closed + 1 end,
            send = function (_, bytes) sock.sent = sock.sent + 1 return #bytes end,
            receive = function ()
                local p = table.remove(waiting, 1)
                if p then return nil, 'timeout', p end
                return nil, 'timeout', ''
            end }
    end
    return sock
end
local first, second = reply_packet({ { 640, 3, 1 } }, false, 2), reply_packet({ { 651, 0, -1 } }, true, 2)
local sock = fake_socket(function () return { first:sub(1, 9), first:sub(10), second } end)
local q = search.query(sock, 'host', 54002, 38, 0)
local turns = 0
while not q:tick(0) and turns < 10 do turns = turns + 1 end
check(not q.error and #q.items == 2 and sock.sent == 2 and sock.closed == 1, 'an answer in pieces and two packets')
q = search.query(fake_socket(function () return {} end), 'host', 54002, 38, 0)
q:tick(0)
check(not q:tick(5) and q:tick(20) and q.error:find('did not answer', 1, true), 'gives up on silence')

-- which recipes a scan looks at
local money_of = require('lib.money')
local goods = { [1] = { ah = 38, shop = 0, guild = 0 }, [2] = { ah = 35, shop = 0, guild = 0 },
    [3] = { ah = 39, shop = 10, guild = 0 }, [4] = { ah = 17, shop = 0, guild = 0 } }
local one = { crystal = 2, ingredients = { 3, 1 }, results = { 4, 4, 4, 4 }, skills = { 0, 0, 5, 0, 0, 0, 0, 0 } }
local f = { craft = 0, category = 0, text = '', name_of = function () return 'Brass Cap' end,
    usable = function () return true end }
check(#money_of.matches({ one }, goods, f) == 1, 'all recipes')
f.text = 'ss ca'
check(#money_of.matches({ one }, goods, f) == 1, 'name search')
f.category = 39
check(#money_of.matches({ one }, goods, f) == 0, 'category of the result')
check(table.concat(money_of.scan_categories({ one }, goods), ',') == '17,35,38,39', 'categories to count')
local function none() return false end
local two = { crystal = 2, ingredients = { 3 }, results = { 1, 1, 1, 1 } }
check(table.concat(money_of.results_to_check({ one, two }, goods, function () return 50 end,
    function (r) return r == two and 0 or 1 end, none), ',') == '1,4', 'well stocked results are looked up too')
check(table.concat(money_of.materials({ one }, goods, function () return true end, none), ',') == '2,1,4,3',
    'materials no NPC sells are asked first')
check(ah.summary({ sales = { { t = now - 14 * 86400, p = 5 }, { t = now, p = 5 } } }, now).rate == 1, 'sales a week')
check(select(2, profit.buy(data, {}, 11, { buy = function () end, owned = function () return 3 end }, 2)) == 'owned',
    'materials you hold cost their NPC resale')

-- the scan in the tab
app_table.prices, app_table.ah_history = {}, {}
local target
for _, r in ipairs(app_table.db.list) do
    local e = app_table.item_info[r.results[1]]
    if e and e.ah > 0 and r.skills[1] > 0 and r.skills[1] < 50 and r.keyitem == 0 and not r.desynth
        and not r.level_unknown then
        target = r
        break
    end
end
local made = target.results[1]
app_table.set_price(made, 9000000)
H.skill, H.status, H.plugins = 60, 0, { AuctionHistoryBridge = true }
app_table.options.search_server = 'search.example'
package.loaded['socket.core'] = fake_socket(function () return { reply_packet({ { made, 0, 0 } }, true, 1) } end)
local function money_frame() return profit_frame({ 0, 0 }) end
local line = 'profit '
shown_text = money_frame()
check(not shown_text:find('0 listed', 1, true) and shown_text:find('are not scanned', 1, true), 'nothing before a scan')
H.press = 'Scan the auction house##scan'
money_frame()
H.press = nil
check(app_table.scan:busy(), 'scanning')
for _ = 1, 600 do
    if not app_table.scan:busy() then break end
    H.clock = H.clock + 1
    local n = #H.raised
    frame()
    if #H.raised > n then reply(1, {}) end
end
check(not app_table.scan:busy() and app_table.scan:listed(made) == 0, 'the scan finishes')
shown_text = money_frame()
check(shown_text:find('0 listed', 1, true) and shown_text:find(line, 1, true), 'a scarce earner is listed')
local typed = imgui.InputText
imgui.InputText = function (label, v)
    if label == 'Search##profit' then v[1] = 'no such thing' end
    return false
end
check(money_frame():find('No recipe by that name', 1, true), 'search narrows the list')
imgui.InputText = function (label, v)
    if label == 'Search##profit' then v[1] = '' end
    return false
end
money_frame()
imgui.InputText = typed

-- the buy window is its own window, wherever you are
require('lib.ui').select(target)
H.press = 'Buy on AH##t' .. target.crystal
money_frame()
H.press = nil
H.tab, H.drawn = 'Recipes', {}
frame()
check(table.concat(H.drawn, '\n'):find('at the auction house', 1, true), 'the buy window stays up')
H.press = 'Close##trade'
frame()
H.press = nil

-- the search server address is filled in without typing
app_table.options.search_server = ''
local host, source = app_table.search_server()
check(host == '45.79.6.92' and source:find('Valhalla', 1, true), 'falls back to the Valhalla address')
app_table.options.search_server = 'typed.example'
check(app_table.search_server() == 'typed.example', 'a typed address wins')

-- a fast seller counts however many are listed
local function listed_at(count)
    app_table.scan.stock[made] = { one = count, stack = 0, category = 1 }
    app_table.scan.version = app_table.scan.version + 1
end
app_table.prices = {}
app_table.set_price(made, 9000000)
local sold = {}
for i = 1, 8 do sold[i] = { t = os.time() - i * 3600, p = 9000000 } end
app_table.ah_history[made] = { one = { at = os.time(), sales = sold } }
listed_at(50)
shown_text = money_frame()
check(shown_text:find('50 listed', 1, true) and shown_text:find('8.0 sold/week', 1, true), 'fast seller shown')
app_table.ah_history[made] = { one = { at = os.time(), sales = { sold[1] } } }
listed_at(51)
check(not money_frame():find('51 listed', 1, true), 'a slow seller with that many is left out')
app_table.ah_history[made] = nil
listed_at(52)
check(money_frame():find('still need sale history', 1, true), 'says what has not been looked up')

H.printed = {}
command('/vs icons')
check(#H.printed >= 1 and table.concat(H.printed, ' '):find('graphics', 1, true), 'icon check reports')

local icon_code = require('lib.icons')
local file, at = icon_code.locate(4096)
check(file == '118/107' and at == 0x280 and icon_code.locate(10241) == '118/109' and not icon_code.locate(40000),
    'icons know which file holds an item')
check(icon_code.decode(string.char(0x32)) == string.char(0x91), 'item file bytes are rotated back')
local block = string.char(0x91) .. string.rep(' ', 16) .. string.rep('\0', 14) .. string.char(8) .. string.rep('\0', 25)
    .. string.char(1, 2, 3, 128) .. string.rep('\0', 1020) .. string.rep('\0', 1024)
local tga = icon_code.tga(block)
check(#block == 2105 and #tga == 18 + 4096 and tga:sub(19, 22) == string.char(1, 2, 3, 255), 'icon becomes a picture')

-- craftmon-style chat, the queue, the stop sound, jumping to a part and the window memory
do
    local chatlog = require('lib.chatlog')
    local queue = require('lib.queue')
    check(chatlog.start(1, 'thing'):find('Break', 1, true) and chatlog.start(2, nil):find('High-Quality', 1, true), 'chat start')
    check(chatlog.created('thing', 2, 'HQ1', 1, 3):find('(1 of 3)', 1, true), 'chat created')
    check(not chatlog.created('thing', 1, 'NQ', 1, 1):find('of 1', 1, true), 'no count for a single synth')
    check(chatlog.broke({}, 1, 1):find('only the crystal', 1, true), 'chat break')

    local part = { crystal = 4096, ingredients = { 1, 1 }, results = { 2 }, qty = { 3 } }
    local whole = { crystal = 4096, ingredients = { 2, 2, 5 }, results = { 9 }, qty = { 1 } }
    local list, need = queue.shopping({ { recipe = part, count = 1 }, { recipe = whole, count = 2 } },
        function (id) return id == 1 and 2 or 0 end)
    check(need[4096] == 3 and need[1] == 2 and need[2] == 1 and need[5] == 2, 'queue shopping uses what earlier entries make')
    check(list[#list].id == 1 and list[#list].missing == 0 and list[1].missing > 0, 'short items come first')

    local app = app_table
    app.stop('you typed stop')
    H.zone, H.status, H.pos, H.tab, H.press, H.drawn = 230, 0, { 0, 0 }, nil, nil, {}
    H.clock = H.clock + 60
    H.bag = { { 4096, 12 }, { 651, 3 }, { 662, 3 }, { 708, 3 }, { 2418, 3 } }
    for _, goal in ipairs({ 'day_goal', 'moon_goal', 'facing_goal' }) do app.options[goal] = 'any' end
    app.options.anti_hq_rings, app.options.craft_gear, app.options.food, app.options.stop_sound = false, false, 0, true
    local recipe = app.db.by_id[37]
    app.runner.check_failed = nil -- an earlier test leaves it set
    app.queue.items = {}
    app.queue_add(recipe, 1)
    app.queue_add(recipe, 1)
    check(#app.queue.items == 1 and app.queue.items[1].count == 2, 'the same recipe adds to the last entry')
    local n = #H.sent
    H.sound = nil
    app.queue_start()
    for _ = 1, 8 do
        H.clock = H.clock + 12
        frame()
        if app.runner.active and app.runner.waiting and #H.sent > n then
            n = #H.sent
            animation(0)
            result(0, 123, 1)
        end
    end
    check(not app.queue.running and #app.queue.items == 0, "the queue finishes and empties")
    check(H.sound and H.sound:find('alert.wav', 1, true), 'sound when the queue ends')
    local file = io.open(H.sound, 'rb')
    check(file and file:read(4) == 'RIFF', 'the sound file is there')
    file:close()

    H.sound = nil
    H.clock = H.clock + 60
    command('/vs craft #37 2')
    command('/vs stop')
    check(H.sound == nil, 'no sound when you stop it yourself')

    check(app.value_of(123) == app.price_of(123) or app.value_of(123) ~= nil or app.price_of(123) == nil, 'estimate')

    -- the queue tab, and the status bar over it
    app.queue_add(recipe, 1)
    H.tab, H.drawn = 'Queue', {}
    frame()
    check(table.concat(H.drawn, '\n'):find('Shopping list for the queue', 1, true), 'queue tab')
    H.press = 'Clear queue'
    frame()
    H.press = nil
    check(#app.queue.items == 0, 'clear queue')
    H.clock = H.clock + 60
    command('/vs craft #37 1')
    H.drawn = {}
    frame()
    check(table.concat(H.drawn, '\n'):find('to go', 1, true), 'status bar')
    H.press = 'Stop##status'
    frame()
    H.press = nil
    check(not app.runner.active, 'the status bar stops it')

    -- jump to the recipe of a crafted ingredient, and back
    local from, maker, via
    for _, r in ipairs(app.db.list) do
        for _, id in ipairs(r.ingredients) do
            local makers = require('lib.chain').makers(app.db, id)
            if #makers == 1 and makers[1] ~= r then from, maker, via = r, makers[1], id break end
        end
        if from then break end
    end
    check(from, 'a recipe with a crafted part exists')
    local vs_ui = require('lib.ui')
    vs_ui.select(from)
    H.tab, H.drawn, H.press = 'Recipes', {}, 'make##' .. via
    frame()
    H.press, H.drawn = nil, {}
    frame()
    local back = 'Back to ' .. vs_ui.label_of(app, from)
    H.press = back
    frame()
    H.press = nil
    H.clock = H.clock + 10
    frame()
    check(app.options.win_selected == from.id, 'back returns to the recipe')

    -- the window comes back as it was
    local o = {}
    for k, v in pairs(app.options) do o[k] = v end
    o.win_tab, o.win_search, o.win_selected = 'Profit', 'ingot', maker.id
    app.options = o
    H.tab, H.tab_selected = 'Recipes', nil
    frame()
    check(H.tab_selected == 'Profit' and o.win_tab == 'Profit', 'the last tab is asked for')
    frame()
    H.clock = H.clock + 10
    frame()
    check(o.win_search == 'ingot' and o.win_selected == maker.id, 'filters and recipe are kept')
    H.tab = nil
end

H.events.unload()
return passed
