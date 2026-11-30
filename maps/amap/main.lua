-- main.lua —— amap 场景主装载与主循环：集中 require 全部子系统（顺序即装载序），提供 Public.reset_map 开局/重开总流程，
-- 并挂每秒主循环（生产/经验/角色守护/刷虫点/车辆加成/史诗木箱投递）。
-- 加载位置：被场景 control.lua require 'maps.amap.main'（tank.lua 另取其 reset_map 做重开入口）。
-- 危险面①（最重要）：下方 require 清单的顺序＝amap 全部子系统的加载序＝utils.token / utils.global 注册序的锚点——
--   新增、删除或调换任何一行 require 都会把其后所有 Token.register / Global.register 的序号整体移位（存档兼容直接报废）；
-- 危险面②：事件注册 3 处（on_init / on_chunk_generated / on_nth_tick(60, on_tick)）；
--   on_init 把 diff.world 置 1 后跑 reset_map——所有世界的开局参数（弹药系数/科技/行星面/Collapse/IC/ICW）都在 reset_map 里定型；
-- 危险面③：storage 形态——本文件大量读写 amap.table（active_surface_index / silo / roll / biter_point_step /
--   no_character_since / qcdj 等），并与 wave_defense 双向消费（spawn_position / target / spawn_positions）。
local Public = {}
-- hi guy!
local reset_pos = require'stronghold_generation_algorithm_v2'.reset_table
local Factories = require 'maps.amap.production'
local RPG = require 'modules.rpg.main'
local PL = require 'comfy_panel.player_list'
local Functions = require 'maps.amap.functions'
local BiterClass = require 'maps.amap.biter_class'
local IC = require 'maps.amap.ic.table'
local ICW = require 'maps.amap.ICW.table'
local CS = require 'maps.amap.surface'
local Balance = require 'maps.amap.balance'
local Event = require 'utils.event'
local Task = require 'utils.task'
local ICMinimap = require 'maps.amap.ic.minimap'

local WD = require 'modules.wave_defense.table'
local Map = require 'modules.map_info'
local WPT = require 'maps.amap.table'
local WorldTable = require 'maps.amap.world.world_table'
local Autostash = require 'modules.autostash'
local BottomFrame = require 'comfy_panel.bottom_frame'
local rock = require 'maps.amap.rock'
local Modifiers = require 'player_modifiers'
local arty = require "maps.amap.enemy_arty"
local diff = require 'maps.amap.diff'
local World = require 'maps.amap.world.framework'  -- 世界框架
local Settle = require 'maps.amap.settle_screen'  -- 局末结算屏（开局基线＋局末快照）

local Collapse = require 'modules.collapse'
local global = require 'utils.global'
local Instance = require 'maps.amap.instance.instance'  -- 史诗木箱 spawn API

require "maps.amap.vote_choise_map"

-- Collapse 吞噬白名单：崩落线碾过这些类型的实体才真正吞掉（其余类型免疫）。
local collapse_kill = {
    entities = {
        ['laser-turret'] = true,
        ['flamethrower-turret'] = true,
        ['gun-turret'] = true,
        ['artillery-turret'] = true,
        ['land-mine'] = true,
        ['locomotive'] = true,
        ['cargo-wagon'] = true,
        ['character'] = true,
        ['car'] = true,
        ['tank'] = true,
        ['assembling-machine'] = true,
        ['furnace'] = true,
        ['steel-chest'] = true
    },
    enabled = true
}


-- 「玩家建筑」类型清单：get_biter_point 判定建成区外缘的探测依据（改防线判定先改这里）。
local player_build = {'steam-turbine', 'assembling-machine-1', 'assembling-machine-2', 'assembling-machine-3',
                      'oil-refinery', 'chemical-plant', 'car', 'spidertron', 'tank', 'character', 'gun-turret',
                      'electric-mining-drill', 'laser-turret', 'steam-engine', 'big-mining-drill'    ,'foundry'
  ,'recycler'
  ,'electromagnetic-plant'
  ,'heating-tower','rail-support'}
local tianfu = require 'maps.amap.tianfu'

-- 以下为副作用 require：模块在加载期自行注册事件/Token/Global（无返回值消费），顺序敏感同头部说明。
require 'maps.amap.mining'
require 'maps.amap.mining_drill_red_tag'
require "modules.rocks_yield_ore_veins"

require 'maps.amap.auto_put_turret'
require 'maps.amap.world.world_main'
require 'maps.amap.gui'
-- require 'maps.amap.market_gui'  -- 已禁用自定义市场 GUI，恢复官方界面

require 'maps.amap.biter_die'

require 'maps.amap.ic.main'
require 'maps.amap.ICW.main'
require 'maps.amap.biters_yield_coins'
require 'maps.amap.magic_wood'


require 'modules.shotgun_buff'
require 'modules.wave_defense.main'
require 'modules.charging_station'


require 'maps.amap.wheel_of_fortune'
require 'maps.amap.game_coin_shop'



local function insert_coin_to_player(player, coin_count)
  if not player or not player.valid then
    return false
  end
  
  if not coin_count or coin_count <= 0 then
    return false
  end
  
  local this = WPT.get()
  local dungeon_data = nil
  if this.dungeons then
    dungeon_data = this.dungeons[player.index]
  end
  
  local target_character = player.character
  
  if dungeon_data and dungeon_data.active and dungeon_data.original_character and dungeon_data.original_character.valid then
    target_character = dungeon_data.original_character
  end
  
  if not target_character or not target_character.valid then
    return false
  end
  
  local inserted = target_character.insert({name = 'coin', count = coin_count})
  return inserted > 0
end

local init_new_force = function()
    local new_force = game.forces.protectors
    local enemy = game.forces.enemy
    if not new_force then
        new_force = game.create_force('protectors')
    end
    new_force.set_friend('enemy', true)
    enemy.set_friend('protectors', true)
end

