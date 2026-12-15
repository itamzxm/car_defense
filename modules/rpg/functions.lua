-- 经验、升级和属性重置。生命、法力与修正值由 player_state.lua 维护。
-- 保留四处 Token 登记和加载期 transfer 的按钮订阅。rpg_reset_all_players 只在重置流程调用。

local Public = require 'modules.rpg.table'
local Task = require 'utils.task'
local Gui = require 'utils.gui'
local Token = require 'utils.token'
local Alert = require 'utils.alert'
local WPT = require 'maps.amap.table'
local tianfu_table=require 'maps.amap.tianfu_table'
local BiterPets = require 'maps.amap.biter_pets'
local EntityCache = require 'maps.amap.entity_cache'

-- 属性点/天赋转移系统（独立模块，挂载 Public.create_transfer_gui / execute_transfer）
require 'modules.rpg.transfer'
local State = require 'modules.rpg.player_state'

local level_up_floating_text_color = {0, 205, 0}
local visuals_delay = Public.visuals_delay
local xp_floating_text_color = Public.xp_floating_text_color
local experience_levels = Public.experience_levels
local points_per_level = Public.points_per_level
local settings_level = Public.gui_settings_levels
local round = math.round

--RPG Frames
local main_frame_name = Public.main_frame_name


local car_name={
  ["car"]=true,
  ["tank"]=true,
  ["spidertron"]=true,
  ["wood"]=true,
}
 

local lowdowm_1 =
Token.register(
function(player)
  Public.update_player_stats(player)
end
)

local desync =
Token.register(
function(data)
  local entity = data.entity
  if not entity or not entity.valid then
    return
  end
  local surface = data.surface
  local fake_shooter = surface.create_entity({name = 'character', position = entity.position, force = 'enemy'})
  for i = 1, 3 do
    surface.create_entity(
    {
      name = 'explosive-rocket',
      position = entity.position,
      force = 'player',
      speed = 1,
      max_range = 1,
      target = entity,
      source = fake_shooter
    }
  )
end
if fake_shooter and fake_shooter.valid then
  fake_shooter.destroy()
end
end
)

local function level_up(player)
  local rpg_t = Public.get_value_from_player(player.index)
  local names = Public.auto_allocate_nodes_func

  local distribute_points_gain = 0
  local first_level = rpg_t.level + 1
  local last_level = #experience_levels
  for i = first_level, last_level, 1 do
    if rpg_t.xp > experience_levels[i] then
      rpg_t.level = i
      distribute_points_gain = distribute_points_gain + points_per_level
      -- Keep ordinary one-level awards and custom saved state on the
      -- original path. Intermediate writes on a plain table are invisible.
      if distribute_points_gain == 10 and points_per_level == 5 and i >= 2 and i % 1 == 0
          and type(rpg_t) == 'table' and getmetatable(rpg_t) == nil then
        local xp = rawget(rpg_t, 'xp')
        if type(xp) == 'number' then
          local reached = Public.find_reached_experience_level(experience_levels, i, last_level, xp)
          if reached then
            if reached ~= i then
              rpg_t.level = reached
              distribute_points_gain = distribute_points_gain + (reached - i) * points_per_level
            end
            break
          end
        end
      end
    else
      break
    end
  end
  if distribute_points_gain == 0 then
    return
  end


  -- automatically enable one_punch and stone_path,
  -- but do so only once.
  if rpg_t.level >= settings_level['one_punch_label'] then
    if not rpg_t.auto_toggle_features.one_punch then
      rpg_t.auto_toggle_features.one_punch = true
      rpg_t.one_punch = true
    end
  end
  if rpg_t.level >= settings_level['stone_path_label'] then
    if not rpg_t.auto_toggle_features.stone_path then
      rpg_t.auto_toggle_features.stone_path = true
      rpg_t.stone_path = true
    end
  end

  Public.draw_level_text(player)
  rpg_t.points_left = rpg_t.points_left + distribute_points_gain
  if rpg_t.allocate_index ~= 1 then
    local node = rpg_t.allocate_index
    local index = names[node]:lower()
    rpg_t[index] = rpg_t[index] + distribute_points_gain
    rpg_t.points_left = rpg_t.points_left - distribute_points_gain
    if not rpg_t.reset then
      rpg_t.total = rpg_t.total + distribute_points_gain
    end
    Public.update_player_stats(player)
  else
    Public.update_char_button(player)
  end
  if player.gui.screen[main_frame_name] then
    Public.toggle(player, true)
  end

  Public.level_up_effects(player)
end

