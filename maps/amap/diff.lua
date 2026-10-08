local map = {}
local Public = {}

local Global = require 'utils.global'
local WD = require 'modules.wave_defense.table'
local WPT = require 'maps.amap.table'
-- 编号占位桩（2026-09-30 删难度投票系统）：本行原为 require 'modules.difficulty_vote_by_amount'，
-- 该模块顶层的 Global.register 容器编号即在此行落号（运行时探针实测＝33 号，紧邻本文件 34 号）。
-- 存量档 storage.tokens 按注册序编号定位各模块容器数据，此空表注册只占编号、不承载数据，
-- 保住其后全部容器编号不移位（实测直删时存量档 70 秒内 4294 条 nil 字段 traceback，
-- collapse/enemy_arty/diff 全炸）。空表永不写入；桩属注册机制本身，非旧存档兼容层。
do
    Global.register({}, function() end)
end
local Func = require 'maps.amap.functions'
local World = require 'maps.amap.world.framework'

local tianfu=require 'maps.amap.tianfu'
-- 施工报批单 R2：节点定义表 require（写法照上方既有风格）。game_coin_nodes.lua 为纯数据＋取价校验，
-- 其自身只 require basic_markets（装载期静态表，无环）；本行不做任何注册、不改 R1 已验收代码。
local GameCoinNodes = require 'maps.amap.game_coin_nodes'

-- 终极奖励（开局天赋+1）新触发条件：玩家坐飞船抵达星系边缘。
-- 星系边缘在太空时代中的 space-location 原型名；若版本变动可在此处修正。
local SOLAR_SYSTEM_EDGE_NAME = 'solar-system-edge'


Global.register(
map,
function(tbl)
  map = tbl
end
)


local function calc_players()
  local players = game.connected_players
  local total = 0
  for i = 1, #players do
    local player = players[i]
    if player.afk_time < 36000 then
      total = total + 1
    end
  end
  if total <= 0 then
    total = 1
  end
  return total
end

-- 游戏币结算（施工报批单 R1；ECON-IMPL 2026-10-08 制作人重锚：门槛 1000→100，原话「游戏币价值下降10倍，
-- 但是改为每100波一个」）：按（玩家×世界）记该玩家见过的最高波数，只涨不降；
-- 每满 100 波给 1 枚，一次刷新跨几道 100 门槛就给几枚；波数回退/世界重开不退还、
-- 不重复制币；跨世界余额相加＝总余额（同一份账）。键＝player.name。
-- 幂等：60-tick 轮询（set_diff 末尾）、玩家入场补记、重开倒计时置位（tank.lua）三处
-- 扳机共用本函数，最高波数没变就不发币。函数体内只做表读写，无任何引擎写操作；
-- 到账广播只在倒计时那一处发。
-- reset_table 骨架只在新存档 on_init 链执行，存量存档不跑它 ⇒ 消费点一律 or {} 兜底，
-- 严禁裸下标（cunkuang 式 nil-index 崩服先例）。
local function settle_game_coin()
  local w = WD.get('wave_number')
  local wid = map.world
  if not w or not wid then
    return 0
  end
  map.game_coin = map.game_coin or {}
  map.game_coin_waves = map.game_coin_waves or {}
  local earned = 0
  for _, p in pairs(game.connected_players) do
    if p and p.valid then
      map.game_coin_waves[p.name] = map.game_coin_waves[p.name] or {}
      local rec = map.game_coin_waves[p.name][wid] or 0
      if w > rec then
        -- ⚠️ 本行 100＝游戏币记波门槛（制作人 2026-10-08 重锚＝每 100 波 1 枚）；
        --    下方 set_diff 里 wave_number>=1000 是野 Factorio 解锁阈值，与本链无关，禁混改。
        local new_coins = math.floor(w / 100) - math.floor(rec / 100)
        map.game_coin_waves[p.name][wid] = w
        if new_coins > 0 then
          map.game_coin[p.name] = (map.game_coin[p.name] or 0) + new_coins
          earned = earned + new_coins
        end
      end
    end
  end
  return earned
end
-- tank.lua 可见性：本文件既有公开方式＝挂 Public 表（:217 Public.png_avatars、
-- function Public.* 先例），tank.lua :4 已 require 本模块（local diff），调 diff.settle_game_coin()。
Public.settle_game_coin = settle_game_coin

local set_diff = function()

  local this = WPT.get()

