local Ui = require 'utils.gui_theme'
-- maps/amap/settle_screen.lua —— 局末结算屏（版式 D，2026-11-22 轮）
-- ---------------------------------------------------------------------------
-- 职责：车被拆（tank.lua game_over）时，给「输的那一刻在场的每个玩家」弹一屏只读结算：
--   顶部 本局战况（本局坚守 / 该世界历史最高 / 时长）
--   中部 团队表（每人本局成绩＋全员合计；单人局隐藏贡献%列）
--   下部 左「我的历史·该世界」／右「下一步」
--   底部「知道了」按钮；新局没有可挂的倒计时 ⇒ 60 秒自动关
--
-- 数据口径（只读 diff 账本，零端私有状态、零模块级可变局部量）：
--   * 开局基线 settle_base：reset_map 末尾给在线玩家记基线；中途加入者由 tank.lua 既有的
--     on_player_joined_game 补记（同一 diff 键，本文件不新增任何事件订阅）；
--   * 局末快照 settle_last：game_over 里抓，位置在 world_bonus 更新之后（系数含本局）、
--     map.world 换图之前（世界号仍是刚输的那个）；「该世界历史最高」旧值由调用方在
--     map_record 改写前取出传入；
--   * 本局值 = 局末值 − 基线值；本局金币 = max(0, floor(本局波数/100) − floor(基线该世界最高波/100))，
--     与 diff.settle_game_coin 同一口径（该函数一行未动）；
--   * 面板渲染只吃 settle_last（名次、累计值、商店花费都已在快照里算好），不再读计分板/金币账的实时值。
--
-- 多人确定性契约：本文件零事件订阅、零 Token.register、零 Task、零随机、零端身份分支；
--   列表定序＝本局击杀降序＋同名升序；聚合遍历只做与序无关的求和/计数。
-- 性能四格：①扳机＝game_over（每局一次）／reset_map 末尾（每局一次）／玩家加入（人手速）／
--   tank.lua 既有 60-tick 倒计时处理器里一次到期判定；②排名＝历史账本一次遍历、按在场人数二分阈值，纯表读写，
--   零 find_entities、零全图扫描；③每秒总代价＝一次 if＋一次 game.tick 比较；
--   ④无替代机制，纯展示层，未挂任何新轮询、未动经济/战斗/商店数值。
-- ---------------------------------------------------------------------------

local diff = require 'maps.amap.diff'
local WD = require 'modules.wave_defense.table'
local Score = require 'comfy_panel.score'
local ND = require 'maps.amap.game_coin_nodes'
local World = require 'maps.amap.world.framework'

local Public = {}

local FRAME_NAME = 'amap_settle_screen'
local CLOSE_BUTTON = 'amap_settle_close'
local AUTO_CLOSE_TICKS = 60 * 60   -- 60 秒（brief 口径 7：确认无新局倒计时可挂 ⇒ 兜底自动关）
local WAVES_PER_COIN = 100         -- 每满 100 波 1 枚：与 diff.settle_game_coin 同源的口径常量（只读）

local INK = {
    gold = Ui.active,
    brass = Ui.title,
    ink = Ui.text,
    steel = Ui.muted,
    mint = Ui.good,
    amber = Ui.active
}

-- ══ 读数（全部走既有账本，不新开统计通道）══════════════════════════════════

-- 计分板累计值（comfy_panel/score.lua 的 get_table()）。键＝玩家名，按 force 分表。
-- reset_tbl() 全库零调用 ⇒ 这四个数是跨局累计，本局增量只能靠基线相减。
local function read_totals(player)
    local entry = Score.get_table().score_table[player.force.name].players[player.name]
    return {
        kill = entry.killscore,
        build = entry.built_entities,
        mine = entry.mined_entities,
        death = entry.deaths
    }
end

-- 金币余额：账本只在有发放时建键（同 diff.settle_game_coin 的读法）
local function read_balance(map, name)
    return map.game_coin[name] or 0
