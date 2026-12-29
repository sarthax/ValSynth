-- Reads one auction house category from the search server: every item in it, and how many
-- singles and stacks are listed. This is the request the game makes when you browse the
-- category; it only reads. No game API calls in here.
--
-- Layouts and encryption follow the server's search code (tcp_request.cpp, auction_list.cpp).
-- The server never says what a listing asks for, only how many there are.
local bit = require('bit')
local band, bor, bxor, rshift, lshift = bit.band, bit.bor, bit.bxor, bit.rshift, bit.lshift
local rol, tobit, bnot = bit.rol, bit.tobit, bit.bnot

local M = {}

M.PORT = 54002
M.TIMEOUT = 10 -- seconds without an answer

local BLOCK = 4294967296

---------------------------------------------------------------- numbers and bytes

local function word(s, at) -- little endian 32 bit at a 0 based offset
    local a, b, c, d = s:byte(at + 1, at + 4)
    return tobit((a or 0) + (b or 0) * 256 + (c or 0) * 65536 + (d or 0) * 16777216)
end

local function chars(v)
    return string.char(band(v, 255), band(rshift(v, 8), 255), band(rshift(v, 16), 255), band(rshift(v, 24), 255))
end

---------------------------------------------------------------- MD5

local S = { 7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21 }
local K = {}
for i = 1, 64 do K[i] = tobit(math.floor(math.abs(math.sin(i)) * BLOCK) % BLOCK) end

