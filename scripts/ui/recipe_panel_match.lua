local Scanner = require("inventory/inventory_scanner")
local Logger = require("debug/logger")
local FollowText = require("widgets/followtext")
local Set = require("utils/set_util")

return function(RecipePanel)
local function FinishMatchLog(self, bag_counts)
    self:_FilterByPossibleRecipes()
    self._backpack_dirty = false
    if Logger.IsEnabled() then
        local elapsed = self._t_match_start and (os.clock() - self._t_match_start) * 1000 or 0
        Logger.Logf("[智能锅] 扫描+匹配总耗时 %.1fms", elapsed)
        Logger.LogWorldContext()
        Logger.LogScanResult(self._max_slots, self._use_quantity_matching, self._backpack_check_mode, bag_counts)
        Logger.LogMatchResult(self._backpack_recipes)
        self._t_match_start = nil
    end
    if self.data.LogCacheStats then self.data:LogCacheStats() end
end

function RecipePanel:_CountOccupiedSlots()
    local occupied = 0
    for slot_idx in pairs(self._slot_data) do
        if slot_idx <= self._max_slots then
            occupied = occupied + 1
        end
    end
    return occupied
end

function RecipePanel:_CalcMaxPerType(occupied_slots)
    local free_slots = self._max_slots - occupied_slots
    if not self._use_quantity_matching then
        return free_slots
    end
    local max_needed = 0
    for _, recipe_def in pairs(self._cooker_recipes or {}) do
        if recipe_def.recipe then
            for _, count in pairs(recipe_def.recipe) do
                max_needed = math.max(max_needed, count)
            end
        end
        if recipe_def.alternative_recipe then
            for _, alt_group in pairs(recipe_def.alternative_recipe) do
                for _, count in pairs(alt_group) do
                    max_needed = math.max(max_needed, count)
                end
            end
        end
    end
    return math.max(max_needed, free_slots)
end

function RecipePanel:_BuildFixedCounts()
    local fixed_counts = {}
    for slot_idx, prefab in pairs(self._slot_data) do
        if slot_idx <= self._max_slots then
            fixed_counts[prefab] = (fixed_counts[prefab] or 0) + 1
        end
    end
    return fixed_counts
end

function RecipePanel:_IsBackpackStateSame(bag_counts, pot_counts)
    local cached = self._cached_bag_counts
    if not cached then return false end
    for k, v in pairs(bag_counts) do
        if cached[k] ~= v then return false end
    end
    for k in pairs(cached) do
        if bag_counts[k] == nil then return false end
    end

    local last = self._last_pot_counts
    local last_empty = (last == nil) or (next(last) == nil)
    local cur_empty = (next(pot_counts) == nil)
    if last_empty ~= cur_empty then return false end
    if not cur_empty then
        for k, v in pairs(pot_counts) do
            if last[k] ~= v then return false end
        end
        for k in pairs(last) do
            if pot_counts[k] == nil then return false end
        end
    end

    return self._cached_env_fingerprint == Logger.GetEnvFingerprintForDim("season+moon")
end

function RecipePanel:_MatchBackpackOrUseCache(bag_counts, fixed_counts, pot_counts)
    if not self.data:ShouldUseMatchTask(bag_counts, fixed_counts, self._max_slots, self._use_quantity_matching) then
        self._backpack_recipes = self.data:GetMatchingRecipesFromCounts(
            self._cooker, bag_counts, fixed_counts, self._cooker_recipes,
            self._max_slots, self._brewing_ingredients, pot_counts, self._use_quantity_matching
        )
        return
    end

    local key_bag = self._cached_bag_counts_raw or bag_counts
    local map_entry = self.data:GetCachedCombosMap(
        key_bag, fixed_counts, pot_counts, self._cooker_recipes,
        self._max_slots, self._use_quantity_matching
    )
    if map_entry and next(map_entry.combos) then
        self._backpack_recipes = Set.Copy(self.data:GetRecipesFromCombosMap(map_entry))
        if map_entry.complete then
            Logger.Logf("[智能锅][缓存] 命中完整映射缓存，直接使用")
            self:_CancelBackpackMatchTask()
            self._match_pending = false
        else
            Logger.Logf("[智能锅][缓存] 命中未完成映射缓存，先展示已算部分并重新枚举补齐")
            self:_StartBackpackMatchTask(key_bag, fixed_counts, pot_counts)
            self._match_pending = true
        end
        return
    end

    local cached = self.data:GetCachedMatch(
        key_bag, fixed_counts, pot_counts, self._cooker_recipes,
        self._max_slots, self._use_quantity_matching
    )
    if cached then
        self._backpack_recipes = Set.Copy(cached)
        self:_CancelBackpackMatchTask()
        self._match_pending = false
    else
        self:_StartBackpackMatchTask(key_bag, fixed_counts, pot_counts)
        self._match_pending = true
    end