end

-- 该玩家该世界已记录的最高波数（settle_game_coin 记的同一份账）
local function read_world_wave(map, name, world)
    local per_world = map.game_coin_waves[name]
    if not per_world then
        return 0
    end
    return per_world[world] or 0
end

-- Rank the round's participants against one pass over the world's ledger.
-- Count each historical wave once, then accumulate the strict "greater than"
-- results backwards over the sorted participant thresholds (ties share a rank).
local function rank_players(map, world, players)
    local size = #players
    if size == 0 then return end
    local ordered = players
    if size > 1 then
        ordered = {}
        for i, player in ipairs(players) do ordered[i] = player end
        table.sort(ordered, function(a, b)
            -- Old malformed NaN values had no strictly greater opponent.
            -- Place them at the end without altering anyone else's threshold.
            if b.world_wave ~= b.world_wave then return a.world_wave == a.world_wave end
            return a.world_wave < b.world_wave
        end)
    end

    local lowest = ordered[1].world_wave
    local total, above_one = 0, 0
    local cutoffs = {}
    for _, per_world in pairs(map.game_coin_waves) do
        local wave = per_world[world] or 0
        if wave > 0 then
            total = total + 1
            if wave > lowest then
                if size == 1 then
                    above_one = above_one + 1
                else
                    local low, high = 1, size
                    while low < high do
                        local middle = math.floor((low + high + 1) / 2)
                        if wave > ordered[middle].world_wave then
                            low = middle
                        else
                            high = middle - 1
                        end
                    end
                    cutoffs[low] = (cutoffs[low] or 0) + 1
                end
            end
        end
    end
    local above = above_one
    for i = size, 1, -1 do
        local player = ordered[i]
        above = above + (cutoffs[i] or 0)
        player.rank = above + 1
        player.rank_total = total + (player.world_wave <= 0 and 1 or 0)
    end
end

-- 该世界加成档位与「离下一档」。系数/解锁状态取 world_bonus 的现值（含本局记录）。
local function read_bonus(map, world)
    local wb = map.world_bonus[world]
    local start = World.get_field(world, 'world_bonus_start_wave') or map.world_bonus.start_wave
    local interval = World.get_field(world, 'world_bonus_interval') or map.world_bonus.coefficient_interval
    local bonus = {
        unlocked = wb.unlocked,
        coefficient = wb.coefficient,
        max_wave = wb.max_wave,
        start = start,
        interval = interval
    }
    if not wb.unlocked then
        bonus.state = 'locked'
        -- 未解锁时的距离：正常存档恒 >0（game_over 里 max_wave 一越过 start 就把 unlocked 置位）。
        -- 若世界解锁波数被下调过（max_wave 已越过新线、unlocked 还是旧值），这里取 0 表示已到线，
        -- 不显示负数；加成到底生不生效以 unlocked 为准，这一行只是距离读数。
        bonus.need = math.max(0, start - wb.max_wave)
    elseif wb.coefficient >= map.world_bonus.max_coefficient then
        bonus.state = 'capped'
    else
        bonus.state = 'tier'
        bonus.need = (start + interval * (math.floor((wb.max_wave - start) / interval) + 1)) - wb.max_wave
    end
    return bonus
end

-- ══ 快照 ═══════════════════════════════════════════════════════════════════

local function capture_base(map, player, world, joining)
    local totals = read_totals(player)
    return {
        kill = totals.kill,
        build = totals.build,
        mine = totals.mine,
        death = totals.death,
        balance = read_balance(map, player.name),
        world_wave = read_world_wave(map, player.name, world),
        late = joining and (WD.get('wave_number') or 0) > 0 or false
    }
end

