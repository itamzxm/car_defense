-- 天赋时钟只改变现有索引和到期桶。桶内保留每一次授予、重复及原有先后次序。
local Schedule = {}

local quality = {1, 1.2, 1.4, 1.6, 1.8}

function Schedule.cooldown_owners(state)
    return state.skill_owners and state.skill_owners.chaopindianwang
end

-- false 表示保留原始间隔（尤其不取整）。nil 留给尚未处理本玩家第一项的调用方。
local function cooldown_factor(main, rpg, index, name)
    local enabled = main.tianfu_enabled[index]
    if not enabled or enabled.chaopindianwang ~= true then return false end
    local stats = rpg.get('rpg_t')[index]
    local mana = stats and stats.mana_max or 0
    if mana < 100 then return false end
    local learned = main.skill[name]
    local q = learned and learned.chaopindianwang or 1
    return 1 - math.min(0.3 * quality[q], math.floor(mana / 100) * 0.01)
end

-- 首次授予传入指定到期 tick。绑定周期定义后，重建和续排传入当前 tick。
-- 此处只绑定静态模块，倍率由调用方在同一玩家、同一批无回调的登记阶段复用。
function Schedule.bind(catalog, rpg)
    return function(buckets, tick, index, skill, owners, main, name, factor)
        if catalog then
            local data = catalog[skill]
            local interval = data and data.time or 60
            if interval <= 0 then interval = 1 end
            if owners and factor == nil then
                factor = owners[index] and cooldown_factor(main, rpg, index, name) or false
            end
            if factor then
                interval = math.max(1, math.floor(interval * factor))
            end
            tick = tick + interval
        end
        local bucket = buckets[tick]
        if not bucket then
            bucket = {}
            buckets[tick] = bucket
        end
        local list = bucket[index]
        if not list then
            list = {}
            bucket[index] = list
        end
        list[#list + 1] = skill
        return factor
    end
end

local enqueue_first = Schedule.bind()

function Schedule.grant(state, player, skill, catalog)
    if catalog[skill] then
        local name = player.name
        local skills = state.player_time_skills[name]
        if not skills then
            skills = {}
            state.player_time_skills[name] = skills
        end
        skills[skill] = true
        enqueue_first(state.due_buckets, game.tick + 1, player.index, skill)
    end
    local owners = state.skill_owners[skill]
    if not owners then
        owners = {}
        state.skill_owners[skill] = owners
    end
    owners[player.index] = true
end

function Schedule.revoke(state, player, skill)
    -- 旧桶不动。若到期前重授，旧条目与新条目都会按到期时的在册标记续排。
    local skills = state.player_time_skills[player.name]
    if skills then
        skills[skill] = nil
    end
    local owners = state.skill_owners[skill]
    if owners then
        owners[player.index] = nil
    end
end

function Schedule.rebuild(state, tick, players, renew, WPT)
    -- 一次顺序扫描，保留旧逻辑首个匹配的索引，包括离线玩家。
    local by_name = {}
    local step, list, index = pairs(players)
    local function index_of(name)
        while not by_name[name] and step do
            local player
            index, player = step(list, index)
            if index == nil then
                step = nil
                break
            end
            local key = player.name
            if key and not by_name[key] then
                by_name[key] = index
            end
        end
        return by_name[name]
    end

    local owners = Schedule.cooldown_owners(state)
    local main = owners and WPT.get()
    local buckets, count = {}, 0
    for name, skills in pairs(state.player_time_skills) do
        local index = index_of(name)
        if index then
            local factor
            for skill in pairs(skills) do
                factor = renew(buckets, tick, index, skill, owners, main, name, factor)
                count = count + 1
            end
        end
    end
    -- 修复中断保留整条旧链。成功后先换桶置位，日志异常也不重跑。
    state.due_buckets = buckets
    state.fix_tianfu_1_done = true
    return count
end

function Schedule.clean(state, tick)
    for due in pairs(state.due_buckets) do
        if due < tick then
            state.due_buckets[due] = nil
        end
    end
    state.last_bucket_clean = tick
end

return Schedule
