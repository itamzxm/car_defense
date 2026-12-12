-- 玩家生命、法力与角色属性的唯一更新处。周期恢复和直接调用共用同一套显示与上限规则。
local RPG = require 'modules.rpg.table'
local Panel = require 'modules.rpg.panel'
local Gui = require 'utils.gui'
local Color = require 'utils.color_presets'
local Modifiers = require 'player_modifiers'
local Talents = require 'maps.amap.tianfu_table'

local State = {}
local floor = math.floor
local round = math.round
local main_frame_name = RPG.main_frame_name
local spell_gui_frame_name = RPG.spell_gui_frame_name

local function heal_amount(state)
  return (state.vitality - 10) * 0.06
end

local function mana_amount(state)
  local level = state.level
  local rate
  if level <= 40 then
    rate = 0.020
  elseif level <= 80 then
    rate = 0.018
  elseif level <= 120 then
    rate = 0.014
  elseif level <= 160 then
    rate = 0.012
  else
    rate = 0.010
  end
  return math.min((state.magicka - 10) * rate, 30)
end

function State.get_heal_modifier(player)
  return heal_amount(RPG.get_value_from_player(player.index))
end

function State.get_mana_modifier(player)
  return mana_amount(RPG.get_value_from_player(player.index))
end

local function create_bar(player, tint, offset_y)
  return rendering.draw_sprite{
    sprite = 'virtual-signal/signal-white',
    tint = tint,
    x_scale = 0.5 * 8,
    y_scale = 0.5 - 0.2,
    render_layer = 'light-effect',
    target = {entity = player.character, offset = {0, offset_y}},
    surface = player.physical_surface
  }
end

local function set_bar(current, maximum, bar, mana)
  if not bar or not bar.valid then return end
  local ratio = maximum > 0 and current / maximum or 0
  bar.x_scale = bar.y_scale * 8 * ratio
  if not mana then
    bar.color = {floor(255 - 255 * ratio), floor(200 * ratio), 0}
  end
end

-- 扣蓝前更新主面板，扣蓝后更新快捷栏。回蓝在加值前更新两处。
local function update_panel_mana(player, rpg_t)
  local frame = player.gui.screen[main_frame_name]
  if frame then
    local data = Gui.get_data(frame)
    if data.mana and data.mana.valid then
      data.mana.caption = rpg_t.mana
      Panel.fill(data.mana_meter,rpg_t.mana,rpg_t.mana_max)
      if data.mana_max then data.mana_max.caption = rpg_t.mana_max end
    end
    return data
  end
end

local function update_spell_mana(player, rpg_t)
  local frame = player.gui.screen[spell_gui_frame_name]
  local spells = frame and frame.spell_table
  if not spells then return end
  if spells.mana then
    spells.mana.caption = math.floor(rpg_t.mana)
  end
  if spells.maxmana then
    spells.maxmana.caption = math.floor(rpg_t.mana_max)
  end
  return frame
end

local function sync_mana(player, state, extra)
  if not extra.enable_mana or not state then return end
  if state.mana >= state.mana_max then
    state.mana = state.mana_max
  end
  local main = update_panel_mana(player, state)
  local dock = update_spell_mana(player, state)
  if main or dock then
    local fish = player.get_item_count('raw-fish')
    if main then
      Panel.resources(main.resources, state, fish)
      Panel.slot_status(main.slot_costs, state)
    end
    if dock then Panel.resources(dock.resources, state, fish) end
  end

  if state.mana < 1 or not extra.enable_health_and_mana_bars then return end
  if not state.show_bars then
    if state.mana_bar and state.mana_bar.valid then state.mana_bar.destroy() end
  elseif player.character and player.character.valid then
    if not state.mana_bar or not state.mana_bar.valid then
      state.mana_bar = create_bar(player, Color.blue, -2)
    end
    set_bar(state.mana, state.mana_max, state.mana_bar, true)
  end
end