-- 开局基线（reset_map 末尾调用＝新局起点；换图前旧局的增量已由 snapshot_last 抓走）。
-- player_list 缺省＝game.connected_players；唯一显式传入者是 QA 探针
-- （2.1.25 无 game.create_player，无头环境造不出真玩家，只能用同名占位表复算同一段差值算法）。
function Public.snapshot_base(player_list)
    local map = diff.get()
    local world = map.world
    local base = {world = world, tick = game.tick, players = {}}
    for _, player in ipairs(player_list or game.connected_players) do
        base.players[player.name] = capture_base(map, player, world, false)
    end
    map.settle_base = base
end

-- 中途加入补基线：他的「本局」从加入那一刻算，面板上标「中途加入」。
-- 由 tank.lua 既有的 on_player_joined_game 调用（不新增事件订阅）。
function Public.add_base_player(player)
    local map = diff.get()
    local base = map.settle_base
    if not base then
        -- 基线由 reset_map 建立；读旧档后、第一次换图之前没有基线（那一局不弹结算屏，见 snapshot_last）
        log('[settle] 中途加入补基线：settle_base 未建立，本局无基线 player=' .. player.name)
        return
    end
    if base.players[player.name] then
        return
    end
    base.players[player.name] = capture_base(map, player, base.world, true)
end

-- 局末快照（game_over 调用）。
-- record_before＝本局开打前该世界的历史最高（调用方在 map_record 改写之前取出），用来算「破纪录 +N」。
-- player_list 缺省＝game.connected_players（同 snapshot_base，只有 QA 探针会显式传入）。
function Public.snapshot_last(record_before, player_list)
    local map = diff.get()
    local world = map.world
    local base = map.settle_base
    if not base or base.world ~= world then
        log('[settle] 本局不弹结算屏：无可用开局基线 world=' .. tostring(world)
            .. ' base_world=' .. tostring(base and base.world))
        map.settle_last = nil
        return
    end
    local wave = WD.get('wave_number') or 0
    local players = {}
    for _, player in ipairs(player_list or game.connected_players) do
        local b = base.players[player.name]
        if b then
            local totals = read_totals(player)
            local own_wave = read_world_wave(map, player.name, world)
            players[#players + 1] = {
                name = player.name,
                late = b.late,
                kill = totals.kill - b.kill,
                build = totals.build - b.build,
                mine = totals.mine - b.mine,
                death = totals.death - b.death,
                coin = math.max(0, math.floor(wave / WAVES_PER_COIN) - math.floor(b.world_wave / WAVES_PER_COIN)),
                balance = read_balance(map, player.name),
                cum_kill = totals.kill,
                cum_build = totals.build,
                world_wave = own_wave,
                rank = false,
                rank_total = false,
                spent = ND.total_spent_of(map.game_coin_spent[player.name])
            }
        end
    end
    rank_players(map, world, players)
    -- 定序：本局击杀降序，同击杀按名字升序（并列时也定序，绝不留 pairs 序）
    table.sort(players, function(x, y)
        if x.kill ~= y.kill then
            return x.kill > y.kill
        end
        return x.name < y.name
    end)
    local prev = record_before or 0
    local delta = 0
    if wave > prev then
        delta = wave - prev
    end
    map.settle_last = {
        world = world,
        wave = wave,
        record_before = prev,
        record_delta = delta,
        minutes = math.floor((game.tick - base.tick) / (60 * 60)),
        tick = game.tick,
        close_tick = game.tick + AUTO_CLOSE_TICKS,
        closed = false,
        players = players,
        bonus = read_bonus(map, world)
    }
end

-- ══ 构建数据（面板与 QA 共用的唯一读数面）══════════════════════════════════

