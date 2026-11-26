--antigrief things made by mewmew
-- Admin tab：管理员面板（监禁/传送/惩罚/阵营操作＋antigrief 历史检索＋mini 相机）。
-- 加载位置：control.lua require（唯一）。
-- 危险面：
--   * create_admin_panel_token＝tab 'Admin' 绘制 token（Token 序敏感，勿移动注册位置）。
--   * 本文件无 Global.register，但直写裸 storage 字段 admin_panel_selected_player_index／
--     admin_panel_selected_history_index（[player_name]=下拉索引，随存档持久化）。
--   * 数据源＝Antigrief.get() 的 8 张 history 表，字段名与 antigrief.lua 的 this 严格对齐；
--     antigrief 事件注册已停用，运行中仅 Public.insert_into_capsule_history（RPG 施法）继续写入。
--   * filters 存量冻结提示：全库 13 处 Event.add 第三参 filters（3 处 on_entity_damaged＋
--     10 处 mined_entity）是冻结面，不许增删改；本面板的检索逻辑不依赖 filters 变动。
--   * enemy 会把玩家移入自建 'enemy_players' 阵营（ally 拉回 player 阵营）。
--antigrief things made by mewmew

local Event = require 'utils.event'
local Jailed = require 'utils.datastore.jail_data'
local Tabs = require 'comfy_panel.main'
local AntiGrief = require 'antigrief'
local SpamProtection = require 'utils.spam_protection'
local Token = require 'utils.token'

local lower = string.lower
local module_name = 'Admin'

local HISTORY_KEYS = {
    ['amap.comfy_admin_hist_capsule'] = 'Capsule History',
    ['amap.comfy_admin_hist_message'] = 'Message History',
    ['amap.comfy_admin_hist_ff'] = 'Friendly Fire History',
    ['amap.comfy_admin_hist_mining'] = 'Mining History',
    ['amap.comfy_admin_hist_override'] = 'Mining Override History',
    ['amap.comfy_admin_hist_landfill'] = 'Landfill History',
    ['amap.comfy_admin_hist_corpse'] = 'Corpse Looting History',
    ['amap.comfy_admin_hist_craft'] = 'Cancel Crafting History'
}

local function admin_only_message(str)
    for _, player in pairs(game.connected_players) do
        if player.admin == true then
            player.print('Admins-only-message: ' .. str, {r = 0.88, g = 0.88, b = 0.88})
        end
    end
end

