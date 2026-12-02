-- 模组配置：名称、版本、语言、功能开关
local isCh = locale and locale:match("^zh")

name = isCh and "复杂智能锅" or "Complex Smart Pot"
version = "1.2.3.0"
author = "哇唧唧哇"
forumthread = ""
dont_starve_compatible = false
dst_compatible = true
all_clients_require_mod = false
client_only_mod = true
api_version = 10
icon_atlas = "modicon.xml"
icon = "modicon.tex"
priority = 0

description = isCh
    and [[1、记忆模式下，料理图标可以右击自动填充做饭
2、开启“可做检测”后，点击料理名字后面的“圈”可以切换界面；里面的“烹饪”按钮可以左击/右击(普通模式下多锅联动)]]
    or [[1. In Memory mode, right-click a dish icon to auto-fill and cook
2. With Craft Check on, click the circle after a dish name to switch the panel; the Cook button inside can be left/right-clicked (right-click links multiple pots in Normal mode)]]

local function Subtitle(name_cn, name_en)
    return {
        name = name_cn,
        label = isCh and name_cn or name_en,
        options = { {description = "", data = false}, },
        default = false,
    }
end

configuration_options = {
    {
        name = "language",
        label = isCh and "语言" or "Language",
        hover = isCh and "选择界面语言" or "Select UI language",
        options = {
            { description = isCh and "自动" or "Auto", data = "auto" },
            { description = "中文", data = "zh" },
            { description = "English", data = "en" },
        },
        default = "auto",
    },
    {
        name = "enable_auto_cook",
        label = isCh and "自动做饭" or "Auto Cook",
        hover = isCh and "决定从哪些来源拿取食材，优先级：已打开的容器>背包>物品栏"
            or "Ingredient source priority: open containers > backpack > inventory",
        options = {
            { description = isCh and "关闭" or "Off", data = "off", hover = isCh and "关闭后右键点击料理的快捷烹饪也同时关闭" or "Also disables right-click quick cook" },
            { description = isCh and "物品栏" or "Inv", data = "inv", hover = isCh and "只从物品栏拿取" or "player inventory only" },
            { description = isCh and "背包+物品栏" or "Bag+Inv", data = "backpack_and_inv", hover = isCh and "从背包和物品栏拿取" or "backpack + inventory" },
            { description = isCh and "所有容器" or "All", data = "all", hover = isCh and "从所有打开的容器拿取" or "all open containers" },
            { description = isCh and "冰箱+盐盒" or "Fridge+Salt", data = "fridge", hover = isCh and "从冰箱和盐盒拿取" or "icebox + saltbox" },
            { description = isCh and "冰箱+盐盒+物品栏" or "Fridge+Salt+Inv", data = "fridge_and_inv", hover = isCh and "从冰箱、盐盒和物品栏拿取" or "icebox + saltbox + inventory" },
        },
        default = "all",
    },
    {
        name = "auto_cook_mode",
        label = isCh and "自动做饭模式" or "Auto Cook Mode",
        hover = isCh and "需在「自动做饭」开启时生效，关闭后此选项无效"
            or "Only takes effect when Auto Cook is enabled; this option is ignored while it is off",
        options = {
            { description = isCh and "普通模式" or "Normal", data = "normal",
              hover = isCh and "需搭配“可做检测”使用才能自动做饭，左击单锅，右击多锅联动，具体使用请看工坊视频"
                or "Requires Craft Check for auto-cooking. Left-click: single pot; right-click: multi-pot. See the Workshop video for details." },
            { description = isCh and "记忆模式" or "Memory", data = "memory",
              hover = isCh and "首次烹饪后保存配方，预览条切换多组记忆，一键自动补食材做饭"
                or "Saves recipe after first cook, preview bar switches memory slots, one-click auto-fill" },
        },
        default = "memory",
    },
    {
        name = "auto_cook_range",
        label = isCh and "自动做饭搜索范围" or "Auto Cook Range",
        hover = isCh and "自动做饭时寻找附近锅的范围（4 = 1 格地皮，值为半径）"
            or "Search radius for nearby cookers when auto-cooking (4 = 1 tile, value is the radius)",
        options = {
            { description = "4", data = 4 },
            { description = "8", data = 8 },
            { description = "12", data = 12 },
            { description = "16", data = 16 },
            { description = "20", data = 20 },
            { description = "24", data = 24 },
            { description = "28", data = 28 },
            { description = "32", data = 32 },
            { description = "36", data = 36 },
            { description = "40", data = 40 },
            { description = "44", data = 44 },
            { description = "48", data = 48 },
            { description = "52", data = 52 },
            { description = "56", data = 56 },
            { description = "60", data = 60 },
            { description = "64", data = 64 },
            { description = "68", data = 68 },
            { description = "72", data = 72 },
            { description = "76", data = 76 },
            { description = "80", data = 80 },
            { description = "84", data = 84 },
            { description = "88", data = 88 },
            { description = "92", data = 92 },
            { description = "96", data = 96 },
        },
        default = 8,
    },
    {
        name = "enable_backpack_check",
        label = isCh and "可做检测" or "Craft Check",
        hover = isCh and "检测食材来源，决定「可做」分类显示哪些料理\n注意：检测到可入当前设备食材的种类越多，计算时间越长，慎重选择！"
            or "Ingredient source for Craftable tab\nNote: the more usable ingredient types detected, the longer the calculation; choose wisely!",
        options = {
            { description = isCh and "关闭" or "Off", data = "off" },
            { description = isCh and "物品栏" or "Inv", data = "inv", hover = isCh and "只检测物品栏" or "player inventory" },
            { description = isCh and "背包+物品栏" or "Bag+Inv", data = "backpack_and_inv", hover = isCh and "检测背包和物品栏" or "backpack + inventory" },
            { description = isCh and "所有容器" or "All", data = "all", hover = isCh and "检测所有打开的容器" or "all open containers" },
            { description = isCh and "冰箱+盐盒" or "Fridge+Salt", data = "fridge", hover = isCh and "检测冰箱和盐盒" or "icebox + saltbox" },
            { description = isCh and "冰箱+盐盒+物品栏" or "Fridge+Salt+Inv", data = "fridge_and_inv", hover = isCh and "检测冰箱、盐盒和物品栏" or "icebox + saltbox + inventory" },
        },
        default = "off",
    },
    {
        name = "recipe_select_behavior",
        label = isCh and "料理选中方式" or "Recipe Select",
        hover = isCh and "点击选中/取消选中，或鼠标悬浮选中+左击取消选中"
            or "Click to toggle, or hover to select + click to deselect",
        options = {
            { description = isCh and "点击选中" or "Click", data = "click" },
            { description = isCh and "悬浮选中" or "Hover", data = "hover" },
        },
        default = "click",
    },
    Subtitle("模组设备兼容", "Device Compat"),
    {
        name = "enable_hof_compat",
        label = "Heap of Foods",
        hover = isCh and "开启后，兼容Heap of Foods模组的酿酒桶(Wooden Keg)、泡菜罐(Preserves Jar)和便携酿酒桶(Portable Brewer)"
            or "Enable compatibility with Heap of Foods (Wooden Keg, Preserves Jar & Portable Brewer)",
        options = {
            { description = isCh and "开启" or "On", data = true },
            { description = isCh and "关闭" or "Off", data = false },
        },
        default = false,
    },
    {
        name = "enable_myth_compat",
        label = isCh and "神话书说" or "Myth Words Theme",
        hover = isCh and "开启后，兼容神话书说模组的炼丹炉烹饪设备"
            or "Compatible with Myth Words Theme (Alchemy Furnace)",
        options = {
            { description = isCh and "开启" or "On", data = true },
            { description = isCh and "关闭" or "Off", data = false },
        },
        default = false,
    },
    {
        name = "enable_xd_compat",
        label = isCh and "登仙" or "Deng Xian",
        hover = isCh and "开启后，兼容登仙模组的炼丹炉、星淬丹府烹饪设备"
            or "Compatible with Deng Xian (Alchemy Furnace & Xingcui Danfu)",
        options = {
            { description = isCh and "开启" or "On", data = true },
            { description = isCh and "关闭" or "Off", data = false },
        },
        default = false,
    },
    {
        name = "enable_lj_compat",
        label = isCh and "灵界" or "Ethereal Realm",
        hover = isCh and "开启后兼容灵界模组的炼丹炉：显示丹方与需求，可一键填充原料（不自动放异火、不自动开炉）"
            or "Compatible with Ethereal Realm (Alchemy Furnace): shows recipes and requirements, one-click ingredient fill (no flame, no auto-start)",
        options = {
            { description = isCh and "开启" or "On", data = true },
            { description = isCh and "关闭" or "Off", data = false },
        },
        default = false,
    },
    {
        name = "enable_water_compat",
        label = isCh and "饥荒：脱水" or "Don't Starve: Dehydrated",
        hover = isCh and "开启后，兼容饥荒：脱水模组的水壶/酿酒桶等烹饪设备"
            or "Compatible with Don't Starve: Dehydrated mod's kettle/brewery devices",
        options = {
            { description = isCh and "开启" or "On", data = true,
              hover = isCh and "残次品，不美观，仅能用" or "Rough product, not pretty, barely usable" },
            { description = isCh and "关闭" or "Off", data = false },
        },
        default = false,
    },
    Subtitle("其他", "Other"),
    {
        name = "enable_ui_drag",
        label = isCh and "UI拖拽" or "UI Drag",
        hover = isCh and "重置位置（本地控制台执行）：ResetCSPUiPos()\n联机时请先按Ctrl(Windows)/Control(Mac)切换为本地执行"
            or "Reset position (run in local console): ResetCSPUiPos()\nIn multiplayer, press Ctrl (Windows) / Control (Mac) to switch to local execution first",
        options = {
            { description = isCh and "关闭" or "Off", data = false },
            {
                description = isCh and "开启" or "On",
                data = true,
                hover = isCh and "检测到棱镜或能力勋章模组拖拽功能开启时，本功能自动关闭"
                    or "Auto-disabled when Prism or Functional Medal's container drag is on",
            },
        },
        default = true,
    },
    {
        name = "combo_calc_limit",
        label = isCh and "可做组合计算上限" or "Combo Calc Limit",
        hover = isCh and "「可做配方」视图会固定显示 20 组；此项控制每个料理最多计算多少组\n数值越大结果越完整，但计算更慢、占用内存更多"
            or "The craft view always shows 20 combos; this sets how many combos are computed per dish\nLarger = more complete but slower and heavier",
        options = {
            { description = "500", data = 500 },
            { description = "1000", data = 1000 },
            { description = "2000", data = 2000 },
            { description = "3000", data = 3000 },
            {
                description = isCh and "全量" or "Full",
                data = 0,
                hover = isCh and "不设上限，算完全部组合。食材种类多时可能长时间卡顿并占用大量内存，请谨慎选择"
                    or "No cap, compute every combo. May stutter for a long time and use lots of memory with many ingredients",
            },
        },
        default = 2000,
    },
    {
        name = "show_viewport_border",
        label = isCh and "显示视口边框" or "Show Viewport Border",
        hover = isCh and "在食谱上下限区域显示调试边框" or "Show debug border around recipe requirement area",
        options = {
            { description = isCh and "关闭" or "Off", data = false },
            { description = isCh and "开启" or "On", data = true },
        },
        default = false,
    },
    {
        name = "enable_debug_logging",
        label = isCh and "调试信息输出" or "Debug Logging",
        hover = isCh and "开启后，在服务器日志中输出食材扫描、料理匹配等调试信息，用于排查问题"
            or "Output debug info (ingredient scan, recipe matching) to server log for troubleshooting",
        options = {
            { description = isCh and "关闭" or "Off", data = false },
            { description = isCh and "开启" or "On", data = true },
        },
        default = false,
    },
}