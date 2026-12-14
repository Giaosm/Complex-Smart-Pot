local Widget = require("widgets/widget")
local Image = require("widgets/image")
local L = require("ui/panel_layout")
local ResolveInventoryItemAssets = require("utils/resolveinventoryitemassets")

local ICON_SIZE = L.SLOT_SIZE - 2

local SelectedDishIcon = Class(Widget, function(self)
    Widget._ctor(self, "SelectedDishIcon")

    self._icon = self:AddChild(Image("images/ui.xml", "blank.tex"))
    self._icon:SetClickable(false)
    self:Hide()
end)

function SelectedDishIcon:SetDish(prefab)
    if prefab == nil then
        self:Hide()
        return
    end

    local tex, atlas = ResolveInventoryItemAssets(prefab)
    if tex == nil or atlas == nil then
        self:Hide()
        return
    end

    self._icon:SetTexture(atlas, tex)
    local tex_w, tex_h = self._icon:GetSize()
    self._icon:SetScale(ICON_SIZE / math.max(tex_w, tex_h))
    self:Show()
end

SelectedDishIcon.SIZE = ICON_SIZE

return SelectedDishIcon
