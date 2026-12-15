-- diff.lua —— amap 难度总控＋全局战绩/游戏币状态中心：60 tick 主循环把波次/在线人数/世界加成折算进 wave_defense 参数，
-- 并承载所有世界共享的战绩表（record/map_record/游戏币/世界加成/存款）。
-- 加载位置：require 'maps.amap.diff' 遍布全库（wave_defense 主控与面板、amap gui/main/tank、各世界模块、game_coin_shop、
--   settle_screen、rocks 系等 20+ 处）——diff.get() 的 map 表是跨模块状态枢纽，map.world（当前世界号）被几乎所有世界模块消费。
-- 危险面：Global.register 2 发——下方 do 块里的空表注册是无操作占位（回调丢弃恢复值），真正的状态载体是 map；
--   事件注册 5 处：on_init、on_nth_tick(60, set_diff)（60-tick 幂等轮询扳机）、on_nth_tick(600, changer_color)、
--   on_player_joined_game、on_space_platform_changed_state（老引擎无此事件时按 defines 探测跳过）；
--   storage 形态：map.game_coin / map.game_coin_waves 被游戏币商店消费、map.world_bonus 被加成结算与面板消费、
--   map.cunkuang（火箭存款）不在 reset_table 内＝跨局保留。
local map = {}
local Public = {}

local Global = require 'utils.global'
local WD = require 'modules.wave_defense.table'
local WPT = require 'maps.amap.table'
-- 无操作占位注册：把空表挂进 storage 又在恢复回调里丢弃——不承载任何状态，仅占一个 storage 键位与一个 Global 注册序位。
-- 勿顺手删除：utils/global 的恢复回调按注册序执行，删/移＝其后注册全体移位。
do
    Global.register({}, function() end)
end
local Func = require 'maps.amap.functions'
local World = require 'maps.amap.world.framework'

local tianfu=require 'maps.amap.tianfu'
local GameCoinNodes = require 'maps.amap.game_coin_nodes'

-- 世界是否仍在役：注册在框架里、且没被 selectable=false 下线。
-- 下线世界（def 仍在、selectable=false）与已删除世界都**不再发放加成、也不再计入难度**，
-- 否则会出现"面板里看不见这关、效果却还在"的幽灵加成（2026-11-22 制作人裁定：
-- 世界下线后其加成必须同步停用，否则后人会把那点残留数值当 BUG 查）。
local function world_is_live(world_id)
    local def = World.get(world_id)
    return def ~= nil and def.selectable ~= false
end

local SOLAR_SYSTEM_EDGE_NAME = 'solar-system-edge'


-- 真正的状态载体：map 表整体入 storage，恢复时换绑本地 upvalue；所有字段经 Public.get() 暴露给全库。
Global.register(
map,
function(tbl)
  map = tbl
end
)


-- 在线有效人数：挂机（afk_time ≥ 36000 tick = 10 分钟）不计；算出来 ≤0 按 1 人计。
local calc_players = Func.calc_players

-- 每满 100 波给 1 枚，一次刷新跨几道 100 门槛就给几枚；波数回退/世界重开不退还、
-- 不重复制币；跨世界余额相加＝总余额（同一份账）。键＝player.name。
-- 幂等：60-tick 轮询（set_diff 末尾）、玩家入场补记、重开倒计时置位（tank.lua）三处
-- 扳机共用本函数，最高波数没变就不发币。函数体内只做表读写，无任何引擎写操作；
-- 到账广播只在倒计时那一处发。
local function settle_game_coin(periodic)
  local w = WD.get('wave_number')
  local wid = map.world
  if not w or not wid then
    return 0
  end
  local players = game.connected_players
  local count = #players
  local stamp = map.coin_settlement_stamp
  if periodic and stamp and stamp.world == wid and stamp.wave == w and stamp.count == count
      and stamp.waves == map.game_coin_waves and stamp.balance == map.game_coin then
    return 0
  end
  map.game_coin = map.game_coin or {}
  map.game_coin_waves = map.game_coin_waves or {}
  local earned = 0
  for _, p in pairs(players) do
    if p and p.valid then
      map.game_coin_waves[p.name] = map.game_coin_waves[p.name] or {}
      local rec = map.game_coin_waves[p.name][wid] or 0
      if w > rec then
        local new_coins = math.floor(w / 100) - math.floor(rec / 100)
        map.game_coin_waves[p.name][wid] = w
        if new_coins > 0 then
          map.game_coin[p.name] = (map.game_coin[p.name] or 0) + new_coins
          earned = earned + new_coins
        end
      end
    end
  end
  -- Publish only after the entire ordered pass succeeds. Persist with the ledger.
  if not stamp or stamp.waves ~= map.game_coin_waves or stamp.balance ~= map.game_coin then
    stamp = {waves = map.game_coin_waves, balance = map.game_coin}
    map.coin_settlement_stamp = stamp
  end
  stamp.world, stamp.wave, stamp.count = wid, w, count
  return earned
