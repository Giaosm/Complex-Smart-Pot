local Config = require("config/config_manager")

local DEVICES = {
    {
        id = "cookpot",
        is_brewer = false,
        test = function(container)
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
                or prefab == "kyno_portablebrewer"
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
            return prefab == "kettle" or prefab == "portablekettle"
                or prefab == "brewery"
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
