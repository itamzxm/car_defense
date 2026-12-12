local Ui = require 'utils.gui_theme'
-- RPG 设置/法术栏 GUI：属性设置面板（extra_settings）、法术快捷栏（spell_gui_settings）、法术图鉴（spell_info_gui）。
-- 加载位置：经 rpg/core.lua 聚合（Public.settings），由 rpg/gui.lua 的按钮拉起；元素名全部复用
--   rpg/table.lua 加载期生成的 uid 名（本文件不自造名）。
-- 机制：
--   * 面板输入控件打包进 data 表经 Gui.set_data 挂在保存按钮上，保存时一次性回写 rpg_t/rpg_extra；
--     各开关的可见性受 rpg_extra 总开关与 gui_settings_levels 等级门槛双控。
--   * update_spell_gui 维持法术栏三快捷位的 sprite/tooltip/选中态与蓝量显示。
-- 角色修正值与血蓝状态由 player_state.lua 更新，控件保存事件见 gui.lua。

local Public = require 'modules.rpg.table'
local Panel = require 'modules.rpg.panel'
local Pool = require 'modules.rpg.spell_pool'
local Gui = require 'utils.gui'
local P = require 'player_modifiers'
require 'utils.datastore.session_data'

local settings_frame_name = Public.settings_frame_name
local save_button_name = Public.save_button_name
local discard_button_name = Public.discard_button_name
local spell_gui_button_name = Public.spell_gui_button_name
local spell_gui_frame_name = Public.spell_gui_frame_name
local enable_spawning_frame_name = Public.enable_spawning_frame_name
local spell_info_button_name = Public.spell_info_button_name
local spell_buttons = {Public.spell1_button_name, Public.spell2_button_name, Public.spell3_button_name}
local slot_keys = {'dropdown_select_index1', 'dropdown_select_index2', 'dropdown_select_index3'}
local spell_info_frame_name = Public.spell_info_frame_name
local spell_info_close_button_name = Public.spell_info_close_button_name

local settings_level = Public.gui_settings_levels

local function dropdown(frame, items, index)
    return frame.add({type = 'drop-down', items = items, selected_index = index})
end

local function refresh_indicator(spell_table, rpg_t)
    local indicator = spell_table.indicator
    if indicator.type == 'label' then
        indicator.style.font_color = rpg_t.auto_cast_enabled and Panel.health or Panel.neutral
        indicator.caption = {rpg_t.auto_cast_enabled and 'rpg_gui.spell_cast_toggle_badge_on' or 'rpg_gui.spell_cast_toggle_badge_off'}
        return
    end
    indicator.sprite = 'virtual-signal/signal-' .. (rpg_t.auto_cast_enabled and 'blue' or 'red')
end

function Public.update_spell_gui_indicator(player)
    local rpg_t = Public.get_value_from_player(player.index)
    local main_frame = player.gui.screen[spell_gui_frame_name]
    if main_frame then refresh_indicator(main_frame.spell_table, rpg_t) end
end

-- 快捷栏只读取覆盖三格和当前法术的前缀。旧档中有缺名条目时仍按原名称数组索引。
local function shortcut_spells(pool, state)
    local last = tonumber(state.dropdown_select_index) or 0
    for _, key in ipairs(slot_keys) do
        last = math.max(last, tonumber(state[key]) or 0)
    end
    return Pool.list(pool, true, last)
end

local function refresh_slots(spell_table, rpg_t, spell_index, spells, names)
    if slot_keys[spell_index] then
        rpg_t.dropdown_select_index = rpg_t[slot_keys[spell_index]]
    end
    local active_slot = Panel.active_slot(rpg_t)
    for n, key in ipairs(slot_keys) do
        local index = rpg_t[key]
        local button = spell_table[spell_buttons[n]]
        button.tooltip = names[index] or '---'
        button.sprite = spells[index] and spells[index].sprite or nil
        local title = spell_table['slot'..n]
        if title then
            title.caption = button.tooltip
            title.tooltip = button.tooltip
        end
    end
    for n, key in ipairs(slot_keys) do
        local button = spell_table[spell_buttons[n]]
        local selected = rpg_t[key] == rpg_t.dropdown_select_index
        button.enabled = spells[rpg_t[key]] ~= nil and not selected
        button.number = nil
        local title = spell_table['slot'..n]
        if title then
            title.style.font_color = n==active_slot and Panel.active or Panel.neutral
            if n==active_slot then title.caption = {'','▸ ',button.tooltip} end
        end
    end
    local active = spells[rpg_t.dropdown_select_index]
    local frame = spell_table.parent
    if frame.active_name then
        frame.active_name.caption = active and {'rpg_gui.spell_zone_active',active.name,active.mana_cost} or {'rpg_gui.spell_zone_unset'}
        Panel.set_cost(frame.resources,active)
    end
    spell_table['mana-cost'].caption = active and active.mana_cost or '—'
    spell_table['mana'].caption = math.floor(rpg_t.mana)
    spell_table['maxmana'].caption = math.floor(rpg_t.mana_max)
    refresh_indicator(spell_table, rpg_t)
