-- 记忆翻页器：横向「◀ 1/5 ▶」，挂在原版设备 UI 正上方
-- 记忆食材本身由 memory_slot_overlay 画进原版格子里，这里只负责翻页
local Widget = require("widgets/widget")
local ImageButton = require("widgets/imagebutton")
local Text = require("widgets/text")

local ARROW_SIZE = 32
local LABEL_W = 52
local GAP = 4

local MemoryPager = Class(Widget, function(self, on_prev, on_next)
    Widget._ctor(self, "MemoryPager")

    local total_w = ARROW_SIZE * 2 + LABEL_W + GAP * 2

    self._label = self:AddChild(Text(UIFONT, 20, "1/5"))
    self._label:SetHAlign(ANCHOR_MIDDLE)
    self._label:SetPosition(0, 0)

    local left_x = -(total_w - ARROW_SIZE) / 2
    local right_x = (total_w - ARROW_SIZE) / 2

    local function MakeArrow(x, rotation, fn)
        local btn = self:AddChild(ImageButton(
            "images/ui.xml",
            "crafting_inventory_arrow_r_idle.tex",
            "crafting_inventory_arrow_r_hl.tex",
            nil, nil
        ))
        btn:ForceImageSize(ARROW_SIZE, ARROW_SIZE)
        btn:SetPosition(x, 0)
        btn.image:SetRotation(rotation)
        btn.scale_on_focus = false
        btn.move_on_click = false
        btn:SetOnClick(fn or function() end)
    end

    MakeArrow(left_x, 180, on_prev)
    MakeArrow(right_x, 0, on_next)
end)

function MemoryPager:SetLabel(text)
    self._label:SetString(text)
end

-- 供外部按原版 UI 坐标排布时使用（不依赖组件实例）
MemoryPager.HEIGHT = ARROW_SIZE

return MemoryPager