-- 返回纯表模型；玩家不在局末快照里（＝输的那一刻不在场）则返回 nil，不建面板。
function Public.build_data(player)
    local last = diff.get().settle_last
    if not last then
        return nil
    end
    local total = {kill = 0, build = 0, mine = 0, death = 0, coin = 0}
    local me
    for _, entry in ipairs(last.players) do
        total.kill = total.kill + entry.kill
        total.build = total.build + entry.build
        total.mine = total.mine + entry.mine
        total.death = total.death + entry.death
        total.coin = total.coin + entry.coin
        if entry.name == player.name then
            me = entry
        end
    end
    if not me then
        return nil
    end
    local rows = {}
    for i, entry in ipairs(last.players) do
        rows[i] = {
            name = entry.name,
            late = entry.late,
            kill = entry.kill,
            build = entry.build,
            mine = entry.mine,
            death = entry.death,
            coin = entry.coin,
            contrib = total.kill > 0 and math.floor(entry.kill * 100 / total.kill + 0.5) or 0,
            is_me = entry.name == player.name
        }
    end
    local open_layer = ND.open_layer_of(me.spent)
    local shop = {open = open_layer, capped = open_layer >= ND.LAYER_COUNT}
    if not shop.capped then
        shop.layer = open_layer + 1
        shop.need = ND.layer_threshold(open_layer + 1) - me.spent
    end
    return {
        frame = FRAME_NAME,
        world = last.world,
        wave = last.wave,
        record_before = last.record_before,
        record_delta = last.record_delta,
        minutes = last.minutes,
        rows = rows,
        contrib_visible = #last.players > 1,
        total = total,
        me = me,
        bonus = last.bonus,
        shop = shop
    }
end

-- ══ 渲染 ═══════════════════════════════════════════════════════════════════

local function label(parent, name, caption, font, color, width, align)
    local element = parent.add {type = 'label', name = name, caption = caption}
    element.style.font = font
    element.style.font_color = color
    if width then
        element.style.minimal_width = width
    end
    if align then
        element.style.horizontal_align = align
    end
    return element
end

-- 纯数字格：{'', n} ＝原样显示这个数（不拼字符串，避免 LocalisedString 拼接崩）
local function num(n)
    return {'', n}
end