local function add_to_global_pool(amount, personal_tax)
  local rpg_extra = Public.get('rpg_extra')

  if not rpg_extra.global_pool then
    return
  end
  local fee
  if personal_tax then
    fee = amount * rpg_extra.personal_tax_rate
  else
    fee = amount * 0.3
  end

  rpg_extra.global_pool = round(rpg_extra.global_pool + fee, 8)
  return amount - fee
end

local repair_buildings =
Token.register(
function(data)
  local entity = data.entity
  if entity and entity.valid then
    local rng = 0.1
    if math.random(1, 5) == 1 then
      rng = 0.2
    elseif math.random(1, 8) == 1 then
      rng = 0.4
    end
    local to_heal = entity.max_health * rng
    if entity.health and to_heal then
      entity.health = entity.health + to_heal
    end
  end
end
)

function Public.repair_aoe(player, position)
  local entities = player.physical_surface.find_entities_filtered({force = player.force, area = {{position.x - 8, position.y - 8}, {position.x + 8, position.y + 8}}})
  local count = 0
  for i = 1, #entities do
    local e = entities[i]
    local car= false 
    if car_name[e.name] then
      car = true
    end
    if e.max_health ~= e.health and car==false  then
      count = count + 1
      Task.set_timeout_in_ticks(10, repair_buildings, {entity = e})
    end
  end
  return count
end
function Public.validate_player(player)
  if not player then
    return false
  end
  if not player.valid then
    return false
  end
  if not player.character then
    return false
  end
  if not player.connected then
    return false
  end
  if not game.players[player.index] then
    return false
  end
  return true
end

Public.remove_mana = State.remove_mana
Public.update_mana = State.update_mana
Public.reward_mana = State.reward_mana
Public.update_health = State.update_health

function Public.level_limit_exceeded(player, value)
  local rpg_extra = Public.get('rpg_extra')
  local rpg_t = Public.get_value_from_player(player.index)
  if not rpg_extra.level_limit_enabled then
    return false
  end

  local limits = {
    [1] = 30,
    [2] = 50,
    [3] = 70,
    [4] = 90,
    [5] = 110,
    [6] = 130,
    [7] = 150,
    [8] = 170,
    [9] = 190,
    [10] = 210
  }

  local level = rpg_t.level
  local zone = rpg_extra.breached_walls
  if zone >= 11 then
    zone = 10
  end
  if value then
    return limits[zone]
  end

  if level >= limits[zone] then
    return true
  end
  return false
end

local function play_levelup_effects(player, text)
  local position = {x = player.physical_position.x - 0.75, y = player.physical_position.y - 1}
  player.create_local_flying_text({position = position, text = text, color = level_up_floating_text_color})
  local b = 0.75
  for _ = 1, 5, 1 do
    local p = {
      (position.x + 0.4) + (b * -1 + math.random(0, b * 20) * 0.1),
      position.y + (b * -1 + math.random(0, b * 20) * 0.1)
    }
    player.create_local_flying_text({position = p, text = '✚', color = {1, math.random(0, 100)/255, 0}})
  end
  player.play_sound {path = 'utility/achievement_unlocked', volume_modifier = 0.40}
end

-- level_up_effects 与 xp_effects 原两份函数体除首个飘字文案（'+LVL ' / '+XP'）外逐字节一致，合并于此
function Public.level_up_effects(player)
  play_levelup_effects(player, '+LVL ')
end

function Public.xp_effects(player)
  play_levelup_effects(player, '+XP')
end

function Public.get_melee_modifier(player)
  local rpg_t = Public.get_value_from_player(player.index)
  return (rpg_t.strength - 10) * 0.10
end

function Public.get_final_damage_modifier(player)
  local rpg_t = Public.get_value_from_player(player.index)
  local rng = math.random(10, 35) * 0.01
  return (rpg_t.strength - 10) * rng
end

function Public.get_final_damage(player, entity, original_damage_amount)
  local modifier = Public.get_final_damage_modifier(player)
  local damage = original_damage_amount + original_damage_amount * modifier
  if entity.prototype.resistances then
    if entity.prototype.resistances.physical then
      damage = damage - entity.prototype.resistances.physical.decrease
      damage = damage - damage * entity.prototype.resistances.physical.percent
    end
  end
  damage = round(damage, 3)
  if damage < 1 then
    damage = 1
  end
  return damage
end

Public.get_heal_modifier = State.get_heal_modifier

