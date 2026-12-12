local Ui = require 'utils.gui_theme'
-- ic/gui.lua —— 车内空间主面板 GUI：顶栏入口与车内管理页签（comfy_panel Tabs 集成），
-- 并监听 used_car_door 自定义事件做开门联动。
-- 加载位置：require 'maps.amap.ic.gui'＝ic/main.lua、ic/minimap.lua。
-- 危险面：事件注册 2 处（on_gui_closed / ICT.events.used_car_door）；零 Token.register / 零 Global.register；
--   对外接口 Public.draw_main_frame / toggle / add_toolbar / remove_toolbar / integration_frame_name。
local ICT = require 'maps.amap.ic.table'
local Functions = require 'maps.amap.ic.functions'
local Color = require 'utils.color_presets'
local Gui = require 'utils.gui'
local Tabs = require 'comfy_panel.main'
local Event = require 'utils.event'
local WD = require 'modules.wave_defense.table'
local diff = require 'maps.amap.diff'
local World = require 'maps.amap.world.framework'
local Public = {}
local insert = table.insert
local Collapse = require 'modules.collapse'

-- ! Gui Frames
local save_add_player_button_name = Gui.uid_name()
local save_transfer_car_button_name = Gui.uid_name()
local discard_add_player_button_name = Gui.uid_name()
local transfer_player_select_name = Gui.uid_name()
local discard_transfer_car_button_name = Gui.uid_name()
local main_frame_name = Gui.uid_name()
local draw_add_player_frame_name = Gui.uid_name()
local draw_transfer_car_frame_name = Gui.uid_name()
local main_toolbar_name = Gui.uid_name()
local add_player_name = Gui.uid_name()
local transfer_car_name = Gui.uid_name()
local allow_anyone_to_enter_name = Gui.uid_name()
local kick_player_name = Gui.uid_name()

local rpgtable = require 'modules.rpg.table'
local Alert = require 'utils.alert'
local Loot = require 'maps.amap.loot'
local WPT = require 'maps.amap.table'
local TPT = require 'maps.amap.tianfu_table'

local cool = Gui.uid_name()
local buyxp = Gui.uid_name()
local stop_wave = Gui.uid_name()

local up_coin = Gui.uid_name()
local up_xp = Gui.uid_name()
local up_jijing = Gui.uid_name()

local integration_button_name = Gui.uid_name()
local integration_frame_name = Gui.uid_name()

Gui.allow_player_to_toggle_top_element_visibility(integration_button_name)

local raise_event = script.raise_event
local add_toolbar
local remove_toolbar

local function increment(t, k)
    t[k] = true
end

local function decrement(t, k)
    t[k] = nil
end

local function crate_water(surface, position)
    for i = 1, 3 do
        for b = 1, 3 do
            local p = {
                x = position.x - b + 2,
                y = position.y - i - 2
            }
            if surface.can_place_entity {
                name = 'iron-chest',
                position = p
            } then
                surface.set_tiles({{
                    name = "water",
                    position = p
                }})
            end
        end
    end
    local oil = surface.count_entities_filtered{
        position = {x = position.x, y = position.y + 4},
        name = "crude-oil", radius = 25, limit = 1
    }
    if oil == 0 then
        surface.create_entity({
            name = "crude-oil",
            position = {
                x = position.x,
                y = position.y + 4
            }
        })
    end
end

local ore_patches = {
    {name = 'iron-ore', x = 1, y = 1},
    {name = 'copper-ore', x = -1, y = 1},
    {name = 'stone', x = 1, y = -1},
    {name = 'coal', x = -1, y = -1}
}

local function crate_ore(surface, position)
    local amount = WPT.get().world_number == 7 and 750 or 125
    -- 保留同格第一个资源的优先级。查询和放置参数只在当次点击同步复用。
    local point = {}
    local query = {position = point, radius = 0.5, type = 'resource', limit = 1}
    for _, patch in ipairs(ore_patches) do
        local placement = {name = patch.name, position = point}
        local resource = {name = patch.name, position = point, amount = amount}
        for a = 4, 23 do
            point.x = position.x + patch.x * a
            for b = 4, 23 do
                point.y = position.y + patch.y * b
                local existing = surface.find_entities_filtered(query)[1]
                if existing then
                    if existing.name == patch.name then existing.amount = existing.amount + amount end
                elseif surface.can_place_entity(placement) then
                    surface.create_entity(resource)
                end
            end
        end
    end
end
local function create_player_table(player)
    local trust_system = ICT.get('trust_system')
    if not trust_system[player.index] then
        trust_system[player.index] = {
            players = {
                [player.name] = true
            },
            allow_anyone = 'right'
        }
    end
    return trust_system[player.index]
end

local function does_player_table_exist(player)
    return not not ICT.get('trust_system')[player.index]
end

