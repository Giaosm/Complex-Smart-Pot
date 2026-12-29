local Widget         = require("widgets/widget")
local RecipePopup    = require("ui/recipe_popup")
local MemoryPager    = require("ui/memory_pager")
local SlotOverlay    = require("ui/memory_slot_overlay")
local DishIcon       = require("ui/selected_dish_icon")
local CategoryButtons = require("ui/category_buttons")
local SortButtons    = require("ui/sort_buttons")
local RecipeList     = require("ui/recipe_list")
local L              = require("ui/panel_layout")
local Favorites      = require("data/favorites_store")
local InstallMatch     = require("ui/recipe_panel_match")
local InstallContainer = require("ui/recipe_panel_container")
local InstallCombo     = require("ui/recipe_panel_combo")

local cooking = require("cooking")

local AutoCook = nil

local function GetAutoCook()
    if not AutoCook then
        AutoCook = require("auto_cook/auto_cook_controller")
    end
    return AutoCook
end

local CATEGORIES = {
    { id = "all",        label = STRINGS.CSP.CATEGORY_ALL },
    { id = "cookpot",    label = STRINGS.CSP.CATEGORY_COOKPOT },
    { id = "device",     label = STRINGS.CSP.CATEGORY_DEVICE },
    { id = "mod",        label = STRINGS.CSP.CATEGORY_MOD },
    { id = "favorite",   label = STRINGS.CSP.CATEGORY_FAVORITE },
}

local SORT_STATE_NONE = SortButtons.STATE_NONE
local SORT_STATE_DESC = SortButtons.STATE_DESC

local RecipePanel = Class(Widget, function(self, cookbook_data, env, player_inst, backpack_check_mode, auto_cook_source, auto_cook_mode, range_init, prefs, select_mode)
    Widget._ctor(self, "RecipePanel")

    self.data = cookbook_data
    self._S = env.strings
    self._T = env.tuning
    self._player_inst = player_inst
    self._backpack_check_mode = backpack_check_mode or "off"
    self._auto_cook_source = auto_cook_source or "off"
    self._enable_auto_cook = self._auto_cook_source ~= "off"
    self._auto_cook_mode = auto_cook_mode or "normal"
    self._prefs = prefs or {}
    self._select_mode = select_mode or "click"

    self._cooker = nil
    self._cooker_recipes = nil
    self._is_brewer = false
    self._brewing_ingredients = nil
    self._brewer_recipes = nil
    self._max_slots = 4
    self._use_quantity_matching = false

    self._favorites_visible = Favorites.Count() > 0

    self._category  = self._prefs.category  or "all"
    if self._category == "craftable" and self._backpack_check_mode == "off" then
        self._category = "all"
    end
    if self._category == "mod" and not next(self.data.categories["mod"] or {}) then
        self._category = "all"
    end
    if self._category == "buff" then
        self._category = "all"
    end
    if self._category == "favorite" and not self._favorites_visible then
        self._category = "all"
    end
    self._sort_id   = self._prefs.sort_id   or nil
    self._sort_state = self._prefs.sort_state or SORT_STATE_NONE

    self._matching_recipes = nil
    self._possible_recipes = nil
    self._backpack_recipes = nil
    self._highlighted_recipes = nil
    self._slot_data = {}
    self._cached_pot_counts = nil
    self._cached_fixed_counts = nil
    self._last_pot_counts = nil
    self._cached_env_fingerprint = nil
    self._slot_debounce_task = nil
    self._active_popup_data = nil
    self._backpack_dirty = false
    self._scroll_to_prefab = nil
    self._cached_device_ingredients = nil
    self._cached_bag_counts = nil
    self._cached_bag_counts_raw = nil
    self._cached_sorted_defs = nil
    self._match_task = nil
    self._match_pending = false
    self._match_step_scheduled = false
    self._preserve_scroll = false
    self._last_backpack_partial = nil
    self._match_task_cache_info = nil
    self._last_partial_refresh = nil
    self._partial_refresh_scheduled = false
    self._dish_combo_task = nil
    self._dish_combo_step_scheduled = false
    self._dish_combo_rows_task = nil
    self._dish_combo_rows_count = -1
    self._dish_combo_rows = nil

	if self._enable_auto_cook then
        self._auto_cook = GetAutoCook()(self, range_init, self._auto_cook_source)
        if self._auto_cook_mode == "memory" then
            self._on_right_click = function(prefab)
                self._auto_cook:QuickCook(prefab)
            end
        end
    end

    self:SetScale(2 / 3, 2 / 3, 2 / 3)

    self.btn_root = self:AddChild(Widget("btn_root"))

    self.scroll_list = self:AddChild(RecipeList.Create(self))
    self.scroll_list:SetPosition(L.LIST_X + L.LIST_SHIFT_X, 0)

    self._calc_hint = nil

    self._recipe_popup = self:AddChild(RecipePopup(self._prefs, function(recipe_item)
        return self:GetCraftableCombinations(recipe_item)
    end, function(recipe_name, ingredients, multi_pot)
        if not self._auto_cook then return end
        if self._lj_mode and multi_pot then return end
        if self._auto_cook_mode == "memory" then
            self._auto_cook:QuickCookWithIngredients(recipe_name, ingredients)
        else
            self._auto_cook:CookWithIngredients(recipe_name, ingredients, multi_pot)
        end
    end, function()
        self:_OnFavoriteChanged()
    end, self._player_inst))
    self._recipe_popup:SetPosition(L.POPUP_X + L.LIST_SHIFT_X, 0)

    self:RefreshDisplay()
end)