local setting = function()
    game.forces.enemy.create_ghost_on_entity_death = true
    --game.map_settings.ghost_time_to_live = 5 * 60 * 60
    -- game.map_settings.enemy_evolution.destroy_factor = 0.002
    game.forces.enemy.technologies['construction-robotics'].researched = true
    game.forces.enemy.technologies['laser-shooting-speed-1'].researched = true
    game.forces.enemy.technologies['laser-shooting-speed-2'].researched = true
    game.forces.enemy.technologies['laser-shooting-speed-3'].researched = true
    game.forces.enemy.technologies['laser-shooting-speed-4'].researched = true
    game.forces.enemy.technologies['laser-shooting-speed-5'].researched = true
    game.forces.enemy.technologies['laser-shooting-speed-6'].researched = true

    game.forces.enemy.friendly_fire = false
    game.forces.enemy.worker_robots_speed_modifier = 5
    game.forces.enemy.bulk_inserter_capacity_bonus = 100
    game.map_settings.enemy_expansion.enabled = true

    game.map_settings.enemy_expansion.max_expansion_cooldown = 60 * 60 * 30
    game.map_settings.enemy_expansion.min_expansion_cooldown = 60 * 60 * 5
    game.map_settings.enemy_expansion.max_expansion_distance = 20
    game.map_settings.enemy_expansion.settler_group_min_size = 5
    game.map_settings.enemy_expansion.settler_group_max_size = 50
    --  game.forces.player.set_ammo_damage_modifier("artillery-shell", 0)
    game.forces.player.set_ammo_damage_modifier("melee", 0)
      game.forces.player.set_ammo_damage_modifier("biological", 0)
     game.forces.player.set_ammo_damage_modifier("rocket", 0)

end
local function unlock_planet_technologies(planet_list)
    for _, planet_name in ipairs(planet_list) do
        game.forces.player.technologies['planet-discovery-' .. planet_name].researched = true
    end
end

local function create_planet_surface(planet_name, active_surface_index, ziyuan, world_number)
    if game.planets[planet_name] and not game.surfaces[planet_name] then
        -- 使用 table.deepcopy 以免修改原始原型数据
        -- 世界14：草星使用地球（nauvis）地形
        local base_planet = planet_name
        if world_number == 14 and planet_name == "gleba" and game.planets["nauvis"] then
            base_planet = "nauvis"
        end
        local map_gen_settings = table.deepcopy(game.planets[base_planet].prototype.map_gen_settings)
        map_gen_settings.seed = game.surfaces[active_surface_index].map_gen_settings.seed
        
        -- 定义各星球的特色资源列表
        local planet_specials = {
            ["vulcanus"] = {"tungsten-ore", "calcite", "sulfuric-acid-geyser"},
            ["fulgora"] = {"scrap"},
            ["gleba"] = {"yumako-tree", "jellynut-tree"},
            ["aquilo"] = {"lithium-ore", "fluorite-ore"}
        }

        -- 先应用你传入的基础资源配置 (ziyuan)
        if ziyuan then
            for name, settings in pairs(ziyuan) do
                -- 初始化该资源的控制项（如果不存在）
                map_gen_settings.autoplace_controls[name] = settings
            end
        end

        -- 只有世界7和8才会翻倍资源
        if world_number == 7 or world_number == 8 or world_number == 13 then
                  -- 3. 针对当前星球，将特色资源的频率设为 2 倍
        local specials = planet_specials[planet_name]
        if specials then
            for _, res_name in ipairs(specials) do
                -- 获取基础频率（如果 ziyuan 里没写，则默认为 1.0）
                local base_freq = 1.0
                if ziyuan[res_name] and ziyuan[res_name].frequency then
                    base_freq = tonumber(ziyuan[res_name].frequency) or 1.0
                end

                -- 设置特色资源控制：频率翻倍，尺寸和丰富度给个比较舒服的默认值
                map_gen_settings.autoplace_controls[res_name] = {
                    frequency = tostring(base_freq * 2), -- 翻倍并转回字符串
                    size = "1.2",                       -- 稍微调大一点特色矿物的覆盖范围
                    richness = "1.2"                    -- 稍微调高一点特色矿物的丰富度
                }
            end
        end

        -- 4. 特殊处理：如果你希望 Gleba 的虫子也多一点（对应你表里的 gleba_enemy_base）
        if planet_name == "gleba" and ziyuan["gleba_enemy_base"] then
            local freq = tonumber(ziyuan["gleba_enemy_base"].frequency) or 1
            map_gen_settings.autoplace_controls["gleba_enemy_base"].frequency = tostring(freq * 1.5)
        end
        end

        game.create_surface(planet_name, map_gen_settings)
        return true
    end
    return false
end

local function create_ore(surface, position)
    local ores = {'iron-ore', 'copper-ore', 'stone', 'coal'}
    local dist = 5
    local amount_multiplier = 2
    local directions = {{1, 1}, {-1, 1}, {1, -1}, {-1, -1}}

    for quadrant, dir in ipairs(directions) do
        for a = 1, 40 do
            for b = 1, 40 do
                local p = {
                    position.x + (a + dist) * dir[1],
                    position.y + (b + dist) * dir[2]
                }
                surface.create_entity({
                    name = ores[quadrant],
                    position = p,
                    amount = 250 * amount_multiplier
                })
            end
        end
    end
end
local function create_water(surface, position)
    for i = 1, 3 do
        for b = 1, 3 do
            local p = {
                x = position.x - b + 2,
                y = position.y - i - 2
            }
            if surface.can_place_entity {
                name = "steel-chest",
                position = p
            } then
                surface.set_tiles({{
                    name = "water",
                    position = p
                }})
            end
        end
    end
    local entities = surface.find_entities_filtered {
        position = {
            x = position.x,
            y = position.y + 4
        },
        name = "crude-oil",
        radius = 25
    }
    if #entities == 0 then
        surface.create_entity({
            name = "crude-oil",
            position = {
                x = position.x,
                y = position.y + 4
            }
        })
    end

