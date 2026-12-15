local WD = require 'modules.wave_defense.table'
local WPT = require 'maps.amap.table'
local Book = require 'modules.wave_defense.mission_book'
local math_floor = math.floor
local math_sqrt = math.sqrt

local Routes = {}
local SPAWN_CLEAR_RADIUS = 10
local SPAWN_ROCK, SPAWN_TREE, SPAWN_CLIFF = 'simple-entity', 'tree', 'cliff'
local SPAWN_CLEAR_TYPES = {SPAWN_ROCK, SPAWN_TREE, SPAWN_CLIFF}

local function valid(entity)
    return entity and entity.valid
end

local function remove_obstacles(entity, kind)
    if not valid(entity) then return end
    local obstacles = entity.surface.find_entities_filtered {
        position = entity.position,
        radius = SPAWN_CLEAR_RADIUS,
        type = kind
    }
    if #obstacles == 0 then return end
    for _, obstacle in pairs(obstacles) do
        if obstacle and obstacle.valid then
            obstacle.destroy()
        end
    end
end

local WATER_TILE_NAMES = {'water', 'water-green', 'water-mud', 'water-shallow', 'deepwater',
'deepwater-green', 'lava-hot','lava','ammoniacal-ocean','ammoniacal-ocean-2'
}
local function fill_tiles(entity, size)
    if not valid(entity) then
        return
    end
    local surface = entity.surface
    local radius = size or SPAWN_CLEAR_RADIUS
    local pos = entity.position
    local area = {{pos.x - radius, pos.y - radius}, {pos.x + radius, pos.y + radius}}
    local tiles = surface.find_tiles_filtered {
        area = area,
        name = WATER_TILE_NAMES
    }
    if #tiles > 0 then
        local replacement = {}
        for i, tile in pairs(tiles) do
            replacement[i] = {
                name = 'sand-1',
                position = tile.position
            }
        end
        surface.set_tiles(replacement, true)
    end

    for _, e in pairs(surface.find_entities_filtered({
        type = SPAWN_CLIFF,
        position = pos,
        radius = SPAWN_CLEAR_RADIUS
    })) do
        e.destroy()
    end

end

function Routes.clear_spawn_area(surface, position)
    local site = {surface = surface, position = position, valid = true}
    remove_obstacles(site, SPAWN_TREE)
    remove_obstacles(site, SPAWN_ROCK)
    fill_tiles(site)
end

local function void_collision_extent(name, void_layers)
    local prototype = prototypes.entity[name]
    if not prototype then return end
    local layers, box = prototype.collision_mask.layers, prototype.collision_box
    for layer in pairs(void_layers) do
        if layers[layer] then
            return math.max(math.abs(box.left_top.x), math.abs(box.left_top.y),
                math.abs(box.right_bottom.x), math.abs(box.right_bottom.y))
        end
    end
end

local function has_non_void_tile(surface, position, reach)
    local x, y = position.x, position.y
    return surface.count_tiles_filtered {
        area = {{x - reach, y - reach}, {x + reach, y + reach}},
        name = 'out-of-map',
        invert = true,
        limit = 1
    } > 0
end

-- 每次都重查当前地表。未生成标志本身不能证明整片虚空，邻块已可落脚时沿用原寻位。
function Routes.spawn_search_is_void(surface, position, silo_radius, biter_radius, clear)
    if not valid(surface) or not position or not position.x or not position.y then return false end
    local center = surface.get_tile(position)
    if not center.valid or center.name ~= 'out-of-map' then return false end
    -- 已接近陆地时不扫描大区；此处只放行旧算法，不下虚空结论。
    if has_non_void_tile(surface, position, biter_radius) then return false end

    local void_layers = prototypes.tile['out-of-map'].collision_mask.layers
    local silo = void_collision_extent('rocket-silo', void_layers)
    local biter = void_collision_extent('behemoth-biter', void_layers)
    if not silo or not biter then return false end

    -- 扫描方框含两个搜索圆、碰撞盒及取整余量；只用查询作否定证明。
    local reach = math.max(silo_radius + silo, biter_radius + biter, SPAWN_CLEAR_RADIUS) + 2
    if has_non_void_tile(surface, position, reach) then return false end

    -- 全空白虚空没有可填水瓦片；清场可能命中树、石、悬崖则仍执行原流程。
    return not clear or surface.count_entities_filtered {
        position = position,
        radius = SPAWN_CLEAR_RADIUS,
        type = SPAWN_CLEAR_TYPES,
        limit = 1
    } == 0
end

local CORRIDOR_TYPES = {'simple-entity', 'tree', 'wall', 'inserter', 'loader'}

