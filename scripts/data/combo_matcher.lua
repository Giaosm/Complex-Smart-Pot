-- 组合匹配：给定食材计数，回溯遍历所有组合找到能做的最高优先级料理
local cooking = require("cooking")
local Config = require("config/config_manager")
local Logger = require("debug/logger")
local Collector = require("data/recipe_data_collector")
local Lru = require("utils/lru_cache")
local Set = require("utils/set_util")
local Feasibility = require("data/feasibility")

local ComboMatcher = {}

-- 四类缓存分开：普通料理结果跨环境复用；环境料理结果随季节/月相变化，按环境指纹单独缓存，
-- 环境变化时只重算环境料理部分（量小）。映射缓存值：
-- { combos = { [组合串] = { [prefab] = priority, ... }, ... }, complete = bool }
-- complete=false 表示部分结果（面板被打断时写入），命中后需续算补齐
local _match_cache = Lru.new()
local _combo_map_cache = Lru.new()
local _env_match_cache = Lru.new()
local _env_map_cache = Lru.new()
-- 单料理「全部可做组合」缓存（弹窗按需枚举）：key = 料理 + 背包/锅状态 + 设备 + 环境指纹
-- 单条的大小由 combo_calc_limit 决定，条目数单独限制，避免缓存占用过多内存
local _dish_combo_cache = Lru.new()
_dish_combo_cache.max = 64

-- ============ 缓存统计（调试用） ============
-- 上次输出统计时的组合总数（用于计算"本次新增"）；总数只在打日志时统计，避免每次写入全表扫描
local _last_stats_combo_count = 0

-- 返回 (文案, 当前组合总数)
local function _MapSummary()
    local combos = 0
    _combo_map_cache:Each(function(_, entry)
        for _ in pairs(entry.combos or {}) do
            combos = combos + 1
        end
    end)
    -- "新增" = 自上次统计以来新增的组合数（本次增量，非累计）
    local added_this = combos - _last_stats_combo_count
    if added_this < 0 then added_this = 0 end
    -- "命中率" = 按组合算：本次涉及的组合中，命中缓存（无需新算）的占比
    local rate = 0
    if combos > 0 then
        rate = (combos - added_this) / combos * 100
    end
    return string.format("组合缓存:%d 新增:%d 命中:%.1f%%", combos, added_this, rate), combos
end

function ComboMatcher.LogCacheStats()
    if not Logger.IsEnabled() then return end
    local line, combos = _MapSummary()
    -- 输出前更新基准，供下次计算"本次新增"
    _last_stats_combo_count = combos
    print("[智能锅][缓存] 映射:" .. line)
end

-- 从映射聚合出"能做的料理集合"：每个组合取最高优先级料理的并集
local function CombineCombosToSet(combos)
    local set = {}
    for _, matched in pairs(combos) do
        -- 环境组合映射的值为 { dims={...}, matched={prefab=priority} } 嵌套结构，需取子表
        if type(matched) == "table" and matched.matched ~= nil then
            matched = matched.matched
        end
        local max_p = nil
        for prefab, p in pairs(matched) do
            if max_p == nil or p > max_p then max_p = p end
        end
        if max_p ~= nil then
            for prefab, p in pairs(matched) do
                if p == max_p then set[prefab] = true end
            end
        end
    end
    return next(set) and set or nil
end


