local AtlasUtil = {}

function AtlasUtil.ResolvePath(path)
    if not path then return nil end
    return resolvefilepath_soft(path) or path
end

function AtlasUtil.HasTexture(atlas_path, tex_name)
    if not atlas_path or not tex_name then return false, nil end
    local resolved = resolvefilepath_soft(atlas_path)
    if resolved and TheSim:AtlasContains(resolved, tex_name) then
        return true, resolved
    end
    if TheSim:AtlasContains(atlas_path, tex_name) then
        return true, atlas_path
    end
    return false, nil
end

function AtlasUtil.ResolveAtlasPath(atlas_path, tex_name)
    if not atlas_path or atlas_path == "FROMNUM" then return nil end
    local has, resolved = AtlasUtil.HasTexture(atlas_path, tex_name)
    return has and resolved or nil
end

return AtlasUtil
