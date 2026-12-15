local BiterRolls = require 'modules.wave_defense.biter_rolls'
local threat_values = require 'modules.wave_defense.threat_values'
local WD = require 'modules.wave_defense.table'
local WPT = require 'maps.amap.table'
local World = require 'maps.amap.world.framework'
local get_random_car = require"maps.amap.functions".get_random_car
local math_random = math.random
local math_sqrt = math.sqrt
local Task = require 'utils.task'
local math_round = math.round
local Routes = require 'modules.wave_defense.routes'

local Squads = {}

local function get_random_character()
    local characters = {}
    local surface_index = WD.get('surface_index')
    for _, player in pairs(game.connected_players) do
        local character = player.character
        if character and character.valid and character.surface.index == surface_index then
            characters[#characters + 1] = character
        end
    end
    if #characters == 0 then return nil end
    return characters[math.random(#characters)]
end

function Squads.select_target()
    local this = WPT.get()
    local surface = this.active_surface_index and game.surfaces[this.active_surface_index]
    if not surface then return end
    local target = WD.get('target')
    if target and target.valid and target.destructible and target.surface == surface then return end

    for _, player in pairs(game.connected_players) do
        local car = this.tank[player.index]
        if car and car.valid and car.surface.index == surface.index then
            WD.set('target', get_random_car(true))
            return
        end
    end
    WD.set('target', get_random_character())
end

local function can_units_spawn()
    -- 世界可以限制出击的波数和堡垒条件，威胁仍在每波累积。
    local this = WPT.get()
    local wave_attack = World.get_field(this and this.world_number, 'wave_attack_settings')
    if wave_attack then
        local every = wave_attack.every or 50
        local wave_number = WD.get('wave_number') or 0
        if wave_number <= 0 or wave_number % every ~= 0 then
            return false
        end
        if wave_attack.require_fortress and (this.baolei_count or 0) <= 0 then
            return false
        end
    end
    local state = WD.get()
    if state.threat <= 0 or state.active_biter_count >= state.max_active_biters then return false end
    return not (state.active_biter_threat >= state.threat)
end

local SILO_PRIMARY_RADIUS, SILO_BACKUP_RADIUS, SILO_LIMIT_RADIUS = 128, 148, 164
local SPAWN_BITER_RADIUS = 32

local function find_initial_spot(surface, position)
    local spot = WD.get('spot')
    if spot then return spot end
    local pos = surface.find_non_colliding_position('rocket-silo', position, SILO_PRIMARY_RADIUS, 1)
        or surface.find_non_colliding_position('rocket-silo', position, SILO_BACKUP_RADIUS, 1)
        or surface.find_non_colliding_position('rocket-silo', position, SILO_LIMIT_RADIUS, 1)
        or position
    WD.set('spot', pos)
    return pos
end

local function get_spawn_pos(surface)
    local anchor = WD.get('spawn_position')
    if WD.get('spot') == nil then
        local clear = WD.get('remove_entities')
        if Routes.spawn_search_is_void(surface, anchor, SILO_LIMIT_RADIUS, SPAWN_BITER_RADIUS, clear) then
            -- 不清场时原算法保留回退锚点；清场时清空，两个路径仍保持旧状态。
            if not clear then WD.set('spot', anchor) end
            return
        end
    end

    for _ = 1, 5 do
        local initial = find_initial_spot(surface, WD.get('spawn_position'))
        local pos = surface.find_non_colliding_position('behemoth-biter', initial, SPAWN_BITER_RADIUS, 1)
        if pos then return pos end
        if not WD.get('remove_entities') then return end
        Routes.clear_spawn_area(surface, WD.get('spawn_position'))
        WD.set('spot', 'nil')
    end
end

local function create_biter_unit(surface, position, unit_name, quality_name)
    local params = {name = unit_name, position = position, force = 'enemy'}
    if quality_name then params.quality = quality_name end
    local biter = surface.create_entity(params)
    if not biter or not biter.valid then return nil end
    local settings = biter.ai_settings
    settings.allow_destroy_when_commands_fail = true
    settings.allow_try_return_to_spawner = true
    settings.do_separation = true
    return biter
end

-- 先整队准入再统一入账，同队中后抽到的单位仍读到出兵前的计数。
local function record_members(spawned_biters, tick)
    if #spawned_biters == 0 then return end
    local active_biters = WD.get('active_biters')
    local active_biter_count = WD.get('active_biter_count')
    local active_biter_threat = WD.get('active_biter_threat')

    for _, biter in pairs(spawned_biters) do
        active_biters[biter.unit_number] = {
            entity = biter,
            spawn_tick = tick
        }
        active_biter_count = active_biter_count + 1
        local name = biter.name
        active_biter_threat = active_biter_threat + math_round(threat_values[name], 2)
        WD.inc_type_counter(name)
    end

    WD.set('active_biters', active_biters)
    WD.set('active_biter_count', active_biter_count)
    WD.set('active_biter_threat', active_biter_threat)
end

local function spawn_one_group(surface, position, group_size, max_threat)
    local tick = game.tick
    local last_mine_check_time = WD.get('last_mine_check_time')
    local need_check_mine = (tick - last_mine_check_time) >= 1200

    if need_check_mine then
        local radius = 10
        for k, v in pairs(surface.find_entities_filtered {
            position = position,
            radius = radius,
            name = 'land-mine'
        }) do
            if v and v.valid then
                v.die()
            end
        end
        WD.set('last_mine_check_time', tick)
    end

    if WD.get('remove_entities') then Routes.clear_spawn_area(surface, position) end

    local unit_group = surface.create_unit_group({
        position = position,
        force = 'enemy'
    })

    local unit_table = BiterRolls.wave_defense_generate_unit_table(group_size, 0.73, 0.27, max_threat)

    local spawned_biters = {}
    for _, unit_info in ipairs(unit_table) do
        local unit_name = unit_info.unit_name
        local quality_name = unit_info.quality_name

        local can_spawn, category = WD.try_register_biter_spawn(unit_name)
        if can_spawn then
            local biter = create_biter_unit(surface, position, unit_name, quality_name)
            if biter then
                unit_group.add_member(biter)
                spawned_biters[#spawned_biters + 1] = biter
            end
        else
            -- 超额，存入血量池
            WD.add_health_to_pool(unit_name, quality_name, category)
        end
    end

    record_members(spawned_biters, tick)
    Routes.track(unit_group)
    if math_random(1, 2) == 1 then
        WD.set('random_group', unit_group.unique_id)
    end
    WD.set('spot', 'nil')
    Routes.attack(unit_group)
end

function Squads.spawn_delayed(surface, data)
    local target = WD.get('target')
    if not (target and target.valid) or not can_units_spawn() then return end
    spawn_one_group(surface, data.position, data.group_size, data.max_threat)
end

-- 威胁按世界配置分摊，剩余容量始终先按路线、再按小队分摊。
local function formation(num_positions)
    local full_max_threat = WD.get('threat') - WD.get('active_biter_threat')
    local this = WPT.get()
    local world_id = this and this.world_number
    local divisor = World.get_field(world_id, 'spawn_threat_divisor')
    local position_divisor = divisor or num_positions
    local max_threat = full_max_threat / position_divisor
    local group_size = math.floor(64 / position_divisor)

    local config = World.get_field(world_id, 'spawn_squad_config')
    local squads = config and config.squads_per_lane or 1
    local spread = config and config.lateral_spread or 0
    local stagger = config and config.stagger_ticks or 0
    if config and config.group_size then group_size = config.group_size end

    local remaining_capacity = math.max(0, WD.get('max_active_biters') - WD.get('active_biter_count'))
    local lane_budget = math.floor(remaining_capacity / num_positions)
    local effective_group_size = math.min(group_size, lane_budget > 0 and math.max(1, math.floor(lane_budget / squads)) or 0)
    return world_id, max_threat, effective_group_size, squads, spread, stagger
end

function Squads.dispatch(delayed_squad_token)
    if not can_units_spawn() then return end
    local target = WD.get('target')
    if not (target and target.valid) then return end

    local surface_index = WD.get('surface_index')
    local surface = game.surfaces[surface_index]
    local spawn_positions = WD.get('spawn_positions')
    if not spawn_positions then
        local sp = get_spawn_pos(surface)
        if not sp then return end
        spawn_positions = {sp}
    elseif #spawn_positions == 0 then
        return
    end

    local num_positions = #spawn_positions
    local world_id, max_threat, group_size, squads, spread, stagger = formation(num_positions)
    for _, position in ipairs(spawn_positions) do
        -- 并排方向与起点到目标的连线垂直。
        local px, py = 0, 0
        if squads > 1 and spread ~= 0 then
            local goal = target.position
            local dx, dy = goal.x - position.x, goal.y - position.y
            local len = math_sqrt(dx * dx + dy * dy)
            if len > 0 then
                px = -dy / len
                py = dx / len
            end
        end

        for s = 1, squads do
            local offset = (s - (squads + 1) * 0.5) * spread
            local pos = {x = position.x + px * offset, y = position.y + py * offset}
            local delay = (s - 1) * stagger
            if group_size > 0 then
                if delay <= 0 then
                    spawn_one_group(surface, pos, group_size, max_threat)
                else
                    Task.set_timeout_in_ticks(delay, delayed_squad_token, {
                        surface_index = surface_index,
                        position = pos,
                        group_size = group_size,
                        max_threat = max_threat
                    })
                end
            end
        end
    end

    if num_positions == 1 and World.get_field(world_id, 'spawn_demolisher') ~= false then
        BiterRolls.try_spawn_demolisher(surface, spawn_positions[1], target)
    end

    return true
end

return Squads
