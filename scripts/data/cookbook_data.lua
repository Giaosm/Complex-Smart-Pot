local Collector = require("data/recipe_data_collector")
local Matcher = require("data/recipe_matcher")
local ComboGen = require("data/craftable_combo_generator")
local ComboMatcher = require("data/combo_matcher")
local INGREDIENT_ALIASES = require("data/ingredient_aliases")
local cooking = require("cooking")

local CookbookData = Class(function(self)
    self.categories = {
        cookpot = {},
        portablecookpot = {},
        mod = {},
    }
    self.all = {}
    self._ingredient_aliases = INGREDIENT_ALIASES
end)

function CookbookData:Collect()
    Matcher.ClearCache()
    ComboGen.ClearCache()
    Collector.CollectAll(self)
    return self
end

function CookbookData:RefreshEnvironmentLocked()
    return Collector.RefreshEnvironmentLocked(self)
end

function CookbookData:HasEnvironmentTypes(bag_counts, fixed_counts, pot_counts)
    return Collector.HasEnvironmentTypes(self, bag_counts, fixed_counts, pot_counts)
end

function CookbookData:GetIngredientAliases()
    return self._ingredient_aliases
end

function CookbookData:GetMaxTagValues(device)
    if device == "brewer" then
        return self._brewer_max_tag_values
    end
    return self._max_tag_values
end

function CookbookData:EnsureCollected(device)
    if device == "alchmy_fur" then
        Collector.EnsureMyth(self)
    elseif device == "lj_alchemy_furnace" then
        Collector.CollectLj(self)
    else
        Collector.CollectXd(self)
    end
end

function CookbookData:GetLjRecipeMap()
    return self._lj_recipes or {}
end

function CookbookData:GetPossibleRecipes(prefab_list, ingredients, max_slots, max_tag_values, counts, use_quantity_matching)
    return Matcher.GetPossibleRecipes(self, prefab_list, ingredients, max_slots, max_tag_values, counts, use_quantity_matching)
end

function CookbookData:GetRecipeMatchScore(reqs, prefab_list, ingredients)
    return Matcher.GetRecipeMatchScore(reqs, prefab_list, ingredients)
end

function CookbookData:GetMatchingRecipes(cooker, prefab_list, ingredients, counts)
    return Matcher.GetMatchingRecipes(self, cooker, prefab_list, ingredients, counts)
end

function CookbookData:GetMatchingRecipesFromCounts(cooker, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, pot_counts, use_quantity_matching)
    return Matcher.GetMatchingRecipesFromCounts(self, cooker, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, pot_counts, use_quantity_matching)
end

function CookbookData:GetHighlightedRecipes(matching, cooker_recipes)
    return Matcher.GetHighlightedRecipes(self, matching, cooker_recipes)
end

function CookbookData:GetRecipeCraftableCombos(recipe_item, bag_counts, pot_counts, cooker, max_slots, use_quantity_matching, raw_bag_counts, sorted_defs)
    return ComboGen.GetRecipeCraftableCombos(self, recipe_item, bag_counts, pot_counts, cooker, max_slots, use_quantity_matching, raw_bag_counts, sorted_defs)
end

function CookbookData:EnumDishCombos(cooker, recipe_item, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots)
    local ingredients = (recipe_item.is_brewer and self._brewer_ingredients) or cooking.ingredients
    return ComboMatcher.EnumDishCombos(cooker, self.all, recipe_item, bag_counts, fixed_counts,
        cooker_recipes, max_slots, ingredients, self._ingredient_aliases, pot_counts)
end

function CookbookData:GetDishComboKey(recipe_item, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots)
    return ComboMatcher.BuildDishComboKey(recipe_item, bag_counts, fixed_counts, pot_counts,
        cooker_recipes, max_slots)
end

function CookbookData:GetCachedDishCombos(key)
    return ComboMatcher.GetCachedDishCombos(key)
end

function CookbookData:CreateDishComboTask(cooker, recipe_item, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots)
    local ingredients = (recipe_item.is_brewer and self._brewer_ingredients) or cooking.ingredients
    return ComboMatcher.CreateDishComboTask(cooker, self.all, recipe_item, bag_counts, fixed_counts,
        cooker_recipes, max_slots, ingredients, self._ingredient_aliases, pot_counts)
end

function CookbookData:ShouldUseMatchTask(bag_counts, fixed_counts, max_slots, use_quantity_matching)
    return ComboMatcher.ShouldUseTask(bag_counts, fixed_counts, max_slots, use_quantity_matching)
end

function CookbookData:GetCachedMatch(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, has_env)
    return ComboMatcher.GetCachedMatch(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, has_env)
end

function CookbookData:CacheMatch(result, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, combos_map, complete, has_env, result_env, env_combos_map)
    ComboMatcher.CacheMatch(result, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, combos_map, complete, has_env, result_env, env_combos_map)
end

function CookbookData:GetCachedCombosMap(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, has_env)
    return ComboMatcher.GetCachedCombosMap(bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, has_env)
end

function CookbookData:CacheCombosMap(combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete, has_env)
    ComboMatcher.CacheCombosMap(combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete, has_env)
end

function CookbookData:CacheEnvCombosMap(env_combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete)
    ComboMatcher.CacheEnvCombosMap(env_combos_map, bag_counts, fixed_counts, pot_counts, cooker_recipes, max_slots, use_quantity_matching, complete)
end

function CookbookData:GetRecipesFromCombosMap(cache_entry)
    return ComboMatcher.GetRecipesFromCombosMap(cache_entry)
end

function CookbookData:LogCacheStats()
    ComboMatcher.LogCacheStats()
end

function CookbookData:CreateMatchTask(cooker, bag_counts, fixed_counts, cooker_recipes, max_slots, ingredients, pot_counts, use_quantity_matching)
    return ComboMatcher.CreateMatchTask(
        cooker, self.all, bag_counts, fixed_counts, cooker_recipes, max_slots,
        ingredients, self._ingredient_aliases, pot_counts, use_quantity_matching
    )
end

return CookbookData
