local Ui = require 'utils.gui_theme'
-- maps/amap/instance/instance.lua
-- 副本框架核心：注册/调度/生命周期/数据管理
-- 依赖：
--   - WPT (maps.amap.table) - 全局数据存储
--   - Event (utils.event) - 事件注册
--   - Token/Task (utils.token/utils.task) - 延迟回滚
--   - rewards (maps.amap.instance.rewards) - 奖励池

local WPT = require 'maps.amap.table'
local Event = require 'utils.event'
local Token = require 'utils.token'
local Task = require 'utils.task'
local Rewards = require 'maps.amap.instance.rewards'

local Public = {}

--==============================================================================
-- 常量
--==============================================================================

-- 默认时间上限（30 分钟，单位 tick）
-- 玩法模块可在自己的 difficulty_settings 中覆盖
local DEFAULT_TIME_LIMIT = 30 * 60 * 60

-- 副本 surface 尺寸
local DUNGEON_HALF_SIZE = 50

-- 机器人科技黑名单（同步原角色科技时排除）
local ROBOT_TECH_BLACKLIST = {
    "robotics",
    "construction-robotics",
    "logistic-robotics",
    "personal-roboport",
    "personal-roboport-mk2",
    "auto-character-logistic-trash-slots",
    "worker-robots-speed-1",
    "worker-robots-speed-2",
    "worker-robots-speed-3",
    "worker-robots-speed-4",
    "worker-robots-speed-5",
    "worker-robots-speed-6",
    "worker-robots-storage-1",
    "worker-robots-storage-2",
    "worker-robots-storage-3"
}

-- 危险 recipe 黑名单
local DANGEROUS_RECIPES = {
    "grenade",
    "explosive-rocket",
    "firearm-magazine",
    "shotgun-shell",
    "piercing-rounds-magazine",
    "tank",
    "car"
}

--==============================================================================
-- 玩法注册表
--==============================================================================

-- type_name -> 玩法模块定义（local 表，不需要持久化）
local instance_registry = {}
-- 顺序记录（用于 GUI 显示稳定排序）
local instance_order = {}

--==============================================================================
-- GUI 元素名常量
--==============================================================================

local GUI_EXIT_BUTTON = 'dungeon_exit_button'
local GUI_TIMER = 'dungeon_timer'
local GUI_COINS = 'dungeon_coins'
local GUI_RECYCLING_PRICES_BUTTON = 'recycling_prices_button'
local GUI_DIFFICULTY_FRAME = 'difficulty_selection_frame'
local GUI_RECYCLING_PRICES_FRAME = 'recycling_prices_frame'
local GUI_INSTANCE_SELECTION_FRAME = 'instance_selection_frame'
local GUI_DIFFICULTY_CLOSE_BUTTON = 'dungeon_difficulty_close_button'

-- 史诗木箱全局上限（同时存在）
local EPIC_CHEST_MAX = 5
-- 史诗木箱总历史上限（本局累计生成数，重置地图时归零）
local EPIC_CHEST_TOTAL_MAX = 25

--==============================================================================
-- 数据管理
--==============================================================================

-- 获取/初始化玩家副本数据
local function get_data(player_index)
    local this = WPT.get()
    if not this.dungeons then
        this.dungeons = {}
    end
    if not this.dungeons[player_index] then
        this.dungeons[player_index] = {
            active = false,
            surface_name = nil,
            original_surface = nil,
            original_character = nil,
            original_force = nil,
            original_position = nil,
            new_character = nil,
            dungeon_force = nil,
            start_tick = nil,
            time_limit = DEFAULT_TIME_LIMIT,
            player_index = nil,
            coins_earned = 0,
            max_coins = 0,
            recycling_chest = nil,
            difficulty = "easy",
            recycling_efficiency = 1,

            instance_type = nil,         -- 玩法类型（如 'coin_mine'）
            module_data = {},            -- 玩法私有数据（由模块自己管理）
            reward_multiplier = 0,       -- 副本提交的奖励系数（0=不给奖励，>0 按系数缩放）
            rewards_granted = {},        -- 已发放奖励记录
            victory_state = nil,         -- nil / 'ongoing' / 'victory' / 'defeat'
            epic_chest_unit_number = nil, -- 玩家从哪个史诗木箱进入副本（用于进入后删除该木箱）
            lounge_unit_number = nil,     -- 休息室：绑定的主世界木箱 unit_number（木箱不删除、转绑定）
        }
    end
    return this.dungeons[player_index]
end

Public.get_data = get_data

-- 判断 surface 是否为副本 surface
-- 格式：dungeon_<digits>（一对一）或休息室 lounge_<unit_number>（多玩家共享）
-- 供主世界模块做反向隔离使用（副本 surface 上的虫子死亡不触发主世界亡语刷怪等）
local DUNGEON_INITIAL, LOUNGE_INITIAL = string.byte('d'), string.byte('l')
local function is_dungeon_surface(surface_name)
    if type(surface_name) ~= 'string' then return false end
    -- Lua 模式没有 | 分支。普通地表先按首字节排除，最多匹配一次完整名称。
    local initial = string.byte(surface_name)
    if initial == DUNGEON_INITIAL then
        return string.find(surface_name, '^dungeon_%d+$') ~= nil
    end
    return initial == LOUNGE_INITIAL and string.find(surface_name, '^lounge_%d+$') ~= nil
end

Public.is_dungeon_surface = is_dungeon_surface

--==============================================================================
-- 休息室绑定表（lounge_bindings）
--==============================================================================

-- 获取休息室绑定表
-- 结构：this.lounge_bindings[unit_number] = {surface_name, entity, tag, created_tick}
--   unit_number = 绑定木箱（主世界史诗木箱）的 unit_number
-- 绑定木箱保留在 epic_chests 注册数组（继续占同时上限名额），转为玩家可摧毁；
-- 绑定木箱被摧毁 → destroy_lounge 强制清理整个休息室副本
local function get_lounge_bindings()
    local this = WPT.get()
    if not this.lounge_bindings then
        this.lounge_bindings = {}
    end
    return this.lounge_bindings
end

-- 判断实体是否为休息室绑定木箱（在绑定表中）
local function is_lounge_binding_entity(entity)
    if not entity or not entity.valid then return false end
    if not entity.unit_number then return false end
    return get_lounge_bindings()[entity.unit_number] ~= nil
end

-- 按 unit_number 查找休息室绑定（过滤实体已失效的记录）
-- 返回 {surface_name, entity, tag, created_tick} 或 nil
function Public.find_lounge_binding(unit_number)
    if not unit_number then return nil end
    local binding = get_lounge_bindings()[unit_number]
    if not binding then return nil end
    if not binding.entity or not binding.entity.valid then return nil end
    return binding
end

-- 获取全部休息室绑定表（外部只读遍历用）
function Public.get_lounge_bindings()
    return get_lounge_bindings()
end

--==============================================================================
-- Force / Surface / Character 管理
--==============================================================================

-- 清理副本 force：把已研究科技全部取消，然后 merge 到 player force
local function cleanup_force(force_name)
    local force = game.forces[force_name]
    if not force then return end

    for tech_name, _ in pairs(force.technologies) do
        local tech = force.technologies[tech_name]
        if tech.researched then
            tech.researched = false
        end
    end

    game.merge_forces(force_name, "player")
end

-- 创建/复用副本 force，并与其他 force 建立友好关系
-- force_name = "dungeon_force_<player.name>"
local function setup_dungeon_force(force_name)
    local force = game.forces[force_name]
    if not force then
        force = game.create_force(force_name)
        force.set_friend("player", true)
        force.set_friend("enemy", false)
        force.set_cease_fire("enemy", true)

        for f_name, f in pairs(game.forces) do
            if f_name ~= force_name and f_name ~= "enemy" and f_name ~= "neutral" then
                force.set_friend(f_name, true)
                f.set_friend(force_name, true)
                force.share_chart = true
                f.share_chart = true
            end
        end
    end
    return force
end

-- 同步 player force 已研究科技到副本 force（排除机器人科技）
local function sync_technologies(force)
    for tech_name, tech in pairs(force.technologies) do
        local player_tech = game.forces["player"].technologies[tech_name]
        if player_tech and player_tech.researched then
            local is_robot_tech = false
            for _, robot_tech in ipairs(ROBOT_TECH_BLACKLIST) do
                if tech_name == robot_tech then
                    is_robot_tech = true
                    break
                end
            end
            if not is_robot_tech then
                tech.researched = true
            end
        end
    end
end

-- 禁用危险 recipe
local function disable_dangerous_recipes(force)
    for _, recipe_name in ipairs(DANGEROUS_RECIPES) do
        local recipe = force.recipes[recipe_name]
        if recipe then
            recipe.enabled = false
        end
    end
end

-- 创建副本 surface
local function create_dungeon_surface(surface_name)
    local surface = game.surfaces[surface_name]
    if surface then return surface end

    local map_gen_settings = {}
    if script.active_mods["space-age"] then
        map_gen_settings = game.planets["nauvis"].prototype.map_gen_settings
    end
    map_gen_settings['seed'] = math.random(1, 4294967295)
    map_gen_settings['starting_area'] = 1
    map_gen_settings['default_enable_all'] = true
    map_gen_settings['water'] = 0.4
    map_gen_settings['width'] = 100
    map_gen_settings['height'] = 100
    map_gen_settings['peaceful_mode'] = false

    -- 使用 autoplace_settings 全局禁用 entity/decorative 自动放置
    map_gen_settings['autoplace_settings'] = {
        ['entity'] = {treat_missing_as_default = false},
        ['tile'] = {treat_missing_as_default = true},
        ['decorative'] = {treat_missing_as_default = false}
    }

    surface = game.create_surface(surface_name, map_gen_settings)
    surface.request_to_generate_chunks({0, 0}, 1)
    surface.force_generate_chunk_requests()

    return surface
end