function RecipePanel:MakeButtons()
    local entries = {}
    if self._enable_auto_cook and self._auto_cook_mode == "memory" and not self._lj_mode then
        table.insert(entries, { kind = "auto", label = STRINGS.CSP.BTN_AUTO_COOK })
    end
    for _, cfg in ipairs(CATEGORIES) do
        local has_content = (cfg.id ~= "mod" or next(self.data.categories["mod"] or {}) ~= nil)
            and (cfg.id ~= "favorite" or self._favorites_visible)
        if has_content then
            table.insert(entries, { kind = "cat", id = cfg.id, label = cfg.label })
        end
    end
    if self._backpack_check_mode ~= "off" then
        table.insert(entries, { kind = "cat", id = "craftable", label = STRINGS.CSP.CATEGORY_CRAFTABLE })
    end
    if self._lj_mode then
        table.insert(entries, { kind = "close", label = STRINGS.CSP.BTN_CLOSE })
    end

    local total = #entries + #SortButtons.SORTERS
    local start_y = (L.BTN_H + L.BTN_GAP) * (total - 1) / 2

    self._cat_buttons = self.btn_root:AddChild(CategoryButtons({
        entries = entries,
        current = self._category,
        start_y = start_y,
        on_select = function(id)
            self._category = id
            self._prefs.category = id
            self._cat_buttons:SetCurrent(id)
            self.scroll_list:ResetScroll()
            self:RefreshDisplay()
        end,
        on_auto_cook = function()
            self._auto_cook:Execute()
        end,
        on_close = function()
            self:RequestClose()
        end,
    }))

    self.btn_root:AddChild(SortButtons({
        current_id = self._sort_id,
        current_state = self._sort_state,
        start_y = start_y - #entries * (L.BTN_H + L.BTN_GAP),
        on_change = function(id, state)
            self._sort_id = id
            self._sort_state = state
            self._prefs.sort_id = id
            self._prefs.sort_state = state
            self.scroll_list:ResetScroll()
            self:RefreshDisplay()
        end,
    }))
end

function RecipePanel:RequestClose()
    if self._on_request_close then
        self._on_request_close()
    end
end

function RecipePanel:_OnFavoriteChanged()
    local has_any = Favorites.Count() > 0
    if has_any ~= self._favorites_visible then
        self._favorites_visible = has_any
        if not has_any and self._category == "favorite" then
            self._category = "all"
            self._prefs.category = "all"
        end
        self.btn_root:KillAllChildren()
        self:MakeButtons()
    end
    self:RefreshDisplay()
end

