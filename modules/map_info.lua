local Ui = require 'utils.gui_theme'
-- Map Info 面板：comfy_panel 的"地图信息"标签页，玩家首次加入（online_time==0）自动弹出。
-- 加载位置：maps/amap/main.lua require；文案键 amap.map_info_*（locale）。
-- 机制：map_info 表经 Global.register 持久化（世界/剧情模块可改写它定制文案，缺省回落 locale 键）；
--   create_map_intro 以 token 挂进 comfy_panel 标签框架；对外经 Public.Pop_info() 暴露只读入口。
-- 危险面：
--   * Token.register 发（create_map_intro_token，加载期）：token 序敏感，删/移＝其后 func_token 全体移位。
--   * Global.register 发（下方 map_info 六字段）：字段形态被 Pop_info 消费方依赖，改字段＝联动面。

local Event = require 'utils.event'
local Global = require 'utils.global'
local Tabs = require 'comfy_panel.main'
local Token = require 'utils.token'

local module_name = 'Map Info'

local map_info = {
    localised_category = "",
    main_caption = nil,
    main_caption_color = {r = 0.6, g = 0.3, b = 0.99},
    sub_caption = nil,
    sub_caption_color = {r = 0.2, g = 0.9, b = 0.2},
    text = nil
}

Global.register(
    map_info,
    function(tbl)
        map_info = tbl
    end
)

local Public = {}

function Public.Pop_info()
    return map_info
end

local function create_map_intro(data)
    local frame = data.frame
    frame.clear()
    frame.style.padding = 4
    frame.style.margin = 0

    local t = frame.add {type = 'table', column_count = 1}

    local line = t.add {type = 'line'}
    line.style.top_margin = 4
    line.style.bottom_margin = 4

    -- 使用正确的本地化字符串格式：{'模块名.键名'}
    local caption = map_info.main_caption or {'amap.map_info_main_caption'}
    local sub_caption = map_info.sub_caption or {'amap.map_info_sub_caption'}
    local text = map_info.text or {'amap.map_info_text'}

    local l = t.add {type = 'label', caption = caption}
    l.style.font = 'heading-1'
    l.style.font_color = Ui.title
    l.style.minimal_width = 780
    l.style.horizontal_align = 'center'
    l.style.vertical_align = 'center'

    local l_2 = t.add {type = 'label', caption = sub_caption}
    l_2.style.font = 'heading-2'
    l_2.style.font_color = Ui.info
    l_2.style.minimal_width = 780
    l_2.style.horizontal_align = 'center'
    l_2.style.vertical_align = 'center'

    local line_2 = t.add {type = 'line'}
    line_2.style.top_margin = 4
    line_2.style.bottom_margin = 4

    local scroll_pane =
        frame.add {
        type = 'scroll-pane',
        name = 'scroll_pane',
        direction = 'vertical',
        horizontal_scroll_policy = 'never',
        vertical_scroll_policy = 'auto'
    }
    scroll_pane.style.maximal_height = 480
    scroll_pane.style.minimal_height = 320
    scroll_pane.style.vertically_stretchable = true

    local l_3 = scroll_pane.add {type = 'label', caption = text}
    l_3.style.font = 'default'
    l_3.style.single_line = false
    l_3.style.font_color = Ui.text
    l_3.style.width = 740
    scroll_pane.style.padding = 10
    l_3.style.horizontal_align = 'left'
    l_3.style.vertical_align = 'center'
end

local create_map_intro_token = Token.register(create_map_intro)

local function on_player_joined_game(event)
    local player = game.players[event.player_index]
    if player.online_time == 0 then
        Tabs.comfy_panel_call_tab(player, 'Map Info')
        local screen = player.gui.screen
        if screen.choise_zhiye_frame or screen['选择你的天赋'] then
            local guide=player.gui.left.comfy_panel
            guide.tags={after_draft=true}
            guide.visible=false
        end
    end
end

Tabs.add_tab_to_gui({name = module_name, id = create_map_intro_token, admin = false})

Event.add(defines.events.on_player_joined_game, on_player_joined_game)

return Public
