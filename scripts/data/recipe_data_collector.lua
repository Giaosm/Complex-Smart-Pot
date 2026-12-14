local cooking = require("cooking")
local Analyzer = require("data/recipe_requirement_analyzer")
local ResolveIcon = require("utils/resolveinventoryitemassets")

local _vanilla_recipes = {}
do
    local cookbook_recipes = cooking.cookbook_recipes
    if cookbook_recipes then
        for _, cat in ipairs({"cookpot", "portablecookpot"}) do
            local recipes = cookbook_recipes[cat]
            if recipes then
                for prefab, _ in pairs(recipes) do
                    _vanilla_recipes[prefab] = true
                end
            end
        end
    end
end

local function _ResolveFoodIcon(prefab, cookbook_tex, cookbook_atlas)
    local tex, atlas = ResolveIcon(prefab)
    if atlas then
        return tex, atlas
    end
    return cookbook_tex or (prefab .. ".tex"),
           cookbook_atlas or "images/inventoryimages/" .. prefab .. ".xml"
end

local function _BuildRecipeItem(prefab, recipe_def, category, extra)
    extra = extra or {}
    local name_key = string.upper(prefab)
    local name = STRINGS.NAMES[name_key]
    if name == nil or name == "" then
        name = prefab
    end

    local atlas_override = extra.atlas_override
    local food_tex, food_atlas = _ResolveFoodIcon(
        prefab,
        recipe_def.cookbook_tex,
        atlas_override or recipe_def.cookbook_atlas
    )

    local rd = recipe_def
    local has_buff = extra.has_buff
    if has_buff == nil then
        has_buff = (rd.temperature ~= nil and rd.temperature ~= 0)
            or rd.oneatenfn ~= nil
            or (rd.chargevalue ~= nil and rd.chargevalue ~= 0)
    end

    local item = {
        prefab      = prefab,
        name        = name,
        category    = category,
        recipe_def  = recipe_def,
        food_atlas  = food_atlas,
        food_tex    = food_tex,
        health      = recipe_def.health or 0,
        hunger      = recipe_def.hunger or 0,
        sanity      = recipe_def.sanity or 0,
        thirst      = recipe_def.thirst,
        has_buff    = has_buff,
        defaultsorthash = hash(prefab),
        recipe_requirements = extra.recipe_requirements,
    }

    if extra.is_vanilla ~= nil then item.is_vanilla = extra.is_vanilla end
    if extra.is_brewer then item.is_brewer = true end
    if extra.is_myth then item.is_myth = true end

    return item
end

local function _ComputeMaxTagValues(ingredients)
    local max_vals = {}
    for name, data in pairs(ingredients) do
        if data.tags then
            for tag, val in pairs(data.tags) do
                local cur = max_vals[tag] or 0
                if val > cur then
                    max_vals[tag] = val
                end
            end
        end
    end
    return max_vals
end

local function _BuildMythRequirements(prefab, myth_recipes)
    if not myth_recipes or not myth_recipes[prefab] or not myth_recipes[prefab].recipe then
        return nil
    end
    local minnames = {}
    for ingredient, count in pairs(myth_recipes[prefab].recipe) do
        minnames[ingredient] = count
    end
    return { minnames = minnames, mintags = {}, maxtags = {} }
end

local function _by_hash(a, b)
    return a.defaultsorthash < b.defaultsorthash
end

local function _EnsureCategory(db, category)
    if db.categories[category] == nil then
        db.categories[category] = {}
    end
    return db.categories[category]
end

local function _BuildExisting(db)
    local existing = {}
    for _, item in ipairs(db.all) do
        existing[item.prefab] = true
    end
    return existing
end

local function _InsertItem(db, category, item, with_mod)
    table.insert(db.categories[category], item)
    if with_mod ~= false then
        table.insert(db.categories["mod"], item)
    end
    table.insert(db.all, item)
end

