local Ui = require 'utils.gui_theme'
-- maps/amap/game_coin_shop.lua —— 局外商店（从零重写轮 ★T37）：货架 GUI＋购买／兑换／重置已购的账面动作。
-- 行为真值＝requirements.md 两节＋_scratch/商店重写-G0/01-行为规格.md；冻结面＝02-接口契约书 §0/§2/§3：
--   公开面 M.open_or_refresh / M.refresh / M.close / M.buy(player, item_id) / M.exchange_xp(player) /
--   M.reset_purchases(player)，返回码与闸序逐字照契约；两帧名、顶栏入口名、gcs_cell_/gcs_fill_ 槽名、
--   七本数据契约键与形状（game_coin / game_coin_nodes / game_coin_spent / game_coin_granted /
--   game_coin_xp_total / game_coin_ui，diff 侧 game_coin / game_coin_waves 不归本文件）。
-- 定价与归层公式零重述：唯一真值＝maps.amap.game_coin_nodes 导出面（store_deal / layer_threshold /
--   layer_open / open_layer_of / total_spent_of / FACE_VALUE / LAYER_COUNT）。本文件只在加载期从目录模型
--   装配一次"货架视图目录"，运行期画板只读视图目录＋持久账本，不再触碰模型结构。
-- 多人确定性承诺（违者即废）：
--   * 重建数据源恒＝账本＋加载期常量；零模块级可变局部量驱动可见树；界面态唯一存放处＝game_coin_ui；
--   * 面板内任何交互 → frame.clear 全量重建；不读引擎控件自身状态、不读端私有读数做数据源
--     （display_resolution / selected / cursor / hover / 控件回读一概不用；确认框居中走引擎
--     force_auto_center，不做屏宽估算）；
--   * 可见树顺序＝ipairs 加载期数组或显式全序排序，零裸 pairs 定序；零随机；零端身份分支；
--     零运行期 require；零 Token.register / Task.set_timeout / utils.global（加载序零移位）；
--   * player.opened 只写不读：开面板时挂帧让 ESC 能关（契约 §3 关闭路径之一；先例 maps/amap/magic_wood.lua），
--     关闭路径不做 opened 读判断。
-- 事件面＝加载期两发 Event.add、两参无 filters（事件过滤器禁令）；点击路由＝element.name 字符串匹配
--   （基准纪律＝maps/amap/magic_wood.lua:383-455：固定名分支在前、前缀分支放最后，前缀载荷随名携带——
--   层图标名尾＝层号、购买槽名尾＝商品 id）；顶栏入口钮（gui.lua 建、无 tags）按名拦截，
--   且必须排在所有面板内路由之前（旧轮实测教训）。
-- 性能四格（底稿＝02 §11，随交付包全文）：仅 on_gui_click / on_gui_closed 玩家操作触发，零轮询；
--   单次重建 O(在池 134)＋账本读 O(玩家×件数)，零 find_entities 零全图扫描；每秒总代价＝人手速级；
--   成本模型与被删实现同量级（b801c49 已在线上验证过）。

local Event = require 'utils.event'
local ND = require 'maps.amap.game_coin_nodes'
local Diff = require 'maps.amap.diff'
local Rpg = require 'modules.rpg.functions'

local M = {}

-- ==================== 冻结名与调校值 ====================

local MAIN_FRAME = 'game_coin_shop_frame'           -- 02 §0-8
local CONFIRM_FRAME = 'game_coin_shop_reset_frame'  -- 02 §0-8
local ENTRY_BUTTON = 'game_coin_shop_top_button'    -- gui.lua 建顶栏钮；本模块按名消费点击
-- 面板内可点元素名：交互路由唯一依据＝element.name（创建处与路由处共用本组常量，防两处漂移）
local NAME_CLOSE_CROSS = 'gcs_close_cross'       -- 标题栏 ✕
local NAME_CHECKOUT_CLOSE = 'gcs_checkout_close' -- 页脚关闭钮
local NAME_EXCHANGE = 'gcs_exchange_btn'         -- 经验兑换钮
local NAME_RESET = 'gcs_checkout_reset'          -- 重置入口钮
local NAME_CONFIRM_NO = 'gcs_confirm_no'         -- 确认框·取消
local NAME_CONFIRM_YES = 'gcs_confirm_yes'       -- 确认框·确认
local TIER_ICON_PREFIX = 'gcs_tier_icon_'        -- 层导航图标（前缀载荷＝层号 k）
local CELL_PREFIX = 'gcs_cell_'                  -- 购买槽（前缀冻结 02 §0-8；载荷＝商品 id）

local XP_COST = 1        -- 每次兑换耗币
local XP_PER_COIN = 15   -- 每枚换得经验（兑换率不改）
local RESET_FEE = 3      -- 重置已购手续费（永久扣除、不计入任何购物账）

local PANEL_POS = { x = 0, y = 62 }  -- 贴左锚：x 恒 0 不按屏宽估算；只在建帧那次写
local WAVES_PER_COIN = 100           -- 店头展示值；结算真值在 diff.settle_game_coin，禁作逻辑源

local SHELF_COLS = 8       -- 货架列数（已确认形态）
local SHELF_CELL = 64      -- 槽位边长 px
local RAIL_WIDTH = 172     -- 左栏层导航宽
local HISTORY_WIDTH = 214  -- 右栏已购清单宽
local STAGE_HEIGHT = 424   -- 主排高度

