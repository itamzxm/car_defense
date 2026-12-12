-- RPG 主循环：全场景 RPG 事件接线（击杀经验/挖矿/制作/修复/施法/复活/移动回蓝血）＋10 tick 心跳调度。
-- 加载位置：maps/amap/main.lua require（经 rpg/core.lua 拿全量 API）；RPG 系唯一的批量事件注册点。
-- 机制：
--   * tick（on_nth_tick(10)，文件尾）三段分频：10 tick 节拍与 18001 同时整除时分红；每 30 tick 回血回蓝；
--     每 60 tick add_bullet（爆裂弹头节流）＋Casting.auto_cast（周期技能触发链）。
--   * on_entity_died 按 rpg_xp_yield 表发经验；副本 surface 短路（Instance.is_dungeon_surface）防副本刷经验；
--     get_cause_player 表把载具/火车/战斗机器人击杀归因到玩家。
--   * 胶囊与自动施法由 casting.lua 执行，恢复由 player_state.lua 执行。
-- 危险面：
--   * Token.register 发（kill_forces，:105 附近，加载期）：token 序敏感，删/移＝其后 func_token 全体移位。
--   * Event.add 发×14（文件尾集中注册，含 on_player_created 复用 on_player_joined_game）＋on_nth_tick(10)：
--     全是高频/全服事件，动 handler 语义＝全场景 RPG 行为变化。
--   * 经验归因、副本隔离、税入 global_pool 的口径是 wave_defense/tianfu 共同依赖的行为契约，改前对表。

--RPG Modules
local Public = require 'modules.rpg.core'
local Gui = require 'utils.gui'
local Event = require 'utils.event'
local SpamProtection = require 'utils.spam_protection'
local WPT = require 'maps.amap.table'
local WD = require 'modules.wave_defense.table'
local Casting = require 'modules.rpg.casting'
local State = require 'modules.rpg.player_state'
local BiterRolls = require 'modules.wave_defense.biter_rolls'
local Tianfu = require 'maps.amap.tianfu'
local Instance = require 'maps.amap.instance.instance'

local player_loader = {
  'loader',
  'inserter'
}
local Task = require 'utils.task'
local Token = require 'utils.token'
--RPG Settings
local die_cause = Public.die_cause
local nth_tick = Public.nth_tick

--RPG Frames
local main_frame_name = Public.main_frame_name

local floor = math.floor

local sqrt = math.sqrt