local function _BuildRecipeMatchDef(data)
    local minnames = {}
    for ingredient, count in pairs(data.recipe) do
        minnames[ingredient] = count
    end

    local analog_groups = nil
    if data.alternative_recipe ~= nil then
        analog_groups = {}
        for _, alt_group in ipairs(data.alternative_recipe) do
            local group = { names = {}, amount = 1 }
            local first_count = nil
            for ing_name, ing_count in pairs(alt_group) do
                table.insert(group.names, ing_name)
                if first_count == nil then
                    first_count = ing_count
                end
            end
            group.amount = first_count or 1
            if #group.names > 0 then
                table.insert(analog_groups, group)
            end
        end
        if #analog_groups == 0 then
            analog_groups = nil
        end
    end

    return minnames, analog_groups
end

local function _BuildRequirements(db, item, test, ingredients)
    if test ~= nil then
        item.recipe_requirements = Analyzer.Analyze(test, ingredients)
    end
    Analyzer.BuildRequirementsIndex(item)
    return item
end

local _CRISPY_NUTS_SEASONAL = {
    nuts_dumpling = true,
    nuts_mungbean_soup = true,
    nuts_sweetpotato_soup = true,
    nuts_mistypine = true,
    nuts_osmanthus = true,
    nuts_osmanthus2 = true,
}

local _ENV_RECIPES = {
    { dim = "season+moon", tags = { petals_legion = 2, decoration = 1, sweetener = 1 } },
    { dim = "moon", tags = { petals_legion = 2, decoration = 1, sweetener = 1 } },
    { dim = "season+moon", tags = { petals_legion = 2, decoration = 1, frozen = 1 } },
    { dim = "moon", tags = { petals_legion = 2, decoration = 1, frozen = 1 } },
    { dim = "moon", names_or = { { "red_cap", "red_cap_cooked" } }, tags = { monster = 1, decoration = 1 } },
    { dim = "season", names = { pinecone = 1, corn = 1, carrot = 1 }, tags = { meat = 1 } },
    { dim = "season", names = { pinecone = 1 }, names_eq = { watermelon = 2 }, tags = { frozen = 1 } },
    { dim = "season", names = { pinecone = 1, carrot = 1 }, names_eq = { pumpkin = 2 } },
    { dim = "season", names = { pinecone = 1 }, names_eq = { pumpkin = 2 }, tags = { sweetener = 1 } },
    { dim = "season", names = { pinecone = 1 }, names_or = { { "pumpkin", "pumpkin_cooked" } }, names_eq = { petals_orchid = 1 }, tags = { sweetener = 1 } },
}

local function _EnvironmentDimension(item)
    local rd = item.recipe_def
    if rd and rd.cook_cant and type(rd.cook_cant) == "string" and rd.cook_cant:find("专属") then
        local cant = rd.cook_cant
        if cant:find("秋季满月") then return "season+moon" end
        if cant:find("满月") or cant:find("新月") then return "moon" end
        return "season+moon"
    end
    if _CRISPY_NUTS_SEASONAL[item.prefab] then
        if _G.TUNING and _G.TUNING.SEASONAL_FOOD == true then return nil end
        return "season"
    end
    return nil
end

local function _IsEnvironmentLocked(item)
    return _EnvironmentDimension(item) ~= nil
end

local function _EnvRecipeMatches(names, tags, rec)
    if rec.names then
        for ing, need in pairs(rec.names) do
            if (names[ing] or 0) < need then
                return false
            end
        end
    end
    if rec.names_eq then
        for ing, need in pairs(rec.names_eq) do
            if (names[ing] or 0) < need then
                return false
            end
        end
    end
    if rec.names_or then
        for _, group in ipairs(rec.names_or) do
            local ok = false
            for _, ing in ipairs(group) do
                if (names[ing] or 0) >= 1 then
                    ok = true
                    break
                end
            end
            if not ok then
                return false
            end
        end
    end
    if rec.tags then
        for tag, need in pairs(rec.tags) do
            if (tags[tag] or 0) < need then
                return false
            end
        end
    end
    return true
end

