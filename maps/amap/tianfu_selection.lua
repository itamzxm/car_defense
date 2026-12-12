-- 抽卡只返回有序技能名。品质抽取、面板创建、刷新扣费仍在原事件内。
local Runtime = require 'maps.amap.tianfu_runtime'
local Selection = {}
local category = {['法师'] = 'mage', ['战士'] = 'fighter', ['建造者'] = 'builder'}

local function first_skill(job, count)
    if count and count ~= 0 then return end
    if job == '建造者' and not Runtime.is_blacklisted('fuzhushou') then
        return 'fuzhushou'
    elseif job == '战士' then
        return 'genben'
    elseif job == '法师' then
        return 'mijingzhang'
    end
end

function Selection.choose(player, main, all, categories, random_k)
    local job = main.zhiye[player.name]
    local index = player.index
    local fixed = first_skill(job, main.tianfu_count[index])
    local options, chosen = {}, {}
    local enabled

    -- 只在遇到首个非黑名单项时初始化学习表。禁用过的卡仍属于已学习。
    local function collect(source, pool, exclude, seen)
        for _, skill in ipairs(source) do
            if not Runtime.is_blacklisted(skill) then
                enabled = enabled or Runtime.enabled_for(main, index)
                if enabled[skill] == nil and not chosen[skill] and skill ~= exclude
                    and not (seen and seen[skill]) then
                    pool[#pool + 1] = skill
                    if seen then seen[skill] = true end
                end
            end
        end
        return pool
    end

    -- 直接从临时池按位移除。交换末项会改变后续同一随机数对应的卡。
    local function draw(pool, count)
        for i = 1, math.min(count, #pool) do
            local skill = table.remove(pool, random_k(index, #pool))
            options[#options + 1] = skill
            chosen[skill] = true
        end
    end

    if job == '随机' then
        draw(collect(all, {}), 5)
    else
        local key = category[job] or ''
        if key ~= '' and categories[key] then
            draw(collect(categories[key], {}, fixed), 3)
        end
        -- 只有跨职业池在抽取前去重，其余池中重复项影响抽样权重与补位数。
        local other, seen = {}, {}
        for name, skills in pairs(categories) do
            if name ~= key then
                collect(skills, other, fixed, seen)
            end
        end
        draw(other, fixed and 1 or 2)
        if fixed and not Runtime.is_blacklisted(fixed) and not chosen[fixed] then
            table.insert(options, math.min(4, #options + 1), fixed)
            chosen[fixed] = true
        end
    end

    if #options < 5 then
        draw(collect(all, {}), 5 - #options)
    end
    local unique = {}
    for _, skill in ipairs(options) do
        if chosen[skill] then
            unique[#unique + 1] = skill
            chosen[skill] = nil
        end
    end
    return unique
end

return Selection