end

function Public.update_spell_gui(player, spell_index)
    local rpg_t = Public.get_value_from_player(player.index)
    local pool = Pool.read(Public)
    local frame = player.gui.screen[spell_gui_frame_name]
    if not frame then return end
    refresh_slots(frame.spell_table, rpg_t, spell_index, shortcut_spells(pool, rpg_t))
    if frame.resources then Panel.resources(frame.resources,rpg_t,player.get_item_count('raw-fish')) end
end

function Public.spell_gui_settings(player)
    local rpg_t = Public.get_value_from_player(player.index)
    local frame = player.gui.screen[spell_gui_frame_name]
    if frame then frame.destroy() return end
    local spells, names = shortcut_spells(Pool.read(Public), rpg_t)
    local scale, screen = player.display_scale, player.display_resolution
    local width, height = 340, 216
    frame = Panel.frame(player,spell_gui_frame_name,width,height,{
        x=math.max(0,screen.width-math.ceil((width+14)*scale)),
        y=math.max(0,screen.height-math.ceil((height+120)*scale))
    })
    Panel.separate(player,player.gui.screen[Public.main_frame_name],frame)
    Panel.title(frame,{'rpg_settings.spell_name'},278,'rpg_close_spell_strip')
    -- Keep spell_table and its children addressable by the existing sync hooks.
    local grid = frame.add{type='table',column_count=4,name='spell_table'}
    grid.style.left_margin = 4
    grid.style.horizontal_spacing = 4
    grid.style.vertical_spacing = 2
    local toggle = grid.add{type='sprite-button',sprite='item/raw-fish',name=enable_spawning_frame_name,
        tooltip={'rpg_settings.toggle_cast_spell_label'}}
    toggle.style.size = {76,42}
    for n in ipairs(slot_keys) do
        local b = grid.add{type='sprite-button',name=spell_buttons[n]}
        b.style.size = {76,42}
    end
    for i=0,3 do
        local title = Panel.label(grid,'',76,false,nil,'slot'..i)
        title.style.font = 'default-small'
        title.style.horizontal_align = 'center'
    end
    grid.slot0.caption = {'rpg_gui.ui_switch'}
    for _,key in ipairs({'auto','cost','mana','maximum'}) do
        local title = Panel.label(grid,{'rpg_gui.ui_'..key..'_label'},76)
        title.style.horizontal_align = 'center'
        title.style.font = 'default-small'
    end
    for _,key in ipairs({'indicator','mana-cost','mana','maxmana'}) do
        local number = Panel.label(grid,'',76,true,nil,key)
        number.style.horizontal_align = 'center'
    end
    grid.mana.style.font_color = Panel.mana
    local line = frame.add{type='line'}
    line.style.width = 320
    local active = Panel.label(frame,'',314,true,nil,'active_name')
    active.style.left_margin = 4
    local info = Panel.resource_line(frame,spells[rpg_t.dropdown_select_index])
    info.style.left_margin = 4
    refresh_slots(grid,rpg_t,nil,spells,names)
    Panel.resources(info,rpg_t,player.get_item_count('raw-fish'))
end

Gui.on_click('rpg_close_spell_strip', function(event)
    local frame = event.player.gui.screen[spell_gui_frame_name]
    if frame then frame.destroy() end
end)


