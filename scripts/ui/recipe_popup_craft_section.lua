-- 可做配方区域：弹窗中"可做配方"视图，列出每种可做组合（食材图标 + 份数 + 烹饪按钮）
local ImageButton = require("widgets/imagebutton")
local Text        = require("widgets/text")

local Logger = require("debug/logger")
local ReqSection = require("ui/recipe_popup_req_section")
local ResolveInventoryItemAssets = require "utils/resolveinventoryitemassets"

-- 渲染固定行数：计算上限由玩家配置控制（见 config_manager 的 combo_calc_limit），展示侧固定只铺这么多行
local RENDER_ROWS = 20

local CraftSection = {}

-- 基于通用滚动区域创建，附带组合槽位/份数标签/烹饪按钮三个池
function CraftSection.Create(popup, y_offset, view_h)
    local section = ReqSection.Create(popup, "craft", y_offset, view_h)
    section.root:Hide()
    section.scrollbar:Hide()
    section.slot_pool = {}
    section.portions = {}
    section.btns = {}
    return section
end

-- 刷新可做组合列表
-- 返回组合数量；无数据或无取数函数时返回 nil（调用方据此决定是否更新标题）
function CraftSection.Update(popup, section, recipe_item)
    local content = section.content
    local pool = section.slot_pool
    local portions_labels = section.portions

    for _, slot in ipairs(pool) do slot:Hide() end
    for _, label in ipairs(portions_labels) do label:Hide() end
    for _, btn in ipairs(section.btns) do btn:Hide() end

    if not recipe_item or not popup._get_craftable_fn then
        return nil
    end

    -- 第三个返回值是组合总数（行列表长度未必等于它），标题用总数而不是 #combos
    local combos, incomplete, total = popup._get_craftable_fn(recipe_item)
    local combo_count = total or (combos and #combos or 0)
    if combo_count > RENDER_ROWS then
        local sliced = {}
        for i = 1, RENDER_ROWS do sliced[i] = combos[i] end
        combos = sliced
    end
    if combo_count == 0 then
        return combo_count, incomplete
    end

    -- 使用与最低需求一致的尺寸：24px icon，26px 间距，36px 行高
    local icon_size = 24
    local spacing   = 26
    local y_step    = -36
    section.visible_rows = math.floor(section.view_h / (-y_step))
    section.max_rows = #combos

    local col_start_x = 7

    for ci, combo in ipairs(combos) do
        local ingrs = combo.ingredients
        -- 统一把食材项规范为 {prefab=, count=}，普通非堆叠设备 count 为 1
        local normalized = {}
        for _, ing in ipairs(ingrs) do
            if type(ing) == "table" and ing.prefab then
                table.insert(normalized, { prefab = ing.prefab, count = ing.count or 1 })
            else
                table.insert(normalized, { prefab = ing, count = 1 })
            end
        end
        local n = #normalized
        local slot_base = (ci - 1) * n
        local py = (ci - 1) * y_step

        for si = 1, n do
            local idx = slot_base + si
            local slot
            if #pool >= idx then
                slot = pool[idx]
            else
                slot = ReqSection.CreatePoolSlot(content)
                table.insert(pool, slot)
            end
            local entry = normalized[si]
            local prefab = entry.prefab
            local tex, atlas = ResolveInventoryItemAssets(prefab)
            slot:Show()
            slot:SetPosition(col_start_x + (si - 1) * spacing, py)
            if atlas then
                pcall(slot.img.SetTexture, slot.img, atlas, tex)
            else
                slot.img:SetTexture("images/food_tags.xml", "unknown.tex")
            end
            slot.img:ScaleToSize(icon_size, icon_size)
            slot.bg:Show()
            slot.bg:ScaleToSize(spacing, spacing)
            -- 堆叠数量显示在图标下方，格式同需求视图的上下限
            if entry.count > 1 then
                slot.txt:SetPosition(0, -icon_size / 2)
                slot.txt:SetString("×" .. entry.count)
                slot.txt:SetColour(0.9, 0.9, 0.2, 1)
            else
                slot.txt:SetPosition(0, 0)
                slot.txt:SetString("")
            end
        end

        local label
        if #portions_labels >= ci then
            label = portions_labels[ci]
        else
            label = content:AddChild(Text(NUMBERFONT, 14))
            table.insert(portions_labels, label)
        end
        label:Show()
        label:SetPosition(col_start_x + n * spacing + 4, py)
        label:SetString("×" .. combo.portions)
        label:SetColour(0.9, 0.8, 0.3, 1)

        local btn
        if #section.btns >= ci then
            btn = section.btns[ci]
        else
            btn = content:AddChild(ImageButton(
                "images/global_redux.xml",
                "button_carny_square_normal.tex",
                "button_carny_square_hover.tex",
                "button_carny_square_disabled.tex",
                "button_carny_square_down.tex"
            ))
            btn.scale_on_focus = false
            btn.move_on_click = false
            btn:SetFont(CHATFONT)
            btn:SetTextSize(18)
            table.insert(section.btns, btn)
        end
        btn:Show()
        btn:SetText(STRINGS.CSP.POPUP_COOK_BTN)
        btn:ForceImageSize(50, 20)
        btn:SetPosition(col_start_x + n * spacing + 46, py)
        -- 按钮在 section.btns 里复用：当前组合存到按钮上，OnControl 只包一次，
        -- 否则每次刷新组合列表都会叠一层闭包
        btn.csp_combo = combo
        btn:SetOnClick(function()
            if popup._cook_fn and popup._current_recipe_data and btn.csp_combo then
                popup._cook_fn(popup._current_recipe_data.prefab, btn.csp_combo.ingredients, false)
            end
        end)
        if not btn.csp_right_bound then
            btn.csp_right_bound = true
            local base_on_control = btn.OnControl
            btn.OnControl = function(self_btn, control, down)
                if control == CONTROL_SECONDARY and not down then
                    Logger.Logf("[智能锅] 烹饪按钮右键被触发")
                    if popup._cook_fn and popup._current_recipe_data and self_btn.csp_combo then
                        popup._cook_fn(popup._current_recipe_data.prefab, self_btn.csp_combo.ingredients, true)
                    else
                        Logger.Logf("[智能锅] 烹饪按钮右键无回调: cook_fn=%s recipe=%s combo=%s",
                            tostring(popup._cook_fn ~= nil), tostring(popup._current_recipe_data ~= nil),
                            tostring(self_btn.csp_combo ~= nil))
                    end
                    return true
                end
                return base_on_control(self_btn, control, down)
            end
        end
    end

    for i = #combos + 1, #portions_labels do
        portions_labels[i]:Hide()
    end
    for i = #combos + 1, #section.btns do
        section.btns[i]:Hide()
    end

    ReqSection.ApplyScroll(section)
    return combo_count, incomplete
end

return CraftSection
