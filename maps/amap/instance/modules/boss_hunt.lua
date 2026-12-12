-- maps/amap/instance/modules/boss_hunt.lua
-- Boss 讨伐玩法模块（v2.0：场地变大 + 障碍物 + 道具系统，参考 arena_survival）
--
-- 玩法类型：boss_hunt
-- 玩法说明：闭竞技场内击杀单一强力 Boss
--   - 场地：30x30（easy）/ 24x24（normal）/ 20x20（hard）外围石墙
--   - 场内散布障碍物（big-rock 等）做掩体
--   - Boss 统一 big-biter，速度 0.3
--   - 每 12 秒随机刷新一个道具（5 种全齐）
--   - normal/hard：Boss 定时召唤 2 只 small-biter/spitter
--   - 难度设计：每次只改 2 条——场地 + 小虫召唤间隔
--   - Boss 死亡 → victory；玩家死亡 → defeat；超时 → defeat
-- 【模块档案】
--   职责：副本玩法「Boss 讨伐」——闭场障碍物掩体下单挑强力 Boss，Boss 死亡即胜
--   被谁 require：仅 maps/amap/dungeon.lua 裸 require（require 本身即注册动作，返回值无人引用）
--   Public 暴露面：return M＝玩法 def（M.type='boss_hunt'＋difficulty_settings＋钩子函数），加载期 Instance.register(M.type, M) 注册进框架注册表；无对外函数
--   框架钩子：on_surface_init / on_enter / on_tick / check_victory / on_entity_died / on_player_died / on_exit（由 instance.lua 定时与事件统一分发）
--   状态存放：per-player 私有态全在 data.module_data（框架副本数据 WPT.get().dungeons[player_index] 链路，随 Global.register 落存盘）

local Instance = require 'maps.amap.instance.instance'
local Survival = Instance.survival

local M = Instance.new_module('boss_hunt', 'entity/behemoth-biter')
M.time_limit_default = 5 * 60 * 60  -- 5 分钟

--==============================================================================
-- 难度设置（v2.1：统一 Boss / 统一参数，每次升级只改 2 条）
-- 设计哲学：easy(1.0) → normal(1.2) → hard(1.44)，逐级 20% 增量
-- 每次难度提升只改 2 个维度：场地大小 + 小虫召唤间隔
-- Boss 统一 big-biter，速度 0.3；弹药/道具/掩体全难度一致
--==============================================================================

M.difficulty_settings = Instance.standard_difficulties({
    easy = {
        arena_half = 15,                -- 30×30 大场地，走位充裕
        powerup_types = {'ammo', 'speed', 'shield', 'heal', 'rage'},
        add_interval = 0,               -- 简单不召小虫
        add_count = 0,
        add_types = {},
    },
    normal = {
        arena_half = 12,                -- 24×24，场地缩小 ← 改动 1
        powerup_types = {'ammo', 'speed', 'shield', 'heal', 'rage'},
        add_interval = 30 * 60,         -- 30s 召小虫 ← 改动 2
        add_count = 2,
        add_types = {'small-biter', 'small-spitter'},
    },
    hard = {
        arena_half = 10,                -- 20×20，场地再缩小 ← 改动 1
        powerup_types = {'ammo', 'speed', 'shield', 'heal', 'rage'},
        add_interval = 20 * 60,         -- 20s 更密集的小虫 ← 改动 2
        add_count = 2,
        add_types = {'small-biter', 'small-spitter'},
    }
}, {
    boss_type = 'big-biter',  -- 三难度统一
    boss_speed = 0.30,  -- 适度速度
    weapon = 'shotgun',
    weapon_ammo = 'shotgun-shell',
    ammo_count = 50,  -- 统一弹药
    obstacle_count = 12,  -- 统一掩体
    powerup_interval = 12 * 60,  -- 统一 12s
    time_limit = 5 * 60 * 60,
})

--==============================================================================
-- 常量
--==============================================================================

local GUI_BOSS_HP = 'dungeon_bh_boss_hp'
local GUI_TIME = 'dungeon_bh_time'

-- 障碍物候选
local OBSTACLE_TYPES = {
    'big-rock', 'big-rock', 'huge-rock', 'huge-rock',
    'big-sand-rock', 'big-sand-rock',
    'tree-05', 'tree-05'
}

--==============================================================================
-- 辅助函数
--==============================================================================

