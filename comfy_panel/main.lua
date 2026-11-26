--[[
Comfy Panel

To add a tab, insert into the "main_gui_tabs" table.

Example: main_gui_tabs["mapscores"] = {gui = draw_map_scores, admin = false}
if admin = true, then tab is visible only for admins (usable for map-specific settings)

draw_map_scores would be a function with the player and the frame as arguments

]]
-- comfy 面板框架本体（移植件，深改前对照上游 comfy 同名模块）。
-- 职责：顶栏入口按钮＋comfy_panel 主框（tabbed_pane）＋tab 注册表 main_gui_tabs（load 期注入）。
-- 加载位置：被 control.lua、全部 comfy_panel/* tab 模块、modules/map_info、modules/rpg/gui、
--   maps/amap/ic/gui、utils/datastore/server_ups require——必须先于 tab 模块加载，
--   tab 模块在 load 期调 Public.add_tab_to_gui 注册（重名 error）。
-- 危险面：
--   * Token 消费点：comfy_panel_refresh_active_tab 以 Token.get(tab.id) 调各 tab 的绘制函数，
--     tab.id 全部来自别处 Token.register（score/config/admin/player_list/group 各一枚）——Token 序敏感。
--   * 事件注册在文件尾 4 处 Event.add：join/created 挂顶栏按钮；on_gui_click 兼管开合面板＋切 tab 刷新；
--     on_gui_closed 兜 ESC 关闭。
--   * screen_elements（screen_to_bypass）：登记切面板时不隐藏的全屏 GUI（bottom_frame/ups 标签用）。
--   * clear_left_gui 是「隐藏非销毁」：关面板时 restore_left_gui/restore_screen_gui 必须成对回滚。
local Event = require 'utils.event'
local Server = require 'utils.server'
local SpamProtection = require 'utils.spam_protection'
local Token = require 'utils.token'
local Gui = require 'utils.gui'

local main_gui_tabs = {}
local Public = {}
local screen_elements = {}

-- tab 标题 locale 映射（模块名 -> locale key；未登记的直接显示模块名）
local TAB_LOCALE_KEYS = {
    ['Players']    = 'amap.comfy_tab_players',
    ['Admin']      = 'amap.comfy_tab_admin',
    ['Groups']     = 'amap.comfy_tab_groups',
    ['Config']     = 'amap.comfy_tab_config',
    ['Scoreboard'] = 'amap.comfy_tab_scoreboard',
    ['Map Info']   = 'amap.comfy_tab_map_info',
}

--- tab 显示标题：优先 locale（CFG 双语言），未登记则回退模块名
local function tab_caption(name)
    local key = TAB_LOCALE_KEYS[name]
    if key then
        return {key}
    end
    return name
end

-- 允许玩家在界面设置里隐藏顶栏鱼按钮（引擎原生可见性开关）
Gui.allow_player_to_toggle_top_element_visibility('comfy_panel_top_button')

--- This adds the given gui to the main gui.
---@param tbl
-- tab 注册入口（load 期调用）：admin=true 仅管理员可见；only_server_sided 需服务器在线时间（单机无此 tab）；重名 error
function Public.add_tab_to_gui(tbl)
    if not tbl then
        return
    end
    if not tbl.name then
        return
    end
    if not tbl.id then
        return
    end
    local admin = tbl.admin or false
    local only_server_sided = tbl.only_server_sided or false

    if not main_gui_tabs[tbl.name] then
        main_gui_tabs[tbl.name] = {id = tbl.id, admin = admin, only_server_sided = only_server_sided}
    else
        error('Given name: ' .. tbl.name .. ' already exists in table.')
    end
end

-- 全屏 GUI 白名单：登记的元素不被 clear/restore_screen_gui 隐藏（bottom_frame/ups 标签用）
function Public.screen_to_bypass(elem)
    screen_elements[elem] = true
    return screen_elements
end

--- Fetches the main gui tabs. You are forbidden to write as this is local.
---@param key
function Public.get(key)
    if key then
        return main_gui_tabs[key]
    else
        return main_gui_tabs
    end
end

function Public.comfy_panel_clear_left_gui(player)
    for _, child in pairs(player.gui.left.children) do
        child.visible = false
    end
end

function Public.comfy_panel_restore_left_gui(player)
    for _, child in pairs(player.gui.left.children) do
        child.visible = true
    end
end

function Public.comfy_panel_clear_screen_gui(player)
    for _, child in pairs(player.gui.screen.children) do
        if not screen_elements[child.name] then
            child.visible = false
        end
    end
end

function Public.comfy_panel_restore_screen_gui(player)
    for _, child in pairs(player.gui.screen.children) do
        if not screen_elements[child.name] then
            child.visible = true
        end
    end
end

function Public.comfy_panel_get_active_frame(player)
    if not player.gui.left.comfy_panel then
        return false
    end
    if not player.gui.left.comfy_panel.tabbed_pane.selected_tab_index then
        return player.gui.left.comfy_panel.tabbed_pane.tabs[1].content
    end
    return player.gui.left.comfy_panel.tabbed_pane.tabs[player.gui.left.comfy_panel.tabbed_pane.selected_tab_index].content
end

-- Token 消费点：tab.id 是各 tab 模块 Token.register 的返回值——Token 序敏感，勿重排各模块注册
function Public.comfy_panel_refresh_active_tab(player)
    local frame = Public.comfy_panel_get_active_frame(player)
    if not frame then
        return
    end

    local tab = main_gui_tabs[frame.name]
    if not tab then
        return
    end
    local id = tab.id
    if not id then
        return
    end
    local func = Token.get(id)

    local data = {
        player = player,
        frame = frame
    }

    return func(data)
end

local function top_button(player)
    if Gui.get_button_flow(player)['comfy_panel_top_button'] then
        return
    end
    -- 尺寸由 quick_bar_page_button 统一样式控制（40x40 正方形），不再单独设置
    Gui.add_top_element(player, {type = 'sprite-button', name = 'comfy_panel_top_button', sprite = 'item/raw-fish'})
end

-- 主框构建：隐藏 left GUI→建 comfy_panel 框（标题栏/关闭钮/tabbed_pane）→按注册表三态准入建 tab→刷新首 tab 内容
local function main_frame(player)
    local tabs = main_gui_tabs
    Public.comfy_panel_clear_left_gui(player)

    local frame = player.gui.left.comfy_panel
    if not frame or not frame.valid then
        frame = player.gui.left.add({type = 'frame', name = 'comfy_panel', direction = 'vertical'})
    end

    -- 无外边距：面板紧贴屏幕左缘（gui.left 区域由引擎定位，顶部间距不可控）

    -- 标题栏：标题 + 拖拽区 + 右上角原生关闭按钮
    local titlebar = frame.add({type = 'flow', name = 'comfy_panel_titlebar', direction = 'horizontal'})
    titlebar.style = 'horizontal_flow'
    titlebar.style.horizontal_spacing = 8
    titlebar.add({type = 'label', name = 'comfy_panel_title', style = 'frame_title', caption = {'amap.comfy_panel_title'}, ignored_by_interaction = true})

    local widget = titlebar.add({type = 'empty-widget', style = 'draggable_space', ignored_by_interaction = true})
    widget.style.left_margin = 4
    widget.style.right_margin = 4
    widget.style.height = 24
    widget.style.horizontally_stretchable = true

    titlebar.add(
        {
            type = 'sprite-button',
            name = 'comfy_panel_close_btn',
            style = 'frame_action_button',
            mouse_button_filter = {'left'},
            sprite = 'utility/close',
            hovered_sprite = 'utility/close_fat',
            clicked_sprite = 'utility/close_fat',
            tooltip = {'amap.comfy_panel_close_tip'}
        }
    )

    local tabbed_pane = frame.add({type = 'tabbed-pane', name = 'tabbed_pane'})

    for name, func in pairs(tabs) do
        if func.only_server_sided then
            local secs = Server.get_current_time()
            if secs then
                local tab = tabbed_pane.add({type = 'tab', caption = tab_caption(name), name = 'tab_' .. name})
                local name_frame = tabbed_pane.add({type = 'frame', name = name, direction = 'vertical'})
                name_frame.style.minimal_height = 480
                name_frame.style.maximal_height = 480
                name_frame.style.minimal_width = 800
                name_frame.style.maximal_width = 800
                tabbed_pane.add_tab(tab, name_frame)
            end
        elseif func.admin == true then
            if player.admin then
                local tab = tabbed_pane.add({type = 'tab', caption = tab_caption(name), name = 'tab_' .. name})
                local name_frame = tabbed_pane.add({type = 'frame', name = name, direction = 'vertical'})
                name_frame.style.minimal_height = 480
                name_frame.style.maximal_height = 480
                name_frame.style.minimal_width = 800
                name_frame.style.maximal_width = 800
                tabbed_pane.add_tab(tab, name_frame)
            end
        else
            local tab = tabbed_pane.add({type = 'tab', caption = tab_caption(name), name = 'tab_' .. name})
            local name_frame = tabbed_pane.add({type = 'frame', name = name, direction = 'vertical'})
            name_frame.style.minimal_height = 480
            name_frame.style.maximal_height = 480
            name_frame.style.minimal_width = 800
            name_frame.style.maximal_width = 800
            tabbed_pane.add_tab(tab, name_frame)
        end
    end

    for _, child in pairs(tabbed_pane.children) do
        child.style.padding = 8
        child.style.left_padding = 2
        child.style.right_padding = 2
    end

    Public.comfy_panel_refresh_active_tab(player)
end

-- 外部直达：先建主框再选中指定 tab（供命令/其他模块跳转）
function Public.comfy_panel_call_tab(player, name)
    main_frame(player)
    local tabbed_pane = player.gui.left.comfy_panel.tabbed_pane
    for key, v in pairs(tabbed_pane.tabs) do
        if v.tab.name == 'tab_' .. name then
            tabbed_pane.selected_tab_index = key
            Public.comfy_panel_refresh_active_tab(player)
        end
    end
end

local function on_player_joined_game(event)
    top_button(game.players[event.player_index])
end

-- 一石三鸟：顶栏按钮开合面板、右上角关闭钮、tab 切换时刷新当前 tab
local function on_gui_click(event)
    local element = event.element
    if not element or not element.valid then
        return
    end

    local player = game.players[event.player_index]

    local name = element.name

    if name == 'comfy_panel_top_button' then
        local is_spamming = SpamProtection.is_spamming(player, nil, 'Comfy Main GUI Click')
        if is_spamming then
            return
        end
        if player.gui.left.comfy_panel then
            player.gui.left.comfy_panel.destroy()
            Public.comfy_panel_restore_left_gui(player)
            Public.comfy_panel_restore_screen_gui(player)
            return
        else
            Public.comfy_panel_clear_screen_gui(player)
            main_frame(player)
            return
        end
    end

    if element.name == 'comfy_panel_close_btn' then
        local is_spamming = SpamProtection.is_spamming(player, nil, 'Comfy Main Gui Close Button')
        if is_spamming then
            return
        end
        player.gui.left.comfy_panel.destroy()
        Public.comfy_panel_restore_left_gui(player)
        return
    end

    if not element.caption then
        return
    end
    if element.type ~= 'tab' then
        return
    end

    Public.comfy_panel_refresh_active_tab(player)
end

-- ESC 关闭面板：Factorio 按 ESC 对场景 GUI 触发 on_gui_closed，
-- 恢复被面板遮挡的 left GUI
local function on_gui_closed(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    local player = game.get_player(event.player_index)
    if not (player and player.valid) then
        return
    end
    if element == player.gui.left.comfy_panel then
        Public.comfy_panel_restore_left_gui(player)
        Public.comfy_panel_restore_screen_gui(player)
    end
end

Event.add(defines.events.on_player_joined_game, on_player_joined_game)
Event.add(defines.events.on_player_created, on_player_joined_game)
Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_gui_closed, on_gui_closed)

return Public