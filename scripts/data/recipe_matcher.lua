-- 料理匹配：根据当前食材判断可做/精确匹配的料理，管理匹配缓存
local cooking = require("cooking")
local INGREDIENT_ALIASES = require("data/ingredient_aliases")
local ComboMatcher = require("data/combo_matcher")
local Logger = require("debug/logger")
local Lru = require("utils/lru_cache")
local TagSum = require("data/ingredient_tag_sum")

local _possible_cache = Lru.new()

-- 空表视为未命中：调用方拿 nil 会重新计算，避免把"没有可做料理"当成结果长期占坑
local function CacheGet(key)
    local cached = _possible_cache:Get(key)
    return cached and next(cached) and cached or nil
end

local function CacheSet(key, value)
    _possible_cache:Set(key, value)
end

local function BuildNamesTags(prefab_list, ingredients)
    return TagSum.NamesTags(TagSum.CountsFromList(prefab_list), INGREDIENT_ALIASES, ingredients or cooking.ingredients)
end

-- 汇总某个替代材料组当前已满足的数量
local function _AnalogGroupTotal(group, resolved)
    local total = 0
    for _, gname in ipairs(group.names) do
        total = total + (resolved[gname] or 0)
    end
    return total
end

-- 该替代组还缺多少份（已满足返回 0）
-- group.amounts 存在时表示成员阈值不一致（如 a>=1 / b>=2），任一成员达标即可，
-- 因此缺口取各成员缺口的最小值；否则按"成员合计 >= amount"计算。
local function _AnalogGroupDeficit(group, resolved)
    if group.amounts then
        local best
        for _, gname in ipairs(group.names) do
            local need = group.amounts[gname] or group.amount
            local deficit = need - (resolved[gname] or 0)
            if deficit < 0 then deficit = 0 end
            if best == nil or deficit < best then best = deficit end
        end
        return best or 0
    end
    local deficit = group.amount - _AnalogGroupTotal(group, resolved)
    return deficit > 0 and deficit or 0
end

-- 配方是否声明了该材料（固定材料或替代组内的材料），用于严格配料设备
local function _IsDeclaredIngredient(reqs, name)
    if reqs.minnames and reqs.minnames[name] then
        return true
    end
    if reqs.analog_groups then
        for _, group in ipairs(reqs.analog_groups) do
            for _, gname in ipairs(group.names) do
                if gname == name then
                    return true
                end
            end
        end
    end
    return false
end

-- 收集所有替代材料组的成员名，供最小需求检查跳过这些名字
local function _BuildGroupCovered(reqs)
    local covered = {}
    if reqs.analog_groups then
        for _, group in ipairs(reqs.analog_groups) do
            for _, gname in ipairs(group.names) do
                covered[gname] = true
            end
        end
    end
    return covered
end