local function BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, has_env)
    local parts = {}
    -- ①②⑥：设备料理库（cooker_recipes）区分设备，料理库不同则分开缓存。
    -- 普通锅/便携锅料理库相同则共享；酿酒桶/炼丹炉等料理库不同则分开。
    -- 不再单独放格子数/匹配模式（它们由料理库与设备共同决定，key 不直接包含）。
    local names = {}
    for k, _ in pairs(cooker_recipes or {}) do
        table.insert(names, k)
    end
    table.sort(names)
    table.insert(parts, "D:" .. table.concat(names, ","))

    -- ③④⑤合并成"总数"（背包 + 锅里真实堆叠数），裁剪到格子数。
    -- 锅里的量用 pot_counts（真实堆叠：普通锅每格1、可堆叠锅每格几个算几个），不用 fixed_counts（每格恒为1）。
    -- 数量裁剪：超过格子数的数量不影响"能否做"（只影响份数），份数由弹窗按原始数量实时计算。
    local cap = use_quantity_matching and math.huge or (max_slots or 4)
    local total_counts = {}
    for k, v in pairs(bag_counts or {}) do total_counts[k] = v end
    for k, v in pairs(pot_counts or {}) do total_counts[k] = (total_counts[k] or 0) + v end

    local keys = {}
    for k, v in pairs(total_counts) do
        local vv = v
        if vv > cap then vv = cap end
        table.insert(keys, k .. "=" .. vv)
    end
    table.sort(keys)
    table.insert(parts, "T:" .. table.concat(keys, ","))

    -- 锅里已锁定的食材必须单独进 key：放料后总量守恒，但"已占用槽位 + 组合必须含锁料"
    -- 会收紧可做集合（与空锅不同），因此锁料状态不同不能共用同一份缓存。
    local fixed_keys = {}
    for k, v in pairs(fixed_counts or {}) do
        if v > 0 then fixed_keys[#fixed_keys + 1] = k .. "=" .. v end
    end
    table.sort(fixed_keys)
    table.insert(parts, "F:" .. table.concat(fixed_keys, ","))

    -- 环境指纹：仅当当前食材组合可能涉及环境料理时才纳入（避免普通料理缓存随环境变化失效）
    -- has_env 由调用方根据当前食材中是否含环境料理需求的食材类型判断
    if has_env then
        table.insert(parts, "E:" .. Logger.GetEnvironmentFingerprint())
    end

    return table.concat(parts, "|")
end

-- 环境缓存 key = 无指纹普通 key + 环境指纹（季节+月相，不含节日；环境料理不依赖节日）
local function BuildEnvCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching)
    local plain = BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, false)
    return plain .. "|" .. Logger.GetEnvFingerprintForDim("season+moon")
end

-- 预过滤：料理所需食材类型在 bag/fixed/pot 中至少出现一种
local function PrefilterRecipe(item, bag_counts, fixed_counts, pot_counts)
    local req_types = item._required_types
    if not req_types or not next(req_types) then
        return true
    end
    for t, _ in pairs(req_types) do
        if (bag_counts[t] or 0) + (fixed_counts[t] or 0) + (pot_counts[t] or 0) > 0 then
            return true
        end
    end
    return false
end

-- 用数量向量直接检查一个料理是否可被满足（用于可堆叠或高数量需求设备）
local function CheckRecipeByCounts(item, names, tags, counts, ingredients)
    local reqs = item.recipe_requirements
    if not reqs then
        return false
    end

    -- 已被替代组覆盖的名字不单独判：组内语义（合计或各自阈值）已在下面处理，
    -- 否则 minnames 里的 wormlight_lesser=2 会把组内 wormlight>=1 的分支作废
    local group_covered
    if reqs.analog_groups then
        group_covered = {}
        for _, group in ipairs(reqs.analog_groups) do
            for _, gname in ipairs(group.names) do
                group_covered[gname] = true
            end
        end
    end

    if reqs.minnames then
        for name, count in pairs(reqs.minnames) do
            if not (group_covered and group_covered[name]) then
                local have = names[name] or 0
                if have < count and counts and counts[name] then
                    have = counts[name]
                end
                if have < count then
                    return false
                end
            end
        end
    end

    if reqs.analog_groups then
        for _, group in ipairs(reqs.analog_groups) do
            if group.amounts then
                -- 成员阈值不一致（如 a>=1 / b>=2）：任一成员达到自己的阈值即可
                local met = false
                for _, gname in ipairs(group.names) do
                    local need = group.amounts[gname] or group.amount
                    local have = names[gname] or 0
                    if have < need and counts and counts[gname] and counts[gname] > have then
                        have = counts[gname]
                    end
                    if have >= need then
                        met = true
                        break
                    end
                end
                if not met then
                    return false
                end
            else
                local total = 0
                for _, gname in ipairs(group.names) do
                    local have = names[gname] or 0
                    if have < group.amount and counts and counts[gname] then
                        have = counts[gname]
                    end
                    total = total + have
                end
                if total < group.amount then
                    return false
                end
            end
        end
    end

    if reqs.mintags then
        for tag, min_val in pairs(reqs.mintags) do
            if (tags[tag] or 0) < min_val then
                return false
            end
        end
    end

    if reqs.maxnames then
        for name, max_val in pairs(reqs.maxnames) do
            if (names[name] or 0) > max_val then
                return false
            end
        end
    end

    if reqs.analog_groups and reqs.maxnames then
        for _, group in ipairs(reqs.analog_groups) do
            local total = 0
            local group_max = nil
            for _, gname in ipairs(group.names) do
                total = total + (names[gname] or 0)
                local m = reqs.maxnames[gname]
                if m ~= nil and (group_max == nil or m > group_max) then
                    group_max = m
                end
            end
            if group_max ~= nil and total > group_max then
                return false
            end
        end
    end

    if reqs.maxtags then
        for tag, max_val in pairs(reqs.maxtags) do
            if (tags[tag] or 0) > max_val then
                return false
            end
        end
    end

    return true
