-- biter_class.lua —— 虫子职业系统：把虫升级为 BOSS/法师虫/战士虫/自爆虫四类，各带专属行为；
-- 法师虫按 2-tick 心跳施法（8 法术等权抽取），战士虫攻击命中时 25% 概率反放技能，BOSS 死亡按记录数量分批刷小怪，
-- 自爆虫死亡记亡语数量（结算在 biter_die.lua）。
-- 加载位置：require 'maps.amap.biter_class'＝biter_die（自爆虫亡语）、wave_defense/threat_events（发 BOSS 与职业虫）、
--   amap/main、tianfu_time_skill。
-- 危险面：Token.register 4 发（kill_summoned_units / spawn_biter_batch_token / fire_missile_token / warrior_rocket_token）
--   全部喂给 Task 延迟执行——Token 序敏感，删/移任何一发＝其后 func_token 全体移位；
--   Global.register 1 发（this：boss/mage/warrior/suicide 四张 unit_number 分类表，on_init/reset_table 清空）；
--   事件注册 4 处：on_init、on_nth_tick(2, process_mage_spells)（高频心跳）、on_entity_died、
--   on_entity_damaged 带第三参 filters＝存量冻结面（见文件尾注）；
--   storage 形态：mage_biter_units[n]={entity,id,order,cast_time}，mage_clock 按 2 tick 心跳排期，cast_time 只用于迁移和首次排期，suicide_biter_units[n]=亡语数量（biter_die 消费），boss_units[n]=死亡刷怪数。
-- Biter class module for managing special biter types
local Event = require 'utils.event'
local Global = require 'utils.global'
local Token = require 'utils.token'
local Task = require 'utils.task'
local EntityCache = require 'maps.amap.entity_cache'
local threat_values = require 'modules.wave_defense.threat_values'


local Public = {}

local this = {
    boss_units = {},
    mage_biter_units = {},
    warrior_biter_units = {},
    suicide_biter_units = {}
}
 

local function get_opposite_force(force)
    return force == 'player' and 'enemy' or 'player'
end

local function create_flying_text(entity, text)
    if not (entity and entity.valid) then return end
    local surface, position = entity.surface, entity.position
    for _, player in pairs(game.connected_players) do
        if surface == player.physical_surface then
            player.create_local_flying_text{
                text = {text}, color = {r = 1, g = 0.8, b = 0.2}, position = position, speed = 0.8
            }
        end
    end
end

local kill_summoned_units = Token.register(function(data)
    for _, v in pairs(data) do
        if v and v.valid then
            v.destroy()
        end
    end
end)

