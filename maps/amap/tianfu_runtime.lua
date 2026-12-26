-- 天赋准入与派发。已学习、显式启用和周期技能未禁用是三个不同条件。
local Schedule = require 'maps.amap.tianfu_schedule'
local Runtime = {}
local empty = {}

local tianfu_blacklist = {
    ['tls'] = '通灵术',
    ['hmds'] = '黑魔导师',
    ['zhs'] = '黑暗召唤',
    ['wlfs'] = '亡灵法师',
    ['wanglingdajun'] = '秽土转生',
    ['mdt'] = '魔盗团',
    ['guanjia'] = '管家',
    ['jiantazhe'] = '践踏者',
    ['wuqidashi'] = '电磁专家',
    ['zhiming'] = '会心一击'
}

function Runtime.is_blacklisted(skill)
    return tianfu_blacklist[skill] ~= nil
end

function Runtime.enabled_for(main, index)
    local enabled = main.tianfu_enabled[index]
    if not enabled then
        enabled = {}
        main.tianfu_enabled[index] = enabled
    end
    return enabled
end

local function cooldowns_for(all, index)
    local cooldowns = all[index]
    if not cooldowns then
        cooldowns = {}
        all[index] = cooldowns
    end
    return cooldowns
end

-- 触发技能按事件即时判断。死亡类验 AFK 但可无角色，与周期续排互不替代。
function Runtime.trigger_gate(TPT, catalog)
    local function interval_for(skill)
        local data = catalog[skill]
        local interval = data and data.time or 60
        return interval == 0 and 1 or interval
    end

    -- Only an existing persisted cooldown can rule out a read-only search.
    -- This preview never claims a trigger or materializes a player cooldown row.
    local function cooldown_blocks(all, index, skill)
        local cooldowns = type(all) == 'table' and rawget(all, index)
        local last = type(cooldowns) == 'table' and rawget(cooldowns, skill)
        if type(last) ~= 'number' then return false end
        return not (game.tick - last >= interval_for(skill))
    end

    return function(player, skill, die)
        local index = player.index
        if player.afk_time > 36000 then return false end
        local character = player.character
        if not die and not (character and character.valid) then return false end
        local interval = interval_for(skill)
        local cooldowns = cooldowns_for(TPT.get().skill_cooldowns, index)
        local tick = game.tick
        local last = cooldowns[skill]
        if last and not (tick - last >= interval) then return false end
        cooldowns[skill] = tick
        return true
    end, cooldown_blocks
end

-- 仅复用执行完且已清空的列表。嵌套派发与中断的调用不会共用在途列表。
local spare

-- 到期先摘桶。断线、副本、AFK、无角色、禁用和黑名单仍续排，失效玩家或撤销的技能不续。
function Runtime.prepare(state, tick, bucket, WPT, renew, effects, online_players, player_names)
    state.due_buckets[tick] = nil
    local main = WPT.get()
    local enabled_all, qualities = main.tianfu_enabled, main.skill
    local learned = state.player_time_skills
    local owners = Schedule.cooldown_owners(state)
    local buckets, cooldowns_all = state.due_buckets, state.skill_cooldowns
    local pending, size = nil, 0
    for index, skills in pairs(bucket) do
        local name = player_names[index]
        local player = online_players[index]
        if name and (not player or player.valid) then
            local active = learned[name]
            local cooldowns = cooldowns_for(cooldowns_all, index)
            local factor, enabled, quality
            for _, skill in ipairs(skills) do
                if active and active[skill] then
                    factor = renew(buckets, tick, index, skill, owners, main, name, factor)
                    -- 同组首个在册项才检查准入。离线组只续排，数值仍取本刻状态。
                    if player and not enabled then
                        local character = player.force.name == 'player' and player.afk_time <= 36000 and player.character
                        if character and character.valid then
                            enabled = enabled_all[index] or empty
                            quality = qualities[name] or empty
                        else
                            player = nil
                        end
                    end
                    if player and not tianfu_blacklist[skill] and enabled[skill] ~= false
                        and effects[skill] then
                        if not pending then
                            pending, spare = spare or {}, nil
                        end
                        pending[size + 1] = player
                        pending[size + 2] = skill
                        pending[size + 3] = quality[skill] or 1
                        pending[size + 4] = cooldowns
                        size = size + 4
                    end
                end
            end
        end
    end
    return pending or empty
end

-- 品质与原冷却子表取自准备阶段。每项临执行才写冷却并重新取实现，允许回调改表、重入或抛错。
function Runtime.execute(pending, tick, effects)
    for i = 1, #pending, 4 do
        local skill = pending[i + 1]
        pending[i + 3][skill] = tick
        effects[skill](pending[i], pending[i + 2])
        pending[i], pending[i + 1], pending[i + 2], pending[i + 3] = nil, nil, nil, nil
    end
    spare = pending
end

-- 全员已选时只需人数。还有人待选就返回 nil，让调用者按原名单顺序定位。
function Runtime.completed_count(online, chosen, names)
    local count = 0
    for index, player in pairs(online) do
        if player.valid and player.force.name == 'player' then
            if not chosen[names[index]] then return nil end
            count = count + 1
        end
    end
    return count
end

return Runtime