--make_game_mode()
--  if map.world==6 then 
   -- this.max_flame=14
  --end
  local enemy = game.forces.enemy
  if  enemy.get_evolution_factor() >= 0.5 and this.max_flame == 20 then
    this.max_flame=16
  end
  if  enemy.get_evolution_factor() >= 0.9 and this.max_flame == 16 then
    this.max_flame=12
  end

  -- World 框架：max_flame 从各世界模块的 max_flame 字段查询
  local flame_from_framework = World.get_field(this.world_number, 'max_flame')
  if flame_from_framework ~= nil then
    this.max_flame = flame_from_framework
  end

  
  -- 难度系数恒 1（2026-09-30 难度投票系统整体删除：现网实况=简单档 index=1，
  -- 即本地默认值 diff_k=1，原三档判断分支随系统一并移除，零体感保留）
  local diff_k=1

 --if not this.player_diff[this.car_index] then return  end
 -- diff_k=diff_k+this.player_diff[this.car_index]

  local wave_number = WD.get('wave_number')

  if  this.enable_wild_factorio and wave_number>=1000 and map.world~=6  then
    local production = WPT.get_production_table()
    for key, factory in pairs(production.assemblers) do
      local entity = factory.entity
      if entity and entity.valid then
        entity.destructible = true
        entity.die()
      end
    end
    this.productionsphere.experience = {}
    this.productionsphere.assemblers = {}
    this.productionsphere.groups = {}
    this.enable_wild_factorio =false
    game.print({"amap.biter_kill_factorio"})
  end


 -- if wave_number>=2000 and map.rocket_diff then
    --diff_k=diff_k-this.times*0.01 --暂且不做调整
 -- end
  if diff_k<=0.8 then diff_k =0.8 end 

  if diff_k >= 3 then diff_k= 3  end

  local player_count = calc_players()
  local wave_defense_table = WD.get_table()
if wave_number< 500 then 
player_count=1
  end

 
  local total_world_bonus_coefficient = 0
  for world_id, world_data in pairs(map.world_bonus) do
    if type(world_id) == 'number' and world_data and world_data.coefficient then
      total_world_bonus_coefficient = total_world_bonus_coefficient + world_data.coefficient
    end
  end
  local world_bonus_difficulty = total_world_bonus_coefficient / 100
  local max_threat = (1.3 + 0.1*player_count + world_bonus_difficulty)*diff_k
  wave_defense_table.threat_gain_multiplier =  math.min(max_threat,5)


  wave_defense_table.wave_interval = 2420/diff_k-player_count*20
  if  wave_defense_table.wave_interval <= 1380 then 
    wave_defense_table.wave_interval=1380/diff_k
  end
  if  wave_defense_table.threat <= 0 then--or wave_defense_table.active_biter_count <= 10 
  if wave_number>= 500 then 
   wave_defense_table.wave_interval = 1080/diff_k
  else 
      wave_defense_table.wave_interval = 1080/diff_k
   end
 
end

if map.world==6 then 
  wave_defense_table.wave_interval=1080/diff_k
end

if wave_defense_table.wave_interval<=1080 then 
  wave_defense_table.wave_interval=1080/diff_k
end

if wave_number>= 1300 and wave_number <=2005 then
  wave_defense_table.wave_interval = 1380/diff_k
end

-- 世界专属波次间隔曲线（框架字段 wave_interval_segments，纯数据表）。
-- 放在通用逻辑最末尾：该字段一旦定义即为该世界节奏的唯一权威，通用的 1080/1380/强制段全部作废。
-- 未定义该字段的世界（1~14、竞技场）不进入本分支，节奏完全不变。
-- 数据格式：
--   数组部分  { {hi=波次上界, interval=该段间隔tick}, ... }  按 wave_number < hi 顺序命中
--   tail_interval  超出最后一段后的固定间隔
--   diff_k_cap     参与除法的 diff_k 上限（超过部分不再压缩间隔）
--   min_interval   间隔硬下限，防止极端难度把节奏压成空转
local wi_segments = World.get_field(map.world, 'wave_interval_segments')
if wi_segments then
  local interval = wi_segments.tail_interval
  for _, seg in ipairs(wi_segments) do
    if wave_number < seg.hi then
      interval = seg.interval
      break
    end
  end
  local k = diff_k
  if wi_segments.diff_k_cap and k > wi_segments.diff_k_cap then
    k = wi_segments.diff_k_cap
  end
  interval = interval / k
  if wi_segments.min_interval and interval < wi_segments.min_interval then
    interval = wi_segments.min_interval
  end
  wave_defense_table.wave_interval = interval
