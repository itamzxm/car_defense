-- 世界19、21的科研天赋规则。两个世界继续使用各自的旧存档键。
local ScienceTalents = {}
local CAP = 60

local PACK_TALENTS = {
    ['logistic-science-pack'] = 1,
    ['military-science-pack'] = 1,
    ['chemical-science-pack'] = 1,
    ['production-science-pack'] = 1,
    ['utility-science-pack'] = 1,
    ['space-science-pack'] = 1,
    ['metallurgic-science-pack'] = 2,
    ['electromagnetic-science-pack'] = 2,
    ['agricultural-science-pack'] = 2,
    ['cryogenic-science-pack'] = 3,
    ['promethium-science-pack'] = 5,
}

-- reset_map 强制研发的科技不计入，也不触发世界21的基地扩张。
local SCRIPT_RESEARCH = {
    ['cliff-explosives'] = true,
    ['advanced-asteroid-processing'] = true,
    ['asteroid-reprocessing'] = true,
}

local function count_up_to(skills, limit)
    if not skills then return 0 end
    local n = 0
    for _ in pairs(skills) do
        n = n + 1
        if n == limit then return n end
    end
    return n
end

function ScienceTalents.bind(WPT, tianfu, tianfu_table, world, on_research)
    local queue_key = 'world' .. world .. '_talent_queue'
    local granted_key = 'world' .. world .. '_science_granted'
    local hooks = {}

    local function player_skills(name)
        local main = WPT.get()
        return main.skill and main.skill[name]
    end

    local function enqueue(player_index, count)
        local this = WPT.get()
        local queue = this[queue_key]
        if not queue then
            queue = {}
            this[queue_key] = queue
        end
        local entry = queue[player_index]
        if not entry then
            entry = {remaining = 0, total = 0}
            queue[player_index] = entry
        end
        entry.remaining = entry.remaining + count
        entry.total = entry.total + count
    end

    local function grant(pack, count, online)
        local this = WPT.get()
        local granted = this[granted_key]
        if not granted then
            granted = {}
            this[granted_key] = granted
        end
        local players = granted[pack]
        if players == nil then
            players = {}
            granted[pack] = players
        end
        online = online or game.connected_players
        for _, player in pairs(online) do
            if player and player.valid and player.force.name == 'player' and not players[player.name] then
                players[player.name] = true
                enqueue(player.index, count)
            end
        end
        return online
    end

    function hooks.research_finished(event)
        local this = WPT.get()
        if (this and this.world_number or 0) ~= world then return end
        local tech = event.research
        if not tech or not tech.valid or tech.force.index ~= game.forces.player.index then return end
        if SCRIPT_RESEARCH[tech.name] then return end

        -- 世界21先扩地，即使该项科技没有任何可发放科技瓶。
        if on_research then on_research() end

        local proto = tech.prototype
        local ingredients = proto and proto.research_unit_ingredients
        if not ingredients then return end
        -- Keep pack-first ordering and live player checks. No host action
        -- can change the connections between this event's grants.
        local online
        for _, ing in ipairs(ingredients) do
            local count = PACK_TALENTS[ing.name]
            if count then online = grant(ing.name, count, online) end
        end
    end

    function hooks.catch_up(player)
        if not player or not player.valid or player.force.name ~= 'player' then return end
        local granted = WPT.get()[granted_key]
        if not granted then return end
        for pack, players in pairs(granted) do
            local count = PACK_TALENTS[pack]
            if not players[player.name] and count then
                players[player.name] = true
                enqueue(player.index, count)
            end
        end
    end

    function hooks.process_queue()
        local this = WPT.get()
        if (this and this.world_number or 0) ~= world then return end
        local queue = this[queue_key]
        if not queue then return end
        for index, entry in pairs(queue) do
            local player = game.players[index]
            if not player or not player.valid or player.force.name ~= 'player' then
                queue[index] = nil
            elseif count_up_to(player_skills(player.name), CAP) >= CAP then
                queue[index] = nil
                player.print({'amap.world19_talent_cap'}, {r = 1, g = 0.4, b = 0.4})
            elseif not player.gui.screen['选择你的天赋'] then
                -- 90k 池逐次弹窗，保持旧版的计数、顺序和完成提示。
                tianfu.get_new_tianfu(player, 'mid')
                this.tianfu_count[player.index] = (this.tianfu_count[player.index] or 0) - 1
                entry.remaining = entry.remaining - 1
                if entry.remaining <= 0 then
                    player.print({'amap.world19_talent_grant', entry.total}, {r = 0.4, g = 1, b = 0.4})
                    queue[index] = nil
                end
            end
        end
    end

    local function revoke_first(player)
        local main = WPT.get()
        local skills = main.skill and main.skill[player.name]
        if not skills then return end
        -- 继续撤掉 pairs 首项，而不是按技能名/品质改选；最多撤一个。
        for victim in pairs(skills) do
            tianfu_table.withdraw_owned_card(player, victim, skills, nil, main)
            player.print({'amap.world19_talent_cap'}, {r = 1, g = 0.4, b = 0.4})
            return
        end
    end

    function hooks.enforce_cap()
        local this = WPT.get()
        if (this and this.world_number or 0) ~= world then return end
        for _, player in pairs(game.connected_players) do
            if player and player.valid and player.force and player.force.name == 'player' then
                local n = count_up_to(player_skills(player.name), CAP + 1)
                if n >= CAP then
                    this.tianfu_count[player.index] = 9999
                    this.skill_canchoise[player.name] = 0
                    this.tianfu_buy_count[player.index] = 25
                    this.xuanze[player.index] = 0
                    if this.tianfu_enabled and this.tianfu_enabled[player.index] then
                        this.tianfu_enabled[player.index].djrc = false
                    end
                    local frame = player.gui.screen['选择你的天赋']
                    if frame and frame.valid then frame.destroy() end
                    if n > CAP then revoke_first(player) end
                end
            end
        end
    end

    function hooks.reset(this)
        this[granted_key] = {}
        this[queue_key] = {}
    end

    return hooks
end

return ScienceTalents