end

-- 配方是否声明了该材料（固定材料或替代组内的材料）
local function IsDeclaredIngredient(reqs, name)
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

-- 数量向量匹配：用于可堆叠设备（单 slot 可放多份同种食材），判断能否从 bag+pot 满足 min 且不超 max
local function MatchByQuantity(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts)
    local pot_counts_combined = {}
    for name, count in pairs(fixed_counts or {}) do
        pot_counts_combined[name] = (pot_counts_combined[name] or 0) + count
    end
    for name, count in pairs(pot_counts or {}) do
        pot_counts_combined[name] = (pot_counts_combined[name] or 0) + count
    end

    local result = {}
    for _, item in ipairs(all_items) do
        local cooker_ok = cooker_recipes == nil or cooker_recipes[item.prefab]
        if cooker_ok and PrefilterRecipe(item, bag_counts, fixed_counts, pot_counts) then
            local reqs = item.recipe_requirements
            if not reqs then
                -- 无反向推导需求，保守跳过（避免误报）
            else
                local ok = true
                local min_names = {}
                for name, count in pairs(pot_counts_combined) do
                    if count > 0 then
                        min_names[name] = count
                    end
                end

                -- 已被替代组覆盖的名字交给下面的 analog_groups 处理，避免双重计数
                local group_covered
                if reqs.analog_groups then
                    group_covered = {}
                    for _, group in ipairs(reqs.analog_groups) do
                        for _, gname in ipairs(group.names) do
                            group_covered[gname] = true
                        end
                    end
                end

                -- minnames：锅里的不够就从 bag 补
                if ok and reqs.minnames then
                    for name, min_count in pairs(reqs.minnames) do
                        if not (group_covered and group_covered[name]) then
                            local pot_have = pot_counts_combined[name] or 0
                            if pot_have < min_count then
                                local need = min_count - pot_have
                                if (bag_counts[name] or 0) < need then
                                    ok = false
                                    break
                                end
                            end
                            min_names[name] = math.max(min_names[name] or 0, min_count)
                        end
                    end
                end

                -- analog_groups：锅里的不够就从 bag 补
                if ok and reqs.analog_groups then
                    for _, group in ipairs(reqs.analog_groups) do
                        if group.amounts then
                            -- 成员阈值不一致：任一成员（锅+背包）达到自己的阈值即可
                            local met, need_name, need_cnt = false, nil, 0
                            for _, gname in ipairs(group.names) do
                                local need = group.amounts[gname] or group.amount
                                local pot_have = pot_counts_combined[gname] or 0
                                if pot_have + (bag_counts[gname] or 0) >= need then
                                    met = true
                                    if pot_have < need then
                                        need_name = gname
                                        need_cnt = need - pot_have
                                    end
                                    break
                                end
                            end
                            if not met then
                                ok = false
                                break
                            end
                            if need_name then
                                min_names[need_name] = (min_names[need_name] or 0) + need_cnt
                            end
                        else
                            local pot_total = 0
                            for _, gname in ipairs(group.names) do
                                pot_total = pot_total + (pot_counts_combined[gname] or 0)
                            end
                            if pot_total < group.amount then
                                local remaining = group.amount - pot_total
                                local bag_total = 0
                                for _, gname in ipairs(group.names) do
                                    bag_total = bag_total + (bag_counts[gname] or 0)
                                end
                                if bag_total < remaining then
                                    ok = false
                                    break
                                end
                                for _, gname in ipairs(group.names) do
                                    local use = math.min(bag_counts[gname] or 0, remaining)
                                    if use > 0 then
                                        min_names[gname] = (min_names[gname] or 0) + use
                                        remaining = remaining - use
                                        if remaining <= 0 then break end
                                    end
                                end
                            end
                        end
                    end
                end

                -- mintags：锅里的不够就从 bag 补一种能提供该 tag 的食材
                if ok and reqs.mintags then
                    for tag, min_val in pairs(reqs.mintags) do
                        local have = 0
                        for name, count in pairs(min_names) do
                            local ing_name = ingredient_aliases[name] or name
                            local data = ingredients[ing_name]
                            if data and data.tags and data.tags[tag] then
                                have = have + count * data.tags[tag]
                            end
                        end
                        if have < min_val then
                            local need = min_val - have
                            local found = false
                            for name, count in pairs(bag_counts) do
                                local ing_name = ingredient_aliases[name] or name
                                local data = ingredients[ing_name]
                                if data and data.tags and data.tags[tag] then
                                    local val = data.tags[tag]
                                    local use = math.min(count, math.ceil(need / val))
                                    if use > 0 then
                                        min_names[name] = (min_names[name] or 0) + use
                                        need = need - use * val
                                        if need <= 0 then
                                            found = true
                                            break
                                        end
                                    end
                                end
                            end
                            if not found then
                                ok = false
                                break
                            end
                        end
                    end
                end

                if ok and reqs.exact_ingredients then
                    for name, count in pairs(pot_counts_combined) do
                        if count > 0 and not IsDeclaredIngredient(reqs, name) then
                            ok = false
                            break
                        end
                    end
                end

                -- slot 限制：实际用到的不同食材种类数
                if ok then
                    local distinct = 0
                    for _, count in pairs(min_names) do
                        if count > 0 then
                            distinct = distinct + 1
                        end
                    end
                    if distinct > max_slots then
                        ok = false
                    end
                end

                -- 最终用最小用量检查 maxnames/maxtags 限制
                if ok then
                    local min_tags = {}
                    for name, count in pairs(min_names) do
                        local ing_name = ingredient_aliases[name] or name
                        local data = ingredients[ing_name]
                        if data and data.tags then
                            for tag, val in pairs(data.tags) do
                                min_tags[tag] = (min_tags[tag] or 0) + val * count
                            end
                        end
                    end
                    ok = CheckRecipeByCounts(item, min_names, min_tags, nil, ingredients)
                end

                if ok then
                    result[item.prefab] = true
                end
            end
        end
    end

    return next(result) and result or nil