local function train_type_cause(cause)
  local players = {}
  if cause.train.passengers then
    for _, player in pairs(cause.train.passengers) do
      players[#players + 1] = player
    end
  end
  return players
end

local function vehicle_players(cause)
  local players = {}
  local driver = cause.get_driver()
  if driver and driver.player then
    players[#players + 1] = driver.player
  end
  local passenger = cause.get_passenger()
  if passenger and passenger.player then
    players[#players + 1] = passenger.player
  end
  return players
end

local get_cause_player = {
  ['character'] = function(cause)
    if not cause.player then
      return
    end
    return {cause.player}
  end,
  ['combat-robot'] = function(cause)
    if not cause.last_user then
      return
    end
    if not game.players[cause.last_user.index] then
      return
    end
    return {game.players[cause.last_user.index]}
  end,
  ['car'] = vehicle_players,
  ['spider-vehicle'] = vehicle_players,
  ['locomotive'] = train_type_cause,
  ['cargo-wagon'] = train_type_cause,
  ['artillery-wagon'] = train_type_cause,
  ['fluid-wagon'] = train_type_cause
}
local kill_forces =
Token.register(
function(data)
  for _,v in pairs(data) do
  if  v and  v.valid then
    v.destroy()
  end
end

end
)

-- 炮塔优先归放置者，其次归最后使用者。无人认领时，两个入口的入池和分配规则不同。
local function award_turret_xp(cause, amount, players)
  if amount then
    local owners = WPT.get().gun_turret
    local owner = owners and owners[cause.unit_number]
    local player = owner and game.players[owner]
    if player and player.valid and player.character and player.character.valid then
      Public.gain_xp(player, amount)
      return
    end
    if cause.last_user and cause.last_user.valid then
      Public.gain_xp(cause.last_user, amount)
      return
    end
  end

  if players then
    local inserted = Public.add_to_global_pool(amount or 0.5, true)
    for _, player in pairs(players) do
      Public.gain_xp(player, inserted, true)
    end
  else
    Public.add_to_global_pool(amount or 0.5, false)
  end
end

local function on_entity_died(event)
  if not event.entity or not event.entity.valid then
    return
  end

  local entity = event.entity

  -- 副本隔离：副本 surface 上的击杀不触发主世界 RPG 经验（避免竞技场等副本刷经验）
  if entity.surface and Instance.is_dungeon_surface(entity.surface.name) then
    return
  end

  --Grant XP for hand placed land mines
  if entity.last_user then
    if entity.type == 'land-mine' then
      if event.cause then
        if event.cause.valid then
          if event.cause.force.index == entity.force.index then
            return
          end
        end
      end
      Public.gain_xp(entity.last_user, 1)
      return
    end
  end

  local rpg_extra = Public.get('rpg_extra')

  if rpg_extra.enable_wave_defense then
    if rpg_extra.rpg_xp_yield['big-biter'] <= 16 then
      local wave_number = WD.get_wave()
      if wave_number >= 1000 then
        rpg_extra.rpg_xp_yield['big-biter'] = 16
        rpg_extra.rpg_xp_yield['behemoth-biter'] = 64
      end
    end
  end

  if not event.cause or not event.cause.valid then
    return
  end

  local cause = event.cause
  local kind = cause.type
  if kind and cause.force.index == 1 and die_cause[kind] then
    local amount = rpg_extra.rpg_xp_yield[entity.name]
    award_turret_xp(cause, amount and amount / 5)
    return
  end

  if cause.force.index == entity.force.index then return end
  local resolve_players = get_cause_player[kind]
  if not resolve_players then return end
  local players = resolve_players(cause)
  if not players or not players[1] then return end

  if die_cause[kind] then
    award_turret_xp(cause, rpg_extra.rpg_xp_yield[entity.name], players)
    return
  end

  for _, player in pairs(players) do
    if game.forces.enemy.get_evolution_factor() >= 0.2 then
      local index = player.index
    end
    local amount = rpg_extra.rpg_xp_yield[entity.name]
    if not amount then
      Public.gain_xp(player, 0.5)
    elseif rpg_extra.turret_kills_to_global_pool then
      local inserted = Public.add_to_global_pool(amount, true)
      Public.gain_xp(player, inserted, true)
    else
      Public.gain_xp(player, amount)
    end
  end
end

local function on_player_repaired_entity(event)
  if math.random(1, 4) ~= 1 then
    return
  end

  local entity = event.entity

  if not entity then
    return
  end

  if not entity.valid then
    return
  end

  if not entity.health then
    return
  end

  local player = game.players[event.player_index]

  if not player or not player.valid or not player.character then
    return
  end

  Public.gain_xp(player, 0.05)

  local repair_speed = Public.get_magicka(player)
  if repair_speed <= 0 then
    return
  end
  entity.health = entity.health + repair_speed
end

local function on_player_rotated_entity(event)
  local player = game.players[event.player_index]

  if not player or not player.valid then
    return
  end
  if not player.character then
    return
  end

  local rpg_t = Public.get_value_from_player(player.index)
  if rpg_t.rotated_entity_delay > game.tick then
    return
  end
  rpg_t.rotated_entity_delay = game.tick + 20
  Public.gain_xp(player, 0.20)
end

local function on_player_changed_position(event)
  local player = game.players[event.player_index]
  if not player or not player.valid then
    return
  end

  -- 副本隔离：副本内移动不获得主世界 RPG 移动经验（用 physical_surface 判断角色真实位置）
  if player.physical_surface and Instance.is_dungeon_surface(player.physical_surface.name) then
    return
  end

  if math.random(1, 64) ~= 1 then
    return
  end
  if not player.character then
    return
  end
  if player.character.driving then
    return
  end
  Public.gain_xp(player, 1.0)
end

local building_and_mining_blacklist = {
  ['tile-ghost'] = true,
  ['entity-ghost'] = true,
  ['item-entity'] = true
}

local function on_player_died(event)
  local player = game.players[event.player_index]

  if not player or not player.valid then
    return
  end

  Public.remove_frame(player)
end

local function on_pre_player_left_game(event)
  local player = game.players[event.player_index]

  if not player or not player.valid then
    return
  end

  Public.remove_frame(player)
end

local function on_pre_player_mined_item(event)
  local entity = event.entity
  if not entity.valid then
    return
  end
  if building_and_mining_blacklist[entity.type] then
    return
  end
  if entity.force.index ~= 3 then
    return
  end
  local player = game.players[event.player_index]

  if not player or not player.valid then
    return
  end

  local surface_name = Public.get('rpg_extra').surface_name


  local rpg_t = Public.get_value_from_player(player.index)
  if rpg_t.last_mined_entity_position.x == entity.position.x and rpg_t.last_mined_entity_position.y == entity.position.y then
    return
  end
  rpg_t.last_mined_entity_position.x = entity.position.x
  rpg_t.last_mined_entity_position.y = entity.position.y

  local distance_multiplier = floor(sqrt(entity.position.x ^ 2 + entity.position.y ^ 2)) * 0.0005 + 1

  local xp_modifier_when_mining = Public.get('rpg_extra').xp_modifier_when_mining

  local xp_amount
  if entity.type == 'resource' then
    xp_amount = 0.9 * distance_multiplier
  else
    xp_amount = (1.5 + entity.max_health * xp_modifier_when_mining) * distance_multiplier/2
  end

  if player.gui.screen[main_frame_name] then
    local f = player.gui.screen[main_frame_name]
    local data = Gui.get_data(f)
    if data and data.exp_gui and data.exp_gui.valid then
      data.exp_gui.caption = floor(rpg_t.xp)
    end
  end

  Public.gain_xp(player, xp_amount)
end

local function on_player_crafted_item(event)
  if not event.recipe.energy then
    return
  end
  local player = game.players[event.player_index]
  if not player or not player.valid then
    return
  end

  if player.cheat_mode then
    return
  end

  local rpg_extra = Public.get('rpg_extra')
  local is_blacklisted = rpg_extra.tweaked_crafting_items
  local tweaked_crafting_items_enabled = rpg_extra.tweaked_crafting_items_enabled

  local item = event.item_stack

  local amount = 0.40 * math.random(1, 2)
  local recipe = event.recipe

  if tweaked_crafting_items_enabled then
    if item and item.valid then
      if is_blacklisted[item.name] then
        amount = 0.2
      end
    end
  end

  local final_xp = recipe.energy * amount

  -- 应用手搓经验倍数（来自学徒天赋等）
  local main_table = WPT.get()
  if main_table.crafting_exp_multiplier and main_table.crafting_exp_multiplier[player.index] then
    final_xp = final_xp * math.min(main_table.crafting_exp_multiplier[player.index],1)
  end

  Public.gain_xp(player, final_xp)
end

local function on_player_respawned(event)
  local player = game.players[event.player_index]
  local rpg_t = Public.get_value_from_player(player.index)
  if not rpg_t then
    Public.rpg_reset_player(player)
    return
  end
  Public.update_player_stats(player)
  Public.draw_level_text(player)
  Public.update_health(player)
  Public.update_mana(player)
end

local function on_player_joined_game(event)
  local player = game.players[event.player_index]
  local rpg_t = Public.get_value_from_player(player.index)
  local rpg_extra = Public.get('rpg_extra')
  if not rpg_t then
    Public.rpg_reset_player(player)
    if rpg_extra.reward_new_players > 10 then
      Public.gain_xp(player, rpg_extra.reward_new_players)
    end
  end
  for _, p in pairs(game.connected_players) do
    Public.draw_level_text(p)
  end
  Public.draw_gui_char_button(player)
  if not player.character then
    return
  end
  Public.update_player_stats(player)
end

local on_player_used_capsule = Casting.use_capsule

local function on_player_changed_surface(event)
  local player = game.get_player(event.player_index)
  Public.draw_level_text(player)
end

local function on_player_removed(event)
  Public.remove_player(event.player_index)
end

local function add_bullet()
  local this=WPT.get()

  for index,turret in pairs(this.turret_rpg) do
    if not turret.valid then
      this.turret_rpg[index]=nil
      break
    end

    local position=turret.position
    local count_all = turret.surface.count_entities_filtered{type=player_loader,position = position, radius = 5, force = "player"}

    if count_all ~=0 then
      turret.destroy()
      this.turret_rpg[index]=nil
    else
      local something = turret.get_inventory(defines.inventory.chest)
      local ammo_name
      for _, item_data in pairs(something.get_contents()) do
        ammo_name=item_data.name
      end
      if ammo_name then 
      turret.insert{name=ammo_name, count = 30}
      end

    end

  end
end

local function tick()
  local ticker = game.tick
  local payout, regenerate = ticker % nth_tick == 0, ticker % 30 == 0
  if not payout and not regenerate then return end

  local players = game.connected_players
  local enable_mana = regenerate and Public.get('rpg_extra').enable_mana
  if payout then Public.global_pool(players, #players) end
  if regenerate then State.regenerate(players, enable_mana) end

  if ticker % 60 == 0 then
    add_bullet()
    for _, player in pairs(players) do
      local event = Casting.auto_cast(player)
      if event then Tianfu.on_player_used_capsule(event) end
    end
  end
end

Event.add(defines.events.on_pre_player_left_game, on_pre_player_left_game)
Event.add(defines.events.on_player_died, on_player_died)
Event.add(defines.events.on_entity_died, on_entity_died)
Event.add(defines.events.on_player_changed_position, on_player_changed_position)
Event.add(defines.events.on_player_crafted_item, on_player_crafted_item)
Event.add(defines.events.on_player_joined_game, on_player_joined_game)
Event.add(defines.events.on_player_created, on_player_joined_game)
Event.add(defines.events.on_player_repaired_entity, on_player_repaired_entity)
Event.add(defines.events.on_player_respawned, on_player_respawned)
Event.add(defines.events.on_player_rotated_entity, on_player_rotated_entity)
Event.add(defines.events.on_pre_player_mined_item, on_pre_player_mined_item)
Event.add(defines.events.on_player_used_capsule, on_player_used_capsule)
Event.add(defines.events.on_player_changed_surface, on_player_changed_surface)
Event.add(defines.events.on_player_removed, on_player_removed)
Event.on_nth_tick(10, tick)



return Public