end

-- if wave_number<= 800 then
--   wave_defense_table.wave_interval = wave_defense_table.wave_interval +600
-- end
 
 
  local damage_increase = wave_number * 0.001*diff_k
local wave_multiplier = 0.7 + math.floor(wave_number / 500) * 0.5
  local final_damage = (damage_increase + this.enemy_damage_modifier)*wave_multiplier
  if final_damage < 0 then
    final_damage = 0
  end

  game.forces.enemy.set_ammo_damage_modifier("artillery-shell", final_damage*3)
  game.forces.enemy.set_ammo_damage_modifier("melee", final_damage*1.5)
  game.forces.enemy.set_ammo_damage_modifier("biological", final_damage)
  wave_defense_table.average_unit_group_size=128--math.floor(728/(wave_defense_table.wave_interval/120))
  --wave_defense_table.wave_interval=600

  -- 游戏币 60-tick 轮询记波：Event.on_nth_tick(60, set_diff) 即轮询扳机（幂等，
  -- 见 settle_game_coin 注释；只做表读写，无引擎写操作）
  settle_game_coin()
end

-- 头顶自定义头像名单（代码侧常量，与 png/ 目录内实际在位的贴图一一对应）。
-- 绘制点 changer_color 只读这张表，不读存档里持久化的 map.png 副本：老档 map.png 里挂着的死键
-- （贴图已被移除的玩家名字）由消费点自然忽略，不写任何清洗、迁移、兼容层。
-- HY-1989 的贴图因内容不合规已下架，故不在本名单内，也不得恢复该图或为它补图。
local png_avatars = {
  xiaoxing = true,
  daoting = true,
  shawnk = true,
  aceshotter = true,
  noneofone = true,
  wux2000 = true,
  s695922378 = true,
  tianyuyu = true,
  itam = true,
  Winnie_Bin = true,
  ['18833654531'] = true,
  yys666888 = true,
  goldlzh = true,
  jiaoziai = true,
  kissblades = true,
  SlouchyQuill507 = true,
  ['1havedone'] = true
}
Public.png_avatars = png_avatars

