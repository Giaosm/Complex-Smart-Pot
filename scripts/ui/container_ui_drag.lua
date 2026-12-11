-- 容器UI可拖拽（智能锅面板随容器widget移动）
-- 棱镜/勋章接管拖拽时让位；位置只记在本局内存，退出即丢

-- 本体的 containerwidget 构造里 SetScale(.6)：GetScale() 含父级 HUD 缩放
local CONTAINER_SCALE = 0.6
local DOUBLE_CLICK_INTERVAL = 0.35
local DRAG_THRESHOLD = 3

local ContainerUiDrag = {}
local Config, PanelManager, AddClassPostConstruct = nil, nil, nil -- modmain 注入

-- 本体 Open 每次都按 widget.pos 摆回默认位置，不记的话拖完一关窗就跳回去了
local _ui_pos = {}

local function GetContainerWidget(cw)
    local rep = cw and cw.container and cw.container.replica and cw.container.replica.container
    return rep ~= nil and rep.GetWidget ~= nil and rep:GetWidget() or nil
end

local function SyncPanel(off, panel, x, y, z)
    if off ~= nil and panel ~= nil then
        panel:SetPosition(x + off.x, y + off.y, z + off.z)
    end
end

-- true = 对方接管拖拽。勋章在场时棱镜自动让位，故先判勋章
local function IsConflicted(cw)
    if TUNING ~= nil and TUNING.FUNCTIONAL_MEDAL_IS_OPEN == true then
        if TUNING.MEDAL_CLIENT_DRAG_SWITCH ~= true then return false end
        local setting = TUNING.MEDAL_CONTAINERDRAG_SETTING or 0
        if setting <= 0 then return false end
        if setting >= 2 then return true end
        local widget = GetContainerWidget(cw) -- 1 = 仅勋章容器（带 dragtype）
        return widget ~= nil and widget.dragtype ~= nil
    end
    local OPTS = rawget(_G, "CONFIGS_LEGION")
    return OPTS ~= nil and OPTS.DRAGABLEUI == true
end

local function ClearDragState(self)
    if self.followhandler ~= nil then
        self.followhandler:Remove()
        self.followhandler = nil
    end
    self.csp_drag = nil
    self.csp_moved = nil
end

function ContainerUiDrag.Init(config, panel_manager, addclasspostconstruct)
    Config, PanelManager, AddClassPostConstruct = config, panel_manager, addclasspostconstruct

    AddClassPostConstruct("widgets/containerwidget", function(self)
        local _Close = self.Close
        self.Close = function(self, ...)
            ClearDragState(self)
            self.csp_last_tap, self.csp_base_pos, self.csp_panel_offset, self.csp_uikey = nil, nil, nil, nil
            return _Close(self, ...)
        end

        local _Open = self.Open
        self.Open = function(self, container, doer, ...)
            _Open(self, container, doer, ...)
            if not Config.enable_ui_drag or IsConflicted(self) then return end

            local uikey = self.container.prefab
            local widget = GetContainerWidget(self)
            if widget ~= nil and widget.dragtype ~= nil then uikey = widget.dragtype end
            self.csp_uikey = uikey

            self.csp_base_pos = self:GetPosition() -- 本体刚摆回默认位置，正好当复位目标
            local saved = _ui_pos[uikey]
            if saved ~= nil then self:SetPosition(saved) end

            self:csp_BindTarget(self.bgimage)
            self:csp_BindTarget(self.bganim)
        end

        -- 方法统一 csp_ 前缀，避免与棱镜(l_*)、勋章(StartDrag 等)同名互覆盖
        function self:csp_BindTarget(uitarget)
            if not uitarget then return end
            local tip = STRINGS.CSP.DRAG_TIP or "右键拖拽移动窗口，双击恢复默认位置"
            -- 棱镜的 Open 链随后会用自己的 tooltip 覆盖，延迟一帧改回来
            local inst = self.inst
            if inst ~= nil and inst.DoTaskInTime ~= nil then
                inst:DoTaskInTime(0, function() if uitarget.SetTooltip ~= nil then uitarget:SetTooltip(tip) end end)
            else
                uitarget:SetTooltip(tip)
            end
            -- widget 复用：OnControl 只包一次，否则每次开容器叠一层闭包
            if uitarget.csp_drag_bound then return end
            uitarget.csp_drag_bound = true
            local old_OnControl = uitarget.OnControl
            uitarget.OnControl = function(sel, control, down, ...)
                local parent = sel:GetParent()
                if control == CONTROL_SECONDARY and parent ~= nil then
                    if down then parent:csp_OnDragPress() else parent:csp_EndDrag() end
                end
                return old_OnControl and old_OnControl(sel, control, down, ...)
            end
        end

        -- 位移全用标量：鼠标移动回调每帧都跑，省掉 Vector3 分配
        function self:csp_SetDragPos(x, y)
            local d = self.csp_drag
            if d == nil then return end
            if not self.csp_moved and math.abs(x - d.mx) + math.abs(y - d.my) > DRAG_THRESHOLD then
                self.csp_moved = true
            end
            local nx, ny = d.px + (x - d.mx) * d.k, d.py + (y - d.my) * d.k
            self:SetPosition(nx, ny, d.pz)
            SyncPanel(self.csp_panel_offset, d.panel, nx, ny, d.pz)
        end

        function self:csp_StartDrag()
            if self.followhandler ~= nil then return end
            local mousepos = TheInput:GetScreenPosition()
            local pos = self:GetPosition()
            local panel = PanelManager.GetPanel(self.container)
            if panel ~= nil then self.csp_panel_offset = panel:GetPosition() - pos end
            local scale = self:GetScale().x -- 拖动期间 UI 缩放不会变
            self.csp_drag = {
                mx = mousepos.x, my = mousepos.y,
                px = pos.x, py = pos.y, pz = pos.z,
                panel = panel,
                k = scale > 0 and (CONTAINER_SCALE / scale) or 1,
            }
            self.csp_moved = false
            self.followhandler = TheInput:AddMoveHandler(function(x, y)
                self:csp_SetDragPos(x, y)
                if not Input:IsMouseDown(MOUSEBUTTON_RIGHT) then self:csp_EndDrag() end
            end)
        end

        function self:csp_EndDrag()
            if self.csp_drag == nil then return end
            local dragged = self.csp_moved
            ClearDragState(self)
            self.csp_last_tap = (not dragged) and GetTime() or nil -- 只有"点一下"才算双击的第一下
            if dragged then _ui_pos[self.csp_uikey] = self:GetPosition() end
        end

        function self:csp_ResetPos()
            ClearDragState(self)
            self.csp_last_tap = nil
            _ui_pos[self.csp_uikey] = nil
            local base = self.csp_base_pos
            if base ~= nil then
                self:SetPosition(base)
                SyncPanel(self.csp_panel_offset, PanelManager.GetPanel(self.container), base.x, base.y, base.z)
            end
            print(STRINGS.CSP.UI_POS_RESET or "已重置烹饪锅UI位置")
        end

        function self:csp_OnDragPress()
            local last = self.csp_last_tap
            if last ~= nil and GetTime() - last <= DOUBLE_CLICK_INTERVAL then
                self:csp_ResetPos()
                return
            end
            self.csp_last_tap = nil
            self:csp_StartDrag()
        end
    end)
end

return ContainerUiDrag