end

function Public.settle_game_coin()
  return settle_game_coin()
end

-- 难度主循环（每 60 tick）：进化度削火焰炮上限 → 世界框架 max_flame 覆盖 → ≥1000 波处决生产线 →
-- 折算 threat_gain_multiplier / wave_interval（多条世界专属曲线在末尾整体覆盖通用公式）→ 敌方弹药伤害系数 → 游戏币记波。
local set_diff = function()

  local this = WPT.get()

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

  
    -- diff_k 难度系数恒为 1（历史调参入口）：后文 <0.8 下限与 >3 上限两处夹取均为死代码
local diff_k=1


  local wave_number = WD.get('wave_number')

    -- 野生工业处决线：≥1000 波（世界 6 豁免）一次性摧毁全部生产线 assembler 并关闸，不回滚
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


  if diff_k<=0.8 then diff_k =0.8 end 

  if diff_k >= 3 then diff_k= 3  end

  local player_count = calc_players()
  local wave_defense_table = WD.get_table()
if wave_number< 500 then 
player_count=1
  end

 
  -- 只累计在役世界的系数（见 world_is_live）：下线世界的系数不再抬高难度，
  -- 与「面板看不到它」保持一致
  local total_world_bonus_coefficient = 0
  for world_id, world_data in pairs(map.world_bonus) do
    if type(world_id) == 'number' and world_data and world_data.coefficient and world_is_live(world_id) then
      total_world_bonus_coefficient = total_world_bonus_coefficient + world_data.coefficient
    end
  end
  local world_bonus_difficulty = total_world_bonus_coefficient / 100
  local max_threat = (1.3 + 0.1*player_count + world_bonus_difficulty)*diff_k
    -- 威胁增益 = (1.3 + 0.1×有效人数 + 世界加成系数合计/100) × diff_k，封顶 5
wave_defense_table.threat_gain_multiplier =  math.min(max_threat,5)


    -- 波次间隔通用公式：2420/diff_k − 20×人数（<500 波强制按 1 人计）；下方多条 if 是历次调参补丁
-- （死威胁走 1080 档、世界 6 固定 1080 档、1300~2005 波走 1380 档），最终会被世界专属曲线覆盖
wave_defense_table.wave_interval = 2420/diff_k-player_count*20
  if  wave_defense_table.wave_interval <= 1380 then 
    wave_defense_table.wave_interval=1380/diff_k
  end
  if  wave_defense_table.threat <= 0 then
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

 
 
  local damage_increase = wave_number * 0.001*diff_k
local wave_multiplier = 0.7 + math.floor(wave_number / 500) * 0.5
  local final_damage = (damage_increase + this.enemy_damage_modifier)*wave_multiplier
  if final_damage < 0 then
    final_damage = 0
  end

  game.forces.enemy.set_ammo_damage_modifier("artillery-shell", final_damage*3)
  game.forces.enemy.set_ammo_damage_modifier("melee", final_damage*1.5)
  game.forces.enemy.set_ammo_damage_modifier("biological", final_damage)
    -- 单位群规模写死 128：wave_defense 按群生成时的平均群规模（远高于原版默认，虫海强度来源之一）