-- 监禁/释放：目标不能是自己；实际动作走 Jailed.try_ul_data（session 存档面）
local function jail(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    Jailed.try_ul_data(player.name, true, source_player.name, 'Jailed by script!')
end

local function free(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    Jailed.try_ul_data(player.name, false, source_player.name)
end

local bring_player_messages = {
    'Come here my friend!',
    'Papers, please.',
    'What are you up to?'
}

-- 传送类：物理坐标找空位落点；目标在载具内拒绝传送
local function bring_player(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    if player.driving == true then
        source_player.print('Target player is in a vehicle, teleport not available.', {r = 0.88, g = 0.88, b = 0.88})
        return
    end
    local pos = source_player.physical_surface.find_non_colliding_position('character', source_player.physical_position, 50, 1)
    if pos then
        player.teleport(pos, source_player.physical_surface)
        game.print(
            player.name .. ' has been teleported to ' .. source_player.name .. '. ' .. bring_player_messages[math.random(1, #bring_player_messages)],
            {r = 0.98, g = 0.66, b = 0.22}
        )
    end
end

local go_to_player_messages = {
    'Papers, please.',
    'What are you up to?'
}
local function go_to_player(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    local pos = player.physical_surface.find_non_colliding_position('character', player.physical_position, 50, 1)
    if pos then
        source_player.teleport(pos, player.physical_surface)
        game.print(source_player.name .. ' is visiting ' .. player.name .. '. ' .. go_to_player_messages[math.random(1, #go_to_player_messages)], {r = 0.98, g = 0.66, b = 0.22})
    end
end

-- 惩罚玩具：spank 扣 5 血、damage 扣 125 血；先 damage(1) 触发引擎伤害流程再扣血
local function spank(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    if player.character then
        if player.character.health > 1 then
            player.character.damage(1, nil, game.players[player.index])
        end
        player.character.health = player.character.health - 5
        player.physical_surface.create_entity({name = 'water-splash', position = player.physical_position})
        game.print(source_player.name .. ' spanked ' .. player.name, {r = 0.98, g = 0.66, b = 0.22})
    end
end

local damage_messages = {
    ' recieved a love letter from ',
    ' recieved a strange package from '
}
local function damage(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    if player.character then
        if player.character.health > 1 then
            player.character.damage(1, nil, game.players[player.index])
        end
        player.character.health = player.character.health - 125
        player.physical_surface.create_entity({name = 'big-explosion', position = player.physical_position})
        game.print(player.name .. damage_messages[math.random(1, #damage_messages)] .. source_player.name, {r = 0.98, g = 0.66, b = 0.22})
    end
end

local kill_messages = {
    ' did not obey the law.',
    ' should not have triggered the admins.',
    ' did not respect authority.',
    ' had a strange accident.',
    ' was struck by lightning.'
}
local function kill(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    if player.character then
        player.character.die(nil, 'player')
        game.print(player.name .. kill_messages[math.random(1, #kill_messages)], {r = 0.98, g = 0.66, b = 0.22})
        admin_only_message(source_player.name .. ' killed ' .. player.name)
    end
end

local enemy_messages = {
    'Shoot on sight!',
    'Wanted dead or alive!'
}
-- 敌对化：建/复用 'enemy_players' 阵营移入（ally 拉回 player 阵营）
local function enemy(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    if not game.forces.enemy_players then
        game.create_force('enemy_players')
    end
    player.force = game.forces.enemy_players
    game.print(player.name .. ' is now an enemy! ' .. enemy_messages[math.random(1, #enemy_messages)], {r = 0.95, g = 0.15, b = 0.15})
    admin_only_message(source_player.name .. ' has turned ' .. player.name .. ' into an enemy')
end

local function ally(player, source_player)
    if player.name == source_player.name then
        return player.print("You can't select yourself!", {r = 1, g = 0.5, b = 0.1})
    end
    player.force = game.forces.player
    game.print(player.name .. ' is our ally again!', {r = 0.98, g = 0.66, b = 0.22})
    admin_only_message(source_player.name .. ' made ' .. player.name .. ' our ally')
end

-- 全局操作：炸光全局播音扬声器／清全表面幽灵蓝图
local function turn_off_global_speakers(player)
    local counter = 0
    for _, surface in pairs(game.surfaces) do
        local speakers = surface.find_entities_filtered({name = 'programmable-speaker'})
        for i, speaker in pairs(speakers) do
            if speaker.parameters.playback_globally == true then
                speaker.surface.create_entity({name = 'massive-explosion', position = speaker.position})
                speaker.die(nil, 'player')
                counter = counter + 1
            end
        end
    end
    if counter == 0 then
        return
    end
    if counter == 1 then
        game.print(player.name .. ' has nuked ' .. counter .. ' global speaker.', {r = 0.98, g = 0.66, b = 0.22})
    else
        game.print(player.name .. ' has nuked ' .. counter .. ' global speakers.', {r = 0.98, g = 0.66, b = 0.22})
    end
end

local function delete_all_blueprints(player)
    local counter = 0
    for _, surface in pairs(game.surfaces) do
        for _, ghost in pairs(surface.find_entities_filtered({type = {'entity-ghost', 'tile-ghost'}})) do
            ghost.destroy()
            counter = counter + 1
        end
    end
    if counter == 0 then
        return
    end
    if counter == 1 then
        game.print(counter .. ' blueprint has been cleared!', {r = 0.98, g = 0.66, b = 0.22})
    else
        game.print(counter .. ' blueprints have been cleared!', {r = 0.98, g = 0.66, b = 0.22})
    end
    admin_only_message(player.name .. ' has cleared all blueprints.')
end

-- mini 相机：由 caption 协议串（含 surface:N 与 x:/y:）驱动
local function create_mini_camera_gui(player, caption, position, surface)
    if player.gui.center['mini_camera'] then
        player.gui.center['mini_camera'].destroy()
    end
    local frame = player.gui.center.add({type = 'frame', name = 'mini_camera', caption = caption})
    surface = tonumber(surface)
    surface = game.surfaces[surface]
    if not surface or not surface.valid then
        return
    end

    local camera =
        frame.add(
        {
            type = 'camera',
            name = 'mini_cam_element',
            position = position,
            zoom = 0.6,
            surface_index = surface.index
        }
    )
    camera.style.minimal_width = 640
    camera.style.minimal_height = 480
end

local function filter_brackets(str)
    return (string.find(str, '%[') ~= nil)
end

local function match_test(value, pattern)
    return lower(value:gsub('-', ' ')):find(pattern)
end

local function contains_text(key, value, search_text)
    if filter_brackets(search_text) then
        return false
    end
    if value then
        if not match_test(key[value], search_text) then
            return false
        end
    else
        if not match_test(key, search_text) then
            return false
        end
    end
    return true
end

-- 历史检索：倒序渲染（最新在上）；指定玩家时按名过滤；搜索词含 '[' 直接判不匹配
local function draw_events(data)
    local frame = data.frame
    local antigrief = data.antigrief
    local search_text = data.search_text or nil
    local history_select = frame['admin_history_select']
    local selected_history = history_select.items[history_select.selected_index]
    local history
    if type(selected_history) == 'table' then
        history = HISTORY_KEYS[selected_history[1]]
    else
        history = selected_history
    end

    local history_index = {
        ['Capsule History'] = antigrief.capsule_history,
        ['Message History'] = antigrief.message_history,
        ['Friendly Fire History'] = antigrief.friendly_fire_history,
        ['Mining History'] = antigrief.mining_history,
        ['Mining Override History'] = antigrief.whitelist_mining_history,
        ['Landfill History'] = antigrief.landfill_history,
        ['Corpse Looting History'] = antigrief.corpse_history,
        ['Cancel Crafting History'] = antigrief.cancel_crafting_history
    }

    local scroll_pane
    if frame.datalog then
        frame.datalog.clear()
    else
        scroll_pane =
            frame.add(
            {
                type = 'scroll-pane',
                name = 'datalog',
                direction = 'vertical',
                horizontal_scroll_policy = 'never',
                vertical_scroll_policy = 'auto'
            }
        )
        scroll_pane.style.maximal_height = 200
        scroll_pane.style.minimal_width = 790
    end

    local tooltip = {'amap.comfy_admin_history_tip'}

    local target_player_name = frame['admin_player_select'].items[frame['admin_player_select'].selected_index]
    if type(target_player_name) == 'string' and game.players[target_player_name] then
        if not history_index or not history_index[history] or #history_index[history] <= 0 then
            return
        end

        for i = #history_index[history], 1, -1 do
            if history_index[history][i]:find(target_player_name) then
                if search_text then
                    local success = contains_text(history_index[history][i], nil, search_text)
                    if not success then
                        goto continue
                    end
                end

                if history == 'Message History' then
                    tooltip = ''
                end

                frame.datalog.add(
                    {
                        type = 'label',
                        caption = history_index[history][i],
                        tooltip = tooltip
                    }
                )
                ::continue::
            end
        end
    else
        for i = #history_index[history], 1, -1 do
            if search_text then
                local success = contains_text(history_index[history][i], nil, search_text)
                if not success then
                    goto continue
                end
            end

            frame.datalog.add(
                {
                    type = 'label',
                    caption = history_index[history][i],
                    tooltip = {'amap.comfy_admin_history_tip'}
                }
            )
            ::continue::
        end
    end
end

-- 取当前打开的 Admin 面板 frame；无面板或非本 tab 返回 nil（text_changed/下拉回调共用）
local function get_admin_frame(player)
    local frame = Tabs.comfy_panel_get_active_frame(player)
    if not frame then
        return nil
    end
    if frame.name ~= module_name then
        return nil
    end
    return frame
end

local function text_changed(event)
    local element = event.element
    if not element then
        return
    end
    if not element.valid then
        return
    end

    local antigrief = AntiGrief.get()
    local player = game.players[event.player_index]

    local frame = get_admin_frame(player)
    if not frame then
        return
    end

    local is_spamming = SpamProtection.is_spamming(player, nil, 'Admin Text Changed')
    if is_spamming then
        return
    end

    local data = {
        frame = frame,
        antigrief = antigrief,
        search_text = element.text
    }

    draw_events(data)
end

-- 面板构建：玩家下拉＋九动作钮＋全局操作＋历史类别下拉＋搜索框
local function create_admin_panel(data)
    local player = data.player
    local frame = data.frame
    local antigrief = AntiGrief.get()
    frame.clear()

    local player_names = {}
    for _, p in pairs(game.connected_players) do
        table.insert(player_names, tostring(p.name))
    end
    table.insert(player_names, {'amap.comfy_admin_select_player'})

    local selected_index = #player_names
    if storage.admin_panel_selected_player_index then
        if storage.admin_panel_selected_player_index[player.name] then
            if player_names[storage.admin_panel_selected_player_index[player.name]] then
                selected_index = storage.admin_panel_selected_player_index[player.name]
            end
        end
    end

    local drop_down = frame.add({type = 'drop-down', name = 'admin_player_select', items = player_names, selected_index = selected_index})
    drop_down.style.minimal_width = 326
    drop_down.style.right_padding = 12
    drop_down.style.left_padding = 12

    local t = frame.add({type = 'table', column_count = 3})
    local buttons = {
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_jail'},
                name = 'jail',
                tooltip = {'amap.comfy_admin_jail_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_free'},
                name = 'free',
                tooltip = {'amap.comfy_admin_free_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_bring'},
                name = 'bring_player',
                tooltip = {'amap.comfy_admin_bring_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_enemy'},
                name = 'enemy',
                tooltip = {'amap.comfy_admin_enemy_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_ally'},
                name = 'ally',
                tooltip = {'amap.comfy_admin_ally_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_goto'},
                name = 'go_to_player',
                tooltip = {'amap.comfy_admin_goto_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_spank'},
                name = 'spank',
                tooltip = {'amap.comfy_admin_spank_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_damage'},
                name = 'damage',
                tooltip = {'amap.comfy_admin_damage_tip'}
            }
        ),
        t.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_kill'},
                name = 'kill',
                tooltip = {'amap.comfy_admin_kill_tip'}
            }
        )
    }
    for _, button in pairs(buttons) do
        button.style.font = 'default-bold'
        --button.style.font_color = { r=0.99, g=0.11, b=0.11}
        button.style.font_color = {r = 0.99, g = 0.99, b = 0.99}
        button.style.minimal_width = 106
    end

    local line = frame.add {type = 'line'}
    line.style.top_margin = 8
    line.style.bottom_margin = 8

    frame.add({type = 'label', caption = {'amap.comfy_admin_global_actions'}})
    local actionTable = frame.add({type = 'table', column_count = 2})
    local bottomButtons = {
        actionTable.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_speakers'},
                name = 'turn_off_global_speakers',
                tooltip = {'amap.comfy_admin_speakers_tip'}
            }
        ),
        actionTable.add(
            {
                type = 'button',
                caption = {'amap.comfy_admin_del_bp'},
                name = 'delete_all_blueprints',
                tooltip = {'amap.comfy_admin_del_bp_tip'}
            }
        )
        ---	t.add({type = "button", caption = "Cancel all deconstruction orders", name = "remove_all_deconstruction_orders"})
    }
    for _, button in pairs(bottomButtons) do
        button.style.font = 'default-bold'
        button.style.font_color = {r = 0.98, g = 0.66, b = 0.22}
        button.style.minimal_width = 80
    end

    local bottomLine = frame.add {type = 'line'}
    bottomLine.style.top_margin = 8
    bottomLine.style.bottom_margin = 8

    local histories = {}
    if antigrief.capsule_history then
        table.insert(histories, {'amap.comfy_admin_hist_capsule'})
    end
    if antigrief.message_history then
        table.insert(histories, {'amap.comfy_admin_hist_message'})
    end
    if antigrief.friendly_fire_history then
        table.insert(histories, {'amap.comfy_admin_hist_ff'})
    end
    if antigrief.mining_history then
        table.insert(histories, {'amap.comfy_admin_hist_mining'})
    end
    if antigrief.whitelist_mining_history then
        table.insert(histories, {'amap.comfy_admin_hist_override'})
    end
    if antigrief.landfill_history then
        table.insert(histories, {'amap.comfy_admin_hist_landfill'})
    end
    if antigrief.corpse_history then
        table.insert(histories, {'amap.comfy_admin_hist_corpse'})
    end
    if antigrief.cancel_crafting_history then
        table.insert(histories, {'amap.comfy_admin_hist_craft'})
    end

    if #histories == 0 then
        return
    end

    local search_table = frame.add({type = 'table', column_count = 2})
    search_table.add({type = 'label', caption = {'amap.comfy_admin_search'}})
    local search_text = search_table.add({type = 'textfield'})
    search_text.style.width = 140

    local bottomLine2 = frame.add({type = 'label', caption = '----------------------------------------------'})
    bottomLine2.style.font = 'default-listbox'
    bottomLine2.style.font_color = {r = 0.98, g = 0.66, b = 0.22}

    local selected_index_2 = 1
    if storage.admin_panel_selected_history_index then
        if storage.admin_panel_selected_history_index[player.name] then
            selected_index_2 = storage.admin_panel_selected_history_index[player.name]
        end
    end

    local drop_down_2 = frame.add({type = 'drop-down', name = 'admin_history_select', items = histories, selected_index = selected_index_2})
    drop_down_2.style.right_padding = 12
    drop_down_2.style.left_padding = 12

    local datas = {
        frame = frame,
        antigrief = antigrief
    }

    draw_events(datas)
end

-- Token 序敏感：勿移动注册位置（其后 func_token 全体移位）
local create_admin_panel_token = Token.register(create_admin_panel)

local admin_functions = {
    ['jail'] = jail,
    ['free'] = free,
    ['bring_player'] = bring_player,
    ['spank'] = spank,
    ['damage'] = damage,
    ['kill'] = kill,
    ['enemy'] = enemy,
    ['ally'] = ally,
    ['go_to_player'] = go_to_player
}

local admin_global_functions = {
    ['turn_off_global_speakers'] = turn_off_global_speakers,
    ['delete_all_blueprints'] = delete_all_blueprints
}

local function get_surface_from_string(str)
    if not str then
        return
    end
    if str == '' then
        return
    end
    str = string.lower(str)
    local start = string.find(str, 'surface:')
    local str_len = string.len(str)
    local surface = string.sub(str, start + 8, str_len)
    if not surface then
        return false
    end

    return surface
end

local function get_position_from_string(str)
    if not str then
        return
    end
    if str == '' then
        return
    end
    str = string.lower(str)
    local x_pos = string.find(str, 'x:')
    local y_pos = string.find(str, 'y:')
    if not x_pos then
        return false
    end
    if not y_pos then
        return false
    end
    x_pos = x_pos + 2
    y_pos = y_pos + 2

    local x_len = 1
    for i = 1, string.len(str), 1 do
        local char = string.sub(str, x_pos + i, x_pos + i)
        if not char then
            break
        end
        if string.byte(char) == 32 then
            break
        end
        x_len = x_len + 1
    end
    local x = string.sub(str, x_pos, x_pos + x_len)

    local y_len = 1
    for i = 1, string.len(str), 1 do
        local char = string.sub(str, y_pos + i, y_pos + i)
        if not char then
            break
        end
        if string.byte(char) == 32 then
            break
        end
        y_len = y_len + 1
    end

    local y = string.sub(str, y_pos, y_pos + y_len)
    x = tonumber(x)
    y = tonumber(y)
    local position = {x = x, y = y}
    return position
end

-- 点击路由：动作钮查 admin_functions／admin_global_functions；caption 可解析出坐标即开 mini 相机
local function on_gui_click(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    local player = game.get_player(event.player_index)

    local name = event.element.name

    if name == 'tab_Admin' then
        local is_spamming = SpamProtection.is_spamming(player, nil, 'Admin tab_Admin')
        if is_spamming then
            return
        end
    end

    local frame = Tabs.comfy_panel_get_active_frame(player)
    if not frame then
        return
    end

    if name == 'mini_camera' or name == 'mini_cam_element' then
        player.gui.center['mini_camera'].destroy()
        return
    end

    if frame.name ~= module_name then
        return
    end

    local is_spamming = SpamProtection.is_spamming(player, nil, 'Admin Gui Click')
    if is_spamming then
        return
    end

    if admin_functions[name] then
        local target_player_name = frame['admin_player_select'].items[frame['admin_player_select'].selected_index]
        if not target_player_name then
            return
        end
        if type(target_player_name) ~= 'string' then
            player.print('No target player selected.', {r = 0.88, g = 0.88, b = 0.88})
            return
        end
        local target_player = game.players[target_player_name]
        if target_player.connected == true then
            admin_functions[name](target_player, player)
        end
        return
    end

    if admin_global_functions[name] then
        admin_global_functions[name](player)
        return
    end

    if not frame then
        return
    end
    if not element.caption then
        return
    end
    local position = get_position_from_string(element.caption)
    if not position then
        return
    end

    local surface = get_surface_from_string(element.caption)
    if not surface then
        return
    end

    if player.gui.center['mini_camera'] then
        if player.gui.center['mini_camera'].caption == element.caption then
            player.gui.center['mini_camera'].destroy()
            return
        end
    end

    create_mini_camera_gui(player, element.caption, position, surface)
end

-- 下拉选择写回 storage（跨会话记忆），并整面板重建
local function on_gui_selection_state_changed(event)
    local element = event.element
    if not element or not element.valid then
        return
    end

    local player = game.players[event.player_index]
    local name = element.name

    if name == 'admin_history_select' then
        if not storage.admin_panel_selected_history_index then
            storage.admin_panel_selected_history_index = {}
        end
        storage.admin_panel_selected_history_index[player.name] = element.selected_index

        local frame = get_admin_frame(player)
        if not frame then
            return
        end

        local is_spamming = SpamProtection.is_spamming(player, nil, 'Admin Selection Changed')
        if is_spamming then
            return
        end
        local data = {player = player, frame = frame}
        create_admin_panel(data)
    end
    if name == 'admin_player_select' then
        if not storage.admin_panel_selected_player_index then
            storage.admin_panel_selected_player_index = {}
        end
        storage.admin_panel_selected_player_index[player.name] = element.selected_index

        local frame = get_admin_frame(player)
        if not frame then
            return
        end

        local is_spamming = SpamProtection.is_spamming(player, nil, 'Admin Player Select')
        if is_spamming then
            return
        end

        local data = {player = player, frame = frame}
        create_admin_panel(data)
    end
end

Tabs.add_tab_to_gui({name = module_name, id = create_admin_panel_token, admin = true})

Event.add(defines.events.on_gui_text_changed, text_changed)
Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_gui_selection_state_changed, on_gui_selection_state_changed)