function Public.reset_table()
  map.sum=0
  map.win=0
  map.gg=0

  map.diff=1

  map.pay_coin=8
  map.pay_xp=2

  map.world=1
  map.max_world=15
  map.world_number=15

  map.record={}
  map.color={}
  map.text={}
  
  map.record['mstsc']='赞助玩家'
  map.record['Wheneverlethe']='单通困难'
  map.record['xiaoyaoda']='单通简单'
  map.record['shawnk']='机械神教'
  map.record['itam']='宇智波鼬'
  map.record['noneofone']='单人永生'
  map.record['aceshotter']='群管理员'
  map.record['linhu66']='服主'
  map.record['HY-1989']='寂寞无敌'
  map.record['Prosics']='无敌骏马'
  map.record['wux2000']='要你命2000'
  map.record['jiyang2017']='神秘玩家'
  map.record['Winnie_Bin']='垃圾佬'
  map.record['wows']='BUG测试员'
  map.record['stdioha']='^^^^'
  map.record['18833654531']='p社玩家'
  map.record['s695922378']='赏金猎人'
  map.record['youjing']='只吃鱼'
  map.record['tianyuyu']='不想看报错'
  map.record['LymBAOBEI']='PK虎虎'
  map.record['daoting']='道兄'
  map.record['2351472480']='二次元'
  map.record['stevenand123']='机械核心'
  map.record['yys666888']='又菜又爱玩'
  map.record['goldlzh']='摸摸鱼鱼鱼'
  map.record['jiaoziai']='大方承认吧'
  map.record['kissblades']='雷火建'
  map.record['SlouchyQuill507']='电量满满'
  map.record['smqdyxgc']='我gaygay的'
  map.record['1havedone']='绝不可能'
  map.record['xiaoxing']='我迪迦在东北'
   

  map.png={}
  for name in pairs(png_avatars) do map.png[name]=true end
   
  map.map_record={}
  map.game_coin={}        -- [玩家名] = 游戏币余额
  map.game_coin_waves={}  -- [玩家名] = { [世界号] = 该玩家该世界最高波数 }
  map.game_coin_nodes={}  -- [玩家名] = { [节点id] = 已购次数/层数 }（ECON-IMPL 商店模型：一次购买＝一层）
  map.game_coin_spent={}  -- [玩家名] = { [节点id] = 该件累计实付枚数 }（ECON-IMPL：累计满 10 枚＝解锁下一级；
                          -- 记账＝历史实付，人工调价不回改已花账。⛔铁律：存量档无此键＝消费点 or {} 消化，零迁移）
  map.edge_reached={}  -- 各世界「飞船抵达星系边缘」记录（集齐全部世界才发终极奖励）
  map.world_bonus={}
  map.all_worlds_3000_rewarded=false
  map.world_13_4000_rewarded=false
  map.world_bonus.start_wave=1500
  map.world_bonus.coefficient_interval=500
  map.world_bonus.max_coefficient=20
  map.world_bonus.base_coefficient=5
  -- World 框架：遍历所有已注册世界初始化 world_bonus
  -- （修复原 for i=1,12 bug：漏 13/14，且未来新世界也自动覆盖）
  local registered_worlds = World.get_registered_worlds()
  for _, world_id in ipairs(registered_worlds) do
    map.world_bonus[world_id] = {
      unlocked=false,
      coefficient=0,
      max_wave=0
    }
  end
  
  map.world_bonus_types={}
  map.world_bonus_types[1]={
    name='mining_drill_productivity_bonus',
    force_modifier='mining_drill_productivity_bonus',
    base_value=0.05,
    max_value=0.3
  }
  map.world_bonus_types[2]={
    name='character_inventory_slots_bonus',
    force_modifier='character_inventory_slots_bonus',
    base_value=10,
    max_value=50
  }
  map.world_bonus_types[3]={
    name='laboratory_productivity_bonus',
    force_modifier='laboratory_productivity_bonus',
    base_value=0.05,
    max_value=0.25
  }
  map.world_bonus_types[6]={
    name='experience_bonus',
    custom_type='function',
    base_value=0.03,
    max_value=0.2
  }
  -- world 7（异次元大逃杀）已禁用，其移动速度加成已转移到世界16，见 World 框架 world_bonus_type
  -- world 8（异次元空间）已禁用：selectable=false + joins_solar_system_edge=false，
  --   其跟随机器人数量加成（following_robot_count_modifier）一并作废、不转移（用户仅要求禁用该世界）
  -- map.world_bonus_types[8]={
  --   name='following_robot_count_modifier',
  --   force_modifier='following_robot_count_modifier',
  --   base_value=3,
  --   max_value=20
  -- }
  map.world_bonus_types[9]={
    name='laboratory_speed_bonus',
    force_modifier='laboratory_speed_modifier',
    base_value=0.1,
    max_value=0.4
  }
  map.world_bonus_types[10]={
    name='damage_bonus',
    custom_type='function',
    base_value=0.03,
    max_value=0.2
  }
  map.world_bonus_types[11]={
    name='worker_robot_speed_bonus',
    force_modifier='worker_robot_speed',
    base_value=0.05,
    max_value=0.40
  }
  map.world_bonus_types[12]={
    name='turret_attack_bonus',
    custom_type='function',
    base_value=0.05,
    max_value=0.25
  }

  map.rocket_diff=true
end

--==============================================================================
-- 通关奖励数值计算（所有世界通用，声明式二选一）
--
--   A) 插值模式（默认）：base_value → max_value 在 coefficient 5→20 之间线性插值，
--      天然封顶 max_value。世界 1-12 沿用，行为不变。
--   B) 线性增长模式（world_bonus_type 声明 growth_value 时启用）：
--          bonus = base_value + growth_value * 档数
--          档数  = floor((历史最高波数 - 解锁波数) / 增档间隔)
--      档数直接由 max_wave 推导，不受 coefficient 上限（20）截断；
--      若同时声明 max_value 则以其封顶，**未声明 max_value 即不设上限**。
--
-- 两种模式都只按「历史最高波数」计算，取最高值而非累加，绝不跨局叠加。
-- 返回：bonus_value（未解锁时为 nil）, bonus_type
--==============================================================================
function Public.get_world_bonus_value(world_id, world_data)
    local bonus_type = World.get_field(world_id, 'world_bonus_type') or map.world_bonus_types[world_id]
    if not bonus_type or type(world_data) ~= 'table' or not world_data.unlocked then
        return nil, bonus_type
    end

    local bonus_value
    if bonus_type.growth_value then
        local start_wave = World.get_field(world_id, 'world_bonus_start_wave') or map.world_bonus.start_wave
        local interval = World.get_field(world_id, 'world_bonus_interval') or map.world_bonus.coefficient_interval
        local steps = 0
        if interval and interval > 0 then
            steps = math.floor(math.max(0, (world_data.max_wave or 0) - start_wave) / interval)
        end
        bonus_value = (bonus_type.base_value or 0) + bonus_type.growth_value * steps
        if bonus_type.max_value then
            bonus_value = math.min(bonus_value, bonus_type.max_value)
        end
    else
        if not bonus_type.max_value then
            return nil, bonus_type
        end
        bonus_value = bonus_type.base_value + (bonus_type.max_value - bonus_type.base_value) *
            ((world_data.coefficient - map.world_bonus.base_coefficient) /
             (map.world_bonus.max_coefficient - map.world_bonus.base_coefficient))
    end

    return math.floor(bonus_value * 100 + 0.5) / 100, bonus_type