local function _CountsToNamesTags(bag_counts, fixed_counts, pot_counts, ingredients)
    local names = {}
    local tags = {}
    local function add(counts)
        for ing, n in pairs(counts or {}) do
            names[ing] = (names[ing] or 0) + n
            local data = ingredients[ing]
            if data and data.tags then
                for tag in pairs(data.tags) do
                    tags[tag] = (tags[tag] or 0) + n
                end
            end
        end
    end
    add(bag_counts)
    add(fixed_counts)
    add(pot_counts)
    return names, tags
end

local Collector = {}

local function _CollectRecipeItem(db, seen, cat, prefab, recipe_def)
    local item = _BuildRecipeItem(prefab, recipe_def, cat, {
        is_vanilla = _vanilla_recipes[prefab] or false,
    })
    _BuildRequirements(db, item, recipe_def.test, cooking.ingredients)
    seen[prefab] = item
    _InsertItem(db, cat, item, not item.is_vanilla)
end

local function CollectVanilla(db)
    local cooker_recipes = cooking.recipes
    if cooker_recipes == nil then
        return false
    end

    local seen = {}
    local device_categories = {}
    local excluded = {}
    local spicer_recipes = cooker_recipes["xd_yunxiao_portable_spicer"]
    if spicer_recipes ~= nil then
        for prefab in pairs(spicer_recipes) do
            excluded[prefab] = true
        end
    end
    for cooker, recipes in pairs(cooker_recipes) do
        if cooker ~= "portablespicer" and cooker ~= "xd_yunxiao_portable_spicer" and recipes ~= nil then
            local cat = cooker
            device_categories[cat] = true
            _EnsureCategory(db, cat)
            for prefab, recipe_def in pairs(recipes) do
                if not seen[prefab] and not excluded[prefab] then
                    _CollectRecipeItem(db, seen, cat, prefab, recipe_def)
                end
            end
        end
    end

    local cookbook_recipes = cooking.cookbook_recipes
    if cookbook_recipes ~= nil then
        for category, recipes in pairs(cookbook_recipes) do
            local cat = category or "cookpot"
            if not device_categories[cat] then
                _EnsureCategory(db, cat)
                for prefab, recipe_def in pairs(recipes) do
                    if not recipe_def.no_cookbook and not excluded[prefab] then
                        if seen[prefab] then
                            local list = db.categories[cat]
                            local already = false
                            for _, it in ipairs(list) do
                                if it == seen[prefab] then already = true break end
                            end
                            if not already then
                                table.insert(list, seen[prefab])
                            end
                        else
                            _CollectRecipeItem(db, seen, cat, prefab, recipe_def)
                        end
                    end
                end
            end
        end
    end

    return true
end

function Collector.CollectBrewer(db)
    local hof_brewing = _G.package.loaded["hof_brewing"]
    if not hof_brewing or not hof_brewing.brewbook_recipes then
        return false
    end

    local brewingredients = hof_brewing.brewingredients
    if not brewingredients then
        return false
    end

    db._brewer_ingredients = brewingredients
    db._brewer_max_tag_values = _ComputeMaxTagValues(brewingredients)

    local existing = _BuildExisting(db)
    for category, recipes in pairs(hof_brewing.brewbook_recipes) do
        _EnsureCategory(db, category)
        for prefab, recipe_def in pairs(recipes) do
            if not recipe_def.no_brewbook and not existing[prefab] then
                existing[prefab] = true
                local item = _BuildRecipeItem(prefab, recipe_def, category, {
                    atlas_override = recipe_def.brewbook_atlas,
                    is_brewer = true,
                })
                _BuildRequirements(db, item, recipe_def.test, brewingredients)
                _InsertItem(db, category, item)
            end
        end
    end
    return true
end