end

function RecipePanel:_RefreshBackpackRecipes()
    if self._backpack_check_mode == "off" or not self._player_inst or not self._cooker then
        self._backpack_recipes = nil
        return
    end
    if not (self._player_inst.replica and self._player_inst.replica.inventory) then
        return
    end

    local occupied_slots = self:_CountOccupiedSlots()
    if occupied_slots >= self._max_slots then
        self._backpack_recipes = self.data:GetHighlightedRecipes(self._matching_recipes, self._cooker_recipes)
        self._cached_bag_counts = {}
        self._backpack_dirty = false
        return
    end

    local max_per_type = self:_CalcMaxPerType(occupied_slots)
    local fixed_counts = self:_BuildFixedCounts()
    self._cached_fixed_counts = fixed_counts

    if Logger.IsEnabled() then self._t_match_start = os.clock() end
    local bag_counts, raw_counts = Scanner.CountIngredientsForMode(
        self._player_inst, self._backpack_check_mode, max_per_type,
        self._cached_device_ingredients, self._container
    )

    if next(bag_counts) == nil then
        self._backpack_recipes = nil
        self._cached_bag_counts = {}
        if not self._match_pending then
            self._backpack_dirty = false
        end
        return
    end

    local pot_counts = self._cached_pot_counts or {}
    local same = self:_IsBackpackStateSame(bag_counts, pot_counts)

    if same then
        self._backpack_dirty = false
        if not self._active_popup_data then
            self._cached_bag_counts_raw = raw_counts
            return
        end
    else
        self._cached_bag_counts = {}
        for k, v in pairs(bag_counts) do
            self._cached_bag_counts[k] = v
        end
        self:_ClearDishComboTask()
        self._last_pot_counts = pot_counts
        self._cached_env_fingerprint = Logger.GetEnvFingerprintForDim("season+moon")
        self._cached_bag_counts_raw = raw_counts
        self:_MatchBackpackOrUseCache(bag_counts, fixed_counts, pot_counts)
    end
    self._cached_bag_counts_raw = raw_counts

    if not self._match_pending then
        FinishMatchLog(self, bag_counts)
        self._backpack_dirty = false
    end
end

function RecipePanel:_CreateCalcHint()
    if self._calc_hint then return end
    if ThePlayer and ThePlayer.HUD then
        self._calc_hint = FollowText(UIFONT, 28, STRINGS.CSP.CALCULATING)
        self._calc_hint:SetHUD(ThePlayer.HUD.inst)
        self._calc_hint:SetTarget(ThePlayer)
        self._calc_hint:SetOffset(Vector3(0, -350, 0))
        self._calc_hint:SetScreenOffset(0, 0)
        if self._calc_hint.text then
            self._calc_hint.text:SetHAlign(ANCHOR_MIDDLE)
        end
        ThePlayer.HUD:AddChild(self._calc_hint)
        self._calc_hint:Hide()
    end
end

function RecipePanel:_UpdateCalcHint()
    if self._match_task then
        self:_CreateCalcHint()
        if self._calc_hint then
            self._calc_hint:Show()
        end
    elseif self._calc_hint then
        self._calc_hint:Hide()
    end
end

function RecipePanel:_FilterByPossibleRecipes()
    if self._backpack_recipes and self._possible_recipes then
        for prefab, _ in pairs(self._backpack_recipes) do
            if not self._possible_recipes[prefab] then
                self._backpack_recipes[prefab] = nil
            end
        end
        if next(self._backpack_recipes) == nil then
            self._backpack_recipes = nil
        end
    end
    return self._backpack_recipes ~= nil
end

function RecipePanel:_StartBackpackMatchTask(bag_counts, fixed_counts, pot_counts)
    self:_CancelBackpackMatchTask()
    self._last_backpack_partial = nil
    pot_counts = pot_counts or self._cached_pot_counts or {}
    local task = self.data:CreateMatchTask(
        self._cooker, bag_counts, fixed_counts, self._cooker_recipes,
        self._max_slots, self._brewing_ingredients, pot_counts,
        self._use_quantity_matching
    )
    self._match_task = task
    self._match_task_cache_info = { bag_counts, fixed_counts, pot_counts }
    self._match_pending = true
    self._backpack_dirty = false
    self:_ScheduleMatchStep()
end