end
local function apply_ammo_damage_modifiers(world_number)
    -- 旧 ammo_configs 表保留作为 fallback（未迁移到框架的世界仍走这里）
    local ammo_configs = {
        [7] = {
            ['grenade'] = -0.5,
             ['landmine'] = -0.5,
            ['flamethrower'] = -0.6,
            ['artillery-shell'] = -0.5
        },
        [13] = {
            ['grenade'] = -0.5,
             ['landmine'] = -0.5,
            ['flamethrower'] = -0.6,
            ['artillery-shell'] = -0.5
        },
        [9] = {
            ['grenade'] = -0.75,
            ['landmine'] = -0.75,
            ['flamethrower'] = -0.8,
            ['artillery-shell'] = -0.9
        },
        [11] = {
            ['grenade'] = -0.75,
             ['landmine'] = -0.75,
             ['artillery-shell'] = -0.9
        },
        [12] = {
            ['grenade'] = -0.75,
             ['landmine'] = -0.75,
             ['artillery-shell'] = -0.9
        }
    }

    -- World 框架优先，fallback 到 ammo_configs 旧表
    local config = World.get_field(world_number, 'ammo_damage_modifiers') or ammo_configs[world_number]
    if config then
        for ammo_type, modifier in pairs(config) do
            game.forces.player.set_ammo_damage_modifier(ammo_type, modifier)
        end
    end
end

local function apply_enemy_expansion_settings(world_number)
    -- 旧 expansion_configs 表保留作为 fallback
    local expansion_configs = {
        [6] = {
            max_expansion_cooldown = 60 * 60 * 10,
            min_expansion_cooldown = 60 * 60 * 5,
            max_expansion_distance = 20,
            settler_group_min_size = 5,
            settler_group_max_size = 100
        },
        [8] = {
            max_expansion_cooldown = 60 * 60 * 60 * 60,
            min_expansion_cooldown = 60 * 60 * 60 * 60
        }
    }

    -- World 框架优先，fallback 到 expansion_configs 旧表
    local config = World.get_field(world_number, 'enemy_expansion') or expansion_configs[world_number]
    if config then
        for setting_name, value in pairs(config) do
            game.map_settings.enemy_expansion[setting_name] = value
        end
    end
end

local function apply_planet_surface_settings(world_number, active_surface_index)
    -- 旧 planet_configs 表保留作为 fallback
    local planet_configs = {
        [2] = {
            planets = {'vulcanus', 'fulgora', 'gleba'},
            unlock_technologies = true
        },
        [7] = {
            planets = {'vulcanus', 'fulgora', 'gleba'},
            unlock_technologies = true
        },
        [13] = {
            planets = {'vulcanus', 'fulgora', 'gleba'},
            unlock_technologies = true
        },
        [14] = {
            planets = {'gleba'},
            unlock_technologies = true
        },
        [8] = {
            planets = {'vulcanus', 'fulgora', 'gleba', 'aquilo'},
            unlock_technologies = true,
            special_aquilo = true
        }
    }

    -- World 框架优先：把框架的 planet_surfaces（list）+ unlock_planet_technologies 转成旧 config 格式
    local world_def = World.get(world_number)
    local config
    if world_def and world_def.planet_surfaces then
        config = {
            planets = world_def.planet_surfaces,
            unlock_technologies = world_def.unlock_planet_technologies ~= false  -- 默认 true
        }
    else
        config = planet_configs[world_number]
    end

    if not config then
        return
    end

    if config.unlock_technologies then
        unlock_planet_technologies(config.planets)
    end

    -- 世界14「地球与草星地形互换」的另一半：草星这颗星球要长地球（nauvis）地貌。
    -- 旧写法只改「已存在的那份」，两种真实情形都不成立：
    --   ① 老档（草星发现科技早已研究）⇒ 这里根本没有面，而解锁不会重复触发建面事件；
    --   ② 新档（解锁事件刚建出面）⇒ 这个面正是 soft_reset 的 cleanup_other_surfaces() 排队要删的
    --      那份（删除在 tick 末才生效，同 tick 内 game.surfaces 里还查得到），改完照样被删。
    -- 两种情形结果相同：玩家到草星时引擎按默认草星设置建面 = 草星依然是草星。
    -- ⇒ 统一改为「先拆掉现存那份（若有）＋记下 nauvis 设置，由秒级主循环在删除生效后重建」，
    --   建面时就带对设置，整颗星球都是地球地貌（建完再改只影响之后新生成的区块）。
    if world_number == 14 and game.planets["nauvis"] and game.planets["gleba"] then
        local existing = game.surfaces["gleba"]
        if existing then
            game.delete_surface(existing)
        end
        local nauvis_settings = table.deepcopy(game.planets["nauvis"].prototype.map_gen_settings)
        nauvis_settings.seed = game.surfaces[active_surface_index].map_gen_settings.seed
        WPT.get().pending_earth_gleba = nauvis_settings
        WPT.get().pending_earth_gleba_wait = 0
    end
end

local function apply_technology_settings(world_number)
    -- 2026-08-27 所有世界不再开局赠送悬崖炸药科技（cliff-explosives），由玩家手动研究

    -- World 框架优先
    local world_def = World.get(world_number)

    -- 1. 解锁科技列表（researched=true）
    local tech_list = world_def and world_def.unlocked_technologies
    if not tech_list then
        -- fallback：旧 if/elseif 分支
        if world_number == 12 then
            tech_list = {'steam-power', 'electronics', 'automation-science-pack', 'oil-processing', 'landfill'}
        elseif world_number == 14 then
            tech_list = {'rocket-silo'}
        elseif world_number == 13 then
            tech_list = {'elevated-rail', 'uranium-processing', 'recycling'}
        else
            tech_list = {}
        end
    end
    for _, tech_name in ipairs(tech_list) do
        local tech = game.forces.player.technologies[tech_name]
        if tech then
            tech.researched = true
        end
    end

    -- 2. 启用填海科技（enabled=true）
    local landfill_allowed = world_def and world_def.landfill_allowed
    if landfill_allowed == nil then
        -- fallback：旧 landfill_worlds 列表（含 14，原代码在 elseif 分支单独处理）
        local landfill_worlds = {3, 7, 8, 9, 13, 14}
        for _, world in ipairs(landfill_worlds) do
            if world_number == world then
                landfill_allowed = true
                break
            end
        end
    end
    if landfill_allowed then
        local landfill_tech = game.forces.player.technologies['landfill']
        if landfill_tech then
            landfill_tech.enabled = true
        end
    end
end

