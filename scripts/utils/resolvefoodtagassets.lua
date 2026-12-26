local cooking = require("cooking")
local SanitizeAssets = require "utils/sanitizeassets"
local ResolveInventoryItemAssets = require "utils/resolveinventoryitemassets"
local AtlasUtil = require "utils/atlas_util"
local GetInventoryItemAtlas = require "utils/getinventoryitematlas"

local _atlas_candidates = nil
local _tag_tex_cache = {}

local function IsInventoryItemAtlasFor(tex_name, atlas_path)
    local item_atlas = GetInventoryItemAtlas(tex_name)
    if not item_atlas then return false end
    return AtlasUtil.ResolvePath(item_atlas) == AtlasUtil.ResolvePath(atlas_path)
end

local function GetCandidateAtlases()
    if _atlas_candidates then return _atlas_candidates end
    local seen = {}
    local list = {}
    local function add(path)
        if path and not seen[path] then
            seen[path] = true
            table.insert(list, path)
        end
    end
    add("images/food_tags.xml")
    add("images/food_types.xml")
    if Prefabs then
        for _, prefab in pairs(Prefabs) do
            local assets = prefab.assets
            if assets then
                for _, asset in ipairs(assets) do
                    if asset.type == "ATLAS" then
                        add(asset.file)
                    end
                end
            end
        end
    end
    _atlas_candidates = list
    return list
end

local function BuildTagTextureNames(tag)
    local names = {}
    local seen = {}
    local function add(name)
        if not seen[name] then
            seen[name] = true
            table.insert(names, name)
        end
    end
    local lower = tag:lower()
    add(tag .. ".tex")
    add(lower .. ".tex")
    local cap = lower:sub(1, 1):upper() .. lower:sub(2)
    for _, base in ipairs({ lower, cap }) do
        add(base .. ".tex")
        add(base .. "s.tex")
        add(base .. "es.tex")
    end
    for i = 2, #lower - 1 do
        local a, b = lower:sub(1, i), lower:sub(i + 1)
        add(a:sub(1, 1):upper() .. a:sub(2) .. b:sub(1, 1):upper() .. b:sub(2) .. ".tex")
    end
    return names
end

local function FindTagTextureInAtlases(tag)
    local cached = _tag_tex_cache[tag]
    if cached ~= nil then
        if cached then return cached.tex, cached.atlas end
        return nil, nil
    end
    local names = BuildTagTextureNames(tag)
    for _, atlas in ipairs(GetCandidateAtlases()) do
        for _, tex_name in ipairs(names) do
            if not IsInventoryItemAtlasFor(tex_name, atlas) and AtlasUtil.HasTexture(atlas, tex_name) then
                _tag_tex_cache[tag] = { atlas = atlas, tex = tex_name }
                return tex_name, atlas
            end
        end
    end
    _tag_tex_cache[tag] = false
    return nil, nil
end

local function ResolveTagIconFromIngredients(tag)
    local candidates = {}
    for prefab, data in pairs(cooking.ingredients) do
        if data.tags and data.tags[tag] then
            local is_variant = prefab:match("_cooked$") ~= nil or prefab:match("_dried$") ~= nil
            table.insert(candidates, { prefab = prefab, is_variant = is_variant })
        end
    end
    table.sort(candidates, function(a, b)
        if a.is_variant ~= b.is_variant then return not a.is_variant end
        return a.prefab < b.prefab
    end)
    for _, entry in ipairs(candidates) do
        local tex, atlas = ResolveInventoryItemAssets(entry.prefab)
        if tex and tex ~= "unknown.tex" and atlas then
            return tex, atlas
        end
    end
    return nil, nil
end

return function(foodTag)
    local localized_name = STRINGS.NAMES[string.upper(foodTag)] or GetLocalizedFoodTagName(foodTag)

    local tagData = FOODTAGDEFINITIONS[foodTag]
    if tagData and (tagData.tex or tagData.atlas) then
        local item_tex = tagData.tex or (foodTag .. ".tex")
        local atlas = AtlasUtil.ResolvePath(tagData.atlas)
        local result = { SanitizeAssets(item_tex, atlas, localized_name) }
        if result[1] ~= "unknown.tex" then
            return result[1], result[2], result[3]
        end
    end

    local found_tex, found_atlas = FindTagTextureInAtlases(foodTag)
    if found_tex then
        local result = { SanitizeAssets(found_tex, found_atlas, localized_name) }
        if result[1] ~= "unknown.tex" then
            return result[1], result[2], result[3]
        end
    end

    local fb_tex, fb_atlas = ResolveTagIconFromIngredients(foodTag)
    if fb_tex then
        local result = { SanitizeAssets(fb_tex, fb_atlas, localized_name) }
        if result[1] ~= "unknown.tex" then
            return result[1], result[2], result[3]
        end
    end

    return SanitizeAssets(foodTag .. ".tex", nil, localized_name)
end