function Public.get_heal_modifier_from_using_fish(player)
  local rpg_extra = Public.get('rpg_extra')
  if rpg_extra.disable_get_heal_modifier_from_using_fish then
    return
  end

  local base_amount = 80
  local rng = math.random(base_amount, base_amount * rpg_extra.heal_modifier)
  local char = player.character
  local position = player.physical_position
  if char and char.valid then
    local health = player.character_health_bonus + 250
    local color
    if char.health > (health * 0.50) then
      color = {b = 0.2, r = 0.1, g = 1, a = 0.8}
    elseif char.health > (health * 0.25) then
      color = {r = 1, g = 1, b = 0}
    else
      color = {b = 0.1, r = 1, g = 0, a = 0.8}
    end
    player.create_local_flying_text(
    {
      position = {position.x, position.y + 0.6},
      text = '+' .. rng,
      color = color
    }
  )
  char.health = char.health + rng
end
end

Public.get_mana_modifier = State.get_mana_modifier

function Public.get_life_on_hit(player)
  local rpg_t = Public.get_value_from_player(player.index)
  return (rpg_t.vitality - 10) * 0.4
end

function Public.get_one_punch_chance(player)
  local rpg_t = Public.get_value_from_player(player.index)
  if rpg_t.strength < 100 then
    return 0
  end
  local chance = round(rpg_t.strength * 0.012, 1)
  if chance > 100 then
    chance = 100
  end
  return chance
end

function Public.get_extra_following_robots(player)
  local rpg_t = Public.get_value_from_player(player.index)
  local strength = rpg_t.strength
  local count = round(strength /35, 3)
  return count
end

function Public.get_magicka(player)
  local rpg_t = Public.get_value_from_player(player.index)
  return (rpg_t.magicka - 10) * 0.10
end

--- Gives connected player some bonus xp if the map was preemptively shut down.
-- amount (integer) -- 10 levels
-- local Public = require 'modules.rpg.table' Public.give_xp(512)
function Public.give_xp(amount)
  for _, player in pairs(game.connected_players) do
    if not Public.validate_player(player) then
      return
    end
    Public.gain_xp(player, amount)
  end
end

function Public.rpg_reset_player(player, one_time_reset)
  if not player.character then
    player.set_controller({type = defines.controllers.god})
    player.create_character()
  end
  local old = Public.get_value_from_player(player.index)
  local rpg_extra = Public.get('rpg_extra')
  local health_bar, mana_bar, total
  local spent, level, points_left, xp
  if one_time_reset then
    spent = old.total or 0
    if old.text and old.text.valid then
      old.text.destroy()
      old.text = nil
    end
    level, points_left, xp = old.level, old.points_left, old.xp
    health_bar, mana_bar = old.health_bar, old.mana_bar
  else
    total = 0
  end

  local rpg_t = Public.set_new_player_tbl(player.index, {
    level = 1,
    xp = 0,
    strength = 10,
    magicka = 10,
    dexterity = 10,
    vitality = 10,
    mana = 0,
    mana_max = 0,
    last_spawned = 0,
    last_cast_position = {x = 0, y = -5},
    auto_cast_enabled = false,
    crafting_speed = 0,
    dropdown_select_index = 1,
    dropdown_select_index1 = 1,
    dropdown_select_index2 = 1,
    dropdown_select_index3 = 1,
    allocate_index = 1,
    flame_boots = false,
    explosive_bullets = false,
    enable_entity_spawn = false,
    health_bar = health_bar,
    mana_bar = mana_bar,
    points_left = 0,
    last_floaty_text = visuals_delay,
    xp_since_last_floaty_text = 0,
    reset = not not one_time_reset,
    capped = false,
    total = total,
    bonus = one_time_reset and rpg_extra.breached_walls or 1,
    rotated_entity_delay = 0,
    last_mined_entity_position = {x = 0, y = 0},
    show_bars = true,
    stone_path = false,
    one_punch = false,
    transfered_once = false,
    auto_toggle_features = {
      stone_path = false,
      one_punch = false
    }
  })
  if one_time_reset then
    rpg_t.points_left = points_left + spent
    rpg_t.xp = round(xp)
    rpg_t.level = level
  end
  Public.draw_gui_char_button(player)
  Public.draw_level_text(player)
  Public.update_char_button(player)
  Public.update_player_stats(player)
end

function Public.rpg_reset_all_players()
  local rpg_t = Public.get('rpg_t')
  local rpg_extra = Public.get('rpg_extra')
  for k, _ in pairs(rpg_t) do
    rpg_t[k] = nil
  end
  for _, p in pairs(game.connected_players) do
    Public.rpg_reset_player(p)
  end
  rpg_extra.breached_walls = 1
  rpg_extra.reward_new_players = 0
  rpg_extra.global_pool = 0
end

