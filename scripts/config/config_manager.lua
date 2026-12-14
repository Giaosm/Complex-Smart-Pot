local CACHE_MAX = 500

local BOOL_KEYS = {
    "enable_hof_compat",
    "enable_myth_compat",
    "enable_xd_compat",
    "enable_water_compat",
    "enable_lj_compat",
    "show_viewport_border",
    "enable_debug_logging",
    "enable_ui_drag",
}

local DEFAULTS = {
    language = "auto",
    enable_auto_cook = "all",
    auto_cook_mode = "memory",
    auto_cook_range = 8,
    enable_backpack_check = "off",
    recipe_select_behavior = "click",
    enable_hof_compat = false,
    enable_myth_compat = false,
    enable_xd_compat = false,
    enable_water_compat = false,
    enable_lj_compat = false,
    combo_calc_limit = 2000,
    show_viewport_border = false,
    enable_debug_logging = false,
    enable_ui_drag = true,
}

local Config = {}
for k, v in pairs(DEFAULTS) do
    Config[k] = v
end
Config.cache_max = CACHE_MAX

local function NormalizeSourceMode(v)
    if v == true then return "inv" end
    if v == false then return "off" end
    return v
end

function Config.Setup(raw)
    raw = raw or {}
    for k, v in pairs(DEFAULTS) do
        local val = raw[k]
        if val == nil then val = v end
        Config[k] = val
    end

    Config.enable_backpack_check = NormalizeSourceMode(Config.enable_backpack_check)
    Config.enable_auto_cook = NormalizeSourceMode(Config.enable_auto_cook)
    Config.combo_calc_limit = math.max(0, math.floor(tonumber(Config.combo_calc_limit) or DEFAULTS.combo_calc_limit))
    Config.auto_cook_range = math.clamp(tonumber(Config.auto_cook_range) or DEFAULTS.auto_cook_range, 4, 96)
    for _, key in ipairs(BOOL_KEYS) do
        Config[key] = Config[key] == true
    end

    return Config
end

return Config