end

-- 不可堆叠设备：投影定向搜索（实现见 data/feasibility.lua）
-- 与旧 slot 级回溯语义一致：组合必须在锅/设备槽位里凑满，产物取命中配方中的最高优先级。
-- yield_fn：分片执行挂起点（每若干叶子调用一次）；nil 则一次性算完。
-- env_only=true 时只算环境料理（普通结果已命中缓存，仅需补算环境）。
local function MatchNonStacked(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts, yield_fn, env_only)
    local opts = {
        prefilter = function(item)
            if env_only and not item.is_environment_locked then return false end
            return PrefilterRecipe(item, bag_counts, fixed_counts, pot_counts)
        end,
        check_counts = CheckRecipeByCounts,
        env_dims_fn = Collector.IsEnvCombination,
        env_only = env_only == true,
        yield_fn = yield_fn,
        yield_every = 64,
    }

    local result, combos_map, result_env, env_combos_map = Feasibility.Solve(
        cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots,
        ingredients, ingredient_aliases, pot_counts, opts)

    -- 调试统计：候选料理 / 最终料理（按原版/模组拆分，仅调试开启时输出）
    if Logger.IsEnabled() then
        local cand_vanilla, cand_mod, fin_vanilla, fin_mod = 0, 0, 0, 0
        for _, item in ipairs(all_items) do
            if (cooker_recipes == nil or cooker_recipes[item.prefab])
                and (not env_only or item.is_environment_locked)
                and PrefilterRecipe(item, bag_counts, fixed_counts, pot_counts) then
                if item.is_vanilla then
                    cand_vanilla = cand_vanilla + 1
                else
                    cand_mod = cand_mod + 1
                end
                if (result and result[item.prefab]) or (result_env and result_env[item.prefab]) then
                    if item.is_vanilla then
                        fin_vanilla = fin_vanilla + 1
                    else
                        fin_mod = fin_mod + 1
                    end
                end
            end
        end
        Logger.Logf("[智能锅] 候选料理%d(模组%d+原版%d) 最终料理%d(模组%d+原版%d)",
            cand_mod + cand_vanilla, cand_mod, cand_vanilla, fin_mod + fin_vanilla, fin_mod, fin_vanilla)
    end
    -- env_combos_map 始终返回表（空表也返回，便于 CacheMatch 写入空环境缓存，避免"计算中"卡死）
    return result, combos_map, result_env, env_combos_map
