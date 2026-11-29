-- 键集合（set）小工具：项目里到处是「料理名 = true」这种集合的合并/比较，统一到这里
local Set = {}

-- 把 src 的所有键并入 dst（dst 必须是表；src 可为 nil）
function Set.Merge(dst, src)
    if src ~= nil then
        for k in pairs(src) do
            dst[k] = true
        end
    end
    return dst
end

-- src 的浅拷贝（src 可为 nil，返回空表）
function Set.Copy(src)
    return Set.Merge({}, src)
end

-- 两个集合取并集，返回新表；都为空时返回 nil（调用方普遍把空集合当"没有结果"）
function Set.Union(a, b)
    local out = Set.Merge({}, a)
    Set.Merge(out, b)
    return next(out) ~= nil and out or nil
end

-- 两个集合的键是否完全一致
function Set.Same(a, b)
    a, b = a or {}, b or {}
    for k in pairs(a) do
        if not b[k] then return false end
    end
    for k in pairs(b) do
        if not a[k] then return false end
    end
    return true
end

return Set
