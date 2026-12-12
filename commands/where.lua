-- simply use /where ::LuaPlayerName to locate them
-- /where 定位玩家＋迷你相机组件：player_list 点名字、/where 命令都复用 Public.create_mini_camera_gui。
-- 加载位置：commands.lua、comfy_panel/player_list.lua。
-- 危险面：
--   * Global.register(this).players[player_index]={target_player,camera_frame}——持有 LuaPlayer/LuaElement
--     引用，任一侧失效即清；无人用相机时 on_nth_tick(2) 仍空转遍历该表（高频轮询，players 应保持空表）。
-- simply use /where ::LuaPlayerName to locate them

local Color = require 'utils.color_presets'
local Event = require 'utils.event'
local Global = require 'utils.global'
local Gui = require 'utils.gui'

local this = {
    players = {}
}

Global.register(
    this,
    function(t)
        this = t
    end
)

local Public = {}

local locate_player_frame_name = Gui.uid_name()
local player_frame_name = Gui.uid_name()

local function create_player_data(player)
    local player_data = this.players[player.index]
    if player_data then
        return this.players[player.index]
    else
        this.players[player.index] = {}
        return this.players[player.index]
    end
end

local function remove_player_data(player)
    local player_data = this.players[player.index]
    if player_data then
        this.players[player.index] = nil
    end
end

local function remove_camera_frame(player)
    if player.gui.center[locate_player_frame_name] then
        player.gui.center[locate_player_frame_name].destroy()
        remove_player_data(player)
        return
    end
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

local function validate_frame(frame)
    if not frame then
        return false
    end
    if not frame.valid then
        return false
    end

    return true
end

local function create_mini_camera_gui(player, caption, position, surface)
    if player.gui.center[locate_player_frame_name] then
        player.gui.center[locate_player_frame_name].destroy()
        remove_player_data(player)
        return
    end

    local target_player = game.players[caption]

    if validate_player(target_player) then
        local player_data = create_player_data(player)
        player_data.target_player = target_player
    else
        remove_player_data(player)
        player.print('Please type a name of a player who is connected.', Color.warning)
        return
    end

    local frame = player.gui.center[locate_player_frame_name]
    if not validate_frame(frame) then
        frame = player.gui.center.add({type = 'frame', name = locate_player_frame_name, caption = caption})
    end

    surface = tonumber(surface)

    if frame[player_frame_name] and frame[player_frame_name].valid then
        frame[player_frame_name].destroy()
    end

    local camera =
        frame.add(
        {
            type = 'camera',
            name = player_frame_name,
            position = position,
            zoom = 0.4,
            surface_index = surface
        }
    )
    frame.style.padding = 8
    camera.style.width = math.min(740, math.floor(player.display_resolution.width / player.display_scale) - 64)
    camera.style.height = math.min(580, math.floor(player.display_resolution.height / player.display_scale) - 120)
    local player_data = create_player_data(player)
    player_data.camera_frame = camera
end

commands.add_command(
    'where',
    'Locates a player',
    function(cmd)
        local player = game.player

        if validate_player(player) then
            if not cmd.parameter then
                return
            end
            local target_player = game.players[cmd.parameter]

            if validate_player(target_player) then
                local player_data = create_player_data(player)
                player_data.target_player = target_player
                create_mini_camera_gui(player, target_player.name, target_player.physical_position, target_player.physical_surface.index)
            else
                remove_player_data(player)
                player.print('Please type a name of a player who is connected.', Color.warning)
            end
        else
            return
        end
    end
)

-- 2-tick 高频轮询：相机跟随目标物理位置/表面；任一侧失效或相机框销毁即清数据出轮询
local function on_nth_tick()
    for player_index, data in pairs(this.players) do
        if data and data.target_player and data.target_player.valid then
            local target_player = data.target_player
            local camera_frame = data.camera_frame
            local player = game.get_player(player_index)

            if not (validate_player(player) and validate_player(target_player)) then
                remove_player_data(player)
                goto continue
            end

            if not validate_frame(camera_frame) then
                remove_player_data(player)
                goto continue
            end

            camera_frame.position = target_player.physical_position
            camera_frame.surface_index = target_player.physical_surface.index

            ::continue::
        end
    end
end

Gui.on_click(
    locate_player_frame_name,
    function(event)
        remove_camera_frame(event.player)
    end
)

Gui.on_click(
    player_frame_name,
    function(event)
        remove_camera_frame(event.player)
    end
)

Public.create_mini_camera_gui = create_mini_camera_gui
Public.remove_camera_frame = remove_camera_frame

Event.on_nth_tick(2, on_nth_tick)

return Public