-- 核心筛选：用排除法检查每个配方，食材必须满足 minnames/mintags，且不超 maxnames/maxtags
local function _CheckMinRequirements(reqs, resolved, tags, remaining_slots, max_tag_values, ingredients, max_slots)
    max_slots = max_slots or 4
    if remaining_slots >= max_slots then
        return true
    end

    local group_covered = _BuildGroupCovered(reqs)

    local name_deficit = 0

    if reqs.analog_groups then
        for _, group in ipairs(reqs.analog_groups) do
            name_deficit = name_deficit + _AnalogGroupDeficit(group, resolved)
        end
    end

    for name, min_amt in pairs(reqs.minnames or {}) do
        if not group_covered[name] then
            local current = resolved[name] or 0
            if current < min_amt then
                name_deficit = name_deficit + (min_amt - current)
            end
        end
    end

    if name_deficit > remaining_slots then
        return false
    end

    if reqs.mintags and max_tag_values then
        local remaining_tag_deficit = {}
        for tag, min_val in pairs(reqs.mintags) do
            local current = tags[tag] or 0
            if min_val == 0 and current == 0 then
                remaining_tag_deficit[tag] = max_tag_values[tag] or 1
            elseif current < min_val then
                remaining_tag_deficit[tag] = min_val - current
            end
        end

        if name_deficit > 0 and next(remaining_tag_deficit) then
            local name_ingredients = {}

            for name, min_amt in pairs(reqs.minnames or {}) do
                if not group_covered[name] then
                    local current = resolved[name] or 0
                    for _ = 1, math.max(0, min_amt - current) do
                        table.insert(name_ingredients, name)
                    end
                end
            end

            if reqs.analog_groups then
                for _, group in ipairs(reqs.analog_groups) do
                    local deficit = _AnalogGroupDeficit(group, resolved)
                    for _ = 1, math.max(0, deficit) do
                        local best_name = nil
                        local best_score = -1
                        for _, gname in ipairs(group.names) do
                            local ing = ingredients[gname]
                            if ing and ing.tags then
                                local score = 0
                                for tag, def in pairs(remaining_tag_deficit) do
                                    if def > 0 and ing.tags[tag] then
                                        score = score + ing.tags[tag]
                                    end
                                end
                                if score > best_score then
                                    best_score = score
                                    best_name = gname
                                end
                            end
                        end
                        if best_name then
                            table.insert(name_ingredients, best_name)
                        end
                    end
                end
            end

            for _, name in ipairs(name_ingredients) do
                local ing = ingredients[name]
                if ing and ing.tags then
                    for tag, val in pairs(ing.tags) do
                        if remaining_tag_deficit[tag] then
                            remaining_tag_deficit[tag] = math.max(0, remaining_tag_deficit[tag] - val)
                        end
                    end
                end
            end
        end

        local tag_counts = {}
        local deficit_tag_count = 0
        for tag, deficit in pairs(remaining_tag_deficit) do
            if deficit > 0 then
                tag_counts[tag] = math.ceil(deficit / (max_tag_values[tag] or 1))
                deficit_tag_count = deficit_tag_count + 1
            end
        end

        local tag_bottleneck = 0
        if deficit_tag_count <= 1 then
            for _, needed in pairs(tag_counts) do tag_bottleneck = needed end
        else
            local can_cover_all = false
            for _, ing_data in pairs(ingredients) do
                if ing_data.tags then
                    local covers_all = true
                    for tag, _ in pairs(tag_counts) do
                        if not ing_data.tags[tag] then
                            covers_all = false
                            break
                        end
                    end
                    if covers_all then
                        can_cover_all = true
                        break
                    end
                end
            end
            if can_cover_all then
                for _, needed in pairs(tag_counts) do
                    if needed > tag_bottleneck then tag_bottleneck = needed end
                end
            else
                for _, needed in pairs(tag_counts) do
                    tag_bottleneck = tag_bottleneck + needed
                end
            end
        end

        if name_deficit + tag_bottleneck > remaining_slots then
            return false
        end
    end

    return true
end

local Matcher = {}

function Matcher.ClearCache()
    _possible_cache:Clear()
end