end

function Public.apply_world_bonuses()
    local this = WPT.get()
    local force = game.forces.player

    -- 重置自定义加成（force修饰符已被f.reset()清零，但this中的自定义字段需要手动重置）
    this.experience_bonus = 0
    
    local modifier_map = {
        character_health_bonus = function(value) force.character_health_bonus = force.character_health_bonus + value end,
        character_inventory_slots_bonus = function(value) force.character_inventory_slots_bonus = force.character_inventory_slots_bonus + value end,
        character_running_speed_modifier = function(value) force.character_running_speed_modifier = force.character_running_speed_modifier + value end,
        mining_drill_productivity_bonus = function(value) force.mining_drill_productivity_bonus = force.mining_drill_productivity_bonus + value end,
        laboratory_productivity_bonus = function(value) force.laboratory_productivity_bonus = force.laboratory_productivity_bonus + value end,
        laboratory_speed_modifier = function(value) force.laboratory_speed_modifier = force.laboratory_speed_modifier + value end,
        -- 跟随机器人数量上限（原世界8「异次元空间」，现世界17「网格战争」通关奖励）。
        -- 2.1.12 真实属性是整数 force.maximum_following_robot_count；
        -- 旧写法 force.follower_robot_count_modifier 属性根本不存在，会崩（RCON 实测）。
        following_robot_count_modifier = function(value) force.maximum_following_robot_count = force.maximum_following_robot_count + math.floor(value + 0.5) end,
        worker_robot_speed = function(value) force.worker_robots_speed_modifier = force.worker_robots_speed_modifier + value end,
        turret_attack_bonus = function(value) force.set_turret_attack_modifier('gun-turret', force.get_turret_attack_modifier('gun-turret') + value) end,
        laser_turret_damage_modifier = function(value) force.set_turret_attack_modifier('laser-turret', force.get_turret_attack_modifier('laser-turret') + value) end,
    }
    
    local custom_bonus_map = {
        experience_bonus = function(value) this.experience_bonus = (this.experience_bonus or 0) + value end,
        damage_bonus = function(value) Func.set_force_damage_modifier(force, value) end,
        turret_attack_bonus = function(value) force.set_turret_attack_modifier('gun-turret', force.get_turret_attack_modifier('gun-turret') + value) end,
        -- 世界19「机械峡谷」通关奖励：通关（2000波）后起始物资增加传说建造机器人
        -- （+5，此后每 400 波再多 +1；线性增长不封顶，按历史最高波数计算不叠加，
        --  每次开图时对所有地图在线玩家发放）
        starting_legendary_robot = function(value)
            local count = math.floor(value + 0.5)
            if count <= 0 then return end
            for _, p in pairs(game.connected_players) do
                if p and p.valid and p.character and p.character.valid then
                    p.insert({name = 'construction-robot', count = count, quality = 'legendary'})
                end
            end
        end,
        -- 世界21「熔岩之心」通关奖励：新开图每个玩家独立按概率获得 1 个铸造机，
        -- 初始 10%（1500 波解锁），历史最高波数每多 500 波 +2%
        -- （value 为概率小数，由 get_world_bonus_value 线性增长模式统一计算；
        --  与其他 custom 奖励同走 apply_world_bonuses 统一路径，所有地图开图生效）
        foundry_chance_bonus = function(value)
            local p = math.floor(value * 100 + 0.5)
            if p <= 0 then return end
            for _, pl in pairs(game.connected_players) do
                if pl and pl.valid and pl.character and pl.character.valid then
                    if math.random(1, 100) <= p then
                        pl.insert({name = 'foundry', count = 1})
                        pl.print({'amap.world21_foundry_reward', p}, {r = 0.4, g = 1, b = 0.4})
                    end
                end
            end
        end,
    }
    
    for world_id, world_data in pairs(map.world_bonus) do
        if type(world_data) == "table" and world_data.unlocked and world_data.coefficient > 0 then
            -- 数值统一由 get_world_bonus_value 计算（插值模式 / 线性增长模式二选一）
            local bonus_value, bonus_type = Public.get_world_bonus_value(world_id, world_data)

            if bonus_type and bonus_value then
                if bonus_type.force_modifier and modifier_map[bonus_type.force_modifier] then
                    modifier_map[bonus_type.force_modifier](bonus_value)
                elseif bonus_type.custom_type == 'function' and custom_bonus_map[bonus_type.name] then
                    custom_bonus_map[bonus_type.name](bonus_value)
                end
            end
        end
    end
