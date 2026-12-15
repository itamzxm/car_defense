-- maps/amap/instance/modules/merge2048.lua
-- 2048 数字合成玩法模块
--
-- 玩法类型：merge2048
-- 玩法说明：经典 2048 的 Factorio GUI 适配版（休闲拼合）
--   - 由于异星工厂地形不擅长表达数字，本玩法完全用 GUI 面板实现
--   - 玩家进入副本后看到一个小房间（草地+石墙围）和一块全屏 2048 主面板
--   - 点屏幕上的方向键（↑↓←→）滑动全部瓦片，相同数字合并翻倍
--   - 每次有效移动后随机生成一个新瓦片（90% 为 2，10% 为 4）
--   - 凑出目标瓦片即胜利；棋盘锁死（无空格且四向均无可合并相邻对）即失败
--
-- 难度分级（仅目标瓦片不同，时间统一 20 分钟，奖励系数统一 1.0）：
--   easy   - 目标 512
--   normal - 目标 1024
--   hard   - 目标 2048
--
-- 钩子实现：
--   on_surface_init - 生成草地小房间 + 外围石墙 + 初始化 4x4 棋盘（放 2 个初始瓦片）
--   on_enter        - 隐藏框架金币 label + 创建 2048 主 GUI + 提示玩法
--   on_exit         - 销毁 2048 主 GUI
--   on_tick         - 静态游戏，无需操作（保留空实现以备扩展）
--   check_victory   - 返回 md.result（终局由 on_gui_click 经延迟退出设置）
--   on_gui_click    - 方向键点击 → 移动 → 生成 → 刷新 → 判定胜负
-- 【模块档案】
--   职责：副本玩法「2048」——方向键滑动合并瓦片，凑出目标数字即胜，锁死即败
--   被谁 require：仅 maps/amap/dungeon.lua 裸 require（require 本身即注册动作，返回值无人引用）
--   Public 暴露面：return M＝玩法 def（M.type='merge2048'＋difficulty_settings＋钩子函数），加载期 Instance.register(M.type, M) 注册进框架注册表；无对外函数；文件尾另暴露测试全局 _MERGE2048_TEST（供 RCON /c 直调内部纯逻辑，生产无副作用）
--   框架钩子：on_surface_init / on_enter / on_exit / on_tick / check_victory / on_gui_click（由 instance.lua 定时与事件统一分发）
--   状态存放：per-player 私有态全在 data.module_data（框架副本数据 WPT.get().dungeons[player_index] 链路，随 Global.register 落存盘）

local Instance = require 'maps.amap.instance.instance'
local Token = require 'utils.token'

local Puzzle = Instance.puzzle_gui
local M = Instance.new_module('merge2048', 'item/electronic-circuit')

-- 三档统一时间：20 分钟（tick）
local TIME_LIMIT = 20 * 60 * 60
M.time_limit_default = TIME_LIMIT

--==============================================================================
-- 难度设置
-- 仅目标瓦片不同；时间统一 20 分钟；奖励系数固定 1.0（不再做其他难度区分）
--==============================================================================

M.difficulty_settings = Instance.standard_difficulties({
    easy = {
        target = 512,
    },
    normal = {
        target = 1024,
    },
    hard = {
        target = 2048,
    },
}, {
    reward_multiplier = 1.0,
    time_limit = TIME_LIMIT,
})

--==============================================================================
-- GUI 元素名常量（前缀 dungeon_module_ 防冲突，符合框架约定）
--==============================================================================

local SIZE = 4
local GUI_FRAME = 'dungeon_module_merge2048_main_frame'
local GUI_STATUS = 'dungeon_module_merge2048_status'
local GUI_GRID  = 'dungeon_module_merge2048_grid'
local CELL_PREFIX = 'dungeon_module_merge2048_cell_'
local DIR_PREFIX  = 'dungeon_module_merge2048_dir_'

--==============================================================================
-- 辅助函数：瓦片配色（单元格为纯黑背景，亮色数字保证高对比可读）
--==============================================================================