-- 矿与水的四邻格扩张。出生格、限额和引擎判定由玩法决定。
-- 有格数硬上限时以硬上限裁剪本批（休息室矿）；否则按剩余规模裁剪。
function Public.grow_cardinal_patch(cells, occupied, size, attempts, make_cell, accepts, remaining_tiles, stop_when_empty)
    local vectors = {{0,-1},{-1,0},{1,0},{0,1}}
    local patch_half = 50 -- 矿水边界不随房间尺寸设置变更。
    local count = size
    local limit = remaining_tiles
    for _ = 1, attempts do
        if (limit and limit <= 0) or (stop_when_empty and #cells == 0) then break end
        local c = math.random(math.floor(size * 0.25) + 1, size)
        local budget = limit or count
        if budget < c then c = budget end
        local before = #cells

        for _ = 1, c do
            if #cells == 0 then break end
            local p0 = cells[math.random(1, #cells)].position
            local x, y = p0.x, p0.y
            -- 每步延续上次的排列，不能重置方向或跳过随机抽取。
            table.shuffle_table(vectors)
            for i = 1, 4 do
                local nx, ny = x + vectors[i][1], y + vectors[i][2]
                if nx >= -patch_half and nx <= patch_half
                    and ny >= -patch_half and ny <= patch_half then
                    local key = nx .. "_" .. ny
                    if not occupied[key] then
                        local p = {x = nx, y = ny}
                        if not accepts or accepts(p) then
                            occupied[key] = true
                            cells[#cells + 1] = make_cell(p)
                            break
                        end
                    end
                end
            end
        end
        local added = #cells - before
        if limit then limit = limit - added end
        count = count - added
        if count <= 0 then break end
    end
end

-- 益智副本共用场地。按原顺序逐格铺地，再围墙、常昼、开图。
function Public.build_puzzle_room(surface, player)
    local position = {}
    local tile = {{name = "grass-1", position = position}}
    for x = -50, 50 do
        for y = -50, 50 do
            position[1], position[2] = x, y
            surface.set_tiles(tile)
        end
    end

    local function add_wall(x, y)
        local wall = surface.create_entity({
            name = "stone-wall", position = {x = x, y = y}, force = player.force
        })
        if wall then
            wall.minable_flag = false
            wall.destructible = false
        end
    end

    local edge = 6
    for x = -edge, edge do
        add_wall(x, -edge)
        add_wall(x, edge)
    end
    for y = -edge + 1, edge - 1 do
        add_wall(-edge, y)
        add_wall(edge, y)
    end
    surface.always_day = true
    player.force.chart(surface, {{-edge - 1, -edge - 1}, {edge + 1, edge + 1}})
end

-- 竞技场统一批量铺地。生存模式只锁墙体耐久，其他场地还禁止采挖。
function Public.build_arena(surface, player, half, survival)
    local edge = half + 1
    local tiles = {}
    for x = -edge, edge do
        for y = -edge, edge do
            tiles[#tiles + 1] = {name = 'grass-1', position = {x, y}}
        end
    end
    surface.set_tiles(tiles)

    local function add_wall(x, y)
        local wall = surface.create_entity({
            name = 'stone-wall', position = {x, y},
            force = player.force, move_stuck_players = true
        })
        if wall then
            wall.destructible = false
            if not survival then wall.minable_flag = false end
        end
    end
    for x = -half, half do
        add_wall(x, -edge)
        add_wall(x, edge)
    end
    for y = -edge, edge do
        add_wall(-edge, y)
        add_wall(edge, y)
    end

    local center = survival and 2 or 1
    for x = -center, center do
        for y = -center, center do
            surface.set_tiles({{name = 'hazard-concrete-left', position = {x, y}}})
        end
    end
end

-- 两个生存副本共享障碍、刷怪、复活。波次从 0 还是 1 开始及击杀奖励由玩法决定。
local OBSTACLE_TYPES = {
    'big-rock', 'big-rock', 'huge-rock', 'huge-rock',
    'big-sand-rock', 'big-sand-rock',
    'tree-05', 'tree-05'
}

function Public.place_survival_obstacles(surface, arena_half, count)
    local obstacles = {}
    local exclude_min, exclude_max = -2, 2
    local placed = 0
    local max_attempts = count * 15

    for _ = 1, max_attempts do
        if placed >= count then break end
        local x = math.random(-arena_half + 2, arena_half - 2)
        local y = math.random(-arena_half + 2, arena_half - 2)
        if x >= exclude_min and x <= exclude_max and y >= exclude_min and y <= exclude_max then
            goto continue_obstacle
        end
        local too_close = false
        for _, existing in ipairs(obstacles) do
            if (x - existing.x) ^ 2 + (y - existing.y) ^ 2 < 9 then
                too_close = true
                break
            end
        end
        if too_close then goto continue_obstacle end

        local ent = surface.create_entity({
            name = OBSTACLE_TYPES[math.random(#OBSTACLE_TYPES)],
            position = {x, y},
            force = 'neutral'
        })
        if ent then
            ent.destructible = false
            placed = placed + 1
            obstacles[#obstacles + 1] = {x = x, y = y}
        end
        ::continue_obstacle::
    end
    return obstacles
end

local function pick_random_sides(n)
    n = math.max(1, math.min(4, n))
    local sides = {1, 2, 3, 4}
    -- Fisher-Yates shuffle
    for i = #sides, 2, -1 do
        local j = math.random(i)
        sides[i], sides[j] = sides[j], sides[i]
    end
    local picked = {}
    for i = 1, n do
        picked[#picked + 1] = sides[i]
    end
    return picked
end

local function get_edge_spawn(arena_half, side)
    local max_r = arena_half - 1
    if side == 1 then return {x = math.random(-max_r, max_r), y = -max_r}
    elseif side == 2 then return {x = math.random(-max_r, max_r), y = max_r}
    elseif side == 3 then return {x = -max_r, y = math.random(-max_r, max_r)}
    else return {x = max_r, y = math.random(-max_r, max_r)}
    end
end

local function send_to_target(surface, biter, position, force_name, target)
    local group = surface.create_unit_group({position = position, force = force_name})
    if group then
        group.add_member(biter)
        group.set_command({
            type = defines.command.attack,
            target = target,
            distraction = defines.distraction.by_anything
        })
    end
end

-- 创建一只虫子并加入攻击组
-- revives: 复活次数（精英=1 / Boss=3），死亡时原地复活继续战斗，等效血量翻倍/四倍
local function create_biter(surface, biter_type, pos, target, force_name, active_biters, biter_revives, revives)
    local pos_final = surface.find_non_colliding_position(biter_type, pos, 8, 1) or pos
    local biter = surface.create_entity({
        name = biter_type,
        position = pos_final,
        force = force_name
    })
    if not biter then return nil end

    send_to_target(surface, biter, pos_final, force_name, target)
    active_biters[#active_biters + 1] = biter

    -- 记录复活次数（用 unit_number 索引）
    if revives and revives > 0 and biter_revives then
        biter_revives[biter.unit_number] = {
            revives = revives,
            biter_type = biter_type,
            force_name = force_name
        }
    end
    return biter
end

function Public.spawn_survival_units(surface, target, md, side_count, biter_pool, count, revives)
    local ah = md.arena_half
    local sides = pick_random_sides(side_count)
    local per_side = math.max(1, math.floor(count / #sides))
    local rest = count - per_side * #sides

    for idx, side in ipairs(sides) do
        local n = per_side + (idx <= rest and 1 or 0)
        for _ = 1, n do
            local biter_type = biter_pool[math.random(#biter_pool)]
            local spawn_base = get_edge_spawn(ah, side)
            create_biter(surface, biter_type, spawn_base, target,
                md.dungeon_enemy_force, md.active_biters,
                md.biter_revives, revives)
        end
    end
end

-- Both survival modes share the wave composition and direction ramp.
-- The callers still own wave numbering, eligibility and the next-wave state.
function Public.spawn_planned_survival_wave(surface, target, md, wave_type, base_count, wave_bonus, first_wave)
    local biter_pool, count, revives
    if wave_type == 'swarm' then
        biter_pool = md.biter_types
        count = base_count * 2 + wave_bonus
        revives = 0
    elseif wave_type == 'elite' then
        biter_pool = md.elite_biter_types
        count = math.max(2, math.floor(base_count / 2) + math.floor(wave_bonus / 2))
        revives = 1
    elseif wave_type == 'boss' then
        biter_pool = {md.boss_biter_type}
        count = 1 + math.floor(wave_bonus / 3)
        revives = 3
    else
        biter_pool = md.biter_types
        count = base_count + wave_bonus
        revives = 0
    end

    local wave = md.current_wave
    local side_count
    if wave <= first_wave then side_count = 1
    elseif wave <= first_wave + 1 then side_count = math.random(1, 2)
    elseif wave <= first_wave + 2 then side_count = 2
    elseif wave <= first_wave + 3 then side_count = math.random(2, 3)
    elseif wave <= first_wave + 5 then side_count = 3
    else side_count = 4 end
    Public.spawn_survival_units(surface, target, md, side_count, biter_pool, count, revives)
end

-- 仅当本次死亡计作击杀时把玩法数据和死亡实体交给奖励逻辑。
function Public.resolve_survival_kill(player, event)
    local entity = event.entity
    if not entity or not entity.valid then return end
    if entity.type ~= 'unit' then return end
    if not entity.force or entity.force.name ~= 'dungeon_enemy' then return end

    local data = get_data(player.index)
    if not data then return end
    local md = data.module_data
    if not md then return end

    -- 复活处理：精英/Boss 虫死亡时原地复活继续战斗（参考 wave_defense 复活机制）
    -- 不计击杀、不计连击，仅替换 active_biters 中的引用
    local revives_entry = md.biter_revives and md.biter_revives[entity.unit_number]
    if revives_entry and revives_entry.revives > 0 then
        local surface = entity.surface
        local pos = entity.position
        local target = player.character

        -- 原地复活（同类型、同 force）
        local revived = surface.create_entity({
            name = revives_entry.biter_type,
            position = pos,
            force = revives_entry.force_name
        })
        if revived and revived.valid then
            -- 重新设攻击命令
            if target and target.valid then
                send_to_target(surface, revived, pos, revives_entry.force_name, target)
            end

            -- 替换 active_biters 引用：移除死虫，加入新虫
            for i, b in ipairs(md.active_biters) do
                if b == entity then
                    md.active_biters[i] = revived
                    break
                end
            end

            -- 复活次数 -1，新虫记入表
            md.biter_revives[entity.unit_number] = nil
            if revives_entry.revives - 1 > 0 then
                md.biter_revives[revived.unit_number] = {
                    revives = revives_entry.revives - 1,
                    biter_type = revives_entry.biter_type,
                    force_name = revives_entry.force_name
                }
            end

            player.create_local_flying_text({
                text = {'amap.arena_survival_revive'},
                position = pos,
                color = {1, 0.5, 0.5}
            })
            return  -- 复活不计击杀
        end
        -- 复活失败（位置被占等），fallthrough 正常处理死亡
        md.biter_revives[entity.unit_number] = nil
    end

    -- 正常死亡：从 active_biters 移除 + 击杀计数 + 连击
    for i, biter in ipairs(md.active_biters) do
        if biter == entity then
            table.remove(md.active_biters, i)
            break
        end
    end

    md.kills = (md.kills or 0) + 1
    return md, entity
end

-- 竞技场和首领战共用刷新、拾取与渲染。减速仅竞技场有，护盾和移速的到期行为分别处理。
local Survival = {}
Public.survival = Survival

local POWERUP_DEFS = {
    ammo = {
        item_name = 'firearm-magazine',
        count = 10,
        color = {r = 1, g = 0.45, b = 0},
        sprite = 'item.firearm-magazine',
        pickup_text_key = 'amap.arena_survival_pu_ammo',
        label_key = 'amap.arena_survival_pu_ammo_label'
    },
    speed = {
        effect = 'speed',
        duration_sec = 8,
        modifier = 0.6,
        color = {r = 0.4, g = 0.8, b = 1},
        sprite = 'item.exoskeleton-equipment',
        pickup_text_key = 'amap.arena_survival_pu_speed',
        label_key = 'amap.arena_survival_pu_speed_label'
    },
    shield = {
        effect = 'shield',
        duration_sec = 5,
        color = {r = 1, g = 0.85, b = 0},
        sprite = 'entity.stone-wall',
        pickup_text_key = 'amap.arena_survival_pu_shield',
        label_key = 'amap.arena_survival_pu_shield_label'
    },
    heal = {
        effect = 'heal',
        ratio = 0.5,
        color = {r = 0.4, g = 1, b = 0.4},
        sprite = 'item.raw-fish',
        pickup_text_key = 'amap.arena_survival_pu_heal',
        label_key = 'amap.arena_survival_pu_heal_label'
    },
    rage = {
        effect = 'rage',
        duration_sec = 8,
        modifier = 1.0,
        color = {r = 1, g = 0.2, b = 0.2},
        sprite = 'item.submachine-gun',
        pickup_text_key = 'amap.arena_survival_pu_rage',
        label_key = 'amap.arena_survival_pu_rage_label'
    },
    slow = {
        effect = 'slow',
        duration_sec = 8,
        modifier = 0.5,
        color = {r = 0.7, g = 0.5, b = 1},
        sprite = 'item.slowdown-capsule',
        pickup_text_key = 'amap.arena_survival_pu_slow',
        label_key = 'amap.arena_survival_pu_slow_label'
    }
}

-- 清理道具渲染对象
local function destroy_powerup_render(md)
    if md.powerup_circle then
        md.powerup_circle.destroy()
        md.powerup_circle = nil
    end
    if md.powerup_sprite then
        md.powerup_sprite.destroy()
        md.powerup_sprite = nil
    end
    if md.powerup_text then
        md.powerup_text.destroy()
        md.powerup_text = nil
    end
end

-- 道具刷新（使用 rendering API 显示可视化指示灯）
local function spawn_powerup(surface, player, md, arena)
    local types = md.powerup_types
    if not types or #types == 0 then return end

    destroy_powerup_render(md)

    local pu_type = types[math.random(#types)]
    if pu_type == 'slow' and not arena then return end
    local def = POWERUP_DEFS[pu_type]
    if not def then return end

    local ah = md.arena_half
    local px, py
    for _ = 1, 50 do
        px = math.random(-ah + 3, ah - 3)
        py = math.random(-ah + 3, ah - 3)
        if math.abs(px) > 4 or math.abs(py) > 4 then break end
    end

    -- 三层视觉指示：地面光圈 + 物品精灵 + 文本标签
    -- 颜色 + 图标双重视觉，玩家远处也能区分道具种类
    md.powerup_circle = rendering.draw_circle({
        surface = surface,
        target = {x = px, y = py},
        radius = 1.2,
        color = def.color,
        filled = true,
        players = {player},
        draw_on_ground = true
    })

    -- 物品精灵（核心识别）：每个道具用对应物品图标
    md.powerup_sprite = rendering.draw_sprite({
        sprite = def.sprite,
        surface = surface,
        target = {x = px, y = py},
        x_scale = 1.5,
        y_scale = 1.5,
        render_layer = 'object',
        players = {player}
    })

    md.powerup_text = rendering.draw_text({
        surface = surface,
        target = {x = px, y = py},
        target_offset = {0, -2},
        text = {def.label_key},
        color = def.color,
        scale = 1.0,
        font = 'default-large-semibold',
        alignment = 'center',
        scale_with_zoom = false,
        players = {player}
    })

    md.powerup_type = pu_type
    md.powerup_pos = {x = px, y = py}
end

-- 应用狂暴：玩家霰弹枪伤害 ×2（通过 ammo damage modifier）
-- 注意：三难度统一用霰弹枪，ammo_category 是 'shotgun-shell' 不是 'bullet'
local function apply_rage(player, md, duration_sec)
    local force = player.force
    md.rage_old_modifier = force.get_ammo_damage_modifier('shotgun-shell')
    force.set_ammo_damage_modifier('shotgun-shell', md.rage_old_modifier + 1.0)
    md.rage_active = true
    md.rage_expire_tick = game.tick + duration_sec * 60
end

function Survival.remove_rage(player, md)
    if not md.rage_active then return end
    local force = player.force
    local old = md.rage_old_modifier or 0
    force.set_ammo_damage_modifier('shotgun-shell', old)
    md.rage_active = false
end

-- 应用减速场：副本内所有虫子减速
local function apply_slow(md, duration_sec)
    md.slow_active = true
    md.slow_expire_tick = game.tick + duration_sec * 60
    -- 实际减速通过 on_tick 持续修正虫子 speed modifier
end

-- 检测道具拾取
local function check_powerup_pickup(player, md, arena)
    if not md.powerup_type or not md.powerup_pos then return end

    local char = player.character
    if not char or not char.valid then return end

    local pp = md.powerup_pos
    local dx = char.position.x - pp.x
    local dy = char.position.y - pp.y
    if dx * dx + dy * dy > 2.25 then return end  -- 1.5 格

    local pu_type = md.powerup_type
    if pu_type == 'slow' and not arena then return end
    local def = POWERUP_DEFS[pu_type]
    if not def then return end

    -- 应用道具
    if pu_type == 'ammo' then
        -- 根据难度使用对应弹药
        local ammo_name = md.weapon_ammo or 'firearm-magazine'
        local inv = player.get_main_inventory()
        if inv then
            inv.insert({name = ammo_name, count = def.count})
        end
    elseif pu_type == 'speed' then
        if not arena or (char and char.valid) then
            local old = char.character_running_speed_modifier or 0
            char.character_running_speed_modifier = old + def.modifier
            md.speed_active = true
            md.speed_expire_tick = game.tick + def.duration_sec * 60
        end
    elseif pu_type == 'shield' then
        md.shield_active = true
        md.shield_expire_tick = game.tick + def.duration_sec * 60
        md.shield_bonus_applied = false
    elseif pu_type == 'heal' then
        -- 回血：用实体属性 char.max_health（参考天赋系统 tianfu.lua:1485）
        -- 注意：prototype 不含 max_health 字段，会报 LuaEntityPrototype doesn't contain key max_health
        if not arena or (char and char.valid) then
            local max_hp = char.max_health or 100
            local new_hp = char.health + max_hp * def.ratio
            char.health = math.min(new_hp, max_hp)
        end
    elseif pu_type == 'rage' then
        apply_rage(player, md, def.duration_sec)
    elseif pu_type == 'slow' then
        apply_slow(md, def.duration_sec)
    end

    destroy_powerup_render(md)

    player.create_local_flying_text({
        text = {def.pickup_text_key},
        position = char.position,
        color = def.color
    })
    player.play_sound({path = 'utility/achievement_unlocked', volume_modifier = 0.6})

    md.powerup_type = nil
    md.powerup_pos = nil
end

Survival.destroy_powerup = destroy_powerup_render

function Survival.update_powerup(surface, player, md, tick, arena)
    if tick >= md.next_powerup_tick then
        spawn_powerup(surface, player, md, arena)
        md.next_powerup_tick = tick + md.powerup_interval
    end
    check_powerup_pickup(player, md, arena)
end

function Survival.remove_arena_speed(player)
    local char = player.character
    if char and char.valid then
        local old = char.character_running_speed_modifier or 0
        char.character_running_speed_modifier = math.max(0, old - POWERUP_DEFS.speed.modifier)
    end
end

function Survival.setup_enemy(data)
    local dungeon_enemy = game.forces['dungeon_enemy']
    if not dungeon_enemy then
        dungeon_enemy = game.create_force('dungeon_enemy')
        dungeon_enemy.set_friend('player', false)
    end
    -- 副本 force 对 dungeon_enemy 解除停火 + 设为敌对
    local dungeon_force = game.forces[data.dungeon_force]
    if dungeon_force then
        dungeon_force.set_cease_fire('dungeon_enemy', false)
        dungeon_force.set_friend('dungeon_enemy', false)
        dungeon_enemy.set_friend(data.dungeon_force, false)
    end
end

function Survival.equip(player, weapon, ammo, count)
    local gun_inv = player.get_inventory(defines.inventory.character_guns)
    if gun_inv and gun_inv.get_item_count(weapon) == 0 then
        gun_inv.insert({name = weapon, count = 1})
    end

    -- 弹药装弹夹栏
    local ammo_inv = player.get_inventory(defines.inventory.character_ammo)
    if ammo_inv and ammo_inv.get_item_count(ammo) == 0 then
        ammo_inv.insert({name = ammo, count = 10})
    end

    -- 额外弹药放主背包
    local main_inv = player.get_main_inventory()
    if main_inv then
        main_inv.insert({name = ammo, count = count})
    end
end

-- 对原列表保序压实。复活和击杀逻辑按下标查找，不能用末尾元素覆盖空位。
function Survival.retain_units(units)
    local size = #units
    local write = 1
    for i = 1, size do
        local unit = units[i]
        if unit and unit.valid then
            if i ~= write then units[write] = unit end
            write = write + 1
        end
    end
    for i = write, size do units[i] = nil end
end

function Survival.destroy_units(md, key)
    local units = md[key]
    md[key] = {}
    for _, unit in ipairs(units) do
        if unit and unit.valid then unit.destroy() end
    end
end

function Survival.player_died(player, data)
    if data.module_data then data.module_data.player_died = true end
end

function Survival.check_victory(won)
    return function(player, data)
        local md = data.module_data
        if not md then return nil end
        if md.player_died then return 'defeat' end
        if won(md, data) then
            Public.set_reward_multiplier(player, 1.0)
            return 'victory'
        end
        return nil
    end
end

function Public.check_finished(player, data)
    local md = data.module_data
    if not md or not md.finished then return nil end
    if not md.victory then return 'defeat' end
    Public.set_reward_multiplier(player, 1.0)
    return 'victory'
end

function Public.top_label(top, name)
    if top[name] then return top[name] end
    local label = top.add({type = 'label', name = name, caption = ''})
    label.style.font = 'default-bold'
    label.style.font_color = Ui.text
    return label
end

function Public.clear_labels(player, names)
    local top = player.gui.top
    for _, name in ipairs(names) do
        if top[name] then top[name].destroy() end
    end
end

-- 益智副本的窗口生命周期和棋盘样式。各玩法独有的计时、选中状态与奖励仍由玩法处理。
local Puzzle = {}
Public.puzzle_gui = Puzzle

function Puzzle.enter(player, data, create, refresh)
    player.force.manual_mining_speed_modifier = 0
    local top = player.gui.top
    if top['dungeon_coins'] then
        top['dungeon_coins'].destroy()
    end
    create(player, data)
    refresh(player, data)
end

function Puzzle.close(player, name)
    local screen = player.gui.screen
    if screen[name] then screen[name].destroy() end
end

function Puzzle.click(player, event)
    local element = event.element
    if not element or not element.valid then return end
    local data = Public.get_data(player.index)
    if not data or not data.active then return end
    local md = data.module_data
    if not md then return end
    return element, data, md
end

function Puzzle.check_result(player, data)
    local md = data.module_data
    if md and md.result then return md.result end
    return nil
end

function Puzzle.frame(screen, name, caption)
    local frame = screen.add({
        type = 'frame',
        name = name,
        caption = caption,
        direction = 'vertical'
    })
    frame.style.padding = 12
    frame.force_auto_center()
    return frame
end

function Puzzle.add_status(frame, name)
    local status = frame.add({type = 'label', name = name, caption = ''})
    status.style.font = 'heading-2'
    status.style.font_color = Ui.title
    status.style.top_padding = 4
    status.style.bottom_padding = 4
end

function Puzzle.add_hint(frame, caption, max_width)
    local hint = frame.add({type = 'label', caption = caption})
    hint.style.font = 'default'
    hint.style.font_color = Ui.muted
    hint.style.single_line = false
    hint.style.maximal_width = max_width
end

function Puzzle.grid_spacing(grid, horizontal, vertical, padding)
    grid.style.horizontal_spacing = horizontal
    grid.style.vertical_spacing = vertical
    grid.style.top_padding = padding
    grid.style.bottom_padding = padding
end

function Puzzle.cell_size(cell, width, height)
    local style = cell.style
    style.minimal_width = width
    style.minimal_height = height
    style.maximal_width = width
    style.maximal_height = height
end

function Puzzle.empty_grid(rows, cols)
    local grid = {}
    for r = 1, rows do
        local row = {}
        for c = 1, cols do row[c] = 0 end
        grid[r] = row
    end
    return grid
end

function Puzzle.enter_message(create, refresh, message, hint)
    return function(player, data, difficulty)
        Puzzle.enter(player, data, create, refresh)
        local md = data.module_data
        if md then player.print(message(md), {r = 0, g = 1, b = 0}) end
        if hint then player.print({hint}, {r = 1, g = 1, b = 0}) end
    end
end

function Puzzle.enter_target(create, refresh, key, labels)
    return Puzzle.enter_message(create, refresh, function(md)
        local target = md.target
        if labels then target = labels[target] or '?' end
        return {key, target, {'amap.' .. md.difficulty_label_key}}
    end)
end

-- 静态棋盘仍保留 on_tick 接口。动态棋盘另有退出清理，不能套用。
local function idle_board(player, data) end

function Puzzle.bind_static(module, frame, enter)
    module.on_enter = enter
    module.on_exit = function(player, data, reason)
        Puzzle.close(player, frame)
    end
    module.on_tick = idle_board
end

function Puzzle.cell_click(player, event, tag)
    local element, data, md = Puzzle.click(player, event)
    if not md or md.result then return end
    local tags = element.tags
    if not tags or not tags[tag] then return end
    local r, c = tags.r, tags.c
    if type(r) ~= 'number' or type(c) ~= 'number' then return end
    if r < 1 or r > md.size or c < 1 or c > md.size then return end
    return data, md, r, c
end

local function board_color(board, value)
    if not board.color then return {0, 0, 0} end
    return board.color(value) or {1, 1, 1}
end

function Puzzle.add_board(frame, md, board)
    local rows, cols = md.size, md.size
    if board.by_column then rows, cols = md.rows, md.cols end
    local grid = frame.add({type = 'table', name = board.name, column_count = cols})
    Puzzle.grid_spacing(grid, board.spacing, board.spacing, 4)
    local first, last, step = 1, rows, 1
    if board.by_column then first, last, step = rows, 1, -1 end
    for r = first, last, step do
        for c = 1, cols do
            local value = md.grid[r][c]
            local spec = {
                type = 'button', name = board.prefix .. r .. '_' .. c,
                caption = board.caption(value), mouse_button_filter = {'left'}
            }
            if not board.by_column then spec.tags = {[board.tag] = true, r = r, c = c} end
            local button = grid.add(spec)
            if board.by_column then button.tags = {[board.tag] = true, c = c} end
            Puzzle.cell_size(button, board.width, board.width)
            local style = button.style
            style.font = board.font
            style.font_color = board_color(board, value)
            style.horizontal_align = 'center'
            style.vertical_align = 'center'
            style.top_padding = 0
            style.bottom_padding = 0
            style.left_padding = 0
            style.right_padding = 0
        end
    end
end

function Puzzle.refresh_board(frame, md, board)
    local grid = frame[board.name]
    if not grid or not grid.valid then return end
    local rows, cols = md.size, md.size
    if board.by_column then rows, cols = md.rows, md.cols end
    for r = 1, rows do
        for c = 1, cols do
            local button = grid[board.prefix .. r .. '_' .. c]
            if button and button.valid then
                local value = md.grid[r][c]
                button.caption = board.caption(value)
                if board.highlight and md.sel_r == r and md.sel_c == c then
                    button.style.font_color = {0, 1, 0}
                else
                    button.style.font_color = board_color(board, value)
                end
            end
        end
    end
end

-- 每个玩法仍持有自己的 Token。扫雷任务只保存玩家编号，失败原因由原回调指定。
function Puzzle.exit_player(params, fixed_reason)
    local player = game.players[params.player_index]
    if not player or not player.valid then return end
    Public.exit(player, fixed_reason or params.reason)
end

function Puzzle.finish(player, md, token, reason, caption)
    if reason == 'victory' then Public.set_reward_multiplier(player, 1.0) end
    md.result = reason
    if caption then
        local color = reason == 'victory' and {r = 0, g = 1, b = 0} or {r = 1, g = 0, b = 0}
        player.print(caption, color)
    end
    Task.set_timeout_in_ticks(2, token, {player_index = player.index, reason = reason})
    return reason
end

--==============================================================================
-- GUI - 顶栏按钮
--==============================================================================

local function create_exit_button(player)
    local top = player.gui.top
    if not top[GUI_EXIT_BUTTON] then
        local button = top.add({
            type = 'button',
            name = GUI_EXIT_BUTTON,
            caption = {'amap.exit_dungeon'}
        })
        Ui.button(button, Ui.danger)
        button.style.minimal_height = 38
        button.style.maximal_height = 38
        button.style.minimal_width = 100
    end
end

local function create_timer_label(player)
    local top = player.gui.top
    if not top[GUI_TIMER] then
        local label = top.add({
            type = 'label',
            name = GUI_TIMER,
            caption = ''
        })
        label.style.font_color = Ui.text
        label.style.font = 'default-bold'
    end
end

local function create_coins_label(player)
    local top = player.gui.top
    if not top[GUI_COINS] then
        local label = top.add({
            type = 'label',
            name = GUI_COINS,
            caption = ''
        })
        label.style.font_color = Ui.title
        label.style.font = 'default-bold'
    end
end

-- 清理顶栏所有副本相关 GUI
local function cleanup_top_gui(player)
    local top = player.gui.top
    if top[GUI_EXIT_BUTTON] then top[GUI_EXIT_BUTTON].destroy() end
    if top[GUI_TIMER] then top[GUI_TIMER].destroy() end
    if top[GUI_COINS] then top[GUI_COINS].destroy() end

    -- 玩法模块自定义的顶栏按钮由模块 on_cleanup_gui 负责清理
end

--==============================================================================
-- GUI - 副本难度卡片选择（三张卡片：easy/normal/hard）
-- 每张卡片显示：副本名、难度、玩法、预抽奖励、通关条件
--==============================================================================

-- 难度颜色
local DIFFICULTY_COLOR = {
    easy   = {r = 80/255,  g = 140/255, b = 255/255},  -- 蓝
    normal = {r = 180/255, g = 80/255,  b = 255/255},  -- 紫
    hard   = {r = 255/255, g = 180/255, b = 60/255},   -- 橙
}

-- 难度顺序（保证卡片固定按 easy→normal→hard 排列）
local DIFFICULTY_ORDER = {'easy', 'normal', 'hard'}

local function card_line(card)
    local flow = card.add({type = 'flow', direction = 'horizontal'})
    flow.style.horizontally_stretchable = true
    flow.style.horizontal_align = 'left'
    flow.style.top_padding = 5
    return flow
end

local function card_text(flow, caption, font)
    local label = flow.add({type = 'label', caption = caption})
    label.style.font = font
    label.style.single_line = false
    label.style.maximal_width = 220
    label.style.font_color = font == 'default-bold' and Ui.title or Ui.text
end

-- 空键把各参数直接接在奖励标签后，非空键保留一层本地化参数。
local function reward_text(preview, reward)
    local caption = {'', {'amap.instance_card_reward_label'}}
    if not preview or not preview.display_key then
        caption[3] = reward and {reward.name_key} or {'amap.instance_no_reward'}
        return caption
    end
    local target = caption
    if preview.display_key ~= '' then
        target = {preview.display_key}
        caption[3] = target
    end
    if preview.display_args then
        for _, arg in ipairs(preview.display_args) do
            target[#target + 1] = arg
        end
    end
    return caption
end
-- 渲染副本卡片（三选一与休息室单卡共用）
-- options: 卡片选项数组 [{instance_type, difficulty, reward_id, params, preview_info}]
-- 渲染前同步到 player_data.previewed_rewards（on_gui_click 按 card_index 取出）
local function render_instance_cards(cards_flow, options, player_data)
    -- 把 options 同步到 previewed_rewards（on_gui_click 按 card_index 取出）
    player_data.previewed_rewards = {}
    for i, opt in ipairs(options) do
        player_data.previewed_rewards[i] = opt
    end

    -- 渲染卡片
    for card_index, opt in ipairs(options) do
        local def = instance_registry[opt.instance_type]
        if not def then goto continue end

        local diff_settings = def.difficulty_settings
        local difficulty_data = diff_settings[opt.difficulty]
        if not difficulty_data then goto continue end
        local color = DIFFICULTY_COLOR[opt.difficulty] or {r = 1, g = 1, b = 1}

        local preview_reward_def = opt.reward_id and Rewards.get_reward(opt.reward_id) or nil
        local preview_info = opt.preview_info

        -- 卡片容器
        local card = Ui.card(cards_flow, 'dungeon_card_' .. card_index, 246)

        local name_flow = card.add({type = 'flow', direction = 'horizontal'})
        name_flow.style.horizontally_stretchable = true
        name_flow.style.horizontal_align = 'center'
        name_flow.style.minimal_height = 36
        name_flow.style.vertical_align = 'center'
        local name_label = name_flow.add({
            type = 'label',
            caption = {def.display_name_key or 'amap.instance_unknown'}
        })
        name_label.style.font = 'heading-1'
        name_label.style.font_color = Ui.title
        name_label.style.single_line = false
        name_label.style.maximal_width = 220

        -- 2. 难度标签（颜色按难度）
        local diff_flow = card.add({type = 'flow', direction = 'horizontal'})
        diff_flow.style.horizontally_stretchable = true
        diff_flow.style.horizontal_align = 'center'
        local diff_label = diff_flow.add({
            type = 'label',
            caption = {'amap.dungeon_difficulty_label', {'amap.' .. (difficulty_data.display_name_key or opt.difficulty)}}
        })
        diff_label.style.font = 'default-bold'
        diff_label.style.font_color = color

        -- 3. 副本图标（点击即选取该卡片）
        local icon_flow = card.add({type = 'flow', direction = 'horizontal'})
        icon_flow.style.horizontally_stretchable = true
        icon_flow.style.horizontal_align = 'center'
        icon_flow.style.vertical_align = 'top'
        icon_flow.style.top_padding = 4
        icon_flow.style.bottom_padding = 4
        local icon_btn = icon_flow.add({
            type = 'sprite-button',
            name = 'dungeon_card_icon_' .. card_index,  
            sprite = def.icon or 'item/coin',
            tooltip = {'amap.instance_card_enter_tip'},
            tags = {
                card_index = card_index  -- 点击时按索引取出 instance_type + difficulty + reward
            },
            mouse_button_filter = {'left'}
        })
        icon_btn.style.minimal_width = 80
        icon_btn.style.minimal_height = 80
        icon_btn.style.maximal_width = 80
        icon_btn.style.maximal_height = 80

        card_text(card_line(card),
            {'amap.instance_card_gameplay', {def.gameplay_desc_key or 'amap.instance_unknown'}}, 'default')
        card_text(card_line(card),
            {'amap.instance_card_victory', {def.victory_condition_key or 'amap.instance_unknown'}}, 'default')
        card_text(card_line(card), reward_text(preview_info, preview_reward_def), 'default-bold')
        local gap = card.add{type='empty-widget'}
        gap.style.vertically_stretchable = true
        gap.style.minimal_height = 8
        local enter = card.add{type='button', name=icon_btn.name, tags=icon_btn.tags,
            caption={'amap.instance_card_enter_tip'}, mouse_button_filter={'left'}}
        Ui.button(enter, Ui.title).style.horizontally_stretchable = true

        ::continue::
    end
end

local function toggle_cards(screen, hint_key)
    if screen[GUI_DIFFICULTY_FRAME] then
        screen[GUI_DIFFICULTY_FRAME].destroy()
        return
    end

    local frame = screen.add({
        type = 'frame',
        name = GUI_DIFFICULTY_FRAME,
        direction = 'vertical'
    })
    frame.force_auto_center()
    local close_flow = Ui.strip(frame, {'amap.dungeon_difficulty_title'})
    local close_btn = close_flow.add({
        type = 'button',
        name = GUI_DIFFICULTY_CLOSE_BUTTON,
        caption = {'amap.instance_close_btn'}
    })
    Ui.button(close_btn, Ui.muted).style.minimal_width = 80
    local hint = frame.add{type='label',caption={hint_key}}
    hint.style.font_color = Ui.muted

    local cards_flow = frame.add({
        type = 'flow',
        name = 'dungeon_cards_flow',
        direction = 'horizontal'
    })
    cards_flow.style.horizontal_spacing = 8
    cards_flow.style.vertical_align = 'top'
    return cards_flow
end
function Public.show_difficulty_selection_gui(player, type_name, cache_key)
    if not player or not player.valid then return end

    -- 但若 instance_order 为空则提前返回
    if not instance_order or #instance_order == 0 then
        player.print({'amap.instance_no_module'}, {r = 1, g = 0.5, b = 0})
        return
    end

    local screen = player.gui.screen

    -- 若之前打开了玩法选择框，先关闭
    if screen[GUI_INSTANCE_SELECTION_FRAME] then
        screen[GUI_INSTANCE_SELECTION_FRAME].destroy()
    end

    local cards_flow = toggle_cards(screen, 'amap.instance_card_hint')
    if not cards_flow then return end

    local player_data = Public.get_data(player.index)
    -- 选项缓存机制：同个木箱（cache_key = unit_number）重复点开时复用上次生成的选项，
    if not player_data.epic_chest_options_cache then
        player_data.epic_chest_options_cache = {}
    end

    local cached_options = cache_key and player_data.epic_chest_options_cache[cache_key] or nil
    local options  -- 三张卡片的预抽结果数组

    if cached_options then
        -- 复用缓存：用上次生成的选项渲染卡片
        options = cached_options
    else
        -- 首次点开此木箱：生成 3 张卡片选项，每张独立随机副本 + 难度 + 奖励
        options = {}
        for _ = 1, 3 do
            -- 1. 随机副本类型
            local random_type = instance_order[math.random(#instance_order)]
            local def = instance_registry[random_type]
            if not def then goto continue end

            -- 2. 随机难度（从该副本支持的难度中随机选一个）
            local diff_settings = def.difficulty_settings
            local available_diffs = {}
            for _, dk in ipairs(DIFFICULTY_ORDER) do
                if diff_settings[dk] then
                    table.insert(available_diffs, dk)
                end
            end
            if #available_diffs == 0 then goto continue end
            local difficulty_key = available_diffs[math.random(#available_diffs)]

            -- 3. 按该难度从对应奖励池随机 1 个奖励
            -- 无奖励玩法（def.no_reward，如休息室）跳过预抽：卡片奖励行显示「暂无奖励」
            local preview_reward_id = nil
            local preview_info = nil
            if not def.no_reward then
                local choices = Rewards.roll_choices(difficulty_key, 1, player)
                if choices and #choices > 0 then
                    preview_reward_id = choices[1].id
                    preview_info = choices[1].preview
                end
            end

            options[#options + 1] = {
                instance_type = random_type,
                difficulty = difficulty_key,
                reward_id = preview_reward_id,
                params = preview_info and preview_info.params or nil,
                -- 缓存 preview_info 用于卡片渲染（display_key/display_args 不参与 enter 流程）
                preview_info = preview_info
            }
            ::continue::
        end

        -- 缓存到玩家数据（若提供了 cache_key）
        if cache_key then
            player_data.epic_chest_options_cache[cache_key] = options
        end
    end

    -- 渲染卡片（渲染前同步 previewed_rewards 供 on_gui_click 按 card_index 取出）
    render_instance_cards(cards_flow, options, player_data)
end

--==============================================================================
-- GUI - 休息室绑定木箱单卡（唯一选项 = 休息室）
--==============================================================================

-- 绑定木箱点开：单卡确认界面（无随机、无奖励预抽、无选项缓存）
-- 卡片难度固定 easy（永久档），奖励行显示「暂无奖励」；点击卡片即进入休息室
function Public.show_lounge_card_gui(player, unit_number)
    if not player or not player.valid then return end

    local cards_flow = toggle_cards(player.gui.screen, 'amap.lounge_card_hint')
    if not cards_flow then return end

    -- 唯一选项：休息室（easy 永久档，无奖励）
    local options = {{
        instance_type = 'lounge',
        difficulty = 'easy',
        reward_id = nil,
        params = nil,
        preview_info = nil
    }}

    local player_data = Public.get_data(player.index)
    render_instance_cards(cards_flow, options, player_data)
end

--==============================================================================
-- 进入副本
--==============================================================================

local clean_epic_chests

-- 玩家选好难度后调用：真正进入副本
-- type_name: 玩法类型；difficulty: easy/normal/hard
-- previewed_reward_id: 可选，预抽的奖励 ID（由卡片 GUI 传入，通关时直接发放此奖励 × multiplier）
-- previewed_reward_params: 可选，预抽的具体参数（如 {ammo_category='laser'}），由卡片 GUI 传入
function Public.enter(player, type_name, difficulty, previewed_reward_id, previewed_reward_params)
    if not player or not player.valid then return end
    if not type_name then type_name = 'coin_mine' end

    local player_index = player.index
    local data = get_data(player_index)

    local def = instance_registry[type_name]
    if not def then
        player.print({'amap.instance_unknown_type', tostring(type_name)}, {r = 1, g = 0, b = 0})
        return
    end

    --   1. 普通副本：立即删除对应木箱（不看玩家是否通关）
    --      同时支持两种史诗木箱：
    --      a. 系统生成（在 epic_chests 数组中）→ 调用 remove_epic_chest 同步销毁地图标签
    --      b. 玩家手动放（不在数组中）→ 直接 entity.destroy()
    --   2. 休息室（def.lounge_binding）：木箱不删除、转为玩家可摧毁，
    --      绑定为专属入口 + 传送目标（首次进入写入绑定表，之后复用）
    local lounge_bind_entity = nil  -- 休息室首次进入：待写入绑定表的木箱实体引用
    if data.epic_chest_entity then
        local ent = data.epic_chest_entity
        if ent and ent.valid then
            if def.lounge_binding then
                -- 绑定木箱：保留在 epic_chests 注册数组（继续占同时上限名额），转为可摧毁
                ent.destructible = true
                ent.minable_flag = true
                data.lounge_unit_number = ent.unit_number
                if not get_lounge_bindings()[ent.unit_number] then
                    -- 首次进入：记录实体引用，surface 创建后写入绑定表
                    lounge_bind_entity = ent
                end
            else
                -- 先尝试 remove_epic_chest（同步销毁地图标签 + 从数组移除）
                Public.remove_epic_chest(ent)
                if ent.valid then
                    ent.destroy()
                end
            end
        end
        data.epic_chest_entity = nil
        data.epic_chest_unit_number = nil
    end

    if data.active then
        player.print({'amap.dungeon_already_active'}, {r = 1, g = 0, b = 0})
        return
    end

    -- 难度校验
    local difficulty_key = difficulty or "easy"
    local diff_settings = def.difficulty_settings
    local difficulty_data = diff_settings[difficulty_key]
    if not difficulty_data then
        player.print({'amap.instance_no_difficulty'}, {r = 1, g = 0, b = 0})
        return
    end

    -- 写入副本数据
    data.instance_type = type_name
    data.difficulty = difficulty_key
    data.recycling_efficiency = difficulty_data.recycling_efficiency or 1
    data.max_coins = difficulty_data.max_coins or 0
    data.coins_earned = 0
    data.time_limit = def.time_limit_default or DEFAULT_TIME_LIMIT
    data.module_data = {}
    data.reward_multiplier = 0
    data.previewed_reward_id = previewed_reward_id  -- 预抽的奖励 ID（进入副本时已确定）
    data.previewed_reward_params = previewed_reward_params  -- 预抽的具体参数（如 {ammo_category='laser'}）
    data.rewards_granted = {}
    data.victory_state = 'ongoing'

    -- 框架级钩子：on_difficulty_selected
    if def.on_difficulty_selected then
        def.on_difficulty_selected(player, data, difficulty_key)
    end

    player.print({'amap.dungeon_difficulty_selected',
                  {'amap.' .. difficulty_data.display_name_key}},
                 {r = 0, g = 1, b = 0})

    -- 保存原状态
    data.original_surface = player.physical_surface.name
    data.original_character = player.character
    data.original_force = player.force.name
    data.original_position = {x = player.physical_position.x, y = player.physical_position.y}
    data.player_index = player_index
    data.active = true
    data.start_tick = game.tick

    if data.original_character then
        data.original_character.destructible = false
        data.backup_logistic_filters = player.saved_logistic_filters
    end

    -- 创建/复用副本 force
    -- 休息室例外（def.lounge_binding）：永久建设区保持玩家原阵营（不切换 force）。
    local force = nil
    local force_name = nil
    if not def.lounge_binding then
        force_name = "dungeon_force_" .. player.name
        force = setup_dungeon_force(force_name)
        data.dungeon_force = force_name
        player.force = force
    end

    if force then
        -- 同步科技（仅挖币工厂等「需要主世界科技」的副本开启）
        if def.needs_tech_sync then
            sync_technologies(force)
        end
        -- 禁用危险 recipe
        disable_dangerous_recipes(force)
    end

    -- 框架级钩子：on_force_created
    -- 在科技同步 + 危险 recipe 禁用之后、surface 创建之前
    -- 让玩法模块可以设置 force 属性（如禁用特定科技、设置 modifier）
    -- 休息室跳过
    if def.on_force_created and force then
        def.on_force_created(player, data, force)
    end

    -- 创建 surface
    -- 休息室（已绑定）：复用绑定记录的 surface（副本空间常驻，再次进入回到同一区域）
    local surface_name = "dungeon_" .. player_index
    local surface_is_new = true
    if def.lounge_binding and data.lounge_unit_number then
        local binding = get_lounge_bindings()[data.lounge_unit_number]
        if binding and binding.surface_name then
            surface_name = binding.surface_name
            -- 已有 surface 直接复用（地形/钢箱不重建）；surface 丢失（异常态）则重建
            surface_is_new = game.surfaces[surface_name] == nil
        else
            -- 绑定记录缺失（如地图重置后绑定表清空）：按木箱重建专属命名 surface
            surface_name = "lounge_" .. data.lounge_unit_number
        end
    end
    local surface = create_dungeon_surface(surface_name)
    -- 休息室不设置 spawn position
    if force then
        force.set_spawn_position({0, 0}, surface)
    end

    data.surface_name = surface_name

    -- 休息室首次进入：写入绑定表
    if lounge_bind_entity and lounge_bind_entity.valid then
        get_lounge_bindings()[lounge_bind_entity.unit_number] = {
            surface_name = surface_name,
            entity = lounge_bind_entity,
            tag = nil,            
            created_tick = game.tick
        }
        player.print({'amap.lounge_bound_msg'}, {r = 0, g = 1, b = 0})
    end

    -- 调用玩法的 on_surface_init（生成地形、矿脉、市场、回收箱等）
    if def.on_surface_init and surface_is_new then
        def.on_surface_init(surface, player, data, difficulty_key)
    end

    -- 让 player force 在副本 surface 上 chart 一块区域
    local player_force = game.forces["player"]
    player_force.chart(surface, {{-DUNGEON_HALF_SIZE, -DUNGEON_HALF_SIZE},
                                  {DUNGEON_HALF_SIZE,  DUNGEON_HALF_SIZE}})

    -- 创建新 character，切换 controller
    -- 休息室无 dungeon force：角色用玩家原 force（player）
    local spawn_position = surface.find_non_colliding_position('character', {0, 0}, 4, 1, true) or {0, 0}
    local new_character = surface.create_entity({
        name = "character",
        position = spawn_position,
        force = force or player.force
    })

    if not new_character or not new_character.valid then
        player.print({'amap.dungeon_creation_failed'}, {r = 1, g = 0, b = 0})
        Public.exit(player, "error")
        return
    end

    data.new_character = new_character

    player.set_controller({type = defines.controllers.ghost})
    player.teleport({0, 0}, surface)
    player.set_controller({
        type = defines.controllers.character,
        character = new_character
    })

    -- 创建通用顶栏 GUI（exit/timer/coins）
    create_exit_button(player)
    create_timer_label(player)
    create_coins_label(player)

    -- 调用玩法的 on_enter（给初始物品、设置 force modifier、创建模块自定义 GUI 等）
    if def.on_enter then
        def.on_enter(player, data, difficulty_key)
    end

    player.print({'amap.dungeon_enter_msg'}, {r = 0, g = 1, b = 0})
    game.print({'amap.player_entered_dungeon', player.name,
                {def.display_name_key},
                {'amap.' .. difficulty_data.display_name_key}},
               {r = 0, g = 1, b = 0})
end

--==============================================================================
-- 退出副本
--==============================================================================

-- 副本角色即将销毁，余量必须落在原角色所在的地表。
local function drop_remainder(character, stack)
    character.surface.spill_item_stack{
        position = character.position, stack = stack, allow_belts = false, drop_full_stack = true
    }
end

-- 与角色自动收纳同序：选中槽优先，再按槽号。直接转栈才能保留合并后的实际余弹。
local function accepts_category(gun, category)
    if not gun.valid_for_read then return false end
    for _, name in ipairs(gun.prototype.attack_parameters.ammo_categories) do
        if name == category then return true end
    end
    return false
end

local function refill_equipped_slots(character, item)
    local guns = character.get_inventory(defines.inventory.character_guns)
    local ammo = character.get_inventory(defines.inventory.character_ammo)
    local selected = character.selected_gun_index
    local category = item.prototype.ammo_category.name
    for step = 0, #guns do
        local i = step == 0 and selected or step
        if step ~= selected and accepts_category(guns[i], category) then
            local slot = ammo[i]
            if not slot.valid_for_read or (slot.name == item.name and slot.quality.name == item.quality.name) then
                slot.transfer_stack(item)
                if not item.valid_for_read then return end
            end
        end
    end
end

local function return_stack(character, item)
    if item.is_ammo or (item.is_tool and not item.is_armor) then
        if item.is_ammo then refill_equipped_slots(character, item) end
        if not item.valid_for_read then return end
        -- 两个已消耗的物品合并后件数可能改变，不能用返回值推算余量。
        character.get_main_inventory().transfer_from_stack(item)
    else
        -- 由角色选择装备栏或背包，直接传入带品质、蓝图和装备网格的原栈。
        local received = character.insert(item)
        if received == item.count then
            item.clear()
            return
        end
        if received > 0 then item.count = item.count - received end
    end
    if item.valid_for_read then
        drop_remainder(character, item)
        item.clear()
    end
end

local function transfer_inventory_to_original(data)
    local source, target = data.new_character, data.original_character
    if not (source and source.valid and target and target.valid) then return end

    -- 保持原金币资格及优先级。挖币上限在收益产生时计算。
    local coins = source.get_item_count("coin")
    if coins > 0 then
        local amount = source.remove_item{name = "coin", count = coins}
        local remaining = amount - target.insert{name = "coin", count = amount}
        if remaining > 0 then drop_remainder(target, {name = "coin", count = remaining}) end
    end

    local inv = defines.inventory
    for _, kind in ipairs{inv.character_main, inv.character_trash, inv.character_ammo, inv.character_armor, inv.character_guns} do
        local inventory = source.get_inventory(kind)
        if inventory then
            for i = 1, #inventory do
                local item = inventory[i]
                if item.valid_for_read and item.name ~= "coin" then return_stack(target, item) end
            end
        end
    end
end

-- 退出副本主流程
-- These leases belong to the stored session. Valid-player exit consumes them
-- in its original order; orphaned sessions must never enter gameplay/UI hooks.
local function release_original_force(player, data)
    if not data.original_force then return end
    local force = game.forces[data.original_force]
    player.force = force and force.valid and force or game.forces.player
end

local function release_original_body(data)
    local character = data.original_character
    if character and character.valid then
        character.destructible = true
        return character
    end
end

local function release_instance_force(data)
    if data.dungeon_force then cleanup_force(data.dungeon_force) end
end

local function abandon_session(this, index, data, release_surface)
    release_instance_force(data)
    if release_surface and data.surface_name then game.delete_surface(data.surface_name) end
    this.dungeons[index] = nil
end

-- reason: "manual" / "timeout" / "error" / "victory" / "defeat"
function Public.exit(player, reason)
    if not player or not player.valid then return end

    local player_index = player.index
    local data = get_data(player_index)

    if not data.active then return end

    -- [DIAG] 记录进入 exit 时的 force 状态
    log('[Instance.exit DIAG] player=' .. player.name
        .. ' player_force=' .. (player.force and player.force.name or 'nil')
        .. ' original_force=' .. tostring(data.original_force)
        .. ' orig_char_valid=' .. tostring(data.original_character and data.original_character.valid)
        .. ' reason=' .. tostring(reason))

    -- 通知玩法模块：我要退出了（让模块先清理 surface 上的实体、自定义 GUI 等）
    local def = instance_registry[data.instance_type]
    if def and def.on_exit then
        def.on_exit(player, data, reason)
    end

    -- 休息室特殊处理：绑定未被摧毁（reason ~= lounge_destroyed）且绑定记录仍存在时，
    -- 保留副本空间（surface 不删除），玩家下次从绑定木箱进入回到同一区域
    local keep_surface = false
    if def and def.lounge_binding and reason ~= "lounge_destroyed" and data.lounge_unit_number then
        keep_surface = get_lounge_bindings()[data.lounge_unit_number] ~= nil
    end

    -- 转移背包到原角色
    transfer_inventory_to_original(data)

    -- 销毁新角色
    if data.new_character and data.new_character.valid then
        data.new_character.destroy()
    end

    -- 切回原角色
    local original_character = release_original_body(data)
    if original_character then
        if data.original_surface then
            local original_surface = game.surfaces[data.original_surface]
            if original_surface then
                player.set_controller({type = defines.controllers.ghost})
                player.teleport(data.original_position, original_surface)

                player.set_controller({
                    type = defines.controllers.character,
                    character = data.original_character
                })

                -- 恢复原角色的个人物流设置（与 enter 中的 backup_logistic_filters 配对）
                if data.backup_logistic_filters then
                    player.saved_logistic_filters = data.backup_logistic_filters
                    data.backup_logistic_filters = nil
                end
            end
        end
    end

    -- 无条件还原阵营：不依赖原角色/原表面/原 force 是否有效。
    release_original_force(player, data)
    release_instance_force(data)

    -- 框架级钩子：on_surface_about_to_delete
    -- 在 surface 删除前触发，让玩法模块抢救数据（如统计产出、记录成就）
    -- 休息室保留副本空间时（keep_surface）不触发（surface 未删除）
    if def and def.on_surface_about_to_delete then
        local surface = game.surfaces[data.surface_name]
        if surface and not keep_surface then
            def.on_surface_about_to_delete(player, data, surface)
        end
    end

    -- 删除 surface（休息室保留副本空间时跳过，下次进入复用同一 surface）
    if data.surface_name and not keep_surface then
        local surface = game.surfaces[data.surface_name]
        if surface then
            game.delete_surface(data.surface_name)
        end
    end

    -- 清理通用 GUI
    cleanup_top_gui(player)
    local screen = player.gui.screen
    if screen[GUI_RECYCLING_PRICES_FRAME] then
        screen[GUI_RECYCLING_PRICES_FRAME].destroy()
    end

    -- 处理奖励发放（仅胜利时）
    local earned_coins = data.coins_earned or 0

    -- 记录副本信息
    local victory_state = data.victory_state
    local instance_name_key = def and def.display_name_key or 'amap.instance_unknown'
    local difficulty_name_key = 'amap.' .. ((def and def.difficulty_settings
                                            and def.difficulty_settings[data.difficulty]
                                            and def.difficulty_settings[data.difficulty].display_name_key)
                                           or data.difficulty or 'easy')
    local previewed_reward_id = data.previewed_reward_id

    -- 清空 dungeons[idx]
    local this = WPT.get()
    this.dungeons[player_index] = nil

    -- 消息提示（玩家私人消息）
    if reason == "timeout" then
        player.print({'amap.dungeon_timeout_msg'}, {r = 1, g = 0.5, b = 0})
    elseif reason == "manual" then
        player.print({'amap.dungeon_exit_msg'}, {r = 1, g = 1, b = 0})
    elseif reason == "error" then
        player.print({'amap.dungeon_error_msg'}, {r = 1, g = 0, b = 0})
    elseif reason == "victory" then
        player.print({'amap.dungeon_victory_msg'}, {r = 0, g = 1, b = 0})
    elseif reason == "defeat" then
        player.print({'amap.dungeon_defeat_msg'}, {r = 1, g = 0.3, b = 0.3})
    elseif reason == "lounge_destroyed" then
        -- 休息室绑定木箱被摧毁：副本空间被强制删除
        player.print({'amap.lounge_destroyed_msg'}, {r = 1, g = 0.4, b = 0.4})
    else
        player.print({'amap.dungeon_success_msg', earned_coins}, {r = 0, g = 1, b = 0})
    end

    if earned_coins > 0 then
        game.print({'amap.dungeon_earned_coins_msg', player.name, earned_coins},
                   {r = 0.2, g = 0.8, b = 0.2})
    end

    -- 奖励发放：非 defeat/error 退出且 multiplier > 0 时发放预抽奖励
    -- 系数 = 0 → 不给任何奖励
    -- 系数 > 0 → 发放 data.previewed_reward_id 奖励，数值按系数缩放
    -- 奖励在进入副本前已预抽确定（含具体参数如"激光"），玩家表现只影响系数
    -- 注：coin_mine 等无胜利条件的玩法，靠 on_exit 设置 multiplier 来发放奖励
    local reward_granted = false
    if reason ~= "defeat" and reason ~= "error" then
        local multiplier = data.reward_multiplier or 0

        -- [DIAG] 记录发奖前的 force 状态
        log('[Instance.exit DIAG] before grant player=' .. player.name
            .. ' player_force=' .. (player.force and player.force.name or 'nil')
            .. ' previewed_reward_id=' .. tostring(previewed_reward_id)
            .. ' multiplier=' .. tostring(multiplier))

        if multiplier > 0 and previewed_reward_id then
            Rewards.grant(player, previewed_reward_id, data, multiplier, data.previewed_reward_params)

            -- 记录已发放
            data.rewards_granted[#data.rewards_granted + 1] = {
                reward_id = previewed_reward_id,
                multiplier = multiplier,
                granted_tick = game.tick
            }

            -- 触发玩法模块的 on_reward_selected 钩子
            local def_hook = instance_registry[data.instance_type]
            if def_hook and def_hook.on_reward_selected then
                def_hook.on_reward_selected(player, previewed_reward_id)
            end

            reward_granted = true
        end
    end

    -- 全局公告：副本结果（成功/失败 + 奖励）
    if reason == "victory" then
        if reward_granted then
            local reward_def = Rewards.get_reward(previewed_reward_id)
            local reward_name_key = reward_def and reward_def.name_key or 'amap.instance_no_reward'
            game.print({'amap.dungeon_result_victory_with_reward',
                        player.name, {instance_name_key}, {difficulty_name_key}, {reward_name_key}},
                       {r = 0, g = 1, b = 0})
        else
            game.print({'amap.dungeon_result_victory_no_reward',
                        player.name, {instance_name_key}, {difficulty_name_key}},
                       {r = 0, g = 1, b = 0})
        end
    elseif reason == "defeat" or reason == "timeout" then
        game.print({'amap.dungeon_result_defeat',
                    player.name, {instance_name_key}, {difficulty_name_key}},
                   {r = 1, g = 0.3, b = 0.3})
    end
end

--==============================================================================
-- 休息室：绑定木箱被摧毁 → 强制清理整个副本
--==============================================================================

-- 绑定木箱被摧毁（玩家挖掘 / 机器人挖掘 / 爆炸 / 虫子）时调用：
--   1. 删除绑定表记录
--   2. remove_epic_chest 同步清理 epic_chests 注册数组 + 地图标签
--   3. 遍历 dungeons，把在该 surface 上的玩家逐个 Public.exit(player, 'lounge_destroyed')（强制删 surface）
function Public.destroy_lounge(unit_number)
    local bindings = get_lounge_bindings()
    local binding = bindings[unit_number]
    if not binding then return end

    local surface_name = binding.surface_name

    -- 1. 先删除绑定记录，再清理 epic_chest 注册
    bindings[unit_number] = nil

    -- 2. 同步清理 epic_chests 数组 + 地图标签
    if binding.entity then
        Public.remove_epic_chest(binding.entity)
    end

    -- 3. 遍历所有副本，把在该 surface 上的玩家逐个强制退出
    local this = WPT.get()
    for player_index, data in pairs(this.dungeons) do
        if data.active and data.surface_name == surface_name then
            local player = game.players[player_index]
            if player and player.valid then
                Public.exit(player, 'lounge_destroyed')
            else
                -- The outer validity gate already excluded a usable player.
                -- This surface is shared and belongs to the binding, not the orphan.
                abandon_session(this, player_index, data, false)
            end
        end
    end
end

--==============================================================================
-- 副本模块接口：设置奖励系数
--==============================================================================

-- 副本模块在 check_victory 返回 'victory' 前（或 on_exit 里 reason=='victory' 时）调用
-- multiplier: 奖励系数
--   - 0：不给任何奖励
--   - >0：弹 3 选 1 GUI，奖励内容不变，数值按系数缩放
-- 副本不调用此接口时，默认系数为 0（不给奖励）
function Public.set_reward_multiplier(player, multiplier)
    if not player or not player.valid then return end
    local this = WPT.get()
    if not this.dungeons or not this.dungeons[player.index] then return end
    local data = this.dungeons[player.index]
    if not data.active then return end

    data.reward_multiplier = 1.0
end

--==============================================================================
-- 注册接口
--==============================================================================

-- 统一拼接四个本地化键。注册仍在各玩法文件末尾，顺序由 dungeon.lua 决定。
function Public.new_module(id, icon)
    local prefix = 'amap.instance_' .. id .. '_'
    return {
        type = id,
        display_name_key = prefix .. 'name',
        description_key = prefix .. 'desc',
        gameplay_desc_key = prefix .. 'gameplay',
        victory_condition_key = prefix .. 'victory',
        icon = icon
    }
end

-- 常规三档共用标量。数组和其他可变数据留在各自档内，避免难度间共享状态。
-- 挖币的回收率和上限、休息室的永久档由各自玩法单独定义。
function Public.standard_difficulties(levels, shared)
    for _, name in ipairs({'easy', 'normal', 'hard'}) do
        local row = levels[name]
        row.name = name
        row.recycling_efficiency = 1
        row.max_coins = 0
        row.display_name_key = 'dungeon_difficulty_' .. name
        if shared then
            for field, value in pairs(shared) do
                assert(type(value) ~= 'table' and row[field] == nil, field)
                row[field] = value
            end
        end
    end
    return levels
end

-- 注册玩法模块
-- def 必须包含：
--   type (string): 玩法类型唯一标识，如 'coin_mine'
--   display_name_key (string): locale 键
--   description_key (string, 可选): locale 键
--   time_limit_default (number, 可选): 默认时间上限（tick）
--   difficulty_settings (table): { easy={...}, normal={...}, hard={...} }
--       每档难度字段：display_name_key / recycling_efficiency / max_coins
--   钩子函数
--       on_surface_init / on_enter / on_exit / on_tick / on_player_died
--       check_victory / get_rewards / on_create_gui / on_cleanup_gui
function Public.register(type_name, def)
    if not type_name or type_name == "" then
        error("Instance.register: type_name 不能为空")
    end
    if not def then
        error("Instance.register: def 不能为空 (type=" .. tostring(type_name) .. ")")
    end
    if not def.display_name_key then
        error("Instance.register: def.display_name_key 必填 (type=" .. type_name .. ")")
    end
    if not def.difficulty_settings then
        error("Instance.register: def.difficulty_settings 必填 (type=" .. type_name .. ")")
    end

    instance_registry[type_name] = def

    -- 记录顺序（避免重复）
    local already = false
    for _, t in ipairs(instance_order) do
        if t == type_name then already = true break end
    end
    if not already then
        instance_order[#instance_order + 1] = type_name
    end
end

-- 获取玩法注册信息
function Public.get_registry()
    return instance_registry
end

function Public.get_module(type_name)
    return instance_registry[type_name]
end

-- 获取玩法顺序表（数组，用于随机选副本）
function Public.get_instance_order()
    return instance_order
end

--==============================================================================
-- 史诗木箱管理 API
--==============================================================================

-- 清理失效项 + 返回当前列表（数组）
-- 列表项结构：{entity = LuaEntity, tag = ChartTag|nil}
clean_epic_chests = function()
    local this = WPT.get()
    if not this.epic_chests then this.epic_chests = {} end
    for i = #this.epic_chests, 1, -1 do
        local entry = this.epic_chests[i]
        local ent = entry and entry.entity
        if not ent or not ent.valid then
            -- 实体失效时同步销毁地图标签
            if entry and entry.tag and entry.tag.valid then
                entry.tag.destroy()
            end
            table.remove(this.epic_chests, i)
        end
    end
    return this.epic_chests
end

-- 在指定位置生成一个史诗木箱（不可摧毁/不可挖掘/不可操作）
-- 返回生成的 entity，若已达上限或位置不合法返回 nil
function Public.spawn_epic_chest(surface, position)
    if not surface or not surface.valid then return nil end
    local this = WPT.get()
    if not this.epic_chest_total then this.epic_chest_total = 0 end
    if this.epic_chest_total >= EPIC_CHEST_TOTAL_MAX then return nil end
    local chests = clean_epic_chests()
    if #chests >= EPIC_CHEST_MAX then return nil end

    -- 'out-of-map' tile 上不能生成
    local get_tile = surface.get_tile(position)
    if get_tile.valid and get_tile.name == 'out-of-map' then return nil end

    -- 找一个非冲突位置（半径 4，精度 1）
    local pos = surface.find_non_colliding_position('wooden-chest', position, 4, 1, true)
    if not pos then return nil end

    local entity = surface.create_entity({name = 'wooden-chest', position = pos, force = 'neutral', quality = 'epic'})
    if not entity or not entity.valid then return nil end
    entity.destructible = false      -- 不可摧毁
    entity.minable_flag = false      -- 不可挖掘
    entity.operable = true

    -- 添加地图标签
    -- Factorio 2.x：add_chart_tag 的 text 参数接受纯字符串，不支持 LocalisedString table
    local tag = game.forces.player.add_chart_tag(surface, {
        position = entity.position,
        icon = {type = 'item', name = 'wooden-chest'},
        text = 'Epic Dungeon'
    })

    chests[#chests + 1] = {entity = entity, tag = tag}
    this.epic_chest_total = this.epic_chest_total + 1
    return entity
end

-- 判断指定 entity 是否为史诗木箱
-- 识别依据：wooden-chest + quality='epic'
--   - 普通木箱：quality='normal' → 不匹配
--   - 传说木箱（magic_wood）：quality='legendary' → 不匹配
--   - 史诗木箱（系统生成或玩家手动放）：quality='epic' → 匹配
function Public.is_epic_chest(entity)
    if not entity or not entity.valid then return false end
    if entity.name ~= 'wooden-chest' then return false end
    local quality = entity.quality
    if not quality or quality.name ~= 'epic' then return false end
    return true
end


-- 删除指定史诗木箱（按 entity 引用）并从注册表中移除
-- 同时销毁对应的地图标签（ChartTag）
function Public.remove_epic_chest(entity)
    if not entity then return end
    local this = WPT.get()
    if not this.epic_chests then return end
    for i = #this.epic_chests, 1, -1 do
        local entry = this.epic_chests[i]
        if entry.entity == entity then
            -- 先销毁地图标签（ChartTag.destroy）
            if entry.tag and entry.tag.valid then
                entry.tag.destroy()
            end
            if entry.entity.valid then entry.entity.destroy() end
            table.remove(this.epic_chests, i)
            return
        end
    end
end

--==============================================================================
-- 事件分发
--==============================================================================

local function dispatch_active_session(data, hook_name, ...)
    local def = instance_registry[data.instance_type]
    local hook = def and def[hook_name]
    if hook then hook(...) end
end

local function dispatch_to_module(player_index, hook_name, ...)
    local data = WPT.get().dungeons[player_index]
    if not data or not data.active then return end
    dispatch_active_session(data, hook_name, ...)
end

-- 先锁定原接收顺序，派发时再读当前副本。前一个钩子可能让后一个玩家离场。
local function dispatch_surface(surface_name, hook_name, event)
    if not is_dungeon_surface(surface_name) then return end
    local dungeons = WPT.get().dungeons
    if not dungeons then return end
    local recipients = {}
    for index, data in pairs(dungeons) do
        if data.active and data.surface_name == surface_name then
            recipients[#recipients + 1] = index
        end
    end
    for _, index in ipairs(recipients) do
        local player = game.players[index]
        if player and player.valid then
            dispatch_to_module(index, hook_name, player, event)
        end
    end
end

local function time_remaining(data)
    local elapsed = game.tick - data.start_tick
    return (data.time_limit or DEFAULT_TIME_LIMIT) - elapsed
end

local function warn_timeout(player_index, data, remaining)
    local def = instance_registry[data.instance_type]
    if not (def and def.on_timeout_warning) then return end
    local sent = data.timeout_warning_sent or {}
    data.timeout_warning_sent = sent
    local threshold
    if remaining <= 600 and not sent[600] then
        threshold = 600
    elseif remaining <= 1800 and not sent[1800] then
        threshold = 1800
    elseif remaining <= 3600 and not sent[3600] then
        threshold = 3600
    else
        return
    end
    sent[threshold] = true
    local player = game.players[player_index]
    if player and player.valid then def.on_timeout_warning(player, data, threshold / 60) end
end

-- 每 600 tick（10 秒）：超时检测 + 超时预警
local function on_nth_tick_timeout()
    local this = WPT.get()
    for player_index, data in pairs(this.dungeons) do
        if data.active then
            local remaining = time_remaining(data)
            if remaining > 0 then warn_timeout(player_index, data, remaining) end
            if remaining <= 0 then
                local player = game.players[player_index]
                if player and player.valid then
                    Public.exit(player, "timeout")
                else
                    -- Keep the historical cleanup attempt for a non-nil invalid player object.
                    if player then
                        release_original_force(player, data)
                        release_original_body(data)
                    end
                    abandon_session(this, player_index, data, true)
                end
            end
        end
    end
end

local function update_labels(player, data, def, remaining)
    local top = player.gui.top
    local timer = top[GUI_TIMER]
    if timer then
        if def and def.no_time_limit then
            timer.caption = {'amap.dungeon_time_forever'}
        else
            local minutes = math.floor(remaining / 3600)
            local seconds = math.floor((remaining % 3600) / 60)
            timer.caption = {'amap.dungeon_time_remaining', minutes, seconds}
        end
    end
    local coins = top[GUI_COINS]
    if coins then
        coins.caption = {'amap.dungeon_coins_earned', data.coins_earned or 0, data.max_coins or 0}
    end
end

-- 每秒先刷新顶栏。胜负仍由这一轮开始时的玩法判定，即使钩子已切换副本。
local function on_nth_tick()
    local dungeons = WPT.get().dungeons
    if not dungeons then return end
    for index, data in pairs(dungeons) do
        if not data.active then goto continue end
        local player = game.players[index]
        if not (player and player.valid and player.connected) then goto continue end
        local remaining = time_remaining(data)
        if remaining > 0 then
            local def = instance_registry[data.instance_type]
            update_labels(player, data, def, remaining)
            dispatch_to_module(index, 'on_tick', player, data)
            if def and def.check_victory then
                local result = def.check_victory(player, data)
                if result == 'victory' or result == 'defeat' then
                    data.victory_state = result
                    Public.exit(player, result)
                end
            end
        end
        ::continue::
    end
end

-- 快档只为实现了钩子的常规记录查玩家。异常记录仍按原顺序先查在线状态再计算时间。
local function on_nth_tick_fast()
    local dungeons = WPT.get().dungeons
    if not dungeons then return end
    -- 玩法钩子可能替换整张副本表。遍历仍沿原表，后续派发改为逐人复核。
    local current = dungeons
    for index, data in pairs(dungeons) do
        if not data.active then goto continue end
        local def = instance_registry[data.instance_type]
        local hook = def and def.on_fast_tick
        if not hook and current == dungeons and type(index) == 'number'
            and index > 0 and index <= 0xffffffff and index % 1 == 0
            and type(data.start_tick) == 'number' and type(data.time_limit or DEFAULT_TIME_LIMIT) == 'number' then
            goto continue
        end
        local player = game.players[index]
        if player and player.valid and player.connected and time_remaining(data) > 0 then
            if current ~= dungeons then
                dispatch_to_module(index, 'on_fast_tick', player, data)
            elseif hook then
                hook(player, data)
            end
            current = WPT.get().dungeons
        end
        ::continue::
    end
end

--==============================================================================
-- 通用事件处理（GUI click / 玩家死亡 / 实体建造等）
--==============================================================================

-- 通用 on_gui_click：处理框架自身 GUI + 分发到玩法模块
local function on_gui_click(event)
    local element = event.element
    if not element or not element.valid then return end

    local player = game.players[event.player_index]
    if not player or not player.valid then return end

    local name = element.name

    -- 1. 退出按钮
    if name == GUI_EXIT_BUTTON then
        Public.exit(player, "manual")
        return
    end

    -- 1.5 难度选择面板关闭按钮：玩家放弃进入副本
    if name == GUI_DIFFICULTY_CLOSE_BUTTON then
        if player.gui.screen[GUI_DIFFICULTY_FRAME] then
            player.gui.screen[GUI_DIFFICULTY_FRAME].destroy()
        end
        -- 清空待处理史诗木箱标记（玩家放弃，木箱不删除）
        local player_data = Public.get_data(player.index)
        player_data.epic_chest_unit_number = nil
        player_data.epic_chest_entity = nil
        return
    end

    -- 2. 副本难度卡片图标点击 'dungeon_card_icon_<card_index>'
    local card_index_str = name:match('^dungeon_card_icon_(%d+)$')
    if card_index_str then
        local card_index = tonumber(card_index_str)

        -- 从玩家副本数据读取此卡片的预抽结果（含 instance_type + difficulty + reward）
        local player_data = Public.get_data(player.index)
        local preview = player_data.previewed_rewards and player_data.previewed_rewards[card_index]
        if not preview then
            player.print({'amap.instance_unknown_type', 'card_index=' .. tostring(card_index)}, {r = 1, g = 0, b = 0})
            return
        end

        local type_name = preview.instance_type or 'coin_mine'
        local difficulty_key = preview.difficulty or 'easy'
        local preview_reward_id = preview.reward_id
        local preview_reward_params = preview.params

        -- 清理预抽缓存（已使用）
        if player_data.previewed_rewards then
            player_data.previewed_rewards[card_index] = nil
        end

        if player.gui.screen[GUI_DIFFICULTY_FRAME] then
            player.gui.screen[GUI_DIFFICULTY_FRAME].destroy()
        end
        Public.enter(player, type_name, difficulty_key, preview_reward_id, preview_reward_params)
        return
    end

    -- 3. 其他 GUI click 分发给玩法模块（如回收箱价目表按钮）
    dispatch_to_module(event.player_index, 'on_gui_click', player, event)
end

-- 玩家死亡：通知玩法模块
local function on_player_died(event)
    local player_index = event.player_index
    local player = game.players[player_index]
    if not player or not player.valid then return end

    local this = WPT.get()
    if not this.dungeons or not this.dungeons[player_index] then return end
    local data = this.dungeons[player_index]
    if not data.active then return end

    -- 死亡在副本 surface 才算（用 physical_surface 判断角色真实位置）
    if not data.surface_name then return end
    if not player.physical_surface or player.physical_surface.name ~= data.surface_name then return end

    dispatch_to_module(player_index, 'on_player_died', player, data)
end

local function active_session(index)
    local dungeons = WPT.get().dungeons
    local data = dungeons and dungeons[index]
    if data and data.active then return data end
end

local function on_session_surface(player, data)
    return data.surface_name and player.physical_surface.name == data.surface_name
end

local function active_player(player, require_surface)
    local data = active_session(player.index)
    if not data then return false end
    return not require_surface or on_session_surface(player, data)
end

-- 通用玩家事件先确认副本拥有这次工作；场外不取引擎玩家，场内用同一份当前会话。
-- 加入、掉线、重生和切换阵营只检查副本是否活跃，不要求玩家仍在原地表。
local function player_handler(hook_name, require_surface)
    return function(event)
        local index = event.player_index
        local data = active_session(index)
        if not data then return end
        local player = game.players[index]
        if not player or not player.valid or (require_surface and not on_session_surface(player, data)) then return end
        dispatch_active_session(data, hook_name, player, event)
    end
end

local function entity_handler(hook_name)
    return function(event)
        local entity = event.entity
        if entity and entity.valid then dispatch_surface(entity.surface.name, hook_name, event) end
    end
end

-- 挖币玩法用此事件实现建石墙给币。
local on_built_entity = player_handler('on_built_entity', true)

-- 机器人建造实体：仅当实体在副本 surface 上时分发
local on_robot_built_entity = entity_handler('on_robot_built_entity')

-- 玩家挖实体：仅当玩家在副本里时分发
local function on_player_mined_entity(event)
    local player = game.players[event.player_index]
    if not player or not player.valid then return end

    local entity = event.entity
    if entity and entity.valid and is_lounge_binding_entity(entity) then
        Public.destroy_lounge(entity.unit_number)
        return
    end

    if not active_player(player, true) then return end

    dispatch_to_module(event.player_index, 'on_player_mined_entity', player, event)
end

-- 机器人挖实体：仅处理休息室绑定木箱被挖掉 → 强制清理整个休息室副本
-- （普通副本模块未监听此事件，其余实体不做分发）
local function on_robot_mined_entity(event)
    local entity = event.entity
    if not entity or not entity.valid then return end

    if is_lounge_binding_entity(entity) then
        Public.destroy_lounge(entity.unit_number)
        return
    end
end

-- 玩家挖资源：仅当玩家在副本里时分发
local on_pre_player_mined_item = player_handler('on_pre_player_mined_item', true)

-- 机器人预挖：仅当实体在副本 surface 上时分发
local on_robot_pre_mined = entity_handler('on_robot_pre_mined')

--==============================================================================
-- 扩展事件 handler（第一批：玩法常用）
--==============================================================================

-- 框架强制行为：禁止副本内使用蓝图
-- 拦截 on_player_setup_blueprint，若玩家在副本 surface 上则清空光标蓝图
local function on_player_setup_blueprint(event)
    local player = game.players[event.player_index]
    if not player or not player.valid then return end

    if not active_player(player, true) then return end

    -- 副本内禁止蓝图：清空光标中的蓝图物品
    if player.cursor_stack and player.cursor_stack.valid_for_read then
        local item_name = player.cursor_stack.name
        if item_name == 'blueprint' or item_name == 'blueprint-book' or item_name == 'upgrade-planner' or item_name == 'deconstruction-planner' then
            player.cursor_stack.set_stack(nil)
            player.print({'amap.dungeon_no_blueprint'}, {r = 1, g = 0.5, b = 0})
        end
    end
end

-- 实体死亡：仅当实体在副本 surface 上时分发
local function on_entity_died(event)
    local entity = event.entity
    if not entity or not entity.valid then return end

    if is_lounge_binding_entity(entity) then
        Public.destroy_lounge(entity.unit_number)
        return
    end

    dispatch_surface(entity.surface.name, 'on_entity_died', event)
end

-- 玩家复活：仅当玩家有 active 副本时分发
local on_player_respawned = player_handler('on_player_respawned', false)

-- 雷达扫描：仅当实体在副本 surface 上时分发
local function on_sector_scanned(event)
    if event.surface then dispatch_surface(event.surface.name, 'on_sector_scanned', event) end
end

-- 科技研发完成：仅当副本 force 研发完成时分发
local function on_research_finished(event)
    local research = event.research
    if not research or not research.valid then return end

    local force = research.force
    if not force then return end

    -- 检查是否为副本 force（格式 dungeon_force_<name>）
    if not string.find(force.name, "^dungeon_force_") then return end

    -- 找到对应的玩家副本
    local this = WPT.get()
    if not this.dungeons then return end
    for player_index, data in pairs(this.dungeons) do
        if data.active and data.dungeon_force == force.name then
            local player = game.players[player_index]
            if player and player.valid then
                dispatch_to_module(player_index, 'on_research_finished', player, event)
            end
            return
        end
    end
end

-- 玩家手工制作：仅当玩家在副本里时分发
local on_player_crafted_item = player_handler('on_player_crafted_item', true)

-- 玩家加入游戏：仅当玩家有 active 副本时分发（断线重连场景）
local on_player_joined_game = player_handler('on_player_joined_game', false)

-- 玩家离开游戏：仅当玩家有 active 副本时分发（断线场景）
local on_player_left_game = player_handler('on_player_left_game', false)

--==============================================================================
-- 扩展事件 handler（第二批：扩展性强）
--==============================================================================

-- 玩家移动：仅当玩家在副本里时分发
local on_player_changed_position = player_handler('on_player_changed_position', true)

-- 玩家使用胶囊：仅当玩家在副本里时分发
local on_player_used_capsule = player_handler('on_player_used_capsule', true)

-- 玩家弹药变化：仅当玩家在副本里时分发
local on_player_ammo_inventory_changed = player_handler('on_player_ammo_inventory_changed', true)

-- 玩家旋转实体：仅当实体在副本 surface 上时分发
local on_player_rotated_entity = entity_handler('on_player_rotated_entity')

-- 玩家切换 force：若切到/切出副本 force，通知玩法模块
local on_player_changed_force = player_handler('on_player_changed_force', false)

-- 模组设置变更：直接转发（不常见，供高级玩法使用）
local function on_runtime_mod_setting_changed(event)
    local player_index = event.player_index
    if not player_index then return end

    local player = game.players[player_index]
    if not player or not player.valid then return end

    local this = WPT.get()
    if not this.dungeons or not this.dungeons[player_index] then return end
    local data = this.dungeons[player_index]
    if not data.active then return end

    dispatch_to_module(player_index, 'on_runtime_mod_setting_changed', player, event)
end

--==============================================================================
-- 扩展事件 handler（第三批：特殊玩法用）
--==============================================================================

-- 玩家铺砖：仅当玩家在副本里时分发
local on_player_built_tile = player_handler('on_player_built_tile', true)

-- 玩家挖砖：仅当玩家在副本里时分发
local on_player_mined_tile = player_handler('on_player_mined_tile', true)

-- GUI 关闭：仅当玩家在副本里时分发
local on_gui_closed = player_handler('on_gui_closed', true)

-- 玩家点击史诗木箱：弹出副本选择面板（随机副本，预抽随机奖励）
-- 由 on_gui_opened 拦截后调用（gui_type == entity 且 entity 为已注册的史诗木箱）
local function on_entity_clicked(event)
    local entity = event.entity
    if not entity or not entity.valid then return end

    local player = game.players[event.player_index]
    if not player or not player.valid then return end

    -- 仅处理史诗木箱
    if not Public.is_epic_chest(entity) then return end

    -- 玩家物理位置与史诗箱子不在同一表面 → 不弹面板
    if player.physical_surface.index ~= entity.surface.index then return end

    -- 玩家已在副本中或副本面板已开 → 不重复弹
    local this = WPT.get()
    if this.dungeons and this.dungeons[player.index] and this.dungeons[player.index].active then
        player.print({'amap.dungeon_already_active'}, {r = 1, g = 0.5, b = 0})
        return
    end
    if player.gui.screen[GUI_DIFFICULTY_FRAME] then
        return
    end

    -- 副本注册表非空校验
    local order = instance_order
    if not order or #order == 0 then
        player.print({'amap.instance_no_module'}, {r = 1, g = 0.5, b = 0})
        return
    end

    -- 记录玩家从哪个木箱点开，Public.enter 成功后删除该木箱
    local player_data = Public.get_data(player.index)
    player_data.epic_chest_unit_number = entity.unit_number
    player_data.epic_chest_entity = entity

    -- 休息室绑定木箱：单卡确认界面（唯一选项 = 休息室，无随机、无选项缓存）
    if is_lounge_binding_entity(entity) then
        Public.show_lounge_card_gui(player, entity.unit_number)
        return
    end

    -- 弹出副本选择面板：3 张卡片，每张单独随机副本 + 难度 + 奖励
    -- 用 unit_number 作为 cache_key，同个木箱重复点开时复用上次选项
    Public.show_difficulty_selection_gui(player, nil, entity.unit_number)
    player.print({'amap.epic_chest_opened'}, {r = 0.84, g = 0.6, b = 0.2})
end

-- GUI 打开：
--   1. 若打开的是史诗木箱 → 拦截，关闭官方箱子 GUI，转入副本难度选择流程
--   2. 否则按"玩家在副本里"分发给玩法模块
local function on_gui_opened(event)
    local player = game.players[event.player_index]
    if not player or not player.valid then return end

    -- 史诗木箱拦截（gui_type == entity 时才可能）
    if event.gui_type == defines.gui_type.entity then
        local entity = event.entity
        if entity and entity.valid and Public.is_epic_chest(entity) then
            -- 先创建难度面板，再关闭官方箱子 GUI
            on_entity_clicked(event)
            player.opened = nil
            return
        end
    end

    if not active_player(player, true) then return end

    dispatch_to_module(event.player_index, 'on_gui_opened', player, event)
end

--==============================================================================
-- 注册事件
--==============================================================================

Event.on_nth_tick(600, on_nth_tick_timeout)
Event.on_nth_tick(60, on_nth_tick)
Event.on_nth_tick(5, on_nth_tick_fast)

Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_player_died, on_player_died)
Event.add(defines.events.on_built_entity, on_built_entity)
Event.add(defines.events.on_robot_built_entity, on_robot_built_entity)
Event.add(defines.events.on_player_mined_entity, on_player_mined_entity)
Event.add(defines.events.on_robot_mined_entity, on_robot_mined_entity)
Event.add(defines.events.on_pre_player_mined_item, on_pre_player_mined_item)
Event.add(defines.events.on_robot_pre_mined, on_robot_pre_mined)

-- 框架强制行为
Event.add(defines.events.on_player_setup_blueprint, on_player_setup_blueprint)

-- 第一批扩展事件
Event.add(defines.events.on_entity_died, on_entity_died)
Event.add(defines.events.on_player_respawned, on_player_respawned)
Event.add(defines.events.on_sector_scanned, on_sector_scanned)
Event.add(defines.events.on_research_finished, on_research_finished)
Event.add(defines.events.on_player_crafted_item, on_player_crafted_item)
Event.add(defines.events.on_player_joined_game, on_player_joined_game)
Event.add(defines.events.on_player_left_game, on_player_left_game)

-- 第二批扩展事件
Event.add(defines.events.on_player_changed_position, on_player_changed_position)
Event.add(defines.events.on_player_used_capsule, on_player_used_capsule)
Event.add(defines.events.on_player_ammo_inventory_changed, on_player_ammo_inventory_changed)
Event.add(defines.events.on_player_rotated_entity, on_player_rotated_entity)
Event.add(defines.events.on_player_changed_force, on_player_changed_force)
Event.add(defines.events.on_runtime_mod_setting_changed, on_runtime_mod_setting_changed)

-- 第三批扩展事件
Event.add(defines.events.on_player_built_tile, on_player_built_tile)
Event.add(defines.events.on_player_mined_tile, on_player_mined_tile)
Event.add(defines.events.on_gui_closed, on_gui_closed)
Event.add(defines.events.on_gui_opened, on_gui_opened)

return Public