local function sync_health(player, state, extra)
  if not player or not player.valid or not player.character or not player.character.valid or not state then
    return
  end

  local frame = player.gui.screen[main_frame_name]
  if frame then
    local data = Gui.get_data(frame)
    if data and data.exp_bar then
      local goal = RPG.experience_levels[state.level+1] or RPG.experience_levels[#RPG.experience_levels]
      data.exp_bar.value = RPG.exp_progress_ratio(state.xp,goal)
      data.exp_gui.caption = floor(state.xp)
      data.exp_goal.caption = '/ '..goal
      data.level.caption = {'',{'rpg_gui.level_name'},'   ',state.level}
    end
    if data and data.health and data.health.valid then
      data.health.caption = round(player.character.health * 10) / 10
      Panel.fill(data.health_meter, player.character.health, player.character.max_health)
      if data.health_max then data.health_max.caption = floor(player.character.max_health) end
    end
    local armor = player.character.get_inventory(defines.inventory.character_armor)
    local grid = not armor.is_empty() and armor[1].grid
    if data and data.shield and data.shield.valid and data.shield_max and data.shield_max.valid then
      Panel.shield(data,grid)
    end
  end

  if not extra.enable_health_and_mana_bars then return end
  if state.show_bars and player.character then
    local maximum = floor(player.character.max_health)
    if not state.health_bar or not state.health_bar.valid then
      state.health_bar = create_bar(player, Color.green, -2.5)
    end
    set_bar(player.character.health, maximum, state.health_bar)
  elseif state.health_bar and state.health_bar.valid then
    state.health_bar.destroy()
  end
end

function State.update_mana(player)
  local extra = RPG.get('rpg_extra')
  sync_mana(player, RPG.get_value_from_player(player.index), extra)
end

function State.update_health(player)
  local extra = RPG.get('rpg_extra')
  sync_health(player, RPG.get_value_from_player(player.index), extra)
end

function State.remove_mana(player, amount)
  local extra = RPG.get('rpg_extra')
  local state = RPG.get_value_from_player(player.index)
  if not extra.enable_mana or not amount then return end
  amount = floor(amount)
  if not state then return end
  if state.debug_mode then
    state.mana = 9999
    return
  end

  update_panel_mana(player, state)
  state.mana = state.mana - amount
  if state.mana < 0 then
    state.mana = 0
    return
  end
  update_spell_mana(player, state)
end

function State.reward_mana(player, amount)
  local extra = RPG.get('rpg_extra')
  local state = RPG.get_value_from_player(player.index)
  if not extra.enable_mana or not amount then return end
  amount = floor(amount)
  if not state then return end

  update_panel_mana(player, state)
  update_spell_mana(player, state)
  if state.mana_max < 1 then return end
  if state.mana >= state.mana_max then
    state.mana = state.mana_max
    return
  end
  state.mana = state.mana + amount
end

local function can_recover(player)
  return player and player.valid and not player.in_combat and player.character and player.character.valid
end

local function recover_mana(player, state, extra)
  local amount = mana_amount(state)
  if amount <= 0.1 then amount = extra.mana_per_tick end
  if extra.force_mana_per_tick then amount = 1 end

  if can_recover(player) then
    if state.mana < 0 then state.mana = 0 end
    if state.mana < state.mana_max then
      state.mana = state.mana + amount
      if state.mana >= state.mana_max then state.mana = state.mana_max end
      state.mana = round(state.mana * 10) / 10
    end
  end
  sync_mana(player, state, extra)
end

-- 两个阶段的顺序不能交错。只在单个阶段内复用当前玩家状态，下一阶段重新取值。
function State.regenerate(players, enable_mana)
  local extra = RPG.get('rpg_extra')
  for i = 1, #players do
    local player = players[i]
    local state = RPG.get_value_from_player(player.index)
    local amount = heal_amount(state)
    if amount > 0 then
      amount = round(amount)
      if can_recover(player) then
        player.character.health = player.character.health + amount
      end
    end
    sync_health(player, state, extra)
  end
  if not enable_mana then return end
  for i = 1, #players do
    local player = players[i]
    recover_mana(player, RPG.get_value_from_player(player.index), extra)
  end
end

function State.update_player_stats(player)
  if player.force.name ~= 'player' then return end
  local state = RPG.get_value_from_player(player.index)
  local set = Modifiers.update_single_modifier
  local strength = state.strength - 10
  set(player, 'character_inventory_slots_bonus', 'rpg', round(strength * 0.2, 3))
  set(player, 'character_mining_speed_modifier', 'rpg', round(strength * 0.007, 3) + 2)
  set(player, 'character_maximum_following_robot_count_bonus', 'rpg', round(strength / 35, 3))

  local magic = state.magicka - 10
  local v = magic * 0.22
  local reach = math.min(60, round(v * 0.12, 3))
  set(player, 'character_reach_distance_bonus', 'rpg', reach)
  set(player, 'character_build_distance_bonus', 'rpg', reach)

  if v >= 25 then v = 25 end
  local short = round(v * 0.05, 3)
  set(player, 'character_item_drop_distance_bonus', 'rpg', math.min(60, short))
  local pickup = math.min(20, round(v * 0.12, 3))
  set(player, 'character_loot_pickup_distance_bonus', 'rpg', pickup)
  set(player, 'character_item_pickup_distance_bonus', 'rpg', pickup)
  set(player, 'character_resource_reach_distance_bonus', 'rpg', math.min(20, short))

  -- 封印卷轴在基础法力封顶后累加。
  local base_mana = math.min(round(magic * 2, 3), 1500)
  state.mana_max = base_mana + (Talents.get().fengyinjuanzhou_extra_mana[player.index] or 0)

  local dexterity = state.dexterity - 10
  set(player, 'character_running_speed_modifier', 'rpg', math.min(3, round(dexterity * 0.0010, 3)))
  set(player, 'character_crafting_speed_modifier', 'rpg', round(dexterity * 0.015, 3) + state.crafting_speed)
  set(player, 'character_health_bonus', 'rpg', round((state.vitality - 10) * 6, 3))
  Modifiers.update_player_modifiers(player)
end

return State
