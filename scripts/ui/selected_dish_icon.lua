-- 原版设备 UI 上方的「当前选中料理」图标：纯料理图标，不带格框
-- 尺寸与料理列表里的图标一致（L.SLOT_SIZE - 2），保持同一视觉比例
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
    -- 与料理列表同样的缩放算法：按贴图最长边缩到目标尺寸
    local tex_w, tex_h = self._icon:GetSize()
    self._icon:SetScale(ICON_SIZE / math.max(tex_w, tex_h))
    self:Show()
end

-- 供外部按原版 UI 坐标排布时使用（不依赖组件实例）
SelectedDishIcon.SIZE = ICON_SIZE

return SelectedDishIcon