function Public.gain_xp(player, amount, added_to_pool, text)
  if not Public.validate_player(player) then
    return
  end
  local rpg_extra = Public.get('rpg_extra')
  local rpg_t = Public.get_value_from_player(player.index)

  if Public.level_limit_exceeded(player) then
    add_to_global_pool(amount, false)
    if not rpg_t.capped then
      rpg_t.capped = true
      local message = ({'rpg_functions.max_level'})
      Alert.alert_player_warning(player, 10, message)
    end
    return
  end

  local text_to_draw

  if rpg_t.capped then
    rpg_t.capped = false
  end

  if not added_to_pool then
    Public.debug_log('RPG - ' .. player.name .. ' got org xp: ' .. amount)
    local fee = amount - add_to_global_pool(amount, true)
    Public.debug_log('RPG - ' .. player.name .. ' got fee: ' .. fee)
    amount = round(amount, 3) - fee
    if rpg_extra.difficulty then
      amount = amount + rpg_extra.difficulty
    end
    local this = WPT.get()
    if this.experience_bonus then
      amount = amount * (1 + this.experience_bonus)
    end
    Public.debug_log('RPG - ' .. player.name .. ' got after fee: ' .. amount)
  else
    Public.debug_log('RPG - ' .. player.name .. ' got org xp: ' .. amount)
  end

  rpg_t.xp = round(rpg_t.xp + amount, 3)
  rpg_t.xp_since_last_floaty_text = round(rpg_t.xp_since_last_floaty_text + amount)

  if not experience_levels[rpg_t.level + 1] then
    return
  end

  local f = player.gui.screen[main_frame_name]
  if f and f.valid then
    local d = Gui.get_data(f)
    if d.exp_gui and d.exp_gui.valid then
      d.exp_gui.caption = math.floor(rpg_t.xp)
    end
  end

  if rpg_t.xp >= experience_levels[rpg_t.level + 1] then
    level_up(player)
  end

  if rpg_t.last_floaty_text > game.tick then
    if not text then
      return
    end
  end

  if text then
    text_to_draw = '+' .. math.floor(amount) .. ' xp'
  else
    text_to_draw = '+' .. math.floor(rpg_t.xp_since_last_floaty_text) .. ' xp'
  end

  player.create_local_flying_text {
    text = text_to_draw,
    position = player.physical_position,
    color = xp_floating_text_color,
    time_to_live = 340,
    speed = 2
  }

  rpg_t.xp_since_last_floaty_text = 0
  rpg_t.last_floaty_text = game.tick + visuals_delay
end

function Public.global_pool(players, count)
  local rpg_extra = Public.get('rpg_extra')

  if not rpg_extra.global_pool then
    return
  end

  local pool = math.floor(rpg_extra.global_pool)

  local random_amount = math.random(5000, 10000)

  if pool <= random_amount then
    return
  end

  if pool >= 20000 then
    pool = 20000
  end

  local share = pool / count

  Public.debug_log('RPG - Share per player:' .. share)

  for i = 1, #players do
    local p = players[i]
    if p.afk_time < 5000 then
      if not Public.level_limit_exceeded(p) then
        Public.gain_xp(p, share, false, true)
        Public.xp_effects(p)
      else
        share = share / 10
        rpg_extra.leftover_pool = rpg_extra.leftover_pool + share
        Public.debug_log('RPG - player capped: ' .. p.name .. '. Amount to pool:' .. share)
      end
    else
      local message = ({'rpg_functions.pool_reward', p.name})
      Alert.alert_player_warning(p, 10, message)
      share = share / 10
      rpg_extra.leftover_pool = rpg_extra.leftover_pool + share
      Public.debug_log('RPG - player AFK: ' .. p.name .. '. Amount to pool:' .. share)
    end
  end

  rpg_extra.global_pool = rpg_extra.leftover_pool or 0

  return
end

local damage_player_over_time_token =
Token.register(
function(data)
  local player = data.player
  if not player.character or not player.character.valid then
    return
  end
  player.character.health = player.character.health - (player.character.health * 0.05)
  player.character.surface.create_entity({name = 'water-splash', position = player.physical_position})
end
)

--- Damages a player over time.
function Public.damage_player_over_time(player, amount)
  if not player or not player.valid then
    return
  end

  amount = amount or 10
  local tick = 20
  for _ = 1, amount, 1 do
    Task.set_timeout_in_ticks(tick, damage_player_over_time_token, {player = player})
    tick = tick + 15
  end
end

--- Distributes the global xp pool to every connected player.
function Public.distribute_pool()
  local count = #game.connected_players
  local players = game.connected_players
  Public.global_pool(players, count)
  print('Distributed the global XP pool')
end

Public.add_to_global_pool = add_to_global_pool


-- 注意：原fairy_lightning_trigger函数已被移除，闪电链现在在主循环中直接触发

return Public