-- 瓦片数字配色：单元格已改为**纯黑背景**（见 create_main_gui 的 frame + background_color），
-- 故数字用**高亮度**色，黑底+亮字对比拉满。亮度足够时非粗体也清晰；字体用 heading-1(18px 粗体)再补一层。
-- 空格返回 nil（label caption 为空，黑底即空格外观）。
local function cell_color(v)
    if v == 0 then return nil end
    if v <= 2 then return {1.00, 1.00, 1.00} end   -- 白
    if v <= 4 then return {1.00, 0.92, 0.30} end   -- 亮黄
    if v <= 8 then return {1.00, 0.60, 0.10} end   -- 亮橙
    if v <= 16 then return {1.00, 0.40, 0.35} end  -- 亮红
    if v <= 32 then return {1.00, 0.45, 0.85} end  -- 亮粉
    if v <= 64 then return {0.75, 0.55, 1.00} end  -- 亮紫
    if v <= 128 then return {0.50, 0.75, 1.00} end -- 亮蓝
    if v <= 256 then return {0.35, 0.90, 1.00} end -- 亮青
    if v <= 512 then return {0.45, 1.00, 0.55} end -- 亮绿
    if v <= 1024 then return {0.80, 1.00, 0.35} end-- 亮黄绿
    if v <= 2048 then return {1.00, 0.85, 0.20} end-- 亮金
    return {1.00, 1.00, 1.00}
end


local function merge_packed(values, count)
    local i, written, score = 1, 0, 0
    while i <= count do
        local value = values[i]
        if i < count and value == values[i + 1] then
            value = value * 2
            score = score + value
            i = i + 2
        else
            i = i + 1
        end
        written = written + 1
        values[written] = value
    end
    for j = written + 1, SIZE do values[j] = 0 end
    return score, written
end

