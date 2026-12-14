local Image = require("widgets/image")
local Text = require("widgets/text")
local L = require("ui/panel_layout")
local ResolveInventoryItemAssets = require("utils/resolveinventoryitemassets")
local TagSum = require("data/ingredient_tag_sum")

local GHOST_ALPHA = 0.55
local SLOT_FILL = 0.62
local COUNT_FILL = 0.68

local Overlay = {}
Overlay.__index = Overlay

local function BuildSlotList(ingredients, quantity_mode)
    local list = {}
    if not ingredients then return list end

    if quantity_mode then
        for prefab, count in pairs(TagSum.CountsFromList(ingredients)) do
            table.insert(list, { prefab = prefab, count = count })
        end
        table.sort(list, function(a, b) return a.prefab < b.prefab end)
    else
        for _, ing in ipairs(ingredients) do
            table.insert(list, { prefab = type(ing) == "table" and ing.prefab or ing, count = 1 })
        end
    end

    return list
end

function Overlay.New(cw)
    local self = setmetatable({ _ghosts = {} }, Overlay)

    for i, slot in ipairs(cw.inv or {}) do
        local slot_w, slot_h = L.SLOT_SIZE, L.SLOT_SIZE
        local bg = slot.bgimage
        if bg ~= nil and bg.GetSize ~= nil then
            local w, h = bg:GetSize()
            if w ~= nil and w > 0 and h ~= nil and h > 0 then
                slot_w, slot_h = w, h
            end
        end

        local size = math.min(slot_w, slot_h) * SLOT_FILL

        local icon = slot:AddChild(Image("images/ui.xml", "blank.tex"))
        icon:SetClickable(false)
        icon:Hide()

        local count = slot:AddChild(Text(NUMBERFONT, size * COUNT_FILL))
        count:SetPosition(0, -size * 0.30)
        count:SetColour(1, 0.85, 0.15, 1)
        count:Hide()

        self._ghosts[i] = { slot = slot, icon = icon, count = count, size = size }
    end

    return self
end

function Overlay:Update(ingredients, quantity_mode)
    local list = BuildSlotList(ingredients, quantity_mode)

    for i, entry in ipairs(self._ghosts) do
        local data = list[i]
        if data ~= nil and entry.slot.tile == nil then
            local tex, atlas = ResolveInventoryItemAssets(data.prefab)
            entry.icon:SetTexture(atlas, tex)
            entry.icon:ScaleToSize(entry.size, entry.size)
            entry.icon:SetTint(1, 1, 1, GHOST_ALPHA)
            entry.icon:Show()
            if data.count > 1 then
                entry.count:SetString("×" .. data.count)
                entry.count:Show()
            else
                entry.count:Hide()
            end
        else
            entry.icon:Hide()
            entry.count:Hide()
        end
    end
end

function Overlay:Destroy()
    for _, entry in ipairs(self._ghosts) do
        entry.icon:Kill()
        entry.count:Kill()
    end
    self._ghosts = {}
end

return Overlay