local INK = {
    gold = Ui.active,   -- 余额大字／买得起价签／重置钮字色
    brass = Ui.title,  -- 店名／层名／钱包标签
    steel = Ui.muted,  -- 副行文字
    dim = Ui.dim,    -- 更暗一档（零值态／提示句）
    mint = Ui.good,   -- 已开层读数／安心行
    amber = Ui.active,  -- 锁定层进度条
    alert = Ui.danger,  -- 买不起价签
}

-- ==================== 加载期货架装配（目录模型唯一消费点） ====================
-- 一趟遍历把 game_coin_nodes 装配成"视图目录"：SHELVES（逐层货架）＋ALL_CARDS（全池卡，模型 list 序）
-- ＋CARD_INDEX（id→卡，直购查曲面）。结构性失配（在池但层号非法／deal 形状坏／某层空架）＝加载期
-- error 暴露，不静默跳过。运行期画家只读本目录，不再索引模型。
local SHELVES = {}
local ALL_CARDS = {}
local CARD_INDEX = {}
local POOL_COUNT = 0

for k = 1, ND.LAYER_COUNT do
    local threshold = ND.layer_threshold(k)
    if not threshold then
        error('[game_coin_shop] layer_threshold(' .. k .. ') 返回 nil，目录模型层格残缺')
    end
    SHELVES[k] = { cards = {}, count = 0, threshold = threshold }
end