-- 顶栏 GUI
local function update_top_gui(player, md)
    local top = player.gui.top

    local hp_text
    if md.boss and md.boss.valid then
        local hp = math.floor(md.boss.health or 0)
        local max_hp = math.floor(md.boss.max_health or 0)
        hp_text = {'amap.boss_hunt_hp', hp, max_hp}
    else
        hp_text = {'amap.boss_hunt_hp_dead'}
    end
    Instance.top_label(top, GUI_BOSS_HP).caption = hp_text

    local elapsed = game.tick - md.start_tick
    local remaining = math.max(0, md.time_limit - elapsed)
    local min = math.floor(remaining / 3600)
    local sec = math.floor((remaining % 3600) / 60)
    Instance.top_label(top, GUI_TIME).caption = {'amap.boss_hunt_time', min, sec}
end

local TOP_LABELS = {GUI_BOSS_HP, GUI_TIME}

-- 放置障碍物（参考 arena_survival place_obstacles）
local function place_obstacles(surface, arena_half, count)
    local placed = 0
    local max_attempts = count * 15
    for _ = 1, max_attempts do
        if placed >= count then break end
        local x = math.random(-arena_half + 2, arena_half - 2)
        local y = math.random(-arena_half + 2, arena_half - 2)
        -- 避开中心出生区
        if math.abs(x) <= 2 and math.abs(y) <= 2 then goto continue end
        local ent = surface.create_entity({
            name = OBSTACLE_TYPES[math.random(#OBSTACLE_TYPES)],
            position = {x, y},
            force = 'neutral'
        })
        if ent then
            ent.destructible = false
            placed = placed + 1
        end
        ::continue::
    end
    return placed
end

-- 召唤 Boss
local function spawn_boss(surface, player, md)
    local pos = {x = 0, y = md.arena_half - 2}
    local final_pos = surface.find_non_colliding_position(md.boss_type, pos, 8, 1) or pos

    local boss = surface.create_entity({
        name = md.boss_type,
        position = final_pos,
        force = md.dungeon_enemy_force
    })
    if not boss then return nil end

    if player.character and player.character.valid then
        local group = surface.create_unit_group({
            position = final_pos,
            force = md.dungeon_enemy_force
        })
        if group then
            group.add_member(boss)
            group.set_command({
                type = defines.command.attack,
                target = player.character,
                distraction = defines.distraction.by_anything
            })
        end
    end

    return boss
end

-- 召唤小虫子
local function spawn_adds(surface, player, md)
    if not md.add_types or #md.add_types == 0 then return end
    local boss = md.boss
    if not boss or not boss.valid then return end

    for _ = 1, md.add_count do
        local t = md.add_types[math.random(#md.add_types)]
        local angle = math.random() * 6.28
        local dist = 3
        local pos = {
            x = boss.position.x + math.cos(angle) * dist,
            y = boss.position.y + math.sin(angle) * dist
        }
        local final = surface.find_non_colliding_position(t, pos, 4, 1) or pos
        local add = surface.create_entity({
            name = t,
            position = final,
            force = md.dungeon_enemy_force
        })
        if add and player.character and player.character.valid then
            local group = surface.create_unit_group({
                position = final,
                force = md.dungeon_enemy_force
            })
            if group then
                group.add_member(add)
                group.set_command({
                    type = defines.command.attack,
                    target = player.character,
                    distraction = defines.distraction.by_anything
                })
            end
            md.active_adds[#md.active_adds + 1] = add
        end
    end
end

--==============================================================================
-- 钩子
--==============================================================================

function M.on_surface_init(surface, player, data, difficulty_key)
    local diff = M.difficulty_settings[difficulty_key] or M.difficulty_settings.easy
    local ah = diff.arena_half

    Instance.build_arena(surface, player, ah, false)

    -- 障碍物
    place_obstacles(surface, ah, diff.obstacle_count)

    data.module_data = {
        arena_half = ah,
        boss_type = diff.boss_type,
        boss_speed = diff.boss_speed,
        weapon = diff.weapon,
        weapon_ammo = diff.weapon_ammo,
        ammo_count = diff.ammo_count,
        add_interval = diff.add_interval,
        add_count = diff.add_count,
        add_types = diff.add_types,
        obstacle_count = diff.obstacle_count,
        powerup_interval = diff.powerup_interval,
        powerup_types = diff.powerup_types,
        time_limit = diff.time_limit or M.time_limit_default,
        boss = nil,
        active_adds = {},
        next_add_tick = 0,
        start_tick = 0,
        boss_died = false,
        player_died = false,
        dungeon_enemy_force = 'dungeon_enemy',
        -- 道具状态
        powerup_type = nil,
        powerup_pos = nil,
        powerup_circle = nil,
        powerup_sprite = nil,
        powerup_text = nil,
        next_powerup_tick = 0,
        rage_active = false,
        rage_expire_tick = 0,
        rage_old_modifier = 0,
        speed_active = false,
        speed_expire_tick = 0,
        shield_active = false,
        shield_expire_tick = 0,
        shield_bonus_applied = false
    }

    data.time_limit = diff.time_limit or M.time_limit_default
    surface.always_day = true
end

function M.on_enter(player, data, difficulty_key)
    local diff = M.difficulty_settings[difficulty_key] or M.difficulty_settings.easy

    Survival.setup_enemy(data)

    local md = data.module_data
    if not md then return end
    md.start_tick = game.tick
    md.next_add_tick = game.tick + (md.add_interval > 0 and md.add_interval or 999999)
    md.next_powerup_tick = game.tick + 8 * 60  -- 8 秒后首个道具

    -- 隐藏框架 coins label
    local top = player.gui.top
    if top['dungeon_coins'] then top['dungeon_coins'].destroy() end

    -- 召唤 Boss
    local boss = spawn_boss(player.surface, player, md)
    if boss then
        if md.boss_speed ~= 1 then boss.speed = md.boss_speed end
        md.boss = boss
    end

    Survival.equip(player, diff.weapon, diff.weapon_ammo, diff.ammo_count)

    update_top_gui(player, md)
    player.print({'amap.boss_hunt_enter'}, {r = 0, g = 1, b = 0})
    player.print({'amap.boss_hunt_hint'}, {r = 1, g = 0.8, b = 0})
end

function M.on_tick(player, data)
    local md = data.module_data
    if not md then return end
    local tick = game.tick
    local surface = player.surface

    -- Boss 速度维持 + 持续追击
    if md.boss and md.boss.valid then
        if md.boss_speed ~= 1 then md.boss.speed = md.boss_speed end

        if tick % 60 == 0 then
            local char = player.character
            if char and char.valid then
                local group = surface.create_unit_group({
                    position = md.boss.position,
                    force = md.dungeon_enemy_force
                })
                if group then
                    group.add_member(md.boss)
                    group.set_command({
                        type = defines.command.attack,
                        target = char,
                        distraction = defines.distraction.by_anything
                    })
                end
            end
        end
    end

    -- 召唤小虫子
    if md.add_interval > 0 and tick >= md.next_add_tick then
        spawn_adds(surface, player, md)
        md.next_add_tick = tick + md.add_interval
    end

    Survival.retain_units(md.active_adds)

    Survival.update_powerup(surface, player, md, tick, false)

    -- 效果过期处理
    if md.rage_active and tick >= md.rage_expire_tick then
        Survival.remove_rage(player, md)
    end
    if md.speed_active and tick >= md.speed_expire_tick then
        md.speed_active = false
        -- 速度 modifier 无法精确回退（可能叠加过），保守做法：恢复到 0
        local char = player.character
        if char and char.valid then
            char.character_running_speed_modifier = 0
        end
    end
    if md.shield_active and tick >= md.shield_expire_tick then
        md.shield_active = false
    end

    update_top_gui(player, md)
end

M.check_victory = Survival.check_victory(function(md, data)
    return md.boss_died
end)

M.on_player_died = Survival.player_died

function M.on_entity_died(player, event)
    local entity = event.entity
    if not entity or not entity.valid then return end
    if entity.type ~= 'unit' then return end
    if not entity.force or entity.force.name ~= 'dungeon_enemy' then return end

    local data = Instance.get_data(player.index)
    if not data then return end
    local md = data.module_data
    if not md then return end

    -- Boss 死亡
    if md.boss and entity == md.boss then
        md.boss_died = true
        md.boss = nil
        player.create_local_flying_text({
            text = {'amap.boss_hunt_boss_down'},
            position = entity.position,
            color = {1, 0.85, 0.2}
        })
        player.play_sound({path = 'utility/achievement_unlocked', volume_modifier = 0.8})
        return
    end

    -- 小虫子死亡
    for i, add in ipairs(md.active_adds) do
        if add == entity then
            table.remove(md.active_adds, i)
            break
        end
    end
end

function M.on_exit(player, data, reason)
    local md = data.module_data
    if not md then return end

    -- 清理 Boss
    if md.boss and md.boss.valid then md.boss.destroy() end
    md.boss = nil

    Survival.destroy_units(md, 'active_adds')

    -- 清理道具渲染
    Survival.destroy_powerup(md)

    -- 恢复狂暴 modifier（避免污染主世界）
    if md.rage_active then
        Survival.remove_rage(player, md)
    end

    -- 恢复速度 modifier
    if md.speed_active then
        local char = player.character
        if char and char.valid then
            char.character_running_speed_modifier = 0
        end
    end

    Instance.clear_labels(player, TOP_LABELS)
end

--==============================================================================
-- 注册
--==============================================================================

Instance.register(M.type, M)
return M
