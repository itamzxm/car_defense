-- 调试工具（默认关）：把整个 _ENV dump 进 env_dump.lua，供 desync 报告比对参考机/复现机的加载环境。
-- 加载位置：control.lua 仅在 _DUMP_ENV=true 时 require（control.lua:123）——平时不加载、零开销。
-- 危险面：启用后任一玩家 join 即 game.tick_paused=true 暂停游戏并写文件，需 /c game.tick_paused=false 手动恢复。

-- A small debugging tool that writes the contents of _ENV to a file when the game loads.
-- Useful for ensuring you get the same information when loading
-- the reference and desync levels in desync reports.
-- dependencies
local table = require 'utils.table'
local Event = require 'utils.event'

-- localized functions
local inspect = table.inspect

-- local constants
local filename = 'env_dump.lua'

-- Removes metatables and the package table
local filter = function(item, path)
    if path[#path] ~= inspect.METATABLE and item ~= 'package' then
        return item
    end
end

local function player_joined(event)
    game.tick_paused = true
    local dump_string = inspect(_ENV, {process = filter})
    if dump_string then
        local s = string.format('tick on join: %s\n%s', event.tick, dump_string)
        game.write_file(filename, s)
        game.print('_ENV dumped into ' .. filename)
    else
        game.print('_ENV not dumped, dump_string was nil')
    end
    game.print('Game is paused. Use /c game.tick_paused = false to resume play')
end

Event.add(defines.events.on_player_joined_game, player_joined)