end

function ComboMatcher.Match(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts, use_quantity_matching, has_env)
    if not bag_counts or next(bag_counts) == nil then
        return nil
    end

    fixed_counts = fixed_counts or {}
    pot_counts = pot_counts or {}
    max_slots = max_slots or 4
    ingredients = ingredients or cooking.ingredients
    ingredient_aliases = ingredient_aliases or {}

    -- 查缓存：普通(无指纹) + 环境(带指纹)
    local plain_key = BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, false)
    local env_key = BuildEnvCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching)
    local plain_cached = _match_cache:Get(plain_key)
    local env_cached = _env_match_cache:Get(env_key)

    -- 普通命中但环境 miss（如环境变化）：仅补算环境料理，普通料理用缓存，避免重枚举
    if plain_cached and not env_cached and not use_quantity_matching then
        local _, _, result_env, env_combos_map = MatchNonStacked(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts, nil, true)
        _env_match_cache:Set(env_key, result_env or {})
        if env_combos_map and next(env_combos_map) then
            _env_map_cache:Set(env_key, { combos = env_combos_map, complete = true })
        end
        return Set.Union(plain_cached, result_env)
    end

    if plain_cached or env_cached then
        return Set.Union(plain_cached, env_cached)
    end

    local result, combos_map, result_env, env_combos_map
    if use_quantity_matching then
        result = MatchByQuantity(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts)
    else
        result, combos_map, result_env, env_combos_map = MatchNonStacked(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts)
    end

    _match_cache:Set(plain_key, result or {})           -- 普通：无指纹缓存
    _env_match_cache:Set(env_key, result_env or {})      -- 环境：带指纹缓存
    if not use_quantity_matching then
        _combo_map_cache:Set(plain_key, { combos = combos_map or {}, complete = true })
        _env_map_cache:Set(env_key, { combos = env_combos_map or {}, complete = true })
    end
    -- 返回普通 + 环境合并的可做料理集合
    if result_env and next(result_env) then
        return Set.Union(result, result_env)
    end
    return result
end

-- 空背包无需匹配/缓存（多个缓存入口共用判据）
local function _BagEmpty(bag_counts)
    return not bag_counts or next(bag_counts) == nil
end

-- 分片路径的缓存读写（与同步 Match 共用同一 _match_cache + LRU）
function ComboMatcher.GetCachedMatch(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, has_env)
    if _BagEmpty(bag_counts) then return nil end
    -- 普通 + 环境都命中才合并返回；任一 miss（如环境变化）返回 nil，由上层补算
    local plain_key = BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, false)
    local env_key = BuildEnvCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching)
    local plain_cached = _match_cache:Get(plain_key)
    local env_cached = _env_match_cache:Get(env_key)
    if plain_cached and env_cached then
        return Set.Union(plain_cached, env_cached)
    end
    return nil
end

function ComboMatcher.CacheMatch(result, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, combos_map, complete, has_env, result_env, env_combos_map)
    if _BagEmpty(bag_counts) then
        return
    end
    local plain_key = BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, false)
    local env_key = BuildEnvCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching)
    -- result 仅在传入时写入（env_only 补算场景 result 为 nil，保留已有普通缓存）
    if result ~= nil then
        _match_cache:Set(plain_key, result or {})
    end
    _env_match_cache:Set(env_key, result_env or {})
    if combos_map ~= nil and combos_map ~= false and next(combos_map) then
        ComboMatcher.CacheCombosMap(combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete, has_env)
    end
    -- 环境组合映射始终写入（空表也写，表示"当前环境无环境料理组合"，避免误判不完整导致弹窗"计算中"）
    if env_combos_map ~= nil and env_combos_map ~= false then
        ComboMatcher.CacheEnvCombosMap(env_combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete)
    end
end

ComboMatcher.CheckRecipeByCounts = CheckRecipeByCounts

-- 分片匹配任务：把回溯拆成时间片执行，避免单次阻塞主线程（算法不变，精度与同步一致）
-- Step(budget_ms)/IsDone/GetResult/Cancel
local YIELD_EVERY = 64

-- 清空分片任务的结果字段（构造与协程出错路径共用）
local function _ResetTaskResults(self)
    self._result = nil
    self._combos = nil
    self._result_env = nil
    self._env_combos = nil
    self._partial_result = nil
    self._partial_combos = nil
    self._partial_result_env = nil
    self._partial_env_combos = nil