function Matcher.GetPossibleRecipes(db, prefab_list, ingredients, max_slots, max_tag_values, counts, use_quantity_matching)
    if prefab_list == nil or #prefab_list == 0 then
        return nil
    end

    -- 缓存键：prefab 列表必须排序（调用方用 pairs 遍历，顺序不保证，否则缓存命中不稳）
    local sorted_prefabs = {}
    for _, p in ipairs(prefab_list) do table.insert(sorted_prefabs, p) end
    table.sort(sorted_prefabs)
    local cache_key = table.concat(sorted_prefabs, ",") .. "|" .. (max_slots or 4) .. "|" .. (use_quantity_matching and "1" or "0")
    if counts then
        local ck = {}
        for k, v in pairs(counts) do table.insert(ck, k .. "=" .. v) end
        table.sort(ck)
        cache_key = cache_key .. "|" .. table.concat(ck, ",")
    end
    -- 环境指纹：仅当锅里食材可能涉及环境料理时才纳入（避免普通料理缓存随环境变化失效）
    -- 锅里已放食材（prefab_list/counts）决定了这次可做性判断是否可能受环境料理影响
    local prefab_counts = {}
    for _, p in ipairs(prefab_list) do prefab_counts[p] = (prefab_counts[p] or 0) + 1 end
    if db:HasEnvironmentTypes(nil, prefab_counts, counts) then
        cache_key = cache_key .. "|E:" .. Logger.GetEnvironmentFingerprint()
    end
    local cached = CacheGet(cache_key)
    if cached then
        return cached
    end

    ingredients = ingredients or cooking.ingredients
    max_slots = max_slots or 4
    max_tag_values = max_tag_values or db._max_tag_values
    local remaining_slots
    if use_quantity_matching then
        local distinct = 0
        for _, c in pairs(counts or {}) do
            if c > 0 then
                distinct = distinct + 1
            end
        end
        remaining_slots = max_slots - distinct
    else
        remaining_slots = max_slots - #prefab_list
    end
    -- 有 counts 时以 counts 为准：列表版本只能表达"每格 1 份"，堆叠设备要靠 counts 带真实份数
    local names, tags
    if counts then
        names, tags = TagSum.NamesTags(counts, INGREDIENT_ALIASES, ingredients)
    else
        names, tags = BuildNamesTags(prefab_list, ingredients)
    end

    local resolved = {}
    for raw, count in pairs(names) do
        resolved[raw] = count
        local aliased = INGREDIENT_ALIASES[raw]
        if aliased then
            resolved[aliased] = (resolved[aliased] or 0) + count
        end
    end

    local possible = {}
    for _, item in ipairs(db.all) do
        local reqs = item.recipe_requirements
        if reqs then
            local ok = true
            local group_members = nil
            if reqs.analog_groups then
                group_members = {}
                for _, group in ipairs(reqs.analog_groups) do
                    for _, gname in ipairs(group.names) do
                        group_members[gname] = true
                    end
                end
            end
            for name, count in pairs(resolved) do
                if not group_members or not group_members[name] then
                    local maxval = reqs.maxnames and reqs.maxnames[name]
                    if maxval ~= nil and count > maxval then
                        ok = false
                        break
                    end
                end
            end
            if ok and reqs.analog_groups then
                for _, group in ipairs(reqs.analog_groups) do
                    local group_total = _AnalogGroupTotal(group, resolved)
                    local group_max = nil
                    for _, gname in ipairs(group.names) do
                        local m = reqs.maxnames and reqs.maxnames[gname]
                        if m ~= nil and (group_max == nil or m > group_max) then
                            group_max = m
                        end
                    end
                    if group_max ~= nil and group_total > group_max then
                        ok = false
                        break
                    end
                end
            end
            if ok then
                for tag, count in pairs(tags) do
                    local maxval = reqs.maxtags and reqs.maxtags[tag]
                    if maxval ~= nil and count > maxval then
                        ok = false
                        break
                    end
                end
            end
            if ok then
                -- 检查最低需求；无 test 的配方（如丹药）minnames 按堆叠数量计槽位
                if not item.recipe_def.test and reqs.minnames then
                    local needed_slots = 0
                    for name, min_amt in pairs(reqs.minnames) do
                        if (resolved[name] or 0) <= 0 then
                            needed_slots = needed_slots + 1
                        end
                    end
                    -- 检查替代材料组（analog_groups）是否至少有一种材料
                    if reqs.analog_groups then
                        for _, group in ipairs(reqs.analog_groups) do
                            local has_any = false
                            for _, gname in ipairs(group.names) do
                                if (resolved[gname] or 0) > 0 then
                                    has_any = true
                                    break
                                end
                            end
                            if not has_any then
                                needed_slots = needed_slots + 1
                            end
                        end
                    end
                    if needed_slots > remaining_slots then
                        ok = false
                    end
                else
                    ok = _CheckMinRequirements(reqs, resolved, tags, remaining_slots, max_tag_values, ingredients, max_slots)
                end
            end
            if ok then
                possible[item.prefab] = true
            end
        else
            possible[item.prefab] = true
        end
    end

    CacheSet(cache_key, possible)
    return next(possible) and possible or nil
end