function Collector.CollectMyth(db)
    local pill_refining = rawget(_G, "MYTH_PillRefining")
    if not pill_refining then
        return false
    end

    _EnsureCategory(db, "alchmy_fur")
    local existing = _BuildExisting(db)

    local myth_recipes = _G.TUNING and _G.TUNING.MYTH_PILL_RECIPES

    if myth_recipes then
        for _, item in ipairs(db.all) do
            if item.recipe_requirements == nil then
                item.recipe_requirements = _BuildMythRequirements(item.prefab, myth_recipes)
                Analyzer.BuildRequirementsIndex(item)
            end
        end
    end

    local function collect_from(source_table)
        if not source_table then return end
        for prefab, recipe_def in pairs(source_table) do
            if not existing[prefab] then
                existing[prefab] = true
                local item = _BuildRecipeItem(prefab, recipe_def, "alchmy_fur", {
                    has_buff = true,
                    is_vanilla = false,
                    is_myth = true,
                    recipe_requirements = _BuildMythRequirements(prefab, myth_recipes),
                })
                Analyzer.BuildRequirementsIndex(item)
                _InsertItem(db, "alchmy_fur", item)
            end
        end
    end

    collect_from(pill_refining)
    return true
end

function Collector.CollectXd(db)
    local xd_pill_recipes = _G.TUNING and _G.TUNING.XD_PILL_RECIPES
    if not xd_pill_recipes then
        return false
    end

    for device, recipes in pairs(xd_pill_recipes) do
        _EnsureCategory(db, device)
        local seen = {}
        for prefab, data in pairs(recipes) do
            if not seen[prefab] and data.recipe then
                seen[prefab] = true

                local minnames, analog_groups = _BuildRecipeMatchDef(data)

                local reqs = {
                    minnames = minnames,
                    mintags = {},
                    maxtags = {},
                }
                if analog_groups then
                    reqs.analog_groups = analog_groups
                end

                local item = _BuildRecipeItem(prefab, {}, device, {
                    recipe_requirements = reqs,
                    has_buff = true,
                    is_vanilla = false,
                })
                item.device = device
                Analyzer.BuildRequirementsIndex(item)
                _InsertItem(db, device, item)
            end
        end
    end
    return true
end

local LJ_DEVICE = "lj_alchemy_furnace"

local LJ_FUEL_PATTERN = "^lj_%a+_flame$"
local LJ_FUEL_SPLIT_PATTERN = "^lj_%a+_flame_split$"

local _lj_fuel_list

local function GetLjFuelPrefabs()
    if _lj_fuel_list == nil then
        local list = {}
        local prefabs = _G.Prefabs
        if prefabs ~= nil then
            for name in pairs(prefabs) do
                if type(name) == "string"
                    and (name:match(LJ_FUEL_PATTERN) or name:match(LJ_FUEL_SPLIT_PATTERN)) then
                    table.insert(list, name)
                end
            end
        end
        if #list == 0 then
            return list
        end
        table.sort(list)
        _lj_fuel_list = list
    end
    return _lj_fuel_list
end

function Collector.GetLjAlchemyDefs()
    local loaded = _G.package and _G.package.loaded
    local defs = loaded and loaded["main/config/lj_alchemy_defs"]
    if defs ~= nil and defs.recipes ~= nil then
        return defs
    end
    return nil
end

function Collector.BuildLjRecipeMap(defs)
    local map = {}
    if defs == nil or defs.recipes == nil then
        return map
    end
    for _, recipe in ipairs(defs.recipes) do
        if recipe.product ~= nil and recipe.ingredients ~= nil and recipe.enabled ~= false then
            map[recipe.product] = {
                recipe = recipe.ingredients,
                alternative_recipe = recipe.oneof,
                lj_recipe = recipe,
            }
        end
    end
    return map
end