function RecipePanel:_BuildRawList()
    if self._category == "all" or self._category == "favorite" or self._category == "craftable" then
        return self.data.all
    end
    if self._category == "cookpot" then
        local raw = {}
        local seen = {}
        local function add(cat)
            for _, v in ipairs(self.data.categories[cat] or {}) do
                if not seen[v.prefab] and v.is_vanilla then
                    seen[v.prefab] = true
                    table.insert(raw, v)
                end
            end
        end
        add("cookpot")
        add("portablecookpot")
        return raw
    end
    if self._category == "device" then
        local raw = {}
        local seen = {}
        if self._cooker_recipes then
            for _, v in ipairs(self.data.all) do
                if self._cooker_recipes[v.prefab] and not seen[v.prefab]
                    and (not v.device or v.device == self._cooker) then
                    seen[v.prefab] = true
                    table.insert(raw, v)
                end
            end
        end
        return raw
    end
    return self.data.categories[self._category] or {}
end

function RecipePanel:RefreshDisplay()
    if self._backpack_dirty then
        self:_RefreshBackpackRecipes()
    end

    local cache_key = self._category
    if self._category == "device" then
        cache_key = cache_key .. (self._cooker and ("_" .. self._cooker) or "")
    end
    if self._cached_raw_key ~= cache_key then
        self._cached_raw_key = cache_key
        self._cached_raw = self:_BuildRawList()
    end
    local raw = self._cached_raw

    local items = {}
    local is_favorite = self._category == "favorite"
    local is_craftable = self._category == "craftable"
    local filter = self._matching_recipes or self._possible_recipes

    local show_all_devices = self._category == "all"
        or self._category == "mod"
        or self._category == "favorite"
    if show_all_devices then
        local best = {}
        local order = {}
        for _, v in ipairs(raw) do
            local cur = best[v.prefab]
            if cur == nil then
                best[v.prefab] = v
                table.insert(order, v.prefab)
            elseif cur.device ~= self._cooker and v.device == self._cooker then
                best[v.prefab] = v
            end
        end
        local deduped = {}
        for _, prefab in ipairs(order) do
            table.insert(deduped, best[prefab])
        end
        raw = deduped
    end

    local seen = {}
    for _, v in ipairs(raw) do
        local valid = true
        if not show_all_devices and v.device and v.device ~= self._cooker then
            valid = false
        end
        if valid and is_favorite and not Favorites.IsFavorite(v.prefab) then
            valid = false
        end
        if valid and is_craftable then
            local has_backpack = self._backpack_recipes ~= nil
                and self._backpack_recipes[v.prefab]
            if not has_backpack then
                valid = false
            end
        end
        if valid and not is_craftable and filter and not filter[v.prefab] then
            valid = false
        end
        if valid and is_craftable then
            if seen[v.prefab] then
                valid = false
            else
                seen[v.prefab] = true
            end
        end
        if valid then
            table.insert(items, v)
        end
    end

    if self._sort_id ~= nil and self._sort_state ~= SORT_STATE_NONE then
        local field = nil
        for _, s in ipairs(SortButtons.SORTERS) do
            if s.id == self._sort_id then
                field = s.field
                break
            end
        end
        if field ~= nil then
            local is_desc = self._sort_state == SORT_STATE_DESC
            table.sort(items, function(a, b)
                local va = a[field] or 0
                local vb = b[field] or 0
                if va ~= vb then
                    if is_desc then return va > vb else return va < vb end
                end
                return a.defaultsorthash < b.defaultsorthash
            end)
        end
    elseif self._pot_prefabs and #self._pot_prefabs > 0 then
        local scores = {}
        for _, v in ipairs(items) do
            scores[v.prefab] = self.data:GetRecipeMatchScore(v.recipe_requirements, self._pot_prefabs, self._brewing_ingredients)
        end
        table.sort(items, function(a, b)
            local sa = scores[a.prefab] or 0
            local sb = scores[b.prefab] or 0
            if sa ~= sb then
                return sa > sb
            end
            return a.defaultsorthash < b.defaultsorthash
        end)
    end

    self.scroll_list:SetItemsData(items)

    if self._scroll_to_prefab then
        local target = self._scroll_to_prefab
        self._scroll_to_prefab = nil
        for i, v in ipairs(items) do
            if v.prefab == target then
                local max_row = math.max(1, #items - L.VISIBLE_ROWS + 1)
                local target_row = math.clamp(i - math.floor(L.VISIBLE_ROWS / 2), 1, max_row)
                self.scroll_list:ScrollToScrollPos(target_row)
                break
            end
        end
    elseif not self._active_popup_data and not self._preserve_scroll then
        self.scroll_list:ScrollToScrollPos(1)
    end

    if self._active_popup_data then
        local still_visible
        local current_idx
        local data_changed = false
        for i, v in ipairs(items) do
            if v.prefab == self._active_popup_data.prefab then
                still_visible = true
                current_idx = i
                if v ~= self._active_popup_data then
                    self._active_popup_data = v
                    data_changed = true
                end
                break
            end
        end
        if still_visible then
            if not self._recipe_popup:IsVisible() or data_changed then
                self._recipe_popup:ShowForRecipe(self._active_popup_data, self._S, self._T)
            elseif self._recipe_popup._showing_craft then
                self._recipe_popup:_UpdateCraftView()
            end
            local max_row = math.max(1, #items - L.VISIBLE_ROWS + 1)
            local target_row = math.clamp(current_idx - math.floor(L.VISIBLE_ROWS / 2), 1, max_row)
            self.scroll_list:ScrollToScrollPos(target_row)
        else
            self._recipe_popup:Hide()
        end
    end

    self:_UpdateCalcHint()
end

function RecipePanel:SetAutoCookEnabled(enabled)
    if not self._cat_buttons then return end
    self._cat_buttons:SetAutoCookEnabled(enabled)
end

function RecipePanel:ScrollToRecipe(prefab)
    self._scroll_to_prefab = prefab
    self:RefreshDisplay()
end

function RecipePanel:SetCookerCapacity(container, containerwidget)
    if container and container.replica and container.replica.container then
        local rep = container.replica.container

        local num_slots = 4
        if rep.GetNumSlots then
            num_slots = rep:GetNumSlots()
        elseif rep.GetWidget then
            local widget = rep:GetWidget()
            if widget then
                num_slots = widget.numslots or (widget.slotpos and #widget.slotpos) or 4
            end
        end
        self._max_slots = num_slots
        if container.prefab == "lj_alchemy_furnace" then
            self._max_slots = 4
        end
    else
        self._max_slots = 4
    end

    self._use_quantity_matching = false
    if self._cooker_recipes then
        for _, recipe_def in pairs(self._cooker_recipes) do
            if recipe_def.recipe then
                for _, count in pairs(recipe_def.recipe) do
                    if count > self._max_slots then
                        self._use_quantity_matching = true
                        break
                    end
                end
            end
            if self._use_quantity_matching then break end
            if recipe_def.alternative_recipe then
                for _, alt_group in pairs(recipe_def.alternative_recipe) do
                    for _, count in pairs(alt_group) do
                        if count > self._max_slots then
                            self._use_quantity_matching = true
                            break
                        end
                    end
                    if self._use_quantity_matching then break end
                end
            end
            if self._use_quantity_matching then break end
        end
    end

    self:_EnsureMemoryUI(containerwidget)
    self:_EnsureDishIcon(containerwidget)
end

function RecipePanel:_EnsureMemoryUI(cw)
    if not self._enable_auto_cook or self._auto_cook_mode ~= "memory" then return end
    if cw ~= nil then self._container_widget = cw end
    cw = self._container_widget
    if cw == nil or self._slot_overlay ~= nil then return end
    if #(cw.inv or {}) == 0 then return end

    self._memory_pager = cw:AddChild(MemoryPager(function()
        if self._pending_recipe_name then
            local idx = self._auto_cook:GetCurrentSlotIndex(self._pending_recipe_name)
            self._auto_cook:SwitchToRecipeSlot(self._pending_recipe_name, idx - 1)
        end
    end, function()
        if self._pending_recipe_name then
            local idx = self._auto_cook:GetCurrentSlotIndex(self._pending_recipe_name)
            self._auto_cook:SwitchToRecipeSlot(self._pending_recipe_name, idx + 1)
        end
    end))

    self._memory_pager:SetPosition(0, self:_PagerY(cw))

    self._slot_overlay = SlotOverlay.New(cw)

    self:_EnsureDishIcon(cw)
end

function RecipePanel:_SlotTopY(cw)
    local top = 0
    for _, slot in ipairs(cw.inv or {}) do
        local y = slot:GetPosition().y
        if y > top then top = y end
    end
    return top
end

function RecipePanel:_PagerY(cw)
    return self:_SlotTopY(cw) + 52
end

function RecipePanel:_DishIconY(cw)
    return self:_SlotTopY(cw) + 52 + MemoryPager.HEIGHT / 2 + 6 + DishIcon.SIZE / 2
end

function RecipePanel:_EnsureDishIcon(cw)
    if not self._enable_auto_cook then return end
    if cw ~= nil then self._container_widget = cw end
    cw = self._container_widget
    if cw == nil or self._selected_dish_icon ~= nil then return end
    if #(cw.inv or {}) == 0 then return end

    self._selected_dish_icon = cw:AddChild(DishIcon())
    self._selected_dish_icon:SetPosition(0, self:_DishIconY(cw))
    self:RefreshDishIcon()
end

function RecipePanel:RefreshDishIcon()
    if not self._selected_dish_icon then return end
    local prefab = self._pending_recipe_name
    if prefab == nil and self._active_popup_data ~= nil then
        prefab = self._active_popup_data.prefab
    end
    self._selected_dish_icon:SetDish(prefab)
end

function RecipePanel:SetPendingRecipe(prefab)
    self._pending_recipe_name = prefab
    self:RefreshDishIcon()
end

function RecipePanel:UpdateMemoryPreview(ingredients, use_quantity, slot_index)
    self._preview_ingredients = ingredients
    self._preview_use_quantity = use_quantity
    self._preview_slot_index = slot_index
    self:RefreshMemoryOverlay()
end

function RecipePanel:RefreshMemoryOverlay()
    if self._slot_overlay == nil then
        self:_EnsureMemoryUI(nil)
        if self._slot_overlay == nil then return end
    end

    local quantity_mode = self._preview_use_quantity
    if quantity_mode == nil then
        quantity_mode = self._use_quantity_matching
    end

    local ingredients = nil
    local recipe = self._pending_recipe_name
    local auto = self._auto_cook
    if recipe and auto and self._preview_ingredients and self._preview_slot_index then
        local slot_data = auto:GetRecipeMemorySlot(recipe)
        if slot_data
            and slot_data.ingredients == self._preview_ingredients
            and self._preview_slot_index == auto:GetCurrentSlotIndex(recipe) then
            ingredients = self._preview_ingredients
        end
    end

    self._slot_overlay:Update(ingredients, quantity_mode)
end

function RecipePanel:SetMemoryLabel(text)
    if self._memory_pager then
        self._memory_pager:SetLabel(text)
    end
end

function RecipePanel:DestroyMemoryUI()
    if self._slot_overlay then
        self._slot_overlay:Destroy()
        self._slot_overlay = nil
    end
    if self._memory_pager then
        self._memory_pager:Kill()
        self._memory_pager = nil
    end
    if self._selected_dish_icon then
        self._selected_dish_icon:Kill()
        self._selected_dish_icon = nil
    end
end

function RecipePanel:SetCooker(cooker_prefab, is_brewer)
    self._cooker = cooker_prefab
    self._is_brewer = is_brewer == true
    self._cached_bag_counts = nil
    self._cached_bag_counts_raw = nil

    self._lj_mode = nil

    if self._is_brewer then
        self._max_slots = 3
        local hof_brewing = _G.package.loaded["hof_brewing"]
        if hof_brewing then
            self._brewing_ingredients = hof_brewing.brewingredients
            self._brewer_recipes = (hof_brewing.recipes or {})[cooker_prefab] or {}
            self._cooker_recipes = self._brewer_recipes
            self._cached_device_ingredients = self._brewing_ingredients
        else
            self._brewing_ingredients = nil
            self._brewer_recipes = {}
            self._cooker_recipes = {}
            self._cached_device_ingredients = nil
        end
    else
        self._max_slots = 4
        self._brewing_ingredients = nil
        self._brewer_recipes = nil
        if cooker_prefab ~= nil then
            self._cooker_recipes = cooking.recipes[cooker_prefab] or {}
            if cooker_prefab == "lj_alchemy_furnace" then
                self._lj_mode = true
                self.data:EnsureCollected(cooker_prefab)
                self._cooker_recipes = self.data:GetLjRecipeMap()
                self._max_slots = 4
                self._lj_ingredients = {}
                for _, recipe_def in pairs(self._cooker_recipes) do
                    for ingredient in pairs(recipe_def.recipe or {}) do
                        self._lj_ingredients[ingredient] = true
                    end
                    if recipe_def.alternative_recipe then
                        for _, alt_group in ipairs(recipe_def.alternative_recipe) do
                            for ingredient in pairs(alt_group) do
                                self._lj_ingredients[ingredient] = true
                            end
                        end
                    end
                end
                self._cached_device_ingredients = self._lj_ingredients
            elseif cooker_prefab == "alchmy_fur" then
                if next(self._cooker_recipes) == nil and TUNING and TUNING.MYTH_PILL_RECIPES then
                    self._cooker_recipes = TUNING.MYTH_PILL_RECIPES
                end
                self.data:EnsureCollected("alchmy_fur")
                self._myth_ingredients = {}
                for _, recipe_def in pairs(self._cooker_recipes) do
                    if recipe_def.recipe then
                        for ingredient, _ in pairs(recipe_def.recipe) do
                            self._myth_ingredients[ingredient] = true
                        end
                    end
                end
                self._cached_device_ingredients = self._myth_ingredients
            elseif cooker_prefab == "xd_liandanlu" or cooker_prefab == "xd_xcdf" then
                if next(self._cooker_recipes) == nil and TUNING and TUNING.XD_PILL_RECIPES then
                    self._cooker_recipes = TUNING.XD_PILL_RECIPES[cooker_prefab] or {}
                end
                self.data:EnsureCollected(cooker_prefab)
                self._xd_ingredients = {}
                for _, recipe_def in pairs(self._cooker_recipes) do
                    if recipe_def.recipe then
                        for ingredient, _ in pairs(recipe_def.recipe) do
                            self._xd_ingredients[ingredient] = true
                        end
                    end
                    if recipe_def.alternative_recipe then
                        for _, alt_group in pairs(recipe_def.alternative_recipe) do
                            for ingredient, _ in pairs(alt_group) do
                                self._xd_ingredients[ingredient] = true
                            end
                        end
                    end
                end
                self._cached_device_ingredients = self._xd_ingredients
            else
                self._myth_ingredients = nil
                self._lj_ingredients = nil
                self._cached_device_ingredients = {}
                for k, v in pairs(cooking.ingredients) do
                    self._cached_device_ingredients[k] = v
                end
                for alias, _ in pairs(self.data:GetIngredientAliases()) do
                    self._cached_device_ingredients[alias] = true
                end
            end
        else
            self._cooker_recipes = nil
            self._myth_ingredients = nil
            self._lj_ingredients = nil
            self._cached_device_ingredients = nil
        end
    end
    self._cached_sorted_defs = nil
    if self._cooker_recipes then
        local sorted = {}
        for prefab, def in pairs(self._cooker_recipes) do
            table.insert(sorted, { prefab = prefab, def = def })
        end
        table.sort(sorted, function(a, b)
            local pa = a.def.priority or 0
            local pb = b.def.priority or 0
            if pa ~= pb then return pa > pb end
            return a.prefab < b.prefab
        end)
        self._cached_sorted_defs = sorted
    end
    self.btn_root:KillAllChildren()
    self:MakeButtons()

    self._cached_raw_key = nil
    self:RefreshDisplay()
end

InstallMatch(RecipePanel)
InstallContainer(RecipePanel)
InstallCombo(RecipePanel)

return RecipePanel
