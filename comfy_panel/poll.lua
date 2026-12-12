local Ui = require 'utils.gui_theme'
-- 投票系统（comfy 上游移植件，深改前对照上游 comfy 同名模块；本图沿用自有 Gui 事件体系）。
-- 职责：顶栏 speaker 按钮进出投票框、浏览/创建/编辑投票、到期检测广播、Discord 推送。
-- 加载位置：control.lua、utils/top_button_order.lua（读 Class.main_button_name 排序顶栏）。
-- 危险面：
--   * 无 Token.register。Global.register 五键：polls（含遗留 boolean 字段 polls.running，勿删，见回调内注释）、
--     polls_counter、no_notify_players、player_poll_index、player_create_poll_data；
--     running_polls 为纯内存重建列表（不持久化，on_load 时从 polls 重建）。
--   * 事件：join/created 挂顶栏按钮；Event.on_nth_tick(60, tick)——60 tick 轮询做到期出列＋广播＋按钮禁用。
--   * 对外接口：Class.poll／Class.poll_result／Class.send_poll_result_to_discord（服务器侧命令调用）。
local Gui = require 'utils.gui'
local Global = require 'utils.global'
local Event = require 'utils.event'
local Game = require 'utils.game'
local Server = require 'utils.server'
local Tabs = require 'comfy_panel.main'
local session = require 'utils.datastore.session_data'
local Config = require 'comfy_panel.config'

local Class = {}

local insert = table.insert

-- 时长参数：默认 300s，滑条步进 15s 上限 3600s；滑条值 0＝无限期（end_tick=-1 哨兵）
local default_poll_duration = 300 * 60 -- in ticks
local duration_max = 3600 -- in seconds
local duration_step = 15 -- in seconds

local duration_slider_max = duration_max / duration_step
local tick_duration_step = duration_step * 60
local inv_tick_duration_step = 1 / tick_duration_step

local polls = {}
local polls_counter = {0}
local no_notify_players = {}
local player_poll_index = {}
local player_create_poll_data = {}
-- 运行中投票列表（纯内存表，不持久化）：到期检测+广播一次用
-- 从已恢复的 polls 重建（end_tick==-1 无限期 或 未到期），避免新增 Global 键导致旧存档签名错位
local running_polls = {}

Global.register(
    {
        polls = polls,
        polls_counter = polls_counter,
        no_notify_players = no_notify_players,
        player_poll_index = player_poll_index,
        player_create_poll_data = player_create_poll_data
    },
    function(tbl)
        polls = tbl.polls
        polls_counter = tbl.polls_counter
        no_notify_players = tbl.no_notify_players
        player_poll_index = tbl.player_poll_index
        player_create_poll_data = tbl.player_create_poll_data
        -- 重建运行中列表（on_load 阶段 game 不可用，无法用 game.tick 判断；
        -- 无限期(end_tick==-1)或限时(end_tick>0)都先登记，到期由 tick 检测出列）
        -- 注意：polls 表内含遗留字段 polls.running（boolean），pairs 会遍历到，必须跳过非表元素
        -- 已结算(finished=true)的投票不重新登记：防止重启/重连后过期投票复活并重复广播
        running_polls = {}
        for _, p in pairs(tbl.polls or polls) do
            if type(p) == 'table' and not p.finished and (p.end_tick == -1 or p.end_tick > 0) then
                insert(running_polls, p)
            end
        end
    end
)

local main_button_name = Gui.uid_name()
local main_frame_name = Gui.uid_name()
local create_poll_button_name = Gui.uid_name()
local notify_checkbox_name = Gui.uid_name()
local poll_close_button_name = Gui.uid_name()

-- 导出顶栏按钮名（供 utils/top_button_order.lua 排序使用）
Class.main_button_name = main_button_name

Gui.allow_player_to_toggle_top_element_visibility(main_button_name)

local poll_view_back_name = Gui.uid_name()
local poll_view_forward_name = Gui.uid_name()
local poll_view_vote_name = Gui.uid_name()
local poll_view_edit_name = Gui.uid_name()

local create_poll_frame_name = Gui.uid_name()
local create_poll_duration_name = Gui.uid_name()
local create_poll_label_name = Gui.uid_name()
local create_poll_question_name = Gui.uid_name()
local create_poll_answer_name = Gui.uid_name()
local create_poll_add_answer_name = Gui.uid_name()
local create_poll_delete_answer_name = Gui.uid_name()
local create_poll_close_name = Gui.uid_name()
local create_poll_clear_name = Gui.uid_name()
local create_poll_edit_name = Gui.uid_name()
local create_poll_confirm_name = Gui.uid_name()
local create_poll_delete_name = Gui.uid_name()

-- 自增 id：polls_counter 用单元素表是为了 Global.register 引用同步
local function poll_id()
    local count = polls_counter[1] + 1
    polls_counter[1] = count
    return count
end

local function apply_direction_button_style(button)
    local button_style = button.style
    button_style.width = 24
    button_style.height = 24
    button_style.top_padding = 0
    button_style.bottom_padding = 0
    button_style.left_padding = 0
    button_style.right_padding = 0
    button_style.font = 'default-listbox'
