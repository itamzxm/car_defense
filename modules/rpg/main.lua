-- RPG 主循环：全场景 RPG 事件接线（击杀经验/挖矿/制作/修复/施法/复活/移动回蓝血）＋10 tick 心跳调度。
-- 加载位置：maps/amap/main.lua require（经 rpg/core.lua 拿全量 API）；RPG 系唯一的批量事件注册点。
-- 机制：
--   * tick（on_nth_tick(10)，文件尾）三段分频：每 18001 tick 跑 global_pool 分红；每 30 tick 回血回蓝；
--     每 60 tick add_bullet（爆裂弹头节流）＋auto_skill（周期技能触发链）。
--   * on_entity_died 按 rpg_xp_yield 表发经验；副本 surface 短路（Instance.is_dungeon_surface）防副本刷经验；
--     get_cause_player 表把载具/火车/战斗机器人击杀归因到玩家。
--   * on_player_used_capsule＝施法入口：按胶囊 entityName 查 Spells.handlers 调度（统一签名）。
-- 危险面：
--   * Token.register 发（kill_forces，:105 附近，加载期）：token 序敏感，删/移＝其后 func_token 全体移位。
--   * Event.add 发×14（文件尾集中注册，含 on_player_created 复用 on_player_joined_game）＋on_nth_tick(10)：
--     全是高频/全服事件，动 handler 语义＝全场景 RPG 行为变化。
--   * 经验归因、副本隔离、税入 global_pool 的口径是 wave_defense/tianfu 共同依赖的行为契约，改前对表。

--RPG Modules
local Public = require 'modules.rpg.core'
local Spells = Public.spells
local Gui = require 'utils.gui'
local Event = require 'utils.event'
local Color = require 'utils.color_presets'
local SpamProtection = require 'utils.spam_protection'
-- BiterHealthBooster has been removed
--local Explosives = require 'modules.explosives'
local WPT = require 'maps.amap.table'
local WD = require 'modules.wave_defense.table'
local Math2D = require 'math2d'
local pet= require 'maps.amap.biter_pets'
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

local round = math.round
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

local function regen_health_player(players)
  for i = 1, #players do
    local player = players[i]
    local heal_per_tick = Public.get_heal_modifier(player)
    if heal_per_tick <= 0 then
      goto continue
    end
    heal_per_tick = round(heal_per_tick)
    if player and player.valid and not player.in_combat then
      if player.character and player.character.valid then
        player.character.health = player.character.health + heal_per_tick
      end
    end

    ::continue::

    Public.update_health(player)
  end
end

local function regen_mana_player(players)
  for i = 1, #players do
    local player = players[i]
    local mana_per_tick = Public.get_mana_modifier(player)
    local rpg_extra = Public.get('rpg_extra')
    local rpg_t = Public.get_value_from_player(player.index)
    if mana_per_tick <= 0.1 then
      mana_per_tick = rpg_extra.mana_per_tick
    end

    if rpg_extra.force_mana_per_tick then
      mana_per_tick = 1
    end

    if player and player.valid and not player.in_combat then
      if player.character and player.character.valid then
        if rpg_t.mana < 0 then
          rpg_t.mana = 0
        end
        if rpg_t.mana >= rpg_t.mana_max then
          goto continue
        end
        rpg_t.mana = rpg_t.mana + mana_per_tick
        if rpg_t.mana >= rpg_t.mana_max then
          rpg_t.mana = rpg_t.mana_max
        end
        rpg_t.mana = (round(rpg_t.mana * 10) / 10)
      end
    end

    ::continue::

    Public.update_mana(player)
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

local function create_projectile(surface, name, position, force, target, max_range,player)
  if max_range then
    surface.create_entity(
    {
      name = name,
      position = position,
      force = force,
      source = position,
      target = target,
      max_range = max_range,
      speed = 0.4
    }
  )
else
  surface.create_entity(
  {
    name = name,
    position = position,
    force = force,
    source = player.character,
    target = target,
    speed = 0.4
  }
)
end
end