local function get_players(player, frame, all)
    local tbl = {}
    local players = game.connected_players
    local trusted = create_player_table(player).players
    local show_all = all or not next(trusted)
    for _, p in pairs(players) do
        if show_all or not trusted[p.name] then insert(tbl, tostring(p.name)) end
    end
    insert(tbl, {'amap.ic_select_player'})

    local selected_index = #tbl

    local f = frame.add({
        type = 'drop-down',
        name = transfer_player_select_name,
        items = tbl,
        selected_index = selected_index
    })
    return f
end

local function transfer_player_table(player, new_player)
    local trust_system = ICT.get('trust_system')
    if not trust_system[player.index] then
        return false
    end

    if player.index == new_player.index then
        return false
    end

    if not trust_system[new_player.index] then
        trust_system[new_player.index] = trust_system[player.index]
        local name = new_player.name

        if not trust_system[new_player.index].players[name] then
            increment(trust_system[new_player.index].players, name)
        end

        local cars = ICT.get('cars')
        local renders = ICT.get('renders')
        local c = Functions.get_owner_car_object(cars, player)
        local car = cars[c]
        car.owner = new_player.index

        Functions.render_owner_text(renders, player, car.entity, new_player)

        remove_toolbar(player)
        add_toolbar(new_player)

        local old_index = player.index
        local new_index = new_player.index

        local this = WPT.get()

        this.tank[new_index] = this.tank[old_index]
        this.tank[old_index] = nil
        this.have_been_put_tank[new_index] = true
        this.have_been_put_tank[old_index] = false
        this.whos_tank[new_index] = this.whos_tank[old_index]
        this.whos_tank[old_index] = nil

        if this.time_weights[old_index] then
            this.time_weights[new_index] = this.time_weights[old_index]
            this.time_weights[old_index] = 0
        end

        if this.car_pos[old_index] then
            this.car_pos[new_index] = this.car_pos[old_index]
            this.car_pos[old_index] = nil
        end

        if this.spidertron[old_index] then
            if not this.spidertron[new_index] then
                this.spidertron[new_index] = true
                this.spidertron[old_index] = false
            end
        end

        trust_system[player.index] = nil
    else
        return false
    end

    return trust_system[new_player.index]
end

local function remove_main_frame(main_frame)
    if not main_frame or not main_frame.valid then
        return
    end

    Gui.remove_data_recursively(main_frame)
    main_frame.destroy()
end

-- 两个入口共用名单、开关和按钮布局。转让包括已信任的玩家，并额外显示风险提示。
local add_access = {
    name = draw_add_player_frame_name, caption = 'amap.ic_add_player',
    discard = discard_add_player_button_name, save = save_add_player_button_name
}
local transfer_access = {
    name = draw_transfer_car_frame_name, caption = 'amap.ic_transfer_car', transfer = true,
    discard = discard_transfer_car_button_name, save = save_transfer_car_button_name
}

local function draw_access_dialog(player, frame, dialog)
    local main_frame = frame.add({
        type = 'frame',
        name = dialog.name,
        caption = {dialog.caption},
        direction = 'vertical'
    })
    local main_frame_style = main_frame.style
    main_frame_style.width = 370
    main_frame_style.use_header_filler = true

    local inside_frame = main_frame.add {
        type = 'frame',
        style = Ui.inset
    }
    local inside_frame_style = inside_frame.style
    inside_frame_style.padding = 0
    local inside_table = inside_frame.add {
        type = 'table',
        column_count = 1
    }
    local inside_table_style = inside_table.style
    inside_table_style.vertical_spacing = 5
    inside_table_style.top_padding = 10
    inside_table_style.left_padding = 10
    inside_table_style.right_padding = 0
    inside_table_style.bottom_padding = 10
    inside_table_style.width = 325

    if dialog.transfer then
        local warning = main_frame.add{type = 'label', caption = {'ic.warning'}}
        warning.style.font_color = Ui.danger
    end
    local selection = get_players(player, main_frame, dialog.transfer)
    local bottom_flow = main_frame.add({
        type = 'flow',
        direction = 'horizontal'
    })

    local left_flow = bottom_flow.add({
        type = 'flow'
    })
    left_flow.style.horizontal_align = 'left'
    left_flow.style.horizontally_stretchable = true

    local close_button = left_flow.add({
        type = 'button',
        name = dialog.discard,
        caption = {'amap.ic_discard'}
    })
    close_button.style = 'back_button'
    close_button.style.maximal_width = 100

    local right_flow = bottom_flow.add({
        type = 'flow'
    })
    right_flow.style.horizontal_align = 'right'

    local save_button = right_flow.add({
        type = 'button',
        name = dialog.save,
        caption = {'amap.ic_save'}
    })
    save_button.style = 'confirm_button'
    save_button.style.maximal_width = 100

    Gui.set_data(save_button, selection)
end

local function access_dialog(dialog, close_only)
    return function(event)
        local player = event.player
        if not (player and player.valid and player.character) then return end
        local frame = player.gui.screen[main_frame_name]
        if not (frame and frame.valid) then return end
        local current = frame[dialog.name]
        if current and current.valid then
            current.destroy()
        elseif not close_only then
            draw_access_dialog(player, frame, dialog)
        end
    end
end

local free_chest_after, shop_limit = 10, 10000
local function pause_price(count)
    return count * 3000 + 1
