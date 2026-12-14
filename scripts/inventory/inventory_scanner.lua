local cooking = require("cooking")
local GetStackSize = require("utils/getstacksize")
local PlayerInv = require("utils/player_inv")

local FRIDGE_PREFABS = { icebox = true, saltbox = true }
local function IsFridge(inst)
    return inst ~= nil and FRIDGE_PREFABS[inst.prefab] == true
end

local function CollectSlots(slots, cont_inst, container)
    if container == nil then return end
    for i = 1, container:GetNumSlots() do
        local item = container:GetItemInSlot(i)
        if item then
            table.insert(slots, { slot = i, cont = cont_inst, item = item })
        end
    end
end

local Scanner = {}

function Scanner.CountIngredients(items, max_per_type, device_ingredients, bag_counts, raw_counts)
    if not items then return end
    device_ingredients = device_ingredients or cooking.ingredients
    bag_counts = bag_counts or {}

    for _, item in pairs(items) do
        if item and item.prefab and device_ingredients[item.prefab] then
            local count = GetStackSize(item)
            bag_counts[item.prefab] = math.min((bag_counts[item.prefab] or 0) + count, max_per_type)
            if raw_counts ~= nil then
                raw_counts[item.prefab] = (raw_counts[item.prefab] or 0) + count
            end
        end
    end
    return bag_counts
end

function Scanner.CountIngredientsForMode(player_inst, mode, max_per_type, device_ingredients, exclude_container)
    local bag_counts = {}
    local raw_counts = {}
    local inv = player_inst and player_inst.replica and player_inst.replica.inventory
    if not inv then return bag_counts, raw_counts end

    if mode ~= "fridge" then
        bag_counts = Scanner.CountIngredients(inv:GetItems(), max_per_type, device_ingredients, nil, raw_counts) or {}
    end

    local active_item = inv:GetActiveItem()
    if active_item then
        Scanner.CountIngredients({ active_item }, max_per_type, device_ingredients, bag_counts, raw_counts)
    end

    local open_containers = inv:GetOpenContainers() or {}
    for container_inst, _ in pairs(open_containers) do
        if container_inst ~= exclude_container then
            local container = container_inst.replica and container_inst.replica.container
            if container then
                local is_backpack = container_inst:HasTag("INLIMBO")
                local is_fridge = IsFridge(container_inst)

                local should_scan = false
                if mode == "backpack_and_inv" then
                    should_scan = is_backpack
                elseif mode == "all" then
                    should_scan = true
                elseif mode == "fridge" or mode == "fridge_and_inv" then
                    should_scan = is_fridge
                end

                if should_scan then
                    Scanner.CountIngredients(container:GetItems(), max_per_type, device_ingredients, bag_counts, raw_counts)
                end
            end
        end
    end

    return bag_counts, raw_counts
end

local function ShouldScanContainer(container_inst, source)
    if source == "inv" then return false end
    if source == "fridge" or source == "fridge_and_inv" then return IsFridge(container_inst) end
    return true
end

function Scanner.GetSlotsFromAll(source)
    source = source or "inv"
    local slots = {}

    local inv = PlayerInv()
    if not inv then return slots end

    if source ~= "inv" then
        local backpack = inv:GetEquippedItem(EQUIPSLOTS.BODY)
        for cont_inst in pairs(inv:GetOpenContainers() or {}) do
            if cont_inst ~= backpack and ShouldScanContainer(cont_inst, source) then
                CollectSlots(slots, cont_inst, cont_inst.replica and cont_inst.replica.container)
            end
        end
    end

    if source ~= "inv" and source ~= "fridge" then
        local backpack = inv:GetEquippedItem(EQUIPSLOTS.BODY)
        if backpack then
            CollectSlots(slots, backpack, backpack.replica and backpack.replica.container)
        end
    end

    if source ~= "fridge" then
        CollectSlots(slots, ThePlayer, inv)
    end

    return slots
end

return Scanner