end

local MatchTask = Class(function(self)
    self._co = nil
    self._done = false
    _ResetTaskResults(self)
    self._canceled = false
    self._slice_deadline = 0
end)

function MatchTask:Init(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts, use_quantity_matching)
    ingredients = ingredients or cooking.ingredients  -- 普通锅未传 brewingredients 时回退
    ingredient_aliases = ingredient_aliases or {}
    fixed_counts = fixed_counts or {}
    pot_counts = pot_counts or {}
    max_slots = max_slots or 4

    local self_ = self
    local function make_yield_fn()
        local count = 0
        return function(current_result, current_combos, current_result_env, current_env_combos)
            count = count + 1
            if count >= YIELD_EVERY then
                count = 0
                if os.clock() * 1000 >= self_._slice_deadline then
                    coroutine.yield(current_result, current_combos, current_result_env, current_env_combos)
                end
            end
        end
    end

    -- 普通料理组合映射已完整(complete=true)时才只补算环境料理（env_only），
    -- 避免"部分结果"（如空锅计算中被放料打断产生的部分缓存）被误判为已完整，导致普通料理不补齐。
    local env_only = false
    if not use_quantity_matching then
        local plain_key = BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, false)
        local map_entry = _combo_map_cache:Get(plain_key)
        env_only = map_entry ~= nil and map_entry.complete == true
    end
    self._env_only = env_only

    self._co = coroutine.create(function()
        local result, combos_map, result_env, env_combos_map
        if use_quantity_matching then
            result = MatchByQuantity(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts)
        else
            result, combos_map, result_env, env_combos_map = MatchNonStacked(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts, make_yield_fn(), env_only)
        end
        self._result = result
        self._combos = combos_map
        self._result_env = result_env
        self._env_combos = env_combos_map
    end)
    return self
end

function MatchTask:Step(budget_ms)
    if self._done or self._canceled then
        return true
    end
    self._slice_deadline = os.clock() * 1000 + (budget_ms or 3)
    local ok, partial, partial_combos, partial_result_env, partial_env_combos = coroutine.resume(self._co)
    if not ok then
        self._done = true
        _ResetTaskResults(self)
        Logger.Logf("[智能锅] 分片匹配协程出错: %s", tostring(partial))
        return true
    end
    if partial ~= nil then
        self._partial_result = partial
    end
    if partial_combos ~= nil then
        self._partial_combos = partial_combos
    end
    if partial_result_env ~= nil then
        self._partial_result_env = partial_result_env
    end
    if partial_env_combos ~= nil then
        self._partial_env_combos = partial_env_combos
    end
    if coroutine.status(self._co) == "dead" then
        self._done = true
        self._partial_result = self._result
        self._partial_combos = self._combos
        self._partial_result_env = self._result_env
        self._partial_env_combos = self._env_combos
    end
    return self._done
end

function MatchTask:IsDone()
    return self._done or self._canceled
end

-- 是否为"仅补算环境料理"任务（普通料理结果已缓存，只重算环境部分）
function MatchTask:IsEnvOnly()
    return self._env_only == true
end

function MatchTask:GetPartialResult()
    if self._canceled or self._partial_result == nil then
        return nil
    end
    return next(self._partial_result) and self._partial_result or nil
end

function MatchTask:GetPartialCombos()
    if self._canceled or self._partial_combos == nil then
        return nil
    end
    return self._partial_combos
end

function MatchTask:GetPartialResultEnv()
    if self._canceled or self._partial_result_env == nil then
        return nil
    end
    return next(self._partial_result_env) and self._partial_result_env or nil
end

function MatchTask:GetPartialEnvCombos()
    if self._canceled or self._partial_env_combos == nil then
        return nil
    end
    return self._partial_env_combos
end

function MatchTask:GetResult()
    if self._done and self._result ~= nil then
        return next(self._result) and self._result or nil
    end
    return nil
end

function MatchTask:Cancel()
    self._canceled = true
    self._co = nil
    self._result = nil
    self._combos = nil
    self._result_env = nil
    self._env_combos = nil
end

local MATCH_TASK_TYPE_THRESHOLD = 10

