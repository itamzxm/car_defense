-- main.lua —— wave_defense 主控：on_nth_tick(30) 分频驱动波次调度（目标维护/生成/威胁记账/进化度/停滞组修复/
--   世界10 联军波/超时对账），AI 命令失败经 on_ai_command_completed 走联军/敌军两套 regroup 重试。
-- 加载位置：require 'modules.wave_defense.main'＝amap/main.lua（波次防线上电）。本文件 Public 为空表：
--   全部逻辑由 30-tick 内部循环驱动，运行态经 WD table（modules.wave_defense.table）读写（闸1 动态白名单键）。
-- Token.register 三处与 30 tick、AI 命令事件的注册次序关联存量档。set_next_wave 威胁乘法链保持原运算次序。
-- 清场及走廊查询分别按半径和分段矩形限域。
local Event = require 'utils.event'
local BiterHealthBooster = require 'maps.amap.biter_class'
local enemy_arty = require 'maps.amap.enemy_arty'
local BiterRolls = require 'modules.wave_defense.biter_rolls'
local ThreatEvent = require 'modules.wave_defense.threat_events'
local update_gui = require 'modules.wave_defense.gui'
local threat_values = require 'modules.wave_defense.threat_values'
local WD = require 'modules.wave_defense.table'
local Alert = require 'utils.alert'
local diff = require 'maps.amap.diff'
local WPT = require 'maps.amap.table'
local World = require 'maps.amap.world.framework'
local get_random_car = require"maps.amap.functions".get_random_car
local Public = {}
local math_random = math.random
local math_floor = math.floor
local table_insert = table.insert
local math_sqrt = math.sqrt
local Token = require 'utils.token'
local Task = require 'utils.task'
local math_round = math.round





local function create_biter_unit(surface, position, unit_name, force, quality_name, is_boss, boosted_health, tick)
    local entity_params = {
        name = unit_name,
        position = position,
        force = force
    }
    
    if quality_name then
        entity_params.quality = quality_name
    end

    local biter = surface.create_entity(entity_params)
    
    if not biter or not biter.valid then
        return nil
    end
    
    biter.ai_settings.allow_destroy_when_commands_fail = true
    biter.ai_settings.allow_try_return_to_spawner = true
    biter.ai_settings.do_separation = true
    
    return biter
end

local function valid(userdata)
    if not (userdata and userdata.valid) then
        return false
    end
    return true
end

local function find_initial_spot(surface, position)
    local spot = WD.get('spot')
    if not spot then
        local pos = surface.find_non_colliding_position('rocket-silo', position, 128, 1)
        if not pos then
            pos = surface.find_non_colliding_position('rocket-silo', position, 148, 1)
        end
        if not pos then
            pos = surface.find_non_colliding_position('rocket-silo', position, 164, 1)
        end
        if not pos then
            pos = position
        end

        WD.set('spot', pos)
        return pos
    else
        spot = WD.get('spot')
        return spot
    end
end

local function is_position_near(pos, old_pos)
    return pos.x == old_pos.x and pos.y == old_pos.y
end

local function remove_obstacles(entity, kind)
    if not valid(entity) then return end
    local obstacles = entity.surface.find_entities_filtered {
        position = entity.position,
        radius = 10,
        type = kind
    }
    if #obstacles == 0 then return end
    for _, obstacle in pairs(obstacles) do
        if obstacle and obstacle.valid then
            obstacle.destroy()
        end
    end
end

-- fill_tiles 水体 tile 名单：每次调用内容不变（原为函数内逐调用重建），提为模块级只读常量（与 CORRIDOR_TYPES 同类）
local WATER_TILE_NAMES = {'water', 'water-green', 'water-mud', 'water-shallow', 'deepwater',
'deepwater-green', 'lava-hot','lava','ammoniacal-ocean','ammoniacal-ocean-2'
}
local function fill_tiles(entity, size)
    if not valid(entity) then
        return
    end
    local surface = entity.surface
    local radius = size or 10
    local pos = entity.position
    local area = {{pos.x - radius, pos.y - radius}, {pos.x + radius, pos.y + radius}}
    local tiles = surface.find_tiles_filtered {
        area = area,
        name = WATER_TILE_NAMES
    }
    if #tiles > 0 then
        -- 性能优化：批量一次 set_tiles。原实现逐 tile 调用（61×61 范围命中水域时可达
        -- 数百次引擎调用，且每次都触发独立的地形更新），批量后等价且只调用一次。
        local replacement = {}
        for i, tile in pairs(tiles) do
            replacement[i] = {
                name = 'sand-1',
                position = tile.position
            }
        end
        surface.set_tiles(replacement, true)
    end

    local litter_radius = 10
    for _, e in pairs(surface.find_entities_filtered({
        type = {"cliff"},
        position = pos,
        radius = litter_radius
    })) do
        e.destroy()
    end

