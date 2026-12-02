-- 可做配方组合（弹窗「可做配方」视图）：由 recipe_panel 通过 Install 挂回方法
return function(RecipePanel)

-- 组合表 → 弹窗行（份数=最紧缺食材可提供的份数）；空表返回 nil
-- 枚举多少就转多少行：规模上限完全由玩家配置的 combo_calc_limit 决定
function RecipePanel:_BuildComboRows(combos, available)
    if not combos or #combos == 0 then return nil end
    local result = {}
    for i = 1, #combos do
        local list = combos[i]
        local ingredients, counts = {}, {}
        for j = 1, #list do
            local prefab = list[j]
            ingredients[j] = prefab
            counts[prefab] = (counts[prefab] or 0) + 1
        end
        local portions = math.huge
        for prefab, cnt in pairs(counts) do
            if cnt > 0 then
                portions = math.min(portions, math.floor((available[prefab] or 0) / cnt))
            end
        end
        if portions == math.huge then portions = 1 end
        result[#result + 1] = { ingredients = ingredients, portions = math.max(1, portions) }
    end
    table.sort(result, function(a, b) return a.portions > b.portions end)
    return result
end

function RecipePanel:_ClearDishComboTask()
    self._dish_combo_task = nil
    self._dish_combo_rows_task = nil
    self._dish_combo_rows_count = -1
    self._dish_combo_rows = nil
end

-- 每帧续跑组合枚举；弹窗关闭、切回最低需求视图、切料理都会取消，不长期占用 CPU
function RecipePanel:_ScheduleDishComboStep()
    if not self._dish_combo_task or self._dish_combo_step_scheduled then return end
    self._dish_combo_step_scheduled = true
    self.inst:DoTaskInTime(0, function()
        self._dish_combo_step_scheduled = false
        local task = self._dish_combo_task
        if not task then return end
        local popup = self._recipe_popup
        if not popup or not popup:IsVisible() or not popup._showing_craft or not self._active_popup_data then
            self:_ClearDishComboTask()
            return
        end
        local before = task:GetCount()
        task:Step(3)
        if task:IsDone() then
            -- 全量档不写缓存，任务本身就是唯一结果副本：此处清掉会立刻重新全量计算，
            -- 故保留到切换料理/关闭视图（届时由 _ClearDishComboTask 释放）
            if not task._no_cache then
                self:_ClearDishComboTask()
            end
            popup:_UpdateCraftView()
            return
        end
        if task:GetCount() ~= before then
            popup:_SetCraftTitle(task:GetCount(), true)
        end
        self:_ScheduleDishComboStep()
    end)
end

-- 同一帧里弹窗可能多次取数（悬停刷新），列表没变就复用上次的行，避免重复建表
function RecipePanel:_BuildComboRowsCached(task, available)
    local count = task:GetCount()
    if self._dish_combo_rows_task == task and self._dish_combo_rows_count == count then
        return self._dish_combo_rows
    end
    local rows = self:_BuildComboRows(task:GetResult(), available)
    self._dish_combo_rows_task = task
    self._dish_combo_rows_count = count
    self._dish_combo_rows = rows
    return rows
end

-- 弹窗「可做配方」：按需枚举目标料理的全部组合
-- 首次只同步跑几毫秒拿首屏，剩余部分后台分帧补算
-- 返回 (行列表或 nil, 是否仍在补算)
function RecipePanel:_EnumerateDishCombos(recipe_item)
    local bag_counts = self._cached_bag_counts
    if not bag_counts or next(bag_counts) == nil then
        self:_ClearDishComboTask()
        return nil, false
    end
    local pot_counts = self._cached_pot_counts or {}
    local raw_bag_counts = self._cached_bag_counts_raw or bag_counts
    -- 锅里占的槽数（普通锅每格算1，不含堆叠）
    local fixed_counts = self._cached_fixed_counts or pot_counts

    local available = {}
    for k, v in pairs(pot_counts) do available[k] = (available[k] or 0) + v end
    for k, v in pairs(raw_bag_counts) do available[k] = (available[k] or 0) + v end

    local key = self.data:GetDishComboKey(recipe_item, raw_bag_counts, fixed_counts, pot_counts,
        self._cooker_recipes, self._max_slots)
    local cached, hit, truncated = self.data:GetCachedDishCombos(key)
    if hit then
        self:_ClearDishComboTask()
        return self:_BuildComboRows(cached, available), truncated, cached and #cached or 0
    end

    local task = self._dish_combo_task
    if not task or task.key ~= key then
        self:_ClearDishComboTask()
        task = self.data:CreateDishComboTask(self._cooker, recipe_item, raw_bag_counts, fixed_counts,
            pot_counts, self._cooker_recipes, self._max_slots)
        self._dish_combo_task = task
        if task then
            task:Step(6)
            self:_ScheduleDishComboStep()
        end
    end
    if not task then return nil, false, 0 end

    -- 标题的数字用任务真实总数，不能依赖 #rows（行表是另一个量纲）
    return self:_BuildComboRowsCached(task, available), not task:IsDone(), task:GetCount()
end

function RecipePanel:GetCraftableCombinations(recipe_item)
    if not recipe_item then return nil end

    -- 没有任何材料：不可能做出料理，直接返回 nil
    if not self._cached_bag_counts or next(self._cached_bag_counts) == nil then
        self:_ClearDishComboTask()
        return nil
    end

    -- 数量匹配设备（炼丹炉等）：保留贪心构造（数量匹配无组合枚举概念）
    if self._use_quantity_matching then
        self:_ClearDishComboTask()
        local combos = self.data:GetRecipeCraftableCombos(
            recipe_item,
            self._cached_bag_counts,
            self._cached_pot_counts,
            self._cooker,
            self._max_slots,
            true,
            self._cached_bag_counts_raw,
            self._cached_sorted_defs
        )
        return combos, false, combos and #combos or 0
    end

    return self:_EnumerateDishCombos(recipe_item)
end
end