function Public.render(player, data)
    local screen = player.gui.screen
    -- 可安全重建：建前先销毁同名旧框
    local old = screen[FRAME_NAME]
    if old and old.valid then
        old.destroy()
    end
    local frame = screen.add {type = 'frame', name = FRAME_NAME, direction = 'vertical'}
    frame.style.minimal_width = 760
    frame.auto_center = true

    -- 1) 标题行：本局结算 · 世界名 ／ 破纪录 +N 或 未破纪录
    local title_row = frame.add {type = 'flow', name = 'settle_title_row', direction = 'horizontal'}
    title_row.drag_target = frame
    title_row.style.horizontal_spacing = 12
    label(title_row, 'settle_title', {'amap.settle_title', {'amap.world_name_' .. data.world}},
        'default-large-bold', INK.brass, 600, 'left')
    if data.record_delta > 0 then
        label(title_row, 'settle_record_tag', {'amap.settle_record_broken', data.record_delta},
            'default-bold', INK.gold, 130, 'right')
    else
        label(title_row, 'settle_record_tag', {'amap.settle_record_none'},
            'default-bold', INK.steel, 130, 'right')
    end

    frame.add {type = 'line'}

    -- 2) 战况行
    local battle = frame.add {type = 'frame', style = Ui.inset, name = 'settle_battle_row', direction = 'horizontal'}
    battle.style.padding = 10
    battle.style.horizontally_stretchable = true
    label(battle, 'settle_battle_wave', {'amap.settle_battle_wave', data.wave},
        'default-large-bold', INK.gold, 220, 'left')
    label(battle, 'settle_battle_record', {'amap.settle_battle_record', data.record_before},
        'default', INK.ink, 220, 'left')
    label(battle, 'settle_battle_time', {'amap.settle_battle_time', data.minutes},
        'default', INK.steel, 140, 'left')

    -- 3) 团队表（本局）
    label(frame, 'settle_team_title', {'amap.settle_team_title'}, 'default-bold', INK.brass)
    local grid = frame.add {type = 'table', name = 'settle_team_table',
        column_count = data.contrib_visible and 6 or 5}
    grid.style.vertical_spacing = 6
    grid.draw_horizontal_lines = true
    local headers = {
        {'settle_h_name', {'amap.settle_col_player'}, 280, 'left'},
        {'settle_h_kill', {'amap.settle_col_kill'}, 96, 'right'},
        {'settle_h_build', {'amap.settle_col_build'}, 96, 'right'},
        {'settle_h_death', {'amap.settle_col_death'}, 96, 'right'},
        {'settle_h_coin', {'amap.settle_col_coin'}, 96, 'right'}
    }
    if data.contrib_visible then
        headers[#headers + 1] = {'settle_h_contrib', {'amap.settle_col_contrib'}, 88, 'right'}
    end
    for _, header in ipairs(headers) do
        label(grid, header[1], header[2], 'default-bold', INK.amber, header[3], header[4])
    end

    for i, row in ipairs(data.rows) do
        local cell = grid.add {type = 'flow', name = 'settle_r' .. i .. '_name_flow', direction = 'horizontal'}
        cell.style.minimal_width = 280
        cell.style.horizontal_spacing = 6
        if row.is_me then
            label(cell, 'settle_r' .. i .. '_self', {'amap.settle_self_mark'}, 'default-bold', INK.gold, 16, 'left')
        end
        label(cell, 'settle_r' .. i .. '_name', row.name, 'default-bold',
            row.is_me and INK.gold or INK.ink, nil, 'left')
        if row.late then
            label(cell, 'settle_r' .. i .. '_late', {'amap.settle_late_mark'}, 'default-small', INK.steel, nil, 'left')
        end
        label(grid, 'settle_r' .. i .. '_kill', num(row.kill), 'default', INK.ink, 96, 'right')
        label(grid, 'settle_r' .. i .. '_build', num(row.build), 'default', INK.ink, 96, 'right')
        label(grid, 'settle_r' .. i .. '_death', num(row.death), 'default', INK.ink, 96, 'right')
        label(grid, 'settle_r' .. i .. '_coin', {'amap.settle_coin_cell', row.coin}, 'default', INK.mint, 96, 'right')
        if data.contrib_visible then
            label(grid, 'settle_r' .. i .. '_contrib', {'amap.settle_contrib_cell', row.contrib},
                'default', INK.ink, 88, 'right')
        end
    end

    label(grid, 'settle_total_name', {'amap.settle_total_row'}, 'default-bold', INK.brass, 280, 'left')
    label(grid, 'settle_total_kill', num(data.total.kill), 'default-bold', INK.ink, 96, 'right')
    label(grid, 'settle_total_build', num(data.total.build), 'default-bold', INK.ink, 96, 'right')
    label(grid, 'settle_total_death', num(data.total.death), 'default-bold', INK.ink, 96, 'right')
    label(grid, 'settle_total_coin', {'amap.settle_coin_cell', data.total.coin}, 'default-bold', INK.mint, 96, 'right')
    if data.contrib_visible then
        label(grid, 'settle_total_contrib', {'amap.settle_contrib_cell', 100}, 'default-bold', INK.ink, 88, 'right')
    end

    -- 4) 下部两栏：我的历史 · 该世界 ／ 下一步
    local bottom = frame.add {type = 'flow', name = 'settle_bottom_row', direction = 'horizontal'}
    bottom.style.top_margin = 8
    bottom.style.horizontal_spacing = 16

    local hist = bottom.add {type = 'frame', style = Ui.surface, name = 'settle_hist_frame', direction = 'vertical'}
    hist.style.padding = 10
    hist.style.minimal_width = 380
    label(hist, 'settle_hist_title', {'amap.settle_hist_title'}, 'default-bold', INK.brass, nil, 'left')
    label(hist, 'settle_hist_wave', {'amap.settle_hist_wave', data.me.world_wave, data.me.rank},
        'default', INK.ink, nil, 'left')
    label(hist, 'settle_hist_kb', {'amap.settle_hist_kb', data.me.cum_kill, data.me.cum_build},
        'default', INK.ink, nil, 'left')
    label(hist, 'settle_hist_coin', {'amap.settle_hist_coin', data.me.balance}, 'default', INK.ink, nil, 'left')

    local next_frame = bottom.add {type = 'frame', style = Ui.surface, name = 'settle_next_frame', direction = 'vertical'}
    next_frame.style.padding = 10
    next_frame.style.minimal_width = 380
    label(next_frame, 'settle_next_title', {'amap.settle_next_title'}, 'default-bold', INK.brass, nil, 'left')
    if data.bonus.unlocked then
        label(next_frame, 'settle_next_bonus', {'amap.settle_next_bonus_on', data.bonus.coefficient},
            'default', INK.mint, nil, 'left')
    else
        label(next_frame, 'settle_next_bonus', {'amap.settle_next_bonus_off', data.bonus.start},
            'default', INK.steel, nil, 'left')
    end
    if data.bonus.state == 'locked' then
        label(next_frame, 'settle_next_tier', {'amap.settle_next_tier_locked', data.bonus.need},
            'default', INK.amber, nil, 'left')
    elseif data.bonus.state == 'capped' then
        label(next_frame, 'settle_next_tier', {'amap.settle_next_tier_capped', data.bonus.coefficient},
            'default', INK.steel, nil, 'left')
    else
        label(next_frame, 'settle_next_tier', {'amap.settle_next_tier', data.bonus.interval, data.bonus.need},
            'default', INK.amber, nil, 'left')
    end
    if data.shop.capped then
        label(next_frame, 'settle_next_shop', {'amap.settle_next_shop_capped', ND.LAYER_COUNT},
            'default', INK.steel, nil, 'left')
    else
        label(next_frame, 'settle_next_shop', {'amap.settle_next_shop', data.shop.layer, data.shop.need},
            'default', INK.ink, nil, 'left')
    end

    -- 5) 底部「知道了」
    local footer = frame.add {type = 'flow', name = 'settle_footer', direction = 'horizontal'}
    footer.style.top_margin = 10
    footer.add {type = 'empty-widget', name = 'settle_footer_pad_l'}.style.horizontally_stretchable = true
    Ui.button(footer.add {type = 'button', name = CLOSE_BUTTON, caption = {'amap.settle_close'}}, Ui.title).style.width = 152
    footer.add {type = 'empty-widget', name = 'settle_footer_pad_r'}.style.horizontally_stretchable = true

    return data
