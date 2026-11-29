-- 模组入口：初始化、配置读取、Hook 注册与事件转发
-- 游戏不会给 mod env 安装元表，此行让 modmain 裸名访问 _G 全局
GLOBAL.setmetatable(env, { __index = function(t, k) return GLOBAL.rawget(GLOBAL, k) end })

Assets = Assets or {}
table.insert(Assets, Asset("ATLAS", "images/food_tags.xml"))
table.insert(Assets, Asset("IMAGE", "images/food_tags.tex"))
table.insert(Assets, Asset("ATLAS", "images/food_types.xml"))
table.insert(Assets, Asset("IMAGE", "images/food_types.tex"))

require "ingredienttags"
require "foodatlas"
local cooking = require("cooking")

local Config = require("config/config_manager")

-- 集中读取配置（GetModConfigData 只能在 modmain 调用）交给 config_manager
Config.Setup({
    language               = GetModConfigData("language"),
    enable_auto_cook       = GetModConfigData("enable_auto_cook"),
    auto_cook_mode         = GetModConfigData("auto_cook_mode"),
    auto_cook_range        = GetModConfigData("auto_cook_range"),
    enable_backpack_check  = GetModConfigData("enable_backpack_check"),
    recipe_select_behavior = GetModConfigData("recipe_select_behavior"),
    enable_hof_compat      = GetModConfigData("enable_hof_compat"),
    enable_myth_compat     = GetModConfigData("enable_myth_compat"),
    enable_xd_compat       = GetModConfigData("enable_xd_compat"),
    enable_water_compat    = GetModConfigData("enable_water_compat"),
    enable_lj_compat       = GetModConfigData("enable_lj_compat"),
    max_render_combos      = GetModConfigData("max_render_combos"),
    show_viewport_border   = GetModConfigData("show_viewport_border"),
    enable_debug_logging   = GetModConfigData("enable_debug_logging"),
    enable_ui_drag         = GetModConfigData("enable_ui_drag"),
})

-- 语言包须先于任何 UI 模块加载（UI 模块顶层读取 STRINGS.CSP）
local _language_map = {
    zh = "cn",  zhr = "cn", zht = "cn",
    ch = "cn",  chs = "cn", sc = "cn", chinese = "cn",
    ru = "ru",  russian = "ru",
}
local function LoadLanguage()
    local lang = Config.language
    if lang == "auto" then
        lang = _language_map[_G.LanguageTranslator and _G.LanguageTranslator.defaultlang] or "en"
    else
        -- 配置值（如 "zh"）统一走映射，避免与 "cn"/"en" 判断不一致
        lang = _language_map[lang] or lang
    end
    if lang == "cn" then
        modimport("scripts/language/cn.lua")
    else
        modimport("scripts/language/en.lua")
    end
end
LoadLanguage()

local ContainerDetector = require("container/container_detector")
local CookbookData = require("data/cookbook_data")
local PanelManager = require("ui/recipe_panel_manager")
local Logger = require("debug/logger")
local ContainerUiDrag = require("ui/container_ui_drag")

local g_cookbook_data = CookbookData()
PanelManager.Setup(g_cookbook_data)
ContainerUiDrag.Init(Config, PanelManager, AddClassPostConstruct)

-- 环境变化（季节/月相/节日）时重新收集料理数据并刷新面板
local _last_env_fingerprint = nil

local function RefreshOnEnvironmentChange()
    local fp = Logger.GetEnvironmentFingerprint()
    if fp == _last_env_fingerprint then return end
    _last_env_fingerprint = fp
    -- 不清空缓存、不重建其他料理，只重新反推受环境影响的料理配方
    local n = g_cookbook_data:RefreshEnvironmentLocked()
    if Logger.IsEnabled() then
        print(string.format("[智能锅] 环境变化(%s)，局部刷新受环境影响料理 %d 个", fp, n))
    end
    PanelManager.ForceRefreshPanels()
end

-- 调试：输出初始化收集到的料理/食材总数
local function DumpInitStats()
    if not Logger.IsEnabled() then return end
    local db = g_cookbook_data
    local ing_count = 0
    for _ in pairs(cooking.ingredients or {}) do ing_count = ing_count + 1 end
    print("[智能锅] 初始化完成: 料理共" .. #db.all .. "种, 食材材料共" .. ing_count .. "种")
end

-- 控制台命令：每次进入世界重新绑定，避免切换世界后仍指向旧模块实例
-- strict 模式下函数体内不能直接给 _G 赋新键（只允许 main chunk），必须走 rawset
local function InstallConsoleCommands()
    rawset(GLOBAL, "ClearAutoCookMemory", function()
        PanelManager.ClearAllAutoCookMemory()
        print(STRINGS.CSP.MEMORY_CLEARED)
    end)

    -- 设置「可做配方」最大渲染组合数
    rawset(GLOBAL, "SetMaxRenderCombos", function(n)
        Config.SetMaxRenderCombos(n)
        print(STRINGS.CSP.COMBO_LIMIT_SET .. tostring(Config.max_render_combos))
    end)

    -- 重置烹饪锅UI位置（容器UI + 智能锅面板回到默认位置）
    rawset(GLOBAL, "ResetCSPUiPos", function()
        ContainerUiDrag.ResetPositions()
    end)
end

AddSimPostInit(function()
    InstallConsoleCommands()
    g_cookbook_data:Collect()
    _last_env_fingerprint = Logger.GetEnvironmentFingerprint()
    DumpInitStats()

    local TheWorld = _G.TheWorld
    if TheWorld then
        TheWorld:ListenForEvent("seasontick", RefreshOnEnvironmentChange)
        TheWorld:ListenForEvent("moonphasechanged2", RefreshOnEnvironmentChange)
    end
end)

-- 面板打开期间屏蔽相机缩放（防止误触滚轮改变视角）
AddClassPostConstruct("cameras/followcamera", function(self)
    local _ZoomIn = self.ZoomIn
    self.ZoomIn = function(self, ...)
        if PanelManager.HasPanels() then return end
        return _ZoomIn(self, ...)
    end
    local _ZoomOut = self.ZoomOut
    self.ZoomOut = function(self, ...)
        if PanelManager.HasPanels() then return end
        return _ZoomOut(self, ...)
    end
end)

-- 容器开关 Hook：烹饪设备开面板，其余容器绑定变化通知
AddClassPostConstruct("screens/playerhud", function(self)
    local _OpenContainer = self.OpenContainer
    self.OpenContainer = function(self, container, side)
        _OpenContainer(self, container, side)

        local device = ContainerDetector.Match(container)
        if device then
            PanelManager.CreatePanel(self, container, device.is_brewer)
            -- 面板创建后，记录面板相对容器widget的初始偏移（重置位置时恢复用）
            local cw = self.controls and self.controls.containers and self.controls.containers[container]
            ContainerUiDrag.RecordPanelOffset(cw)
        else
            PanelManager.BindExtContainer(container)
            PanelManager.NotifyAll()
        end
    end

    local _CloseContainer = self.CloseContainer
    self.CloseContainer = function(self, container, side)
        if ContainerDetector.Match(container) then
            PanelManager.DestroyPanel(container)
        else
            PanelManager.UnbindExtContainer(container)
            PanelManager.NotifyAll()
        end
        _CloseContainer(self, container, side)
    end
end)