end

function Public.check_all_worlds_3000()
    -- 世界13达4000波奖励：首次建车送传说木箱（独立于终极奖励，条件不变）
    if not map.world_13_4000_rewarded then
        if map.map_record[13] and map.map_record[13] >= 4000 then
            map.world_13_4000_rewarded = true
        end
    end
    -- 终极奖励「开局天赋+1」的触发条件已从「所有世界达4000波」改为
    -- 「每个世界各用飞船抵达一次星系边缘」，由 on_space_platform_changed_state 事件
    -- 逐世界记入 map.edge_reached，集齐全部世界后设置 map.all_worlds_3000_rewarded
    -- （见本文件底部 on_solar_system_edge_reached）。
end

function Public.has_all_worlds_3000_reward()
    return map.all_worlds_3000_rewarded
end

function Public.has_world_13_4000_reward()
    return map.world_13_4000_rewarded
end



commands.add_command(
    'tk',
    '从你的火箭账户中提款',
    function(cmd)
        local player = game.player

        if not player or not player.valid or not player.character then
            return
        end
        if not map.cunkuang[player.name] then 
          player.print({'amap.no_coins_deposited'})
         return
       end

        local param = cmd.parameter
        if not param then
          if map.cunkuang[player.name] then 
            player.print('你的存款为'..map.cunkuang[player.name])
         end
            return
        end

        if param == '' then
          if map.cunkuang[player.name] then 
            player.print('你的存款为'..map.cunkuang[player.name])
         end
            return
        end

        local data = {
            player = player,
            target = target
        }
            local coin = tonumber(param)
            if not coin then
              player.print({'amap.invalid_number_input'})
              return
            end
            if  coin <= 1 then
              player.print('你的存款为'..map.cunkuang[player.name])
              return 
            end
            coin = math.floor(coin)


            local index=player.index
            if not map.cunkuang[player.name] then 
               player.print({'amap.no_coins_deposited'})
              return
            end
            if map.cunkuang[player.name]>=coin then
              player.insert{name='coin',count=coin}
              map.cunkuang[player.name]=map.cunkuang[player.name]-coin
              player.print('提款成功,提款金额为：'..coin..'你的存款总额为：'..map.cunkuang[player.name]..'金币')
         
            else
player.print('你没有足够的钱,你的存款总额为：'..map.cunkuang[player.name]..'金币')

            end
           -- player.play_sound {path = 'utility/scenario_message', volume_modifier = 1}
      
    end
)

commands.add_command(
'itam',
'如果你需要，可以再多选1个天赋',
function()
  local player = game.player
  if player then
    if player ~= nil then
      p = player.print
      local player_name =player.name
      for key, value in pairs(map.record) do 
          if key == player_name then
            local this = WPT.get()
            -- 检查玩家当前天赋次数是否为0
            if not this.tianfu_count[player.index] or this.tianfu_count[player.index] <= 0 then
              p("你没有可用的天赋次数！", {r = 1, g = 0.5, b = 0})
              return
            end
            if not this.tianfu[player.name] then
              this.tianfu[player.name]= 1
              tianfu.get_new_tianfu(player)
              this.tianfu_count[player.index]=this.tianfu_count[player.index]-1
              p("成功添加额外天赋！剩余次数："..this.tianfu_count[player.index], {r = 0.5, g = 1, b = 0.5})
            end
          end 
      end     
    end
  end
end
)



