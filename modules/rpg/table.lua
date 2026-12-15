-- RPG 总状态表（存档敏感面）：rpg_t（每玩家属性）/rpg_extra（全局开关与数值）/rpg_spells（法术池）三件一体。
-- 加载位置：RPG 系依赖根，26 文件 require 'modules.rpg.table'（子模块经 rpg/core.lua 回挂；天资系、tank、
--   mining、top_button_order 等直取数值）；GUI 元素名常量也全部从这里发。
-- 机制：
--   * this 经 Global.register 持久化（下方三键）；on_init 才 reset_table 填默认——加载期只定形、不落数据。
--   * 17 个 GUI 元素名在加载期 Gui.uid_name 生成并挂到 Public（下方 uid 名区），是全 RPG GUI 的跨文件契约。
--   * 法术池写入、首读修剪与启用槽查询统一由 spell_pool.lua 维护。
-- 危险面：
--   * Global.register 发（下方 this 三键）：键签名即存档兼容面；rpg_extra 多字段被 wave_defense/tianfu 等
--     跨模块消费（enable_wave_defense/personal_tax_rate/surface_name 等），改字段＝连环断。
--   * reset_table 只许在 on_init/重置流程调——运行期误调＝清光全服玩家属性。
--   * 经验曲线 experience_levels：每级需求＝级数×8 累加，封顶 1000 级（下方循环）。

-- one table to rule them all!-- one table to rule them all!
local Global = require 'utils.global'
local Spells = require 'modules.rpg.spells'
local Event = require 'utils.event'
local Gui = require 'utils.gui'
local SpellPool = require 'modules.rpg.spell_pool'

local this = {
    rpg_extra = {},
    rpg_t = {},
    rpg_spells = Spells.conjure_items()
}

--! Gui Frames
local settings_frame_name = Gui.uid_name()
local save_button_name = Gui.uid_name()
local discard_button_name = Gui.uid_name()
local draw_main_frame_name = Gui.uid_name()
local main_frame_name = Gui.uid_name()
local settings_button_name = Gui.uid_name()
local transfer_button_name = Gui.uid_name()
local transfer_frame_name = Gui.uid_name()
local spell_gui_button_name = Gui.uid_name()
local spell_gui_frame_name = Gui.uid_name()
local enable_spawning_frame_name = Gui.uid_name()
local spell1_button_name = Gui.uid_name()
local spell2_button_name = Gui.uid_name()
local spell3_button_name = Gui.uid_name()
local spell_info_button_name = Gui.uid_name()
local spell_info_frame_name = Gui.uid_name()
local spell_info_close_button_name = Gui.uid_name()

Global.register(
    this,
    function(tbl)
        this = tbl
    end
)

local Public = {}

-- 注入 RPG 引用给 spells 模块
Spells.set_rpg_ref(Public)

Public.points_per_level = 5

