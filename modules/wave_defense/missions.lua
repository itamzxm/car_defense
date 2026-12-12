local enemy_arty = require 'maps.amap.enemy_arty'
local BiterRolls = require 'modules.wave_defense.biter_rolls'
local WD = require 'modules.wave_defense.table'
local WPT = require 'maps.amap.table'
local Task = require 'utils.task'
local Routes = require 'modules.wave_defense.routes'

local Missions = {}

local function allied_attack(group, target_position)
    group.set_command({
        type = defines.command.attack_area,
        destination = target_position,
        radius = 16,
        distraction = defines.distraction.by_enemy
    })
end

local function attempt_regroup_and_restart(surface, search_position, target_position, retry_count, force)
    local abandon = retry_count > 5
    local nearby = surface.find_entities_filtered({
        position = search_position,
        radius = abandon and 20 or 30,
        type = 'unit',
        force = force
    })
    if abandon then
        for _, unit in pairs(nearby) do
            if unit.valid then unit.die() end
        end
        return
    end

    local candidates = {}
    for _, unit in pairs(nearby) do
        local commandable = unit.valid and unit.commandable
        if commandable and commandable.valid then
            local parent = commandable.parent_group
            if not parent or not parent.valid then
                candidates[#candidates + 1] = unit
            end
        end
    end
    if #candidates == 0 then return end

    local group = surface.create_unit_group({position = search_position, force = force})
    for _, unit in pairs(candidates) do
        group.add_member(unit)
    end

    local mission_key
    if force == 'player' then
        allied_attack(group, target_position)
        mission_key = 'allied_missions'
    else
        Routes.retry_attack(group, target_position)
        mission_key = 'enemy_missions'
    end

    local this = WPT.get()
    if not this[mission_key] then this[mission_key] = {} end
    this[mission_key][group.unique_id] = {
        target_pos = target_position,
        created_tick = game.tick,
        retry_count = retry_count + 1,
        active = true
    }
end

local function distribute_allied_gold(values)
    local online_players = {}
    for _, player in pairs(game.connected_players) do
        if player.afk_time < 36000 then
            online_players[#online_players + 1] = player
        end
    end
    if #online_players == 0 then return end

    local gold_per_player = math.floor(values / #online_players)
    for _, player in pairs(online_players) do
        if player.character and player.character.valid then
            player.insert({name = "coin", count = gold_per_player})
        end
    end
    game.print("联军：如今胜利在即，军粮有余，每名将领获得" .. gold_per_player .. " 金币")
end

local function add_ally(surface, position, group, units, info, has_quality)
    local origin = {x = position.x, y = position.y}
    local spot = surface.find_non_colliding_position(info.unit_name, origin, 10, 1)
    if not spot then return end

    local params = {name = info.unit_name, position = spot, force = 'player'}
    if has_quality and info.quality_name then
        params.quality = info.quality_name
    end
    local unit = surface.create_entity(params)
    if not unit or not unit.valid then return end
    units[#units + 1] = unit
    unit.ai_settings.allow_try_return_to_spawner = false
    group.add_member(unit)
    rendering.draw_text {
        text = {'amap.wave_defense_ally_label'},
        surface = unit.surface,
        target = unit,
        target_offset = {0, -2.6},
        color = {r = 0.6 + 0.25, g = 0.6 + 0.25, b = 0.6 + 0.25, a = 1},
        scale = 1.05,
        font = 'default-large-semibold',
        alignment = 'center',
        scale_with_zoom = false
    }
end

-- 世界 10：有敌方机器人平台时出动联军，否则分配金币。
function Missions.send_allies(kill_forces)
    local this = WPT.get()
    if this.world_number ~= 10 or not this.silo or not this.silo.valid then return end

    local target
    for _, fortress in pairs(enemy_arty.get().arty) do
        if fortress.roboport and fortress.roboport.valid then
            target = fortress.roboport.position
            break
        end
    end

    if not target then
        if this.silo and this.silo.valid then
            local values = 50 + 1 * WD.get('wave_number') + this.science * 2 + this.protectors_value * 8
            distribute_allied_gold(values)
        end
        return
    end

    local surface = game.surfaces['nauvis']
    local position = this.silo.position
    if not position then return end

    local values = 50 + 1 * WD.get('wave_number') + this.science * 2 + this.protectors_value * 10
    local roster = BiterRolls.wave_defense_generate_unit_table(64, 0.6, 0.4, values)
    local has_quality = script.active_mods['quality'] ~= nil
    local group = surface.create_unit_group({position = position, force = 'player'})

    -- 只计这次抽到的前五只五足虫，找不到落点也占名额。
    local selected = {}
    local pentapods = 0
    for _, info in ipairs(roster) do
        local pentapod = string.find(info.unit_name, 'pentapod', 1, true)
        if pentapod then pentapods = pentapods + 1 end
        if not pentapod or pentapods <= 5 then
            selected[#selected + 1] = info
        end
    end

    local units = {}
    for _, info in ipairs(selected) do
        add_ally(surface, position, group, units, info, has_quality)
    end

    if not group.valid then return end
    for _, member in pairs(group.members) do
        member.ai_settings.allow_destroy_when_commands_fail = false
        member.ai_settings.allow_try_return_to_spawner = false
    end
    allied_attack(group, target)
    WPT.get().allied_missions[group.unique_id] = {
        target_pos = target,
        created_tick = game.tick,
        retry_count = 0,
        active = true
    }
    Task.set_timeout_in_ticks(60 * 60 * 2, kill_forces, units)
end

local function clean_missions(missions)
    if not missions then return end
    local current_time = game.tick
    for id, mission in pairs(missions) do
        -- 旧档没有创建时间，从首次清扫开始计时。组编号与任务年龄无关。
        if mission.created_tick == nil then
            mission.created_tick = current_time
        elseif current_time - mission.created_tick > 36000 then
            missions[id] = nil
        end
    end
end

function Missions.clean()
    local this = WPT.get()
    clean_missions(this.allied_missions)
    clean_missions(this.enemy_missions)
end

local function complete(this, key, id, group, search_pos, mission, result, force)
    if not mission then return end
    this[key][id] = nil
    if result == defines.behavior_result.fail or result == defines.behavior_result.fail_destroy then
        attempt_regroup_and_restart(group.surface, search_pos, mission.target_pos, mission.retry_count, force)
    end
end

function Missions.on_ai_command_completed(event)
    local unit_number = event.unit_number
    local result = event.result
    local this = WPT.get()
    if not this.allied_missions then this.allied_missions = {} end
    if not this.enemy_missions then this.enemy_missions = {} end

    -- 先取两个任务快照再依次重组，首个重组可能写入任务簿。
    local allied = this.allied_missions[unit_number]
    local enemy = this.enemy_missions[unit_number]
    if not allied and not enemy then return end
    local group = event.unit_group
    -- 原生完成事件只提供编号。仅明确成功且没有分心的主命令可以直接销账。
    if group == nil and result == defines.behavior_result.success and event.was_distracted == false then
        if allied then this.allied_missions[unit_number] = nil end
        if enemy then this.enemy_missions[unit_number] = nil end
        return
    end
    if not (group and group.valid) then return end
    local search_pos = group.position
    complete(this, 'allied_missions', unit_number, group, search_pos, allied, result, 'player')
    complete(this, 'enemy_missions', unit_number, group, search_pos, enemy, result, 'enemy')
end

return Missions