function Collector.CollectLj(db)
    local defs = Collector.GetLjAlchemyDefs()
    if defs == nil then
        return false
    end

    local fuel_prefabs = GetLjFuelPrefabs()
    if #fuel_prefabs == 0 then
        return false
    end

    local recipe_map = Collector.BuildLjRecipeMap(defs)
    db._lj_recipes = recipe_map
    _EnsureCategory(db, LJ_DEVICE)
    local existing = _BuildExisting(db)

    for prefab, data in pairs(recipe_map) do
        if not existing[prefab] then
            existing[prefab] = true

            local minnames, analog_groups = _BuildRecipeMatchDef(data)

            local reqs = {
                minnames = minnames,
                mintags = {},
                maxtags = {},
                exact_ingredients = true,
                fuel = {
                    count = 1,
                    prefabs = fuel_prefabs,
                    prefab = "lj_alchemy_flame",
                    celestial = data.lj_recipe and data.lj_recipe.celestial == true,
                },
            }
            if analog_groups then
                reqs.analog_groups = analog_groups
            end

            local lj_recipe = data.lj_recipe
            local tier_data = lj_recipe ~= nil and lj_recipe.tier ~= nil
                and defs.tiers ~= nil and defs.tiers[lj_recipe.tier] or nil
            local craft_time = (lj_recipe ~= nil and lj_recipe.time)
                or (tier_data ~= nil and tier_data.time)
            local base_cook_time = _G.TUNING and _G.TUNING.BASE_COOK_TIME
            local cooktime = nil
            if craft_time ~= nil and base_cook_time ~= nil and base_cook_time > 0 then
                cooktime = craft_time / base_cook_time
            end

            local item = _BuildRecipeItem(prefab, { cooktime = cooktime }, LJ_DEVICE, {
                recipe_requirements = reqs,
                has_buff = true,
                is_vanilla = false,
            })
            item.device = LJ_DEVICE
            Analyzer.BuildRequirementsIndex(item)
            _InsertItem(db, LJ_DEVICE, item)
        end
    end
    return true
end

function Collector.EnsureMyth(db)
    if db._myth_collected then return end
    if Collector.CollectMyth(db) then
        db._myth_collected = true
    end
end

function Collector.CollectAll(db)
    db.all = {}
    for cat, _ in pairs(db.categories) do
        db.categories[cat] = {}
    end

    db._max_tag_values = nil
    db._brewer_max_tag_values = nil
    db._brewer_ingredients = nil
    db._myth_collected = nil
    db._lj_recipes = nil

    if not CollectVanilla(db) then
        return db
    end

    db._max_tag_values = _ComputeMaxTagValues(cooking.ingredients)

    Collector.CollectBrewer(db)
    Collector.EnsureMyth(db)
    Collector.CollectXd(db)
    Collector.CollectLj(db)

    for _, item in ipairs(db.all) do
        item.is_environment_locked = false
        item.env_dim = nil
        local dim = _EnvironmentDimension(item)
        if dim then
            item.is_environment_locked = true
            item.env_dim = dim
        end
    end

    for _, list in pairs(db.categories) do
        table.sort(list, _by_hash)
    end
    table.sort(db.all, _by_hash)

    return db
end

function Collector.RefreshEnvironmentLocked(db)
    local refreshed = 0
    for _, item in ipairs(db.all) do
        if _IsEnvironmentLocked(item) then
            local test = item.recipe_def and item.recipe_def.test
            if test ~= nil then
                item.recipe_requirements = Analyzer.Analyze(test, db._brewer_ingredients or cooking.ingredients)
            else
                item.recipe_requirements = nil
            end
            Analyzer.BuildRequirementsIndex(item)
            refreshed = refreshed + 1
        end
    end
    return refreshed
end

function Collector.IsEnvCombination(names, tags)
    if not _ENV_RECIPES or #_ENV_RECIPES == 0 then
        return nil
    end
    local dims
    for _, rec in ipairs(_ENV_RECIPES) do
        if _EnvRecipeMatches(names, tags, rec) then
            if dims == nil then dims = {} end
            dims[rec.dim] = true
        end
    end
    return dims
end

function Collector.HasEnvironmentTypes(db, bag_counts, fixed_counts, pot_counts)
    local ingredients = cooking.ingredients
    local names, tags = _CountsToNamesTags(bag_counts, fixed_counts, pot_counts, ingredients)
    return Collector.IsEnvCombination(names, tags) ~= nil
end

return Collector
