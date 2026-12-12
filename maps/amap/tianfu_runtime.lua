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
    return function(player, skill, die)
        local index = player.index
        if player.afk_time > 36000 then return false end
        local character = player.character
        if not die and not (character and character.valid) then return false end
        local data = catalog[skill]
        local interval = data and data.time or 60
        if interval == 0 then interval = 1 end
        local cooldowns = cooldowns_for(TPT.get().skill_cooldowns, index)
        local tick = game.tick
        local last = cooldowns[skill]
        if last and not (tick - last >= interval) then return false end
        cooldowns[skill] = tick
        return true
    end
end

-- 到期先摘桶。断线、副本、AFK、无角色、禁用和黑名单仍续排，失效玩家或撤销的技能不续。
function Runtime.prepare(state, tick, bucket, WPT, renew, effects)
    state.due_buckets[tick] = nil
    local main = WPT.get()
    local enabled_all, qualities = main.tianfu_enabled, main.skill
    local learned = state.player_time_skills
    local owners = Schedule.cooldown_owners(state)
    local buckets, cooldowns_all = state.due_buckets, state.skill_cooldowns
    local pending, size = nil, 0
    for index, skills in pairs(bucket) do
        local player = game.players[index]
        if player and player.valid then
            local character = player.connected and player.force.name == 'player'
                and player.afk_time <= 36000 and player.character
            local ready = character and character.valid
            local enabled = enabled_all[index] or empty
            local name = player.name
            local quality = qualities[name] or empty
            local active = learned[name]
            local cooldowns = cooldowns_for(cooldowns_all, index)
            local factor
            for _, skill in ipairs(skills) do
                if active and active[skill] then
                    factor = renew(buckets, tick, index, skill, owners, main, name, factor)
                    if ready and not tianfu_blacklist[skill] and enabled[skill] ~= false
                        and effects[skill] then
                        if not pending then pending = {} end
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
    end
end

-- 只有需要发选择框时才涉及顺序。在线名单与全量名单的顺序可能不同。
local function rotation_target(state, cursor)
    local online = game.connected_players
    local count = #online
    if count == 0 then return nil, 0 end

    local players = game.players
    -- 历史离线数超过在线数时，先检查能否直接按人数推进游标。
    if #players - count > count then
        local ready = 0
        for _, player in pairs(online) do
            if player.valid and player.force.name == 'player' then
                if not state.choise_skill[player.name] then
                    ready = nil
                    break
                end
                ready = ready + 1
            end
        end
        if ready then return nil, ready end
    end

    local first, total = nil, 0
    for _, player in pairs(players) do
        if player.valid and player.connected and player.force.name == 'player' then
            total = total + 1
            first = first or player
            if total == cursor then return player, total end
        end
    end
    if cursor > total then return first, total end
    return nil, total
end

function Runtime.rotate(state, choose)
    local cursor = state.batch_player_index
    local player, count = rotation_target(state, cursor)
    if count == 0 then
        state.batch_player_index = 1
        return
    end
    if cursor > count then state.batch_player_index = 1 end
    if player and not state.choise_skill[player.name] then
        -- 先置位，选择框构造失败时不让后续轮转反复重建。
        state.choise_skill[player.name] = true
        choose(player)
    end
    state.batch_player_index = state.batch_player_index + 1
end

return Runtime