function Public.spell_info_gui(player)
    local pool = Pool.read(Public)
    local main_frame = player.gui.screen[spell_info_frame_name]
    if not main_frame or not main_frame.valid then
        local spells = Pool.list(pool, false)
        main_frame =
            Gui.add_main_frame_with_toolbar(
            player,
            'screen',
            spell_info_frame_name,
            spell_info_close_button_name,
            {'rpg_settings.spell_info_title'}
        )
        main_frame.auto_center = true
        
        local scroll_pane = main_frame.add({type = 'scroll-pane'})
        scroll_pane.style.maximal_height = 560
        scroll_pane.style.minimal_width = 500
        
        local table = scroll_pane.add({type = 'table', column_count = 4, name = 'spell_info_table'})
        table.style.vertical_spacing = 5
        table.style.horizontal_spacing = 12
        for i = 1, #spells do
            local spell = spells[i]
            local sprite_button = table.add({type = 'sprite-button', sprite = spell.sprite})
            sprite_button.style.size = 48
            sprite_button.style.padding = 2
            
            local name_label = table.add({type = 'label', caption = spell.name})
            name_label.style.font = 'default-bold'
            name_label.style.vertical_align = 'center'
            name_label.style.padding = {2, 4}
            
            local level_label = table.add({type = 'label', caption = {'rpg_settings.level_label', spell.level}})
            level_label.style.font_color = Panel.heading
            level_label.style.vertical_align = 'center'
            level_label.style.padding = {2, 4}
            
            local mana_cost_label = table.add({type = 'label', caption = {'rpg_settings.mana_cost_label', spell.mana_cost}})
            mana_cost_label.style.font_color = Panel.mana
            mana_cost_label.style.vertical_align = 'center'
            mana_cost_label.style.padding = {2, 4}
        end
    else
        main_frame.destroy()
    end
end

local function section_title(parent, caption)
    parent.add({type = 'line'})
    local label = parent.add({type = 'label', caption = caption})
    local style = label.style
    style.font = 'default-bold'
    style.padding = 0
    style.left_padding = 10
    style.horizontal_align = 'left'
    style.vertical_align = 'bottom'
    style.font_color = Panel.heading
    parent.add({type = 'line'})
end

local function settings_pane(parent, height)
    local pane = parent.add({type = 'scroll-pane'})
    local style = pane.style
    style.vertically_squashable = true
    if height then
        style.maximal_height = height
    end
    style.bottom_padding = 5
    style.left_padding = 5
    style.right_padding = 5
    style.top_padding = 5
    return pane
end

local function setting_row(grid, caption, tooltip, initial_tooltip)
    local label = grid.add({type = 'label', caption = caption, tooltip = initial_tooltip or tooltip})
    if initial_tooltip then
        label.tooltip = tooltip
    end
    local style = label.style
    style.horizontally_stretchable = true
    style.height = 35
    style.vertical_align = 'center'
    local input = grid.add({type = 'flow'})
    input.style.height = 35
    input.style.vertical_align = 'center'
    return input, label
end

local function checkbox(input, value)
    local box = input.add({type = 'checkbox', state = value})
    box.tooltip = {'rpg_settings.tooltip_check'}
    return box
end

