-- 命令装配入口：仅按序拉起 commands.misc（杂项管理员命令）与 commands.where（定位/迷你相机）。
-- 加载位置：control.lua require 本文件。misc 依赖 player_modifiers（存档敏感面）；
-- where 自带 Event.on_nth_tick(2) 高频相机轮询。
require 'commands.misc'
require 'commands.where'
