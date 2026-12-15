-- 管理员视角查包：/inventory <玩家名> 打开目标玩家的背包/护甲/枪械/弹药/垃圾 Tab 面板（只读槽位展示）。
-- 加载位置：control.lua require（config.modules.show_inventory.enabled 开关）。
-- 机制：this.data[player_index] 存 {player_opened, last_tab}，经 Global.register 持久化；
--   目标背包变化（on_player_main_inventory_changed）时自动重画当前 Tab；gui_closed/离线前自动关窗。
-- 危险面：
--   * Global.register 发（下方 this.data）：存 LuaPlayer 引用，存档回载后失效，靠 validate_object 分支自愈清理。
--   * commands.add_command('inventory')：看自己仅限 admin；看他人无权限校验（全员开放，权限面注意）。

local Global = require 'utils.global'
local Color = require 'utils.color_presets'
local Event = require 'utils.event'

local this = {
    data = {}
}
local Public = {}

Global.register(
    this,
    function(tbl)
        this = tbl
    end
)

local function get_player_data(player, remove)
    if remove and this.data[player.index] then
        this.data[player.index] = nil
        return
    end
    if not this.data[player.index] then
        this.data[player.index] = {}
    end
    return this.data[player.index]
end

local function validate_object(obj)
    if not obj then
        return false
    end
    if not obj.valid then
        return false
    end
    return true
end

local function player_opened(player)
    local data = get_player_data(player)

    if not data then
        return false
    end

    local opened = data.player_opened

    if not validate_object(opened) then
        return false
    end

    return true, opened
end

local function validate_player(player)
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

local function close_player_inventory(player)
    local data = get_player_data(player)

    if not data then
        return
    end

    local gui = player.gui.screen

    if not validate_object(gui) then
        return
    end

    local element = gui.inventory_gui

    if not validate_object(element) then
        return
    end

    element.destroy()
    get_player_data(player, true)
end

local inventories = {
    Main = defines.inventory.character_main,
    Armor = defines.inventory.character_armor,
    Guns = defines.inventory.character_guns,
    Ammo = defines.inventory.character_ammo,
    Trash = defines.inventory.character_trash
}
local tab_order = {'Main', 'Armor', 'Guns', 'Ammo', 'Trash'}

-- 只复用当前 Lua VM 内不可变的原型样式数据，不缓存数目、观察者或 GUI 控件。
-- 每次仍按原顺序重建该页，保留原软关闭、换页和滚动容器生命周期。
local item_styles = {}
local quality_sprites = {}

local function add_slot(grid, stack)
    local appearance = item_styles[stack.name]
    if not appearance then
        local item = prototypes.item[stack.name]
        if not item then return end
        appearance = {sprite='item/' .. stack.name, tooltip=item.localised_name, qualities={}}
        item_styles[stack.name] = appearance
    end
    local quality = stack.quality
    local tooltip = appearance.tooltip
    local badge_sprite
    if quality and quality ~= 'normal' then
        tooltip = appearance.qualities[quality]
        if not tooltip then
            tooltip = {'', appearance.tooltip, '  [quality=' .. quality .. ']'}
            appearance.qualities[quality] = tooltip
        end
        badge_sprite = quality_sprites[quality]
        if not badge_sprite then
            badge_sprite = 'quality/' .. quality
            quality_sprites[quality] = badge_sprite
        end
    end
    local slot = grid.add{type='flow', direction='horizontal'}
    slot.style.horizontal_spacing = 0
    slot.add{
        type='sprite-button', sprite=appearance.sprite, number=stack.count,
        tooltip=tooltip, style='slot_button', enabled=false
    }
    if badge_sprite then
        local badge = slot.add{type='sprite-button', style='transparent_slot', sprite=badge_sprite, ignored_by_interaction=true}
        local style = badge.style
        style.size = 17
        style.padding = 0
        style.left_margin = -40
        style.right_margin = 23
    end
end

