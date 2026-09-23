-- control.lua
-- 场景入口
--
-- 原则：
--   1. 本文件是唯一可含事件 filters 的文件
--   2. 可开关模块通过 config.lua 决定是否加载（替代注释开关）
--   3. 核心基础设施（utils/chatbot/commands）始终启用

-- 生命周期与调试开关
require 'utils.data_stages'
_LIFECYCLE = _STAGE.control -- Control stage
_DEBUG = false
_DUMP_ENV = false

-- 核心基础设施：事件系统、闭包持久化、全局持久化、服务器通信、通用工具
require 'utils.event_core'
require 'utils.token'
require 'utils.global'
require 'utils.server'
require 'utils.server_commands'
require 'utils.utils'
require 'utils.table'
require 'utils.freeplay'

-- 数据存储：UPS监控、玩家颜色、在线会话、监禁、快捷栏、入服消息、玩家标签
require 'utils.datastore.server_ups'
require 'utils.datastore.color_data'
require 'utils.datastore.session_data'
require 'utils.datastore.jail_data'
require 'utils.datastore.quickbar_data'
require 'utils.datastore.message_on_join_data'
require 'utils.datastore.player_tag_data'

-- 调试工具：性能分析器（/profile）、调试基础设施、调试面板（/debug，仅admin）
require 'utils.profiler'
require 'utils.debug'
require 'utils.event'
require 'utils.debug.command'

-- 聊天机器人：/trust /untrust 命令、关键词自动回复、admin 命令广播
require 'chatbot'
-- 玩家命令聚合：commands.misc + commands.where
require 'commands'

-- config.lua 加载
local config = require 'config'

-- =============================================================================
-- 功能模块（modules/）
-- =============================================================================
if config.modules.floaty_chat.enabled then
    require 'modules.floaty_chat'
end
if config.modules.show_inventory.enabled then
    require 'modules.show_inventory'
end

-- =============================================================================
-- 面板（comfy_panel/）
-- =============================================================================
if config.panel.main.enabled then
    require 'comfy_panel.main'
end
if config.panel.player_list.enabled then
    require 'comfy_panel.player_list'
end
if config.panel.admin.enabled then
    require 'comfy_panel.admin'
end
if config.panel.group.enabled then
    require 'comfy_panel.group'
end
if config.panel.poll.enabled then
    require 'comfy_panel.poll'
end
if config.panel.score.enabled then
    require 'comfy_panel.score'
end
if config.panel.config.enabled then
    require 'comfy_panel.config'
end

if config.modules.autostash.enabled then
    require 'modules.autostash'
end

-- =============================================================================
-- 地图系统（maps/）——同一时间只启用一个地图
-- =============================================================================
if config.map.amap_main.enabled then
    require 'maps.amap.main'
end
if config.map.amap_tank.enabled then
    require 'maps.amap.tank'
end

-- =============================================================================
-- 更多模块（RPG，需在地图后加载）
-- =============================================================================
if config.modules.rpg.enabled then
    require 'modules.rpg.main'
end

-- =============================================================================
-- 顶栏按钮顺序（必须在所有按钮模块之后加载，否则玩家加入时按钮未创建完、
-- 重排会漏掉，按钮从末尾闪现到正确位置）
-- =============================================================================
if config.gui.top_button_order.enabled then
    require 'utils.top_button_order'
end


-- =============================================================================
-- QA headless 自检钩子（默认关闭；qa/Run-TankHeadlessCase.ps1 经 config 变体启用）
-- =============================================================================
if config.debug.instance_selfcheck and config.debug.instance_selfcheck.enabled then
    require 'qa.instance_selfcheck'
end
if config.debug.bug4_hppool_selfcheck and config.debug.bug4_hppool_selfcheck.enabled then
    require 'qa.bug4_hppool_selfcheck'
end
if config.debug.mining_red_tag_selfcheck and config.debug.mining_red_tag_selfcheck.enabled then
    require 'qa.mining_red_tag_selfcheck'
end
if config.debug.d6_panel_selfcheck and config.debug.d6_panel_selfcheck.enabled then
    require 'qa.d6_panel_selfcheck'
end

if _DUMP_ENV then
    require 'utils.dump_env'
end

-- =============================================================================
-- DSC-F3（消 DSC-V2A 红牌 1）：全库加载序最后一发 Token.register 的落点 —— 本文件是 require 的根，
-- 所以本行之后不可能再有别的注册 ⇒ 这一发拿到的号比存量用过的任何号都大。
-- 为什么要有这一格：Token.register 返回的整数＝本 VM 加载顺序的纯函数（utils/token.lua:5/18-20，
-- 无持久化无恢复），而该整数被当数据写进存档（utils/task.lua:110-116 ⇒ storage.callbacks.func_token）。
-- 新注册插在加载序中间 ⇒ 其后所有号 +1 ⇒ 存量在途待办解到"前一个函数"上（DSC-V2A §1.2）。
-- 上面 qa.*／utils.dump_env 两段在本配置下不加载、且实测其文件内零 Token.register ⇒ 不影响"最后一发"。
-- 执行体留在归属模块：maps/amap/tianfu_time_skill.lua 末 Public.arm_exec_handler；
-- 号写回该模块的 Public.arm_exec_token 给它自己的调用点读（本文件不揣业务逻辑）。
-- 不写任何旧档迁移/清洗/重映射（⛔ 铁律）。
-- =============================================================================
if config.map.amap_main.enabled then
    local Token = require 'utils.token'
    local TianfuTimeSkill = require 'maps.amap.tianfu_time_skill'
    TianfuTimeSkill.arm_exec_token = Token.register(TianfuTimeSkill.arm_exec_handler)
end