local experience_levels = {0}
Public.experience_levels = experience_levels
for a = 1, 1000, 1 do -- max level
    experience_levels[#experience_levels + 1] = experience_levels[#experience_levels] + a * 8
end

-- The in-repo experience curve is strictly increasing. Find the last
-- strictly passed threshold without replaying intermediate levels.
function Public.find_reached_experience_level(levels, reached, limit, xp)
    if levels ~= experience_levels or getmetatable(levels) ~= nil then return nil end
    if reached >= limit or xp > levels[limit] then return limit end

    local step = 1
    local high = reached + step
    while xp > levels[high] do
        reached = high
        step = step * 2
        high = math.min(reached + step, limit)
    end
    while high - reached > 1 do
        local middle = math.floor((high + reached) / 2)
        if xp > levels[middle] then
            reached = middle
        else
            high = middle
        end
    end
    return reached
end

Public.gui_settings_levels = {
    ['reset_text_label'] = 50,
    ['stone_path_label'] = 20,
    ['one_punch_label'] = 30,
    ['flameboots_label'] = 100,
    ['explosive_bullets_label'] = 80
}

Public.die_cause = {
    ['ammo-turret'] = true,
    ['electric-turret'] = true,
    ['fluid-turret'] = true
}

Public.nth_tick = 18001
Public.visuals_delay = 1800
Public.xp_floating_text_color = {157, 157, 157}

Public.enemy_types = {
    ['unit'] = true,
    ['unit-spawner'] = true,
    ['turret'] = true,
    ['spider-unit'] = true
}

Public.classes = {
    ['engineer'] = 'ENGINEER',
    ['strength'] = 'MINER',
    ['magicka'] = 'SCIENTIST',
    ['dexterity'] = 'BEASTMASTER',
    ['vitality'] = 'SOLDIER'
}

Public.auto_allocate_nodes = {
    {'allocations.deactivated'},
    {'allocations.str'},
    {'allocations.mag'},
    {'allocations.dex'},
    {'allocations.vit'}
}

Public.auto_allocate_nodes_func = {
    'Deactivated',
    'Strength',
    'Magicka',
    'Dexterity',
    'Vitality'
}

function Public.reset_table()
    this.rpg_extra.debug = false
    this.rpg_extra.breached_walls = 1
    this.rpg_extra.reward_new_players = 0
    this.rpg_extra.level_limit_enabled = false
    this.rpg_extra.global_pool = 0
    this.rpg_extra.heal_modifier = 2
    this.rpg_extra.personal_tax_rate = 0.3
    this.rpg_extra.leftover_pool = 0
    this.rpg_extra.turret_kills_to_global_pool = false
    this.rpg_extra.difficulty = false
    this.rpg_extra.surface_name = 'nauvis'
    this.rpg_extra.enable_health_and_mana_bars = false
    this.rpg_extra.enable_mana = false
    this.rpg_extra.mana_limit = 1500
    this.rpg_extra.enable_wave_defense = false
    this.rpg_extra.enable_flame_boots = false
    this.rpg_extra.enable_explosive_bullets = false
    this.rpg_extra.enable_explosive_bullets_globally = false
    this.rpg_extra.mana_per_tick = 0.1
    this.rpg_extra.xp_modifier_when_mining = 0.0045
    this.rpg_extra.force_mana_per_tick = false
    this.rpg_extra.enable_stone_path = false
    this.rpg_extra.enable_auto_allocate = false
    this.rpg_extra.enable_one_punch = true
    this.rpg_extra.enable_one_punch_globally = false
    this.rpg_extra.disable_get_heal_modifier_from_using_fish = false
    this.rpg_extra.tweaked_crafting_items = {
        ['red-wire'] = true,
        ['green-wire'] = true,
        ['stone-furnace'] = true,
        ['wooden-chest'] = true,
        ['copper-cable'] = true,
        ['iron-stick'] = true,
        ['iron-gear-wheel'] = true,
        ['pipe'] = true
    }
    this.tweaked_crafting_items_enabled = false
    this.rpg_t = {}
    this.rpg_extra.rpg_xp_yield = {
        ['behemoth-biter'] = 13,
        ['behemoth-spitter'] = 13,
        ['behemoth-worm-turret'] = 52,
        ['big-biter'] = 6,
        ['big-spitter'] = 6,
        ['big-worm-turret'] = 39,
        ['biter-spawner'] = 52,
        ['character'] = 14,
        ['gun-turret'] = 7,
        ['laser-turret'] = 14,
        ['medium-biter'] = 4,
        ['medium-spitter'] = 4,
        ['medium-worm-turret'] = 26,
        ['small-biter'] = 1,
        ['small-spitter'] = 1,
        ['small-worm-turret'] = 13,
        ['spitter-spawner'] = 52,
        ['big-stomper-pentapod'] = 32,
        ['medium-stomper-pentapod'] = 21,
        ['small-stomper-pentapod'] = 13,
        ['big-strafer-pentapod'] = 24,
        ['medium-strafer-pentapod'] = 18,
        ['small-strafer-pentapod'] = 16,
        ['big-wriggler-pentapod'] = 6,
        ['medium-wriggler-pentapod'] = 2,
        ['small-wriggler-pentapod'] = 1
    }
end

--- Gets value from table
---@param key <string>
function Public.get(key)
    if key then
        return this[key]
    else
        return this
    end
end

--- Gets value from player rpg_t table
---@param key <string>
---@param value <string>
function Public.get_value_from_player(key, value)
    if key and value then
        if (this.rpg_t[key] and this.rpg_t[key][value]) then
            return this.rpg_t[key][value]
        end
        return false
    end
    if key then
        if this.rpg_t[key] then
            return this.rpg_t[key]
        end
        return false
    end
    return false
end

--- Sets value to player rpg_t table
---@param key <string>
---@param value <string>
---@param setter <string>
function Public.set_value_to_player(key, value, setter)
    if key and value then
        if (this.rpg_t[key] and this.rpg_t[key][value]) then
            this.rpg_t[key][value] = setter or false
        elseif (this.rpg_t[key] and not this.rpg_t[key][value]) then
            this.rpg_t[key][value] = setter or false
        end
    end
end

--- Sets a new table to rpg_t table
---@param key <string>
---@param tbl <string>
function Public.set_new_player_tbl(key, tbl)
    if key and tbl then
        if type(tbl) ~= 'table' then
            return error('Given parameter is not a table.')
        end

        this.rpg_t[key] = tbl
        return this.rpg_t[key]
    end
end

--- Removes a player from rpg_t table
---@param key <LuaPlayerIndex>
function Public.remove_player(index)
    if index then
        if this.rpg_t[index] then
            this.rpg_t[index] = nil
        end
    end
end

--- Sets value to table
---@param key <string>
function Public.set(key)
    if key then
        return this[key]
    else
        return this
    end
end

--- Toggle debug.
function Public.toggle_debug()
    if this.rpg_extra.debug then
        this.rpg_extra.debug = false
    else
        this.rpg_extra.debug = true
    end

    return this.rpg_extra.debug
end

--- Toggle debug.
function Public.toggle_debug_one_punch()
    if this.rpg_extra.debug_one_punch then
        this.rpg_extra.debug_one_punch = false
    else
        this.rpg_extra.debug_one_punch = true
    end

    return this.rpg_extra.debug_one_punch
end

--- Debug only.
---@param str <string>
function Public.debug_log(str)
    if not this.rpg_extra.debug then
        return
    end
    print(str)
end

--- Sets surface name for rpg_v2 to use
---@param name <string>
function Public.set_surface_name(name)
    if name then
        this.rpg_extra.surface_name = name
    else
        return error('No surface name given.', 2)
    end

    return this.rpg_extra.surface_name
end

-- Global 在读档时重新绑定 this，不能把旧的 rpg_extra 缓存在闭包中。
local function extra_setting(key)
    return function(value)
        this.rpg_extra[key] = value or false
        return this.rpg_extra[key]
    end
end

Public.enable_health_and_mana_bars = extra_setting('enable_health_and_mana_bars')
Public.enable_mana = extra_setting('enable_mana')
Public.enable_wave_defense = extra_setting('enable_wave_defense')
Public.enable_flame_boots = extra_setting('enable_flame_boots')
Public.enable_explosive_bullets_globally = extra_setting('enable_explosive_bullets_globally')
Public.enable_explosive_bullets = extra_setting('enable_explosive_bullets')

--- Fetches if the explosive bullets module is activated.
function Public.get_explosive_bullets()
    return this.rpg_extra.enable_explosive_bullets
end

Public.personal_tax_rate = extra_setting('personal_tax_rate')
Public.enable_stone_path = extra_setting('enable_stone_path')
Public.enable_auto_allocate = extra_setting('enable_auto_allocate')
Public.enable_one_punch = extra_setting('enable_one_punch')
Public.enable_one_punch_globally = extra_setting('enable_one_punch_globally')

SpellPool.attach(Public)

function Public.tweaked_crafting_items(tbl)
    if not tbl then
        return
    end

    if type(type) ~= 'table' then
        return
    end

    this.tweaked_crafting_items = tbl

    return this.tweaked_crafting_items
end

Public.get_itam_spell = Spells.itam_spell
Public.get_projectiles = Spells.projectile_types
Public.settings_frame_name = settings_frame_name
Public.save_button_name = save_button_name
Public.discard_button_name = discard_button_name
Public.draw_main_frame_name = draw_main_frame_name
Public.main_frame_name = main_frame_name
Public.settings_button_name = settings_button_name
Public.transfer_button_name = transfer_button_name
Public.transfer_frame_name = transfer_frame_name
Public.spell_gui_button_name = spell_gui_button_name
Public.spell_gui_frame_name = spell_gui_frame_name
Public.enable_spawning_frame_name = enable_spawning_frame_name
Public.spell1_button_name = spell1_button_name
Public.spell2_button_name = spell2_button_name
Public.spell3_button_name = spell3_button_name
Public.spell_info_button_name = spell_info_button_name
Public.spell_info_frame_name = spell_info_frame_name
Public.spell_info_close_button_name = spell_info_close_button_name

local on_init = function()
    Public.reset_table()
end

Event.on_init(on_init)

return Public
