-- 食材 → 烹饪判定用的 names/tags 聚合：recipe_matcher / combo_matcher / craftable_combo_generator 共用
-- names 是「食材名 → 份数」，tags 是「tag → 权重（按份数累加）」，两者都是原版 recipe.test 的入参
local TagSum = {}

-- 食材列表 → 计数表（同一 prefab 出现多次即多份）
-- 列表项可以是 prefab 字符串，也可以是 { prefab = , count = }（按数量匹配的设备）
function TagSum.CountsFromList(prefab_list)
    local counts = {}
    for _, entry in ipairs(prefab_list) do
        local prefab = type(entry) == "table" and entry.prefab or entry
        counts[prefab] = (counts[prefab] or 0) + (type(entry) == "table" and entry.count or 1)
    end
    return counts
end

-- 计数表 → names, tags
-- ingredient_aliases：把食材 prefab 映射成 cooking.ingredients 里的名字（如 mod 食材别名）
function TagSum.NamesTags(counts, ingredient_aliases, ingredients)
    local names = {}
    local tags = {}
    for prefab, count in pairs(counts) do
        if count > 0 then
            names[prefab] = (names[prefab] or 0) + count
            local ingredient_name = (ingredient_aliases and ingredient_aliases[prefab]) or prefab
            local data = ingredients and ingredients[ingredient_name]
            if data ~= nil and data.tags ~= nil then
                for tag, val in pairs(data.tags) do
                    tags[tag] = (tags[tag] or 0) + val * count
                end
            end
        end
    end
    return names, tags
end

return TagSum