local function get_near_coord_modifier(range)
  local coord = {x = (range * -1) + math.random(0, range * 2), y = (range * -1) + math.random(0, range * 2)}
  for i = 1, 5, 1 do
    local new_coord = {x = (range * -1) + math.random(0, range * 2), y = (range * -1) + math.random(0, range * 2)}
    if new_coord.x ^ 2 + new_coord.y ^ 2 < coord.x ^ 2 + coord.y ^ 2 then
      coord = new_coord
    end
  end
  return coord
end

local function damage_entity(e)
  if not e or not e.valid then
    return
  end

  if not e.health then
    return
  end

  if e.force.name == 'player' then
    return
  end

  if not e.destructible then
    return
  end

  e.surface.create_entity({name = 'ground-explosion', position = e.position})

  if e.type == 'entity-ghost' then
    e.destroy()
    return
  end

  e.health = e.health - math.random(30, 90)
  if e.health <= 0 then
    e.die()
  end
end

local worm_names = {
  ['small-worm-turret'] = true,
  ['medium-worm-turret'] = true,
  ['big-worm-turret'] = true,
  ['behemoth-worm-turret'] = true
}

local function track_summon(key, limit_key, unit)
  local this = WPT.get()
  if not this[key] then this[key] = {} end
  local active = {}
  for _, existing in pairs(this[key]) do
    if existing.valid then
      active[#active + 1] = existing
    end
  end
  this[key] = active
  if #active >= this[limit_key] then
    active[1].destroy()
    this[key][1] = nil
  end
  this[key][#this[key] + 1] = unit
end

local function spell_radius(player, config)
  local reach = player.character_reach_distance_bonus * 3 + 15
  local limit = config.max_range
  if reach >= limit then return limit end
  return reach
end

local function on_player_used_capsule(event)
  local enable_mana = Public.get('rpg_extra').enable_mana
  if not enable_mana then
    return
  end

  local conjure_items = Public.rebuild_spells()
  local projectile_types = Public.get_projectiles
  local itam_spell = Public.get_itam_spell

  local player = game.players[event.player_index]
  if not player or not player.valid then
    return
  end

  if not player.character or not player.character.valid then
    return
  end

  if player.force.name ~= "player" then
    return
  end

  if not event.item or event.item.name ~= 'raw-fish' then return end

  Public.get_heal_modifier_from_using_fish(player)

  local rpg_t = Public.get_value_from_player(player.index)

  if not rpg_t.enable_entity_spawn then
    return
  end

  local p = player.print

  if rpg_t.last_spawned >= game.tick then
    return p(({'rpg_main.mana_casting_too_fast', player.name}), Color.warning)
  end

  local mana = rpg_t.mana
  local surface = player.physical_surface

  local object = conjure_items[rpg_t.dropdown_select_index]
  if not object then
    return
  end

  local position = event.position
  if not position then
    return
  end

  local radius = 15
  local projectile = projectile_types[object.entityName]
  if projectile then
    radius = spell_radius(player, projectile)
  end
  if object.itam_code then
    radius = spell_radius(player, itam_spell[object.entityName])
  end
  local area = {
    left_top = {x = position.x - radius, y = position.y - radius},
    right_bottom = {x = position.x + radius, y = position.y + radius}
  }

  if rpg_t.level < object.level then
    return p(({'rpg_main.low_level'}), Color.fail)
  end

  if not object.enabled then
    return
  end

  if not Math2D.bounding_box.contains_point(area, player.physical_position) then
    player.print(({'rpg_main.not_inside_pos'}), Color.fail)
    return
  end

  if mana < object.mana_cost then
    return p(({'rpg_main.no_mana'}), Color.fail)
  end

  local target_pos
  if object.target then
    target_pos = {position.x, position.y}
  elseif projectile then
    local coord_modifier = get_near_coord_modifier(projectile.max_range)
    target_pos = {position.x + coord_modifier.x, position.y + coord_modifier.y}
  end

  local range = object.range or 0
  local force = object.force or 'player'

  if object.itam_code then
    local level = Spells.upgrade_spell(player, object.entityName, false)
    local handler = Spells.handlers[object.entityName]
    local success = handler and handler(position, surface, player, level)
    if success then
      Public.remove_mana(player, object.mana_cost)
    end
    player.create_local_flying_text{
      text = success and {'rpg_main.object_spawned', object.name} or {'itam_spells.fail'},
      color = success and Color.success or Color.fail,
      position = position,
      speed = 0.8
    }
    if success then
      Spells.upgrade_spell(player, object.entityName, true)
    end
  elseif object.entityName == 'suicidal_comfylatron' then
    Public.suicidal_comfylatron(position, surface)
    p(({'rpg_main.suicidal_comfylatron', 'Suicidal Comfylatron'}), Color.success)
    Public.remove_mana(player, object.mana_cost)
  elseif object.entityName == 'repair_aoe' then
    local ents = Public.repair_aoe(player, position)
    p(({'rpg_main.repair_aoe', ents}), Color.success)
    Public.remove_mana(player, object.mana_cost)
  elseif object.entityName == 'pointy_explosives' then
    local entities =
    player.physical_surface.find_entities_filtered {
      force = player.force,
      type = 'container',
      area = {{position.x - 1, position.y - 1}, {position.x + 1, position.y + 1}}
    }

    local detonate_chest
    for i = 1, #entities do
      local e = entities[i]
      detonate_chest = e
    end
    if detonate_chest and detonate_chest.valid then
      local success = Explosives.detonate_chest(detonate_chest)
      if success then
        player.print(({'rpg_main.detonate_chest'}), Color.success)
        Public.remove_mana(player, object.mana_cost)
      else
        player.print(({'rpg_main.detonate_chest_failed'}), Color.fail)
      end
    end
  elseif object.entityName == 'warp-gate' then
    local this=WPT.get()
    local main_surface = game.surfaces[this.active_surface_index]
    local index = player.index
    local spawn_pos = game.forces.player.get_spawn_position(player.physical_surface)
    if player.physical_surface.index == main_surface.index then
     if this.silo and this.silo.valid then 
      player.teleport(main_surface.find_non_colliding_position('character',this.shop.position, 20, 1, false) or spawn_pos)
    end
    end
   
    if this.tank[index] and this.tank[index].valid and this.tank[index].surface==player.physical_surface then
      player.teleport(player.physical_surface.find_non_colliding_position('character', this.tank[player.index].position, 20, 1, false))
    else
      player.teleport(player.physical_surface.find_non_colliding_position('character', spawn_pos, 20, 1, false))
    end
  
    Public.remove_mana(player, 999999)
    Public.damage_player_over_time(player, math.random(8, 16))
    player.play_sound {path = 'utility/armor_insert', volume_modifier = 1}
    p(({'rpg_main.warped_ok'}), Color.info)
  elseif object.capsule then -- spawn in capsules i.e objects that are usable with mouse-click
    player.insert({name = object.entityName, count = object.amount})
    p(({'rpg_main.object_spawned', object.name}), Color.success)
    Public.remove_mana(player, object.mana_cost)
  elseif projectile then
    for i = 1, object.amount do
      local damage_area = {
        left_top = {x = position.x - 2, y = position.y - 2},
        right_bottom = {x = position.x + 2, y = position.y + 2}
      }
      create_projectile(surface, projectile.name, position, force, target_pos, range, player)
      if object.damage then
        for _, e in pairs(surface.find_entities_filtered({area = damage_area})) do
          damage_entity(e)
        end
      end
    end
    p(({'rpg_main.object_spawned', object.name}), Color.success)
    Public.remove_mana(player, object.mana_cost)
  else
    if object.target then -- rockets and such
      surface.create_entity({name = object.entityName, position = position, force = force, target = target_pos, speed = 1})
      p(({'rpg_main.object_spawned', object.name}), Color.success)
      Public.remove_mana(player, object.mana_cost)
    elseif surface.can_place_entity {name = object.entityName, position = position} then
      if object.biter then
        local unit = surface.create_entity({name = object.entityName, position = position, force = force})
        pet.biter_pets_tame_unit(player, unit)
        Public.remove_mana(player, object.mana_cost)
        if object.entityName == 'biter-spawner' or object.entityName == 'spitter-spawner' then
          track_summon('nest', 'max_nest_number', unit)
        elseif worm_names[object.entityName] then
          track_summon('worm', 'max_worm_number', unit)
        end
      elseif object.aoe then
        for x = 1, -1, -1 do
          for y = 1, -1, -1 do
            local pos = {x = position.x + x, y = position.y + y}
            if surface.can_place_entity {name = object.entityName, position = pos} then
              if object.mana_cost > rpg_t.mana then
                break
              end
              local e = surface.create_entity({name = object.entityName, position = pos, force = force})
              e.direction = player.character.direction
              Public.remove_mana(player, object.mana_cost)
            end
          end
        end
      else
        local e = surface.create_entity({name = object.entityName, position = position, force = force})
        e.direction = player.character.direction
        Public.remove_mana(player, object.mana_cost)
      end
      p(({'rpg_main.object_spawned', object.name}), Color.success)
    else
      p(({'rpg_main.out_of_reach'}), Color.fail)
      return
    end
  end

  -- 自定义技能执行失败也沿用原冷却，并记录下一次自动施法的相对位置。
  rpg_t.last_spawned = game.tick + object.tick
  local player_pos = player.physical_position
  rpg_t.last_cast_position = {
    x = position.x - player_pos.x,
    y = position.y - player_pos.y
  }
  Public.update_mana(player)
end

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

local function auto_skill(player)
  
  local rpg_t = Public.get_value_from_player(player.index)
  if not rpg_t then
    return
  end
  
  -- 检测是否开启了魔法技能
  local enable_mana = Public.get('rpg_extra').enable_mana
  if not enable_mana then
    return
  end
  
  -- 检查是否开启了自动施法
  if not rpg_t.auto_cast_enabled then
    return
  end

    if not rpg_t.enable_entity_spawn then
    return
  end
  
  --检测是否在有效表面,并且不在异次元
 -- if player.physical_surface ~= game.surfaces['nauvis'] and not string.find(player.physical_surface.name, "yiciyuan") then
  --  return
  --end

  -- 获取当前选中的技能
  local conjure_items = Public.rebuild_spells()
  local object = conjure_items[rpg_t.dropdown_select_index]
  if not object then
    return
  end
  
  -- 检查魔力值是否足够
  if rpg_t.mana < object.mana_cost then
    return
  end
  
  -- 检查背包中是否有鱼
  local fish_count = player.get_item_count('raw-fish')
  if fish_count <= 0 then
    return
  end
  
  -- 消耗一条鱼
  player.remove_item({name = 'raw-fish', count = 1})
  
  -- 计算相对于玩家当前位置的绝对位置
  local player_pos = player.physical_position
  local relative_pos = {
    x = player_pos.x + rpg_t.last_cast_position.x,
    y = player_pos.y + rpg_t.last_cast_position.y
  }

  
  local use_event = {}
  use_event.item = {name = 'raw-fish'}
  use_event.position = relative_pos
  use_event.player_index = player.index


  on_player_used_capsule(use_event)
  
  -- 调用天赋系统的on_player_used_capsule函数
  Tianfu.on_player_used_capsule(use_event)
  
end


local function tick()
  local ticker = game.tick
  local players = game.connected_players
  local count = #players
  local enable_mana = Public.get('rpg_extra').enable_mana

  if ticker % nth_tick == 0 then
    Public.global_pool(players, count)
  end

  if ticker % 30 == 0 then
    regen_health_player(players)
    if enable_mana then
      regen_mana_player(players)
    end
  end

  if ticker % 60 == 0 then
    add_bullet()
    --遍历所有在线玩家
    for _, player in pairs(players) do
      auto_skill(player)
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