end

local function apply_button_style(button)
    local button_style = button.style
    button_style.font = 'default-semibold'
    button_style.height = 26
    button_style.minimal_width = 26
    button_style.top_padding = 0
    button_style.bottom_padding = 0
    button_style.left_padding = 2
    button_style.right_padding = 2
end

-- 剩余时间渲染：无限期返回 true；过期返回 false（调用方据此禁用投票按钮）
local function do_remaining_time(poll, remaining_time_label)
    local end_tick = poll.end_tick
    if end_tick == -1 then
        remaining_time_label.caption = {'amap.comfy_poll_endless'}
        return true
    end

    local ticks = end_tick - game.tick
    if ticks < 0 then
        remaining_time_label.caption = {'amap.comfy_poll_finished'}
        return false
    else
        local time = math.ceil(ticks / 60)
        remaining_time_label.caption = {'amap.comfy_poll_remaining', time}
        return true
    end
end

-- 结果串接后推 Discord（创建票时即推一次）
local function send_poll_result_to_discord(poll)
    local result = {'Poll #', poll.id}

    local created_by_player = poll.created_by
    if created_by_player then
        insert(result, ' Created by ')
        insert(result, created_by_player)
    end

    local edited_by_players = poll.edited_by
    if next(edited_by_players) then
        insert(result, ' Edited by ')
        for pi, _ in pairs(edited_by_players) do
            local p = game.players[pi]
            if p and p.valid then
                insert(result, p.name)
                insert(result, ', ')
            end
        end
        table.remove(result)
    end

    insert(result, '\\n**Question: ')
    insert(result, poll.question)
    insert(result, '**\\n')

    local answers = poll.answers
    local answers_count = #answers
    for i, a in pairs(answers) do
        insert(result, '[')
        insert(result, a.voted_count)
        insert(result, '] - ')
        insert(result, a.text)
        if i ~= answers_count then
            insert(result, '\\n')
        end
    end

    local message = table.concat(result)
    Server.to_discord_embed(message)
end

local function redraw_poll_viewer_content(data)
    local poll_viewer_content = data.poll_viewer_content
    local remaining_time_label = data.remaining_time_label
    local poll_index = data.poll_index
    local player = poll_viewer_content.gui.player

    data.vote_buttons = nil
    Gui.remove_data_recursively(poll_viewer_content)
    poll_viewer_content.clear()

    local poll = polls[poll_index]
    if not poll then
        return
    end

    local answers = poll.answers

    local created_by_player = poll.created_by
    local created_by_text
    if created_by_player then
        created_by_text = {'amap.comfy_poll_created_by', created_by_player}
    else
        created_by_text = ''
    end

    local top_flow = poll_viewer_content.add {type = 'flow', direction = 'vertical'}
    top_flow.add {type = 'label', caption = {'', {'amap.comfy_poll_number', poll.id}, created_by_text}}

    local edited_by_players = poll.edited_by
    if next(edited_by_players) then
        local edit_names = {}
        for pi, _ in pairs(edited_by_players) do
            local p = Game.get_player_by_index(pi)
            if p and p.valid then
                insert(edit_names, p.name)
                insert(edit_names, ', ')
            end
        end

        table.remove(edit_names)
        local edit_text = {'amap.comfy_poll_edited_by', table.concat(edit_names)}

        local top_flow_label = top_flow.add {type = 'label', caption = edit_text, tooltip = edit_text}
        top_flow_label.style.single_line = false
        top_flow_label.style.horizontally_stretchable = false
    end

    local poll_enabled = do_remaining_time(poll, remaining_time_label)

    local question_flow = poll_viewer_content.add {type = 'table', column_count = 2}
    if player.admin then
        local edit_button =
              question_flow.add
            {
                type = 'sprite-button',
                name = poll_view_edit_name,
                sprite = 'utility/rename_icon',
                tooltip = {'amap.comfy_poll_edit_tip'}
            }

        local edit_button_style = edit_button.style
        edit_button_style.width = 26
        edit_button_style.height = 26
    end

    local question_label = question_flow.add {type = 'label', caption = poll.question}
    question_label.style.minimal_height = 32
    question_label.style.single_line = false
    question_label.style.font = 'heading-2'
    question_label.style.font_color = Ui.title
    question_label.style.top_padding = 4
    question_label.style.left_padding = 4
    question_label.style.right_padding = 4
    question_label.style.bottom_padding = 4

    local grid = poll_viewer_content.add {type = 'table', column_count = 2}

    local vote_buttons = {}
    for i, a in pairs(answers) do
        local vote_button_flow = grid.add {type = 'flow'}
        local vote_button =
            vote_button_flow.add {
            type = 'button',
            name = poll_view_vote_name,
            caption = a.voted_count,
            enabled = poll_enabled
        }

        local vote_button_style = vote_button.style
        vote_button_style.height = 24
        vote_button_style.width = 26
        vote_button_style.font = 'default-small'
        vote_button_style.top_padding = 0
        vote_button_style.bottom_padding = 0
        vote_button_style.left_padding = 0
        vote_button_style.right_padding = 0

        Gui.set_data(vote_button, {answer = a, data = data})
        vote_buttons[i] = vote_button

        local label = grid.add {type = 'label', caption = a.text}
        label.style.single_line = false
        label.style.minimal_height = 24
        label.style.font = 'default-semibold'
        label.style.font_color = {r = 0.95, g = 0.95, b = 0.95}
        label.style.left_padding = 4
        label.style.right_padding = 4
        label.style.bottom_padding = 4
    end

    data.vote_buttons = vote_buttons
