--Central to add all player modifiers together.
-- 玩家修正器聚合中枢：把各模块对 12 项 character_* 加成的分项贡献求和后统一写回 player 属性
-- （最终值会覆盖其他 mod 对这些属性的写入）。
-- 加载位置：被 commands/misc、modules/rpg/{gui,settings,spells}、maps/amap/{main,soft_reset}、
--   maps/amap/tianfu_* 等多模块 require，读写同一份 modifiers。
-- 危险面（存档敏感）：
--   * Global.register(this)：modifiers[player_index][modifier_id][来源分类]=数值、
--     disabled_modifier 同构（命中禁用＝该属性强制 0）——键形态被多模块消费，勿改结构；
--   * 事件尾注册：join 无档案则建空表并重算、respawn 全量重算、player_removed 清档。
-- modifiers 列表即聚合范围：12 项 character_*；新增加成项须同步此表与各调用方。
-- （W2 追注：该「modifiers 列表」已更名 modifier_names，避免与 this.modifiers 状态字段同名混淆）

local Event = require 'utils.event'
local Global = require 'utils.global'

local round = math.round

local this = {
    modifiers = {},
    disabled_modifier = {}
}

Global.register(
    this,
    function(t)
        this = t
    end
)

local Public = {}

function Public.get(key)
    if key then
        return this[key]
    else
        return this
    end
end

function Public.set(key, value)
    if key and (value or value == false) then
        this[key] = value
        return this[key]
    elseif key then
        return this[key]
    else
        return this
    end
end

local modifier_names = {
    [1] = 'character_build_distance_bonus',
    [2] = 'character_crafting_speed_modifier',
    [3] = 'character_health_bonus',
    [4] = 'character_inventory_slots_bonus',
    [5] = 'character_item_drop_distance_bonus',
    [6] = 'character_item_pickup_distance_bonus',
    [7] = 'character_loot_pickup_distance_bonus',
    [8] = 'character_mining_speed_modifier',
    [9] = 'character_reach_distance_bonus',
    [10] = 'character_resource_reach_distance_bonus',
    [11] = 'character_maximum_following_robot_count_bonus',
    [12] = 'character_running_speed_modifier'
}

-- 全量重算：各来源分类求和写入 player 属性；disabled 命中强制 0（rpg/tianfu 用它做临时封锁）
function Public.update_player_modifiers(player)
    local player_modifiers = this.modifiers[player.index]
    if not player_modifiers then
        return
    end

    local disabled_modifiers = this.disabled_modifier[player.index]
    if not disabled_modifiers then
        return
    end

    for modifier_id, modifier in pairs(modifier_names) do
        local sum_value = 0
        for _, value in pairs(player_modifiers[modifier_id]) do
            sum_value = sum_value + value
        end
        if player.character then
            if disabled_modifiers and disabled_modifiers[modifier_id] then
                player[modifier] = 0
            else
                player[modifier] = round(sum_value, 8)
            end
        end
    end
end

function Public.update_single_modifier(player, modifier, category, value)
    local player_modifiers = this.modifiers[player.index]
    if not player_modifiers then
        return
    end
    if not modifier then
        return
    end
    for modifier_id, _ in pairs(player_modifiers) do
        if modifier_names[modifier_id] == modifier and player_modifiers[modifier_id] then
            if category then
                if not player_modifiers[modifier_id][category] then
                    player_modifiers[modifier_id][category] = {}
                end
                player_modifiers[modifier_id][category] = value
            else
                player_modifiers[modifier_id] = value
            end
        end
    end
end

function Public.disable_single_modifier(player, modifier, value)
    local disabled_modifiers = this.disabled_modifier[player.index]
    if not disabled_modifiers then
        return
    end
    if not modifier then
        return
    end
    for modifier_id, _ in pairs(modifier_names) do
        if modifier_names[modifier_id] == modifier then
            if value then
                disabled_modifiers[modifier_id] = value
            else
                disabled_modifiers[modifier_id] = nil
            end
        end
    end
end

function Public.get_single_modifier(player, modifier, category)
    local player_modifiers = this.modifiers[player.index]
    if not player_modifiers then
        return
    end
    if not modifier then
        return
    end
    for modifier_id, _ in pairs(player_modifiers) do
        if modifier_names[modifier_id] == modifier then
            if category then
                if player_modifiers[modifier_id] and player_modifiers[modifier_id][category] then
                    return player_modifiers[modifier_id][category]
                end
            else
                if player_modifiers[modifier_id] then
                    return player_modifiers[modifier_id]
                end
            end
            return false
        end
    end
    return false
end

function Public.get_single_disabled_modifier(player, modifier, category)
    local disabled_modifiers = this.disabled_modifier[player.index]
    if not disabled_modifiers then
        return
    end
    if not modifier then
        return
    end
    for modifier_id, _ in pairs(disabled_modifiers) do
        if modifier_names[modifier_id] == modifier then
            if category then
                if disabled_modifiers[modifier_id] and disabled_modifiers[modifier_id][category] then
                    return disabled_modifiers[modifier_id][category]
                end
            else
                if disabled_modifiers[modifier_id] then
                    return disabled_modifiers[modifier_id]
                end
            end
            return false
        end
    end
    return false
end

function Public.reset_player_modifiers(player)
    if player and player.valid then
        this.modifiers[player.index] = {}
        this.disabled_modifier[player.index] = {}
        for modifier_id, _ in pairs(modifier_names) do
            this.modifiers[player.index][modifier_id] = {}
        end
        Public.update_player_modifiers(player)
    end
end

local function on_player_joined_game(event)
    local player = game.get_player(event.player_index)
    if this.modifiers[player.index] then
        Public.update_player_modifiers(player)
        return
    end
    Public.reset_player_modifiers(player)
end

local function on_player_respawned(event)
    Public.update_player_modifiers(game.players[event.player_index])
end

local function on_player_removed(event)
    if this.modifiers[event.player_index] then
        this.modifiers[event.player_index] = nil
    end
    if this.disabled_modifier[event.player_index] then
        this.disabled_modifier[event.player_index] = nil
    end
end

Event.add(defines.events.on_player_joined_game, on_player_joined_game)
Event.add(defines.events.on_player_respawned, on_player_respawned)
Event.add(defines.events.on_player_removed, on_player_removed)

return Public