function Public.extra_settings(player)
    local rpg_extra = Public.get('rpg_extra')
    local rpg_t = Public.get_value_from_player(player.index)
    local main_frame =
        player.gui.screen.add(
        {
            type = 'frame',
            name = settings_frame_name,
            caption = ({'rpg_settings.name'}),
            direction = 'vertical'
        }
    )
    main_frame.auto_center = true
    local main_frame_style = main_frame.style
    main_frame_style.width = 500

    local inside_frame = main_frame.add {type = 'frame', style = Ui.inset}
    local inside_frame_style = inside_frame.style
    inside_frame_style.padding = 0
    local inside_table = inside_frame.add {type = 'table', column_count = 1}
    local inside_table_style = inside_table.style
    inside_table_style.vertical_spacing = 5

    section_title(inside_table, {'rpg_settings.info_text_label'})
    local scroll_pane = settings_pane(inside_table, 800)
    local setting_grid = scroll_pane.add({type = 'table', column_count = 2})

    local health_bar_gui_input
    if rpg_extra.enable_health_and_mana_bars then
        local input, label = setting_row(setting_grid, {'rpg_settings.health_text_label'})
        health_bar_gui_input = checkbox(input, rpg_t.show_bars)
        if not rpg_extra.enable_mana then
            label.caption = {'rpg_settings.health_only_text_label'}
        end
    end

    local pickup = setting_row(setting_grid, {'rpg_settings.reach_text_label'}, {'rpg_settings.reach_text_tooltip'})
    local magic_pickup_gui_input = checkbox(pickup, not P.get_single_disabled_modifier(player, 'character_item_pickup_distance_bonus'))
    local movement = setting_row(setting_grid, {'rpg_settings.movement_text_label'}, {'rpg_settings.movement_text_tooltip'})
    local movement_speed_gui_input = checkbox(movement, not P.get_single_disabled_modifier(player, 'character_running_speed_modifier'))

    local stone_path_gui_input
    if rpg_extra.enable_stone_path then
        local input, label = setting_row(setting_grid, {'rpg_settings.stone_path_label'}, {'rpg_settings.stone_path_tooltip'})
        stone_path_gui_input = input.add({type = 'checkbox', state = rpg_t.stone_path or false})
        if rpg_t.level < settings_level.stone_path_label then
            stone_path_gui_input.enabled = false
            stone_path_gui_input.tooltip = {'rpg_settings.low_level', 20}
            label.tooltip = {'rpg_settings.low_level', 20}
        else
            stone_path_gui_input.enabled = true
            stone_path_gui_input.tooltip = {'rpg_settings.tooltip_check'}
        end
    end

    local spell_inputs, auto_cast_gui_input
    if rpg_extra.enable_mana then
        local mana_frame = settings_pane(inside_table)
        section_title(mana_frame, {'rpg_settings.mana_label'})
        local cast_grid = mana_frame.add({type = 'table', column_count = 2})
        mana_frame.add({type = 'table', column_count = 2})

        local spells, names = Public.rebuild_spells()
        for _, key in ipairs(slot_keys) do
            if not spells[rpg_t[key]] then
                rpg_t[key] = 1
            end
        end

        mana_frame.add({type = 'label', caption = {'rpg_settings.spell_gui_setup'}})
        mana_frame.add({type = 'label', caption = {'rpg_settings.spell_gui_tooltip'}})
        local spell_grid = mana_frame.add({type = 'table', column_count = 4, name = 'spell_grid_table'})
        spell_inputs = {}
        for n, key in ipairs(slot_keys) do
            local input = dropdown(spell_grid, names, rpg_t[key])
            input.style.maximal_width = 135
            spell_inputs[n] = input
        end
        spell_grid.add({type = 'sprite-button', name = spell_gui_button_name, sprite = 'item/raw-fish'})
        mana_frame.add({type = 'button', name = spell_info_button_name, caption = {'rpg_settings.spell_info_button_label'}})

        local input = setting_row(cast_grid, {'rpg_settings.auto_cast_label'}, {'rpg_settings.auto_cast_tooltip'})
        input.style.horizontal_align = 'right'
        auto_cast_gui_input = checkbox(input, rpg_t.auto_cast_enabled or false)
    end

    local data = {
        reset_gui_input = reset_gui_input,
        magic_pickup_gui_input = magic_pickup_gui_input,
        movement_speed_gui_input = movement_speed_gui_input
    }
    if rpg_extra.enable_auto_allocate then
        local pane = settings_pane(inside_table)
        section_title(pane, {'rpg_settings.allocation_settings_label'})
        local grid = pane.add({type = 'table', column_count = 2})
        local input = setting_row(grid, {'rpg_settings.allocation_label'}, {'rpg_settings.allocation_tooltip'}, '')
        data.auto_allocate_gui_input = dropdown(input, Public.auto_allocate_nodes, rpg_t.allocate_index)
    end
    data.health_bar_gui_input = health_bar_gui_input
    if spell_inputs then
        for n, input in ipairs(spell_inputs) do
            data['spell_gui_input' .. n] = input
        end
        data.auto_cast_gui_input = auto_cast_gui_input
    end
    data.stone_path_gui_input = stone_path_gui_input

    local bottom_flow = main_frame.add({type = 'flow', direction = 'horizontal'})

    local left_flow = bottom_flow.add({type = 'flow'})
    left_flow.style.horizontal_align = 'left'
    left_flow.style.horizontally_stretchable = true

    local close_button = left_flow.add({type = 'button', name = discard_button_name, caption = ({'rpg_settings.discard_changes'})})
    close_button.style = 'back_button'

    local right_flow = bottom_flow.add({type = 'flow'})
    right_flow.style.horizontal_align = 'right'

    local save_button = right_flow.add({type = 'button', name = save_button_name, caption = ({'rpg_settings.save_changes'})})
    save_button.style = 'confirm_button'

    Gui.set_data(save_button, data)

    player.opened = main_frame
end

return Public
