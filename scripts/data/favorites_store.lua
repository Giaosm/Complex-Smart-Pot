-- 收藏存储：全局单例，按 prefab 记录，跨设备 / 跨存档（走 TheSim:GetSetting）
-- 只按 prefab 记一条：同一道菜在多个设备上共用一颗星
local SETTING_SECTION = "complex_smart_pot"
local SETTING_KEY = "favorites"

local Favorites = { _data = nil }

local function Data()
    if Favorites._data == nil then
        Favorites.Load()
    end
    return Favorites._data
end

function Favorites.Load()
    local str = TheSim:GetSetting(SETTING_SECTION, SETTING_KEY)
    local out = {}
    if str and str ~= "" then
        local ok, decoded = pcall(json.decode, str)
        if ok and type(decoded) == "table" then
            for _, prefab in ipairs(decoded) do
                if type(prefab) == "string" then
                    out[prefab] = true
                end
            end
        end
    end
    Favorites._data = out
    return out
end

function Favorites.Save()
    local d = Favorites._data
    if not d then return end
    local list = {}
    for prefab in pairs(d) do
        table.insert(list, prefab)
    end
    table.sort(list)
    local ok, str = pcall(json.encode, list)
    if ok then
        TheSim:SetSetting(SETTING_SECTION, SETTING_KEY, str)
    end
end

function Favorites.IsFavorite(prefab)
    if prefab == nil then return false end
    return Data()[prefab] == true
end

function Favorites.Count()
    local n = 0
    for _ in pairs(Data()) do
        n = n + 1
    end
    return n
end

-- 返回切换后的状态：true = 已收藏
function Favorites.Toggle(prefab)
    if prefab == nil then return false end
    local d = Data()
    local now
    if d[prefab] then
        d[prefab] = nil
        now = false
    else
        d[prefab] = true
        now = true
    end
    Favorites.Save()
    return now
end

return Favorites
