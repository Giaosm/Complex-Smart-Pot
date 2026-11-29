-- 配置管理：modmain 读好配置后交给 Config.Setup，其他模块直接读 Config.xxx
-- 运行在 _G 环境（strict 模式），禁止调用 mod API

-- 缓存上限常量：供 recipe_matcher / combo_matcher / craftable_combo_generator 统一使用
local CACHE_MAX = 500

-- 布尔型配置：Setup 时统一收敛成 true/false，读的地方直接当布尔用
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

-- 默认值即初始值：Setup 之前直接读也不会是 nil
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
    max_render_combos = 20,
    show_viewport_border = false,
    enable_debug_logging = false,
    enable_ui_drag = true,
}

local Config = {}
for k, v in pairs(DEFAULTS) do
    Config[k] = v
end
Config.cache_max = CACHE_MAX

-- 旧版布尔配置兼容：true -> "inv"，false/nil -> "off"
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

    -- 归一化：旧版布尔值 → 来源模式字符串
    Config.enable_backpack_check = NormalizeSourceMode(Config.enable_backpack_check)
    Config.enable_auto_cook = NormalizeSourceMode(Config.enable_auto_cook)
    -- 数值配置收敛到合法区间
    Config.max_render_combos = math.max(0, tonumber(Config.max_render_combos) or DEFAULTS.max_render_combos)
    -- 4 = 1 格地皮（TILE_SCALE），96 = 24 格；与 modinfo 选项一致
    Config.auto_cook_range = math.clamp(tonumber(Config.auto_cook_range) or DEFAULTS.auto_cook_range, 4, 96)
    -- 布尔配置
    for _, key in ipairs(BOOL_KEYS) do
        Config[key] = Config[key] == true
    end

    return Config
end

-- 控制台 SetMaxRenderCombos(n) 用；0 表示不限制
function Config.SetMaxRenderCombos(n)
    Config.max_render_combos = math.max(0, tonumber(n) or 0)
end

return Config