function M.md5(text)
    local a0, b0, c0, d0 = 0x67452301, tobit(0xefcdab89), tobit(0x98badcfe), 0x10325476
    local bits = #text * 8
    text = text .. '\128' .. ('\0'):rep((55 - #text) % 64) .. chars(bits) .. '\0\0\0\0'
    for start = 0, #text - 1, 64 do
        local a, b, c, d = a0, b0, c0, d0
        for i = 0, 63 do
            local f, g
            if i < 16 then f, g = bor(band(b, c), band(bnot(b), d)), i
            elseif i < 32 then f, g = bor(band(d, b), band(bnot(d), c)), (5 * i + 1) % 16
            elseif i < 48 then f, g = bxor(b, c, d), (3 * i + 5) % 16
            else f, g = bxor(c, bor(b, bnot(d))), (7 * i) % 16 end
            f = tobit(f + a + K[i + 1] + word(text, start + g * 4))
            a, d, c = d, c, b
            b = tobit(b + rol(f, S[math.floor(i / 16) * 4 + i % 4 + 1]))
        end
        a0, b0, c0, d0 = tobit(a0 + a), tobit(b0 + b), tobit(c0 + c), tobit(d0 + d)
    end
    return chars(a0) .. chars(b0) .. chars(c0) .. chars(d0)
end

---------------------------------------------------------------- the server's blowfish

local start_table -- decoded on first use

local function starting()
    if not start_table then
        local hex = require('lib.searchkey')
        start_table = hex:gsub('%x%x', function (h) return string.char(tonumber(h, 16)) end)
    end
    return start_table
end

-- Not quite blowfish: two of the four lookups keep only one bit.
local function round(x, s)
    return tobit(bxor(band(s[256 + band(rshift(x, 8), 255)], 1), 32)
        + bxor(band(s[768 + rshift(x, 24)], 1), 32)
        + s[512 + band(rshift(x, 16), 255)] + s[band(x, 255)])
end

local function encipher(l, r, p, s)
    for i = 0, 15 do
        l = bxor(l, p[i])
        r = bxor(round(l, s), r)
        l, r = r, l
    end
    l, r = r, l
    return bxor(l, p[17]), bxor(r, p[16])
end

local function decipher(l, r, p, s)
    for i = 17, 2, -1 do
        l = bxor(l, p[i])
        r = bxor(round(l, s), r)
        l, r = r, l
    end
    l, r = r, l
    return bxor(l, p[0]), bxor(r, p[1])
end

-- key: the 16 bytes of an MD5. The server reads them as signed characters.
local function schedule(key)
    local t = starting()
    local p, s = {}, {}
    for i = 0, 17 do p[i] = word(t, i * 4) end
    for i = 0, 1023 do s[i] = word(t, 72 + i * 4) end
    local j = 0
    for i = 0, 17 do
        local data = 0
        for _ = 1, 4 do
            local c = key:byte(j + 1)
            if c >= 128 then c = c - 256 end
            data = bor(lshift(data, 8), c)
            j = (j + 1) % 16
        end
        p[i] = bxor(p[i], data)
    end
    local l, r = 0, 0
    for i = 0, 17, 2 do
        l, r = encipher(l, r, p, s)
        p[i], p[i + 1] = l, r
    end
    for i = 0, 1022, 2 do
        l, r = encipher(l, r, p, s)
        s[i], s[i + 1] = l, r
    end
    return p, s
end

-- Runs fn over the encrypted part of a packet: 8 byte blocks from offset 8.
local function crypt(packet, key, fn)
    local p, s = schedule(M.md5(key))
    local words = math.floor((#packet - 12) / 4)
    words = words - words % 2
    local out = { packet:sub(1, 8) }
    for i = 0, words - 1, 2 do
        local l, r = fn(word(packet, 8 + i * 4), word(packet, 12 + i * 4), p, s)
        out[#out + 1] = chars(l) .. chars(r)
    end
    out[#out + 1] = packet:sub(9 + words * 4)
    return table.concat(out)
end

---------------------------------------------------------------- packets

local FIXED = string.char(0x30, 0x73, 0x3D, 0x6D, 0x3C, 0x31, 0x49, 0x5A, 0x32, 0x7A, 0x42, 0x43,
    0x63, 0x38, 0x7B, 0x7E)
local TAIL = 'VSyn'          -- the last 4 bytes of our requests; part of both keys
local INNER = '\0\0\0\0'     -- and the 4 before the hash; part of the answer's key
local LENGTH = 52

-- The bytes asking for one category.
function M.request(category)
    local body = string.char(0x80, 0x15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, category, 0, 0, 0, 0, 0) .. INNER
    local head = string.char(LENGTH, 0) .. '\0\0IXFF' .. '\0\0'
    local plain = head:sub(1, 8) .. '\0\0' .. body
    assert(#plain == LENGTH - 20)
    local packet = plain .. M.md5(plain:sub(9)) .. TAIL
    return crypt(packet, FIXED .. TAIL, encipher)
end

-- One answer packet -> { last = bool, total = n, items = { { id, one, stack }, ... } }, or nil, why.
-- one and stack are the numbers listed; stack is nil for an item that does not stack.
function M.decode(packet)
    if #packet < 52 then return nil, 'the answer was too short' end
    local d = crypt(packet, FIXED .. TAIL .. INNER, decipher)
    if M.md5(d:sub(9, #d - 20)) ~= d:sub(#d - 19, #d - 4) then
        return nil, 'the answer could not be read (a different server version?)'
    end
    if d:byte(12) ~= 0x95 then return nil, 'the server answered something else' end
    local out = { last = band(d:byte(11), 0x80) ~= 0, total = d:byte(15) + d:byte(16) * 256, items = {} }
    for at = 24, #d - 28 - 10, 10 do
        local id = d:byte(at + 1) + d:byte(at + 2) * 256
        local stack = word(d, at + 6)
        out.items[#out.items + 1] = { id = id, one = word(d, at + 2), stack = stack >= 0 and stack or nil }
    end
    return out
end

-- For the tests, which build answers the way the server does.
M.crypt, M.encipher, M.ANSWER_KEY = crypt, encipher, FIXED .. TAIL .. INNER

---------------------------------------------------------------- the connection

local Query = {}
Query.__index = Query

-- One category over its own connection, without ever blocking a frame.
-- socket: LuaSocket (socket.core).
function M.query(socket, host, port, category, now)
    local q = setmetatable({ socket = socket, category = category, items = {}, buffer = '', at = now,
        state = 'connecting', request = M.request(category) }, Query)
    q.conn = socket.tcp()
    q.conn:settimeout(0)
    local ok, why = q.conn:connect(host, port or M.PORT)
    if not ok and why ~= 'timeout' and why ~= 'Operation already in progress' then
        q.error = 'cannot reach the search server (' .. tostring(why) .. ')'
    end
    return q
end

function Query:close()
    if self.conn then self.conn:close() end
    self.conn = nil
end

function Query:fail(why)
    self.error = why
    self:close()
    return true
end

-- Call every frame. True once finished: then self.error is set, or self.items holds the list.
function Query:tick(now)
    if self.finished then return true end
    if self.error then return self:fail(self.error) end
    if now - self.at > M.TIMEOUT then return self:fail('the search server did not answer') end
    if self.state == 'connecting' then
        local _, writable = self.socket.select(nil, { self.conn }, 0)
        if not writable or not writable[1] then return false end
        if not self.conn:send(self.request) then return self:fail('cannot reach the search server') end
        self.state, self.at = 'waiting', now
        return false
    end
    local data, why, part = self.conn:receive(4096)
    data = data or part
    if data and #data > 0 then self.buffer, self.at = self.buffer .. data, now end
    local size = #self.buffer >= 2 and self.buffer:byte(1) + self.buffer:byte(2) * 256
    if not size or #self.buffer < size then
        if why == 'closed' then return self:fail('the search server closed the connection') end
        return false
    end
    local answer, problem = M.decode(self.buffer:sub(1, size))
    if not answer then return self:fail(problem) end
    self.buffer = self.buffer:sub(size + 1)
    for _, item in ipairs(answer.items) do self.items[#self.items + 1] = item end
    if answer.last then
        self.finished = true
        self:close()
        return true
    end
    -- The server waits for the client between packets; the same request again keeps the keys.
    if not self.conn:send(self.request) then return self:fail('the search server closed the connection') end
    return false
end

return M