end

local function update_poll_viewer(data)
    local back_button = data.back_button
    local forward_button = data.forward_button
    local poll_index_label = data.poll_index_label
    local poll_index = data.poll_index

    if #polls == 0 then
        poll_index = 0
    else
        poll_index = math.clamp(poll_index, 1, #polls)
    end

    data.poll_index = poll_index

    if poll_index == 0 then
        poll_index_label.caption = {'amap.comfy_poll_none'}
    else
        poll_index_label.caption = {'amap.comfy_poll_index', poll_index, #polls}
    end

    back_button.enabled = poll_index > 1
    forward_button.enabled = poll_index < #polls

    redraw_poll_viewer_content(data)
end

-- 投票主框：◀▶ 翻页（右键跳 5 页/shift 跳端点，见 do_direction）；创建按钮按 trusted/admin/poll_trusted 准入
local function draw_main_frame(left, player)
    local trusted = session.get_trusted_table()
    local frame =
        Gui.add_main_frame_with_toolbar(
        player,
        'left',
        main_frame_name,
        poll_close_button_name,
        {'amap.comfy_poll_title'}
    )

    local poll_viewer_top_flow = frame.add {type = 'table', column_count = 5}
    poll_viewer_top_flow.style.horizontal_spacing = 0

    local back_button = poll_viewer_top_flow.add {type = 'button', name = poll_view_back_name, caption = '◀'}
    apply_direction_button_style(back_button)

    local forward_button = poll_viewer_top_flow.add {type = 'button', name = poll_view_forward_name, caption = '▶'}
    apply_direction_button_style(forward_button)

    local poll_index_label = poll_viewer_top_flow.add {type = 'label'}
    poll_index_label.style.left_padding = 8

    local spacer = poll_viewer_top_flow.add {type = 'flow'}
    spacer.style.horizontally_stretchable = true

    local remaining_time_label = poll_viewer_top_flow.add {type = 'label'}

    local poll_viewer_content = frame.add {type = 'scroll-pane'}
    poll_viewer_content.style.maximal_height = 480
    poll_viewer_content.style.width = 295

    local poll_index = player_poll_index[player.index] or #polls

    local data = {
        back_button = back_button,
        forward_button = forward_button,
        poll_index_label = poll_index_label,
        poll_viewer_content = poll_viewer_content,
        remaining_time_label = remaining_time_label,
        poll_index = poll_index
    }

    Gui.set_data(frame, data)
    Gui.set_data(back_button, data)
    Gui.set_data(forward_button, data)

    update_poll_viewer(data)

    local bottom_flow = frame.add {type = 'flow', direction = 'horizontal'}

    local right_flow = bottom_flow.add {type = 'flow'}
    right_flow.style.horizontal_align = 'right'
    right_flow.style.horizontally_stretchable = true

    local comfy_panel_config = Config.get('gui_config')

    if (trusted[player.name] or player.admin) or comfy_panel_config.poll_trusted == false then
        local create_poll_button = right_flow.add {type = 'button', name = create_poll_button_name, caption = {'amap.comfy_poll_create'}}
        apply_button_style(create_poll_button)
    else
        local create_poll_button =
            right_flow.add {
            type = 'button',
            caption = {'amap.comfy_poll_create'},
            enabled = false,
            tooltip = {'amap.comfy_poll_create_tip'}
        }
        apply_button_style(create_poll_button)
    end
end

local function remove_create_poll_frame(create_poll_frame, player_index)
    local data = Gui.get_data(create_poll_frame)
    if not data then
        return
    end

    data.edit_mode = nil
    player_create_poll_data[player_index] = data

    Gui.remove_data_recursively(create_poll_frame)
    create_poll_frame.destroy()
end

local function remove_main_frame(main_frame, left, player)
    local player_index = player.index
    local data = Gui.get_data(main_frame)
    player_poll_index[player_index] = data.poll_index

    Gui.remove_data_recursively(main_frame)
    main_frame.destroy()

    local create_poll_frame = left[create_poll_frame_name]
    if create_poll_frame and create_poll_frame.valid then
        remove_create_poll_frame(create_poll_frame, player_index)
    end
end

local function toggle(event)
    local left = event.player.gui.left
    local main_frame = left[main_frame_name]

    if main_frame then
        remove_main_frame(main_frame, left, event.player)
        Tabs.comfy_panel_restore_left_gui(event.player)
    else
        Tabs.comfy_panel_clear_left_gui(event.player)
        draw_main_frame(left, event.player)
    end
end

local function update_duration(slider)
    local slider_data = Gui.get_data(slider)
    local label = slider_data.duration_label
    local value = slider.slider_value

    value = math.floor(value)

    slider_data.data.duration = value * tick_duration_step

    if value == 0 then
        label.caption = {'amap.comfy_poll_endless'}
    else
        label.caption = {'amap.comfy_poll_seconds', value * duration_step}
    end
end

local function redraw_create_poll_content(data)
    local grid = data.grid
    local answers = data.answers

    Gui.remove_data_recursively(grid)
    grid.clear()

    grid.add {type = 'flow'}
    grid.add {
        type = 'label',
        caption = {'amap.comfy_poll_duration'},
        tooltip = {'amap.comfy_poll_duration_tip'}
    }

    local duration_flow = grid.add {type = 'flow', direction = 'horizontal'}
    local duration_slider =
        duration_flow.add {
        type = 'slider',
        name = create_poll_duration_name,
        minimum_value = 0,
        maximum_value = duration_slider_max,
        value = math.floor(data.duration * inv_tick_duration_step)
    }
    duration_slider.style.width = 100

    data.duration_slider = duration_slider

    local duration_label = duration_flow.add {type = 'label'}

    Gui.set_data(duration_slider, {duration_label = duration_label, data = data})

    update_duration(duration_slider)

    grid.add {type = 'flow'}
    local question_label = grid.add({type = 'flow'}).add {type = 'label', name = create_poll_label_name, caption = {'amap.comfy_poll_question'}}

    local question_textfield = grid.add({type = 'flow'}).add {type = 'textfield', name = create_poll_question_name, text = data.question}
    question_textfield.style.width = 170

    Gui.set_data(question_label, question_textfield)
    Gui.set_data(question_textfield, data)

    local edit_mode = data.edit_mode
    for count, answer in pairs(answers) do
        local delete_flow = grid.add {type = 'flow'}

        local delete_button
        if edit_mode or count ~= 1 then
            delete_button =
                delete_flow.add {
                type = 'sprite-button',
                name = create_poll_delete_answer_name,
                sprite = 'utility/trash',
                tooltip = {'amap.comfy_poll_del_answer_tip'}
            }
            delete_button.style.height = 26
            delete_button.style.width = 26
        else
            delete_flow.style.height = 26
            delete_flow.style.width = 26
        end

        local label_flow = grid.add {type = 'flow'}
        local label =
            label_flow.add {
            type = 'label',
            name = create_poll_label_name,
            caption = {'amap.comfy_poll_answer', count}
        }

        local textfield_flow = grid.add {type = 'flow'}

        local textfield = textfield_flow.add {type = 'textfield', name = create_poll_answer_name, text = answer.text}
        textfield.style.width = 170
        Gui.set_data(textfield, {answers = answers, count = count})

        if delete_button then
            Gui.set_data(delete_button, {data = data, count = count})
        end

        Gui.set_data(label, textfield)
    end
end

local function draw_create_poll_frame(parent, player, previous_data)
    previous_data = previous_data or player_create_poll_data[player.index]

    local edit_mode
    local question
    local answers
    local duration
    local title_text
    local confirm_text
    local confirm_name
    if previous_data then
        edit_mode = previous_data.edit_mode

        question = previous_data.question

        answers = {}
        for i, a in pairs(previous_data.answers) do
            answers[i] = {text = a.text, source = a}
        end

        duration = previous_data.duration
    else
        question = ''
        answers = {{text = ''}, {text = ''}, {text = ''}}
        duration = default_poll_duration
    end

    if edit_mode then
        title_text = {'amap.comfy_poll_edit_title', previous_data.id}
        confirm_text = {'amap.comfy_poll_edit'}
        confirm_name = create_poll_edit_name
    else
        title_text = {'amap.comfy_poll_new'}
        confirm_text = {'amap.comfy_poll_create'}
        confirm_name = create_poll_confirm_name
    end

    local frame = parent.add {type = 'frame', name = create_poll_frame_name, caption = title_text, direction = 'vertical'}
    frame.style.maximal_width = 320

    local scroll_pane = frame.add {type = 'scroll-pane', vertical_scroll_policy = 'always'}
    scroll_pane.style.maximal_height = 250
    scroll_pane.style.maximal_width = 300

    local grid = scroll_pane.add {type = 'table', column_count = 3}

    local data = {
        frame = frame,
        grid = grid,
        question = question,
        answers = answers,
        duration = duration,
        previous_data = previous_data,
        edit_mode = edit_mode
    }

    Gui.set_data(frame, data)

    redraw_create_poll_content(data)

    local add_answer_button =
        scroll_pane.add {
        type = 'button',
        name = create_poll_add_answer_name,
        caption = {'amap.comfy_poll_add_answer'}
    }
    apply_button_style(add_answer_button)
    Gui.set_data(add_answer_button, data)

    local bottom_flow = frame.add {type = 'flow', direction = 'horizontal'}

    local left_flow = bottom_flow.add {type = 'flow'}
    left_flow.style.horizontal_align = 'left'
    left_flow.style.horizontally_stretchable = true

    local close_button =
        left_flow.add {
        type = 'button',
        name = create_poll_close_name,
        caption = {'amap.comfy_poll_close'}
    }
    apply_button_style(close_button)
    Gui.set_data(close_button, frame)

    local clear_button =
        left_flow.add {
        type = 'button',
        name = create_poll_clear_name,
        caption = {'amap.comfy_poll_clear'}
    }
    apply_button_style(clear_button)
    Gui.set_data(clear_button, data)

    local right_flow = bottom_flow.add {type = 'flow'}
    right_flow.style.horizontal_align = 'right'

    if edit_mode then
        local delete_button =
            right_flow.add {
            type = 'button',
            name = create_poll_delete_name,
            caption = {'amap.comfy_poll_delete'}
        }
        apply_button_style(delete_button)
        Gui.set_data(delete_button, data)
    end

    local confirm_button = right_flow.add {type = 'button', name = confirm_name, caption = confirm_text}
    apply_button_style(confirm_button)
    Gui.set_data(confirm_button, data)
end

local function show_new_poll(poll_data)
    local message = table.concat {poll_data.created_by, ' has created a new Poll #', poll_data.id, ': ', poll_data.question}

    for _, p in pairs(game.connected_players) do
        local left = p.gui.left
        local frame = left[main_frame_name]
        if no_notify_players[p.index] then
            if frame and frame.valid then
                local data = Gui.get_data(frame)
                update_poll_viewer(data)
            end
        else
            p.print(message)

            if frame and frame.valid then
                local data = Gui.get_data(frame)
                data.poll_index = #polls
                update_poll_viewer(data)
            else
                player_poll_index[p.index] = nil
                draw_main_frame(left, p)
            end
        end
    end
end

-- 创建：问题/答案非空白校验；插入 polls＋running_polls 并广播
local function create_poll(event)
    local player = event.player
    local data = Gui.get_data(event.element)

    local frame = data.frame
    local question = data.question

    if not question:find('%S') then
        event.player.print('Sorry, the poll needs a question.')
        return
    end

    local answers = {}
    for _, a in pairs(data.answers) do
        local text = a.text
        if text:find('%S') then
            local index = #answers + 1
            answers[index] = {text = text, index = index, voted_count = 0}
        end
    end

    if #answers < 1 then
        player.print('Sorry, the poll needs at least one answer.')
        return
    end

    player_create_poll_data[player.index] = nil

    local tick = game.tick
    local duration = data.duration
    local end_tick

    if duration == 0 then
        end_tick = -1
    else
        end_tick = tick + duration
    end

    local name = ''
    if event.player and event.player.valid then
        name = event.player.name
    end

    local poll_data = {
        id = poll_id(),
        question = question,
        answers = answers,
        voters = {},
        start_tick = tick,
        end_tick = end_tick,
        duration = duration,
        created_by = name,
        edited_by = {},
        finished = false
    }

    insert(polls, poll_data)
    insert(running_polls, poll_data)

    -- ⚠ 遗留字段 polls.running：不能删（历史缺陷写法的残留）。
    -- 它是 polls 表内部的 boolean 字段（非 Global 顶层 key，删它不影响 Global 签名校验），
    -- 但旧存档的 polls 表里已持久化该字段；若删掉创建处的赋值，pairs(polls) 遍历到旧存档
    -- 的 running 字段仍是 boolean，任何"重建运行中列表"的代码都必须跳过非表元素。
    -- 现逻辑已改用 running_polls 列表（tick 到期检测/广播），polls.running 仅为兼容保留。
    polls.running = true

    show_new_poll(poll_data)
    send_poll_result_to_discord(poll_data)

    Gui.remove_data_recursively(frame)
    frame.destroy()
end

local function update_vote(answer, direction)
    local count = answer.voted_count + direction
    answer.voted_count = count

    return tostring(count)
end

-- 投票：poll_vote_trusted 开启时仅 trusted/admin 可投；一人一票、可改投（旧票计数回退）
local function vote(event)
    local player_index = event.player_index
    local player = game.get_player(player_index)
    -- 权限检查：仅 trusted 可投票（开关默认关=人人可投，admin 面板开启后生效）
    local comfy_panel_config = Config.get('gui_config')
    if comfy_panel_config.poll_vote_trusted and player and player.valid and not player.admin then
        if not session.get_trusted_player(player) then
            player.print('Sorry, you need to be trusted to vote on polls.')
            player.print('You can become trusted by asking an admin to use the /trust command on you.')
            return
        end
    end
    local voted_button = event.element
    local button_data = Gui.get_data(voted_button)
    local answer = button_data.answer

    local poll_index = button_data.data.poll_index
    local poll = polls[poll_index]

    local voters = poll.voters

    local previous_vote_answer = voters[player_index]
    if previous_vote_answer == answer then
        return
    end

    local vote_index = answer.index

    voters[player_index] = answer

    local previous_vote_button_count
    local previous_vote_index
    if previous_vote_answer then
        previous_vote_button_count = update_vote(previous_vote_answer, -1)
        previous_vote_index = previous_vote_answer.index
    end

    local vote_button_count = update_vote(answer, 1)

    for _, p in pairs(game.connected_players) do
        local frame = p.gui.left[main_frame_name]
        if frame and frame.valid then
            local data = Gui.get_data(frame)

            if data.poll_index == poll_index then
                local vote_buttons = data.vote_buttons
                if previous_vote_answer then
                    local vote_button = vote_buttons[previous_vote_index]
                    vote_button.caption = previous_vote_button_count
                end

                local vote_button = vote_buttons[vote_index]
                vote_button.caption = vote_button_count
            end
        end
    end
end

local function player_joined(event)
    local player = Game.get_player_by_index(event.player_index)
    if not player or not player.valid then
        return
    end

    if Gui.get_button_flow(player)[main_button_name] ~= nil then
        local frame = player.gui.top[main_frame_name]
        if frame and frame.valid then
            local data = Gui.get_data(frame)
            update_poll_viewer(data)
        end
    else
        local b =
            Gui.add_top_element(
            player,
            {
                type = 'sprite-button',
                name = main_button_name,
                sprite = 'item/programmable-speaker',
                tooltip = {'amap.comfy_poll_top_tip'}
            }
        )
    end
end

-- 60 tick 轮询：刷新打开中的框剩余时间、清无效草稿引用；到期票出列广播并落 finished 标记
local function tick()
    for _, p in pairs(game.players) do
        local frame = p.gui.left[main_frame_name]
        if frame and frame.valid then
            local data = Gui.get_data(frame)
            local poll = polls[data.poll_index]
            if poll then
                local poll_enabled = do_remaining_time(poll, data.remaining_time_label)

                if not poll_enabled then
                    for _, v in pairs(data.vote_buttons) do
                        v.enabled = poll_enabled
                    end
                end
            end
        end
        local player_index = p.index
        local tbl = player_create_poll_data[player_index]
        if tbl then
            for k, element in pairs(tbl) do
                if type(element) == 'table' then
                    if not element.valid then
                        player_create_poll_data[player_index] = nil
                    end
                end
            end
        end
    end

    -- 到期检测：运行中列表逐个检查，到期出列并广播（不互相影响）
    for i = #running_polls, 1, -1 do
        local poll = running_polls[i]
        local finished = poll.end_tick ~= -1 and poll.end_tick <= game.tick
        if finished then
            table.remove(running_polls, i)
            -- 持久化结算标记：防重启/重连后重建 running_polls 时把过期投票捞回来重复广播
            poll.finished = true
            local message = table.concat { 'Poll finished: Poll #', poll.id, ': ', poll.question }
            for _, p in pairs(game.connected_players) do
                if not no_notify_players[p.index] then
                    p.print(message)
                end
            end
        end
    end
end

Event.add(defines.events.on_player_joined_game, player_joined)
Event.add(defines.events.on_player_created, player_joined)
Event.on_nth_tick(60, tick)

Gui.on_click(main_button_name, toggle)
-- 标题栏 X 关闭按钮（复用 toggle 关闭逻辑）
Gui.on_click(poll_close_button_name, toggle)

Gui.on_click(
    create_poll_button_name,
    function(event)
        local player = event.player
        local left = player.gui.left
        local frame = left[create_poll_frame_name]
        if frame and frame.valid then
            remove_create_poll_frame(frame, player.index)
        else
            draw_create_poll_frame(left, player)
        end
    end
)

Gui.on_click(
    poll_view_edit_name,
    function(event)
        local player = event.player
        local left = player.gui.left
        local frame = left[create_poll_frame_name]

        if frame and frame.valid then
            Gui.remove_data_recursively(frame)
            frame.destroy()
        end

        local main_frame = left[main_frame_name]
        local frame_data = Gui.get_data(main_frame)
        local poll = polls[frame_data.poll_index]

        poll.edit_mode = true
        draw_create_poll_frame(left, player, poll)
    end
)

Gui.on_value_changed(
    create_poll_duration_name,
    function(event)
        update_duration(event.element)
    end
)

Gui.on_click(
    create_poll_delete_answer_name,
    function(event)
        local button_data = Gui.get_data(event.element)
        if not button_data then
            return
        end
        local data = button_data.data

        if not data then
            return
        end

        table.remove(data.answers, button_data.count)
        redraw_create_poll_content(data)
    end
)

Gui.on_click(
    create_poll_label_name,
    function(event)
        local textfield = Gui.get_data(event.element)
        if not textfield then
            return
        end

        if textfield and textfield.valid then
            textfield.focus()
        end
    end
)

Gui.on_text_changed(
    create_poll_question_name,
    function(event)
        local textfield = event.element
        local data = Gui.get_data(textfield)

        if not data then
            return
        end

        if textfield and textfield.valid then
            -- 50 字符上限：防长文本撑爆 GUI/存档
            if string.len(textfield.text) >= 50 then
                textfield.text = ''
                return
            end
            data.question = textfield.text
        end
    end
)

Gui.on_text_changed(
    create_poll_answer_name,
    function(event)
        local textfield = event.element
        local data = Gui.get_data(textfield)

        if not data then
            return
        end

        if textfield and textfield.valid then
            -- 50 字符上限：防长文本撑爆 GUI/存档
            if string.len(textfield.text) >= 50 then
                textfield.text = ''
                return
            end
            data.answers[data.count].text = textfield.text
        end
    end
)

Gui.on_click(
    create_poll_add_answer_name,
    function(event)
        local data = Gui.get_data(event.element)

        if not data then
            return
        end

        insert(data.answers, {text = ''})
        redraw_create_poll_content(data)
    end
)

Gui.on_click(
    create_poll_close_name,
    function(event)
        local frame = Gui.get_data(event.element)
        if frame and frame.valid then
            remove_create_poll_frame(frame, event.player_index)
        end
    end
)

Gui.on_click(
    create_poll_clear_name,
    function(event)
        local data = Gui.get_data(event.element)
        if not data then
            return
        end

        local slider = data.duration_slider
        slider.slider_value = math.floor(default_poll_duration * inv_tick_duration_step)
        update_duration(slider)

        data.question = ''

        local answers = data.answers
        for i = 1, #answers do
            answers[i].text = ''
        end

        redraw_create_poll_content(data)
    end
)

Gui.on_click(create_poll_confirm_name, create_poll)

Gui.on_click(
    create_poll_delete_name,
    function(event)
        local player = event.player
        local data = Gui.get_data(event.element)
        if not data then
            return
        end

        local frame = data.frame
        local poll = data.previous_data

        Gui.remove_data_recursively(frame)
        frame.destroy()

        player_create_poll_data[player.index] = nil

        local removed_index
        for i, p in pairs(polls) do
            if p == poll then
                table.remove(polls, i)
                removed_index = i
                break
            end
        end

        -- 从运行中列表移除
        for i, p in ipairs(running_polls) do
            if p == poll then
                table.remove(running_polls, i)
                break
            end
        end

        if not removed_index then
            return
        end

        local message = table.concat {player.name, ' has deleted Poll #', poll.id, ': ', poll.question}

        for _, p in pairs(game.connected_players) do
            if not no_notify_players[p.index] then
                p.print(message)
            end

            local main_frame = p.gui.left[main_frame_name]
            if main_frame and main_frame.valid then
                local main_frame_data = Gui.get_data(main_frame)
                local poll_index = main_frame_data.poll_index

                if removed_index < poll_index then
                    main_frame_data.poll_index = poll_index - 1
                end

                update_poll_viewer(main_frame_data)
                toggle(event)
            end
        end
    end
)

Gui.on_click(
    create_poll_edit_name,
    function(event)
        local player = event.player
        local data = Gui.get_data(event.element)
        if not data then
            return
        end

        local frame = data.frame
        local poll = data.previous_data

        local new_question = data.question
        if not new_question:find('%S') then
            player.print('Sorry, the poll needs a question.')
            return
        end

        local new_answer_set = {}
        local new_answers = {}
        for _, a in pairs(data.answers) do
            if a.text:find('%S') then
                local source = a.source
                local index = #new_answers + 1
                if source then
                    new_answer_set[source] = a
                    source.text = a.text
                    source.index = index
                    new_answers[index] = source
                else
                    new_answers[index] = {text = a.text, index = index, voted_count = 0}
                end
            end
        end

        if not next(new_answers) then
            player.print('Sorry, the poll needs at least one answer.')
            return
        end

        Gui.remove_data_recursively(frame)
        frame.destroy()

        local player_index = player.index

        player_create_poll_data[player_index] = nil

        local old_answers = poll.answers
        local voters = poll.voters
        for _, a in pairs(old_answers) do
            if not new_answer_set[a] then
                for pi, a2 in pairs(voters) do
                    if a == a2 then
                        voters[pi] = nil
                    end
                end
            end
        end

        poll.question = new_question
        poll.answers = new_answers
        poll.edited_by[player_index] = true

        local start_tick = game.tick
        local duration = data.duration
        local end_tick

        if duration == 0 then
            end_tick = -1
        else
            end_tick = start_tick + duration
        end

        poll.start_tick = start_tick
        poll.end_tick = end_tick
        poll.finished = false  -- 编辑重启计时，清除已结算标记
        poll.duration = duration

        local poll_index
        for i, p in pairs(polls) do
            if poll == p then
                poll_index = i
                break
            end
        end

        if not poll_index then
            insert(polls, poll)
            poll_index = #polls
        end

        -- 编辑后确保在运行中列表（新投票或重新开始计时）
        local in_running = false
        for _, rp in ipairs(running_polls) do
            if rp == poll then
                in_running = true
                break
            end
        end
        if not in_running then
            insert(running_polls, poll)
        end

        local message = table.concat {player.name, ' has edited Poll #', poll.id, ': ', poll.question}

        for _, p in pairs(game.connected_players) do
            local main_frame = p.gui.left[main_frame_name]

            if no_notify_players[p.index] then
                if main_frame and main_frame.valid then
                    local main_frame_data = Gui.get_data(main_frame)
                    update_poll_viewer(main_frame_data)
                end
            else
                p.print(message)
                if main_frame and main_frame.valid then
                    local main_frame_data = Gui.get_data(main_frame)
                    main_frame_data.poll_index = poll_index
                    update_poll_viewer(main_frame_data)
                else
                    draw_main_frame(p.gui.left, p)
                end
            end
        end
    end
)

Gui.on_checked_state_changed(
    notify_checkbox_name,
    function(event)
        local player_index = event.player_index
        local checkbox = event.element

        local new_state
        if checkbox.state then
            new_state = nil
        else
            new_state = true
        end

        no_notify_players[player_index] = new_state
    end
)

local function do_direction(event, sign)
    local count
    if event.shift then
        count = #polls
    else
        local button = event.button
        if button == defines.mouse_button_type.right then
            count = 5
        else
            count = 1
        end
    end

    count = count * sign

    local data = Gui.get_data(event.element)
    data.poll_index = data.poll_index + count
    update_poll_viewer(data)
end

Gui.on_click(
    poll_view_back_name,
    function(event)
        do_direction(event, -1)
    end
)

Gui.on_click(
    poll_view_forward_name,
    function(event)
        do_direction(event, 1)
    end
)

Gui.on_click(poll_view_vote_name, vote)

function Class.reset()
    for k, _ in pairs(polls) do
        polls[k] = nil
    end
    for k, _ in pairs(player_poll_index) do
        player_poll_index[k] = nil
    end
    for k, _ in pairs(player_create_poll_data) do
        player_create_poll_data[k] = nil
    end
    for _, p in pairs(game.connected_players) do
        local main_frame = p.gui.left[main_frame_name]
        if main_frame and main_frame.valid then
            local main_frame_data = Gui.get_data(main_frame)
            update_poll_viewer(main_frame_data)
            remove_main_frame(main_frame, p.gui.left, p)
        end
    end
end

function Class.get_no_notify_players()
    return no_notify_players
end

function Class.validate(data)
    if type(data) ~= 'table' then
        return false, 'argument must be of type table'
    end

    local question = data.question
    if type(question) ~= 'string' or question == '' then
        return false, 'field question must be a non empty string.'
    end

    local answers = data.answers
    if type(answers) ~= 'table' then
        return false, 'answers field must be an array.'
    end

    if #answers == 0 then
        return false, 'answer array must contain at least one entry.'
    end

    for _, a in pairs(answers) do
        if type(a) ~= 'string' or a == '' then
            return false, 'answers must be a non empty string.'
        end
    end

    local duration = data.duration
    local duration_type = type(duration)
    if duration_type == 'number' then
        if duration < 0 then
            return false, 'duration cannot be negative, set duration to 0 for endless poll.'
        end
    elseif duration_type ~= 'nil' then
        return false, 'duration must be of type number or nil'
    end

    return true
end

-- 服务器编程接口：validate→建票→广播（控制台调用记 <server>）
function Class.poll(data)
    local suc, error = Class.validate(data)
    if not suc then
        return false, error
    end

    local answers = {}
    for index, a in pairs(data.answers) do
        if a ~= '' then
            insert(answers, {text = a, index = index, voted_count = 0})
        end
    end

    local duration = data.duration
    if duration then
        duration = duration * 60
    else
        duration = default_poll_duration
    end

    local start_tick = game.tick
    local end_tick
    if duration == 0 then
        end_tick = -1
    else
        end_tick = start_tick + duration
    end

    local id = poll_id()

    local name = ''
    if game.player and game.player.valid then
        name = game.player.name
    end

    local poll_data = {
        id = id,
        question = data.question,
        answers = answers,
        voters = {},
        start_tick = start_tick,
        end_tick = end_tick,
        duration = duration,
        created_by = name or '<server>',
        edited_by = {},
        finished = false
    }

    insert(polls, poll_data)
    insert(running_polls, poll_data)

    show_new_poll(poll_data)
    send_poll_result_to_discord(poll_data)

    return true, id
end

function Class.poll_result(id)
    if type(id) ~= 'number' then
        return 'poll-id must be a number'
    end

    for _, poll_data in pairs(polls) do
        if poll_data.id == id then
            local result = {'Question: ', poll_data.question, ' Answers: '}
            local answers = poll_data.answers
            local answers_count = #answers
            for i, a in pairs(answers) do
                insert(result, '( [')
                insert(result, a.voted_count)
                insert(result, '] - ')
                insert(result, a.text)
                insert(result, ' )')
                if i ~= answers_count then
                    insert(result, ', ')
                end
            end

            return table.concat(result)
        end
    end

    return table.concat {'poll #', id, ' not found'}
end

function Class.send_poll_result_to_discord(id)
    if type(id) ~= 'number' then
        Server.to_discord_embed('poll-id must be a number')
        return
    end

    for _, poll_data in pairs(polls) do
        if poll_data.id == id then
            send_poll_result_to_discord(poll_data)
            return
        end
    end

    local message = table.concat {'poll #', id, ' not found'}
    Server.to_discord_embed(message)
end

return Class
