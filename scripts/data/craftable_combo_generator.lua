local cooking = require("cooking")
local ComboMatcher = require("data/combo_matcher")
local Logger = require("debug/logger")
local Lru = require("utils/lru_cache")
local TagSum = require("data/ingredient_tag_sum")

local CheckRecipeByCounts = ComboMatcher.CheckRecipeByCounts

local NEGATIVE = false
local _combo_cache = Lru.new()

local function CacheGet(key)
    local cached = _combo_cache:Get(key)
    return cached ~= NEGATIVE and cached or nil
end

local function CacheSet(key, value)
    _combo_cache:Set(key, value or NEGATIVE)
end

local function BuildComboCacheKey(recipe_item, bag_counts, pot_counts, raw_bag_counts, use_quantity_matching)
    local cache_key = recipe_item.prefab .. "|q" .. (use_quantity_matching and "1" or "0") .. "|"
    local keys = {}
    for k, v in pairs(bag_counts) do keys[#keys + 1] = "b" .. k .. "=" .. v end
    for k, v in pairs(pot_counts or {}) do keys[#keys + 1] = "p" .. k .. "=" .. v end
    for k, v in pairs(raw_bag_counts or {}) do keys[#keys + 1] = "r" .. k .. "=" .. v end
    table.sort(keys)
    cache_key = cache_key .. table.concat(keys, ";")
    if recipe_item.is_environment_locked then
        local fp = Logger.GetEnvFingerprintForDim(recipe_item.env_dim)
        if fp then
            cache_key = cache_key .. "|" .. fp
        end
    end
    return cache_key
end

local function TestRecipeByCounts(cooker, recipe_item, sorted_defs, names, tags)
    if recipe_item.recipe_def == nil or recipe_item.recipe_def.test == nil then
        return false
    end
    local recipe_prefab = recipe_item.prefab

    if sorted_defs then
        for _, entry in ipairs(sorted_defs) do
            if entry.def ~= nil and entry.def.test ~= nil then
                local ok, r = pcall(entry.def.test, cooker, names, tags)
                if not ok then
                    Logger.Logf("[智能锅] TestRecipeByCounts: recipe=%s test 调用报错: %s", entry.prefab, tostring(r))
                end
                if ok and r then
                    local same_priority = (entry.def.priority or 0) == (recipe_item.recipe_def.priority or 0)
                    local matched = entry.prefab == recipe_prefab or same_priority
                    return matched
                end
            end
        end
        return false
    else
        local st, ret = pcall(recipe_item.recipe_def.test, cooker, names, tags)
        if not st then
            Logger.Logf("[智能锅] TestRecipeByCounts: recipe=%s test 调用报错: %s", recipe_prefab, tostring(ret))
        end
        return st and ret
    end
end

local function BuildQuantityCombo(recipe_item, bag_counts, pot_counts, cooker, max_slots, ingredients, ingredient_aliases, sorted_defs)
    local reqs = recipe_item.recipe_requirements
    if not reqs then
        return nil
    end

    local provided = {}
    for name, count in pairs(pot_counts or {}) do
        if count > 0 then provided[name] = count end
    end
    local function provided_count(name)
        return provided[name] or 0
    end
    local function bag_count(name)
        return bag_counts[name] or 0
    end

    local combo = {}
    local chosen = {}
    local function add_combo(name, count)
        combo[name] = (combo[name] or 0) + count
    end
    local function add_chosen(name, count)
        chosen[name] = (chosen[name] or 0) + count
    end
    local function have(name)
        return provided_count(name) + (chosen[name] or 0)
    end

    if reqs.minnames then
        for name, min_count in pairs(reqs.minnames) do
            add_combo(name, min_count)
            local need = min_count - have(name)
            if need > 0 then
                if bag_count(name) < need then
                    return nil
                end
                add_chosen(name, need)
            end
        end
    end

    if reqs.analog_groups then
        for _, group in ipairs(reqs.analog_groups) do
            local have = 0
            for _, gname in ipairs(group.names) do
                have = have + provided_count(gname) + (chosen[gname] or 0)
            end
            if have < group.amount then
                local need = group.amount - have
                for _, gname in ipairs(group.names) do
                    local take = math.min(bag_count(gname), need)
                    if take > 0 then
                        add_chosen(gname, take)
                        add_combo(gname, take)
                        need = need - take
                        if need <= 0 then break end
                    end
                end
                if need > 0 then
                    return nil
                end
            end
        end
    end

    if reqs.mintags then
        for tag, min_val in pairs(reqs.mintags) do
            local have = 0
            for name in pairs(combo) do
                local ing_name = ingredient_aliases and ingredient_aliases[name] or name
                local data = ingredients and ingredients[ing_name]
                if data ~= nil and data.tags ~= nil and data.tags[tag] ~= nil then
                    have = have + have(name) * data.tags[tag]
                end
            end
            if have < min_val then
                local need = min_val - have
                local found = false
                local bag_list = {}
                for name, _ in pairs(bag_counts) do table.insert(bag_list, name) end
                table.sort(bag_list)
                for _, name in ipairs(bag_list) do
                    local ing_name = ingredient_aliases and ingredient_aliases[name] or name
                    local data = ingredients and ingredients[ing_name]
                    if data ~= nil and data.tags ~= nil and data.tags[tag] ~= nil then
                        local val = data.tags[tag]
                        local take = math.min(bag_count(name), math.ceil(need / val))
                        add_chosen(name, take)
                        add_combo(name, take)
                        need = need - take * val
                        if need <= 0 then
                            found = true
                            break
                        end
                    end
                end
                if not found then
                    return nil
                end
            end
        end
    end

    local verify = {}
    for name, count in pairs(provided) do verify[name] = count end
    for name, count in pairs(chosen) do verify[name] = (verify[name] or 0) + count end
    local names, tags = TagSum.NamesTags(verify, ingredient_aliases, ingredients)
    if recipe_item.recipe_def ~= nil and recipe_item.recipe_def.test ~= nil then
        if not TestRecipeByCounts(cooker, recipe_item, sorted_defs, names, tags) then
            return nil
        end
    else
        if not CheckRecipeByCounts(recipe_item, names, tags, nil, ingredients) then
            return nil
        end
    end

    local distinct = 0
    for _, count in pairs(combo) do
        if count > 0 then distinct = distinct + 1 end
    end
    if distinct > max_slots then
        return nil
    end

    local result = {}
    for name, count in pairs(combo) do
        if count > 0 then
            table.insert(result, { prefab = name, count = count })
        end
    end
    table.sort(result, function(a, b) return a.prefab < b.prefab end)
    return result
end

local ComboGen = {}

function ComboGen.ClearCache()
    _combo_cache:Clear()
end

function ComboGen.GetRecipeCraftableCombos(db, recipe_item, bag_counts, pot_counts, cooker, max_slots, use_quantity_matching, raw_bag_counts, sorted_defs)
    if not recipe_item or not bag_counts or next(bag_counts) == nil then
        return nil
    end

    local cache_key = BuildComboCacheKey(recipe_item, bag_counts, pot_counts, raw_bag_counts, use_quantity_matching)
    if _combo_cache:Get(cache_key) ~= nil then
        return CacheGet(cache_key)
    end

    local reqs = recipe_item.recipe_requirements
    if not reqs then return nil end

    local ingredients = (recipe_item.is_brewer and db._brewer_ingredients) or cooking.ingredients

    if not use_quantity_matching then
        return nil
    end

    raw_bag_counts = raw_bag_counts or bag_counts
    local combo = BuildQuantityCombo(recipe_item, bag_counts, pot_counts, cooker, max_slots or 4, ingredients, db._ingredient_aliases, sorted_defs)
    if combo then
        local portions = math.huge
        for _, entry in ipairs(combo) do
            local available = (pot_counts[entry.prefab] or 0) + (raw_bag_counts[entry.prefab] or bag_counts[entry.prefab] or 0)
            if entry.count > 0 then
                portions = math.min(portions, math.floor(available / entry.count))
            end
        end
        portions = math.max(1, portions)
        local r = { { ingredients = combo, portions = portions } }
        CacheSet(cache_key, r)
        return r
    end
    CacheSet(cache_key, nil)
    return nil
end

return ComboGen
