local Config = require("config/config_manager")

local Logger = {}

function Logger.IsEnabled()
    return Config.enable_debug_logging
end

function Logger.Log(...)
    if not Config.enable_debug_logging then return end
    print(...)
end

function Logger.Logf(fmt, ...)
    if not Config.enable_debug_logging then return end
    print(string.format(fmt, ...))
end

function Logger.LogLazy(fn)
    if not Config.enable_debug_logging then return end
    print(fn())
end

local function GetCurrentSeason()
    return _G.TheWorld and _G.TheWorld.state and _G.TheWorld.state.season
end

local function GetCurrentMoonPhase()
    return _G.TheWorld and _G.TheWorld.state and _G.TheWorld.state.moonphase
end

local function GetActiveEvents()
    local events = {}
    if _G.GetAllActiveEvents then
        local all = _G.GetAllActiveEvents(_G.WORLD_SPECIAL_EVENT, _G.WORLD_EXTRA_EVENTS)
        for event, _ in pairs(all or {}) do
            table.insert(events, event)
        end
    end
    table.sort(events)
    return events
end

local function CurrentMoonKey()
    local moonphase = GetCurrentMoonPhase()
    if moonphase == "full" then return "full" end
    if moonphase == "new" then return "new" end
    return "other"
end

function Logger.GetEnvironmentFingerprint()
    return table.concat({
        GetCurrentSeason() or "?",
        CurrentMoonKey(),
        table.concat(GetActiveEvents(), ","),
    }, "|")
end

function Logger.GetEnvFingerprintForDim(dim)
    if dim == nil then return nil end
    local moon_key = CurrentMoonKey()
    local season = GetCurrentSeason() or "?"
    if dim == "season" then
        return "E:" .. season
    elseif dim == "moon" then
        return "E:" .. moon_key
    elseif dim == "season+moon" then
        return "E:" .. season .. "|" .. moon_key
    end
    return nil
end

local _SEASON_NAMES = {
    autumn = "秋季",
    winter = "冬季",
    spring = "春季",
    summer = "夏季",
    caves = "洞穴",
}

local _MOON_PHASE_NAMES = {
    new = "新月",
    quarter = "四分之一",
    half = "半月",
    threequarter = "四分之三",
    full = "满月",
}

local _EVENT_NAMES = {
    hallowed_nights = "万圣节",
    winters_feast = "冬季盛宴",
    crow_carnival = "仲夏鸦狂欢",
    year_of_the_gobbler = "火鸡之年",
    year_of_the_varg = "座狼之年",
    year_of_the_pig = "猪王之年",
    year_of_the_carrat = "胡萝卜鼠之年",
    year_of_the_beefalo = "皮弗娄牛之年",
    year_of_the_catcoon = "猫浣熊之年",
    year_of_the_bunnyman = "兔人之年",
    year_of_the_dragonfly = "龙蝇之年",
    year_of_the_snake = "蛇之年",
    year_of_the_knight = "骑士之年",
}

function Logger.LogWorldContext()
    if not Config.enable_debug_logging then return end

    local season_str = _SEASON_NAMES[GetCurrentSeason()] or tostring(GetCurrentSeason() or "未知")
    local moon_str = _MOON_PHASE_NAMES[GetCurrentMoonPhase()] or tostring(GetCurrentMoonPhase() or "未知")

    print("[智能锅] 当前季节 " .. season_str .. "    当日月相 " .. moon_str)

    local events = GetActiveEvents()
    local names = {}
    for _, ev in ipairs(events) do
        names[#names + 1] = _EVENT_NAMES[ev] or ev
    end
    print("[智能锅] 节日活动 " .. (#names > 0 and table.concat(names, "、") or "无"))
end

function Logger.LogScanResult(max_slots, use_quantity_matching, mode, bag_counts)
    if not Config.enable_debug_logging then return end
    local items = {}
    for k, v in pairs(bag_counts) do table.insert(items, k .. "=" .. v) end
    table.sort(items)
    print(string.format("[智能锅] slots=%d qmatch=%s mode=%s scan(%d)",
        max_slots, tostring(use_quantity_matching), tostring(mode), #items))
    print("  [" .. table.concat(items, "、") .. "]")
end

function Logger.LogMatchResult(recipes)
    if not Config.enable_debug_logging then return end
    if recipes then
        local rec = {}
        for k, _ in pairs(recipes) do table.insert(rec, k) end
        table.sort(rec)
        print("[智能锅] 可做料理(" .. #rec .. "): [" .. table.concat(rec, "、") .. "]")
    end
end

return Logger
