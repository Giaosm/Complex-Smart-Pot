local Set = {}

function Set.Merge(dst, src)
    if src ~= nil then
        for k in pairs(src) do
            dst[k] = true
        end
    end
    return dst
end

function Set.Copy(src)
    return Set.Merge({}, src)
end

function Set.Union(a, b)
    local out = Set.Merge({}, a)
    Set.Merge(out, b)
    return next(out) ~= nil and out or nil
end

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