end

local function clear_spawn_area(surface, position)
    local site = {surface = surface, position = position, valid = true}
    remove_obstacles(site, 'tree')
    remove_obstacles(site, 'simple-entity')
    fill_tiles(site)
end

local function get_spawn_pos()
    local surface_index = WD.get('surface_index')
    local surface = game.surfaces[surface_index]
    if not surface then

    end

    local c = 0

    ::retry::

    local initial_position = WD.get('spawn_position')

    local located_position = find_initial_spot(surface, initial_position)
    local valid_position = surface.find_non_colliding_position('behemoth-biter', located_position, 32, 1)

    if not valid_position then
        local remove_entities = WD.get('remove_entities')
        if remove_entities then
            c = c + 1
            valid_position = WD.get('spawn_position')

            clear_spawn_area(surface, valid_position)
            WD.set('spot', 'nil')
            if c == 5 then
                return
            end
            goto retry
        else
            return
        end
    end

    return valid_position
end


--==============================================================================
-- 活跃虫对账：valid/超时过滤＋威胁值合计（time_out_biters=60s 周期 / refresh_active_unit_threat=120s 周期入口）
--==============================================================================
local function process_active_biters(check_timeout)
    local active_biters = WD.get('active_biters')
    local max_biter_age = WD.get('max_biter_age')
    
    local biter_threat = 0
    local count = 0
    local timeout_threat_loss = 0
    
    for k, biter in pairs(active_biters) do
        local is_valid = false
        local entity = biter.entity
        
        if entity and entity.valid then
            if check_timeout then
                if biter.spawn_tick + max_biter_age >= game.tick then
                    is_valid = true
                    biter_threat = biter_threat + threat_values[entity.name]
                    count = count + 1
                else
                    timeout_threat_loss = timeout_threat_loss +threat_values[entity.name]
                    if entity.force.index == 2 then
                        WD.dec_type_counter(entity.name)
                        active_biters[k] = nil  -- 先移出追踪，避免 destroy 触发 on_entity_died → remove_unit 重复减计数+复活
                        entity.destroy()
                    end
                    active_biters[k] = nil
                end
            else
                is_valid = true
                biter_threat = biter_threat + threat_values[entity.name]
                count = count + 1
            end
        end
        
        if not is_valid then
            active_biters[k] = nil
        end
    end
    
    if timeout_threat_loss > 0 then
        local current_threat = WD.get('active_biter_threat')
        WD.set('active_biter_threat', math.max(0, current_threat - timeout_threat_loss))
    end
    
    if count == 0 then
        WD.set('active_biter_threat', 0)
        WD.set('active_biter_count', 0)
    else
        WD.set('active_biter_threat', math_round(biter_threat, 2))
        WD.set('active_biter_count', count)
    end
end

local function refresh_active_unit_threat()
    process_active_biters(false)
end

local function time_out_biters()
    process_active_biters(true)
end


