GLOBAL.setmetatable(env, { __index = function(t, k) return GLOBAL.rawget(GLOBAL, k) end })

if GLOBAL.KnownModIndex ~= nil and GLOBAL.KnownModIndex.IsModEnabledAny ~= nil
    and GLOBAL.KnownModIndex:IsModEnabledAny("workshop-3866005368") then
    print("[复杂智能锅] 检测到双端版已启用，客户端版停止加载")
    return
end

Assets = Assets or {}
table.insert(Assets, Asset("ATLAS", "images/food_tags.xml"))
table.insert(Assets, Asset("IMAGE", "images/food_tags.tex"))
table.insert(Assets, Asset("ATLAS", "images/food_types.xml"))
table.insert(Assets, Asset("IMAGE", "images/food_types.tex"))

require "ingredienttags"
require "foodatlas"
local cooking = require("cooking")

local Config = require("config/config_manager")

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
    combo_calc_limit       = GetModConfigData("combo_calc_limit"),
    show_viewport_border   = GetModConfigData("show_viewport_border"),
    enable_debug_logging   = GetModConfigData("enable_debug_logging"),
    enable_ui_drag         = GetModConfigData("enable_ui_drag"),
})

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

local _last_env_fingerprint = nil

local function RefreshOnEnvironmentChange()
    local fp = Logger.GetEnvironmentFingerprint()
    if fp == _last_env_fingerprint then return end
    _last_env_fingerprint = fp
    local n = g_cookbook_data:RefreshEnvironmentLocked()
    if Logger.IsEnabled() then
        print(string.format("[智能锅] 环境变化(%s)，局部刷新受环境影响料理 %d 个", fp, n))
    end
    PanelManager.ForceRefreshPanels()
end

local function DumpInitStats()
    if not Logger.IsEnabled() then return end
    local db = g_cookbook_data
    local ing_count = 0
    for _ in pairs(cooking.ingredients or {}) do ing_count = ing_count + 1 end
    print("[智能锅] 初始化完成: 料理共" .. #db.all .. "种, 食材材料共" .. ing_count .. "种")
end

local function InstallConsoleCommands()
    rawset(GLOBAL, "ClearAutoCookMemory", function()
        PanelManager.ClearAllAutoCookMemory()
        print(STRINGS.CSP.MEMORY_CLEARED)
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

AddClassPostConstruct("screens/playerhud", function(self)
    local _OpenContainer = self.OpenContainer
    self.OpenContainer = function(self, container, side)
        _OpenContainer(self, container, side)

        local device = ContainerDetector.Match(container)
        if device then
            PanelManager.CreatePanel(self, container, device.is_brewer)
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