commands.add_command(
'off_rocket_diff',
'off_rocket_diff,to adoive the game too hard',
function()
  local player = game.player
  if player then
    if player ~= nil then
      p = player.print
      if not player.admin then
        p({'amap.no_amdin'})
        return
      end
      map.rocket_diff=false
      p({'amap.off_rocket_diff_over'})
    end
  end
end
)


local function rainbow_text(str) 
  local len = #str; 
  local left = len; 
  local cnt = 0; 
  local arr={0,0xc0,0xe0,0xf0,0xf8,0xfc}; 
  local indx = -left; 
  local newstr = ""; 
  local colors_count = 36

  local colors={
    'E99696','E9A296','E9AF96','E9BB96','E9C896','E9D496','E9E096','E5E996','D8E996','CCE996','BFE996','B3E996','A6E996','9AE996','96E99E','96E9AB','96E9B7','96E9C3','96E9D0','96E9DC','96E9E9','96DCE9','96D0E9','96C3E9','96B7E9','96ABE9','969EE9','9A96E9','A696E9','B396E9','BF96E9','CC96E9','D896E9','E596E9','E996E0','E996D4','E996C8','E996BB','E996AF','E996A2',
  }
  while left ~= 0 do 
      local tmp=string.byte(str,-left); 
      local i=#arr; 
      while i > 0 do 
          if tmp>=arr[i] then  
              left=left-i; 
              break; 
          end 
          i=i-1;             
      end 
      if i == 0 then
          left = left - 1
      end
      local substr = string.sub(str,indx,-left - 1); 
      local color_index = (cnt % colors_count) + 1
      local color=colors[color_index]
      newstr = newstr .. '[color=#' .. color ..']' .. substr.. '[/color]'; 
      indx = -left; 
      cnt=cnt+1; 
  end 
newstr = '[font=heading-1]' .. newstr .. '[/font]'
  return newstr; 
end

local on_init = function()
  Public.reset_table()
end

function Public.get(key)
  if key then
    return map[key]
  else
    return map
  end
end

local function out_info(player)
    local map_data = Public.get()
    player.print({'amap.game_shuju', map_data.sum, map_data.win, map_data.gg, map_data.diff})
    player.print({'amap.map_shuju', {'amap.world_name_' .. map_data.world}})
    local best_record = map_data.map_record[map_data.world]
    if best_record == nil then
        best_record = 0
    end
    player.print({'amap.best_record', best_record})
end

function Public.game_info()
    for k, player in pairs(game.connected_players) do
        out_info(player)
    end
end


local function changer_color()
  for k,player in pairs(map.color) do
    if player.valid then
    if player.connected then
      if  player.character and  player.character.valid then
        if not map.text[player.name] then
          map.text[player.name] =
          rendering.draw_text {
            text = '[' .. map.record[player.name] .. ']',
            surface = player.physical_surface,
               target =
            {
                entity = player.character,
                offset = { 0, -3.5 },
            },
            color = {
              r = player.color.r * 0.6 + 0.25,
              g = player.color.g * 0.6 + 0.25,
              b = player.color.b * 0.6 + 0.25,
              a = 1
            },
            players = players,
            scale = 1.00,
            font = 'default-large-semibold',
            alignment = 'center',
            scale_with_zoom = false
          }

          
         if png_avatars[player.name] and player.name ~= 'jiyang2017' then
          rendering.draw_sprite {
            sprite = 'file/png/' .. player.name.. '.png',
            surface = player.physical_surface,
            target = player.character,
            x_scale = 0.6,
            y_scale = 0.6,
            render_layer = "resource"
          }
        end

        if player.name == 'jiyang2017' then
          rendering.draw_text {
            text = '难顶',
            surface = player.physical_surface,
            target = {
                entity = player.character,
                offset = { -1.5, -2.5 },
            },
            color = {
              r = 1,
              g = 1,
              b = 1,
              a = 1
            },
            outline_color = {
              r = 0,
              g = 0,
              b = 0,
              a = 1
            },
            players = players,
            scale = 1.2,
            font = 'default-large-semibold',
            alignment = 'center',
            scale_with_zoom = false
          }

          rendering.draw_text {
            text = '无敌',
            surface = player.physical_surface,
            target = {
                entity = player.character,
                offset = { 1.5, -2.5 },
            },
            color = {
              r = 1,
              g = 1,
              b = 1,
              a = 1
            },
            outline_color = {
              r = 0,
              g = 0,
              b = 0,
              a = 1
            },
            players = players,
            scale = 1.2,
            font = 'default-large-semibold',
            alignment = 'center',
            scale_with_zoom = false
          }

          rendering.draw_text {
            text = '完美',
            surface = player.physical_surface,
            target = {
                entity = player.character,
                offset = { 0, 1 },
            },
            color = {
              r = 1,
              g = 1,
              b = 1,
              a = 1
            },
            outline_color = {
              r = 0,
              g = 0,
              b = 0,
              a = 1
            },
            players = players,
            scale = 1.2,
            font = 'default-large-semibold',
            alignment = 'center',
            scale_with_zoom = false
          }
        end
      
        
        end
        if not map.text[player.name].valid then
          map.text[player.name].destroy()
          map.text[player.name]=nil
        end
      end
    else
      player=nil
      map.color[k]=nil
    end
  end
  end