-- 开局/重开总流程（on_init 与重开都走这里）：清血量池＋清在途 Task 回调（必须先于建 surface，见下方既有注）→
-- 建主 surface（世界 7/8/13 另建异次元资源面）→ 复位 WPT/arty/RPG/tianfu/WorldTable → 套世界专属参数
-- （弹药/扩张/行星/科技，框架字段优先、旧表 fallback）→ 配 Collapse 崩落线 → IC/ICW 复位并绑定主 surface →
-- 世界 on_world_start 钩子 → 世界加成发放 → 结算屏基线快照。
function Public.reset_map()

    local this = WPT.get()
    local wave_defense_table = WD.get_table()
    local world_number = diff.get("world")

    -- BUG-4：重开游戏时清空血量池——上一局残留余额不得跨局生效。
    -- 必须先于下方 create_surface()：其内部 soft_reset 的 clear 会销毁旧图全部实体并同步触发
    -- 死亡复活链路，若池中还有上一局余额，清图瞬间就会把旧虫复活到新图上。
    WD.clear_health_pools()

    -- MEMLEAK-D6-wire：在途定时回调同样"不得跨局生效"——同样必须先于 create_surface()：
    -- 旧局排队的 set_timeout 回调（批量刷虫/炮击等）若留到新图表就位后到点触发，会打在
    -- 已复位的状态上（旧 params 引用旧实体）。clear 原地 pop 掉全部在途行并 log 清除量
    -- （线上观察点）。重开链走到＝返回数>0；首启 on_init 排空表返回 0，如实记。
    local cleared_callbacks = Task.clear_pending_callbacks()
    log('[D6] reset_map cleared pending callbacks = ' .. cleared_callbacks .. ' tick = ' .. game.tick)

    if this.yiciyuan_surface and this.yiciyuan_surface.valid then
        game.delete_surface(this.yiciyuan_surface.name)
        this.yiciyuan_surface = nil
    end
   -- if not this.first_time then
    --    this.first_time = true
     --   this.active_surface_index = game.surfaces['nauvis'].index
    --else
        this.active_surface_index = CS.create_surface()
  --  end
    

    if world_number == 8 or world_number == 7 or world_number == 13 then
        this.yiciyuan_surface = CS.create_yiciyuan_surface()
        local e3 = this.yiciyuan_surface.create_entity({
            name = 'linked-chest',
            position = {
                x = 0,
                y = 0
            },
            force = 'player',
            create_build_effect_smoke = false
        })
        e3.destructible = false
        e3.minable_flag = false
        -- 在世界8的异次元表面创建不可被挖掘不可被破坏的蓄电池
        if world_number == 8 or world_number == 7 or world_number == 13 then
            local position = {
                x = 0,
                y = 0
            }
            local surface = this.yiciyuan_surface
            create_ore(surface, position)
            create_water(surface, position)
        end
    end

    Autostash.insert_into_furnace(true)
    Autostash.bottom_button(true)

    BottomFrame.reset()
    BottomFrame.activate_custom_buttons(true)

    reset_pos()
    game.reset_time_played()
    WPT.reset_table()
    arty.reset_table()

    RPG.rpg_reset_all_players()
    RPG.set_surface_name(game.surfaces[this.active_surface_index].name)
    RPG.enable_health_and_mana_bars(true)
    RPG.enable_wave_defense(false)
    RPG.enable_mana(true)
    RPG.enable_flame_boots(true)
    RPG.personal_tax_rate(0.5)
    RPG.enable_stone_path(true)
    RPG.enable_one_punch(true)
    RPG.enable_one_punch_globally(false)
    RPG.enable_auto_allocate(true)
    RPG.disable_cooldowns_on_spells()
    RPG.enable_explosive_bullets_globally(true)
    RPG.enable_explosive_bullets(true)

    local surface = game.surfaces[this.active_surface_index]
    game.forces.player.set_spawn_position({0, 0}, surface)

    PL.show_roles_in_list(true)
    PL.rpg_enabled(true)

    local players = game.connected_players
    for i = 1, #players do
        local player = players[i]
        player.force = game.forces.player
        Modifiers.reset_player_modifiers(player)
        ICMinimap.kill_minimap(player)
    end
   

    WD.reset_wave_defense()

    wave_defense_table.surface_index = this.active_surface_index
    wave_defense_table.nest_building_density = 32
    wave_defense_table.game_lost = false

    WD.alert_boss_wave(true)
    WD.clear_corpses(false)
    WD.remove_entities(true)
    WD.enable_threat_log(false)
    WD.increase_damage_per_wave(false)
    WD.increase_health_per_wave(false)
    WD.increase_boss_health_per_wave(false)
    WD.set_disable_threat_below_zero(true)

    if world_number == 6 then
        this.jjc = 2
    end
    this.world_number = world_number
    WD.set().next_wave = game.tick + World.get_field(world_number, 'time_limit')
    
    apply_ammo_damage_modifiers(world_number)
    apply_enemy_expansion_settings(world_number)
    apply_planet_surface_settings(world_number, this.active_surface_index)
    apply_technology_settings(world_number)
    
    WorldTable.reset_table()
    tianfu.reset_table()

    Balance.init_enemy_weapon_damage()
    Functions.disable_tech()

    -- 世界级开局钩子（框架扩展点）：由各世界在 World.register 声明 on_world_start，
    -- 在每次「进入 / 重进」世界时执行（如世界19/21 处理重置与奖励发放）。
    -- 不在此处硬编码 world_number==XX，符合框架扩展点铁律（统一经 World.get_field 查表）。
    local on_world_start = World.get_field(world_number, 'on_world_start')
    if type(on_world_start) == 'function' then
        on_world_start(world_number)
    end

    Collapse.set_kill_entities(false)
    Collapse.set_kill_specific_entities(collapse_kill)
    Collapse.set_speed(8)
    Collapse.set_amount(1)
    Collapse.set_max_line_size(540, true)
    Collapse.set_surface(surface)

    Collapse.start_now(false)

    Collapse.set_position({0, 101})
    Collapse.set_direction('north')
    
    setting()
    
    if world_number == 6 then
        game.difficulty_settings.technology_price_multiplier = 1
    else
        game.difficulty_settings.technology_price_multiplier = 1
    end

    IC.reset()
    IC.allowed_surface(game.surfaces[this.active_surface_index].name)
    ICW.reset()
    ICW.allowed_surface(game.surfaces[this.active_surface_index].name)

      -- 注意：这里的 global 是 utils.global 模块表（不是引擎 storage）——本处写入无人读取＝无效写，
