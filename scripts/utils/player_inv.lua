-- 玩家物品栏 replica：ThePlayer 可能尚未就绪（主菜单/切世界），取值统一在这里兜底
return function()
    return ThePlayer and ThePlayer.replica and ThePlayer.replica.inventory
end
