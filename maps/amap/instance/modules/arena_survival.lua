-- maps/amap/instance/modules/arena_survival.lua
-- 竞技场生存玩法模块 v3.0
--
-- v3.0 重新设计 — 解决三大核心问题：
--   1. 虫子方向单一 → 每波从 4 方向中随机抽取 N 个不同方向（修复 side 顺序固定 bug）
--   2. 玩法单一 → 引入波次类型 + 道具扩展 + 连击系统 + 难度梯度差异
--   3. 经验未隔离 → 主世界 on_entity_died / on_player_changed_position / gain_xp 加副本 surface 检查
--
-- 钩子实现：
--   on_surface_init  - 生成分级竞技场 + 围墙 + 随机障碍物
--   on_enter          - 初始化难度参数 + 配发武器 + 创建顶栏 GUI + 敌对阵营
--   on_tick           - 波次管理 + 虫子生成 + 道具刷新/拾取 + 连击/效果过期 + GUI
--   check_victory     - 判定胜利/失败
--   on_entity_died    - 清理死虫 + 击杀计数 + 连击
--   on_player_died    - 标记玩家死亡
--   on_exit           - 清理所有实体和 GUI 和渲染
-- 【模块档案】
--   职责：副本玩法「竞技场生存」——四方随机波次虫潮＋道具拾取＋连击系统的波次生存战
--   被谁 require：仅 maps/amap/dungeon.lua 裸 require（require 本身即注册动作，返回值无人引用）
--   Public 暴露面：return M＝玩法 def（M.type='arena_survival'＋difficulty_settings＋钩子函数），加载期 Instance.register(M.type, M) 注册进框架注册表；无对外函数
--   框架钩子：on_surface_init / on_enter / on_tick / check_victory / on_entity_died / on_player_died / on_exit（由 instance.lua 定时与事件统一分发）
--   状态存放：per-player 私有态全在 data.module_data（框架副本数据 WPT.get().dungeons[player_index] 链路，随 Global.register 落存盘）

local Instance = require 'maps.amap.instance.instance'
local Survival = Instance.survival

local M = Instance.new_module('arena_survival', 'entity/small-biter')
local SURVIVAL_TIME = 2 * 60 * 60
M.time_limit_default = SURVIVAL_TIME + 60

--==============================================================================
-- 难度设置（v3.2：三难度统一霰弹枪 + 统一波间隔 13 秒 + 每波渐进增强）
-- 威胁值参考 wave_defense/threat_values.lua：
--   small-biter/spitter = 1, medium = 4, big = 16, behemoth = 64
-- 设计目标：
--   简单总威胁 ~25（5 波 small-biter，最大场地，多道具）
--   普通总威胁 ~80（7 波含 medium 精英 + big boss，中场地 18×18）
--   困难 = 普通配置 + 场地缩小到 14×14 + 10 波
-- wave_scaling: 每波额外增加的虫子数量（波1无加成，波2+N，波3+2N...）
--==============================================================================

