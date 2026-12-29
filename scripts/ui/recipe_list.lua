local Widget = require("widgets/widget")
local Image = require("widgets/image")
local ImageButton = require("widgets/imagebutton")
local TrueScrollList = require("widgets/truescrolllist")
local L = require("ui/panel_layout")
local AtlasUtil = require("utils/atlas_util")

local CRAFTING_ATLAS_RESOLVED = resolvefilepath(CRAFTING_ATLAS)
local SLOT_ATLAS = CRAFTING_ATLAS_RESOLVED
local SLOT_TEX = "slot_frame.tex"
local HIGHLIGHT_TEX = "slot_bg_buffered.tex"

local function SafeSetTexture(img, atlas, tex)
    if AtlasUtil.HasTexture(atlas, tex) then
        img:SetTexture(atlas, tex)
    else
        img:SetTexture("images/food_tags.xml", "unknown.tex")
    end
end

local function OpenRecipe(panel, w)
    local data = w._recipe_data
    panel._active_popup_data = data
    panel._recipe_popup:SetPosition(L.POPUP_X + L.LIST_SHIFT_X, 0)
    panel._recipe_popup:ShowForRecipe(data, panel._S, panel._T)
    if panel._enable_auto_cook and panel._on_dish_click then
        panel._on_dish_click(data.prefab)
        panel.scroll_list:RefreshView()
    end
    if panel.RefreshDishIcon then panel:RefreshDishIcon() end
end

local function CloseRecipe(panel)
    panel._recipe_popup:Hide()
    panel._active_popup_data = nil
    if panel._ClearDishComboTask then panel:_ClearDishComboTask() end
    if panel._on_dish_click then
        panel._on_dish_click(nil)
    end
    if panel.RefreshDishIcon then panel:RefreshDishIcon() end
end

local function Create(panel)
    local scissor_x = -L.LIST_WIDTH / 2
    local scissor_y = -L.PANEL_HEIGHT / 2
    local scissor_w = L.LIST_WIDTH
    local scissor_h = L.LIST_HEIGHT

    return TrueScrollList(
        { data = panel.data },
        function(ctx, list_root, scroll_list)
            local bg_panel = list_root:AddChild(Image("images/global.xml", "square.tex"))
            bg_panel:ScaleToSize(L.LIST_WIDTH + 16, L.LIST_HEIGHT + 16)
            bg_panel:SetTint(0.18, 0.12, 0.06, 0.85)
            bg_panel:SetPosition(0, 0)
            bg_panel:MoveToBack()

            local widgets = {}
            for i = 1, L.VISIBLE_ROWS do
                local w = Widget("recipe_slot_" .. i)
                local bg = w:AddChild(Image(SLOT_ATLAS, SLOT_TEX))
                bg:ScaleToSize(L.SLOT_SIZE, L.SLOT_SIZE)
                w._bg = bg

                local icon = w:AddChild(Image("images/ui.xml", "blank.tex"))
                icon:SetScale(0.20)
                w._icon = icon

                local lock = w:AddChild(Image(CRAFTING_ATLAS_RESOLVED, "slot_fg_lock.tex"))
                lock:SetScale(0.5)
                w._lock = lock

                local hover = w:AddChild(ImageButton(
                    "images/ui.xml", "blank.tex", "blank.tex", "blank.tex",
                    nil, nil, {1, 1}, {0, 0}
                ))
                hover.scale_on_focus = false
                hover.move_on_click = false
                hover.image:ScaleToSize(L.SLOT_SIZE + 8, L.SLOT_SIZE + 8)
                hover.image:SetTint(0, 0, 0, 0)
                if panel._select_mode == "hover" then
                    hover:SetOnGainFocus(function()
                        if w._recipe_data then
                            if not (panel._active_popup_data and panel._active_popup_data.prefab == w._recipe_data.prefab) then
                                OpenRecipe(panel, w)
                            end
                        end
                    end)
                    hover:SetOnClick(function()
                        if w._recipe_data then
                            if panel._active_popup_data and panel._active_popup_data.prefab == w._recipe_data.prefab then
                                CloseRecipe(panel)
                            end
                        end
                    end)
                else
                    hover:SetOnClick(function()
                        if w._recipe_data then
                            if panel._active_popup_data and panel._active_popup_data.prefab == w._recipe_data.prefab then
                                CloseRecipe(panel)
                            else
                                OpenRecipe(panel, w)
                            end
                        end
                    end)
                end
                if panel._on_right_click then
                    local base_on_control = hover.OnControl
                    hover.OnControl = function(self_btn, control, down)
                        if control == CONTROL_SECONDARY and not down and w._recipe_data then
                            panel._on_right_click(w._recipe_data.prefab)
                            return true
                        end
                        return base_on_control(self_btn, control, down)
                    end
                end
                w:SetPosition(0, L.LIST_TOP - (i - 1) * L.ROW_HEIGHT)
                list_root:AddChild(w)
                table.insert(widgets, w)
            end
            return widgets, 1, L.ROW_HEIGHT, L.VISIBLE_ROWS, 1
        end,
        function(ctx, widget, data, index)
            local icon = widget._icon
            if data ~= nil then
                SafeSetTexture(icon, data.food_atlas, data.food_tex)
                local tex_w, tex_h = icon:GetSize()
                local scale = (L.SLOT_SIZE - 2) / math.max(tex_w, tex_h)
                icon:SetScale(scale)
                widget:Show()

                local is_highlighted = panel._highlighted_recipes ~= nil
                    and panel._highlighted_recipes[data.prefab]
                widget._bg:SetTexture(SLOT_ATLAS, is_highlighted and HIGHLIGHT_TEX or SLOT_TEX)
                widget._bg:ScaleToSize(L.SLOT_SIZE, L.SLOT_SIZE)

                local is_available = true
                if panel._cooker ~= nil and panel._cooker_recipes ~= nil then
                    is_available = panel._cooker_recipes[data.prefab] ~= nil
                end

                if is_highlighted then
                    icon:SetTint(1, 1, 1, 1)
                    widget._bg:SetTint(1, 1, 1, 1)
                    widget._lock:Hide()
                elseif is_available then
                    local has_backpack = panel._backpack_recipes ~= nil
                        and panel._backpack_recipes[data.prefab]
                    if has_backpack then
                        icon:SetTint(1, 1, 1, 1)
                        widget._bg:SetTint(1, 1, 1, 1)
                    else
                        icon:SetTint(0.25, 0.25, 0.25, 1)
                        widget._bg:SetTint(0.5, 0.45, 0.35, 1)
                    end
                    widget._lock:Hide()
                else
                    icon:SetTint(0.1, 0.1, 0.1, 1)
                    widget._bg:SetTint(0.3, 0.25, 0.15, 1)
                    widget._lock:Show()
                end
                icon:Show()
                widget._recipe_data = data
            else
                widget:Hide()
            end
        end,
        scissor_x, scissor_y, scissor_w, scissor_h,
        14, -L.ROW_HEIGHT, 1
    )
end

return { Create = Create }