local goal = {'unit', 'turret','combat-robot','character','spider-unit'}
-- 附近敌意目标搜索（找到角色则只返回角色）。坑：radius 形参未生效——内部 find_entities_filtered 写死 radius=26，
-- 调用方传的 16/20/30/32 只改可读性不改行为；要改搜索范围必须动这里的 26。
local function find_nearby_entities(surface, position, radius, force)
    local entities = surface.find_entities_filtered({
        position = position,
        radius = 26,
        force = force,
        type = goal
    })
    
    local characters
    for _, entity in pairs(entities) do
        if entity.type == 'character' then
            characters = characters or {}
            characters[#characters + 1] = entity
        end
    end
    return characters or entities
end

local function leitingwanjun(entity)
    local surface = entity.surface
    local position = entity.position
    local target_force = get_opposite_force(entity.force.name)
    
    local laser_damage_bonus = game.forces[entity.force.name].get_ammo_damage_modifier("laser") + 1
    local attack_speed_bonus = game.forces[entity.force.name].get_gun_speed_modifier('laser') + 1
    
    local base_damage = 500
    local damage = base_damage * laser_damage_bonus * attack_speed_bonus *2
    
    local nearby_enemies = find_nearby_entities(surface, position, 16, target_force)
    
    if #nearby_enemies <= 0 then
        return
    end
    
    create_flying_text(entity, 'amap.flying_text_leitingwanjun')
    
    local target_entity = nearby_enemies[1]
    
    if target_entity and target_entity.valid then
        surface.create_entity({
            name = 'lightning',
            position = target_entity.position,
            force = entity.force.name,
            source = entity,
            target = target_entity,
            speed = 1.0
        })
        

        if target_entity.type == 'unit' or target_entity.type == 'character' or target_entity.type == 'spider-unit' then
            surface.create_entity {
                name = 'tesla-turret-stun',
                position = position,
                target = target_entity,
                speed = 1,
                force = entity.force.name
            }
        end
        local radius = 7
        local target_position = target_entity.position
        
        for _, e in pairs(surface.find_entities_filtered({
            position = target_position,
            radius = radius,
            force = target_force,
            type = goal
        })) do
            if e.valid and e.health and damage > 0 then
                local distance_from_center = math.sqrt((e.position.x - target_position.x) ^ 2 + (e.position.y - target_position.y) ^ 2)
                local damage_distance_modifier = 1 - distance_from_center / radius
                
                if damage_distance_modifier > 0 then
                    e.damage(damage * damage_distance_modifier, entity.force.name, 'electric')
                end
            end
        end
    end
end

local function water_dragon_ball(entity)
    
    
    local surface = entity.surface
    local position = entity.position
    entity.health = entity.health + math.min(entity.max_health * 0.4, 1000)
    local target_force = get_opposite_force(entity.force.name)

    local players = find_nearby_entities(surface, position, 32, target_force)

    if #players == 0 then
        return
    end
    create_flying_text(entity, 'amap.flying_text_water_dragon_ball')

    local target = players[math.random(#players)]
    if not target or not target.valid then
        return
    end

    local target_pos = target.position
    local distance = math.sqrt((target_pos.x - position.x)^2 + (target_pos.y - position.y)^2)

    if distance > 32 then
        distance = 32
    end

    local steps = math.floor(distance * 2) + 1
    for i = 1, steps do
        local ratio = i / steps
        local path_x = position.x + (target_pos.x - position.x) * ratio
        local path_y = position.y + (target_pos.y - position.y) * ratio

        surface.create_entity({
            name = 'water-splash',
            position = {path_x, path_y},
            force = entity.force.name
        })

    end
end

local function fire_shield(entity)
    
    
    local surface = entity.surface
    local position = entity.position
    local base_damage = 500
    local flame_damage_bonus = game.forces[entity.force.name].get_gun_speed_modifier('flamethrower') + 1
    local damage = base_damage * flame_damage_bonus *2
    local flame_radius = 4

    local target_force = get_opposite_force(entity.force.name)
    local players = find_nearby_entities(surface, position, 30, target_force)

    if #players == 0 then
        return
    end

    local target = players[math.random(#players)]
    if not target or not target.valid then
        return
    end
    create_flying_text(entity, 'amap.flying_text_fire_shield')
    local target_pos = target.position
    local distance = math.sqrt((target_pos.x - position.x)^2 + (target_pos.y - position.y)^2)

    local steps = math.floor(distance / 2) + 1
    for i = 1, steps do
        if i > 1 then
            local ratio = i / steps
            local path_x = position.x + (target_pos.x - position.x) * ratio
            local path_y = position.y + (target_pos.y - position.y) * ratio

            surface.create_entity({
                name = 'fire-flame',
                position = {path_x, path_y},
                force = entity.force.name
            })
        end
    end

    for i = 1, 24 do
        local angle = (i / 24) * math.pi * 2
        local effect_pos = {
            x = target_pos.x + math.cos(angle) * flame_radius,
            y = target_pos.y + math.sin(angle) * flame_radius
        }
        surface.create_entity({
            name = 'fire-flame',
            position = effect_pos,
            force = entity.force.name
        })
    end

    local entities = find_nearby_entities(surface, target_pos, flame_radius, target_force)

    for _, e in pairs(entities) do
        if e.valid and e.health then
            local distance_from_center = math.sqrt(
                (e.position.x - target_pos.x)^2 + (e.position.y - target_pos.y)^2
            )
            local damage_distance_modifier = math.max(0.3, 1 - distance_from_center / flame_radius)
            local final_damage = damage * damage_distance_modifier

            if e.valid and e.health and final_damage > 0 then
                e.damage(final_damage, entity.force.name, 'laser')
            end
        end
    end
end

local function throw_offensive_drone(entity)
    
    
    local surface = entity.surface
    local position = entity.position
    local target_force = get_opposite_force(entity.force.name)
    local players = find_nearby_entities(surface, position, 20, target_force)
    
    if #players > 0 then
    for _, player in pairs(players) do
        if player and player.valid then
            surface.create_entity {
                name = 'distractor-capsule',
                position = position,
                target = player,
                speed = 1,
                force = entity.force.name
            }
            break
        end
    end
    create_flying_text(entity, 'amap.flying_text_offensive_drone')
    end
end



local function ignite_target(entity)
    
    
    local surface = entity.surface
    local position = entity.position
    local target_force = get_opposite_force(entity.force.name)
    local players = find_nearby_entities(surface, position, 20, target_force)
    
    local valid_targets = {}
    for _, player in pairs(players) do
        if player and player.valid and (player.type == 'unit' or player.type == 'character' or player.type == 'spider-unit') then
            valid_targets[#valid_targets + 1] = player
        end
    end
    
    if #valid_targets > 0 then
        local target = valid_targets[math.random(#valid_targets)]
        surface.create_entity({
            name = "fire-sticker",
            position = position,
            source = entity,
            target = target,
            force = entity.force.name
        })
        create_flying_text(entity, 'amap.flying_text_ignite')
    end
end

local function speed_up_allies(entity)
    create_flying_text(entity, 'amap.flying_text_speed_up_allies')
    
    local surface = entity.surface
    local position = entity.position
    local radius = 20

    for _, ally in pairs(surface.find_entities_filtered({
        position = position,
        radius = radius,
        type = {'unit', 'spider-unit'},
        force = entity.force.name,
    })) do
        if ally.valid and ally ~= entity then
            surface.create_entity({
                name = "bioflux-speed-regen-sticker",
                position = position,
                source = entity,
                target = ally,
                force = entity.force.name
            })
        end
    end
end

local function electric_beam_attack(entity)

    
    local surface = entity.surface
    local position = entity.position
    local radius = 20

    local laser_damage_bonus = game.forces[entity.force.name].get_ammo_damage_modifier("laser") + 1
    local attack_speed_bonus = game.forces[entity.force.name].get_gun_speed_modifier('laser') + 1

    local base_damage = 10
    local final_damage = base_damage * laser_damage_bonus * attack_speed_bonus

    local target_force = get_opposite_force(entity.force.name)
    local players = find_nearby_entities(surface, position, radius, target_force)

    if #players > 0 then
        local target_count = math.min(10, #players)
        local selected_targets = {}
        
        for i = 1, target_count do
            local random_index = math.random(#players)
            selected_targets[i] = players[random_index]
            table.remove(players, random_index)
        end
        
        for _, target in pairs(selected_targets) do
            if target and target.valid then
                surface.create_entity({
                    name = 'electric-beam',
                    position = position,
                    target = target,
                    source = position,
                    duration = 20
                })

                target.damage(final_damage, entity.force.name, 'laser')
            end
        end
        create_flying_text(entity, 'amap.flying_text_electric_beam')
    end
end

-- 复活只允许这 19 种单位，威胁值统一取波防账；虫塔不是复活候选。
local revive_costs = {
    ['biter-spawner'] = threat_values['biter-spawner'],
    ['spitter-spawner'] = threat_values['spitter-spawner'],
    ['behemoth-biter'] = threat_values['behemoth-biter'],
    ['behemoth-spitter'] = threat_values['behemoth-spitter'],
    ['small-stomper-pentapod'] = threat_values['small-stomper-pentapod'],
    ['medium-stomper-pentapod'] = threat_values['medium-stomper-pentapod'],
    ['big-stomper-pentapod'] = threat_values['big-stomper-pentapod'],
    ['small-strafer-pentapod'] = threat_values['small-strafer-pentapod'],
    ['medium-strafer-pentapod'] = threat_values['medium-strafer-pentapod'],
    ['big-strafer-pentapod'] = threat_values['big-strafer-pentapod'],
    ['small-wriggler-pentapod'] = threat_values['small-wriggler-pentapod'],
    ['medium-wriggler-pentapod'] = threat_values['medium-wriggler-pentapod'],
    ['big-wriggler-pentapod'] = threat_values['big-wriggler-pentapod'],
    ['big-biter'] = threat_values['big-biter'],
    ['big-spitter'] = threat_values['big-spitter'],
    ['medium-biter'] = threat_values['medium-biter'],
    ['medium-spitter'] = threat_values['medium-spitter'],
    ['small-biter'] = threat_values['small-biter'],
    ['small-spitter'] = threat_values['small-spitter']
}

-- 同档仍导出原 pairs 后排序。不能先排序全池再剪枝：并列身价的先后可能改变落点。
local revive_plans = {}
local default_revive_cost = 128
do
    local entries = {}
    for name, cost in pairs(revive_costs) do
        entries[#entries + 1] = {name = name, cost = cost}
    end
    local function prepare(cap)
        if revive_plans[cap] then return end
        local plan = {}
        for _, entry in ipairs(entries) do
            if entry.cost <= cap then plan[#plan + 1] = entry end
        end
        table.sort(plan, function(a, b) return a.cost > b.cost end)
        revive_plans[cap] = plan
    end
    for _, cost in pairs(revive_costs) do prepare(cost) end
    prepare(default_revive_cost)
end

-- 尸体复活：吃掉 33 格内尸体（每具 5 点，封顶 2000 点），按召唤者身价筛可选虫种（贵者优先）、总量 ≤20 只；
-- 召唤物入清单走 Token 1/4 在 60 秒后统一销毁。
local function revive_corpses(entity)
    
    
    local surface = entity.surface
    local position = entity.position
    local radius = 33

    local corpses = surface.find_entities_filtered({
        position = position,
        radius = radius,
        type = 'corpse'
    })

    if #corpses == 0 then
        return
    end

    create_flying_text(entity, 'amap.flying_text_revive_corpses')

    local summon_points = 0
    for _, corpse in pairs(corpses) do
      
            corpse.destroy()
            summon_points = summon_points + 5
       
    end

    if summon_points >= 2000 then
        summon_points = 2000
    end

    local summonable_biters = revive_plans[revive_costs[entity.name] or default_revive_cost]

    local attempts = 0
    local max_attempts = 100
    local summoned_count = 0
    local max_summoned = 20
    local summoned_units = {}

    while summon_points > 0 and attempts < max_attempts and summoned_count < max_summoned do
        local points_reduced = false
        for _, biter_data in ipairs(summonable_biters) do
            local name = biter_data.name
            local cost = biter_data.cost
            if summon_points >= cost and summoned_count < max_summoned then
                local pos = surface.find_non_colliding_position(name, position, 18, 1)
                if pos then
                    local new_unit = surface.create_entity {
                        name = name,
                        position = pos,
                        force = entity.force.name
                    }
                    table.insert(summoned_units, new_unit)
                    summon_points = summon_points - cost
                    points_reduced = true
                    summoned_count = summoned_count + 1
                end
            end
        end
        if not points_reduced then
            break
        end
        attempts = attempts + 1
    end

    if #summoned_units > 0 then
        Task.set_timeout_in_ticks(60 * 60, kill_summoned_units, summoned_units)
    end
end

-- 下标就是原来的抽签顺序，不通过字符串二次查表。
local mage_spells = {
    throw_offensive_drone, ignite_target, speed_up_allies, electric_beam_attack,
    revive_corpses, fire_shield, water_dragon_ball, leitingwanjun
}

Global.register(
    this,
    function(t)
        this = t
    end
)


local spawn_biter_batch_token

-- Token 2/4：BOSS 死亡小怪分批生成链——每 4 tick 一批 8 只，批次链自续（处理完自己再投递自己），
-- 最后一批收尾时清掉 boss_units 记录。
spawn_biter_batch_token =
Token.register(
function(data)
    local surface = data.surface
    local entity_name = data.entity_name
    local position = data.position
    local force = data.force
    local batch_index = data.batch_index
    local total_batches = data.total_batches
    local total_count = data.total_count
    local created_count = data.created_count
    local unit_number = data.unit_number
    
    local batch_size = 8
    local start_index = (batch_index - 1) * batch_size + 1
    local end_index = math.min(batch_index * batch_size, total_count)
    
    local created_this_batch = 0
    for i = start_index, end_index do
        local pos = surface.find_non_colliding_position(entity_name, position, 32, 4)
        if pos then
            surface.create_entity{name = entity_name, position = pos, force = force}
            created_this_batch = created_this_batch + 1
        end
    end
    
    local new_created_count = created_count + created_this_batch
    

    
    if batch_index < total_batches then
        data.batch_index = batch_index + 1
        data.created_count = new_created_count
        Task.set_timeout_in_ticks(4, spawn_biter_batch_token, data)
    else

        this.boss_units[unit_number] = nil
    end
end
)

local function spawn_biters_on_death(entity, total_count)
    local data = {
        surface = entity.surface,
        entity_name = entity.name,
        position = entity.position,
        force = entity.force.name,
        batch_index = 1,
        total_batches = math.ceil(total_count / 8),
        total_count = total_count,
        created_count = 0,
        unit_number = entity.unit_number
    }
    
    Task.set_timeout_in_ticks(0, spawn_biter_batch_token, data)
end

local function on_entity_died(event)
    local entity = event.entity
    if not (entity and entity.valid) then return end

    local unit_number = entity.unit_number
    if not unit_number then return end

    if this.boss_units[unit_number] then
        spawn_biters_on_death(entity, this.boss_units[unit_number])
    end

    if this.mage_biter_units[unit_number] then
        this.mage_biter_units[unit_number] = nil
    end

    if this.warrior_biter_units[unit_number] then
        this.warrior_biter_units[unit_number] = nil
    end
end

--- Use this function to retrieve a key from the global table.
---@param key <string>
function Public.get(key)
    if key then
        return this[key]
    else
        return this
    end
end


--- Use this function to reset the global table to it's init values.
function Public.reset_table()
  this.boss_units = {}
  this.mage_biter_units = {}
  this.mage_clock = nil
  this.warrior_biter_units = {}
  this.suicide_biter_units = {}
end


--- Use this function to add a new boss unit (with healthbar)
---@param unit <LuaEntity>
---@param health_multiplier <number>
---@param health_bar_size <number>
function Public.add_boss_unit(unit,sum)
    this.boss_units[unit.unit_number] = sum
    Public.draw_text('BOSS', unit)
end

-- 按实际执行过的心跳计时，注册发生在同一 tick 的心跳之前或之后都不会差一拍。
local function schedule_mage(clock, entry, delay)
    local due = clock.step + delay
    local bucket = clock.due[due]
    if not bucket then
        clock.due[due] = {entry}
        return
    end
    -- 旧表覆盖同一单位时不改变遍历次序。一般直接追加，重复登记才需要前移。
    local i = #bucket
    while i > 0 and bucket[i].order > entry.order do
        bucket[i + 1] = bucket[i]
        i = i - 1
    end
    bucket[i + 1] = entry
end

local function first_delay(elapsed)
    return math.max(1, math.ceil((300 - elapsed) / 2))
end

local function mage_clock()
    if this.mage_clock then return this.mage_clock end
    -- 旧档只在首次可写事件中按原迭代顺序重建，不能在 on_load 写 storage。
    local clock = {step = 0, serial = 0, due = {}}
    for id, entry in pairs(this.mage_biter_units) do
        if entry and entry.entity and entry.entity.valid then
            clock.serial = clock.serial + 1
            entry.id, entry.order = id, clock.serial
            schedule_mage(clock, entry, first_delay(entry.cast_time))
        else
            this.mage_biter_units[id] = nil
        end
    end
    this.mage_clock = clock
    return clock
end

function Public.add_mage_biter(unit)
    local clock, id = mage_clock(), unit.unit_number
    local previous = this.mage_biter_units[id]
    if not previous then clock.serial = clock.serial + 1 end
    local entry = {entity = unit, id = id, order = previous and previous.order or clock.serial,
        cast_time = math.random(230, 290)}
    this.mage_biter_units[id] = entry
    schedule_mage(clock, entry, first_delay(entry.cast_time))
    Public.draw_text('法师虫', unit)
end

--- Use this function to add a warrior biter unit
---@param unit <LuaEntity>
function Public.add_warrior_biter(unit)
    this.warrior_biter_units[unit.unit_number] = true
    Public.draw_text('战士虫', unit)
end

--- Use this function to add a suicide biter unit
---@param unit <LuaEntity>
---@param count <number>
function Public.add_suicide_biter(unit, count)
    this.suicide_biter_units[unit.unit_number] = count or 0
    Public.draw_text('自爆虫', unit)
end

--- Use this function to randomly assign a class to a biter
---@param unit <LuaEntity>
function Public.assign_random_class(unit)
    local rand = math.random(3)
    if rand == 1 then
        Public.add_mage_biter(unit)

    elseif rand == 2 then
        this.warrior_biter_units[unit.unit_number] = true
         Public.draw_text('战士虫', unit)
    else
        this.suicide_biter_units[unit.unit_number] = 0
        Public.draw_text('亡语虫', unit)
    end
end

--- Use this function to draw text above an entity
---@param text <string>
---@param entity <LuaEntity>
---@param color <table>
---@param players <table>
function Public.draw_text(text, entity, color, players)
    rendering.draw_text {
        text = text,
        surface = entity.surface,
        target = {
            entity = entity,
            offset = { 0, -1.5 }
        },
        color = color or { r = 1, g = 0.2, b = 0.2, a = 1 },
        players = players or game.connected_players,
        scale = 1.00,
        font = 'default-large-semibold',
        alignment = 'center',
        scale_with_zoom = false
    }
end



-- 法师虫施法心跳（每 2 tick）：cast_time +2，满 300（≈5 秒）随机施法一次并清零；实体失效即销账；
-- 首次进入时若分类表缺失会整体重建（存档兼容兜底）。
local function process_mage_spells()
    if not this.mage_biter_units then Public.reset_table() end
    local clock = mage_clock()
    clock.step = clock.step + 1
    local bucket = clock.due[clock.step]
    if not bucket then return end
    clock.due[clock.step] = nil
    local units = this.mage_biter_units
    for _, entry in ipairs(bucket) do
        local id, entity = entry.id, entry.entity
        -- 死亡和覆盖只摘索引。过期记录不能消耗随机数，也不能在施法回调后复活。
        if units[id] == entry then
            if entity and entity.valid then
                mage_spells[math.random(#mage_spells)](entity)
                if units[id] == entry then
                    entry.cast_time = 0
                    schedule_mage(clock, entry, 150)
                end
            else
                units[id] = nil
            end
        end
    end
end

Event.on_init(
    function()
        Public.reset_table()
    end
)

Event.on_nth_tick(2, process_mage_spells)

local function warrior_pull(entity, cause, damage)
    create_flying_text(entity, 'amap.flying_text_pull')
    
    if not (cause and cause.valid) then return end

    local surface = entity.surface
    local entity_pos = entity.position
    local cause_pos = cause.position
    
    local pull_distance = 5
    local distance = math.sqrt((cause_pos.x - entity_pos.x)^2 + (cause_pos.y - entity_pos.y)^2)
    
    if distance <= pull_distance then
        return
    end
    
    local direction_x = (entity_pos.x - cause_pos.x) / distance
    local direction_y = (entity_pos.y - cause_pos.y) / distance
    
    local new_pos = {
        x = cause_pos.x + direction_x * pull_distance,
        y = cause_pos.y + direction_y * pull_distance
    }
    
    local safe_position = surface.find_non_colliding_position(cause.name, new_pos, 3, 0.5)
    if safe_position then
        cause.teleport(safe_position)
    end
end

local function warrior_heal(entity, damage)
    create_flying_text(entity, 'amap.flying_text_heal')
    
    local heal_amount = damage * 0.5
    entity.health = entity.health + heal_amount
end

local function warrior_reflect(entity, cause, damage)
    create_flying_text(entity, 'amap.flying_text_reflect')
    
    if not (cause and cause.valid) then return end

    local base_damage = 30
    local laser_damage_bonus = game.forces[entity.force.name].get_gun_speed_modifier('laser') + 1
    local damage = base_damage * laser_damage_bonus

    cause.damage(damage, entity.force.name, 'laser')
end

local function warrior_summon(entity, cause, damage)
    create_flying_text(entity, 'amap.flying_text_summon')
    
    local surface = entity.surface
    local position = entity.position

    local safe_position = surface.find_non_colliding_position(entity.name, position, 5, 0.5)
    if safe_position then
        for i = 1, 3 do
            surface.create_entity {
                name = entity.name,
                position = safe_position,
                force = entity.force.name
            }
        end
    end
end

local function warrior_aoe_damage(entity, cause, damage)
    create_flying_text(entity, 'amap.flying_text_aoe_damage')
    
    if not (cause and cause.valid) then return end

    local surface = entity.surface
    local position = cause.position
    local radius = 7

    local base_damage = 40
    local laser_damage_bonus = game.forces[entity.force.name].get_gun_speed_modifier('laser') + 1
    local damage = base_damage * laser_damage_bonus

    local target_force = get_opposite_force(entity.force.name)
    local players = find_nearby_entities(surface, position, radius, target_force)

    for _, player in pairs(players) do
        if player and player.valid then
            player.damage(damage, entity.force.name, 'laser')
        end
    end
end

local function warrior_tesla_stun(entity, cause, damage)
    
   
    if not (cause and cause.valid) then return end

    local surface = entity.surface
    local position = entity.position
    if cause.type == 'unit' or cause.type == 'character' or cause.type == 'spider-unit' then
        surface.create_entity {
            name = 'tesla-turret-stun',
            position = position,
            target = cause,
            speed = 1,
            force = entity.force.name
        }
         create_flying_text(entity, 'amap.flying_text_tesla_stun')
    end
end


local fire_missile_token = Token.register(function(data)
    if not data.surface.valid then
        return
    end

    local bomb_x = math.random(data.area.left_top.x, data.area.right_bottom.x)
    local bomb_y = math.random(data.area.left_top.y, data.area.right_bottom.y)
    local bomb_position = {x = bomb_x, y = bomb_y}

    local speed = math.random(8, 12) / 10

    data.surface.create_entity({
        name = 'explosive-rocket',
        position = data.source_position,
        force = data.force,
        source = data.entity and data.entity.valid and data.entity or nil,
        target = bomb_position,
        speed = speed
    })
end)

local function warrior_airstrike(entity, cause, damage)
    local surface = entity.surface
    local position = entity.position
    local radius = 10

    local target_position = position
    if cause and cause.valid then
        target_position = cause.position
    end

    local area = {
        left_top = {
            x = target_position.x - radius,
            y = target_position.y - radius
        },
        right_bottom = {
            x = target_position.x + radius,
            y = target_position.y + radius
        }
    }

    for i = 1, 10 do
        local delay = math.random(5, 30)
        Task.set_timeout_in_ticks(delay, fire_missile_token, {
            surface = surface,
            area = area,
            entity = entity,
            source_position = position,
            force = entity.force.name
        })
    end
     create_flying_text(entity, 'amap.flying_text_airstrike')
end


-- 先定义 Token
local warrior_rocket_token = Token.register(function(data)
    if not data.surface.valid then
        return
    end

    data.surface.create_entity({
        name = 'rocket',
        position = data.position,
        force = data.force,
        source = data.position,
        target = data.target_pos,
        speed = 1
    })
end)

-- 修改 warrior_rockets 函数
local function warrior_rockets(entity, cause, damage)
    local surface = entity.surface
    local position = entity.position
    local radius = 20

    local target = cause
    if not (target and target.valid) then
        local target_force = get_opposite_force(entity.force.name)
        local players = find_nearby_entities(surface, position, radius, target_force)

        if #players > 0 then
            target = players[math.random(#players)]
        end
    end

    if target and target.valid then
        create_flying_text(entity, 'amap.flying_text_rockets')
        for i = 1, 3 do
            local delay = i * 10
            Task.set_timeout_in_ticks(delay, warrior_rocket_token, {
                surface = entity.surface,
                position = entity.position,
                entity = entity,
                target_pos = target.position,
                force = entity.force.name
            })
        end
    end
end

-- 保留原版八个等概率位置。后四个技能原来只在候选表、没有派发，本轮保留空签概率。
local warrior_skills = {warrior_pull, warrior_reflect, warrior_summon, warrior_airstrike}
local warrior_offensive_skills = {warrior_tesla_stun, warrior_aoe_damage, warrior_heal, warrior_rockets}
local warrior_draw_count = #warrior_skills + #warrior_offensive_skills

local function on_entity_damaged(event)
    local entity = event.entity
    if not (entity and entity.valid) then return end

    local cause = event.cause
    if not (cause and cause.valid) then return end

    local unit_number = entity.unit_number
    if not unit_number then return end

    local cause_unit_number = cause.unit_number
    if cause_unit_number and this.warrior_biter_units[cause_unit_number] then
        if math.random(4) == 1 then
            local skill_func = warrior_skills[math.random(warrior_draw_count)]
            if skill_func then
                skill_func(cause, entity, event.final_damage_amount)
            end
        end
    end
end

-- 危险面：此处 on_entity_damaged 带第三参 filters（只收 character / electric-turret 被击）
-- ＝全库 13 处「filters 存量冻结面」之一，不许增删过滤器。
Event.add(defines.events.on_entity_damaged, on_entity_damaged, {
    {filter = "type", type = 'character'}, 
    {filter = "type", type = 'electric-turret'}
    })

-- 生成过滤器列表

Event.add(defines.events.on_entity_died, on_entity_died)

return Public
