-- 可做配方组合（弹窗「可做配方」视图）：由 recipe_panel 通过 Install 挂回方法
return function(RecipePanel)
-- 弹窗「可做配方」：按需枚举目标料理的全部可做组合
-- 主匹配只保留"能否做"的快速结果，组合清单在打开该料理时才枚举（结果按状态缓存）
-- 返回 { ingredients={ prefab, ... }, portions=N } 列表，无组合返回 nil
function RecipePanel:_EnumerateDishCombos(recipe_item)
    local bag_counts = self._cached_bag_counts
    if not bag_counts or next(bag_counts) == nil then return nil end
    local pot_counts = self._cached_pot_counts or {}
    local raw_bag_counts = self._cached_bag_counts_raw or bag_counts
    -- 锅里占的槽数（普通锅每格算1，不含堆叠）
    local fixed_counts = self._cached_fixed_counts or pot_counts

    local combos = self.data:EnumDishCombos(self._cooker, recipe_item, raw_bag_counts,
        fixed_counts, pot_counts, self._cooker_recipes, self._max_slots)
    if not combos then return nil end

    local available = {}
    for k, v in pairs(pot_counts) do available[k] = (available[k] or 0) + v end
    for k, v in pairs(raw_bag_counts) do available[k] = (available[k] or 0) + v end

    local result = {}
    for i = 1, #combos do
        local list = combos[i]
        local ingredients = {}
        local counts = {}
        for j = 1, #list do
            local prefab = list[j]
            ingredients[j] = prefab
            counts[prefab] = (counts[prefab] or 0) + 1
        end
        -- 份数 = 最紧缺食材可提供的份数
        local portions = math.huge
        for prefab, cnt in pairs(counts) do
            if cnt > 0 then
                portions = math.min(portions, math.floor((available[prefab] or 0) / cnt))
            end
        end
        if portions == math.huge then portions = 1 end
        result[#result + 1] = { ingredients = ingredients, portions = math.max(1, portions) }
    end

    if #result == 0 then
        return nil
    end
    table.sort(result, function(a, b) return a.portions > b.portions end)
    return result
end

function RecipePanel:GetCraftableCombinations(recipe_item)
    if not recipe_item then return nil end

    -- 没有任何材料：不可能做出料理，直接返回 nil
    if not self._cached_bag_counts or next(self._cached_bag_counts) == nil then
        return nil
    end

    -- 数量匹配设备（炼丹炉等）：保留贪心构造（数量匹配无组合枚举概念）
    if self._use_quantity_matching then
        return self.data:GetRecipeCraftableCombos(
            recipe_item,
            self._cached_bag_counts,
            self._cached_pot_counts,
            self._cooker,
            self._max_slots,
            true,
            self._cached_bag_counts_raw,
            self._cached_sorted_defs
        )
    end

    return self:_EnumerateDishCombos(recipe_item)
end
end
