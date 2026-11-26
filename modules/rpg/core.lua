-- RPG 聚合入口：require 全部子模块并把它们挂回 rpg/table.lua 的 Public（explosive_bullet/functions/gui/
--   settings/spells/commands 六挂点），业务方 require 'modules.rpg.core' 即拿到全量 API。
-- 加载位置：tianfu 三件与 rpg/main require；本文件仅组装、无自身逻辑。
-- 危险面：require 顺序＝rpg 子模块的初始化顺序，全部经 table.lua 单例共享状态；新增子模块在此登记挂载。

local Public = require 'modules.rpg.table'

local Bullets = require 'modules.rpg.explosive_gun_bullets'
Public.explosive_bullet = Bullets

local Functions = require 'modules.rpg.functions'
Public.functions = Functions

local Gui = require 'modules.rpg.gui'
Public.gui = Gui

local Settings = require 'modules.rpg.settings'
Public.settings = Settings

local Spells = require 'modules.rpg.spells'
Public.spells = Spells

local Commands = require 'modules.rpg.commands'
Public.commands = Commands

return Public