end

local function action_button(flow, name, sprite, tooltip)
    local cell = flow.add{type='flow', direction='vertical'}
    cell.style.horizontal_align = 'center'
    cell.style.vertical_spacing = 2
    local button = cell.add{type='sprite-button', sprite=sprite, name=name, tooltip=tooltip, style='slot_button'}
    button.style.size = {86, 46}
    local label = cell.add{type='label', caption={'ic.' .. name}, tooltip=tooltip}
    label.style.font_color = Ui.text
    label.style.font = 'default-bold'
end

local function close_button(parent, name)
    local flow = parent.add{type = 'flow', direction = 'horizontal'}
    flow.style.horizontal_align = 'center'
    flow.style.horizontally_stretchable = true
    flow.style.top_padding = 10
    local button = flow.add{type = 'button', caption = {'ic.close'}, name = name, tooltip = {'ic.close'}}
    Ui.button(button, Ui.muted).style.width = 120
end
local function draw_integration_frame(player)
    local main_frame = player.gui.screen.add({
        type = 'frame',
        name = integration_frame_name,
        caption = {'amap.ic_car_functions'},
        direction = 'vertical'
    })

    main_frame.auto_center = false
    main_frame.location = {x = math.min(475, math.max(0, player.display_resolution.width - 460 * player.display_scale)), y = 62 * player.display_scale}
    local main_frame_style = main_frame.style
    main_frame_style.width = 450
    main_frame_style.use_header_filler = false

    local inside_frame = main_frame.add {
        type = 'frame',
        style = Ui.inset
    }
    inside_frame.style.padding = 0

    -- 【修改点1】改为单列布局，避免列宽相互影响
    local inside_table = inside_frame.add {
        type = 'table',
        column_count = 1  
    }
    local inside_table_style = inside_table.style
    inside_table_style.vertical_spacing = 10
    inside_table_style.top_padding = 15
    inside_table_style.left_padding = 15 -- 稍微增加左边距，整体更美观
    inside_table_style.right_padding = 15
    inside_table_style.bottom_padding = 15
    inside_table_style.width = 440 -- 稍微调整适应 Frame 宽度

    -- 【修改点2】创建一个总的按钮容器，让两组按钮在同一行紧挨着显示
    local main_functions_flow = inside_table.add{type='flow', direction='horizontal'}
    main_functions_flow.style.horizontal_spacing = 12
    action_button(main_functions_flow, 'integration_car_settings', 'item/spidertron', {'ic.car_settings_tooltip'})
    action_button(main_functions_flow, 'integration_chest', 'item/storage-chest', {'ic.chest_tooltip'})
    action_button(main_functions_flow, 'integration_chest_quality', 'item/steel-chest', {'ic.chest_quality_tooltip'})

    local talents, index = TPT.get(), player.index
    local items = talents.chaoshikongshangdian_items and talents.chaoshikongshangdian_items[index]
    if items and #items > 0 then
        local spent = talents.chaoshikongshangdian_spent[index] or 0
        action_button(main_functions_flow, 'integration_chaoshikongshangdian', 'entity/market',
            {'tianfu.chaoshikongshangdian_open_tooltip', #items, shop_limit - spent})
    end

    local upgrade_flow = inside_table.add{type = 'flow', direction = 'horizontal'}
    upgrade_flow.style.horizontal_spacing = 12
    action_button(upgrade_flow, 'integration_buy_xp', 'item/rocket-part', {'ic.buy_xp_tooltip'})
    action_button(upgrade_flow, 'integration_buy_resources', 'item/iron-ore', {'ic.buy_resources_tooltip'})
    local this = WPT.get()
    action_button(upgrade_flow, 'integration_stop_wave', 'entity/behemoth-biter',
        {'amap.ic_pause_wave_price', pause_price(this.stop_wave or 0)})

    -- 信息显示区域 (现在它在第2行，因为 column_count=1)
    local info_flow = inside_table.add {
        type = 'flow',
        direction = 'vertical'
    }
    info_flow.style.vertical_spacing = 4
    

    
    -- 显示当前等级信息
    if this.qcdj[index] then
        local xp = 2 + (this.qcdj[index] - 1) * 2
        local coin = 10 + (this.qcdj[index] - 1) * 4
        local level_label = info_flow.add({
            type = 'label',
            caption = {'ic.current_level', this.qcdj[index], xp, coin}
        })
        level_label.style.font = 'default-bold'
    end

    local purchased = this.quality_chest_purchases[index] or 0
    if purchased >= 0 then
        local left = free_chest_after - purchased
        local caption = left == 0 and {'ic.quality_chest_free'} or {'ic.quality_chest_progress', purchased, left}
        local progress = info_flow.add{type = 'label', caption = caption}
        progress.style.font = 'default-bold'
        progress.style.font_color = Ui.title
    end
    local ores, pauses = this.ore_record[index] or 0, this.stop_wave or 0
    if ores >= 0 then info_flow.add{type = 'label', caption = {'amap.ic_ore_purchase_count', ores}} end
    if pauses >= 0 then info_flow.add{type = 'label', caption = {'amap.ic_pause_wave_count', pauses}} end
    close_button(inside_table, 'integration_close')
    player.opened = main_frame
end

local function draw_chaoshikongshangdian_frame(player, notify_empty)
    local items = TPT.get().chaoshikongshangdian_items
    local shop_items = items and items[player.index]
    if not shop_items or #shop_items == 0 then
        if notify_empty then player.print({'tianfu.chaoshikongshangdian_no_item'}) end
        return
    end

    local screen = player.gui.screen
    local existing_frame = screen['chaoshikongshangdian_frame']
    if existing_frame and existing_frame.valid then
        existing_frame.destroy()
    end

    local main_frame = player.gui.screen.add({
        type = 'frame',
        name = 'chaoshikongshangdian_frame',
        caption = {'tianfu.chaoshikongshangdian_title'},
        direction = 'vertical'
    })

    main_frame.auto_center = false
    main_frame.location = {x = math.min(500, math.max(0, player.display_resolution.width - 610 * player.display_scale)), y = 100 * player.display_scale}
    local main_frame_style = main_frame.style
    main_frame_style.width = 600
    main_frame_style.use_header_filler = false

    local inside_frame = main_frame.add {
        type = 'frame',
        style = Ui.inset
    }
    inside_frame.style.padding = 0

    local scroll_pane = inside_frame.add {
        type = 'scroll-pane',
        direction = 'vertical'
    }
    scroll_pane.style.maximal_height = 350

    local items_table = scroll_pane.add {
        type = 'table',
        column_count = 6
    }
    items_table.style.horizontal_spacing = 5
    items_table.style.vertical_spacing = 5
    items_table.style.top_padding = 5
    items_table.style.left_padding = 5
    items_table.style.right_padding = 5
    items_table.style.bottom_padding = 5

    for i, item in ipairs(shop_items) do
        local item_prototype = prototypes.item[item.item_name]
        if item_prototype then
            local item_flow = items_table.add {
                type = 'flow',
                direction = 'vertical'
            }
            item_flow.style.horizontal_align = 'center'
            item_flow.style.minimal_width = 80

            local item_btn = item_flow.add({
                type = 'sprite-button',
                sprite = 'item/' .. item.item_name,
                name = 'chaoshikongshangdian_purchase_btn',
                tooltip = {'tianfu.chaoshikongshangdian_item_tooltip', item_prototype.localised_name or item.item_name, item.price}
            })
            item_btn.style.minimal_width = 60
            item_btn.style.minimal_height = 60
            
            Gui.set_data(item_btn, item.item_name)

            local price_label = item_flow.add({
                type = 'label',
                caption = {'ic.chaoshikongshangdian_price', item.price}
            })
            price_label.style.font = 'default'
            price_label.style.font_color = Ui.title
        end
    end

    close_button(main_frame, 'chaoshikongshangdian_close')
    player.opened = main_frame
end

local function draw_players(data)
    local player_table = data.player_table
    local add_player_frame = data.add_player_frame
    local player = data.player
    local player_list = create_player_table(player)

    for p, _ in pairs(player_list.players) do
        Gui.set_data(add_player_frame, p)
        local t_label = player_table.add({
            type = 'label',
            caption = p
        })
        t_label.style.minimal_width = 75
        t_label.style.horizontal_align = 'center'

        local a_label = player_table.add({
            type = 'label',
            caption = '✔️'
        })
        a_label.style.minimal_width = 75
        a_label.style.horizontal_align = 'center'
        a_label.style.font = 'default-large-bold'

        local kick_flow = player_table.add {
            type = 'flow'
        }
        local kick_player_button = kick_flow.add({
            type = 'button',
            caption = {'amap.ic_remove_player', p},
            name = kick_player_name
        })
        if player.name == t_label.caption then
            kick_player_button.enabled = false
        end
        kick_player_button.style.minimal_width = 75
        Gui.set_data(kick_player_button, p)
    end
end

local function draw_main_frame(player)
    local main_frame = player.gui.screen.add({
        type = 'frame',
        name = main_frame_name,
        caption = {'ic.car_settings_title'},
        direction = 'vertical'
    })

    main_frame.auto_center = true
    local main_frame_style = main_frame.style
    main_frame_style.width = 400
    main_frame_style.use_header_filler = true

    local inside_frame = main_frame.add {
        type = 'frame',
        style = Ui.inset
    }
    local inside_frame_style = inside_frame.style
    inside_frame_style.padding = 0

    local inside_table = inside_frame.add {
        type = 'table',
        column_count = 1
    }
    local inside_table_style = inside_table.style
    inside_table_style.vertical_spacing = 5
    inside_table_style.top_padding = 10
    inside_table_style.left_padding = 10
    inside_table_style.right_padding = 0
    inside_table_style.bottom_padding = 10
    inside_table_style.width = 350

    local player_list = create_player_table(player)

    local add_player_frame = inside_table.add({
        type = 'button',
        caption = {'amap.ic_add_player'},
        name = add_player_name
    })
    local transfer_car_frame = inside_table.add({
        type = 'button',
        caption = {'amap.ic_transfer_car'},
        name = transfer_car_name
    })
    Ui.button(add_player_frame, Ui.title).style.width = 310
    Ui.button(transfer_car_frame, Ui.active).style.width = 310
    local allow_anyone_to_enter = inside_table.add({
        type = 'switch',
        name = allow_anyone_to_enter_name,
        switch_state = player_list.allow_anyone,
        allow_none_state = false,
        left_label_caption = {'ic.allow_all'},
        right_label_caption = {'ic.click_toggle'}
    })

    local player_table = inside_table.add {
        type = 'table',
        column_count = 3,
        draw_horizontal_lines = true,
        draw_vertical_lines = true,
        vertical_centering = true
    }
    local player_table_style = player_table.style
    player_table_style.vertical_spacing = 10
    player_table_style.width = 350
    player_table_style.horizontal_spacing = 30

    local name_label = player_table.add({
        type = 'label',
        caption = {'ic.name'},
        tooltip = ''
    })
    name_label.style.minimal_width = 75
    name_label.style.horizontal_align = 'center'

    local trusted_label = player_table.add({
        type = 'label',
        caption = {'ic.allowed'},
        tooltip = ''
    })
    trusted_label.style.minimal_width = 75
    trusted_label.style.horizontal_align = 'center'

    local operations_label = player_table.add({
        type = 'label',
        caption = {'amap.ic_operation'},
        tooltip = ''
    })
    operations_label.style.minimal_width = 75
    operations_label.style.horizontal_align = 'center'

    local data = {
        player_table = player_table,
        add_player_frame = add_player_frame,
        transfer_car_frame = transfer_car_frame,
        allow_anyone_to_enter = allow_anyone_to_enter,
        player = player
    }
    draw_players(data)

    player.opened = main_frame
end

local function add_stop_botton(player)
    local count = WPT.get().stop_wave
    if count >= 12 then return end
    Gui.add_top_element(player, {
        type = 'sprite-button', sprite = 'entity/behemoth-biter', name = stop_wave,
        tooltip = {'ic.pause_wave_price', math.min(100000, pause_price(count))}
    })
end

local function toggle(player, recreate)
    local screen = player.gui.screen
    local main_frame = screen[main_frame_name]

    if recreate and main_frame then
      
        remove_main_frame(main_frame)
        draw_main_frame(player)
        return
    end
    if main_frame then
        remove_main_frame(main_frame)
        Tabs.comfy_panel_restore_left_gui(player)
    else
        Tabs.comfy_panel_clear_left_gui(player)
        draw_main_frame(player)
    end
end

add_toolbar = function(player, remove)
    local button = Gui.get_button_flow(player)[integration_button_name]
    if button then
        if remove then button.destroy() end
        return
    end
    Gui.add_top_element(player, {
        type = 'sprite-button', sprite = 'item/rocket-silo',
        name = integration_button_name, tooltip = {'ic.integration_tooltip'}
    })
end

remove_toolbar = function(player)
    local screen = player.gui.screen
    local main = screen[main_frame_name]
    if main and main.valid then remove_main_frame(main) end
    local button = Gui.get_button_flow(player)[integration_button_name]
    if not button then return end
    button.destroy()
    local shop = screen['chaoshikongshangdian_frame']
    if shop and shop.valid then shop.destroy() end
    local panel = screen[integration_frame_name]
    if panel and panel.valid then panel.destroy() end
end

local function trigger_on_used_car_door(data)
    local state = data.state
    local player = data.player

    if state == 'add' then
        add_toolbar(player)
    elseif state == 'remove' then
        remove_toolbar(player)
    end
end

-- 整合面板与老工具栏保留各自注册位置。老工具栏普通箱在开箱后扣费。
local function open_chest(player, quality, pay_after)
    if not player.character then return end
    local index, purchases, free = player.index
    local cost = quality and 5000 or 3000
    if quality then
        local this = WPT.get()
        purchases = this.quality_chest_purchases
        if not purchases then
            purchases = {}
            this.quality_chest_purchases = purchases
        end
        if not purchases[index] then purchases[index] = 0 end
        free = purchases[index] >= free_chest_after
        if free then cost = 0 end
    end
    if player.character.get_item_count('coin') < cost then
        player.print({'amap.noenough'})
        return
    end
    local luck = math.floor(math.random(1, 150))
    player.print({'amap.lucknb', luck})
    if free then
        player.print({'amap.quality_chest_free'})
        purchases[index] = 0
    elseif not pay_after then
        if quality then purchases[index] = purchases[index] + 1 end
        player.remove_item{name = 'coin', count = cost}
    end
    if quality then
        local left = free_chest_after - purchases[index]
        if left > 0 then player.print({'amap.quality_chest_purchases_left', left}) end
    end
    local surface = player.physical_surface
    local pos = surface.find_non_colliding_position("steel-chest", player.physical_position, 20, 1, true)
    local generate = quality and Loot.cool_with_quality or Loot.cool
    generate(surface, pos or player.physical_position, 'steel-chest', luck * 5 + 100)
    Alert.alert_player(player, 5, {'amap.whatopen'})
    if pay_after then player.remove_item{name = 'coin', count = cost} end
end

local function buy_experience(player)
    if not player.character then return end
    if player.character.get_item_count('coin') < 5000 then
        player.print({'amap.noenough'})
        return
    end
    local rpg_t = rpgtable.get('rpg_t')
    Alert.alert_player(player, 5, {'amap.buyover'})
    local data = rpg_t[player.index]
    data.xp = data.xp + 1000
    player.remove_item{name = 'coin', count = 5000}
end

Gui.on_click(cool, function(event)
    open_chest(event.player, false, true)
end)

Gui.on_click('integration_chest_quality', function(event)
    local player = event.player
    if player and player.valid then open_chest(player, true) end
end)
-- 整合面板内的按钮处理
Gui.on_click('integration_car_settings', function(event)
    local player = event.player
    if not player or not player.valid then return end
    
    -- 关闭整合面板
    local screen = player.gui.screen
    local frame = screen[integration_frame_name]
    if frame and frame.valid then
        frame.destroy()
    end
    
    -- 打开汽车设置面板
    draw_main_frame(player)
end)

Gui.on_click('integration_chest', function(event)
    local player = event.player
    if player and player.valid then open_chest(player, false) end
end)

Gui.on_click('integration_buy_xp', function(event)
    local player = event.player
    if player and player.valid then buy_experience(player) end
end)
Gui.on_click('integration_buy_resources', function(event)
    local player = event.player
    if not player or not player.valid or not player.character then return end

    -- 当前世界禁用汽车内生成矿物（纯塔防无矿设计）
    local map = diff.get()
    if World.get_field(map.world, 'disable_car_resource_generation') then
        player.print("塔防世界禁止在汽车内生成矿物！", {r=1, g=0.3, b=0.3})
        return
    end

    local this, index = WPT.get(), player.index
    -- 面板打开后车辆仍可能被移交或销毁。检查通过才允许生成资源和扣费。
    local vehicle = this.tank and this.tank[index]
    if not (vehicle and vehicle.valid) then
        player.print({'amap.no_put_tank'})
        return
    end
    local record = this.ore_record
    local purchases = record[index] or 0
    -- 首次免费。先塞一万再扣回会受背包容量影响，可能倒扣已有余额。
    local cost = purchases == 0 and 0 or (math.floor(purchases / 2) + 1) * 10000
    if cost > 0 and player.character.get_item_count('coin') < cost then
        player.print({'amap.noenough'})
        return
    end
    player.print({'amap.over_ore'})
    if cost > 0 then player.remove_item{name = 'coin', count = cost} end
    local surface, position = vehicle.surface, vehicle.position
    crate_ore(surface, position)
    crate_water(surface, position)
    record[index] = purchases + 1
end)

local function pause_waves(player, integrated)
    if not player.character then return end
    local map = diff.get()
    if World.get_field(map.world, 'disable_stop_wave') then
        player.print("塔防世界无法暂停波防！", {r=1, g=0.3, b=0.3})
        return false
    end
    local this = WPT.get()
    if this.stop_wave >= 12 then
        player.print({'amap.stop_wave_max_reached'})
        return false
    end
    local wave = WD.get('wave_number')
    if wave <= 0 or (wave >= 2600 and wave <= 3005) then
        player.print({'amap.stop_wave_wave_too_low'})
        return false
    end
    if this.last_stop_time > 0 and this.last_stop_time + 60 * 60 * 30 >= game.tick then
        player.print({'amap.stop_wave_cooldown'})
        return
    end
    local cost = pause_price(this.stop_wave)
    if player.character.get_item_count('coin') < cost then
        player.print({'amap.noenough'})
        return
    end
    WD.get_table().game_lost = true
    this.stop_time = this.stop_time + 60 * 60 * 15
    this.stop_wave = this.stop_wave + 1
    local key = integrated and this.world_number == 10 and 'amap.buy_stop_wave_world10' or 'amap.buy_stop_wave'
    game.print({key, player.name, this.stop_time / 3600})
    player.remove_item{name = 'coin', count = cost}
    this.last_stop_time = game.tick
    Collapse.start_now(false)
    local button = Gui.get_button_flow(player)[stop_wave]
    if button then
        button.destroy()
        add_stop_botton(player)
    end
end

Gui.on_click('integration_stop_wave', function(event)
    local player = event.player
    if player and player.valid then return pause_waves(player, true) end
end)

Gui.on_click('integration_chaoshikongshangdian', function(event)
    local player = event.player
    if player and player.valid then draw_chaoshikongshangdian_frame(player, true) end
end)

local function close_panel(name)
    return function(event)
        local player = event.player
        if not player or not player.valid then return end
        local frame = player.gui.screen[name]
        if frame and frame.valid then frame.destroy() end
    end
end

Gui.on_click('integration_close', close_panel(integration_frame_name))
Gui.on_click('chaoshikongshangdian_close', close_panel('chaoshikongshangdian_frame'))
Gui.on_click('chaoshikongshangdian_purchase_btn', function(event)
    local player = event.player
    if not player or not player.valid or not player.character then return end
    
    local element = event.element
    local item_name = Gui.get_data(element)
    
    if not item_name then return end
    
    local tianfu_this = TPT.get()
    local index = player.index
    
    if not tianfu_this.chaoshikongshangdian_items or not tianfu_this.chaoshikongshangdian_items[index] then
        player.print({'tianfu.chaoshikongshangdian_no_item'})
        return
    end
    
    local shop_items = tianfu_this.chaoshikongshangdian_items[index]
    
    local item
    for _, offer in ipairs(shop_items) do
        if offer.item_name == item_name then
            item = offer
            break
        end
    end
    if not item then return end
    local price, item_count = item.price, item.item_count
    local spent = tianfu_this.chaoshikongshangdian_spent[index] or 0
    local max_spent = shop_limit
    
    if spent + price > max_spent then
        player.print({'tianfu.chaoshikongshangdian_limit_reached', max_spent})
        return
    end
    
    if player.character.get_item_count('coin') >= price then
        -- 商品每单一件。先扣币允许用腾出的格子收货，失败原额退回且不记消费。
        player.remove_item{name = 'coin', count = price}
        local received = player.insert{name = item_name, count = item_count}
        if received == 0 then
            local refunded = player.insert{name = 'coin', count = price}
            if refunded < price then
                player.physical_surface.spill_item_stack{
                    position = player.physical_position, stack = {name = 'coin', count = price - refunded},
                    allow_belts = false, drop_full_stack = true
                }
            end
            player.print({'amap.mkt_inventory_full'})
            return
        end
        local item_prototype = prototypes.item[item_name]
        local item_localised_name = item_prototype and item_prototype.localised_name or item_name
        player.print({'tianfu.chaoshikongshangdian_purchase_success', item_localised_name, price})

        tianfu_this.chaoshikongshangdian_spent[index] = spent + price

        local screen = player.gui.screen
        local frame = screen['chaoshikongshangdian_frame']
        if frame and frame.valid then
            frame.destroy()
            draw_chaoshikongshangdian_frame(player)
        end
    else
        player.print({'amap.noenough'})
    end
end)

-- 整合按钮点击处理
Gui.on_click(integration_button_name, function(event)
    local player = event.player
    if not player or not player.valid or not player.character then
        return
    end

    local screen = player.gui.screen
    local frame = screen[integration_frame_name]

    if frame and frame.valid then
        frame.destroy()
    else
        draw_integration_frame(player)
    end
end)

Gui.on_click(buyxp, function(event)
    buy_experience(event.player)
end)

-- 三类升级先抵扣基金，余额不足时只从背包扣差额。
local function buy_upgrade(field, unit_cost)
    return function(event)
        local player = event.player
        local this, index = WPT.get(), player.index
        if not player.character then return end
        local levels, fund = this[field], this.up_jijing
        local cost = levels[index] * unit_cost + unit_cost
        if player.character.get_item_count('coin') + fund[index] < cost then
            player.print({'amap.noenough'})
            return
        end
        levels[index] = levels[index] + 1
        player.play_sound{path = 'utility/new_objective', volume_modifier = 0.75}
        if fund[index] < cost then
            player.remove_item{name = 'coin', count = cost - fund[index]}
            player.print({'amap.buy_up', fund[index]})
            fund[index] = 0
        else
            fund[index] = fund[index] - cost
            player.print({'amap.buy_up', cost})
        end
    end
end

Gui.on_click(up_coin, buy_upgrade('up_coin', 360))
Gui.on_click(up_xp, buy_upgrade('up_xp', 720))
Gui.on_click(up_jijing, buy_upgrade('jijing_k', 240))
Gui.on_click(stop_wave, function(event)
    return pause_waves(event.player, false)
end)

Gui.on_click(add_player_name, access_dialog(add_access))
Gui.on_click(transfer_car_name, access_dialog(transfer_access))
Gui.on_click(allow_anyone_to_enter_name, function(event)
    local player = event.player

    if not player or not player.valid or not player.character then
        return
    end

    local player_list = create_player_table(player)

    local screen = player.gui.screen
    local frame = screen[main_frame_name]

    if frame and frame.valid then
        if player_list.allow_anyone == 'right' then
            player_list.allow_anyone = 'left'
            player.print({'ic.everyone_can_enter'}, Color.warning)

        else
            player_list.allow_anyone = 'right'
            player.print({'ic.only_allowed_can_enter'}, Color.warning)

        end

        if player.gui.screen[main_frame_name] then
            toggle(player, true)
        end
    end
end)

Gui.on_click(save_add_player_button_name, function(event)
    local player = event.player
    if not player or not player.valid or not player.character then
        return
    end

    local player_list = create_player_table(player)

    local screen = player.gui.screen
    local frame = screen[main_frame_name]
    local add_player_frame = Gui.get_data(event.element)

    if frame and frame.valid then
        if add_player_frame and add_player_frame.valid and add_player_frame then
            local player_gui_data = ICT.get('player_gui_data')
            local fetched_name = player_gui_data[player.name]
            if not fetched_name then
                return
            end

            local player_to_add = game.get_player(fetched_name)
            if not player_to_add or not player_to_add.valid then
                return player.print({'ic.invalid_player'}, Color.warning)
            end

            local name = player_to_add.name

            if not player_list.players[name] then
                player.print({'ic.player_allowed', name}, Color.info)
                player_to_add.print({'ic.player_allowed_notify', player.name}, Color.info)
                increment(player_list.players, name)
            else
                return player.print('[IC] Target player is already trusted.', Color.warning)
            end

            remove_main_frame(event.element)

            if player.gui.screen[main_frame_name] then
                toggle(player, true)
            end
        end
    end
end)

Gui.on_click(save_transfer_car_button_name, function(event)
    local player = event.player
    if not player or not player.valid or not player.character then
        return
    end

    local screen = player.gui.screen
    local frame = screen[main_frame_name]
    local transfer_car_frame = Gui.get_data(event.element)

    if frame and frame.valid then
        if transfer_car_frame and transfer_car_frame.valid then
            local player_gui_data = ICT.get('player_gui_data')
            local fetched_name = player_gui_data[player.name]
            if not fetched_name then
                return
            end

            local player_to_add = game.get_player(fetched_name)
            if not player_to_add or not player_to_add.valid then
                return player.print({'ic.invalid_player'}, Color.warning)
            end
            local name = player_to_add.name

            local does_player_have_a_car = does_player_table_exist(player_to_add)
            if does_player_have_a_car then
                return player.print({'ic.player_has_car', name}, Color.warning)
            end

            local success = transfer_player_table(player, player_to_add)
            if not success then
                player.print({'ic.please_retry'}, Color.warning)
            else
                player.print({'amap.ic_vehicle_sent_successfully', name}, Color.success)
                player_to_add.print({'amap.ic_received_vehicle', player.name}, Color.success)
            end

            remove_main_frame(event.element)

            if player.gui.screen[main_frame_name] then
                player.gui.screen[main_frame_name].destroy()
            end
        end
    end
end)

Gui.on_click(kick_player_name, function(event)
    local player = event.player
    if not player or not player.valid or not player.character then
        return
    end

    local player_list = create_player_table(player)

    local screen = player.gui.screen
    local frame = screen[main_frame_name]
    local player_name = Gui.get_data(event.element)

    if frame and frame.valid then
        if not player_name then
            return
        end
        local target = game.get_player(player_name)
        if not target or not target.valid then
            player.print({'ic.invalid_player'}, Color.warning)
            return
        end
        local name = target.name

        if player_list.players[name] then
            player.print({'ic.player_removed', name}, Color.info)
            decrement(player_list.players, name)
            raise_event(ICT.events.on_player_kicked_from_surface, {
                player = player,
                target = target
            })
        end

        remove_main_frame(event.element)

        if player.gui.screen[main_frame_name] then
            toggle(player, true)
        end
    end
end)

Gui.on_click(discard_add_player_button_name, access_dialog(add_access, true))
Gui.on_click(discard_transfer_car_button_name, access_dialog(transfer_access, true))
Gui.on_click(main_toolbar_name, function(event)
    local player = event.player
    if not player or not player.valid or not player.character then
        return
    end

    local screen = player.gui.screen
    local frame = screen[main_frame_name]

    if frame and frame.valid then
        frame.destroy()
    else
        draw_main_frame(player)
    end
end)

Gui.on_selection_state_changed(transfer_player_select_name, function(event)
    local player = event.player
    if not player or not player.valid or not player.character then
        return
    end

    local screen = player.gui.screen
    local frame = screen[main_frame_name]
    if not frame or not frame.valid then
        return
    end

    local element = event.element
    if not element or not element.valid then
        return
    end

    local player_gui_data = ICT.get('player_gui_data')
    local selected = element.items[element.selected_index]
    if not selected then
        return
    end

    if type(selected) ~= 'string' then
        player.print({'ic.no_player_selected'}, Color.warning)
        player_gui_data[player.name] = nil
        return
    end

    if selected == player.name then
        player.print({'ic.cannot_select_self'}, Color.warning)
        player_gui_data[player.name] = nil
        return
    end

    player_gui_data[player.name] = selected
end)

Public.draw_main_frame = draw_main_frame
Public.toggle = toggle
Public.add_toolbar = add_toolbar
Public.remove_toolbar = remove_toolbar
Public.integration_frame_name = integration_frame_name

Event.add(defines.events.on_gui_closed, function(event)
    local player = game.get_player(event.player_index)
    if not player or not player.valid or not player.character then
        return
    end

    local element = event.element
    if element and element.valid and element.name == main_frame_name then
        local screen = player.gui.screen
        local frame = screen[main_frame_name]
        if frame and frame.valid then
            frame.destroy()
        end
    end
end)

Event.add(ICT.events.used_car_door, trigger_on_used_car_door)

return Public