M.difficulty_settings = Instance.standard_difficulties({
    easy = {
        arena_half = 24,                       -- 最大场地，宽松走位
        wave_count = 5,
        biters_per_wave = 4,                   -- 每波 4 只 small-biter
        biter_types = {'small-biter'},
        elite_biter_types = {'small-biter'},   -- 精英波也只用 small-biter（血量翻倍）
        boss_biter_type = 'medium-biter',      -- Boss 波 1 只 medium-biter（威胁 4）
        ammo_count = 30,                       -- 30+10 = 40 发，弹药充足
        obstacle_count = 18,                   -- 多掩体
        powerup_interval = 9 * 60,             -- 道具刷新最快
        powerup_types = {'ammo', 'speed', 'shield', 'heal', 'rage', 'slow'},
        wave_types = {'normal', 'normal', 'swarm', 'normal', 'elite'},
    },
    normal = {
        arena_half = 18,
        wave_count = 7,
        biters_per_wave = 5,
        biter_types = {'small-biter', 'small-spitter'},
        elite_biter_types = {'medium-biter', 'medium-spitter'},
        boss_biter_type = 'big-biter',
        ammo_count = 20,                       -- 20+10 = 30 发
        obstacle_count = 12,
        powerup_interval = 12 * 60,
        powerup_types = {'ammo', 'speed', 'shield', 'heal', 'rage'},
        wave_types = {'normal', 'swarm', 'normal', 'elite', 'normal', 'boss', 'normal'},
    },
    hard = {
        arena_half = 14,                       -- 基于普通模式，仅缩小场地
        wave_count = 10,
        biters_per_wave = 5,
        biter_types = {'small-biter', 'small-spitter'},
        elite_biter_types = {'medium-biter', 'medium-spitter'},
        boss_biter_type = 'big-biter',
        ammo_count = 20,                       -- 20+10 = 30 发
        obstacle_count = 12,
        powerup_interval = 12 * 60,
        powerup_types = {'ammo', 'speed', 'shield', 'heal', 'rage'},
        wave_types = {'normal', 'swarm', 'elite', 'normal', 'swarm', 'elite', 'boss', 'swarm', 'elite', 'boss'},
    }
}, {
    wave_interval = 13 * 60,  -- 统一 13 秒，节奏一致
    weapon = 'shotgun',
    weapon_ammo = 'shotgun-shell',
    wave_scaling = 1,  -- 每波 +1 只（波1:4, 波2:5, 波3:6...）
})

--==============================================================================
-- 常量
--==============================================================================

-- 顶栏 GUI
local GUI_WAVE = 'dungeon_as_wave'
local GUI_BITER_COUNT = 'dungeon_as_biter_count'
local GUI_KILLS = 'dungeon_as_kills'
local GUI_AMMO = 'dungeon_as_ammo'
local GUI_COMBO = 'dungeon_as_combo'

-- 连击系统
local COMBO_TIMEOUT = 5 * 60  -- 5 秒不击杀则断
local COMBO_MILESTONES = {5, 10, 20}  -- 触发额外奖励的连击数

--==============================================================================
-- 辅助函数
--==============================================================================

-- 计算 side_count：波次越高方向越多
local function calc_side_count(current_wave)
    -- wave 0: 1 / wave 1: 1-2 / wave 2: 2 / wave 3: 2-3 / wave 4+: 3 / wave 6+: 4
    if current_wave <= 0 then return 1 end
    if current_wave <= 1 then return math.random(1, 2) end
    if current_wave <= 2 then return 2 end
    if current_wave <= 3 then return math.random(2, 3) end
    if current_wave <= 5 then return 3 end
    return 4
end

