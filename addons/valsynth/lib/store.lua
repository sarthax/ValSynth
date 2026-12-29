-- Saving plain tables (stats, prices) as Lua files, and the CSV history.
local M = {}

local function serialize(value, indent, out)
    if type(value) == 'table' then
        out[#out + 1] = '{\n'
        local keys = {}
        for k in pairs(value) do keys[#keys + 1] = k end
        table.sort(keys, function (a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do
            local key = type(k) == 'number' and ('[%d]'):format(k) or ('[%q]'):format(k)
            out[#out + 1] = indent .. ' ' .. key .. ' = '
            serialize(value[k], indent .. ' ', out)
            out[#out + 1] = ',\n'
        end
        out[#out + 1] = indent .. '}'
    elseif type(value) == 'string' then
        out[#out + 1] = ('%q'):format(value)
    else
        out[#out + 1] = tostring(value)
    end
end

function M.encode(value)
    local out = { 'return ' }
    serialize(value, '', out)
    return table.concat(out)
end

-- Returns the saved table; an empty table if there is no file; nil if the file is damaged.
function M.load(path)
    local f = io.open(path, 'r')
    if not f then return {} end
    local text = f:read('*a')
    f:close()
    local chunk = loadstring(text)
    if not chunk then return nil end
    setfenv(chunk, {})
    local ok, value = pcall(chunk)
    if ok and type(value) == 'table' then return value end
    return nil
end

function M.save(path, value)
    local tmp = path .. '.tmp'
    local f = io.open(tmp, 'w')
    if not f then return false end
    f:write(M.encode(value))
    f:close()
    os.remove(path)
    return os.rename(tmp, path) ~= nil
end

function M.append_csv(path, header, fields)
    local existing = io.open(path, 'r')
    if existing then existing:close() end
    local f = io.open(path, 'a')
    if not f then return false end
    if not existing then f:write(header .. '\n') end
    local out = {}
    for i, v in ipairs(fields) do
        local s = tostring(v)
        if s:find('[,"]') then s = '"' .. s:gsub('"', '""') .. '"' end
        out[i] = s
    end
    f:write(table.concat(out, ',') .. '\n')
    f:close()
    return true
end

return M
