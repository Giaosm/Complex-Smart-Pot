-- 记忆槽位叠加层：把当前记忆的食材以半透明「幽灵图标」画进原版设备 UI 的格子里
-- 只在该格为空时绘制，槽里已有真实食材就交给原版显示，避免重叠误导
local Image = require("widgets/image")
local Text = require("widgets/text")
local L = require("ui/panel_layout")
local ResolveInventoryItemAssets = require("utils/resolveinventoryitemassets")
local TagSum = require("data/ingredient_tag_sum")

local GHOST_ALPHA = 0.55
local SLOT_FILL = 0.62    -- ghost 边长 = 格子边长 × 该比例
local COUNT_FILL = 0.68   -- 数量字号 = ghost 边长 × 该比例（原版 42/64 ≈ 0.66）

local Overlay = {}
Overlay.__index = Overlay

-- 食材清单 → 每格一份的显示列表
-- 普通设备：一个食材一格；可堆叠设备：同种食材合并成一格并带数量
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

-- cw：原版容器控件（ContainerWidget），槽位在其 inv 数组里
function Overlay.New(cw)
    local self = setmetatable({ _ghosts = {} }, Overlay)

    for i, slot in ipairs(cw.inv or {}) do
        -- 格子实际尺寸取原版槽位底图的大小，取不到才退回面板布局里的常量
        local slot_w, slot_h = L.SLOT_SIZE, L.SLOT_SIZE
        local bg = slot.bgimage
        if bg ~= nil and bg.GetSize ~= nil then
            local w, h = bg:GetSize()
            if w ~= nil and w > 0 and h ~= nil and h > 0 then
                slot_w, slot_h = w, h
            end
        end

        -- 图标与角标一律按格子尺寸等比换算，不写死像素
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
        -- 槽里有真实食材时让原版显示，避免 ghost 和真食材重叠
        if data ~= nil and entry.slot.tile == nil then
            local tex, atlas = ResolveInventoryItemAssets(data.prefab)
            entry.icon:SetTexture(atlas, tex)
            -- 必须换完贴图再定尺寸：ScaleToSize 是以当前贴图尺寸为基准的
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

-- 面板先于容器销毁时调用：把 ghost 从原版槽位上摘掉，不留隐藏残留
function Overlay:Destroy()
    for _, entry in ipairs(self._ghosts) do
        entry.icon:Kill()
        entry.count:Kill()
    end
    self._ghosts = {}
end

return Overlay
