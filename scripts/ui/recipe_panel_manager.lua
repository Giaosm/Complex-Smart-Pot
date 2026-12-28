local RecipePanel = require("ui/recipe_panel")
local Config = require("config/config_manager")
local MemoryStore = require("auto_cook/recipe_memory")
local GetStackSize = require("utils/getstacksize")

local Manager = {
    _panels = {},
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
            local num_slots = c:GetNumSlots()
            local max_slots = panel._max_slots or num_slots
            if max_slots < num_slots then
                num_slots = max_slots
            end
            local need_full = ent.prefab ~= "lj_alchemy_furnace"
            for i = 1, num_slots do
                local item = c:GetItemInSlot(i)
                local p = item and item.prefab
                if p then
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
                panel:SetPendingRecipe(nil)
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

    local cscale = containerwidget.inst.UITransform:GetScale()

    local enable_backpack = Config.enable_backpack_check
	local auto_cook_source = Config.enable_auto_cook
	local auto_cook_mode = Config.auto_cook_mode
	local select_mode = Config.recipe_select_behavior
	local panel_prefs = MemoryStore.GetOrCreatePanelPrefs()

	local range_init = nil
	if auto_cook_source ~= "off" then
		range_init = Config.auto_cook_range
	end

	local panel = RecipePanel(Manager._cookbook_data, { strings = STRINGS, tuning = TUNING }, hud.owner, enable_backpack, auto_cook_source, auto_cook_mode, range_init, panel_prefs, select_mode)
    local pscale = panel:GetScale().x / cscale
    containerwidget:AddChild(panel)
    panel:SetScale(pscale, pscale, pscale)
    panel:SetPosition(100 / cscale, 0)
    panel:SetCooker(container.prefab, is_brewer)
    panel._on_request_close = function()
        Manager.DestroyPanel(container)
    end
    panel:SetCookerCapacity(container, containerwidget)
    panel:StartMonitor(container)

    if auto_cook_source ~= "off" and panel._auto_cook and panel._auto_cook_mode == "memory" then
        local active_name = MemoryStore.GetActiveRecipe()
        if active_name then
            panel._auto_cook:SwitchToRecipe(active_name)
            panel:ScrollToRecipe(active_name)
        end

        panel._on_dish_click = function(recipe_name)
            panel:SetPendingRecipe(recipe_name)
            if recipe_name and panel._cooker_recipes and panel._cooker_recipes[recipe_name] then
                panel:SetAutoCookEnabled(true)
                MemoryStore.SetActiveRecipe(recipe_name)
                MemoryStore.Save()
                panel._auto_cook:SwitchToRecipe(recipe_name)
            else
                panel:SetAutoCookEnabled(false)
                panel._auto_cook._memory = nil
                panel._auto_cook._active_recipe = nil
                panel:UpdateMemoryPreview(nil)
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
        panel:SetPendingRecipe(nil)
        panel:DestroyMemoryUI()
        panel:Kill()
        Manager._panels[container] = nil
        MemoryStore.Save()
        return true
    end
    return false
end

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

local function _RefreshAllPanels()
    for _, panel in pairs(Manager._panels) do
        if panel.MarkBackpackDirty then
            panel:MarkBackpackDirty()
            panel:RefreshDisplay()
        end
    end
end

function Manager.NotifyAll()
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

function Manager.ClearAllAutoCookMemory()
    MemoryStore.Clear()
    if ThePlayer and ThePlayer.HUD then
        for _, panel in pairs(Manager._panels) do
            if panel and panel._auto_cook then
                panel:SetPendingRecipe(nil)
                panel._auto_cook:ClearMemory()
            end
        end
    end
end

return Manager
