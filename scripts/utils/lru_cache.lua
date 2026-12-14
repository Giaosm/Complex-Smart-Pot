local Config = require("config/config_manager")

local Lru = {}
Lru.__index = Lru

function Lru.new()
    return setmetatable({ data = {}, keys = {}, max = Config.cache_max }, Lru)
end

function Lru:Get(key)
    return self.data[key]
end

function Lru:Set(key, value)
    local data = self.data
    if data[key] == nil then
        local keys = self.keys
        keys[#keys + 1] = key
        if #keys > self.max then
            data[table.remove(keys, 1)] = nil
        end
    end
    data[key] = value
end

function Lru:Clear()
    self.data = {}
    self.keys = {}
end

function Lru:Each(fn)
    for k, v in pairs(self.data) do
        fn(k, v)
    end
end

return Lru
