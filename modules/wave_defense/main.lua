-- 三个延时回调的编号写入存档。先按原顺序装载依赖，再装配不登记事件的执行模块。
local Event = require 'utils.event'
require 'maps.amap.biter_class'
require 'maps.amap.enemy_arty'
require 'modules.wave_defense.biter_rolls'
local ThreatEvent = require 'modules.wave_defense.threat_events'
local update_gui = require 'modules.wave_defense.gui'
require 'modules.wave_defense.threat_values'
local WD = require 'modules.wave_defense.table'
require 'utils.alert'
require 'maps.amap.diff'
require 'maps.amap.table'
require 'maps.amap.world.framework'
require 'maps.amap.functions'
local Token = require 'utils.token'
require 'utils.task'
local Progression = require 'modules.wave_defense.progression'
local Routes = require 'modules.wave_defense.routes'
local Squads = require 'modules.wave_defense.squads'
local Missions = require 'modules.wave_defense.missions'

local delayed_squad_token =
    Token.register(
    function(data)
        local surface = game.surfaces[data.surface_index]
        if not (surface and surface.valid) then
            return
        end
        Squads.spawn_delayed(surface, data)
    end
)

local cleanup_mission_task = Token.register(function(data)
    local group = data.group

    if group and group.valid then
        for _, member in pairs(group.members) do
            if member.valid then
                member.destroy()
            end
        end

        group.destroy()
    else
        game.print('队伍不存在或已被销毁')
    end
end)

local kill_forces = Token.register(function(data)
    for _, v in pairs(data) do
        if v and v.valid then
            v.destroy()
        end
    end
end)

local function on_tick()
    local tick = game.tick
    local game_lost = WD.get('game_lost')

    -- 原顺序下，判负当刻仍刷新界面、选目标并尝试出兵。
    if tick % 60 == 0 then
        local snapshot
        for _, player in pairs(game.connected_players) do
            snapshot = snapshot or {}
            update_gui(player, snapshot)
        end
        Squads.select_target()
        Squads.dispatch(delayed_squad_token)
    end
    if game_lost then return end

    if tick > WD.get('next_wave') then Progression.advance() end
    if tick % 90 == 0 then Progression.evolve() end
    if tick % 120 == 0 then Routes.check_positions() end
    if tick % 150 == 0 then ThreatEvent.build_nest() end
    if tick % 180 == 0 then ThreatEvent.build_worm() end
    if tick % 1800 == 0 then
        Missions.send_allies(kill_forces)
        Progression.reconcile(tick)
    end
    if tick % 18000 == 0 then Missions.clean() end
end

Event.on_nth_tick(30, on_tick)
local on_ai_command_completed = Missions.on_ai_command_completed
Event.add(defines.events.on_ai_command_completed, on_ai_command_completed)

return {}
