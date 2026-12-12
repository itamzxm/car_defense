-- maps/amap/instance/modules/stack.lua
-- 叠叠乐玩法模块（Stack Tower）
--
-- 顶部方块每 5 tick 移动一次。落下后只保留与前一层重叠的部分，无重叠则失败。
-- 【模块档案】
--   职责：副本玩法「叠叠乐」——移动方块对齐落下，错位切边，叠到目标层数即胜
--   被谁 require：仅 maps/amap/dungeon.lua 裸 require（require 本身即注册动作，返回值无人引用）
--   Public 暴露面：return M＝玩法 def（M.type='stack'＋difficulty_settings＋钩子函数），加载期 Instance.register(M.type, M) 注册进框架注册表；无对外函数；文件尾另暴露测试全局 _STACK_TEST（供 RCON /c 直调内部纯逻辑，生产无副作用）
--   框架钩子：on_surface_init / on_enter / on_exit / on_fast_tick / check_victory / on_gui_click（on_fast_tick＝框架每 5 tick 快档）
--   状态存放：per-player 私有态全在 data.module_data（框架副本数据 WPT.get().dungeons[player_index] 链路，随 Global.register 落存盘）

local Instance = require 'maps.amap.instance.instance'
local Token = require 'utils.token'

local Puzzle = Instance.puzzle_gui
local M = Instance.new_module('stack', 'item/stone-brick')
M.time_limit_default = 8 * 60 * 60

--==============================================================================
-- 难度设置
--==============================================================================

M.difficulty_settings = Instance.standard_difficulties({
    easy = {
        target = 10,                     -- 10 层
    },
    normal = {
        target = 15,
    },
    hard = {
        target = 25,
    }
}, {
    speed = 1,  -- 每 on_fast_tick 走 1 格（全难度统一）
    tower_width = 10,  -- 塔初始满宽（全难度统一）
    time_limit = 8 * 60 * 60,
    reward_multiplier = 1.0,
})

--==============================================================================
-- GUI 元素名常量
--==============================================================================

local GUI_FRAME     = 'dungeon_module_stack_main_frame'
local GUI_STATUS    = 'dungeon_module_stack_status'
local GUI_TOWER     = 'dungeon_module_stack_tower'  -- table，每行一个横条
local GUI_DROP_BTN  = 'dungeon_module_stack_drop_btn'
local LAYER_PREFIX  = 'dungeon_module_stack_layer_'

--==============================================================================
-- 视觉参数
--==============================================================================

-- 塔用「格子列」表示，每层一个 row，每行用 button 表现该层的宽度与偏移
-- 塔宽（满宽）固定 20 格，宽度变窄时用空 button 占位

local TOWER_MAX_WIDTH = 20  -- 满宽
local CELL_SIZE = 24        -- 每格 24px

-- 层配色（按层数循环）
local LAYER_COLOR = {
    {0.95, 0.40, 0.40},
    {0.95, 0.65, 0.30},
    {0.95, 0.90, 0.30},
    {0.50, 0.90, 0.40},
    {0.40, 0.80, 0.95},
    {0.60, 0.50, 0.95},
    {0.90, 0.50, 0.85},
}

--==============================================================================
-- 辅助函数
--==============================================================================