local function get_random_character()
    local characters = {}
    local surface_index = WD.get('surface_index')
    local p = game.connected_players
    for _, player in pairs(p) do
        if player.character then
            if player.character.valid then
                if player.character.surface.index == surface_index then
                    characters[#characters + 1] = player.character
                end
            end
        end
    end
    if #characters == 0 then
        return nil
    end
    return characters[math.random(#characters)]
end

local function get_car_number()
    local this = WPT.get()
    local car_number = 0
    local active_surface_index = this.active_surface_index

    for k, player in pairs(game.connected_players) do
        if this.tank[player.index] and this.tank[player.index].valid then
            if this.tank[player.index].surface.index == game.surfaces[active_surface_index].index then
                car_number = car_number + 1
            end
        end
    end
    return car_number
end

local function set_main_target()
    local this = WPT.get()
    if not this.active_surface_index or not game.surfaces[this.active_surface_index] then return end
    local target = WD.get('target')
    local main_surface = game.surfaces[this.active_surface_index]
    if target then
        if target.valid and target.destructible and target.surface == main_surface then
            return
        end
    end

    local sec_target
    local number = get_car_number()
    if number ~= 0 then
        sec_target = get_random_car(true)
    else
        sec_target = get_random_character()
    end

    WD.set('target', sec_target)

end

local function set_enemy_evolution()
    local wave_number = WD.get('wave_number')
    local evolution_factor = wave_number * 0.001
    local enemy = game.forces.enemy

    -- 本世界放行游戏原生自然进化（time / pollution / destruction），
    -- 不覆盖 evolution_factor，使通道虫巢按自然节奏变强并随时间扩张
    local map = diff.get()
    if map and World.get_field(map.world, 'use_native_evolution') then
        return
    end

    if evolution_factor > 1 then
        evolution_factor = 1
    end
    local surface_index = WD.get('surface_index')
    if enemy.get_evolution_factor(surface_index) == 1 and evolution_factor == 1 then
        return
    end
    -- if evolution_factor <= enemy.evolution_factor then return end
    enemy.set_evolution_factor(evolution_factor, surface_index)

end

local function can_units_spawn()
    -- World 框架：wave_attack_settings（世界16「平凡之日」等按波数集中进攻的世界）
    --   every：仅当波数为 every 的整数倍时才刷虫进攻，其余波只囤积威胁不刷虫
    --   require_fortress：为 true 时，无存活堡垒（baolei_count<=0）不进攻
    -- 注意：threat 在 set_next_wave 中照常累积，不受此拦截影响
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

    local threat = WD.get('threat')

    if threat <= 0 then
        return false
    end

    local active_biter_count = WD.get('active_biter_count')
    local max_active_biters = WD.get('max_active_biters')
    if active_biter_count >= max_active_biters then

        return false
    end

    local active_biter_threat = WD.get('active_biter_threat')
    if active_biter_threat >= threat then

        return false
    end
    return true
end


--==============================================================================
-- 波次推进与威胁预算：wave_number+1 → Boss/科技解锁钩子 → 抽奖表 → 威胁增益乘法链（判例敏感区
-- c554180/dd5870e，数值一发不动）→ 活跃虫对账 → 亡语溢出加成 → next_wave 排程
--==============================================================================
local function set_next_wave()
    local wave_number = WD.get('wave_number')
    local active_biter_count = WD.get('active_biter_count')
    local max_active_biters = WD.get('max_active_biters')
    local suo = false
    local this = WPT.get()

    if not suo then
        WD.set('wave_number', wave_number + 1)
    end

    wave_number = WD.get('wave_number')

    -- 框架字段：每 spawn_boss_interval 波触发 Boss（由世界 def 定义接口）
    local boss_fn = World.get_field(this.world_number, 'spawn_boss')
    if boss_fn and wave_number > 0 then
        local boss_interval = World.get_field(this.world_number, 'boss_interval') or 100
        if wave_number % boss_interval == 0 then
            local ok, err = pcall(boss_fn, wave_number)
            if not ok then
                log('[world' .. tostring(this.world_number) .. '] spawn_boss 错误: ' .. tostring(err))
                game.print('[world' .. tostring(this.world_number) .. '] spawn_boss 错误: ' .. tostring(err))
            end
        end
    end

    -- 世界武器伤害科技随波次进度自动解锁（由世界 def 定义接口）
    local unlock_fn = World.get_field(this.world_number, 'unlock_progressive_techs')
    if unlock_fn and wave_number > 0 then
        unlock_fn(wave_number)
    end

    BiterRolls.wave_defense_set_unit_raffle(wave_number)
    local threat_gain_multiplier = WD.get('threat_gain_multiplier')
    -- 取消获得威胁的难度上限：有效波数不再封顶（原 math.min(wave_number, 4000)）
    local effective_wave_number = wave_number
    local threat_gain = effective_wave_number * threat_gain_multiplier
   
    -- 整体虫子生成量减少20%
    threat_gain = threat_gain * 0.8

    -- 世界10堡垒数量对威胁值的影响
  
    if this.world_number == 10 then
        local arty_num = this.baolei_count
        
        if arty_num < 3 then
            -- 每少1个堡垒，威胁减少15%
            local reduction = (3 - arty_num) * 0.15
            threat_gain = threat_gain * (1 - reduction)
        elseif arty_num > 6 then
            -- 每多1个堡垒，威胁增加15%
            local increase = (arty_num - 6) * 0.15
            threat_gain = threat_gain * (1 + increase)
        end
    end

    local active_biters = WD.get('active_biters')
    local count = 0
    local threat_loss = 0
    
    for k, biter in pairs(active_biters) do
        if biter.entity and biter.entity.valid then
            count = count + 1
        else
            -- 计算无效虫子的威胁值损失
            if biter.entity then
                if biter.entity.valid then
                    threat_loss = threat_loss + math_round(threat_values[biter.entity.name], 2)
                end
            end
            active_biters[k] = nil
        end
    end
    
    -- 如果有威胁值损失，更新总威胁值
    if threat_loss > 0 then
        local current_threat = WD.get('active_biter_threat')
        WD.set('active_biter_threat', math.max(0, current_threat - threat_loss))
    end
    
    -- 如果没有活跃虫子，确保威胁值为0
    if count == 0 then
        WD.set('active_biter_threat', 0)
    end

    WD.set('active_biter_count', count)

    -- 取消获得威胁的难度上限：1000波后的额外难度加成不再封顶（原 wave_number <= 4000）
    if wave_number > 1000 then
        threat_gain = threat_gain * (wave_number * 0.001)
    end

    -- 亡语额度溢出（制作人 2026-11-09 裁决，同日改 4%）：每超出 1 次触发，本波进攻强度 +4%，结算后清零
    local death_rattle_overflow = this.death_rattle_overflow
    if death_rattle_overflow and death_rattle_overflow > 0 then
        threat_gain = threat_gain * (1 + 0.04 * death_rattle_overflow)
        this.death_rattle_overflow = 0
    end

    local threat = WD.get('threat')
    WD.set('threat', threat + math_floor(threat_gain))
    local wave_enforced = WD.get('wave_enforced')
    local next_wave = WD.get('next_wave')
    local wave_interval = WD.get('wave_interval')
    if not wave_enforced then
        WD.set('last_wave', next_wave)
        WD.set('next_wave', game.tick + wave_interval)
    end
end

--- 走廊障碍收集（性能优化，功能覆盖不变）：
-- 沿「起点 → dir 单位方向 × total_len」的走廊分段做轴对齐范围查询。原实现对走廊上每 3/6 步
-- 采样点逐一 radius 查询（远距离时数百次引擎调用、且相邻查询重复扫描同一区域）；现在每段
-- 一次查询（次数 ≈ 距离/段长），再按「点到走廊中心线的距离」过滤，覆盖范围与原逐点查询一致。
-- 返回按走廊距离升序的 {entity, dist} 列表。
local CORRIDOR_TYPES = {'simple-entity', 'tree', 'wall', 'inserter', 'loader'}

local function get_corridor_obstacles(surface, start_x, start_y, dir_x, dir_y, total_len, segment_len, search_radius)
    local found = {}
    local n_seg = math.ceil(total_len / segment_len)
    for s = 0, n_seg - 1 do
        local d0 = s * segment_len
        local d1 = math.min((s + 1) * segment_len, total_len)
        local ax = start_x + dir_x * d0
        local ay = start_y + dir_y * d0
        local bx = start_x + dir_x * d1
        local by = start_y + dir_y * d1
        local entities = surface.find_entities_filtered {
            area = {
                {math.min(ax, bx) - search_radius, math.min(ay, by) - search_radius},
                {math.max(ax, bx) + search_radius, math.max(ay, by) + search_radius}
            },
            type = CORRIDOR_TYPES
        }
        for i = 1, #entities do
            local e = entities[i]
            if e.valid then
                local t = (e.position.x - start_x) * dir_x + (e.position.y - start_y) * dir_y
                if t >= d0 - search_radius and t <= d1 + search_radius then
                    local dx = e.position.x - (start_x + dir_x * t)
                    local dy = e.position.y - (start_y + dir_y * t)
                    if dx * dx + dy * dy <= search_radius * search_radius then
                        found[#found + 1] = {entity = e, dist = t}
                    end
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.dist < b.dist end)
    return found
end

-- 主攻和重组按不同窗口限量。两者都先清障，再攻击区域，只有主攻追加实体目标。
local function corridor_commands(group, group_position, target_position, step_length, search_interval, limit)
    local commands = {}
    local dx = target_position.x - group_position.x
    local dy = target_position.y - group_position.y
    local distance_to_target = math_floor(math_sqrt(dx * dx + dy * dy))

    if distance_to_target >= 1 then
        local search_radius = step_length * 1.5
        local dir_x = dx / distance_to_target
        local dir_y = dy / distance_to_target
        local obstacles =
            get_corridor_obstacles(group.surface, group_position.x, group_position.y, dir_x, dir_y,
                distance_to_target, step_length * 12, search_radius)

        local window_len = step_length * search_interval
        local window_idx = -1
        local window_count = 0
        for i = 1, #obstacles do
            local o = obstacles[i]
            if o.entity.valid then
                local w = math_floor(o.dist / window_len)
                if w ~= window_idx then
                    window_idx = w
                    window_count = 0
                end
                window_count = window_count + 1
                if window_count <= limit then
                    commands[#commands + 1] = {
                        type = defines.command.attack,
                        target = o.entity,
                        distraction = defines.distraction.by_anything
                    }
                end
            end
        end
    end

    commands[#commands + 1] = {
        type = defines.command.attack_area,
        destination = {
            x = target_position.x,
            y = target_position.y
        },
        radius = 8,
        distraction = defines.distraction.by_anything
    }

    return commands
end

local function get_main_command(group)
    local step_length = WD.get('unit_group_command_step_length')
    local start = {x = group.position.x, y = group.position.y}
    local target = WD.get('target')
    if not valid(target) then return end

    local commands = corridor_commands(group, start, target.position, step_length, 3, 30)
    commands[#commands + 1] = {
        type = defines.command.attack,
        target = target,
        distraction = defines.distraction.by_anything
    }

    return commands
end

local function reform_group(group)
    if not valid(group) then return nil end
    local step_length = WD.get('unit_group_command_step_length')
    local group_position = { x = group.position.x, y = group.position.y }
    local position = group.surface.find_non_colliding_position('biter-spawner', group_position, step_length, 4)
    if position then
        local new_group = group.surface.create_unit_group { position = position, force = group.force }
        for _, biter in pairs(group.members) do
            new_group.add_member(biter)
        end
        local unit_groups = WD.get('unit_groups')
        unit_groups[new_group.unique_id] = new_group
        WD.get('unit_group_pos').positions[new_group.unique_id] = { position = new_group.position, index = 0 }
        return new_group
    else
        local unit_groups = WD.get('unit_groups')
        unit_groups[group.unique_id] = nil
        WD.get('unit_group_pos').positions[group.unique_id] = nil
        local unit_group_last_command = WD.get('unit_group_last_command')
        if unit_group_last_command[group.unique_id] then
            unit_group_last_command[group.unique_id] = nil
        end
        group.destroy()
    end
    return nil
end

local function command_to_main_target(group, bypass)
    if not valid(group) then
        return
    end
    local unit_group_last_command = WD.get('unit_group_last_command')
    local unit_group_command_delay = WD.get('unit_group_command_delay')
    if not bypass then
        if not unit_group_last_command[group.unique_id] then
            unit_group_last_command[group.unique_id] = game.tick - (unit_group_command_delay + 1)
        end

        if unit_group_last_command[group.unique_id] then
            if unit_group_last_command[group.unique_id] + unit_group_command_delay > game.tick then
                return
            end
        end
    end

    local fill_tiles_so_biter_can_path = WD.get('fill_tiles_so_biter_can_path')
    if fill_tiles_so_biter_can_path then
        fill_tiles(group, 12)
    end

    if not valid(group) then
        return
    end

    local commands = get_main_command(group)

    local surface_index = WD.get('surface_index')

    if group.surface.index ~= surface_index then
        return
    end

    group.set_command({
        type = defines.command.compound,
        structure_type = defines.compound_command.return_last,
        commands = commands
    })

    if valid(group) then
        unit_group_last_command[group.unique_id] = game.tick
        
        local this = WPT.get()
        if not this.enemy_missions then
            this.enemy_missions = {}
        end
        
        local target = WD.get('target')
        if valid(target) then
            this.enemy_missions[group.unique_id] = {
                target_pos = target.position,
                retry_count = 0,
                active = true
            }
        end
    end
end

--- 在指定坐标生成一支进攻小队（一个 unit_group）。
-- 由 spawn_unit_group 直接调用（第一支小队），或由错峰延迟任务调用（第二支起）。
-- 从原 spawn_unit_group 的位置循环体原样抽出，逻辑未作改动。
-- @param surface LuaSurface 生成所在地表
-- @param position table 生成坐标
-- @param group_size number 本小队目标虫数
-- @param max_threat number 本小队可消耗的威胁预算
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

    -- 生怪前清场：清树、清石头、填水（与 MFv3 对齐）
    local remove_entities = WD.get('remove_entities')
    if remove_entities then
        clear_spawn_area(surface, position)
    end

    local unit_group = surface.create_unit_group({
        position = position,
        force = 'enemy'
    })

    local unit_table = BiterRolls.wave_defense_generate_unit_table(group_size, 0.73, 0.27, max_threat)

    local spawned_biters = {}
    for _, unit_info in ipairs(unit_table) do
        local unit_name = unit_info.unit_name
        local quality_name = unit_info.quality_name

        -- 共享计数器检查
        local can_spawn, category = WD.try_register_biter_spawn(unit_name)
        if can_spawn then
            local biter = create_biter_unit(surface, position, unit_name, 'enemy', quality_name, false, 1, tick)
            if biter then
                unit_group.add_member(biter)
                spawned_biters[#spawned_biters + 1] = biter
            end
        else
            -- 超额，存入血量池
            WD.add_health_to_pool(unit_name, quality_name, category)
        end
    end

    if #spawned_biters > 0 then
        local active_biters = WD.get('active_biters')
        local active_biter_count = WD.get('active_biter_count')
        local active_biter_threat = WD.get('active_biter_threat')

        for _, biter in pairs(spawned_biters) do
            active_biters[biter.unit_number] = {
                entity = biter,
                spawn_tick = tick
            }
            active_biter_count = active_biter_count + 1
            active_biter_threat = active_biter_threat + math_round(threat_values[biter.name], 2)
            WD.inc_type_counter(biter.name)
        end

        WD.set('active_biters', active_biters)
        WD.set('active_biter_count', active_biter_count)
        WD.set('active_biter_threat', active_biter_threat)
    end

    local unit_groups = WD.get('unit_groups')
    unit_groups[unit_group.unique_id] = unit_group
    WD.get('unit_group_pos').positions[unit_group.unique_id] = { position = unit_group.position, index = 0 }
    if math_random(1, 2) == 1 then
        WD.set('random_group', unit_group.unique_id)
    end
    WD.set('spot', 'nil')

    command_to_main_target(unit_group, true)
end

--- 错峰生成延迟任务：同一路的第 2、3… 支小队由此在若干 tick 后落地。
-- 延迟期间场况可能变化，因此重新校验地表 / 目标 / 活跃上限，任一不满足则本小队作废。
local delayed_squad_token =
    Token.register(
    function(data)
        local surface = game.surfaces[data.surface_index]
        if not (surface and surface.valid) then
            return
        end
        if not valid(WD.get('target')) then
            return
        end
        if not can_units_spawn() then
            return
        end
        spawn_one_group(surface, data.position, data.group_size, data.max_threat)
    end
)

local function spawn_unit_group()
    if not can_units_spawn() then
        return
    end
    local target = WD.get('target')
    if not valid(target) then
        return
    end

    local surface_index = WD.get('surface_index')

    local surface = game.surfaces[surface_index]

    -- 支持多位置同时生成（多路同时进攻世界）
    local spawn_positions = WD.get('spawn_positions')
    if not spawn_positions then
        local sp = get_spawn_pos()
        if not sp then return end
        spawn_positions = {sp}
    elseif #spawn_positions == 0 then
        return
    end

    local num_positions = #spawn_positions
    local full_max_threat = WD.get('threat') - WD.get('active_biter_threat')
    -- 四路同时进攻世界：不平分威胁/群上限，每路都按"原来一波满编"生成 → 总压力×4
    -- 其他世界（单位置）position_divisor=num_positions，保持原平摊行为
    local this = WPT.get()
    local world_id = this and this.world_number
    local divisor = World.get_field(world_id, 'spawn_threat_divisor')
    local position_divisor = divisor or num_positions
    local max_threat = full_max_threat / position_divisor
    local group_size = math.floor(64 / position_divisor)

    -- 框架字段 spawn_squad_config（纯数据）：每个生成点派出的并排小队编制。
    -- 未定义该字段的世界 → squads=1 / spread=0 / stagger=0 / 沿用上面算出的 group_size，
    -- 即退化成「一个生成点一支满编队伍、当场落地」，与本次改动前逐字节等价。
    local squad_cfg = World.get_field(world_id, 'spawn_squad_config')
    local squads = 1
    local spread = 0
    local stagger = 0
    if squad_cfg then
        squads = squad_cfg.squads_per_lane or 1
        spread = squad_cfg.lateral_spread or 0
        stagger = squad_cfg.stagger_ticks or 0
        if squad_cfg.group_size then
            group_size = squad_cfg.group_size
        end
    end

    -- 多路公平配额（Bug #32 修复：多路世界「高波数后部分通道不刷虫」）
    -- 原逻辑按 spawn_positions 顺序逐路整编生成，而每只虫的准入检查读的是「本路开始时写入的全局
    -- active_biter_count」：前几路生成完写回后，共享上限被占满，靠后的通道整路被拒进
    -- 血量池，从高波数起（场上残留虫越过阈值）恒定表现为「只从先遍历的部分通道出兵」。
    -- 现把「剩余容量」按路均分、再按小队均分，每路至多落 lane_budget 只，保证所有通道持续出兵；
    -- 单路世界（num_positions=1、squads=1）退化为原行为：effective_group_size = min(原编制, 剩余容量)。
    local remaining_capacity = math.max(0, WD.get('max_active_biters') - WD.get('active_biter_count'))
    local lane_budget = math.floor(remaining_capacity / num_positions)
    local effective_group_size = math.min(group_size, lane_budget > 0 and math.max(1, math.floor(lane_budget / squads)) or 0)

    for _, position in ipairs(spawn_positions) do
        -- 并排方向 = 垂直于「生成点 → 目标」连线的单位向量，使多支小队沿通道横截面左中右铺开，
        -- 而不是前后叠成一列（叠成一列会被同一座炮塔逐个点掉，形不成多点压力）。
        local px, py = 0, 0
        if squads > 1 and spread ~= 0 then
            local dx = target.position.x - position.x
            local dy = target.position.y - position.y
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
            if delay <= 0 then
                if effective_group_size > 0 then
                    spawn_one_group(surface, pos, effective_group_size, max_threat)
                end
            else
                if effective_group_size > 0 then
                    Task.set_timeout_in_ticks(
                        delay,
                        delayed_squad_token,
                        {
                            surface_index = surface_index,
                            position = pos,
                            group_size = effective_group_size,
                            max_threat = max_threat
                        }
                    )
                end
            end
        end
    end

    -- 撼地虫仅在单位置生成时触发（避免多位置重复生成）
    -- 世界可经框架字段 spawn_demolisher=false 禁用（如世界21 熔岩之心：无撼地虫）
    if num_positions == 1 and World.get_field(world_id, 'spawn_demolisher') ~= false then
        BiterRolls.try_spawn_demolisher(surface, spawn_positions[1], target)
    end

    return true
end



local cleanup_mission_task = Token.register(function(data)
    local group = data.group
    
    -- 检查队伍是否存在
    if group and group.valid then
        -- 遍历所有成员并销毁（防止队伍解散后虫子变成野生并在原地发呆）
        for _, member in pairs(group.members) do
            if member.valid then
                member.destroy() -- 直接销毁，不留尸体
                -- 或者用 member.die() 让它们原地暴毙留尸体
            end
        end
        
        -- 销毁队伍对象
        group.destroy()
    else
        game.print('队伍不存在或已被销毁')
    end
end)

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
        if unit.valid and (not unit.unit_group or not unit.unit_group.valid) then
            candidates[#candidates + 1] = unit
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
        local start = {x = group.position.x, y = group.position.y}
        local step_length = WD.get('unit_group_command_step_length')
        group.set_command({
            type = defines.command.compound,
            structure_type = defines.compound_command.return_last,
            commands = corridor_commands(group, start, target_position, step_length, 6, 10)
        })
        mission_key = 'enemy_missions'
    end

    local this = WPT.get()
    if not this[mission_key] then this[mission_key] = {} end
    this[mission_key][group.unique_id] = {
        target_pos = target_position,
        retry_count = retry_count + 1,
        active = true
    }
end

local kill_forces = Token.register(function(data)
    for _, v in pairs(data) do
        if v and v.valid then
            v.destroy()
        end
    end
end)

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
local function spawn_player_biters_against_enemy_roboport()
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
        retry_count = 0,
        active = true
    }
    Task.set_timeout_in_ticks(60 * 60 * 2, kill_forces, units)
end

local function check_group_positions()
    local resolve_pathing = WD.get('resolve_pathing')
    if not resolve_pathing then return end

    local unit_groups = WD.get('unit_groups')
    local target = WD.get('target')
    if not valid(target) then return end

    local unit_group_pos = WD.get('unit_group_pos')

    -- 性能修复：限流（调度摊平，不改变各组的处理内容）。接战期多个组同时进入停滞分支时，
    -- command_to_main_target（命令重建）、清场与 reform_group 的开销会在同一 tick 集中爆发
    -- （实测单 tick 10ms+）。每 tick 最多处理 2 个停滞组，其余下轮（120 tick 后）自然轮到。
    local budget = 2

    for id, group in pairs(unit_groups) do
        if not group.valid then
            unit_groups[id] = nil
            unit_group_pos.positions[id] = nil
            goto skip
        end

        if group.state == defines.group_state.finished then
            if budget > 0 then
                budget = budget - 1
                command_to_main_target(group, true)
            end
            goto skip
        end

        local ugp = unit_group_pos.positions[id]
        if not ugp then
            unit_group_pos.positions[group.unique_id] = { position = group.position, index = 0 }
            goto skip
        end

        if is_position_near(group.position, ugp.position) then
            ugp.index = ugp.index + 1
            if ugp.index >= 2 and budget > 0 then
                budget = budget - 1
                command_to_main_target(group, true)
                fill_tiles(group, 30)
                remove_obstacles(group, 'simple-entity')
                remove_obstacles(group, 'tree')
                if group.valid and ugp.index >= 4 then
                    unit_group_pos.positions[id] = nil
                    reform_group(group)
                end
            end
        else
            ugp.position = group.position
            ugp.index = 0
        end

        ::skip::
    end
end

local function clean_missions(missions)
    if not missions then return end
    local current_time = game.tick
    for id in pairs(missions) do
        if current_time - id > 36000 then
            missions[id] = nil
        end
    end
end

--==============================================================================
-- 主循环分频（30 tick）：60 GUI/目标/生成 · 90 进化 · 120 停滞组 · 150/180 巢穴 worm · 1800 世界10 联军 ·
-- 3600 超时对账 · 7200 威胁刷新 · 18000 任务簿清理
--==============================================================================
local function on_tick()
    local tick = game.tick
    local game_lost = WD.get('game_lost')

    if tick % 60 == 0 then
        local players = game.connected_players
        local snapshot
        for _, player in pairs(players) do
            if not snapshot then
                snapshot = {}
            end
            update_gui(player, snapshot)
        end

        -- 每秒执行一次的任务
        set_main_target()
        spawn_unit_group()
    end

    if game_lost then
        return
    end

    local next_wave = WD.get('next_wave')
    if tick > next_wave then
        set_next_wave()
    end

    -- 优化任务调度，直接检查 tick
    if tick % 90 == 0 then set_enemy_evolution() end
    if tick % 120 == 0 then check_group_positions() end
    if tick % 150 == 0 then ThreatEvent.build_nest() end
    if tick % 180 == 0 then ThreatEvent.build_worm() end

    if tick % 1800 == 0 then
        spawn_player_biters_against_enemy_roboport()
    end

    if tick % 3600 == 0 then time_out_biters() end
    if tick % 1800 == 0 then WD.reconcile_pentapod_counts() end
    if tick % 7200 == 0 then refresh_active_unit_threat() end

    -- 每5分钟清理一次无效的任务记录
    if tick % 18000 == 0 then
        local this = WPT.get()
        clean_missions(this.allied_missions)
        clean_missions(this.enemy_missions)
    end
end

Event.on_nth_tick(30, on_tick)

local function on_ai_command_completed(event)
    local unit_number = event.unit_number
    local result = event.result
    
    local this = WPT.get()
    
    if not this.allied_missions then
        this.allied_missions = {}
    end
    
    if not this.enemy_missions then
        this.enemy_missions = {}
    end

    local mission = this.allied_missions[unit_number]
    local enemy_mission = this.enemy_missions[unit_number]
    
    if not mission and not enemy_mission then
        return
    end

    local group = event.unit_group
    local search_pos = nil
    
    if group and group.valid then
        search_pos = group.position
    else
        return
    end
    
    if mission then
        this.allied_missions[unit_number] = nil

        if result == defines.behavior_result.fail or result == defines.behavior_result.fail_destroy then
            attempt_regroup_and_restart(group.surface, search_pos, mission.target_pos, mission.retry_count, 'player')
        end
    end
    
    if enemy_mission then
        this.enemy_missions[unit_number] = nil

        if result == defines.behavior_result.fail or result == defines.behavior_result.fail_destroy then
            attempt_regroup_and_restart(group.surface, search_pos, enemy_mission.target_pos, enemy_mission.retry_count, 'enemy')
        end
    end
end

-- 注册事件
Event.add(defines.events.on_ai_command_completed, on_ai_command_completed)

return Public