-- 真实初始化在 world_main.lua 的 storage 同名字段，消费方 rocks_yield_ore.lua / word_water_world 读 storage。
global.rocks_yield_ore_maximum_amount = 999
  global.rocks_yield_ore_base_amount = 100
  global.rocks_yield_ore_distance_modifier = 0.020
  global.watery_world_fishes = {}
  
game.forces.player.technologies['atomic-bomb'].enabled=false
-- 2026-08-27 星岩科技仅世界14解锁：advanced-asteroid-processing（高级星岩处理）/ asteroid-reprocessing（星岩再处理）
-- 均由 world_14 def.unlocked_technologies 控制，其他世界开局不再自动送（手动研究）
  -- 初始化WPT表中的捕鱼车数据
  for _, prototype in pairs(prototypes.entity) do
    if prototype.type == "fish" then
      table.insert(global.watery_world_fishes, prototype.name)
    end
  end


    game.surfaces["nauvis"].ignore_surface_conditions = false
    diff.apply_world_bonuses()

    -- 局末结算屏：新局起点＝本局基线（本局值＝局末值−基线；存 diff 账本 settle_base）
    Settle.snapshot_base()
    
end

local on_init = function()
    local map = diff.get()
    map.world = 1
    Public.reset_map()

    -- game.forces.player.research_queue_enabled = true -- 已在Factorio 2.0中移除
    local T = Map.Pop_info()
    T.localised_category = 'amap'
    T.main_caption_color = {
        r = 150/255,
        g = 150/255,
        b = 0
    }
    T.sub_caption_color = {
        r = 0,
        g = 150/255,
        b = 0
    }
end

-- 车辆光环加成（每 600 tick）：玩家在自家坦克 140 格内 / 火车内部空间 / 名下车内空间（IC 车表）/ 学了「汽车人」天赋
-- 即吃 XP＋金币；累计进度每 1800 点升一级车等级（qcdj），头顶 LV 文本同步改字。
local car_buff = function()
    local this = WPT.get()
    local rpg_t = RPG.get('rpg_t')

    -- World 框架钩子：处理世界专属的全局 car_buff 逻辑（出生点设置、放车提示等）
    local world_def = World.get(this.world_number)
    if world_def and world_def.on_car_buff then
        world_def.on_car_buff(this, rpg_t)
    end

    for _, player in pairs(game.connected_players) do
        local index = player.index

        -- 初始化汽车/火车等级和升级进度（世界13即使没车也需要初始化）
        if not this.qcdj[index] then
            this.qcdj[index] = 1
        end
        if not this.up_jijing_histroy[index] then
            this.up_jijing_histroy[index] = 0
        end

        -- 火车内部空间：在火车内部空间的玩家永远可以吃到加成
        local is_in_train_interior = false
        if player.vehicle and player.vehicle.valid then
            local vname = player.vehicle.name
            if vname == 'locomotive' or vname == 'cargo-wagon' then
                is_in_train_interior = true
            end
        end

        local has_qiche_ren = tianfu.is_learned(player, 'qiche_ren')
        local should_buff = false

        -- 检查玩家汽车光圈（汽车周围140格半径）
        if this.tank[index] and this.tank[index].valid then
            if this.tank[index].surface == player.physical_surface then
                local dist_squared = (player.physical_position.x - this.tank[index].position.x) ^ 2 +
                                             (player.physical_position.y - this.tank[index].position.y) ^ 2
                if dist_squared <= 140 * 140 then
                    should_buff = true
                end
            end
        end

        -- World 框架钩子：处理世界专属的玩家级 buff 逻辑（如世界 13 火车光圈）
        if world_def and world_def.on_car_buff_player and not should_buff then
            should_buff = world_def.on_car_buff_player(this, player, rpg_t)
        end

        -- 天赋"汽车人"和火车内部空间永远享受加成
        if has_qiche_ren or is_in_train_interior then
            should_buff = true
        end

        -- 玩家在自己汽车内部空间（车内 surface 名为数字，属自己名下的车）也享受加成
        if not should_buff and tonumber(player.physical_surface.name) ~= nil then
            local ic_cars = IC.get('cars')
            for _, c in pairs(ic_cars) do
                if c.owner == player.index and c.surface == player.physical_surface.index then
                    should_buff = true
                    break
                end
            end
        end

        if should_buff then
            local xp = math.floor((2 + (this.qcdj[index] - 1) * 2) / 2)
            local coin = math.floor((10 + (this.qcdj[index] - 1) * 4) / 2)
            if xp < 1 then xp = 1 end
            if coin < 1 then coin = 1 end
            rpg_t[player.index].xp = rpg_t[player.index].xp + xp
            insert_coin_to_player(player, coin)
            this.up_jijing_histroy[index] = this.up_jijing_histroy[index] + 10
            if this.up_jijing_histroy[index] >= 1800 then
                this.up_jijing_histroy[index] = 0
                player.print({'amap.qcdj_up', this.qcdj[index], xp + 1*2, coin + 2*2})
                this.qcdj[index] = this.qcdj[index] + 1
                if this.car_level_text[index] and this.car_level_text[index].valid then
                    this.car_level_text[index].text = 'LV' .. tostring(this.qcdj[index])
                end
            end
        end
    end
end

-- 波次推进发薪（每秒检查）：wave_number 超过上次记录（this.number）才发一次全员 +5 XP；副本面玩家跳过。
local gain_xp = function()
    local this = WPT.get()
    local wave_number = WD.get('wave_number')
    if wave_number <= this.number then
        return
    end

    local rpg_t = RPG.get('rpg_t')
    local world_def = World.get(this.world_number)

    for _, player in pairs(game.connected_players) do
        -- 副本隔离：副本内玩家不获得主世界被动经验（用 physical_surface 判断角色真实位置）
        if player.physical_surface and Instance.is_dungeon_surface(player.physical_surface.name) then
            goto continue_gain_xp
        end

        -- World 框架钩子：处理世界专属的玩家级 gain_xp 逻辑（baolei_y 跟踪、max_pos 跟踪等）
        if world_def and world_def.on_gain_xp then
            world_def.on_gain_xp(this, player, wave_number)
        end

        rpg_t[player.index].xp = rpg_t[player.index].xp + 5

        ::continue_gain_xp::
    end

    this.number = wave_number

    -- World 框架钩子：处理世界专属的全局 gain_xp 逻辑（Collapse 启动、速度调整等）
    if world_def and world_def.on_gain_xp_global then
        world_def.on_gain_xp_global(this, wave_number)
    end
