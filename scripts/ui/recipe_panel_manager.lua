-- 面板管理器：管理所有已打开的 RecipePanel 实例，响应容器开关、外部容器变化通知
local RecipePanel = require("ui/recipe_panel")
local Config = require("config/config_manager")
local MemoryStore = require("auto_cook/recipe_memory")
local GetStackSize = require("utils/getstacksize")

local Manager = {
    _panels = {},                 -- container ent -> RecipePanel
    _cookbook_data = nil,
    _ext_container_listeners = {},
    _notify_debounce_task = nil,
}

function Manager.Setup(cookbook_data)
    Manager._cookbook_data = cookbook_data
end

function Manager.HasPanels()
    return next(Manager._panels) ~= nil
end

function Manager.GetPanel(container)
    return Manager._panels[container]
end

-- 包装烹饪按钮：烹饪开始且锅满时把当前食材存为配方记忆
-- 注意：rep:GetWidget() 返回共享表（cookpot 与 portablecookpot 共享），全局只能包装一次，
-- 否则叠加闭包污染共享配置。包装后通过 Manager._panels[ent] 查当前面板派发。
local function WrapCookButtonOnce(btn)
    if btn._csp_wrapped then return end
    btn._csp_wrapped = true
    local orig_fn = btn.fn
    btn._csp_orig_fn = orig_fn
    btn.fn = function(ent, ...)
        local panel = ent and Manager._panels[ent]
        if panel and ent.replica and ent.replica.container then
            local c = ent.replica.container
            local prefab_data = {}
            local has_empty_slot
            -- 只收集原料格：灵界炼丹炉第 5 格是异火燃料，写进记忆会污染配方
            local num_slots = c:GetNumSlots()
            local max_slots = panel._max_slots or num_slots
            if max_slots < num_slots then
                num_slots = max_slots
            end
            -- 灵界炼丹炉按数量配料、不要求填满原料格；其余设备仍要求放满全部槽位
            local need_full = ent.prefab ~= "lj_alchemy_furnace"
            for i = 1, num_slots do
                local item = c:GetItemInSlot(i)
                local p = item and item.prefab
                if p then
                    -- 堆叠设备（炼丹炉等）一格可能放多个，必须按实际堆叠数量记录，
                    -- 否则记忆回放时只会填 1 个
                    local stack = GetStackSize(item)
                    for _ = 1, stack do
                        table.insert(prefab_data, p)
                    end
                else
                    has_empty_slot = true
                    if need_full then
                        break
                    end
                end
            end
            if (not need_full and #prefab_data > 0) or (need_full and not has_empty_slot) then
                if panel._auto_cook_mode == "memory" and panel._pending_recipe_name then
                    if panel._auto_cook and panel._cooker_recipes and panel._cooker_recipes[panel._pending_recipe_name] then
                        panel._auto_cook:SaveRecipeMemory(panel._pending_recipe_name, prefab_data)
                    end
                end
                panel._pending_recipe_name = nil
            end
        end
        return orig_fn(ent, ...)
    end
end

function Manager.CreatePanel(hud, container, is_brewer)
    if Manager._panels[container] ~= nil then
        return Manager._panels[container]
    end

    local containerwidget = hud.controls ~= nil
            and hud.controls.containers ~= nil
            and hud.controls.containers[container]
    if containerwidget == nil then
        return nil
    end

    local parent = containerwidget:GetParent()
    if parent == nil then
        return nil
    end

    local enable_backpack = Config.enable_backpack_check
	local auto_cook_source = Config.enable_auto_cook
	local auto_cook_mode = Config.auto_cook_mode
	local select_mode = Config.recipe_select_behavior
	local panel_prefs = MemoryStore.GetOrCreatePanelPrefs()

	-- 两种模式的搜索范围都由配置页的「自动做饭搜索范围」决定
	local range_init = nil
	if auto_cook_source ~= "off" then
		range_init = Config.auto_cook_range
	end

	local panel = RecipePanel(Manager._cookbook_data, { strings = STRINGS, tuning = TUNING }, hud.owner, enable_backpack, auto_cook_source, auto_cook_mode, range_init, panel_prefs, select_mode)
    parent:AddChild(panel)
    local pos = containerwidget:GetPosition()
    panel:SetPosition(pos.x + 100, pos.y)
    panel:SetCooker(container.prefab, is_brewer)
    -- 面板上的「关闭」按钮：只销毁本面板，容器界面保持打开（炼丹炉会挡住容器一格）
    panel._on_request_close = function()
        Manager.DestroyPanel(container)
    end
    panel:SetCookerCapacity(container)
    panel:StartMonitor(container)

    if auto_cook_source ~= "off" and panel._auto_cook and panel._auto_cook_mode == "memory" then
        local active_name = MemoryStore.GetActiveRecipe()
        if active_name then
            panel._auto_cook:SwitchToRecipe(active_name)
            panel:ScrollToRecipe(active_name)
        end

        panel._on_dish_click = function(recipe_name)
            panel._pending_recipe_name = recipe_name
            if recipe_name and panel._cooker_recipes and panel._cooker_recipes[recipe_name] then
                panel:SetAutoCookEnabled(true)
                MemoryStore.SetActiveRecipe(recipe_name)
                MemoryStore.Save()
                panel._auto_cook:SwitchToRecipe(recipe_name)
            else
                panel:SetAutoCookEnabled(false)
                panel._auto_cook._memory = nil
                panel._auto_cook._active_recipe = nil
                if panel._pot_bar then
                    panel._pot_bar:UpdateSlots(nil)
                end
                panel._auto_cook:_UpdatePotBarLabel()
            end
        end
    end

    local rep = container.replica and container.replica.container
    local btn = rep and rep:GetWidget() and rep:GetWidget().buttoninfo
    if btn and btn.fn then
        if auto_cook_source ~= "off" then
            panel._auto_cook:SetStewerFn(container.prefab, btn._csp_orig_fn or btn.fn)
        end
        WrapCookButtonOnce(btn)
    end

    Manager._panels[container] = panel

    -- 容器被拆/被砸时不会走 CloseContainer，靠 onremove 兜底回收，否则 _panels 会一直钉住已销毁的容器
    if not container._csp_panel_cleanup then
        container._csp_panel_cleanup = true
        container:ListenForEvent("onremove", function()
            Manager.DestroyPanel(container)
        end)
    end

    return panel
end

function Manager.DestroyPanel(container)
    local panel = Manager._panels[container]
    if panel ~= nil then
        panel:StopMonitor()
        panel._pending_recipe_name = nil
        panel:Kill()
        Manager._panels[container] = nil
        MemoryStore.Save()
        return true
    end
    return false
end

-- 强制刷新所有面板：清空图鉴列表与可做检测缓存，按最新数据重渲染（环境变化后无需重开锅）
function Manager.ForceRefreshPanels()
    for _, panel in pairs(Manager._panels) do
        if panel then
            panel._cached_raw_key = nil
            panel._cached_raw = nil
            panel._cached_bag_counts = nil
            panel._backpack_recipes = nil
            if panel.MarkBackpackDirty then panel:MarkBackpackDirty() end
            if panel.RefreshDisplay then panel:RefreshDisplay() end
        end
    end
end

-- 让所有面板标记背包脏并重渲染
local function _RefreshAllPanels()
    for _, panel in pairs(Manager._panels) do
        if panel.MarkBackpackDirty then
            panel:MarkBackpackDirty()
            panel:RefreshDisplay()
        end
    end
end

-- 外部容器内容变化时通知所有面板刷新「可做」检测（防抖）
function Manager.NotifyAll()
    -- 防抖任务挂在 ThePlayer 上；换世界后旧任务随旧玩家消失，句柄要按玩家失效，否则永远不再刷新
    if Manager._notify_debounce_task and Manager._notify_debounce_player == ThePlayer then return end
    Manager._notify_debounce_task = nil
    if not ThePlayer then
        _RefreshAllPanels()
        return
    end
    Manager._notify_debounce_player = ThePlayer
    Manager._notify_debounce_task = ThePlayer:DoTaskInTime(0.15, function()
        Manager._notify_debounce_task = nil
        Manager._notify_debounce_player = nil
        _RefreshAllPanels()
    end)
end

function Manager.BindExtContainer(container)
    if not container or not container.prefab then return end
    if Manager._ext_container_listeners[container] then return end

    local cb = function()
        Manager.NotifyAll()
    end

    -- 容器被销毁时把模块表里的条目清掉（实体自身的监听会随实体一起被清）
    -- onremove 闭包要存下来，Unbind 时才能移除，否则反复开关同一容器会不断叠加监听
    local on_remove
    on_remove = function()
        container:RemoveEventCallback("itemget", cb)
        container:RemoveEventCallback("itemlose", cb)
        container:RemoveEventCallback("onremove", on_remove)
        Manager._ext_container_listeners[container] = nil
    end

    container:ListenForEvent("itemget", cb)
    container:ListenForEvent("itemlose", cb)
    container:ListenForEvent("onremove", on_remove)

    Manager._ext_container_listeners[container] = { cb = cb, on_remove = on_remove }
end

function Manager.UnbindExtContainer(container)
    local entry = Manager._ext_container_listeners[container]
    if not entry then return end
    container:RemoveEventCallback("itemget", entry.cb)
    container:RemoveEventCallback("itemlose", entry.cb)
    container:RemoveEventCallback("onremove", entry.on_remove)
    Manager._ext_container_listeners[container] = nil
end

-- 清空全部配方记忆（数据 + 各面板会话状态）
function Manager.ClearAllAutoCookMemory()
    MemoryStore.Clear()
    if ThePlayer and ThePlayer.HUD then
        for _, panel in pairs(Manager._panels) do
            if panel and panel._auto_cook then
                panel._pending_recipe_name = nil
                panel._auto_cook:ClearMemory()
            end
        end
    end
end

return Manager
