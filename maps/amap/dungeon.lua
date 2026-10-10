-- maps/amap/dungeon.lua
-- 副本框架门面（facade）

-- 引入框架核心（require 触发 instance.lua 内的事件注册）
local Instance = require 'maps.amap.instance.instance'

-- 引入玩法模块（require 触发 Instance.register）
require 'maps.amap.instance.modules.coin_mine'
require 'maps.amap.instance.modules.minesweeper'
require 'maps.amap.instance.modules.sudoku'
require 'maps.amap.instance.modules.klotski'
require 'maps.amap.instance.modules.arena_survival'
require 'maps.amap.instance.modules.gold_digger'
require 'maps.amap.instance.modules.dodgeball'
require 'maps.amap.instance.modules.boss_hunt'
require 'maps.amap.instance.modules.rhythm'
require 'maps.amap.instance.modules.memory_corridor'
require 'maps.amap.instance.modules.mini_td'
require 'maps.amap.instance.modules.merge2048'
require 'maps.amap.instance.modules.watersort'
require 'maps.amap.instance.modules.strands'
require 'maps.amap.instance.modules.qiuheti'
require 'maps.amap.instance.modules.tendrops'
require 'maps.amap.instance.modules.suika'
require 'maps.amap.instance.modules.match3'
require 'maps.amap.instance.modules.stack'
require 'maps.amap.instance.modules.potato_survival'
require 'maps.amap.instance.modules.lounge'
require 'maps.amap.instance.modules.whack_a_mole'
require 'maps.amap.instance.modules.farm'

-- 引入内置奖励（require 触发 Rewards.register）
require 'maps.amap.instance.rewards.builtin'

local Public = {}


-- 进入副本
function Public.enter_dungeon(player, difficulty)
    return Instance.enter(player, 'coin_mine', difficulty)
end

-- 退出副本
function Public.exit_dungeon(player, reason)
    return Instance.exit(player, reason)
end

-- 显示难度选择 GUI
function Public.show_difficulty_selection_gui(player)
    return Instance.show_difficulty_selection_gui(player, 'coin_mine')
end

-- 获取玩家当前副本难度
function Public.get_difficulty(player_index)
    local data = Instance.get_data(player_index)
    return data.difficulty or "easy"
end

-- 获取难度设置表
function Public.get_difficulty_settings()
    local mod = Instance.get_module('coin_mine')
    return mod and mod.difficulty_settings or {}
end

return Public