wave_defense_table.average_unit_group_size=128

  -- 游戏币 60-tick 轮询记波：Event.on_nth_tick(60, set_diff) 即轮询扳机（幂等，
  -- 见 settle_game_coin 注释；只做表读写，无引擎写操作）
  settle_game_coin(true)
end

-- 头顶自定义头像名单（代码侧常量，与 png/ 目录内实际在位的贴图一一对应）。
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
  map.coin_settlement_stamp = nil
  map.game_coin_waves={}  -- [玩家名] = { [世界号] = 该玩家该世界最高波数 }
  map.game_coin_nodes={}  -- [玩家名][商品id] = 每件累计购买次数
  map.game_coin_spent={}  -- [玩家名][商品id] = 每件累计实付（枚）
  map.edge_reached={}  -- 各世界「飞船抵达星系边缘」记录（集齐全部世界才发终极奖励）
  map.world_bonus={}
  map.all_worlds_3000_rewarded=false
  map.world_13_4000_rewarded=false
  map.world_bonus.start_wave=1500
  map.world_bonus.coefficient_interval=500
  map.world_bonus.max_coefficient=20
  map.world_bonus.base_coefficient=5
  -- World 框架：遍历所有已注册世界初始化 world_bonus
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
    -- 下线世界：即使存档里还记着 unlocked，也不再算出数值（apply 与面板同走这一处判据）
    if not world_is_live(world_id) or not bonus_type or type(world_data) ~= 'table' or not world_data.unlocked then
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

    this.experience_bonus = 0
    
    local modifier_map = {
        character_health_bonus = function(value) force.character_health_bonus = force.character_health_bonus + value end,
        character_inventory_slots_bonus = function(value) force.character_inventory_slots_bonus = force.character_inventory_slots_bonus + value end,
        character_running_speed_modifier = function(value) force.character_running_speed_modifier = force.character_running_speed_modifier + value end,
        mining_drill_productivity_bonus = function(value) force.mining_drill_productivity_bonus = force.mining_drill_productivity_bonus + value end,
        laboratory_productivity_bonus = function(value) force.laboratory_productivity_bonus = force.laboratory_productivity_bonus + value end,
        laboratory_speed_modifier = function(value) force.laboratory_speed_modifier = force.laboratory_speed_modifier + value end,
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
    if not map.world_13_4000_rewarded then
        if map.map_record[13] and map.map_record[13] >= 4000 then
            map.world_13_4000_rewarded = true
        end
    end
end

function Public.has_all_worlds_3000_reward()
    return map.all_worlds_3000_rewarded
end

function Public.has_world_13_4000_reward()
    return map.world_13_4000_rewarded
end



-- /tk 提款命令：只从 map.cunkuang 读/扣；存入端已废弃（rock.lua 的存入逻辑整段注释），新玩家余额恒为 nil。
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


-- UTF-8 感知的彩虹字：arr 是多字节首字节掩码表（0xc0/0xe0/0xf0/0xf8/0xfc），从串尾按字节反推字符边界，
-- 逐字符包上 36 色循环的 [color=#] 标签，整体套 heading-1 字体。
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


-- 头衔渲染维护（每 600 tick）：给 record 名单玩家头顶画称号文本＋定制头像 png；渲染对象失效时销毁重建，
-- 玩家掉线即移出待渲染表；jiyang2017 走专属三连字（难顶/无敌/完美）。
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
  -- An equal-sized roster can still have a new player, including after a join error.
  map.coin_settlement_stamp = nil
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
Event.add(defines.events.on_player_joined_game, on_player_joined_game)

-- 条件注册：老版本引擎无 on_space_platform_changed_state 时整体跳过（星系边缘终极奖励仅在新引擎生效）
if defines.events.on_space_platform_changed_state then
    Event.add(defines.events.on_space_platform_changed_state, on_solar_system_edge_reached)
end

Public.game_coin_nodes = GameCoinNodes

return Public
