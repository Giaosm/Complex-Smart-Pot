-- 可行性（可做料理）判定：投影定向搜索
-- 语义对齐旧 MatchNonStacked：组合必须在锅/设备槽位里凑满，产物取命中配方中的最高优先级。
-- 做法：
--   A. 对每个料理探测其 test 的真实读集 (names 子集, tags 子集)，把食材按投影折叠成等价类
--   B. 按优先级从高到低，为每个料理在「自己的投影空间」里定向搜索一个能胜出的组合（找到即停）
--   C. 定向搜索失败但确实能满足的料理，退回全组合扫描，只测它自己
--   D. 弹窗「可做配方」需要某料理的**全部**组合时，用 EnumCombos 在该料理投影空间内按需枚举
local F = {}

F.stats = {
    leaves = 0, variants = 0, evals = 0, winner_tests = 0,
    fallback_dishes = 0, fallback_evals = 0, unsafe = 0,
}

local EMPTY = {}

local function Lcg(seed)
    local s = seed
    return function(n)
        s = (s * 1103515245 + 12345) % 2147483648
        return (s % n) + 1
    end
end

-- ============ 读集探测 ============
local function BuildProbes(ingredients, ing_names, count, seed)
    if #ing_names == 0 then return { { {}, {} } } end
    local rnd = Lcg(seed or 20261202)
    local probes = {}
    for _ = 1, count do
        local names, tags = {}, {}
        for _ = 1, 4 do
            local nm = ing_names[rnd(#ing_names)]
            names[nm] = (names[nm] or 0) + 1
            local d = ingredients[nm]
            if d and d.tags then
                for t, v in pairs(d.tags) do tags[t] = (tags[t] or 0) + v end
            end
        end
        probes[#probes + 1] = { names, tags }
    end
    probes[#probes + 1] = { {}, {} }
    return probes
end

local function ProbeReadSets(cooker, test, probes, verify_n)
    local N, T = {}, {}
    local rnd = Lcg(777)

    local function run_probe(pn, pt, mode)
        local memo_n, memo_t = {}, {}
        local pnames = setmetatable({}, {
            __index = function(_, k)
                N[k] = true
                if mode == "max" then return 4 end
                if mode == "rand" then
                    local v = memo_n[k]
                    if v == nil then
                        v = rnd(5) - 1
                        memo_n[k] = v
                    end
                    if v == 0 then return nil end
                    return v
                end
                return rawget(pn, k)
            end,
        })
        local ptags = setmetatable({}, {
            __index = function(_, k)
                T[k] = true
                if mode == "max" then return 4 end
                if mode == "rand" then
                    local v = memo_t[k]
                    if v == nil then
                        v = rnd(5) - 1
                        memo_t[k] = v
                    end
                    if v == 0 then return nil end
                    return v
                end
                return rawget(pt, k)
            end,
        })
        pcall(test, cooker, pnames, ptags)
    end

    for i = 1, #probes do run_probe(probes[i][1], probes[i][2], nil) end
    for _ = 1, 4 do
        run_probe({}, {}, "max")
        run_probe({}, {}, nil)
    end
    for _ = 1, 80 do run_probe({}, {}, "rand") end

    -- 校验：裁剪入参后结果是否一致（test 只读被读到的 key，理论上恒等）
    local bad = 0
    for i = 1, math.min(verify_n, #probes - 1) do
        local pn, pt = probes[#probes - i][1], probes[#probes - i][2]
        local ok1, r1 = pcall(test, cooker, pn, pt)
        local cn, ct = {}, {}
        for k in pairs(N) do local v = pn[k]; if v then cn[k] = v end end
        for k in pairs(T) do local v = pt[k]; if v then ct[k] = v end end
        local ok2, r2 = pcall(test, cooker, cn, ct)
        if ((ok1 and r1) and true or false) ~= ((ok2 and r2) and true or false) then
            bad = bad + 1
        end
    end
    return N, T, bad == 0
end

local function BuildModels(cooker, all_items, ctx, opts)
    -- 探测样本只在确有料理需要建模时才构建（热路径上模型已缓存，可省掉这次分配）
    local probes
    local function GetProbes()
        if probes == nil then
            local ing_names = {}
            for n in pairs(ctx.ingredients) do ing_names[#ing_names + 1] = n end
            table.sort(ing_names)
            probes = BuildProbes(ctx.ingredients, ing_names, opts.probe_count or 160)
        end
        return probes
    end

    local models = {}
    for _, item in ipairs(all_items) do
        local ok_cooker = ctx.cooker_recipes == nil or ctx.cooker_recipes[item.prefab]
        if ok_cooker and (opts.env_only ~= true or item.is_environment_locked == true) then
            if opts.prefilter == nil or opts.prefilter(item) then
                local def = item.recipe_def
                local test = def and def.test
                if test then
                    local m = item._feas_model
                    local prio = def.priority or 0
                    local env = item.is_environment_locked == true
                    if not m or m.test ~= test or m.priority ~= prio or m.env ~= env
                        or m.cooker ~= cooker or m.dim ~= item.env_dim then
                        local N, T, safe = ProbeReadSets(cooker, test, GetProbes(), opts.verify_count or 80)
                        m = { name = item.prefab, test = test, priority = prio, env = env,
                              N = N, T = T, safe = safe, item = item, dim = item.env_dim,
                              cooker = cooker }
                        item._feas_model = m
                    end
                    if not m.safe then F.stats.unsafe = F.stats.unsafe + 1 end
                    models[#models + 1] = m
                elseif opts.check_counts ~= nil
                    and item.recipe_requirements ~= nil
                    and item.recipe_requirements.minnames ~= nil then
                    -- 无原始 test：与旧实现一致，退回需求推导判定
                    models[#models + 1] = {
                        name = item.prefab,
                        test = nil,
                        priority = (item.recipe_def and item.recipe_def.priority) or 0,
                        env = item.is_environment_locked == true,
                        N = nil, T = nil, safe = true, item = item,
                    }
                end
            end
        end
    end
    table.sort(models, function(a, b)
        if a.priority ~= b.priority then return a.priority > b.priority end
        return a.name < b.name
    end)
    return models
end

-- ============ 上下文 ============
local function BuildContext(cooker, all_items, bag_counts, fixed_counts, cooker_recipes,
                            max_slots, ingredients, aliases, pot_counts, opts)
    fixed_counts = fixed_counts or EMPTY
    pot_counts = pot_counts or EMPTY
    aliases = aliases or EMPTY
    bag_counts = bag_counts or EMPTY

    local total_fixed = 0
    for _, c in pairs(fixed_counts) do total_fixed = total_fixed + c end
    local free_slots = max_slots - total_fixed
    if free_slots <= 0 then return nil end

    local types, assigned, max_counts, var_counts = {}, {}, {}, {}
    local function add_type(p)
        if assigned[p] then return end
        assigned[p] = true
        types[#types + 1] = p
        local cap = (bag_counts[p] or 0) + (pot_counts[p] or 0)
        if cap > max_slots then cap = max_slots end
        max_counts[p] = cap
        -- 锅里已有料已作为基数计入，可再补的量必须扣掉它，避免同一份料被算两次
        local v = cap - (fixed_counts[p] or 0)
        var_counts[p] = v > 0 and v or 0
    end
    for p in pairs(fixed_counts) do add_type(p) end
    for p in pairs(bag_counts) do add_type(p) end
    table.sort(types)

    local total_avail = 0
    for i = 1, #types do total_avail = total_avail + max_counts[types[i]] end
    if total_avail < max_slots then return nil end

    local ctx = {
        cooker = cooker,
        ingredients = ingredients,
        aliases = aliases,
        max_slots = max_slots,
        free_slots = free_slots,
        types = types,
        max_counts = max_counts,
        var_counts = var_counts,
        base_names = {},
        base_tags = {},
        base_list = {},
        cooker_recipes = cooker_recipes,
        check = opts and opts.check_counts or nil,
        env_dims_fn = opts and opts.env_dims_fn or nil,
    }
    for p, c in pairs(fixed_counts) do
        ctx.base_names[p] = (ctx.base_names[p] or 0) + c
        local d = ingredients[aliases[p] or p]
        if d and d.tags then
            for t, v in pairs(d.tags) do ctx.base_tags[t] = (ctx.base_tags[t] or 0) + v * c end
        end
        for _ = 1, c do ctx.base_list[#ctx.base_list + 1] = p end
    end
    table.sort(ctx.base_list)

    ctx.models = BuildModels(cooker, all_items, ctx, opts or EMPTY)
    ctx.n_models = #ctx.models
    if ctx.n_models == 0 then return nil end

    return ctx
end

-- 调用单个料理的判定：优先原始 test，无 test 时退回需求推导
local function RunModel(ctx, m, names, tags)
    if m.test ~= nil then
        local ok, r = pcall(m.test, ctx.cooker, names, tags)
        return ok and r
    elseif ctx.check ~= nil then
        local ok, r = pcall(ctx.check, m.item, names, tags, nil, ctx.ingredients)
        return ok and r
    end
    return false
end

-- 判定某具体组合在指定分流里的胜者（只考虑优先级 >= floor 的配方）
local function EvalCombo(ctx, names, tags, floor, env_stream)
    local winners, maxp = nil, nil
    for i = 1, ctx.n_models do
        local m = ctx.models[i]
        if m.env == env_stream then
            if maxp ~= nil and m.priority < maxp then break end
            if m.priority < floor then break end
            F.stats.winner_tests = F.stats.winner_tests + 1
            local ret = RunModel(ctx, m, names, tags)
            if ret then
                winners = winners or {}
                winners[m.name] = m.priority
                if maxp == nil or m.priority > maxp then maxp = m.priority end
            end
        end
    end
    return winners, maxp
end

-- ============ 等价类 ============
local function BuildClasses(model, ctx)
    local types, var_counts = ctx.types, ctx.var_counts
    local ingredients, aliases = ctx.ingredients, ctx.aliases
    local classes, seen = {}, {}
    for i = 1, #types do
        local p = types[i]
        local cap = var_counts[p] or 0
        if cap > 0 then
            local nm = model.N[p] and p or ""
            local d = ingredients[aliases[p] or p]
            local tk = {}
            if d and d.tags then
                for t, v in pairs(d.tags) do
                    if model.T[t] then tk[#tk + 1] = t .. "=" .. v end
                end
            end
            table.sort(tk)
            local key = nm .. "|" .. table.concat(tk, ",")
            local c = seen[key]
            if not c then
                c = { nm = nm, cap = 0, prefabs = {}, tagflat = {} }
                seen[key] = c
                classes[#classes + 1] = c
            end
            c.cap = c.cap + cap
            c.prefabs[#c.prefabs + 1] = p
        end
    end
    -- 类内成员：优先“素净”的（总标签数少的更不容易触发高优先级料理），其次容量大者
    local tag_count = {}
    for i = 1, #types do
        local p = types[i]
        local d = ingredients[aliases[p] or p]
        local n = 0
        if d and d.tags then for _ in pairs(d.tags) do n = n + 1 end end
        tag_count[p] = n
    end
    for i = 1, #classes do
        local c = classes[i]
        local pl = c.prefabs
        table.sort(pl, function(a, b)
            local ta, tb = tag_count[a] or 0, tag_count[b] or 0
            if ta ~= tb then return ta < tb end
            local ca, cb = var_counts[a] or 0, var_counts[b] or 0
            if ca ~= cb then return ca > cb end
            return a < b
        end)
        local rep = pl[1]
        local d = ingredients[aliases[rep] or rep]
        local flat = {}
        if d and d.tags then
            for t, v in pairs(d.tags) do
                if model.T[t] then flat[#flat + 1] = t; flat[#flat + 1] = v end
            end
        end
        c.tagflat = flat
    end
    return classes
end

-- 由类多重集还原具体组合（只含背包/锅里可补的部分）；variant 控制同一类里换用不同成员
local function Materialize(classes, sel_idx, sel_take, depth, var_counts, variant)
    local used, combo = {}, {}
    for d = 1, depth do
        local cls = classes[sel_idx[d]]
        local need = sel_take[d]
        local pl = cls.prefabs
        local np = #pl
        local start = ((variant or 0) % np) + 1
        local guard = 0
        local i = start
        while need > 0 and guard < np do
            local p = pl[i]
            local cap = (var_counts[p] or 0) - (used[p] or 0)
            if cap > 0 then
                local take = need < cap and need or cap
                for _ = 1, take do combo[#combo + 1] = p end
                used[p] = (used[p] or 0) + take
                need = need - take
            end
            i = (i % np) + 1
            guard = guard + 1
        end
        if need > 0 then return nil end
    end
    return combo
end

-- 完整组合（锅里已有料 + 本次补的料），排序后作为映射 key
local function FullCombo(ctx, free_combo)
    local full = {}
    for i = 1, #ctx.base_list do full[#full + 1] = ctx.base_list[i] end
    if free_combo then
        for i = 1, #free_combo do full[#full + 1] = free_combo[i] end
    end
    table.sort(full)
    return full
end

local function ExpandToNamesTags(full, ingredients, aliases)
    local names, tags = {}, {}
    for i = 1, #full do
        local p = full[i]
        names[p] = (names[p] or 0) + 1
        local d = ingredients[aliases[p] or p]
        if d and d.tags then
            for t, v in pairs(d.tags) do tags[t] = (tags[t] or 0) + v end
        end
    end
    return names, tags
end

-- 投影入参：基数 + 选中的等价类
local function ProjectedInputs(ctx, classes, sel_idx, sel_take, depth)
    local pn, pt = {}, {}
    for k, v in pairs(ctx.base_names) do pn[k] = v end
    for k, v in pairs(ctx.base_tags) do pt[k] = v end
    for i = 1, depth do
        local cls = classes[sel_idx[i]]
        local take = sel_take[i]
        if cls.nm ~= "" then pn[cls.nm] = (pn[cls.nm] or 0) + take end
        local flat = cls.tagflat
        for f = 1, #flat, 2 do
            local tk = flat[f]
            pt[tk] = (pt[tk] or 0) + flat[f + 1] * take
        end
    end
    return pn, pt
end

-- 在等价类空间枚举「凑满免费槽位」的多重集；emit(depth) 返回 true 时提前结束
local function EnumerateClassMultisets(classes, remaining, sel_idx, sel_take, emit)
    local ncls = #classes
    local function dfs(idx, depth, left)
        if left == 0 then return emit(depth) end
        if idx > ncls then return false end
        local cap = classes[idx].cap
        if cap > left then cap = left end
        for take = cap, 1, -1 do
            sel_idx[depth + 1] = idx
            sel_take[depth + 1] = take
            if dfs(idx + 1, depth + 1, left - take) then return true end
        end
        return dfs(idx + 1, depth, left)
    end
    return dfs(1, 0, remaining)
end

-- 全组合枚举：以锅里锁料为基数逐槽补料，emit(free, names, tags) 返回 true 时提前结束。
-- 定向搜索失效（读集不可靠）或被更高优先级料理挡住时用它，保证不漏解。
local function EnumerateAll(ctx, emit)
    local types, var_counts = ctx.types, ctx.var_counts
    local names, tags = {}, {}
    for k, v in pairs(ctx.base_names) do names[k] = v end
    for k, v in pairs(ctx.base_tags) do tags[k] = v end

    local tagvec = {}
    for i = 1, #types do
        local p = types[i]
        local d = ctx.ingredients[ctx.aliases[p] or p]
        local flat = {}
        if d and d.tags then
            for t, v in pairs(d.tags) do flat[#flat + 1] = t; flat[#flat + 1] = v end
        end
        tagvec[p] = flat
    end

    local acc = {}
    local stopped = false
    local function leaf()
        local free = {}
        for p, c in pairs(acc) do
            for _ = 1, c do free[#free + 1] = p end
        end
        if emit(free, names, tags) then stopped = true end
    end
    local function dfs(idx, remaining)
        if stopped then return end
        if remaining == 0 then leaf() return end
        if idx > #types then return end
        local p = types[idx]
        local cap = var_counts[p] or 0
        if cap > remaining then cap = remaining end
        local flat = tagvec[p]
        for take = cap, 1, -1 do
            names[p] = (names[p] or 0) + take
            for f = 1, #flat, 2 do
                local tk = flat[f]
                tags[tk] = (tags[tk] or 0) + flat[f + 1] * take
            end
            acc[p] = (acc[p] or 0) + take
            dfs(idx + 1, remaining - take)
            acc[p] = acc[p] - take
            if acc[p] == 0 then acc[p] = nil end
            for f = 1, #flat, 2 do
                local tk = flat[f]
                local nv = tags[tk] - flat[f + 1] * take
                if nv == 0 then tags[tk] = nil else tags[tk] = nv end
            end
            local rem = names[p] - take
            if rem == 0 then names[p] = nil else names[p] = rem end
            if stopped then return end
        end
        dfs(idx + 1, remaining)
    end
    dfs(1, ctx.free_slots)
end
-- ============ 主流程：可做料理集合 ============
function F.Solve(cooker, all_items, bag_counts, fixed_counts, cooker_recipes, max_slots,
                 ingredients, aliases, pot_counts, opts)
    opts = opts or EMPTY
    local ctx = BuildContext(cooker, all_items, bag_counts, fixed_counts, cooker_recipes,
                             max_slots, ingredients, aliases, pot_counts, opts)
    if not ctx then return nil end

    local result, result_env = {}, {}
    local combos_map, env_combos_map = {}, {}
    local n_models = ctx.n_models

    local yield_fn = opts.yield_fn
    local yield_every = opts.yield_every or 0
    local tick = 0
    local function MaybeYield()
        if yield_fn == nil then return end
        tick = tick + 1
        if yield_every > 0 and tick % yield_every == 0 then
            yield_fn(result, combos_map, result_env, env_combos_map)
        end
    end

    local function Record(combo, names, tags, d, env_stream)
        local winners, maxp = EvalCombo(ctx, names, tags, d.priority, env_stream)
        if not winners or maxp == nil or winners[d.name] == nil or winners[d.name] ~= maxp then
            return false
        end
        local key = table.concat(combo, ",")
        if env_stream then
            -- 维度聚合与旧实现一致：命中该组合的所有环境料理（不限优先级）的 env_dim
            local dims = {}
            for i = 1, ctx.n_models do
                local m = ctx.models[i]
                if m.env and m.dim and RunModel(ctx, m, names, tags) then dims[m.dim] = true end
            end
            if next(dims) == nil and ctx.env_dims_fn then
                local fd = ctx.env_dims_fn(names, tags)
                if fd then for k in pairs(fd) do dims[k] = true end end
            end
            env_combos_map[key] = { dims = dims, matched = winners }
            for k, p in pairs(winners) do
                if p == maxp then result_env[k] = true end
            end
        else
            combos_map[key] = winners
            for k, p in pairs(winners) do
                if p == maxp then result[k] = true end
            end
        end
        return true
    end

    -- 全组合扫描兜底（只测目标料理，命中后再判胜者）
    local function FallbackScan(d, env_stream)
        F.stats.fallback_dishes = F.stats.fallback_dishes + 1
        EnumerateAll(ctx, function(free, names, tags)
            F.stats.fallback_evals = F.stats.fallback_evals + 1
            if RunModel(ctx, d, names, tags) then
                local full = FullCombo(ctx, free)
                local n2, t2 = ExpandToNamesTags(full, ctx.ingredients, ctx.aliases)
                if Record(full, n2, t2, d, env_stream) then return true end
            end
            MaybeYield()
            return false
        end)
    end

    local budget = opts.budget or 20000
    local variants = opts.variants or 6

    for mi = 1, n_models do
        local d = ctx.models[mi]
        local env_stream = d.env == true
        local done = env_stream and result_env[d.name] or result[d.name]
        if not done then
            local classes = BuildClasses(d, ctx)
            local ncls = #classes
            local found = false
            local leaves = 0
            local satisfied_any = false

            if ncls > 0 then
                local sel_idx, sel_take = {}, {}
                EnumerateClassMultisets(classes, ctx.free_slots, sel_idx, sel_take, function(depth)
                    leaves = leaves + 1
                    F.stats.leaves = F.stats.leaves + 1
                    local pn, pt = ProjectedInputs(ctx, classes, sel_idx, sel_take, depth)
                    F.stats.evals = F.stats.evals + 1
                    if RunModel(ctx, d, pn, pt) then
                        satisfied_any = true
                        for v = 0, variants - 1 do
                            local free = Materialize(classes, sel_idx, sel_take, depth, ctx.var_counts, v)
                            if free then
                                F.stats.variants = F.stats.variants + 1
                                local full = FullCombo(ctx, free)
                                local names, tags = ExpandToNamesTags(full, ctx.ingredients, ctx.aliases)
                                if Record(full, names, tags, d, env_stream) then
                                    found = true
                                    return true
                                end
                            end
                        end
                    end
                    MaybeYield()
                    return found or leaves > budget
                end)
            end

            -- 定向枚举没找到解时有两种情况需要全扫兜底，否则会把可做误判为不可做：
            --   1) satisfied_any：能做出但这个组合被更高优先级料理抢走，需找“能避开它们”的组合
            --   2) leaves > budget：叶子预算耗尽提前中止，后面还有未扫到的组合
            -- 只有「扫完且确实做不出」（leaves <= budget 且 satisfied_any 为假）才判不可做
            if not found and (satisfied_any or leaves > budget) then
                FallbackScan(d, env_stream)
            end
        end
    end

    return next(result) and result or nil,
           next(combos_map) and combos_map or nil,
           next(result_env) and result_env or nil,
           env_combos_map
end

-- ============ 单料理：全部可做组合（弹窗「可做配方」） ============
-- 组合串为「锅里已有料 + 本次补料」的完整多重集；目标料理必须是该组合的最高优先级产物。
-- 支持按 opts.yield_fn 分片、按 opts.max_combos 截断（弹窗首屏与后台补算共用同一实现）。
local function AllConcreteCombos(ctx, classes, sel_idx, sel_take, depth, emit)
    local acc = {}
    local var_counts = ctx.var_counts
    local stopped = false
    local function rec(d)
        if stopped then return end
        if d > depth then
            local free = {}
            for p, c in pairs(acc) do
                for _ = 1, c do free[#free + 1] = p end
            end
            if emit(free) then stopped = true end
            return
        end
        local cls = classes[sel_idx[d]]
        local need = sel_take[d]
        local pl = cls.prefabs
        local function choose(i, remaining)
            if stopped then return end
            if remaining == 0 then rec(d + 1) return end
            if i > #pl then return end
            local p = pl[i]
            local free = (var_counts[p] or 0) - (acc[p] or 0)
            local max_take = free < remaining and free or remaining
            for take = max_take, 0, -1 do
                if take > 0 then acc[p] = (acc[p] or 0) + take end
                choose(i + 1, remaining - take)
                if take > 0 then
                    local nv = acc[p] - take
                    if nv == 0 then acc[p] = nil else acc[p] = nv end
                end
                if stopped then return end
            end
        end
        choose(1, need)
    end
    rec(1)
end

function F.EnumCombos(cooker, all_items, target_item, bag_counts, fixed_counts, cooker_recipes,
                      max_slots, ingredients, aliases, pot_counts, opts)
    opts = opts or EMPTY
    local ctx = BuildContext(cooker, all_items, bag_counts, fixed_counts, cooker_recipes,
                             max_slots, ingredients, aliases, pot_counts, opts)
    if not ctx then return nil end

    local d
    for i = 1, ctx.n_models do
        if ctx.models[i].name == target_item.prefab then d = ctx.models[i] break end
    end
    if not d then return nil end

    local env_stream = d.env == true
    local out = opts.out or {}
    local seen = {}

    local limit = opts.max_combos or math.huge
    local yield_fn = opts.yield_fn
    local yield_every = opts.yield_every or 0
    local steps, truncated = 0, false

    local function Tick()
        if yield_fn == nil or yield_every <= 0 then return end
        steps = steps + 1
        if steps >= yield_every then
            steps = 0
            yield_fn(#out, truncated)
        end
    end

    local function TryCombo(free)
        if #out >= limit then
            truncated = true
            return true
        end
        local full = FullCombo(ctx, free)
        local key = table.concat(full, ",")
        if seen[key] then return false end
        local names, tags = ExpandToNamesTags(full, ctx.ingredients, ctx.aliases)
        local winners, maxp = EvalCombo(ctx, names, tags, d.priority, env_stream)
        if winners and maxp ~= nil and winners[d.name] ~= nil and winners[d.name] == maxp then
            seen[key] = true
            out[#out + 1] = full
        end
        Tick()
        return false
    end

    local classes = BuildClasses(d, ctx)
    local ncls = #classes

    if d.safe == false or ncls == 0 then
        -- 读集不可靠（或投影塌缩）：退回全组合扫描，保证不漏
        EnumerateAll(ctx, function(free, names, tags)
            if RunModel(ctx, d, names, tags) then TryCombo(free) end
            Tick()
            return truncated
        end)
        return out, truncated
    end

    -- 在目标料理的投影空间内枚举：先在投影入参上筛掉不可能满足的叶子，再展开全部具体组合
    local sel_idx, sel_take = {}, {}
    EnumerateClassMultisets(classes, ctx.free_slots, sel_idx, sel_take, function(depth)
        local pn, pt = ProjectedInputs(ctx, classes, sel_idx, sel_take, depth)
        if RunModel(ctx, d, pn, pt) then
            F.stats.leaves = F.stats.leaves + 1
            AllConcreteCombos(ctx, classes, sel_idx, sel_take, depth, TryCombo)
        end
        Tick()
        return truncated
    end)

    return out, truncated
end

return F
