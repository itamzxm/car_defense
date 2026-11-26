-- 便携充电站：点顶栏电池按钮，从 13 格内蓄电器抽电给装甲网格设备充电（Hanakocz 件）。
-- 加载位置：maps/amap/main.lua require。
-- 机制：每次点击充一轮；discharge_accumulators 只抽 energy>3MJ 的蓄电器、单台最多抽 2MJ，
--   全程按 storage.charging_station_multiplier 换算（默认 1:1）；只充 generator_power==0 的设备（发电机跳过）。
-- 危险面：storage.charging_station_multiplier 在 on_init 直建（非 Global.register 管道），本文件自产自销；
--   顶栏按钮走 Gui.add_top_element＋on_gui_click 按元素名分发（点击已接 SpamProtection 防抖）。

--made by Hanakocz
--charge your armor equipment from nearby accumulators!
--change storage.charging_station_multiplier if you want different conversion rate than 1:1.
local Event = require 'utils.event'
local SpamProtection = require 'utils.spam_protection'
local Gui = require 'utils.gui'

-- 文件内常量（数值与原硬编码逐一相同，勿改）：搜索半径 13 格；蓄电器存电须 >3MJ 才抽；单台单轮至多抽 2MJ
local ACCUMULATOR_SEARCH_RADIUS = 13
local ACCUMULATOR_MIN_ENERGY = 3000000
local ACCUMULATOR_MAX_DRAIN = 2000000

Gui.allow_player_to_toggle_top_element_visibility('charging_station')

local function draw_charging_gui()
    for _, player in pairs(game.connected_players) do
        if not Gui.get_button_flow(player).charging_station then
            -- 尺寸由 quick_bar_page_button 统一样式控制（40x40 正方形），不再单独设置
            Gui.add_top_element(player, {type = 'sprite-button', name = 'charging_station', sprite = 'item/battery-mk2-equipment', tooltip = {'modules.charging_station_tooltip'}})
        end
    end
end

local function discharge_accumulators(surface, position, force, power_needs)
    local accumulators = surface.find_entities_filtered {name = 'accumulator', force = force, position = position, radius = ACCUMULATOR_SEARCH_RADIUS}
    local power_drained = 0
    power_needs = power_needs * storage.charging_station_multiplier
    for _, accu in pairs(accumulators) do
        if accu.valid then
            if accu.energy > ACCUMULATOR_MIN_ENERGY and power_needs > 0 then
                if power_needs >= ACCUMULATOR_MAX_DRAIN then
                    power_drained = power_drained + ACCUMULATOR_MAX_DRAIN
                    accu.energy = accu.energy - ACCUMULATOR_MAX_DRAIN
                    power_needs = power_needs - ACCUMULATOR_MAX_DRAIN
                else
                    power_drained = power_drained + power_needs
                    accu.energy = accu.energy - power_needs
                end
            elseif power_needs <= 0 then
                break
            end
        end
    end
    return power_drained / storage.charging_station_multiplier
end

local function charge(player)
    if not player.character then
        return
    end
    local armor_inventory = player.get_inventory(defines.inventory.character_armor)
    if not armor_inventory.valid then
        return
    end
    local armor = armor_inventory[1]
    if not armor.valid_for_read then
        return
    end
    local grid = armor.grid
    if not grid or not grid.valid then
        return
    end
    local equip = grid.equipment
    for _, piece in pairs(equip) do
        if piece.valid and piece.generator_power == 0 then
            local energy_needs = piece.max_energy - piece.energy
            if energy_needs > 0 then
                local energy = discharge_accumulators(player.physical_surface, player.physical_position, player.force, energy_needs)
                if energy > 0 then
                    if piece.energy + energy >= piece.max_energy then
                        piece.energy = piece.max_energy
                    else
                        piece.energy = piece.energy + energy
                    end
                end
            end
        end
    end
end

local function on_player_joined_game(event)
    draw_charging_gui()
end

local function on_gui_click(event)
    if not event then
        return
    end
    if not event.element then
        return
    end
    if not event.element.valid then
        return
    end
    if event.element.name == 'charging_station' then
        local player = game.players[event.player_index]
        local is_spamming = SpamProtection.is_spamming(player, nil, 'Charging Station Gui Click')
        if is_spamming then
            return
        end
        charge(player)
        return
    end
end

local function on_init()
    storage.charging_station_multiplier = 1
end

Event.on_init(on_init)
Event.add(defines.events.on_player_joined_game, on_player_joined_game)
Event.add(defines.events.on_gui_click, on_gui_click)