for _, node in ipairs(ND.list) do
    if node.enabled then
        local shelf = node.layer
        if type(shelf) ~= 'number' or shelf % 1 ~= 0 or not SHELVES[shelf] then
            error('[game_coin_shop] 在池节点 ' .. tostring(node.id) .. ' 层号非法：' .. tostring(shelf))
        end
        local deal = node.deal
        if deal and (type(deal.pay) ~= 'number' or type(deal.qty) ~= 'number' or type(deal.change) ~= 'number') then
            error('[game_coin_shop] 节点 ' .. tostring(node.id) .. ' 成交四元组形状坏')
        end
        local card = {
            id = node.id,
            shelf = shelf,
            sprite = 'item/' .. node.item,
            label = { (node.loc or 'item-name') .. '.' .. node.item },
            pay = deal and deal.pay or nil,
            qty = deal and deal.qty or nil,
            change = deal and deal.change or nil,
            order = #ALL_CARDS + 1,
        }
        ALL_CARDS[#ALL_CARDS + 1] = card
        local bin = SHELVES[shelf]
        bin.cards[#bin.cards + 1] = card
        bin.count = bin.count + 1
        CARD_INDEX[node.id] = card
        POOL_COUNT = POOL_COUNT + 1
    end
end

for k = 1, ND.LAYER_COUNT do
    local bin = SHELVES[k]
    if bin.count == 0 then
        error('[game_coin_shop] 第 ' .. k .. ' 层货架无在售件，层导航将画空')
    end
    bin.sample = bin.cards[1].sprite  -- 层代表件图标（确定性＝层内首件）
end

-- ==================== 持久账本通道（读面 nil 兜底不回填；写面回填骨架） ====================

local PURCHASE_BOOKS = { 'game_coin_nodes', 'game_coin_spent', 'game_coin_granted' }            -- 买过与否判据面
local WIPE_BOOKS = { 'game_coin_nodes', 'game_coin_spent', 'game_coin_granted' }  -- 重置销账面

-- [名]＝数 形（余额／累计兑换）
local function flat(m, key)
    local t = m[key]
    if not t then
        t = {}
        m[key] = t
    end
    return t
end

-- [名][id]＝… 形（购次／逐件花费／货账）
local function bucket(m, key, name)
    local t = flat(m, key)
    local sub = t[name]
    if not sub then
        sub = {}
        t[name] = sub
    end
    return sub
end

local function coins_of(m, name)
    local w = m.game_coin
    return (w and w[name]) or 0
end

local function times_of(m, name)
    local t = m.game_coin_nodes
    return (t and t[name]) or nil
end

local function spent_of(m, name)
    local t = m.game_coin_spent
    return (t and t[name]) or nil
end

local function xp_bank_of(m, name)
    local t = m.game_coin_xp_total
    return (t and t[name]) or 0
end

-- 买过与否＝三本购买账任一非空（兑换历史不算购买史；重置空账闸用）
local function owns_anything(m, name)
    for _, key in ipairs(PURCHASE_BOOKS) do
        local t = m[key]
        local sub = t and t[name]
        if sub and next(sub) then
            return true
        end
    end
    return false
end

-- 界面态唯一存放处＝game_coin_ui[player.index]＝{layer, confirm_reset}。读侧逐字段自愈：
-- 层指针非 1..10 整数→回 1；确认标记非严格 true→收掉。旧档多余字段不读、不清洗。
local function open_state(player)
    local ui = flat(Diff.get(), 'game_coin_ui')
    local s = ui[player.index]
    if not s then
        s = { layer = 1 }
        ui[player.index] = s
        return s
    end
    if type(s.layer) ~= 'number' or s.layer % 1 ~= 0 or s.layer < 1 or s.layer > ND.LAYER_COUNT then
        s.layer = 1
    end
    if s.confirm_reset ~= true then
        s.confirm_reset = nil
    end
    return s
end

-- 只读窥视（关闭路径专用：不建记录、不回填）
local function peek_state(player)
    local ui = Diff.get().game_coin_ui
    return ui and ui[player.index] or nil
end

-- ==================== 账面动作（闸序＝契约 §3；任一拒码＝零扣币零入账） ====================

local function deny(player, message, code)
    player.print(message)
    return false, code
end

-- 一键按标价购：付 card.pay 枚 → 得 card.qty 件＋card.change 金（加载期定格 deal，调价不回改已定格货账）。
function M.buy(player, item_id)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local card = CARD_INDEX[item_id]
    if not card or not card.pay then
        return deny(player, { 'amap.game_coin_disabled' }, 'DISABLED')
    end
    local m = Diff.get()
    local name = player.name
    local paid_before = ND.total_spent_of(spent_of(m, name))
    if not ND.layer_open(card.shelf, paid_before) then
        local shortfall = math.max(0, SHELVES[card.shelf].threshold - paid_before)
        return deny(player, { 'amap.game_coin_layer_required', shortfall, card.shelf }, 'LOCKED')
    end
    local balance = coins_of(m, name)
    if balance < card.pay then
        return deny(player, { 'amap.game_coin_no_money', balance, card.pay }, 'NO_MONEY')
    end
    -- 四连写：扣币→购次→逐件花费→货账（件数、找零累进每局发放包）
    flat(m, 'game_coin')[name] = balance - card.pay
    local times = bucket(m, 'game_coin_nodes', name)
    times[item_id] = (times[item_id] or 0) + 1
    local spent = bucket(m, 'game_coin_spent', name)
    spent[item_id] = (spent[item_id] or 0) + card.pay
    local parcel = bucket(m, 'game_coin_granted', name)
    local hold = parcel[item_id]
    if not hold then
        hold = { items = 0, gold = 0 }
        parcel[item_id] = hold
    end
    hold.items = hold.items + card.qty
    hold.gold = hold.gold + card.change
    -- 成交句先出；若本次消费令新层解锁，追加一句（大额跨多层只报最高新开层）
    player.print({ 'amap.game_coin_bought_ok', card.label, card.pay, card.qty, card.change, balance - card.pay })
    local reached = ND.open_layer_of(paid_before + card.pay)
    if reached > ND.open_layer_of(paid_before) then
        player.print({ 'amap.game_coin_layer_unlocked', ND.layer_threshold(reached), reached })
    end
    return true, 'OK'
end

-- 经验兑换：闸序＝余额→RPG 数据就绪→未到硬顶→未到赛季顶；只扣兑换枚、不进任何购物账（不推进层）。
function M.exchange_xp(player)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local m = Diff.get()
    local name = player.name
    local balance = coins_of(m, name)
    if balance < XP_COST then
        return deny(player, { 'amap.game_coin_no_money', balance, XP_COST }, 'NO_MONEY')
    end
    local rpg_t = Rpg.get_value_from_player(player.index)
    if type(rpg_t) ~= 'table' or type(rpg_t.level) ~= 'number' then
        log('[game_coin_shop] 兑换拒绝：rpg 数据未就绪 player=' .. name)
        return false, 'NO_RPG'  -- 拒兑不扣；静默＋log，不弹话术（契约：无话术键）
    end
    if not Rpg.experience_levels[rpg_t.level + 1] then
        return deny(player, { 'amap.game_coin_xp_capped' }, 'CAPPED')
    end
    if Rpg.level_limit_exceeded(player) then
        return deny(player, { 'amap.game_coin_xp_capped_season', Rpg.level_limit_exceeded(player, true) }, 'CAPPED_SEASON')
    end
    flat(m, 'game_coin')[name] = balance - XP_COST
    Rpg.gain_xp(player, XP_PER_COIN, true, true)
    local bank = flat(m, 'game_coin_xp_total')
    local total = (bank[name] or 0) + XP_PER_COIN
    bank[name] = total
    player.print({ 'amap.game_coin_xp_done', XP_COST, XP_PER_COIN, total, balance - XP_COST })
    return true, 'OK'
end

-- 重置已购（退币重买＝洗点：退 Σspent 全表、扣 3 枚手续费、清三本）：退款先入账、再扣 3 枚手续费——
-- 可用额＝余额＋退款额，扣得动即成交，退款后仍不足 3 枚才拒（拒单＝零变更、一分不扣）；
-- 手续费扣 3＋三本账整表清＋层指针强制回 1＋确认态收口。
-- 稀有度层随逐件花费清空自然回落到只剩第 1 层（派生值不单独存账）；本局车内已装货不回收
-- （发放读发车当时账）；手续费不计入任何购物账；game_coin_xp_total 零写（累计兑换显示保留不清）。
function M.reset_purchases(player)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local m = Diff.get()
    local name = player.name
    if not owns_anything(m, name) then
        return deny(player, { 'amap.game_coin_reset_empty' }, 'EMPTY')
    end
    -- 退款面＝Σspent 全表（含旧链时代孤儿键；不按目录过滤、不区分新旧账；spent==nil → 0）
    local spent = spent_of(m, name)
    local refund = ND.total_spent_of(spent)
    local balance = coins_of(m, name)
    local available = balance + refund
    if available < RESET_FEE then
        return deny(player, { 'amap.game_coin_reset_no_money', available, RESET_FEE - available }, 'NO_MONEY')
    end
    flat(m, 'game_coin')[name] = available - RESET_FEE  -- 单次赋值＝不留可被同 tick 其它读面看见的中间态
    for _, key in ipairs(WIPE_BOOKS) do
        local t = m[key]
        if t then
            t[name] = nil
        end
    end
    local s = open_state(player)
    s.layer = 1
    s.confirm_reset = nil
    player.print({ 'amap.game_coin_reset_done', refund, available - RESET_FEE })
    return true, 'OK'
end

-- ==================== 重建页 ====================
-- read_page＝重建入口一次集齐账面读数；同一次重建各栏消费同一份 page（读数同源）。
local function read_page(player)
    local m = Diff.get()
    local name = player.name
    local spent = spent_of(m, name)
    local total_paid = ND.total_spent_of(spent)
    return {
        balance = coins_of(m, name),
        total_paid = total_paid,
        open_through = ND.open_layer_of(total_paid),
        times = times_of(m, name),
        spent = spent,
        xp_bank = xp_bank_of(m, name),
        stocked = owns_anything(m, name),
        state = open_state(player),
    }
end

-- label 贴面：建标签并按 face 施字体／色／宽／对齐（钉宽＝min/max 同值）。
local function caption_label(parent, name, text, face)
    local label = parent.add({ type = 'label', name = name, caption = text })
    if face then
        if face.font then label.style.font = face.font end
        if face.tint then label.style.font_color = face.tint end
        if face.width then
            label.style.minimal_width = face.width
            label.style.maximal_width = face.width
        end
        if face.align then label.style.horizontal_align = face.align end
        if face.wrap then label.style.single_line = false end
        if face.grow then label.style.horizontally_stretchable = true end
    end
    return label
end

local function fixed_size(element, px)
    element.style.minimal_width = px
    element.style.maximal_width = px
    element.style.minimal_height = px
    element.style.maximal_height = px
    return element
end

local function flex_gap(parent, name)
    local gap = parent.add({ type = 'empty-widget', name = name, ignored_by_interaction = true })
    gap.style.horizontally_stretchable = true
    return gap
end

-- 标题栏：店名＋弹性空白＋右上角关闭（无"靠左"钮、无任何拖动提示——终局裁定整条撤除）。
local function paint_titlebar(frame)
    local bar = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_titlebar' })
    bar.add({
        type = 'label', name = 'gcs_title', style = 'frame_title',
        caption = { 'amap.game_coin_shop_title' }, ignored_by_interaction = true,
    })
    bar.drag_target = frame
    bar.style.vertical_align = 'center'
    local grip = flex_gap(bar, 'gcs_title_gap')
    grip.style = 'draggable_space'
    grip.style.horizontally_stretchable = true
    grip.style.height = 20
    bar.add({
        type = 'sprite-button', name = NAME_CLOSE_CROSS, style = 'frame_action_button',
        mouse_button_filter = { 'left' }, sprite = 'utility/close',
        hovered_sprite = 'utility/close_fat', clicked_sprite = 'utility/close_fat',
        tooltip = { 'amap.game_coin_close_tip' },
    })
end

-- 店头横幅：店名标语｜钱包芯片（币图＋余额大字＋标签＋记波副行）｜兑换组＋累计兑换常驻小字。
local function paint_storefront(frame, page)
    local head = frame.add({ type = 'frame', style = Ui.inset, direction = 'horizontal', name = 'gcs_storefront' })
    head.style.horizontally_stretchable = true
    head.style.padding = 8
    local branding = head.add({ type = 'flow', direction = 'vertical', name = 'gcs_branding' })
    caption_label(branding, 'gcs_brand_slogan', { 'amap.game_coin_shop_slogan' }, { font = 'default-small', tint = INK.steel, width = 200, wrap = true })
    flex_gap(head, 'gcs_storefront_gap')
    -- 钱包芯片：inside_shallow_frame 只能挂 frame 元素，间距走内层 flow（引擎样式型约束）
    local wallet = head.add({ type = 'frame', direction = 'horizontal', name = 'gcs_wallet', style = 'inside_shallow_frame' })
    wallet.style.padding = 6
    local wallet_row = wallet.add({ type = 'flow', direction = 'horizontal', name = 'gcs_wallet_row' })
    wallet_row.style.horizontal_spacing = 4
    fixed_size(wallet_row.add({
        type = 'sprite-button', name = 'gcs_wallet_coin', style = 'transparent_slot',
        sprite = 'item/coin', ignored_by_interaction = true,
    }), 32)
    local amount = caption_label(wallet_row, 'gcs_wallet_amount', { 'amap.game_coin_balance_num', page.balance },
        { font = 'default-large-bold', tint = INK.gold })
    amount.style.left_padding = 2
    amount.style.right_padding = 2
    local wallet_text = wallet_row.add({ type = 'flow', direction = 'vertical' })
    caption_label(wallet_text, 'gcs_wallet_lab', { 'amap.game_coin_balance_lab' }, { font = 'default-bold', tint = INK.brass })
    caption_label(wallet_text, 'gcs_wallet_sub', { 'amap.game_coin_balance_sub', WAVES_PER_COIN, ND.FACE_VALUE },
        { font = 'default-small', tint = INK.steel })
    local exchange = head.add({ type = 'flow', direction = 'vertical', name = 'gcs_exchange' })
    exchange.style.left_margin = 10
    exchange.style.vertical_spacing = 2
    local exchange_row = exchange.add({ type = 'flow', direction = 'horizontal', name = 'gcs_exchange_row' })
    exchange_row.style.horizontal_spacing = 4
    caption_label(exchange_row, 'gcs_exchange_lab', { 'amap.game_coin_xp_label', XP_COST, XP_PER_COIN },
        { font = 'default-small', tint = INK.steel })
    exchange_row.style.vertical_align = 'center'
    local exchange_btn = exchange_row.add({
        type = 'button', name = NAME_EXCHANGE, caption = { 'amap.game_coin_xp_btn' },
    })
    -- 累计兑换为零照常显示（0），颜色更暗一档，不消失
    Ui.button(exchange_btn, Ui.title)
    caption_label(exchange, 'gcs_exchange_total', { 'amap.game_coin_xp_total', page.xp_bank },
        { font = 'default-small', tint = page.xp_bank > 0 and INK.steel or INK.dim, align = 'center' })
end

-- 全宽购物进度条：标签＋已开层 N/M＋进度条＋累计花费读数（求和含历史键＝存量消费直接计入推进）。
local function paint_progress(frame, page)
    local row = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_progress' })
    row.style.horizontal_spacing = 8
    row.style.top_margin = 6
    row.style.horizontally_stretchable = true
    caption_label(row, 'gcs_progress_lab', { 'amap.game_coin_prog_lab' }, { font = 'default-bold' })
    caption_label(row, 'gcs_progress_cnt', { 'amap.game_coin_prog_cnt', page.open_through, ND.LAYER_COUNT }, { tint = INK.mint })
    local bar = row.add({ type = 'progressbar', name = 'gcs_progress_bar', value = page.open_through / ND.LAYER_COUNT })
    bar.style.horizontally_stretchable = true
    row.style.vertical_align = 'center'
    bar.style.height = 10
    bar.style.color = Ui.good
    bar.style.minimal_width = 180
    caption_label(row, 'gcs_progress_cost', { 'amap.game_coin_prog_cost', page.total_paid },
        { font = 'default-small', tint = INK.steel, grow = true, align = 'right' })
end

-- 左栏层导航：10 行＝代表件图标＋层名＋meta。选中层＝高亮＋绿满条；开层非选中＝件数；
-- 锁定层＝图标灰化不可点＋橙进度条＋还差枚数（锁定层行收不到点击＝"GUI 面仅面对已开层"由结构保证）。
local function paint_rail(stage, page, height)
    local rail = stage.add({ type = 'scroll-pane', name = 'gcs_rail' })
    rail.style.minimal_width = RAIL_WIDTH
    rail.style.maximal_width = RAIL_WIDTH
    rail.style.minimal_height = height
    rail.style.maximal_height = height
    local column = rail.add({ type = 'flow', direction = 'vertical', name = 'gcs_rail_column' })
    column.style.vertical_spacing = 2
    for k = 1, ND.LAYER_COUNT do
        local shelf = SHELVES[k]
        local unlocked = ND.layer_open(k, page.total_paid)
        local chosen = page.state.layer == k
        local row = column.add({ type = 'flow', direction = 'vertical', name = 'gcs_tier_row' .. k })
        row.style.vertical_spacing = 2
        local head = row.add({ type = 'flow', direction = 'horizontal', name = 'gcs_tier_head' .. k })
        head.style.horizontal_spacing = 4
        local icon = fixed_size(head.add({
            type = 'sprite-button', name = TIER_ICON_PREFIX .. k,
            style = chosen and 'slot_button' or 'transparent_slot',
            sprite = shelf.sample,
            tags = { gcs_layer = k },  -- E 工断言依赖面（05 §1）层归属标记：仅标记，不参与路由
        }), 40)
        if not unlocked then
            icon.enabled = false
            icon.style.draw_grayscale_picture = true
        end
        local text = head.add({ type = 'flow', direction = 'vertical' })
        text.style.horizontally_stretchable = true
        -- 层名三态：选中＝黄、开层非选中＝默认、锁定＝灰
        local name_tint = INK.steel
        if chosen then
            name_tint = INK.brass
        elseif unlocked then
            name_tint = nil
        end
        caption_label(text, 'gcs_tier_name' .. k, { 'amap.game_coin_layer_name', k },
            { font = 'default-bold', tint = name_tint })
        caption_label(text, 'gcs_tier_meta' .. k,
            unlocked and { 'amap.game_coin_layer_items', shelf.count }
                or { 'amap.game_coin_layer_need', math.max(0, shelf.threshold - page.total_paid) },
            { font = 'default-small', tint = unlocked and INK.steel or INK.amber })
        if chosen then
            local full = row.add({ type = 'progressbar', name = 'gcs_tier_bar' .. k, value = 1 })
            full.style.horizontally_stretchable = true
            full.style.height = 7
            full.style.color = Ui.good
        elseif not unlocked then
            -- 锁定条＝累计/门槛（门槛≥10 恒非零，除法安全）
            local partial = row.add({ type = 'progressbar', name = 'gcs_tier_bar' .. k, value = page.total_paid / shelf.threshold })
            partial.style.horizontally_stretchable = true
            partial.style.height = 7
            partial.style.color = INK.amber
        end
    end
end

-- 悬停价签卡：名／付 X 枚→得 Y 件＋找零 Z 金（无找零变体）／已买 N 次或还没买过／点击指令。
local function slot_tooltip(card, owned)
    if not card.pay then
        return { 'amap.game_coin_row_tip_na', card.label, owned }
    end
    local price_line = card.change > 0
        and { 'amap.game_coin_tip_price', card.pay, card.qty, card.change }
        or { 'amap.game_coin_tip_price_nochange', card.pay, card.qty }
    local bought_line = owned > 0
        and { 'amap.game_coin_tip_bought', owned }
        or { 'amap.game_coin_tip_none' }
    return { '', card.label, '\n', price_line, '\n', bought_line, '\n', { 'amap.game_coin_tip_cta' } }
end

-- 中栏格子货架：每件一个 64px 槽位纯网格铺排；槽右下白字＝已购次数（零次不出）、其正上方白字＝本次
-- 可得件数；槽下常驻价签逐格按余额定色（金＝买得起／红＝不够；无价件＝下架句）；余额不足槽位不置灰
-- （保悬停与拒单话术）；行末空位补不可点空格，命名走 gcs_fill_ 前缀与真实槽位区分。
local function paint_shelf(stage, page, height)
    local shelf = SHELVES[page.state.layer]
    local wrap = stage.add({ type = 'flow', direction = 'vertical', name = 'gcs_shelf_wrap' })
    wrap.style.horizontally_stretchable = true
    wrap.style.minimal_width = SHELF_COLS * (SHELF_CELL + 6) + 22
    local head = wrap.add({ type = 'flow', direction = 'horizontal', name = 'gcs_shelf_head' })
    head.style.horizontal_spacing = 4
    caption_label(head, 'gcs_shelf_title', { 'amap.game_coin_layer_title', page.state.layer }, { font = 'default-large-bold' })
    caption_label(head, 'gcs_shelf_cnt', { 'amap.game_coin_layer_items', shelf.count }, { font = 'default-small', tint = INK.steel })
    flex_gap(head, 'gcs_shelf_head_gap')
    caption_label(head, 'gcs_shelf_hint', { 'amap.game_coin_grid_hint' }, { font = 'default-small', tint = INK.dim })
    local scroll = wrap.add({ type = 'scroll-pane', name = 'gcs_shelf_scroll' })
    scroll.style.horizontally_stretchable = true
    scroll.style.vertically_stretchable = true
    scroll.style.height = height - 60
    local rows = scroll.add({ type = 'flow', direction = 'vertical', name = 'gcs_shelf_rows' })
    rows.style.vertical_spacing = 6
    local grid = rows.add({ type = 'table', name = 'gcs_shelf_grid', column_count = SHELF_COLS })
    grid.style.horizontal_spacing = 6
    grid.style.vertical_spacing = 6
    for _, card in ipairs(shelf.cards) do
        local owned = (page.times and page.times[card.id]) or 0
        local cell = grid.add({ type = 'flow', direction = 'vertical', name = 'gcs_slot_box_' .. card.id })
        cell.style.horizontal_align = 'center'
        cell.style.vertical_spacing = 0
        local slot = fixed_size(cell.add({
            type = 'sprite-button', name = CELL_PREFIX .. card.id, style = 'slot_button',
            sprite = card.sprite, tooltip = slot_tooltip(card, owned),
        }), SHELF_CELL)
        if owned > 0 then
            slot.number = owned
        end
        if card.qty then
            slot.secondary_number = card.qty
        end
        caption_label(cell, 'gcs_price_' .. card.id,
            card.pay and { 'amap.game_coin_price_tag', card.pay } or { 'amap.game_coin_disabled' },
            {
                font = card.pay and 'default-small-bold' or 'default-small',
                tint = not card.pay and INK.dim or (card.pay <= page.balance and INK.gold or INK.alert),
                align = 'center',
            })
    end
    local blanks = (SHELF_COLS - shelf.count % SHELF_COLS) % SHELF_COLS
    for i = 1, blanks do
        fixed_size(grid.add({
            type = 'sprite-button', name = 'gcs_fill_' .. i, style = 'slot_button',
            enabled = false, ignored_by_interaction = true,
        }), SHELF_CELL)
    end
end

-- 右栏已购清单：跨 10 层常驻（换层不变）；行集＝购次>0 的在池卡；行序＝显式全序排序（购次降序、
-- 同次数按目录序）零遍历序不确定性；纯展示零 tags 零副作用；零购买显空态两句不隐藏。
local function paint_history(stage, page, height)
    local column = stage.add({ type = 'flow', direction = 'vertical', name = 'gcs_history' })
    column.style.minimal_width = HISTORY_WIDTH
    column.style.maximal_width = HISTORY_WIDTH
    caption_label(column, 'gcs_history_title', { 'amap.game_coin_list_title' }, { font = 'default-bold' })
    local bought = {}
    if page.times then
        for _, card in ipairs(ALL_CARDS) do
            local n = page.times[card.id] or 0
            if n > 0 then
                bought[#bought + 1] = { card = card, n = n, coins = (page.spent and page.spent[card.id]) or 0 }
            end
        end
    end
    if #bought == 0 then
        caption_label(column, 'gcs_history_none', { 'amap.game_coin_list_empty' },
            { font = 'default-bold', tint = INK.steel, align = 'center' })
        caption_label(column, 'gcs_history_none_hint', { 'amap.game_coin_list_empty_hint' },
            { font = 'default-small', tint = INK.dim, align = 'center', wrap = true, width = HISTORY_WIDTH - 16 })
        return
    end
    table.sort(bought, function(a, b)
        if a.n ~= b.n then
            return a.n > b.n
        end
        return a.card.order < b.card.order
    end)
    caption_label(column, 'gcs_history_sum', { 'amap.game_coin_list_sum', #bought, page.total_paid },
        { font = 'default-small', tint = INK.steel })
    local scroll = column.add({ type = 'scroll-pane', name = 'gcs_history_scroll' })
    scroll.style.vertically_stretchable = true
    scroll.style.height = height - 60
    local rows = scroll.add({ type = 'flow', direction = 'vertical', name = 'gcs_history_rows' })
    rows.style.vertical_spacing = 2
    for _, e in ipairs(bought) do
        local card = e.card
        local row = rows.add({ type = 'flow', direction = 'horizontal', name = 'gcs_history_row_' .. card.id })
        row.style.horizontal_spacing = 8
        fixed_size(row.add({
            type = 'sprite-button', name = 'gcs_history_icon_' .. card.id, style = 'transparent_slot',
            sprite = card.sprite, ignored_by_interaction = true,
        }), 32)
        local text = row.add({ type = 'flow', direction = 'vertical', name = 'gcs_history_text_' .. card.id })
        text.style.horizontally_stretchable = true
        caption_label(text, 'gcs_history_name_' .. card.id, card.label, { font = 'default-bold' })
        caption_label(text, 'gcs_history_stat_' .. card.id, { 'amap.game_coin_list_row_times', e.n, e.coins },
            { font = 'default-small', tint = INK.steel })
        if card.qty then
            caption_label(row, 'gcs_history_qty_' .. card.id, { 'amap.game_coin_list_row_qty', card.qty },
                { font = 'default-small', tint = INK.gold })
        end
    end
end

-- 页脚收银台：本层件数｜提示句｜余额｜重置钮（金字；tooltip 按有无账切换）｜关闭钮。
local function paint_checkout(frame, page)
    local foot = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_checkout' })
    foot.style.horizontal_spacing = 8
    foot.style.vertical_align = 'center'
    foot.style.horizontally_stretchable = true
    caption_label(foot, 'gcs_checkout_cnt', { 'amap.game_coin_shown', SHELVES[page.state.layer].count },
        { font = 'default-small', tint = INK.steel })
    local tip = caption_label(foot, 'gcs_checkout_tip', { 'amap.game_coin_foot_b' },
        { font = 'default-small', tint = INK.dim, grow = true })
    tip.style.left_padding = 8
    caption_label(foot, 'gcs_checkout_balance', { 'amap.game_coin_balance', page.balance },
        { font = 'default-small', tint = INK.steel })
    local reset_btn = foot.add({
        type = 'button', name = NAME_RESET, caption = { 'amap.game_coin_reset_btn' },
        tooltip = page.stocked and { 'amap.game_coin_reset_tip', page.total_paid } or { 'amap.game_coin_reset_tip_empty' },
    })
    Ui.button(reset_btn, Ui.active)
    local close = foot.add({
        type = 'button', name = NAME_CHECKOUT_CLOSE, caption = { 'amap.game_coin_close_btn' },
    })
    Ui.button(close, Ui.muted)
end

-- 二次确认框：屏幕层独立小窗；居中走引擎 force_auto_center（不读 display_resolution——端私有读禁入复制面）。
local function paint_confirm(player, page)
    local dialog = player.gui.screen.add({ type = 'frame', name = CONFIRM_FRAME, direction = 'vertical' })
    local body = dialog.add({ type = 'flow', direction = 'vertical', name = 'gcs_confirm_body' })
    body.style.padding = 14
    body.style.vertical_spacing = 8
    caption_label(body, 'gcs_confirm_title', { 'amap.game_coin_reset_confirm_title' },
        { font = 'default-large-bold', tint = INK.brass })
    local detail = caption_label(body, 'gcs_confirm_text',
        { 'amap.game_coin_reset_confirm_body', page.total_paid }, { wrap = true })
    detail.style.maximal_width = 460
    local reassurance = caption_label(body, 'gcs_confirm_safe', { 'amap.game_coin_reset_confirm_safe' },
        { tint = INK.mint, wrap = true })
    reassurance.style.maximal_width = 460
    local buttons = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_confirm_buttons' })
    buttons.style.horizontal_spacing = 8
    local cancel = buttons.add({
        type = 'button', name = NAME_CONFIRM_NO, caption = { 'amap.game_coin_reset_cancel' },
    })
    Ui.button(cancel, Ui.text).style.horizontally_stretchable = true
    local yes = buttons.add({
        type = 'button', name = NAME_CONFIRM_YES, caption = { 'amap.game_coin_reset_yes' },
    })
    Ui.button(yes, Ui.danger).style.horizontally_stretchable = true
    dialog.force_auto_center()
end

-- 全量重建：先拆后画（frame.clear），数据源恒＝账本＋加载期目录；确认框显隐同页收口。
local function draw_everything(player, frame)
    frame.clear()
    local page = read_page(player)
    paint_titlebar(frame)
    paint_storefront(frame, page)
    paint_progress(frame, page)
    local stage = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_stage' })
    stage.style.horizontal_spacing = 10
    stage.style.top_margin = 6
    local height = STAGE_HEIGHT
    stage.style.height = height
    paint_rail(stage, page, height)
    paint_shelf(stage, page, height)
    paint_history(stage, page, height)
    paint_checkout(frame, page)
    local dialog = player.gui.screen[CONFIRM_FRAME]
    if page.state.confirm_reset then
        if dialog and dialog.valid then
            dialog.destroy()          -- 先拆后画：保证每次重建都重画到当下 Σspent（批复第 1 条）
        end
        paint_confirm(player, page)
    elseif dialog and dialog.valid then
        dialog.destroy()
    end
end

-- ==================== 公开 GUI 三元（契约 §3 签名） ====================

function M.refresh(player)
    if not player or not player.valid then
        return
    end
    local frame = player.gui.screen[MAIN_FRAME]
    if frame and frame.valid then
        draw_everything(player, frame)
    end
end

function M.open_or_refresh(player)
    if not player or not player.valid then
        return
    end
    local frame = player.gui.screen[MAIN_FRAME]
    if frame and frame.valid then
        M.refresh(player)
        return
    end
    frame = player.gui.screen.add({ type = 'frame', name = MAIN_FRAME, direction = 'vertical' })
    frame.location = { x = PANEL_POS.x, y = PANEL_POS.y }  -- 贴左锚只写这一次；面板内重建不重设＝不跳位
    draw_everything(player, frame)
    player.opened = frame  -- 挂 ESC 关闭（引擎把关闭回调送 on_gui_closed）；只写不读
end

function M.close(player)
    if not player or not player.valid then
        return
    end
    local screen = player.gui.screen
    for _, name in ipairs({ MAIN_FRAME, CONFIRM_FRAME }) do
        local frame = screen[name]
        if frame and frame.valid then
            frame.destroy()
        end
    end
    local s = peek_state(player)
    if s then
        s.confirm_reset = nil  -- 确认态收口，重开不残留
    end
    player.opened = nil
end

-- ==================== GUI 事件（加载期两发、两参无 filters） ====================
-- 点击路由＝element.name 字符串匹配（基准纪律＝maps/amap/magic_wood.lua:383-455：固定名分支在前、
-- 前缀分支放最后，避免误捕获功能按钮）。重建时机：动作动了账或界面态 → M.refresh 全量重建对齐；
-- 关闭与纯话术拒单（空账重置）板面无变化，不重建。

local function on_gui_click(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    local name = element.name
    local player = game.get_player(event.player_index)
    if not (player and player.valid) then
        return
    end
    -- 顶栏入口钮（gui.lua 建、无 tags）：按名拦截开/关面板，必须排路由第一（契约 §3；旧轮实测教训：
    -- 它排在面板内路由之后会被吃掉＝面板打不开）
    if name == ENTRY_BUTTON then
        if player.gui.screen[MAIN_FRAME] then
            M.close(player)
        else
            M.open_or_refresh(player)
        end
    elseif name == NAME_CLOSE_CROSS or name == NAME_CHECKOUT_CLOSE then
        -- 标题栏 ✕ 与页脚关闭钮同一收口：销两帧＋确认态清空＋opened 卸载（幂等）
        M.close(player)
    elseif name == NAME_EXCHANGE then
        M.exchange_xp(player)
        M.refresh(player)
    elseif name == NAME_RESET then
        -- 空账＝不开框直接拒绝不扣（纯话术、账面无变化，不重建）；有账＝开二次确认框
        if not owns_anything(Diff.get(), player.name) then
            player.print({ 'amap.game_coin_reset_empty' })
            return
        end
        open_state(player).confirm_reset = true
        M.refresh(player)
    elseif name == NAME_CONFIRM_NO then
        open_state(player).confirm_reset = nil
        M.refresh(player)
    elseif name == NAME_CONFIRM_YES then
        -- 空账／可用额不足二道闸在 M.reset_purchases 内重查：拒单＝框留（话术已出）零扣；成交＝态已收口
        M.reset_purchases(player)
        M.refresh(player)
    elseif name:sub(1, #TIER_ICON_PREFIX) == TIER_ICON_PREFIX then
        -- 层导航图标（前缀载荷＝层号）：换层只写界面态指针；锁定层图标 disabled 收不到点击＝
        -- 指针只会落在已开层。k 形状守卫＝事件边界容错（名尾非数字/越界即忽略）
        local k = tonumber(name:sub(#TIER_ICON_PREFIX + 1))
        if k and SHELVES[k] then
            local s = open_state(player)
            if s.layer ~= k then
                s.layer = k
                M.refresh(player)
            end
        end
    elseif name:sub(1, #CELL_PREFIX) == CELL_PREFIX then
        -- 购买槽（前缀载荷＝商品 id）：点槽＝按标价直购，闸序与话术在 M.buy 收口
        M.buy(player, name:sub(#CELL_PREFIX + 1))
        M.refresh(player)
    end
end

-- ESC／引擎关帧路径：面板挂 player.opened，玩家关它（或被别的界面切走）时引擎送回此处；
-- 帧销毁与确认态收口统一走 M.close（幂等）。
local function on_gui_closed(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    if element.name ~= MAIN_FRAME then
        return
    end
    local player = game.get_player(event.player_index)
    if player and player.valid then
        M.close(player)
    end
end

Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_gui_closed, on_gui_closed)

-- 载入身份行（headless／QA 影子场景防旧码自证锚）
log('[game_coin_shop] loaded main=' .. MAIN_FRAME .. ' confirm=' .. CONFIRM_FRAME
    .. ' pool=' .. POOL_COUNT .. ' layers=' .. ND.LAYER_COUNT
    .. ' xp=' .. XP_COST .. 'x' .. XP_PER_COIN .. ' reset_fee=' .. RESET_FEE)

return M