-- Retain the pure line API, including its existing input reads.
local function slide_line(line)
    local values = {}
    for i = 1, SIZE do
        if line[i] > 0 then values[#values + 1] = line[i] end
    end
    local score = merge_packed(values, #values)
    return values, score
end

local function serialize(g)
    local s = ''
    for r = 1, SIZE do
        for c = 1, SIZE do
            s = s .. ':' .. g[r][c]
        end
    end
    return s
end

local function is_plain_board(md, g)
    if getmetatable(md) ~= nil or type(md.score) ~= 'number' or type(g) ~= 'table' or getmetatable(g) ~= nil then return false end
    for r = 1, SIZE do
        local row = g[r]
        if type(row) ~= 'table' or getmetatable(row) ~= nil then return false end
        for other = 1, r - 1 do
            if row == g[other] then return false end
        end
        for c = 1, SIZE do
            local n = row[c]
            if type(n) ~= 'number' or not (n >= 0 and n < math.huge) or (n == 0 and 1 / n < 0) then
                return false
            end
        end
    end
    return true
end

-- A plain line changes iff a tile crosses an empty cell or two tiles merge.
-- Nonstandard boards retain the old preflight and final string comparison.
local function apply_move(md, dir)
    local g = md.grid
    local plain = is_plain_board(md, g)
    local before = not plain and serialize(g)
    local vertical = dir == 'up' or dir == 'down'
    if not vertical and dir ~= 'left' and dir ~= 'right' then return false end
    local reverse = dir == 'right' or dir == 'down'
    local step = reverse and -1 or 1
    local start = reverse and SIZE or 1
    local scratch = {}
    local line = not plain and {}
    local changed = false

    for axis = 1, SIZE do
        local count = 0
        local cell = start
        for i = 1, SIZE do
            local row, col = vertical and cell or axis, vertical and axis or cell
            local value = g[row][col]
            if plain then
                if value > 0 then
                    count = count + 1
                    scratch[count] = value
                    changed = changed or count ~= i
                end
            else
                line[i] = value
            end
            cell = cell + step
        end
        if not plain then
            for i = 1, SIZE do
                local value = line[i]
                if value > 0 then
                    count = count + 1
                    scratch[count] = value
                end
            end
        end
        local score, remaining = merge_packed(scratch, count)
        changed = changed or remaining ~= count
        cell = start
        for i = 1, SIZE do
            local row, col = vertical and cell or axis, vertical and axis or cell
            g[row][col] = scratch[i]
            cell = cell + step
        end
        md.score = md.score + score
    end
    if not plain then changed = serialize(g) ~= before end
    if changed then md.moves = md.moves + 1 end
    return changed
end

-- 随机空格生成新瓦片：90% 为 2，10% 为 4
local function spawn_tile(md)
    local empties = {}
    for r = 1, SIZE do
        for c = 1, SIZE do
            if md.grid[r][c] == 0 then empties[#empties + 1] = {r, c} end
        end
    end
    if #empties == 0 then return end
    local cell = empties[math.random(#empties)]
    md.grid[cell[1]][cell[2]] = math.random() < 0.9 and 2 or 4
end

-- 是否还有可行移动
local function has_moves(md)
    local g = md.grid
    for r = 1, SIZE do
        for c = 1, SIZE do
            if g[r][c] == 0 then return true end
            if c < SIZE and g[r][c] == g[r][c + 1] then return true end
            if r < SIZE and g[r][c] == g[r + 1][c] then return true end
        end
    end
    return false
end

-- 是否胜利（出现 >= 目标瓦片）
local function is_win(md)
    local g = md.grid
    for r = 1, SIZE do
        for c = 1, SIZE do
            if g[r][c] >= md.target then return true end
        end
    end
    return false
end

-- 当前最高瓦片（用于展示）
local function best_tile(md)
    local b = 0
    for r = 1, SIZE do
        for c = 1, SIZE do
            if md.grid[r][c] > b then b = md.grid[r][c] end
        end
    end
    return b
end

--==============================================================================
-- GUI 创建 / 刷新
--==============================================================================

local function create_main_gui(player, data)
    local screen = player.gui.screen
    if screen[GUI_FRAME] then screen[GUI_FRAME].destroy() end
    local md = data.module_data

    local frame = Puzzle.frame(screen, GUI_FRAME, {'amap.merge2048_main_caption', {'amap.' .. md.difficulty_label_key}})
    frame.style.minimal_width = SIZE * 100 + 60

    Puzzle.add_status(frame, GUI_STATUS)

    local grid_table = frame.add({
        type = 'table',
        name = GUI_GRID,
        column_count = SIZE
    })
    Puzzle.grid_spacing(grid_table, 6, 6, 6)

    local cell_size = 72
    for r = 1, SIZE do
        for c = 1, SIZE do
            local v = md.grid[r][c]
            -- 单元格用 frame：frame 支持 background_color 设纯黑底（button 只能浅色皮肤、无法改背景）。
            -- 数字用亮色 label 居中置于黑底之上，对比最强；frame 自带边框即格子线。
            -- 不加 merge2048_dir tag，点击无效（on_gui_click 仅处理方向键）。
            local cell = grid_table.add({
                type = 'frame',
                name = CELL_PREFIX .. r .. '_' .. c,
                direction = 'vertical'
            })
            Puzzle.cell_size(cell, cell_size, cell_size)
            -- frame 默认即为深色底（来自 graphical_set，非 background_color）。
            -- background_color 在本版本仅 textbox/graph 样式可设，frame 不设此属性会抛错；
            -- 故用 pcall 探试：设得上=纯黑，设不上=保持默认深色（仍满足黑底亮字高对比），绝不因样式差异崩 GUI。
            pcall(function() cell.style.background_color = {0, 0, 0, 1} end)
            cell.style.horizontal_align = 'center'
            cell.style.vertical_align = 'center'
            cell.style.left_padding = 0
            cell.style.right_padding = 0
            cell.style.top_padding = 0
            cell.style.bottom_padding = 0

            local num = cell.add({
                type = 'label',
                name = CELL_PREFIX .. r .. '_' .. c .. '_num',
                caption = v == 0 and '' or tostring(v)
            })
            num.style.font = 'heading-1'   -- 粗体(18px)，黑底亮字足够清晰
            num.style.font_color = cell_color(v) or {1, 1, 1}
            num.style.horizontal_align = 'center'
            num.style.vertical_align = 'center'
        end
    end

    -- 方向控制 D-pad（Factorio GUI 无法捕获方向键，用屏幕按钮触发）
    local pad = frame.add({type = 'flow', direction = 'vertical'})
    pad.style.horizontal_align = 'center'
    pad.style.top_padding = 6

    local function dir_btn(name, caption, dir)
        local b = pad.add({
            type = 'button',
            name = name,
            caption = caption,
            tags = {merge2048_dir = dir},
            mouse_button_filter = {'left'}
        })
        b.style.minimal_width = 90
        b.style.minimal_height = 48
        b.style.font = 'heading-1'
        return b
    end

    dir_btn(DIR_PREFIX .. 'up', '↑', 'up')
    local mid = pad.add({type = 'flow', direction = 'horizontal'})
    mid.style.horizontal_align = 'center'
    -- 临时挂到 mid 上：复用 dir_btn 会加到 pad，故直接建
    local left = mid.add({type = 'button', name = DIR_PREFIX .. 'left', caption = '←',
                          tags = {merge2048_dir = 'left'}, mouse_button_filter = {'left'}})
    left.style.minimal_width = 90; left.style.minimal_height = 48; left.style.font = 'heading-1'
    local right = mid.add({type = 'button', name = DIR_PREFIX .. 'right', caption = '→',
                           tags = {merge2048_dir = 'right'}, mouse_button_filter = {'left'}})
    right.style.minimal_width = 90; right.style.minimal_height = 48; right.style.font = 'heading-1'
    dir_btn(DIR_PREFIX .. 'down', '↓', 'down')

    Puzzle.add_hint(frame, {'amap.merge2048_hint'}, SIZE * 100 + 40)
end

local function refresh_gui(player, data)
    local screen = player.gui.screen
    local frame = screen[GUI_FRAME]
    if not frame or not frame.valid then return end
    local md = data.module_data

    local status = frame[GUI_STATUS]
    if status and status.valid then
        status.caption = {'amap.merge2048_status', best_tile(md), md.moves, md.target}
    end

    local grid_table = frame[GUI_GRID]
    if not grid_table or not grid_table.valid then return end
    for r = 1, SIZE do
        for c = 1, SIZE do
            local cell = grid_table[CELL_PREFIX .. r .. '_' .. c]
            if cell and cell.valid then
                local num = cell[CELL_PREFIX .. r .. '_' .. c .. '_num']
                if num and num.valid then
                    local v = md.grid[r][c]
                    num.caption = v == 0 and '' or tostring(v)
                    num.style.font_color = cell_color(v) or {1, 1, 1}
                end
            end
        end
    end
end

--==============================================================================
-- 钩子实现
--==============================================================================

-- surface 初始化：生成草地小房间 + 外围石墙 + 初始化 4x4 棋盘（2 个初始瓦片）
function M.on_surface_init(surface, player, data, difficulty)
    local diff = M.difficulty_settings[difficulty] or M.difficulty_settings.easy

    local grid = Puzzle.empty_grid(SIZE, SIZE)

    data.module_data = {
        grid = grid,
        target = diff.target,
        reward_base = diff.reward_multiplier,
        score = 0,
        moves = 0,
        result = nil,
        difficulty_label_key = diff.display_name_key,
    }
    data.time_limit = TIME_LIMIT

    -- 初始放 2 个瓦片
    spawn_tile(data.module_data)
    spawn_tile(data.module_data)

    Instance.build_puzzle_room(surface, player)
end

-- 进入副本：隐藏框架金币 label + 创建 2048 主 GUI + 提示玩法
Puzzle.bind_static(M, GUI_FRAME,
    Puzzle.enter_target(create_main_gui, refresh_gui, 'amap.merge2048_enter'))

-- 通关检测：终局由 on_gui_click 经延迟退出设置 md.result，这里返回它作兜底
M.check_victory = Puzzle.check_result

-- 延迟退出（避免在 GUI 事件 handler 内直接销毁 surface/character）
local function delayed_exit(params)
    Puzzle.exit_player(params)
end
local delayed_exit_token = Token.register(delayed_exit)

-- GUI 点击事件
function M.on_gui_click(player, event)
    local element, data, md = Puzzle.click(player, event)
    if not md then return end

    local tags = element.tags or {}
    if not tags.merge2048_dir then return end  -- 仅处理方向键
    if md.result then return end              -- 终局后忽略点击

    local dir = tags.merge2048_dir
    local moved = apply_move(md, dir)
    if not moved then return end              -- 无效移动（棋盘未变），忽略

    spawn_tile(md)
    refresh_gui(player, data)

    if is_win(md) then
        player.print({'amap.merge2048_win', best_tile(md)}, {r = 0, g = 1, b = 0})
        Puzzle.finish(player, md, delayed_exit_token, 'victory')
    elseif not has_moves(md) then
        player.print({'amap.merge2048_lose'}, {r = 1, g = 0, b = 0})
        Puzzle.finish(player, md, delayed_exit_token, 'defeat')
    end
end

--==============================================================================
-- 注册到框架
--==============================================================================

Instance.register(M.type, M)

--==============================================================================
-- 测试用内部 API 暴露
--==============================================================================
-- Factorio 运行时 (/c 命令) 禁止 require，但可以访问全局变量。
-- 这里把内部纯逻辑函数暴露为全局 _MERGE2048_TEST，供 RCON 测试调用，
-- 验证滑动合并 / 生成 / 胜负判定等纯逻辑是否正确（参考 副本添加说明.md §10）。
-- 生产环境无副作用（无人调用即不执行）。

_MERGE2048_TEST = {
    SIZE = SIZE,
    slide_line = slide_line,
    apply_move = apply_move,
    spawn_tile = spawn_tile,
    has_moves = has_moves,
    is_win = is_win,
    best_tile = best_tile,
    difficulty_settings = M.difficulty_settings,
}

return M