-- Factorio 2.x returns an array of stacks. Keep qualities separate on every redraw.
local function redraw_inventory(pane, target, tab)
    local inventory = target.get_inventory(inventories[tab])
    pane.clear()
    if not inventory then return end
    local grid = pane.add{type='table', column_count=11}
    for _, stack in ipairs(inventory.get_contents()) do
        add_slot(grid, stack)
    end
    if tab == 'Armor' and #inventory > 0 and inventory[1].valid_for_read and inventory[1].grid then
        for _, stack in ipairs(inventory[1].grid.get_contents()) do
            add_slot(grid, stack)
        end
    end
end

local function open_inventory(source, target)
    if not validate_player(source) or not validate_player(target) then return end
    source.opened = nil
    close_player_inventory(source)
    local frame = source.gui.screen.add{
        type='frame', name='inventory_gui', direction='vertical',
        caption={'inventory_view.title', target.name}
    }
    frame.auto_center = true
    frame.style.padding = 12
    frame.style.minimal_width = 540
    local panel = frame.add{type='tabbed-pane', name='tabbed_pane'}
    for _, name in ipairs(tab_order) do
        local tab = panel.add{type='tab', caption={'inventory_view.' .. name}, name=name}
        local pane = panel.add{
            type='scroll-pane', name=name .. 'tab', direction='vertical',
            vertical_scroll_policy='auto', horizontal_scroll_policy='never'
        }
        pane.style.height = 240
        pane.style.horizontally_stretchable = true
        pane.style.padding = 6
        panel.add_tab(tab, pane)
        redraw_inventory(pane, target, name)
    end
    panel.selected_tab_index = 1
    local data = get_player_data(source)
    data.player_opened = target
    data.last_tab = 'Main'
    source.opened = frame
end

local function on_gui_click(event)
    local tab = event.element
    if not (tab and tab.valid and tab.type == 'tab' and inventories[tab.name]) then return end
    local player = game.players[event.player_index]
    local frame = player.gui.screen.inventory_gui
    if not frame or tab.parent ~= frame.tabbed_pane then return end
    local valid, target = player_opened(player)
    if valid and validate_player(target) then
        get_player_data(player).last_tab = tab.name
        redraw_inventory(frame.tabbed_pane[tab.name .. 'tab'], target, tab.name)
    end
end



local function gui_closed(event)
    local player = game.players[event.player_index]

    local type = event.gui_type

    if type == defines.gui_type.custom then
        local data = get_player_data(player)
        if not data then
            return
        end
        close_player_inventory(player)
    end
end

local function on_pre_player_left_game(event)
    local player = game.players[event.player_index]
    close_player_inventory(player)
end

local function update_gui(event)
    for _, player in pairs(game.connected_players) do
        local data = this.data[player.index]
        if data and data.player_opened then
            local target = data.player_opened
            if not validate_player(target) then
                close_player_inventory(player)
            elseif event.player_index == target.index then
                local pane = Public.get_active_frame(player)
                if pane and inventories[data.last_tab] and pane.name == data.last_tab .. 'tab' then
                    redraw_inventory(pane, target, data.last_tab)
                end
            end
        end
    end
end

function Public.show_inventory(player, target_player)
    if not validate_player(player) then return end
    if target_player == player and not player.admin then
        return player.print('Cannot open self.', Color.warning)
    end
    local valid, opened = player_opened(player)
    if valid and target_player == opened then
        return player.print('You are already viewing this players inventory.', Color.warning)
    end
    if validate_player(target_player) then
        open_inventory(player, target_player)
    else
        player.print('Please type a name of a player who is connected.', Color.warning)
    end
end

commands.add_command('inventory', 'Opens a players inventory!', function(cmd)
    if cmd.parameter then Public.show_inventory(game.player, game.players[cmd.parameter]) end
end)

function Public.get_active_frame(player)
    if not player.gui.screen.inventory_gui then
        return false
    end
    return player.gui.screen.inventory_gui.tabbed_pane.tabs[player.gui.screen.inventory_gui.tabbed_pane.selected_tab_index].content
end

function Public.get(key)
    if key then
        return this[key]
    else
        return this
    end
end

Event.add(defines.events.on_player_main_inventory_changed, update_gui)
Event.add(defines.events.on_gui_closed, gui_closed)
Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_pre_player_left_game, on_pre_player_left_game)

return Public
