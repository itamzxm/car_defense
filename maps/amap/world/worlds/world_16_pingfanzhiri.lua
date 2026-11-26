-- maps/amap/world/worlds/world_16_pingfanzhiri.lua
-- 世界 16：平凡之日
-- 加载位置：require 'maps.amap.world.worlds.world_16_pingfanzhiri'＝world_main.lua；经 World.register(16) 注册（消费方＝框架查询 API）。
-- 危险面：零 Token.register / 零直接事件注册（事件走框架声明式分发）；fixed_wave 堡垒节奏的执行在 enemy_arty.lua（30 分钟硬间隔时钟）。
--
-- 特殊地形：无（默认地形）
-- 特殊机制：
--   1) 开局在出生点(0,0)外 150 米随机取一点，按 100 波强度生成堡垒
--      （enemy_arty.lua fixed_wave 模式 initial_spawn，选点复用堡垒冲突检测螺旋搜索）
--   2) 堡垒每 100 波生成 1 次，位置由堡垒选点算法自行计算
--      （enemy_arty.lua fixed_wave 模式 interval_waves）
--   3) 虫子固定从存活堡垒出生，多个堡垒时每次随机挑一个
--      （main.lua get_biter_point 的 biter_spawn_rule.from_fortress）
--   4) 每 50 波集中进攻一次（仅波数为 50 整数倍的那一波刷虫，下一波即停），
--      其余波只正常囤积威胁不刷虫；无存活堡垒则不进攻
--      （modules/wave_defense/main.lua can_units_spawn 的 wave_attack_settings）
-- 通关奖励：移动速度加成（character_running_speed_bonus，base 0.03 / max 0.2）
-- 已下线（制作人 2026-11-22 令）：从随机选世界池、投票界面、世界加成面板排除，
--   同时退出终极奖励检查列表（否则世界不可选、map.edge_reached[16] 永不为 true 会卡住全服奖励）

local World = require 'maps.amap.world.framework'

local world16 = {}

World.register(16, {
    --==========================================================================
    -- 元数据
    --==========================================================================
    name_key = 'amap.world_name_16',
    desc_key = 'amap.world_name_info_16',

    --==========================================================================
    -- 时间与地形
    --==========================================================================
    -- 首波延迟 15 分钟（main.lua:583 用 time_limit 设置首波 next_wave，必填）
    time_limit = 60 * 60 * 15,

    -- 无特殊地形：不注册 terrain_generator / surface_config_name / map_settings，
    -- 全部走默认地形与默认地表配置

    --==========================================================================
    -- 战斗规则
    --==========================================================================
    -- 虫子出生规则：固定从存活堡垒出生（无堡垒时不更新出生点）
    biter_spawn_rule = {
        from_fortress = true,
    },

    -- 进攻时机：每 50 波集中进攻一次；无存活堡垒不进攻。
    -- 非进攻波威胁照常囤积（set_next_wave 不受拦截），只是不刷虫。
    wave_attack_settings = {
        every = 50,
        require_fortress = true,
    },

    --==========================================================================
    -- 堡垒生成：fixed_wave 模式（按固定波数生成，与默认按时间调度互斥）
    --==========================================================================
    arty_settings = {
        mode = 'fixed_wave',
        -- 每 100 波生成 1 次（wave 100/200/300...，位置由堡垒选点算法自行计算）
        interval_waves = 100,
        -- 开局堡垒：出生点(0,0)外 150 米随机点，按 100 波强度生成
        initial_spawn = {
            min_distance = 150,
            wave_strength = 100,
        },
    },

    --==========================================================================
    -- 星球与科技（无特殊设定）
    --==========================================================================
    planet_surfaces = nil,
    unlock_planet_technologies = false,
    planet_resource_boost = false,
    unlocked_technologies = {},

    --==========================================================================
    -- 通关奖励（继承自原世界7「异次元大逃杀」的移动速度加成）
    --==========================================================================
    -- 通关奖励类型：移动速度加成（原世界7 world_bonus_types[7]）
    world_bonus_type = {
        name = 'character_running_speed_bonus',
        force_modifier = 'character_running_speed_modifier',
        base_value = 0.03,
        max_value = 0.2
    },
    -- 已关闭（制作人 2026-11-22 令下线）：退出终极奖励检查列表
    -- 避免禁用后卡住终极奖励判定（同世界7/8/17 处理）
    joins_solar_system_edge = false,

    -- 已禁用（制作人 2026-11-22 令）：从随机选世界池与投票界面排除
    -- （世界注册与机制都在，将来把这两个字段改回 true 即可恢复）
    selectable = false,
})

return world16