end

-- 刷虫点决策（每 600 tick）：先处理噩梦萦绕的锁定目标，再按世界框架 biter_spawn_rule 分派
-- （崩落线跟随 / 四路齐攻 / 堡垒出生 / 经典四向）；经典四向走「建成区外缘」邻接不变量（下方有详注）。
local function get_biter_point()
    local this = WPT.get()
    local wave_defense_table = WD.get_table()

    -- 噩梦萦绕天赋：检查是否有锁定的玩家目标
    if this.emengyingrao_locked_player and this.emengyingrao_lock_end_tick then
        if game.tick >= this.emengyingrao_lock_end_tick then
            -- 锁定时间已过，清除锁定
            this.emengyingrao_locked_player = nil
            this.emengyingrao_lock_end_tick = 0
        elseif this.emengyingrao_locked_player.valid then
            -- 使用锁定的玩家作为目标
            wave_defense_table.target = this.emengyingrao_locked_player
        else
            -- 锁定的玩家已失效，清除锁定
            this.emengyingrao_locked_player = nil
            this.emengyingrao_lock_end_tick = 0
        end
    end
    
    -- 更新循环计数器，在1-4之间循环
    this.roll = (this.roll % 4) + 1
    
    -- 应用世界特殊规则，计算生成方向
    local world_rule = World.get_field(this.world_number, 'biter_spawn_rule')
    
    -- 崩落线出生点模式：x=0固定，y跟随崩落线偏移（不依赖目标实体，先检测）
    if world_rule and world_rule.collapse_spawn then
        local collapse_pos = Collapse.get_position()
        local offset = world_rule.collapse_spawn_offset or -25
        local spawn_y = collapse_pos.y + offset
        
        -- 世界13：虫子离火车最远100米，超了就限制在火车后方100米
        if this.world_number == 13 then
            local target = wave_defense_table.target
            if target and target.valid then
                local gap = collapse_pos.y - target.position.y
                local max_behind = world_rule.train_max_behind_distance or 125
                if gap > max_behind then
                    spawn_y = target.position.y + max_behind
                end
            end
        end
        
        wave_defense_table.spawn_position = {
            x = 0,
            y = spawn_y
        }
        return
    end
    
    -- 世界框架：四路同时进攻（由 world 的 biter_spawn_rule.four_way 配置驱动）
    if world_rule and world_rule.four_way then
        local entity = wave_defense_table.target
        if not entity or not entity.valid then return end
        local offset_x = entity.position.x
        local offset_y = entity.position.y
        -- 四路同时生成位置表（下、右、上、左），距中心 200 tile，留足正方形边缓冲
        wave_defense_table.spawn_positions = {}
        for _, off in ipairs(world_rule.four_way) do
            table.insert(wave_defense_table.spawn_positions, {x = offset_x + off[1], y = offset_y + off[2]})
        end
        return
    end
    -- 世界框架：虫子固定从存活堡垒出生（biter_spawn_rule.from_fortress，世界16「平凡之日」）
    -- 每次随机挑一个存活堡垒（机器人平台有效）作为出生点；
    -- 无存活堡垒时不更新出生点（进攻本身由 wave_attack_settings.require_fortress 拦截，不会刷虫）
    if world_rule and world_rule.from_fortress then
        wave_defense_table.spawn_positions = nil
        local positions = arty.get_valid_fortress_positions()
        if #positions > 0 then
            local pos = positions[math.random(1, #positions)]
            wave_defense_table.spawn_position = {x = pos.x, y = pos.y}
        end
        return
    end

    -- 非四路世界清除残留的多位置数据
    wave_defense_table.spawn_positions = nil

    -- 检查目标有效性（collapse_spawn 不需要目标，因此放后面）
    local entity = wave_defense_table.target
    if not entity or not entity.valid then
        return
    end
    
    local position = entity.position
    local surface = entity.surface
    local juli = 30
    local k = this.roll
    
    if world_rule and world_rule.k_value then
        local k_value = world_rule.k_value
        if type(k_value) == "number" then
            -- 固定方向
            k = k_value
        elseif k_value == "silo_3_or_roll" then
            -- 有silo时用方向3，否则用循环值
            k = (this.silo and this.silo.valid) and 3 or this.roll
        elseif k_value == "silo_random_3_4_or_roll" then
            -- 有silo时随机方向3或4，否则用循环值
            k = (this.silo and this.silo.valid) and math.random(3, 4) or this.roll
        end
    end
    
    -- 方向偏移表 [x_offset, y_offset]
    local directions = {
        [1] = { juli,  juli},   -- 右下
        [2] = {-juli,  juli},   -- 左下  
        [3] = { juli, -juli},   -- 右上
        [4] = {-juli, -juli}    -- 左上
    }
    
    -- 计算初始位置
    local dir = directions[k] or directions[1]
    local temp_pos = {
        x = position.x + dir[1],
        y = position.y + dir[2]
    }
    
    -- 应用世界特殊位置调整（强制x坐标对齐目标）
    local force_align = world_rule and world_rule.force_x_align or nil
    if force_align == true
        or (force_align == "random_1_3_silo" and math.random(1, 3) == 1 and this.silo and this.silo.valid)
    then
        temp_pos.x = entity.position.x
    end
    
    -- 世界7污染转移：当k=2或k=4且silo有效时，将整个地图的污染转移到silo位置
    if world_rule and world_rule.transfer_pollution and (k == 2 or k == 4) and this.silo and this.silo.valid then
        local pollution = surface.get_total_pollution()
        surface.clear_pollution()
        surface.pollute(this.silo.position, pollution)
    end
    
    -- 检查位置附近是否有玩家建筑
    local function has_player_buildings(pos)
        return surface.count_entities_filtered({
            position = pos,
            radius = juli,
            name = player_build,
            force = game.forces.player,
            limit = 1
        }) > 0
    end

    -- 沿原方向找"建成区外缘之外"的第一个空位。取点不变量（邻接式）：
    --   blocked(s) := 该方向射线第 s 步的探测点 30 格内有玩家建筑（相邻探测点中心相距 30 格）
    --   锚点必须满足 blocked(step-1) and not blocked(step)；step==0 时只要求 not blocked(0)。
    -- 步数记忆 this.biter_point_step（存于 storage）只是每拍的搜索起点，不是结论：
    -- 每拍用邻接式复核一次，不成立就当场推回成立。锚点的每一次位移都由一个真实存在的
    -- 建筑支撑，所以既保住了"稳态只需 1-2 次查询"的优化初衷，也不可能出现
    -- "因为前面是空地所以一直往外走"的无界累积漂移（68409cd3 引入的那个）。
    local function pos_at(step)
        local pos = {
            x = position.x + dir[1] * (step + 1),
            y = position.y + dir[2] * (step + 1)
        }
        if force_align == true
            or (force_align == "random_1_3_silo" and this.silo and this.silo.valid and math.random(1, 3) == 1)
        then
            pos.x = entity.position.x
        end
        return pos
    end

    local step_slots = this.biter_point_step
    if not step_slots then
        step_slots = {}
        this.biter_point_step = step_slots
    end
    local function blocked(s)
        return has_player_buildings(pos_at(s))
    end

    local step = step_slots[k] or 0
    if blocked(step) then
        -- 记忆点被新建筑压住（防线推过来了）：跟着往外走，直到第一个空位
        repeat
            step = step + 1
        until not blocked(step)
    elseif step > 0 and not blocked(step - 1) then
        -- 记忆点悬空（前一步也是空地）＝锚点已不在建成区外缘上：历史漂移就是这个状态。
        -- 指数回退找最近一个被压住的步点（log2(step) 次查询），再从它向外走到第一个空位。
        local edge
        local back = 1
        while back < step do
            if blocked(step - back) then
                edge = step - back
                break
            end
            back = back * 2
        end
        step = edge or 0
        while blocked(step) do
            step = step + 1
        end
    end
    step_slots[k] = step

    -- 判据 3 兜底（制作人 2026-09-19 追加约束）：外缘第一个空位若落在未生成的虚空
    -- （非有效坐标，典型为玩家故意用建筑把刷虫位一路堵到地图已生成边界外卡免波），
    -- 则改以"沿该射线离发射井最远的玩家建筑处"为落点，不管该处是否有建筑，本波必须出虫。
    -- 设计缺口判定：记忆 step_slots[k] 不写回兜底落点，仍保留外缘空位步——
    --   外缘步是邻接不变量的搜索状态，兜底点只是本波一次性落点；写回会把记忆拽回建筑墙内、
    --   破坏 blocked(step-1)∧¬blocked(step) 不变量，并让下拍多走一遍外推（违判据1/4）。
    --   保留外缘步时：只要外缘仍压在生成边界外，下一拍仍走此兜底出虫——堵得住落点、堵不住波次。
    temp_pos = pos_at(step)
    -- 虚空判定：is_chunk_generated 的入参是「区块下标」（1 区块 = 32×32 格，实测见
    -- _scratch/GTOK/P8b_chunk_units_scan.gtok.txt），temp_pos 是格坐标，必须先换算。
    -- 直接把格坐标丢进去时，凡 |格坐标| 数值超出已生成区块下标范围的落点都会被读成「未生成」，
    -- 于是兜底几乎每拍触发、把落点从"建成区外缘之外"改成"外缘建筑本体"。
    -- 换算式沿用仓内既有写法（maps/amap/world/word_grid_war.lua:564）。
    if not surface.is_chunk_generated({math.floor(temp_pos.x / 32), math.floor(temp_pos.y / 32)}) then
        local base = pos_at(math.max(step - 1, 0))
        local far_pos, far_d = nil, -1
        for _, e in pairs(surface.find_entities_filtered({
            position = base, radius = juli, name = player_build, force = game.forces.player
        })) do
            local d = (e.position.x - position.x) ^ 2 + (e.position.y - position.y) ^ 2
            if d > far_d then
                far_d = d
                far_pos = e.position
            end
        end
        temp_pos = far_pos or base
    end
    
    -- 特殊模式处理：竞技场模式需要检查位置是否可放置rocket-silo
    if this.jjc == 2 then
        local valid_position = surface.find_non_colliding_position('rocket-silo', temp_pos, 128, 1)
        if not valid_position then
            -- 位置无效，递归重试
            temp_pos = get_biter_point()
            wave_defense_table.spawn_position = temp_pos
            return
        end
    end
    
    -- 世界8边界处理：当目标超出边界时，重置生成位置为目标位置
    if world_rule and world_rule.boundary_limit and world_rule.boundary_action == "reset_to_target" then
        local limit = world_rule.boundary_limit
        if math.abs(position.x) >= limit or math.abs(position.y) >= limit then
            temp_pos = entity.position
        end
    end
    
    -- 设置生成位置
    wave_defense_table.spawn_position = temp_pos
    -- game.print('[gps=' .. temp_pos.x .. ',' .. temp_pos.y .. ',' .. surface.name .. ']')
end

-- 每秒主循环的分频调度：60（秒级）＝生产线产出＋波次经验＋缺角色守护（300 tick 宽限后补建）；
-- 600（10 秒）＝生产线活性＋刷虫点＋车辆加成；1800（30 秒）＝世界框架 on_tick 钩子；
-- 54000（15 分钟）＝野生工业跳线；108000（30 分钟）＝史诗木箱投递（200 波后，24 米内随机落点，全局上限 5）。
-- 世界14 地球地貌草星：复位时排下的补建任务，等 cleanup 的删除生效后由秒级主循环收口。
-- 建面时就带 nauvis 的 map_gen_settings —— 建完再改只影响之后新生成的区块，
-- 出生区/已探索区仍会是草星地貌（这正是旧写法治不好的地方）。
local function apply_pending_earth_gleba()
    local this = WPT.get()
    local settings = this.pending_earth_gleba
    if not settings then
        return
    end
    if game.surfaces["gleba"] then
        -- 删除还没生效：下一轮再看；最多等 10 秒，超时放弃（不刷屏、不卡死）
        this.pending_earth_gleba_wait = (this.pending_earth_gleba_wait or 0) + 1
        if this.pending_earth_gleba_wait > 10 then
            this.pending_earth_gleba = nil
            this.pending_earth_gleba_wait = nil
            log('[WORLD14] 草星地球面补建放弃：表面仍未释放')
        end
        return
    end
    local ok, surface = pcall(function() return game.create_surface("gleba", settings) end)
    this.pending_earth_gleba = nil
    this.pending_earth_gleba_wait = nil
    if not ok then
        log('[WORLD14] 草星地球面重建失败: ' .. tostring(surface))
        return
    end
    log('[WORLD14] 草星地球面已重建 seed=' .. tostring(settings.seed)
        .. ' iron=' .. tostring(surface.map_gen_settings.autoplace_controls["iron-ore"] ~= nil)
        .. ' gleba_plants=' .. tostring(surface.map_gen_settings.autoplace_controls["gleba_plants"] ~= nil))
end

local on_tick = function()
    local tick = game.tick
    local this = WPT.get()
    apply_pending_earth_gleba()
    if tick % 60 == 0 then

        Factories.produce_assemblers()
        --  if this.start_game ==2 then
        gain_xp()
        -- end

        -- 定时检测玩家是否意外丢失角色，没有则创建（死亡复生/编辑器模式不干预）
        -- 编辑器守卫（2026-08-28）：同时检查 controller_type 与 physical_controller_type——
        -- 编辑器模式进入远程视图时 controller_type 会变 remote(7)，仅查 controller_type 会误判"无角色"
        -- physical_controller_type 忽略远程视图，编辑器+远程视图时仍为 editor(4)
        -- 普通玩家缺角色持续 300 tick（5 秒）才补建，吸收编辑器切换瞬态
        for _, player in pairs(game.connected_players) do
            local phys_ct = player.physical_controller_type
            local is_editor = player.controller_type == defines.controllers.editor
                or (phys_ct ~= nil and phys_ct == defines.controllers.editor)
            if is_editor then
                this.no_character_since[player.index] = nil
            elseif not player.character and not player.ticks_to_respawn then
                if not this.no_character_since[player.index] then
                    this.no_character_since[player.index] = tick
                elseif tick - this.no_character_since[player.index] >= 300 then
                    player.set_controller({type = defines.controllers.god})
                    player.create_character()
                    this.no_character_since[player.index] = nil
                end
            else
                this.no_character_since[player.index] = nil
            end
        end
    end

    if tick % 600 == 0 then
        if this.enable_wild_factorio then
            Factories.check_activity()
        end
        get_biter_point()
        car_buff()
    end
    if tick % 54000 == 0 then
        -- if this.start_game~=2 then return end
        local wave_number = WD.get('wave_number')
        if wave_number < 1 then
            return
        end
        if this.enable_wild_factorio then
            Factories.jump_procedure()
        end
    end

    -- World 框架钩子：处理世界专属的 on_nth_tick 逻辑（如世界 14 每 30 秒自动填火箭进度）
    if tick % 1800 == 0 then
        local world_def = World.get(this.world_number)
        if world_def and world_def.on_tick then
            world_def.on_tick(this, tick)
        end
    end

    -- 史诗木箱投递：200 波后每半小时（108000 tick）随机选一名在线玩家
    -- 在其附近 24 米内随机位置投递一个史诗木箱（全局上限 5 个，由 spawn API 内部判定）
    if tick % 108000 == 0 then
        local wave_number = WD.get('wave_number')
        if wave_number >= 1 then
            local active_surface_index = this.active_surface_index
            local surface = game.surfaces[active_surface_index]
            if surface and surface.valid then
                -- 收集非挂机在线玩家（afk_time < 36000 = 10 分钟）
                local candidates = {}
                for _, p in pairs(game.connected_players) do
                    if p.afk_time < 36000
                        and p.character and p.character.valid
                        and p.physical_surface and p.physical_surface.index == active_surface_index
                    then
                        candidates[#candidates + 1] = p
                    end
                end
                if #candidates > 0 then
                    local target = candidates[math.random(#candidates)]
                    -- 在玩家附近 24 米内随机选位置（符合"作用范围上限 24 米"规则）
                    local angle = math.random() * 2 * math.pi
                    local dist = math.random(8, 24)  -- 8 ~ 24 米随机半径，避免太近压玩家
                    local pos = {
                        x = target.physical_position.x + math.cos(angle) * dist,
                        y = target.physical_position.y + math.sin(angle) * dist
                    }
                    local chest = Instance.spawn_epic_chest(surface, pos)
                    if chest then
                        game.print({'amap.epic_chest_delivered', target.name},
                                   {r = 0.84, g = 0.6, b = 0.2})
                    end
                end
            end
        end
    end

end



-- 区块生成钩子：把 wave_defense 的进攻目标钉在发射井（this.silo）上；(0,0) 区块首次生成时做开图仪式
-- （临时宝箱→rock.ft/rock.market、清全局经验池、more_biter 归零），只做一次（treasure_chest_created 闸）。
-- 区块生成事件监听函数
local function on_chunk_generated(event)
    local surface = event.surface
    local area = event.area
    local this = WPT.get()
    -- 只处理主地图 surface，忽略 IC/ICW 等内部空间 surface
    if this.active_surface_index and surface.index ~= this.active_surface_index then
        return
    end
     local wave_defense_table = WD.get_table()
        if this.silo and this.silo.valid then
            wave_defense_table.target = this.silo
        end
    -- 检查是否是坐标(0,0)的区块，且宝箱尚未创建
    if area.left_top.x == 0 and area.left_top.y == 0 and not this.treasure_chest_created then
        -- 在区块中心创建宝箱
        local e =surface.create_entity({
            name = 'steel-chest',
            position = {x = 0, y = 0},
            force = 'player'
        })
        -- 标记宝箱已创建
        rock.ft(surface, 0)
        --设置波防目标
       
        rock.market(surface)
       
        --清空全局经验池
        local rpg_extra = RPG.get('rpg_extra')
        if rpg_extra and rpg_extra.global_pool then
            rpg_extra.global_pool = 0
            RPG.set('rpg_extra', rpg_extra)
        end
        
        if e and e.valid then
            this.treasure_chest_created = true
        end
        e.destroy()
         this.more_biter = 0
    end
end

Event.on_init(on_init)
Event.add(defines.events.on_chunk_generated, on_chunk_generated)
Event.on_nth_tick(60, on_tick)


return Public