end


local function on_player_joined_game(event)
  local player = game.players[event.player_index]
  if map.record[player.name] then
    map.color[#map.color+1]=player
    text=player.name .. ' ' .. map.record[player.name] .. ' 加入了游戏，你可以输入/itam，多选择1个天赋'
    eng_text='super player ' .. player.name .. " join the game"
    game.print(rainbow_text(text))
    game.print(rainbow_text(eng_text))
  end
  changer_color()
  -- 入场补记：新玩家加入即把本（玩家×世界）最高波数补记一发（同一幂等函数，不多发币）
  settle_game_coin()
 
  
end

local function on_player_changed_position(event)

  local player = game.players[event.player_index]
    if player.character == nil then
    return
   end

--  if  map.text[player.name] then
   -- local random = math.random(1, 5)
   --    if random == 1 then
  -- local surface=player.physical_surface
 -- player.physical_surface.create_entity({name = "water-splash", position = player.physical_position})
     --  end
  --end
   -- if not map.text[player.name] then return false end
        --  local random = math.random(1, 5)
        --  if random == 1 then
            
      --  end
end

-- 终极奖励触发：每个世界各用飞船抵达一次星系边缘（集齐全部世界才发奖励）
local function on_solar_system_edge_reached(event)
    -- 已达成则跳过，避免重复触发/打印
    if map.all_worlds_3000_rewarded then
        return
    end

    local platform = event.platform
    if not platform or not platform.valid then
        return
    end

    -- 仅当平台停靠在「星系边缘」时才算数
    local loc = platform.space_location
    if not loc or loc.name ~= SOLAR_SYSTEM_EDGE_NAME then
        return
    end

    -- 必须确认有玩家正乘坐该平台抵达（而非无人货运平台）
    local player_aboard = false
    for _, p in pairs(game.players) do
        if p.valid and p.connected and p.surface and p.surface.platform == platform then
            player_aboard = true
            break
        end
    end
    if not player_aboard then
        return
    end

    -- 记入当前世界（与 map.map_record[map.world] 的归属规则一致）
    map.edge_reached[map.world] = true

    -- 检查是否全部世界都已抵达过星系边缘
    -- World 框架：动态查询所有 joins_solar_system_edge=true 的世界
    local edge_worlds = World.query('joins_solar_system_edge', true)
    local all_reached = true
    for _, world_id in ipairs(edge_worlds) do
        if not map.edge_reached[world_id] then
            all_reached = false
            break
        end
    end

    if all_reached then
        map.all_worlds_3000_rewarded = true
        game.print({'amap.all_worlds_3000_announce'})
    end
end

local Event = require 'utils.event'
Event.on_init(on_init)
Event.on_nth_tick(60, set_diff)
Event.on_nth_tick(600, changer_color)
--Event.add(defines.events.on_player_respawned, on_player_respawned)
Event.add(defines.events.on_player_joined_game, on_player_joined_game)
--Event.add(defines.events.on_player_changed_position, on_player_changed_position)

-- 仅当太空时代 DLC 提供该事件时才注册（本场景已依赖太空时代，此处为安全保护）
if defines.events.on_space_platform_changed_state then
    Event.add(defines.events.on_space_platform_changed_state, on_solar_system_edge_reached)
end

-- 施工报批单 R2 读取辅助：节点定义表透传给消费侧（tank.lua item_build_car 发放段经 diff.game_coin_nodes 取用）。
-- 只加挂载点，不触碰 settle_game_coin（:59-86）/三键骨架（reset_table 内 :318-320）/轮询与入场补记（R1 已验收段）。
Public.game_coin_nodes = GameCoinNodes

return Public