local function nearer(a, b)
    return a.dist < b.dist
end

local function get_corridor_obstacles(surface, start_x, start_y, dir_x, dir_y, total_len, segment_len, search_radius)
    local found = {}
    local n_seg = math.ceil(total_len / segment_len)
    -- 只在这条路线内复用矩形。相邻分段的重叠命中仍分别排入命令。
    local first, last = {}, {}
    local query = {area = {first, last}, type = CORRIDOR_TYPES}
    local radius_squared = search_radius * search_radius
    for s = 0, n_seg - 1 do
        local d0 = s * segment_len
        local d1 = math.min((s + 1) * segment_len, total_len)
        local ax = start_x + dir_x * d0
        local ay = start_y + dir_y * d0
        local bx = start_x + dir_x * d1
        local by = start_y + dir_y * d1
        first[1], first[2] = math.min(ax, bx) - search_radius, math.min(ay, by) - search_radius
        last[1], last[2] = math.max(ax, bx) + search_radius, math.max(ay, by) + search_radius
        local entities = surface.find_entities_filtered(query)
        for i = 1, #entities do
            local e = entities[i]
            if e.valid then
                local pos = e.position
                local t = (pos.x - start_x) * dir_x + (pos.y - start_y) * dir_y
                if t >= d0 - search_radius and t <= d1 + search_radius then
                    local dx = pos.x - (start_x + dir_x * t)
                    local dy = pos.y - (start_y + dir_y * t)
                    if dx * dx + dy * dy <= radius_squared then
                        found[#found + 1] = {entity = e, dist = t}
                    end
                end
            end
        end
    end
    table.sort(found, nearer)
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
    local start = group.position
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


local function issue(group, commands)
    group.set_command({
        type = defines.command.compound,
        structure_type = defines.compound_command.return_last,
        commands = commands
    })
end

function Routes.retry_attack(group, target_position)
    local start = group.position
    local step_length = WD.get('unit_group_command_step_length')
    issue(group, corridor_commands(group, start, target_position, step_length, 6, 10))
end

function Routes.track(group)
    local id = group.unique_id
    WD.get('unit_groups')[id] = group
    WD.get('unit_group_pos').positions[id] = {position = group.position, index = 0}
end

local function reform_group(group)
    if not valid(group) then return nil end
    local step_length = WD.get('unit_group_command_step_length')
    local group_position = group.position
    local position = group.surface.find_non_colliding_position('biter-spawner', group_position, step_length, 4)
    if position then
        local new_group = group.surface.create_unit_group { position = position, force = group.force }
        for _, biter in pairs(group.members) do
            new_group.add_member(biter)
        end
        Routes.track(new_group)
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

function Routes.attack(group)
    if not valid(group) then return end
    local unit_group_last_command = WD.get('unit_group_last_command')
    if WD.get('fill_tiles_so_biter_can_path') then fill_tiles(group, 12) end
    if not valid(group) then return end

    local commands = get_main_command(group)
    if group.surface.index ~= WD.get('surface_index') then return end
    issue(group, commands)

    if valid(group) then
        unit_group_last_command[group.unique_id] = game.tick

        local this = WPT.get()
        if not this.enemy_missions then
            this.enemy_missions = {}
        end

        local target = WD.get('target')
        if valid(target) then
            Book.record(this, 'enemy_missions', group.unique_id, target.position, game.tick, 0)
        end
    end
end

function Routes.check_positions()
    local resolve_pathing = WD.get('resolve_pathing')
    if not resolve_pathing then return end

    local unit_groups = WD.get('unit_groups')
    local target = WD.get('target')
    if not valid(target) then return end

    local unit_group_pos = WD.get('unit_group_pos')

    -- 全表仍维护位置，只有重发、清场和重组受本轮两个名额限制。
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
                Routes.attack(group)
            end
            goto skip
        end

        local ugp = unit_group_pos.positions[id]
        if not ugp then
            unit_group_pos.positions[group.unique_id] = { position = group.position, index = 0 }
            goto skip
        end

        local pos = group.position
        if pos.x == ugp.position.x and pos.y == ugp.position.y then
            ugp.index = ugp.index + 1
            if ugp.index >= 2 and budget > 0 then
                budget = budget - 1
                Routes.attack(group)
                fill_tiles(group, 30)
                remove_obstacles(group, 'simple-entity')
                remove_obstacles(group, 'tree')
                if group.valid and ugp.index >= 4 then
                    unit_group_pos.positions[id] = nil
                    reform_group(group)
                end
            end
        else
            ugp.position = pos
            ugp.index = 0
        end

        ::skip::
    end
end

return Routes