function RecipePanel:_ScheduleMatchStep()
    if not self._match_task then return end
    if self._match_step_scheduled then return end
    self._match_step_scheduled = true
    self.inst:DoTaskInTime(0, function()
        self._match_step_scheduled = false
        if not self._match_task then return end
        self:_StepBackpackMatchTask()
        if self._match_task then
            self:_ScheduleMatchStep()
        end
    end)
end

function RecipePanel:_CancelBackpackMatchTask()
    if self._match_task then
        if self._match_task_cache_info then
            local info = self._match_task_cache_info
            local partial_combos = self._match_task:GetPartialCombos()
            if partial_combos and next(partial_combos) then
                self.data:CacheCombosMap(partial_combos, info[1], info[2], info[3], self._cooker_recipes, self._max_slots, self._use_quantity_matching, false)
            end
            local partial_env_combos = self._match_task:GetPartialEnvCombos()
            if partial_env_combos and next(partial_env_combos) then
                self.data:CacheEnvCombosMap(partial_env_combos, info[1], info[2], info[3], self._cooker_recipes, self._max_slots, self._use_quantity_matching, false)
            end
        end
        self._match_task:Cancel()
        self._match_task = nil
    end
    self._match_step_scheduled = false
    self._match_task_cache_info = nil
end

function RecipePanel:_StepBackpackMatchTask()
    local task = self._match_task
    if not task then return end
    if self._backpack_dirty then
        self:_CancelBackpackMatchTask()
        self._match_pending = false
        self:_RefreshBackpackRecipes()
        return
    end
    local t0 = os.clock() * 1000
    local frame_budget = 6
    local partial_updated = false
    while self._match_task do
        local done = task:Step(frame_budget)
        local partial = task:GetPartialResult()
        local partial_env = task:GetPartialResultEnv()
        if partial ~= nil or partial_env ~= nil then
            local new_bp = Set.Copy(partial)
            Set.Merge(new_bp, partial_env)
            if not Set.Same(self._last_backpack_partial, new_bp) then
                self._backpack_recipes = new_bp
                self._last_backpack_partial = Set.Copy(new_bp)
                partial_updated = true
            end
        end
        if done then
            self:_ApplyBackpackMatchResult(task:GetResult(), task:GetPartialCombos(), task:GetPartialResultEnv(), task:GetPartialEnvCombos())
            return
        end
        if os.clock() * 1000 - t0 >= frame_budget then
            break
        end
    end
    if partial_updated and self._match_task then
        self:_ApplyBackpackPartialDisplay()
    end
end

local PARTIAL_REFRESH_INTERVAL = 0.1

function RecipePanel:_ApplyBackpackPartialDisplay()
    local now = os.clock()
    if self._last_partial_refresh and now - self._last_partial_refresh < PARTIAL_REFRESH_INTERVAL then
        if not self._partial_refresh_scheduled then
            self._partial_refresh_scheduled = true
            self.inst:DoTaskInTime(PARTIAL_REFRESH_INTERVAL, function()
                self._partial_refresh_scheduled = false
                if self._match_task then
                    self:_ApplyBackpackPartialDisplay()
                end
            end)
        end
        return
    end
    self._last_partial_refresh = now
    self:_FilterByPossibleRecipes()
    self._preserve_scroll = true
    if self.RefreshDisplay then self:RefreshDisplay() end
    self._preserve_scroll = false
end

function RecipePanel:_ApplyBackpackMatchResult(result, combos_map, result_env, env_combos_map)
    self._match_task = nil
    self._match_step_scheduled = false
    self._last_backpack_partial = nil
    if self._match_task_cache_info then
        local info = self._match_task_cache_info
        self.data:CacheMatch(result, info[1], info[2], info[3], self._cooker_recipes, self._max_slots,
            self._use_quantity_matching, combos_map, true, nil, result_env, env_combos_map)
        self._match_task_cache_info = nil
    end
    local base = result
    if base == nil then
        base = self.data:GetCachedMatch(self._cached_bag_counts_raw or self._cached_bag_counts, self._cached_fixed_counts or self._cached_pot_counts, self._cached_pot_counts, self._cooker_recipes, self._max_slots, self._use_quantity_matching)
    end
    self._backpack_recipes = Set.Union(base, result_env) or {}
    self._match_pending = false
    self._cached_env_fingerprint = Logger.GetEnvFingerprintForDim("season+moon")

    FinishMatchLog(self, self._cached_bag_counts or {})
    if self.RefreshDisplay then self:RefreshDisplay() end
end

function RecipePanel:OnUpdate(dt)
    if self._match_task and self._backpack_dirty then
        self:_CancelBackpackMatchTask()
        self._match_step_scheduled = false
        self._match_pending = false
        self:_RefreshBackpackRecipes()
    end
end
end
