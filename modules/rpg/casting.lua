-- 手动与自动入口共用施法前置、效果和结算。只在 main.lua 订阅事件和调用天赋。
local RPG = require 'modules.rpg.core'
local Pool = require 'modules.rpg.spell_pool'
local Spells = RPG.spells
local Color = require 'utils.color_presets'
local WPT = require 'maps.amap.table'
local Math2D = require 'math2d'
local pet = require 'maps.amap.biter_pets'
local Casting = {}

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

local function cast_magic(player, surface, position, object)
  local level = Spells.upgrade_spell(player, object.entityName, false)
  local handler = Spells.handlers[object.entityName]
  local success = handler and handler(position, surface, player, level)
  if success then
    RPG.remove_mana(player, object.mana_cost)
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
end

local function detonate(player, position, object)
  local entities = player.physical_surface.find_entities_filtered{
    force = player.force,
    type = 'container',
    area = {{position.x - 1, position.y - 1}, {position.x + 1, position.y + 1}}
  }
  local chest = entities[#entities]
  if not chest or not chest.valid then return end
  if Explosives.detonate_chest(chest) then
    player.print({'rpg_main.detonate_chest'}, Color.success)
    RPG.remove_mana(player, object.mana_cost)
  else
    player.print({'rpg_main.detonate_chest_failed'}, Color.fail)
  end
end

local function warp(player)
  local this = WPT.get()
  local main_surface = game.surfaces[this.active_surface_index]
  local spawn = game.forces.player.get_spawn_position(player.physical_surface)
  if player.physical_surface.index == main_surface.index and this.silo and this.silo.valid then
    player.teleport(main_surface.find_non_colliding_position('character', this.shop.position, 20, 1, false) or spawn)
  end
  local tank = this.tank[player.index]
  local destination = spawn
  if tank and tank.valid and tank.surface == player.physical_surface then
    destination = tank.position
  end
  player.teleport(player.physical_surface.find_non_colliding_position('character', destination, 20, 1, false))
  RPG.remove_mana(player, 999999)
  RPG.damage_player_over_time(player, math.random(8, 16))
  player.play_sound{path = 'utility/armor_insert', volume_modifier = 1}
  player.print({'rpg_main.warped_ok'}, Color.info)
end

local function projectiles(surface, position, object, projectile, force, target, range)
  local area
  if object.damage then
    area = {
      left_top = {x = position.x - 2, y = position.y - 2},
      right_bottom = {x = position.x + 2, y = position.y + 2}
    }
  end
  for _ = 1, object.amount do
    surface.create_entity{
      name = projectile.name,
      position = position,
      force = force,
      source = position,
      target = target,
      max_range = range,
      speed = 0.4
    }
    if area then
      for _, entity in pairs(surface.find_entities_filtered{area = area}) do
        damage_entity(entity)
      end
    end
  end
end

local function place_one(player, surface, position, object, force)
  local entity = surface.create_entity{name = object.entityName, position = position, force = force}
  entity.direction = player.character.direction
  RPG.remove_mana(player, object.mana_cost)
end

local function place_spell(player, surface, position, object, force, state)
  if not surface.can_place_entity{name = object.entityName, position = position} then
    player.print({'rpg_main.out_of_reach'}, Color.fail)
    return false
  end
  if object.biter then
    local unit = surface.create_entity{name = object.entityName, position = position, force = force}
    pet.biter_pets_tame_unit(player, unit)
    RPG.remove_mana(player, object.mana_cost)
    if object.entityName == 'biter-spawner' or object.entityName == 'spitter-spawner' then
      track_summon('nest', 'max_nest_number', unit)
    elseif worm_names[object.entityName] then
      track_summon('worm', 'max_worm_number', unit)
    end
  elseif object.aoe then
    for x = 1, -1, -1 do
      for y = 1, -1, -1 do
        local pos = {x = position.x + x, y = position.y + y}
        if surface.can_place_entity{name = object.entityName, position = pos} then
          if object.mana_cost > state.mana then break end
          place_one(player, surface, pos, object, force)
        end
      end
    end
  else
    place_one(player, surface, position, object, force)
  end
  player.print({'rpg_main.object_spawned', object.name}, Color.success)
  return true
end

-- 返回值只决定是否进入冷却。自定义技能未命中时不扣蓝，仍记录施法偏移。
local function apply_spell(player, surface, position, state, object, projectile)
  local target
  if object.target then
    target = {position.x, position.y}
  elseif projectile then
    local delta = get_near_coord_modifier(projectile.max_range)
    target = {position.x + delta.x, position.y + delta.y}
  end

  local range = object.range or 0
  local force = object.force or 'player'
  local name = object.entityName
  if object.itam_code then
    cast_magic(player, surface, position, object)
  elseif name == 'suicidal_comfylatron' then
    RPG.suicidal_comfylatron(position, surface)
    player.print({'rpg_main.suicidal_comfylatron', 'Suicidal Comfylatron'}, Color.success)
    RPG.remove_mana(player, object.mana_cost)
  elseif name == 'repair_aoe' then
    local count = RPG.repair_aoe(player, position)
    player.print({'rpg_main.repair_aoe', count}, Color.success)
    RPG.remove_mana(player, object.mana_cost)
  elseif name == 'pointy_explosives' then
    detonate(player, position, object)
  elseif name == 'warp-gate' then
    warp(player)
  else
    if object.capsule then
      player.insert{name = name, count = object.amount}
    elseif projectile then
      projectiles(surface, position, object, projectile, force, target, range)
    elseif object.target then
      surface.create_entity{name = name, position = position, force = force, target = target, speed = 1}
    else
      return place_spell(player, surface, position, object, force, state)
    end
    player.print({'rpg_main.object_spawned', object.name}, Color.success)
    RPG.remove_mana(player, object.mana_cost)
  end
  return true
end

function Casting.use_capsule(event)
  if not RPG.get('rpg_extra').enable_mana then return end

  -- 池首读早于玩家和物品校验。非鱼、失效玩家和冷却事件也可能清理旧档。
  local spells, count = Pool.read(RPG)
  local player = game.players[event.player_index]
  if not player or not player.valid or not player.character or not player.character.valid then return end
  if player.force.name ~= 'player' or not event.item or event.item.name ~= 'raw-fish' then return end

  RPG.get_heal_modifier_from_using_fish(player)
  local state = RPG.get_value_from_player(player.index)
  if not state.enable_entity_spawn then return end
  if state.last_spawned >= game.tick then
    return player.print({'rpg_main.mana_casting_too_fast', player.name}, Color.warning)
  end

  local mana = state.mana
  local surface = player.physical_surface
  local object = Pool.at(spells, count, state.dropdown_select_index)
  if not object then return end
  local position = event.position
  if not position then return end

  local radius = 15
  local projectile = RPG.get_projectiles[object.entityName]
  if projectile then radius = spell_radius(player, projectile) end
  if object.itam_code then radius = spell_radius(player, RPG.get_itam_spell[object.entityName]) end
  local area = {
    left_top = {x = position.x - radius, y = position.y - radius},
    right_bottom = {x = position.x + radius, y = position.y + radius}
  }
  if state.level < object.level then return player.print({'rpg_main.low_level'}, Color.fail) end
  if not object.enabled then return end
  if not Math2D.bounding_box.contains_point(area, player.physical_position) then
    player.print({'rpg_main.not_inside_pos'}, Color.fail)
    return
  end
  if mana < object.mana_cost then return player.print({'rpg_main.no_mana'}, Color.fail) end

  if not apply_spell(player, surface, position, state, object, projectile) then return end
  state.last_spawned = game.tick + object.tick
  local origin = player.physical_position
  state.last_cast_position = {x = position.x - origin.x, y = position.y - origin.y}
  RPG.update_mana(player)
end

function Casting.auto_cast(player)
  local state = RPG.get_value_from_player(player.index)
  if not state or not RPG.get('rpg_extra').enable_mana then return end
  if not state.auto_cast_enabled or not state.enable_entity_spawn then return end

  local spells, count = Pool.read(RPG)
  local object = Pool.at(spells, count, state.dropdown_select_index)
  if not object or state.mana < object.mana_cost then return end
  if player.get_item_count('raw-fish') <= 0 then return end

  -- 扣鱼后仍走胶囊入口重读当前池。冷却或施法失败也向天赋系统传递同一事件。
  player.remove_item{name = 'raw-fish', count = 1}
  local origin = player.physical_position
  local event = {
    item = {name = 'raw-fish'},
    position = {x = origin.x + state.last_cast_position.x, y = origin.y + state.last_cast_position.y},
    player_index = player.index
  }
  Casting.use_capsule(event)
  return event
end

return Casting