function ComboMatcher.ShouldUseTask(bag_counts, fixed_counts, max_slots, use_quantity_matching)
    if use_quantity_matching then
        return false  -- 数量匹配走贪心，本就快
    end
    local total_fixed = 0
    for _, c in pairs(fixed_counts or {}) do
        total_fixed = total_fixed + c
    end
    local free_slots = (max_slots or 4) - total_fixed
    if free_slots <= 0 then
        return false
    end
    local num_types = 0
    for _ in pairs(bag_counts or {}) do
        num_types = num_types + 1
    end
    return num_types >= MATCH_TASK_TYPE_THRESHOLD
end

function ComboMatcher.CreateMatchTask(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts, use_quantity_matching)
    local task = MatchTask()
    task:Init(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts, use_quantity_matching)
    return task
end

-- ============ 组合→料理映射缓存 ============

-- 查询组合映射（普通无指纹 + 环境带指纹，合并返回）；还原逻辑无需感知环境差异
function ComboMatcher.GetCachedCombosMap(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, has_env)
    if _BagEmpty(bag_counts) then return nil end
    local plain_key = BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, false)
    local env_key = BuildEnvCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching)
    local plain = _combo_map_cache:Get(plain_key)
    local env = _env_map_cache:Get(env_key)
    if not plain and not env then
        return nil
    end
    local merged = {}
    if plain then for k, v in pairs(plain.combos or {}) do merged[k] = v end end
    if env then for k, v in pairs(env.combos or {}) do merged[k] = v end end
    -- 普通 + 环境组合映射都完整才算完整；任一 miss（环境变化）返回 false，由上层分片补齐
    local complete = (plain and plain.complete == true) and (env and env.complete == true)
    return { combos = merged, complete = complete }
end

-- 写入普通组合映射缓存；complete 默认 true；仅不可堆叠路径使用（数量匹配无组合枚举）
function ComboMatcher.CacheCombosMap(combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete, has_env)
    if use_quantity_matching or _BagEmpty(bag_counts) then
        return
    end
    if combos_map == nil or next(combos_map) == nil then
        return
    end
    local key = BuildCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, false)
    local existing = _combo_map_cache:Get(key)
    if existing and existing.complete then
        return  -- 已有完整结果，不覆盖
    end
    _combo_map_cache:Set(key, { combos = combos_map, complete = complete ~= false })
end

-- 写入环境组合映射缓存（带环境指纹 key）
function ComboMatcher.CacheEnvCombosMap(env_combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete)
    if use_quantity_matching or _BagEmpty(bag_counts) then
        return
    end
    if env_combos_map == nil then
        return
    end
    local key = BuildEnvCacheKey(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching)
    local existing = _env_map_cache:Get(key)
    if existing and existing.complete then
        return  -- 已有完整结果，不覆盖
    end
    _env_map_cache:Set(key, { combos = env_combos_map, complete = complete ~= false })
end

-- 从映射缓存还原"能做的料理集合"（每个组合取最高优先级）
function ComboMatcher.GetRecipesFromCombosMap(cache_entry)
    if not cache_entry then return nil end
    return CombineCombosToSet(cache_entry.combos)
end

-- ============ 单料理「全部可做组合」（弹窗按需枚举） ============

-- 单次最多收集的组合数：由玩家配置决定（Config.combo_calc_limit，0 = 全量）
-- 兜底 20000：基准脚本用桩配置，不会加载 config_manager
local DEFAULT_CALC_LIMIT = 20000
local function CalcLimit()
    local n = Config.combo_calc_limit
    if n == nil then return DEFAULT_CALC_LIMIT end
    if n <= 0 then return math.huge end
    return n
end

function ComboMatcher.BuildDishComboKey(item, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots)
    local key = item.prefab .. "|" .. BuildCacheKey(bag_counts, fixed_counts, pot_counts,
        cooker_recipes, max_slots, false, false)
    if item.is_environment_locked then
        local fp = Logger.GetEnvFingerprintForDim(item.env_dim)
        if fp then key = key .. "|" .. fp end
    end
    return key
end

-- 返回 (组合列表或 nil, 是否命中缓存, 是否被截断)
function ComboMatcher.GetCachedDishCombos(key)
    local entry = _dish_combo_cache:Get(key)
    if entry == nil then return nil, false, false end
    return entry.combos, true, entry.truncated == true
end

local function EnumOptions(bag_counts, fixed_counts, pot_counts, extra)
    local opts = {
        prefilter = function(item)
            return PrefilterRecipe(item, bag_counts, fixed_counts, pot_counts)
        end,
        check_counts = CheckRecipeByCounts,
        env_dims_fn = Collector.IsEnvCombination,
    }
    if extra then
        for k, v in pairs(extra) do opts[k] = v end
    end
    return opts