end

-- ══ 对外动作 ═══════════════════════════════════════════════════════════════

function Public.close(player)
    local frame = player.gui.screen[FRAME_NAME]
    if frame and frame.valid then
        frame.destroy()
    end
end

function Public.show(player)
    local data = Public.build_data(player)
    if not data then
        return
    end
    Public.render(player, data)
end

-- 给「输的那一刻在场」的每个人各建一屏（数据全是同一份 settle_last 快照）
function Public.show_all()
    local last = diff.get().settle_last
    if not last then
        return
    end
    for _, entry in ipairs(last.players) do
        -- 必须走 game.get_player(名字)：game.players 是按 player.index 的字典，用名字当下标取不到人
        local player = game.get_player(entry.name)
        if player and player.valid and player.connected then
            Public.show(player)
        end
    end
end

-- 到期自动关：由 tank.lua 既有 60-tick 倒计时处理器调用（不新增订阅）
function Public.tick()
    local last = diff.get().settle_last
    if not last or last.closed then
        return
    end
    if game.tick < last.close_tick then
        return
    end
    last.closed = true
    for _, player in ipairs(game.connected_players) do
        Public.close(player)
    end
end

Public.FRAME_NAME = FRAME_NAME
Public.CLOSE_BUTTON = CLOSE_BUTTON

return Public