local function layer_color(layer_idx)
    return LAYER_COLOR[((layer_idx - 1) % #LAYER_COLOR) + 1]
end

--==============================================================================
-- GUI 创建 / 刷新
--==============================================================================

local function create_main_gui(player, data)
    local screen = player.gui.screen
    if screen[GUI_FRAME] then screen[GUI_FRAME].destroy() end
    local md = data.module_data

    local frame = Puzzle.frame(screen, GUI_FRAME, {'amap.stack_main_caption', {'amap.' .. md.difficulty_label_key}})
    frame.style.minimal_width = TOWER_MAX_WIDTH * CELL_SIZE + 40

    -- 状态
    Puzzle.add_status(frame, GUI_STATUS)

    -- 塔视图（每层一行；行 1 在底部，行 N 在顶部，GUI 从上往下显示要倒序）
    local tower = frame.add({
        type = 'table',
        name = GUI_TOWER,
        column_count = 1
    })
    Puzzle.grid_spacing(tower, 0, 1, 4)

    -- 落下按钮
    local drop_btn = frame.add({
        type = 'button',
        name = GUI_DROP_BTN,
        caption = {'amap.stack_drop'},
        tags = {stack_drop = true},
        mouse_button_filter = {'left'}
    })
    drop_btn.style.minimal_width = 120
    drop_btn.style.minimal_height = 36
    drop_btn.style.font = 'heading-2'
    drop_btn.style.font_color = {0, 0, 0}
    drop_btn.style.top_padding = 4

    -- 提示
    Puzzle.add_hint(frame, {'amap.stack_hint'}, TOWER_MAX_WIDTH * CELL_SIZE + 40)
end

-- 刷新塔视图：从顶层（移动块）到底座逐行显示
-- md.layers = list of {width, offset}，索引 1 = 底座，索引 N = 最顶层
-- md.moving = {width, pos}（pos = 左边界格坐标，0..TOWER_MAX_WIDTH-width）
local function draw_row(tower, layer, level, moving)
    local row = tower.add({type = 'table', column_count = TOWER_MAX_WIDTH})
    row.style.horizontal_spacing = 0
    row.style.vertical_spacing = 0
    local prefix = LAYER_PREFIX .. (moving and 'moving' or level) .. '_'
    for i = 0, TOWER_MAX_WIDTH - 1 do
        local btn = row.add({
            type = 'button', name = prefix .. i, caption = '', mouse_button_filter = {'left'}
        })
        Puzzle.cell_size(btn, CELL_SIZE, CELL_SIZE)
        local style = btn.style
        style.top_padding = 0
        style.bottom_padding = 0
        style.left_padding = 0
        style.right_padding = 0
        local start
        if moving then start = layer.pos else start = layer.offset end
        if i >= start and i < start + layer.width then
            if moving then style.font_color = {1, 1, 1} end
            btn.caption = '■'
            style.font_color = layer_color(level)
        else
            btn.caption = ''
        end
    end
end

local function refresh_gui(player, data)
    local screen = player.gui.screen
    local frame = screen[GUI_FRAME]
    if not frame or not frame.valid then return end
    local md = data.module_data

    -- 状态
    local status = frame[GUI_STATUS]
    if status and status.valid then
        local cur_w = md.moving and md.moving.width or 0
        status.caption = {'amap.stack_status', #md.layers, md.target, cur_w}
    end

    -- 重建塔视图（先销毁旧的）
    local tower = frame[GUI_TOWER]
    if tower and tower.valid then tower.destroy() end

    tower = frame.add({
        type = 'table',
        name = GUI_TOWER,
        column_count = 1
    })
    Puzzle.grid_spacing(tower, 0, 1, 4)

    if md.moving then draw_row(tower, md.moving, #md.layers + 1, true) end
    for i = #md.layers, 1, -1 do
        draw_row(tower, md.layers[i], i, false)
    end
end

--==============================================================================
-- 钩子实现
--==============================================================================

local function delayed_exit(params)
    Puzzle.exit_player(params)
end
local delayed_exit_token = Token.register(delayed_exit)

function M.on_surface_init(surface, player, data, difficulty)
    local diff = M.difficulty_settings[difficulty] or M.difficulty_settings.easy
    local tw = diff.tower_width

    -- 底座：留出移动空间，不铺满（否则首块移动块无移动范围）
    -- 底座宽度 = 满宽 - 4，居中放置
    local base_w = tw - 4
    local base_offset = 2  -- 居中：偏移 = (tw - base_w) / 2 = 2
    local base = {width = base_w, offset = base_offset}

    -- 移动块：与底座同宽，从左侧开始
    local moving = {width = base_w, pos = 0, dir = 1}

    data.module_data = {
        target = diff.target,
        speed = diff.speed,
        tower_width = tw,
        layers = {base},      -- 索引 1 = 底座
        moving = moving,
        moving_active = true,
        reward_base = diff.reward_multiplier,
        result = nil,
        difficulty_label_key = diff.display_name_key,
    }
    data.time_limit = diff.time_limit or M.time_limit_default

    Instance.build_puzzle_room(surface, player)
end

M.on_enter = Puzzle.enter_target(create_main_gui, refresh_gui, 'amap.stack_enter')

function M.on_exit(player, data, reason)
    Puzzle.close(player, GUI_FRAME)
    local md = data.module_data
    if md then
        md.moving_active = false
    end
end

-- 框架每 5 tick 调用 on_fast_tick，驱动顶部方块左右往复移动。
-- （on_tick 60 tick=1s 太慢，改用 on_fast_tick 让方块移动更流畅）
function M.on_fast_tick(player, data)
    local md = data.module_data
    if not md then return end
    if md.result then return end
    if not md.moving_active then return end
    if not md.moving then return end

    local mv = md.moving
    local max_pos = md.tower_width - mv.width
    if max_pos < 0 then max_pos = 0 end

    -- 按 speed 移动
    for _ = 1, md.speed do
        mv.pos = mv.pos + mv.dir
        if mv.pos >= max_pos then
            mv.pos = max_pos
            mv.dir = -1
        elseif mv.pos <= 0 then
            mv.pos = 0
            mv.dir = 1
        end
    end

    refresh_gui(player, data)
end

M.check_victory = Puzzle.check_result

function M.on_gui_click(player, event)
    local element, data, md = Puzzle.click(player, event)
    if not md then return end
    if md.result then return end

    local tags = element.tags or {}
    local name = element.name

    -- 只响应「落下」按钮
    if not tags.stack_drop and name ~= GUI_DROP_BTN then return end

    if not md.moving or not md.moving_active then return end

    -- 取下层（最顶已落下层）
    local lower = md.layers[#md.layers]
    local mv = md.moving

    -- 计算重叠区间
    local l_left = lower.offset
    local l_right = lower.offset + lower.width  -- exclusive
    local m_left = mv.pos
    local m_right = mv.pos + mv.width           -- exclusive

    local ov_left = math.max(l_left, m_left)
    local ov_right = math.min(l_right, m_right)
    local ov_width = ov_right - ov_left

    if ov_width <= 0 then
        -- 完全无重叠 → 失败
        md.moving_active = false
        md.moving = nil
        Puzzle.finish(player, md, delayed_exit_token, 'defeat', {'amap.stack_lose'})
        return
    end

    -- 新层落下
    md.layers[#md.layers + 1] = {width = ov_width, offset = ov_left}

    -- 判定胜利
    if #md.layers >= md.target then
        md.moving_active = false
        md.moving = nil
        Puzzle.finish(player, md, delayed_exit_token, 'victory', {'amap.stack_win', #md.layers})
        return
    end

    -- 准备下一块移动块（与刚落下的新层同宽，从最左开始）
    md.moving = {width = ov_width, pos = 0, dir = 1}
    refresh_gui(player, data)
end

--==============================================================================
-- 注册到框架
--==============================================================================

Instance.register(M.type, M)

--==============================================================================
-- 测试用内部 API 暴露
--==============================================================================

_STACK_TEST = {
    TOWER_MAX_WIDTH = TOWER_MAX_WIDTH,
    LAYER_COLOR = LAYER_COLOR,
    layer_color = layer_color,
    difficulty_settings = M.difficulty_settings,
}

return M