end

-- 两个入口共用的参数归一化 + 缓存 key
local function PrepareDishEnum(target_item, bag_counts, fixed_counts, pot_counts,
                               ingredient_aliases, ingredients, max_slots, cooker_recipes)
    if not target_item or not bag_counts or next(bag_counts) == nil then return nil end
    fixed_counts = fixed_counts or {}
    pot_counts = pot_counts or {}
    return {
        key = ComboMatcher.BuildDishComboKey(target_item, bag_counts, fixed_counts, pot_counts,
            cooker_recipes, max_slots or 4),
        fixed_counts = fixed_counts,
        pot_counts = pot_counts,
        ingredient_aliases = ingredient_aliases or {},
        ingredients = ingredients or cooking.ingredients,
        max_slots = max_slots or 4,
    }
end

-- 一次性枚举（基准/脚本用）：结果按 料理 + 背包/锅状态 缓存
function ComboMatcher.EnumDishCombos(cooker, all_items, target_item, bag_counts, fixed_counts,
                                     cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts)
    local p = PrepareDishEnum(target_item, bag_counts, fixed_counts, pot_counts,
        ingredient_aliases, ingredients, max_slots, cooker_recipes)
    if not p then return nil end

    local cached, hit = ComboMatcher.GetCachedDishCombos(p.key)
    if hit then return cached end

    local combos = Feasibility.EnumCombos(cooker, all_items, target_item, bag_counts, p.fixed_counts,
        cooker_recipes, p.max_slots, p.ingredients, p.ingredient_aliases, p.pot_counts,
        EnumOptions(bag_counts, p.fixed_counts, p.pot_counts))
    if combos ~= nil and #combos == 0 then combos = nil end
    _dish_combo_cache:Set(p.key, { combos = combos, truncated = false })
    return combos
end

-- 分片枚举任务：每次 Step 只跑到时间预算就用 coroutine 交还，剩余部分由调用方按帧续跑。
-- 完成（或达到配置的计算上限被截断）后写入缓存，避免重复计算。
local DishComboTask = {}
DishComboTask.__index = DishComboTask

function DishComboTask:GetResult() return self._out end
function DishComboTask:GetCount() return #self._out end
function DishComboTask:IsDone() return self._done end
function DishComboTask:IsTruncated() return self._truncated end

function DishComboTask:Step(budget_ms)
    if self._done then return true end
    self._deadline = os.clock() * 1000 + (budget_ms or 3)
    local ok, err = coroutine.resume(self._co)
    if not ok then
        Logger.Logf("[智能锅] 组合枚举异常: %s", tostring(err))
        self._done = true
    end
    if self._done and not self._no_cache then
        local list = #self._out > 0 and self._out or nil
        _dish_combo_cache:Set(self.key, { combos = list, truncated = self._truncated })
    end
    return self._done
end

function ComboMatcher.CreateDishComboTask(cooker, all_items, target_item, bag_counts, fixed_counts,
                                          cooker_recipes, max_slots, ingredients, ingredient_aliases, pot_counts)
    local p = PrepareDishEnum(target_item, bag_counts, fixed_counts, pot_counts,
        ingredient_aliases, ingredients, max_slots, cooker_recipes)
    if not p then return nil end

    local limit = CalcLimit()
    local task = setmetatable({
        key = p.key,
        prefab = target_item.prefab,
        _out = {},
        _done = false,
        _truncated = false,
        _deadline = 0,
        -- 全量档结果可能达数十万条，不写缓存：调用方须保留任务本身作为唯一副本
        _no_cache = limit == math.huge,
    }, DishComboTask)

    local opts = EnumOptions(bag_counts, p.fixed_counts, p.pot_counts, {
        out = task._out,
        max_combos = limit,
        yield_every = 64,
        yield_fn = function()
            if os.clock() * 1000 >= task._deadline then coroutine.yield() end
        end,
    })

    task._co = coroutine.create(function()
        local _, truncated = Feasibility.EnumCombos(cooker, all_items, target_item, bag_counts,
            p.fixed_counts, cooker_recipes, p.max_slots, p.ingredients, p.ingredient_aliases,
            p.pot_counts, opts)
        task._truncated = truncated == true
        task._done = true
    end)
    task._deadline = os.clock() * 1000
    coroutine.resume(task._co)
    return task
end

return ComboMatcher
