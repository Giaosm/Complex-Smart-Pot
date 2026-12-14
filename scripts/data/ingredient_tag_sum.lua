local TagSum = {}

function TagSum.CountsFromList(prefab_list)
    local counts = {}
    for _, entry in ipairs(prefab_list) do
        local prefab = type(entry) == "table" and entry.prefab or entry
        counts[prefab] = (counts[prefab] or 0) + (type(entry) == "table" and entry.count or 1)
    end
    return counts
end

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
