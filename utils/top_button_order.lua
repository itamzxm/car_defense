-- 顶栏按钮顺序管理
-- 玩家加入时按 TOP_BUTTON_ORDER 重排 mod_gui 大框（mod_gui_inner_frame）内的按钮。
-- 目标顺序：折叠开关恒第一，然后 鱼、投票、RPG、天赋、选图、地图信息、蓄电池。
-- 说明：
--   - 未列入顺序的按钮（如 minimap_button）排在最后；
--   - 波防条（wave_defense）在 mod_gui_top_frame 外（gui.top 右侧），不参与本排序。
-- 加载位置：control.lua（时点晚于 comfy_panel.poll / rpg.table / amap.gui——加载期就要取它们的按钮名常量）。
-- 危险面：Event.add×2（join/created 时重排）；TOP_BUTTON_ORDER 里的元素名是各模块的对外契约，改名即失序。
local Event = require 'utils.event'
local Gui = require 'utils.gui'
local Poll = require 'comfy_panel.poll'
local RPG = require 'modules.rpg.table'
local AmapGui = require 'maps.amap.gui'

local Public = {}

local TOP_BUTTON_ORDER = {
    Gui.get_toggle_button_name(),   -- 折叠开关恒第一
    'comfy_panel_top_button',       -- 鱼
    Poll.main_button_name,          -- 投票
    RPG.draw_main_frame_name,       -- RPG
    'tianfu',                       -- 天赋
    'poll_button',                  -- 选图
    AmapGui.main_button_name,       -- 地图信息
    'charging_station',             -- 蓄电池
}

local function reorder_top_buttons(player)
    local flow = Gui.get_button_flow(player)
    local children = flow.children
    if #children <= 1 then
        return
    end

    local name_to_order = {}
    for i, name in ipairs(TOP_BUTTON_ORDER) do
        name_to_order[name] = i
    end
    local default_order = #TOP_BUTTON_ORDER + 1

    local function get_order(elem)
        return name_to_order[elem.name] or default_order
    end

    -- 选择排序
    for i = 1, #children do
        local min_idx = i
        local min_val = get_order(children[min_idx])
        for j = i + 1, #children do
            local val = get_order(children[j])
            if val < min_val then
                min_val = val
                min_idx = j
            end
        end
        if min_idx ~= i then
            flow.swap_children(i, min_idx)
            children = flow.children
        end
    end
end

Event.add(defines.events.on_player_joined_game, function(event)
    local player = game.players[event.player_index]
    if player and player.valid then
        reorder_top_buttons(player)
    end
end)

Event.add(defines.events.on_player_created, function(event)
    local player = game.players[event.player_index]
    if player and player.valid then
        reorder_top_buttons(player)
    end
end)

Public.reorder_top_buttons = reorder_top_buttons

return Public