function Matcher.GetRecipeMatchScore(reqs, prefab_list, ingredients)
    if not reqs or not prefab_list then
        return 0
    end

    ingredients = ingredients or cooking.ingredients

    local group_covered = _BuildGroupCovered(reqs)

    local score = 0
    for _, prefab in ipairs(prefab_list) do
        local name = INGREDIENT_ALIASES[prefab] or prefab
        if (reqs.minnames and reqs.minnames[name]) or group_covered[name] then
            score = score + 1
        end
        local ing = ingredients[name]
        if ing and ing.tags and reqs.mintags then
            for tag, _ in pairs(ing.tags) do
                if reqs.mintags[tag] then
                    score = score + 0.5
                end
            end
        end
    end
    return score
end

function Matcher.GetMatchingRecipes(db, cooker, prefab_list, ingredients, counts)
    if prefab_list == nil or #prefab_list == 0 then
        return nil
    end

    local names, tags = BuildNamesTags(prefab_list, ingredients)

    local matching = {}
    for _, item in ipairs(db.all) do
        if item.recipe_def.test ~= nil then
            local ok, result = pcall(item.recipe_def.test, cooker, names, tags)
            if ok and result then
                matching[item.prefab] = true
            end
        elseif item.recipe_requirements and item.recipe_requirements.minnames then
            local ok = true
            for name, count in pairs(item.recipe_requirements.minnames) do
                local have = (names[name] or 0)
                -- 如果 minnames 要求的大于格子数，使用实际堆叠计数
                if have < count and counts and counts[name] then
                    have = counts[name]
                end
                if have < count then
                    ok = false
                    break
                end
            end
            if ok and item.recipe_requirements.analog_groups then
                for _, group in ipairs(item.recipe_requirements.analog_groups) do
                    if group.amounts then
                        local met = false
                        for _, gname in ipairs(group.names) do
                            local need = group.amounts[gname] or group.amount
                            local have = (names[gname] or 0)
                            if have < need and counts and counts[gname] and counts[gname] > have then
                                have = counts[gname]
                            end
                            if have >= need then
                                met = true
                                break
                            end
                        end
                        if not met then
                            ok = false
                            break
                        end
                    else
                        local group_total = 0
                        for _, gname in ipairs(group.names) do
                            local have = (names[gname] or 0)
                            if have < group.amount and counts and counts[gname] then
                                have = counts[gname]
                            end
                            group_total = group_total + have
                        end
                        if group_total < group.amount then
                            ok = false
                            break
                        end
                    end
                end
            end
            if ok and item.recipe_requirements.exact_ingredients then
                for name in pairs(names) do
                    if not _IsDeclaredIngredient(item.recipe_requirements, name) then
                        ok = false
                        break
                    end
                end
            end
            if ok then
                matching[item.prefab] = true
            end
        end
    end

    return next(matching) and matching or nil
end

function Matcher.GetMatchingRecipesFromCounts(db, cooker, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, pot_counts, use_quantity_matching)
    return ComboMatcher.Match(cooker, db.all, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, db._ingredient_aliases, pot_counts, use_quantity_matching)
end

-- 从匹配结果中选出游戏实际会产出的料理（最高优先级，且当前设备可做）
function Matcher.GetHighlightedRecipes(db, matching, cooker_recipes)
    if matching == nil then
        return nil
    end

    local by_priority = {}
    for _, item in ipairs(db.all) do
        if matching[item.prefab] then
            local p = item.recipe_def.priority or 0
            if by_priority[p] == nil then
                by_priority[p] = {}
            end
            by_priority[p][item.prefab] = true
        end
    end

    if next(by_priority) == nil then
        return nil
    end

    local priorities = {}
    for p, _ in pairs(by_priority) do
        table.insert(priorities, p)
    end
    table.sort(priorities, function(a, b) return a > b end)

    local highlight_group = nil
    for _, p in ipairs(priorities) do
        if cooker_recipes == nil then
            highlight_group = by_priority[p]
            break
        end
        local available = {}
        for prefab, _ in pairs(by_priority[p]) do
            if cooker_recipes[prefab] then
                available[prefab] = true
            end
        end
        if next(available) then
            highlight_group = available
            break
        end
    end

    return highlight_group
end

return Matcher
