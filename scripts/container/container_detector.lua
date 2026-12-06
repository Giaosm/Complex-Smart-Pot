-- 容器检测：判断容器类型（烹饪锅/酿酒桶/炼丹炉），配置表驱动
local Config = require("config/config_manager")

-- 设备定义：id / is_brewer(酿酒设备) / config_key(配置字段名，nil 始终启用) / test(判定函数)
local DEVICES = {
    {
        id = "cookpot",
        is_brewer = false,
        test = function(container)
            -- 先查本地 tag（纯字符串比较），再访问 replica，避免对每个候补实体都读网络组件
            if not container:HasTag("stewer") then return false end
            local rep = container.replica and container.replica.container
            return rep ~= nil and rep.type == "cooker" and rep:GetNumSlots() == 4
        end,
    },
    {
        id = "brewer",
        is_brewer = true,
        config_key = "enable_hof_compat",
        test = function(container)
            local prefab = container.prefab
            return prefab == "kyno_woodenkeg" or prefab == "kyno_preservesjar"
                or prefab == "kyno_portablebrewer"  -- or prefab == "kyno_wx78_inventorybrewer"  -- WX78 随身酿酒桶：挂在角色身上的子容器，当前寻设备逻辑搜不到，暂注释
        end,
    },
    {
        id = "myth",
        is_brewer = false,
        config_key = "enable_myth_compat",
        test = function(container)
            return container.prefab == "alchmy_fur"
        end,
    },
    {
        id = "xd",
        is_brewer = false,
        config_key = "enable_xd_compat",
        test = function(container)
            return container.prefab == "xd_liandanlu" or container.prefab == "xd_xcdf"
        end,
    },
    {
        id = "lj",
        is_brewer = false,
        config_key = "enable_lj_compat",
        test = function(container)
            return container.prefab == "lj_alchemy_furnace"
        end,
    },
    {
        id = "water",
        is_brewer = false,
        config_key = "enable_water_compat",
        test = function(container)
            local prefab = container.prefab
            -- 蒸馏器(distillers)需走堆叠设备(槽1酒类堆叠≥4)，暂不支持，注释掉
            return prefab == "kettle" or prefab == "portablekettle"
                or prefab == "brewery" -- or prefab == "distillers"
        end,
    },
}

local Detector = {}

function Detector.Match(container)
    if container == nil then return nil end
    for _, def in ipairs(DEVICES) do
        if (def.config_key == nil or Config[def.config_key] == true) and def.test(container) then
            return def
        end
    end
    return nil
end

return Detector