-- 计算当前波次类型
local function get_wave_type(md)
    local types = md.wave_types
    if not types or #types == 0 then return 'normal' end
    local idx = ((md.current_wave - 1) % #types) + 1
    return types[idx]
end

-- 生成一波虫子（v3.2：支持波次类型 + 4 方向随机抽取 + 渐进增强）
-- wave_scaling: 每波额外增加的虫子数（波1无加成，波2+scaling，波3+2*scaling...）
local function spawn_wave(surface, player, md)
    local target = player.character
    if not target or not target.valid then return end

    local base_count = md.biters_per_wave
    local wave_type = get_wave_type(md)
    md.last_wave_type = wave_type

    -- 渐进增强：波次越高虫子越多
    local scaling = md.wave_scaling or 0
    local wave_bonus = scaling * (md.current_wave)  -- wave 0 → +0, wave 1 → +scaling, wave 2 → +2*scaling...

    -- 按波次类型决定虫子池和数量（在渐进加成基础上调整）
    -- revives: 复活次数，死亡时原地复活继续战斗（参考 wave_defense 复活机制）
    --   1 次复活 = 等效血量 ×2；3 次复活 = 等效血量 ×4
    --   （不能直接改 biter.health，Factorio 中 health 上限受原型 max_health 限制，会被截断）
    local biter_pool, count, revives
    if wave_type == 'swarm' then
        -- 潮汐波：数量翻倍，只用基础弱虫
        biter_pool = md.biter_types
        count = base_count * 2 + wave_bonus
        revives = 0
    elseif wave_type == 'elite' then
        -- 精英波：数量减半 + 渐进加成，复活 1 次（等效 2 倍血量），用精英虫
        biter_pool = md.elite_biter_types
        count = math.max(2, math.floor(base_count / 2) + math.floor(wave_bonus / 2))
        revives = 1
    elseif wave_type == 'boss' then
        -- Boss 波：1 只强力 Boss + 渐进加成（后期 Boss 波追加小怪护卫）
        biter_pool = {md.boss_biter_type}
        count = 1 + math.floor(wave_bonus / 3)  -- 后期 Boss 带小虫护卫
        revives = 3
    else
        -- 普通波
        biter_pool = md.biter_types
        count = base_count + wave_bonus
        revives = 0
    end

    local side_count = calc_side_count(md.current_wave)
    Instance.spawn_survival_units(surface, target, md, side_count, biter_pool, count, revives)

    md.current_wave = md.current_wave + 1

    -- 预公告下一波类型
    if md.current_wave <= md.wave_count then
        local next_type = get_wave_type({wave_types = md.wave_types, current_wave = md.current_wave})
        md.next_wave_type = next_type
    else
        md.next_wave_type = nil
    end
end

local function remove_slow(md)
    if not md.slow_active then return end
    -- 重置所有活跃虫子的 speed modifier
    for _, b in ipairs(md.active_biters) do
        if b and b.valid then
            b.speed = 1  -- 1 = 默认速度（单位倍率）
        end
    end
    md.slow_active = false
end

-- 顶栏 GUI
local function update_top_gui(player, md)
    local top = player.gui.top

    Instance.top_label(top, GUI_WAVE).caption = {'amap.arena_survival_wave', md.current_wave, md.wave_count}
    Instance.top_label(top, GUI_BITER_COUNT).caption = {'amap.arena_survival_alive', #md.active_biters}
    Instance.top_label(top, GUI_KILLS).caption = {'amap.arena_survival_kills', md.kills or 0}

    local ammo_count = 0
    local ammo_inv = player.get_main_inventory()
    if ammo_inv then
        ammo_count = ammo_inv.get_item_count(md.weapon_ammo or 'firearm-magazine')
    end
    Instance.top_label(top, GUI_AMMO).caption = {'amap.arena_survival_ammo', ammo_count}

    -- 连击显示
    local combo_lbl = Instance.top_label(top, GUI_COMBO)
    if md.combo and md.combo >= 2 then
        combo_lbl.caption = {'amap.arena_survival_combo', md.combo}
    else
        combo_lbl.caption = ''
    end
end

local TOP_LABELS = {GUI_WAVE, GUI_BITER_COUNT, GUI_KILLS, GUI_AMMO, GUI_COMBO}

-- 连击系统：记录击杀并触发里程碑奖励
local function register_kill(player, md)
    local tick = game.tick
    -- 超时则重置连击
    if md.combo_last_tick and (tick - md.combo_last_tick) > COMBO_TIMEOUT then
        md.combo = 0
    end
    md.combo = (md.combo or 0) + 1
    md.combo_last_tick = tick

    -- 检查里程碑
    for _, milestone in ipairs(COMBO_MILESTONES) do
        if md.combo == milestone then
            -- 里程碑奖励：补充弹药（按武器对应弹药）
            local ammo_name = md.weapon_ammo or 'firearm-magazine'
            local bonus = math.floor(10 * (milestone / 5))  -- 5→10, 10→20, 20→40
            local inv = player.get_main_inventory()
            if inv then
                inv.insert({name = ammo_name, count = bonus})
            end
            player.create_local_flying_text({
                text = {'amap.arena_survival_combo_milestone', milestone, bonus},
                position = player.position,
                color = {1, 0.85, 0.2}
            })
            player.play_sound({path = 'utility/achievement_unlocked', volume_modifier = 0.8})
            break  -- 只触发一次最高里程碑
        end
    end
end

--==============================================================================
-- 框架钩子
--==============================================================================

-- on_surface_init：生成竞技场地形
function M.on_surface_init(surface, player, data, difficulty_key)
    local diff = M.difficulty_settings[difficulty_key] or M.difficulty_settings.easy
    local ah = diff.arena_half

    Instance.build_arena(surface, player, ah, true)
    Instance.place_survival_obstacles(surface, ah, diff.obstacle_count)

    surface.always_day = true
end

-- on_enter：初始化难度参数 + 配发武器 + 创建顶栏 GUI + 敌对阵营
function M.on_enter(player, data, difficulty_key)
    local diff = M.difficulty_settings[difficulty_key]
    if not diff then diff = M.difficulty_settings.easy end

    Survival.setup_enemy(data)

    local md = {
        arena_half = diff.arena_half,
        wave_count = diff.wave_count,
        current_wave = 0,
        biters_per_wave = diff.biters_per_wave,
        biter_types = diff.biter_types,
        elite_biter_types = diff.elite_biter_types,
        boss_biter_type = diff.boss_biter_type,
        wave_types = diff.wave_types,
        wave_scaling = diff.wave_scaling or 0,    -- 渐进增强：每波额外 +N 只
        last_wave_type = nil,
        next_wave_type = nil,
        wave_interval = diff.wave_interval,
        next_wave_tick = game.tick + 15 * 60,
        active_biters = {},
        player_died = false,
        kills = 0,
        dungeon_enemy_force = 'dungeon_enemy',
        -- 复活次数表：unit_number -> {revives=N, biter_type=..., force_name=...}
        biter_revives = {},
        -- 武器配置
        weapon = diff.weapon,
        weapon_ammo = diff.weapon_ammo,
        -- 道具
        powerup_interval = diff.powerup_interval,
        powerup_types = diff.powerup_types,
        powerup_type = nil,
        powerup_pos = nil,
        powerup_circle = nil,
        powerup_text = nil,
        next_powerup_tick = game.tick + 8 * 60,
        -- 加速
        speed_active = false,
        speed_expire_tick = 0,
        -- 护盾
        shield_active = false,
        shield_expire_tick = 0,
        shield_bonus_applied = false,
        -- 狂暴
        rage_active = false,
        rage_expire_tick = 0,
        rage_old_modifier = 0,
        -- 减速场
        slow_active = false,
        slow_expire_tick = 0,
        -- 连击
        combo = 0,
        combo_last_tick = nil,
    }
    data.module_data = md

    -- 预公告第一波类型
    md.next_wave_type = get_wave_type(md)

    Survival.equip(player, diff.weapon, diff.weapon_ammo, diff.ammo_count)

    update_top_gui(player, md)
    player.print({'amap.arena_survival_enter'}, {r = 0, g = 1, b = 0})
    player.print({'amap.arena_survival_hint'}, {r = 1, g = 0.8, b = 0})
end

-- on_tick：波次 + 虫子 + 道具刷新/拾取 + 效果过期 + GUI
function M.on_tick(player, data)
    local md = data.module_data
    if not md or not md.active_biters then return end

    local surface = player.surface
    if not surface then return end
    local tick = game.tick

    Survival.retain_units(md.active_biters)

    -- 波次生成
    if md.current_wave < md.wave_count and tick >= md.next_wave_tick then
        spawn_wave(surface, player, md)
        md.next_wave_tick = tick + md.wave_interval

        if md.current_wave <= md.wave_count then
            local wave_type_key = 'amap.arena_survival_wt_' .. (md.last_wave_type or 'normal')
            player.create_local_flying_text({
                text = {'amap.arena_survival_wave_start', md.current_wave, md.wave_count, {wave_type_key}},
                position = player.position,
                color = {1, 0.4, 0}
            })
        end
    end

    Survival.update_powerup(surface, player, md, tick, true)

    -- 加速过期
    if md.speed_active and tick >= md.speed_expire_tick then
        Survival.remove_arena_speed(player)
        md.speed_active = false
    end

    -- 护盾管理：5 秒无敌（参考天赋系统 tianfu.lua:1485 用 char.max_health）
    if md.shield_active then
        local char = player.character
        if char and char.valid then
            -- 首次激活：加 character_health_bonus 翻倍最大血量上限
            -- 同时立即把当前血量拉满（否则只加上限不回血，护盾形同虚设）
            if not md.shield_bonus_applied then
                md.shield_original_max = char.max_health  -- 实体属性，不是 prototype
                char.character_health_bonus = (char.character_health_bonus or 0) + md.shield_original_max
                char.health = char.max_health  -- 立即拉满当前血量
                md.shield_bonus_applied = true
            end
            -- 持续保持满血（护盾期间不掉血）
            if char.health < char.max_health then
                char.health = char.max_health
            end
        end
    end

    -- 护盾过期
    if md.shield_active and tick >= md.shield_expire_tick then
        local char = player.character
        if char and char.valid and md.shield_bonus_applied then
            char.character_health_bonus = math.max(0, (char.character_health_bonus or md.shield_original_max) - md.shield_original_max)
            md.shield_bonus_applied = false
        end
        md.shield_active = false
    end

    -- 狂暴过期
    if md.rage_active and tick >= md.rage_expire_tick then
        Survival.remove_rage(player, md)
    end

    -- 减速场：持续把虫子速度设为 0.5（每 tick 检查）
    if md.slow_active then
        if tick >= md.slow_expire_tick then
            remove_slow(md)
        else
            for _, b in ipairs(md.active_biters) do
                if b and b.valid then
                    b.speed = 0.5
                end
            end
        end
    end

    -- 连击超时重置
    if md.combo and md.combo > 0 and md.combo_last_tick
        and (tick - md.combo_last_tick) > COMBO_TIMEOUT then
        md.combo = 0
    end

    update_top_gui(player, md)
end

-- check_victory：通关/失败判定
M.check_victory = Survival.check_victory(function(md, data)
    return game.tick - data.start_tick >= SURVIVAL_TIME
end)

-- on_player_died
M.on_player_died = Survival.player_died

-- on_entity_died：清理死虫 + 击杀计数 + 连击 + 复活处理
function M.on_entity_died(player, event)
    local md, entity = Instance.resolve_survival_kill(player, event)
    if not md then return end
    register_kill(player, md)

    player.create_local_flying_text({
        text = {'amap.arena_survival_kill', md.kills},
        position = entity.position,
        color = {0.2, 1, 0.2}
    })
end

-- on_exit：清理所有实体 + GUI + 渲染 + 效果
function M.on_exit(player, data, reason)
    local md = data.module_data
    if not md then return end

    Survival.destroy_units(md, 'active_biters')

    -- 清理复活表
    md.biter_revives = {}

    -- 清理道具渲染
    Survival.destroy_powerup(md)

    -- 清理加速
    if md.speed_active then
        Survival.remove_arena_speed(player)
    end

    -- 清理护盾
    if md.shield_active and md.shield_bonus_applied then
        local char = player.character
        if char and char.valid then
            char.character_health_bonus = math.max(0, (char.character_health_bonus or md.shield_original_max) - md.shield_original_max)
        end
    end

    -- 清理狂暴（恢复 bullet modifier）
    if md.rage_active then
        Survival.remove_rage(player, md)
    end

    -- 清理减速场（无需操作，虫子已被销毁）

    Instance.clear_labels(player, TOP_LABELS)
end

--==============================================================================
-- 注册
--==============================================================================

Instance.register(M.type, M)
return M
