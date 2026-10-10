-- maps/amap/game_coin_shop.lua — 局外商店面板（三分栏「类别目录＋图标网格＋检视台」）＋游戏币换经验口子。
-- 性质：消费侧 GUI＋函数级逻辑。零 utils/token 与 utils/global 设施（加载不占位次）；零旧档迁移；
--   零端判定分支；零随机；零运行期 require；事件面＝加载期两参 Event.add（不带 filters）。
-- 接口契约（QA 经 package.loaded['__level__/maps/amap/game_coin_shop.lua'] 直调；GUI handler 解析参数后调同名函数）：
--   M.open_or_refresh / M.refresh / M.close (player) → 无意义返回（无效 player／无帧静默）
--   M.buy(player, node_id, k) → ok, code（k 缺省＝该件下限档＝两参回归面）
--     码＝INVALID／DISABLED（不存在∨enabled 假∨取价 nil）／BAD_AMOUNT（非数/非整枚/<1，含 GUI 非法文本送 0）
--     ／K_SMALL／PREV／NO_MONEY／OK
--   M.exchange_xp(player) → ok, code＝INVALID／NO_MONEY／NO_RPG（rpg 表未就绪＝拒兑不扣，静默+log）
--     ／CAPPED／CAPPED_SEASON／OK
--   M.paid_deal(k, value) → { k, paid_gold, qty, change } | nil（纯函数＝静态断言直调面）
--   原子性＝任一拒码＝零扣币零入账；全部闸门排在扣与账之前，结构上不存在「扣了币没到账」半态。
-- 商店模型（可执行真值唯一＝M.paid_deal，别处只引用不重述公式）：整付＝付 K 枚（下限＝ceil(现价÷50)
--   保证到手≥1 件；上限不钳，由预览 k_over 与 buy 拒单表达）→ 得 floor(K×50÷现价) 件＋找零金币；
--   累计实付记 K＝解锁判据（每件满 10 枚，一次付满即一次解锁）；所得成交时按现价定格进货账，调价不回改。
-- 账本（Diff.get() 现读＋or {} 回填骨架＝零迁移形状；只读面 nil 兜底不回填）：
--   game_coin[玩家名]＝余额枚；game_coin_nodes[名][id]＝层数；game_coin_spent[名][id]＝累计实付枚
--   （唯一解锁谓词判定源）；game_coin_granted[名][id]＝{items,gold}（货账，外部读者＝tank.lua 发放段）；
--   game_coin_ui[player.index]＝{ cat, sel, filter, k_sel, k_bad }（跨帧交互态，索引＝index 非 name）。
-- 界面态一律存 game_coin_ui（复制账本），零模块级可变 local：面板每次交互 frame.clear 全量重建＝把可见树
--   写进进哈希的 GUI 序列化面，状态源若为端私有 local 则两端 VM 各持各值＝同一次复制点击建出两棵不同的树
--   ＝CRC 分叉。引擎控件自身状态（输入框文本等）只写不读，文本语义经 k_sel/k_bad 收编进复制账本后才驱动复制写。
-- 顶栏入口钮 game_coin_shop_top_button 在 gui.lua（无 tags）：按名拦截必须排在 tags 归属守卫之前，否则被守卫
--   吃掉。

local Event = require 'utils.event'
local GameCoinNodes = require 'maps.amap.game_coin_nodes'
local Diff = require 'maps.amap.diff'
local Rpg = require 'modules.rpg.functions'

local SHOP_FRAME = 'game_coin_shop_frame'
local XP_COST_COINS = 1
local XP_GAIN_AMOUNT = 15

-- 面板落点：控件坐标/尺寸 API 在 2.1 恒 nil（无 get_positioned_rect）⇒ 定位只能 location＋观感实证；
-- y＝顶栏之下（顶栏底缘实测 y≈40，＋2px 缝）；x 按 display_resolution 居中估算（2.1.21 LuaPlayer 实证成员）。
local PANEL_TOP_Y = 42
local PANEL_EST_WIDTH = 900   -- 版式宽≈ rail 220＋网格最小宽＋检视 320＋间距边距（仅 x 居中估算用）
-- 记波门槛展示值（账本条 sub 行）：结算唯一真值在 diff.lua settle_game_coin 的 /100，本行只做展示、禁作逻辑源。
local WAVE_PER_COIN = 100

local M = {}

-- ===================== 类/链结构（加载期常量：内容＝nodes 表已复制数据＋确定性 require 序的纯函数，
-- 全 VM 同值⇒作为重建输入不分叉；加载完成后零写入，构建期常量不入复制面＝安全且必须不入） =====================
local CAT_ORDER = {
    'logistic', 'ammo', 'armor', 'defense', 'wire', 'weapons', 'vehicles',
    'caspules', 'equipment', 'equipment_2_0', 'quality_modules', 'new_weapons',
    'space_platform', 'planetary_buildings',
}
-- 链→类：链头件在 basic_markets market 价表中按文件序首现的类。caspules 拼写＝market 价表原键名
-- ＋locale 键 game_coin_cat_caspules 同名＝三处咬合，改任一处＝断链，勿"修正"。
local CHAIN_CAT = {
    mag = 'ammo', shot = 'ammo', cannon = 'ammo', hcannon = 'ammo', rocket = 'ammo',
    flame = 'ammo', arty = 'ammo', expl = 'ammo',
    newammo = 'new_weapons', nester = 'new_weapons',
    gun = 'weapons', launcher = 'weapons',
    armor = 'armor',
    battery = 'equipment', shield = 'equipment', roboport_eq = 'equipment', solar = 'equipment',
    vision = 'equipment', exo = 'equipment', laserdef = 'equipment',
    reactor = 'equipment_2_0',
    wall = 'defense', turret = 'defense', repair = 'defense',
    belt = 'logistic', ubelt = 'logistic', splitter = 'logistic', loader = 'logistic',
    inserter = 'logistic', chest = 'logistic', fluid = 'logistic', pole = 'logistic',
    beacon = 'logistic', bot = 'logistic',
    rail = 'vehicles',
    wire = 'wire', terrain = 'wire',
    grenade = 'caspules', capsule = 'caspules', fish = 'caspules',
    quality = 'quality_modules',
    space = 'space_platform',
    vulcanus = 'planetary_buildings', fulgora = 'planetary_buildings', gleba = 'planetary_buildings',
}

local cat_chains = {}      -- cat -> { chain 符号，链首出现序 }
local chain_items = {}     -- chain -> { node, ... }（tier 升序）
local CAT_N = {}           -- cat -> 件数
local TOTAL_NODES = 0
-- 买满一遍的最低累计花销（显示用）：每件＝max(UNLOCK_SPEND, 下限档)；取价失败件不计。
local TOTAL_UNLOCK_COST = 0
for _, node in ipairs(GameCoinNodes.list) do
    TOTAL_NODES = TOTAL_NODES + 1
    local d = GameCoinNodes.store_deal(GameCoinNodes.get_item_value(node.item))
    if d then
        TOTAL_UNLOCK_COST = TOTAL_UNLOCK_COST + math.max(GameCoinNodes.UNLOCK_SPEND, d.pay)
    end
    local cat = CHAIN_CAT[node.chain]
    if not cat then
        -- 结构性不一致＝内部逻辑错误：加载期抛、不静默（运行期外部数据缺失才走兜底面）
        error('[game_coin_shop] node ' .. node.id .. ' chain ' .. node.chain .. ' has no category mapping')
    end
    local items = chain_items[node.chain]
    if not items then
        items = {}
        chain_items[node.chain] = items
        cat_chains[cat] = cat_chains[cat] or {}
        table.insert(cat_chains[cat], node.chain)
    end
    table.insert(items, node)
    CAT_N[cat] = (CAT_N[cat] or 0) + 1
end
for _, items in pairs(chain_items) do
    table.sort(items, function(a, b) return a.tier < b.tier end)
end

-- 前置件反查（检视台/状态句/拒单话术共用）
local prev_node_of = {}
for _, node in ipairs(GameCoinNodes.list) do
    if node.prev then
        prev_node_of[node.id] = GameCoinNodes.by_id[node.prev]
    end
end

-- ===================== 账本读取（写回前先 or {} 回填；只读面 nil 兜底不回填） =====================
local function ledger()
    local map = Diff.get()
    map.game_coin = map.game_coin or {}
    map.game_coin_nodes = map.game_coin_nodes or {}
    map.game_coin_spent = map.game_coin_spent or {}
    map.game_coin_granted = map.game_coin_granted or {}
    map.game_coin_ui = map.game_coin_ui or {}
    return map
end

local function balance_of(map, pname)
    return map.game_coin[pname] or 0
end

local function layers_table(map, pname)
    map.game_coin_nodes[pname] = map.game_coin_nodes[pname] or {}
    return map.game_coin_nodes[pname]
end

local function spent_table(map, pname)
    map.game_coin_spent[pname] = map.game_coin_spent[pname] or {}
    return map.game_coin_spent[pname]
end

-- 下限档真值源＝game_coin_nodes.store_deal（pay＝max(1,ceil(现价/50))）
local function deal_of(node)
    return GameCoinNodes.store_deal(GameCoinNodes.get_item_value(node.item))
end

-- 解锁进度钳值对（min(spent,线), 线）：全文件判定/话术同源，解锁线变更只动 UNLOCK_SPEND 一处。
local UNLOCK_LINE = GameCoinNodes.UNLOCK_SPEND
local function prog_clamp(spent_k)
    return math.min(spent_k, UNLOCK_LINE)
end

-- ===================== 纯逻辑 =====================
-- 整付派生：M.paid_deal(k, 现价) → { k=实付枚, paid_gold=k×50, qty=floor(k×50÷现价), change=k×50−qty×现价 }
-- 预览与成交共用本函数＝两处防漂移收口；无效入参 ⇒ nil。
-- 有界闸（外部输入边界容错，非吞内部错）：
--   ① k==math.huge 必须显式挡——floor(huge)==huge 能穿过整枚判定，后续 huge*50→inf、inf−inf*64→NaN
--     写脏货账＝静默错账（比报错更坏）；
--   ② 结果 NaN/inf（x~=x 判法）拒；
--   ③ paid_gold/qty/change 任一 ≥ 2^53（IEEE-754 双精度精确整数上界）拒——超界后不再是精确整数，
--     写进货账＝静默错账；超界 K 本无余额可付，buy 余额闸同挡，此处是纯函数自守。
function M.paid_deal(k, value)
    if type(k) ~= 'number' or k ~= math.floor(k) or k < 1 or k == math.huge then
        return nil
    end
    if type(value) ~= 'number' or value <= 0 then
        return nil
    end
    local paid_gold = k * GameCoinNodes.FACE_VALUE
    local qty = math.floor(paid_gold / value)
    local change = paid_gold - qty * value
    if paid_gold ~= paid_gold or change ~= change then
        return nil
    end
    if paid_gold >= 2 ^ 53 or qty >= 2 ^ 53 or change >= 2 ^ 53 then
        return nil
    end
    return { k = k, paid_gold = paid_gold, qty = qty, change = change }
end

-- 唯一解锁谓词：该件累计实付满线＝点亮下一级。判定依据＝历史实付（非 层数×当次价）：人工调价后
-- 下限档会漂移，用当次价反推会让已解锁随涨价退回锁定／随降价凭空点亮——违反「成交定格不回改」。
local function unlocked_by(spent, node_id)
    return (spent[node_id] or 0) >= UNLOCK_LINE
end

-- 物品显示名：运行期无 prototypes/本地化查询 API（实证）⇒ 静态按 node.loc 发引擎内建键组
-- （item-name / entity-name / equipment-name，映射真值＝_build/locale_prefix_map.json）；loc 缺按 item-name 兜底。
-- node 为 nil＝调用方违约（内部不变量）：直接索引暴露，不静默兜底。
local function item_display(node)
    local fam = node.loc or 'item-name'
    return { fam .. '.' .. node.item }
end

-- 五态判定序：取价失败/件禁用→na；前置件未满解锁线→lock；余额低于下限档→poor；else ok。
local function state_of(node, spent, bal, deal)
    if not node.enabled or not deal then
        return 'na'
    end
    if node.prev and not unlocked_by(spent, node.prev) then
        return 'lock'
    end
    if bal < deal.pay then
        return 'poor'
    end
    return 'ok'
end

local function state_sentence(node, spent, bal, deal)
    local st = state_of(node, spent, bal, deal)
    if st == 'lock' then
        local prev = prev_node_of[node.id]
        return { 'amap.game_coin_state_lock', item_display(prev),
            prog_clamp(spent[prev.id] or 0), UNLOCK_LINE }
    elseif st == 'poor' then
        return { 'amap.game_coin_state_poor', deal.pay }
    elseif st == 'na' then
        return { 'amap.game_coin_state_na' }
    end
    return { 'amap.game_coin_state_ok' }
end

local function row_tip(node, owned, deal, spent_k, sentence)
    if not deal then
        return { 'amap.game_coin_row_tip_na', item_display(node), owned, sentence }
    end
    return { 'amap.game_coin_row_tip', item_display(node), deal.pay, deal.qty, deal.change,
        prog_clamp(spent_k), UNLOCK_LINE, owned, sentence }
end

-- K 预览话术状态机（面板重建与文本活刷新共用＝单一真值源）：
-- 态序＝判定序＝优先级：非法文本→k_bad；无 deal→na；K 缺或<下限→k_below；K>余额→k_over（如实读数，
-- 点击被 buy 拒）；派生缺→k_below；else k_preview（payable＝驱动绿/橙与下单钮形态）。
local function k_preview_ls(u, deal, k, pd, spent_k, bal)
    if u.k_bad then
        return { 'amap.game_coin_k_bad' }, false
    end
    if not deal then
        return { 'amap.game_coin_buy1_na' }, false
    end
    if (not k) or k < deal.pay then
        return { 'amap.game_coin_k_below', deal.pay }, false
    end
    if k > bal then
        return { 'amap.game_coin_k_over', bal }, false
    end
    if not pd then
        return { 'amap.game_coin_k_below', deal.pay }, false
    end
    return { 'amap.game_coin_k_preview', k, pd.qty, pd.change,
        prog_clamp(spent_k + k), UNLOCK_LINE }, true
end

-- 预览派生单一函数（重建路径与 text_changed 路径共用一个表达式＝防两处漂移；
-- 件数/找零公式对任何合法 K 都成立，即便超余额态也照实读数——所见即所输，拒单真值源唯一在 M.buy）。
local function k_deal_preview(u, deal, k_sel, value)
    if u.k_bad or not deal or type(k_sel) ~= 'number' or k_sel < deal.pay then
        return nil
    end
    return M.paid_deal(k_sel, value)
end

local function ui_of(player)
    local map = ledger()
    local u = map.game_coin_ui[player.index]
    if not u then
        u = { cat = CAT_ORDER[1], filter = 'all' }
        u.sel = chain_items[cat_chains[u.cat][1]][1].id
        map.game_coin_ui[player.index] = u
    end
    return u
end

-- ===================== 写操作（闸序即契约：任一拒码＝零扣币零入账；拒单话术与码同处收口） =====================
local function refuse(player, ls, code)
    player.print(ls)
    return false, code
end

function M.buy(player, node_id, k)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local node = GameCoinNodes.by_id[node_id]
    if not node or not node.enabled then
        return refuse(player, { 'amap.game_coin_disabled', node_id or '?' }, 'DISABLED')
    end
    local value = GameCoinNodes.get_item_value(node.item)
    local deal = GameCoinNodes.store_deal(value)
    if not deal then
        return refuse(player, { 'amap.game_coin_disabled', node_id or '?' }, 'DISABLED')
    end
    -- K 定形：缺省＝下限档（两参直调回归面）；非 nil 则必须整枚≥1（非数/小数/<1＝BAD_AMOUNT，拒且不扣）。
    -- GUI 非法文本路送 0：0<1 先命中 BAD_AMOUNT（在 K_SMALL 闸之前）。
    local kk = k
    if kk == nil then
        kk = deal.pay
    end
    if type(kk) ~= 'number' or kk ~= math.floor(kk) or kk < 1 then
        return refuse(player, { 'amap.game_coin_bad_amount', tostring(k) }, 'BAD_AMOUNT')
    end
    if kk < deal.pay then
        return refuse(player, { 'amap.game_coin_k_small', kk, deal.pay }, 'K_SMALL')
    end
    -- 先算后扣：paid_deal 对异常入参回 nil＝闸门，绝无「扣了币没到账」半态
    local pd = M.paid_deal(kk, value)
    if not pd then
        return refuse(player, { 'amap.game_coin_bad_amount', tostring(k) }, 'BAD_AMOUNT')
    end
    local map = ledger()
    local pname = player.name
    local spent = map.game_coin_spent[pname] or {}
    if node.prev and not unlocked_by(spent, node.prev) then
        local prev = prev_node_of[node.id]
        return refuse(player, { 'amap.game_coin_prev_locked', item_display(prev),
            prog_clamp(spent[node.prev] or 0), UNLOCK_LINE }, 'PREV')
    end
    local bal = balance_of(map, pname)
    if kk > bal then
        return refuse(player, { 'amap.game_coin_no_money', bal, kk }, 'NO_MONEY')
    end
    map.game_coin[pname] = bal - kk
    local layers = layers_table(map, pname)
    layers[node.id] = (layers[node.id] or 0) + 1
    local spent_t = spent_table(map, pname)
    local spent_before = spent_t[node.id] or 0
    spent_t[node.id] = spent_before + kk
    -- 货账定格：本次所得件数/找零永久累进每局发放包；成交时读现价一次，此后调价不回改
    map.game_coin_granted[pname] = map.game_coin_granted[pname] or {}
    local gt = map.game_coin_granted[pname]
    gt[node.id] = gt[node.id] or { items = 0, gold = 0 }
    gt[node.id].items = gt[node.id].items + pd.qty
    gt[node.id].gold = gt[node.id].gold + pd.change
    -- 解锁瞬间判定：was/now 都从局部变量算、不回读表——spent 与 spent_t 可能同引用，写回后读表＝拿到新值，
    -- was 失真⇒「下一级已点亮」话术永不触发。
    local was_unlocked = spent_before >= UNLOCK_LINE
    local now_unlocked = spent_t[node.id] >= UNLOCK_LINE
    local unlocked_now = unlocked_by(spent_t, node.id)   -- 面板统一显示口径＝账本现值（与 state_of/账本条同源）
    if (not was_unlocked) and now_unlocked then
        player.print({ 'amap.game_coin_chain_unlocked', item_display(node) })
    end
    -- 到账话术（11 参数，与 locale 模板严格对位：__1__=物品 __2__=付K __3__=得件 __4__=找零 __5__=累计次数
    --   __6__/__7__=进度钳值 __8__=解锁句 __9__=余额 __10__/__11__=货账累计件/金）
    player.print({ 'amap.game_coin_bought_ok', item_display(node), kk, pd.qty, pd.change,
        layers[node.id],
        prog_clamp(spent_t[node.id]), UNLOCK_LINE,
        (unlocked_now and { 'amap.game_coin_bought_unlocked' } or { 'amap.game_coin_bought_locked' }),
        bal - kk, gt[node.id].items, gt[node.id].gold })
    return true, 'OK'
end

-- 经验兑换：rpg 表未就绪＝NO_RPG（拒兑不扣币——两顶闸判据依赖 level，缺 level 时放行＝扣币后 gain_xp
-- 行为不可知，扣与不扣都无依据，故拒；文案走静默+log，不新增 locale 键）；到顶（硬顶/赛季软顶）任一
-- 命中＝拒且未扣；余额不足拒、不部分扣。
function M.exchange_xp(player)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local map = ledger()
    local pname = player.name
    local bal = balance_of(map, pname)
    if bal < XP_COST_COINS then
        return refuse(player, { 'amap.game_coin_no_money', bal, XP_COST_COINS }, 'NO_MONEY')
    end
    local rpg_t = Rpg.get_value_from_player(player.index)
    if type(rpg_t) ~= 'table' or not rpg_t.level then
        log('[game_coin_shop] exchange_xp NO_RPG player=' .. pname .. ' rpg_table=' .. type(rpg_t))
        return false, 'NO_RPG'
    end
    if not Rpg.experience_levels[rpg_t.level + 1] then
        return refuse(player, { 'amap.game_coin_xp_capped' }, 'CAPPED')
    end
    if Rpg.level_limit_exceeded(player) then
        return refuse(player, { 'amap.game_coin_xp_capped_season', Rpg.level_limit_exceeded(player, true) }, 'CAPPED_SEASON')
    end
    map.game_coin[pname] = bal - XP_COST_COINS
    Rpg.gain_xp(player, XP_GAIN_AMOUNT, true, true)
    player.print({ 'amap.game_coin_xp_done', XP_COST_COINS, XP_GAIN_AMOUNT, bal - XP_COST_COINS })
    return true, 'OK'
end

-- ===================== 版式常量 =====================
local GOLD = { r = 1.0, g = 0.81, b = 0.36 }    -- 大字金（余额/链名）
local YELLOW = { r = 1.0, g = 0.83, b = 0.47 }  -- 黄（账本小标/选中类名）
local GREY = { r = 0.55, g = 0.56, b = 0.58 }
local DIMER = { r = 0.42, g = 0.43, b = 0.45 }
local GREEN = { r = 0.49, g = 0.88, b = 0.49 }
local ORANGE = { r = 1.0, g = 0.62, b = 0.25 }
local RED = { r = 1.0, g = 0.42, b = 0.42 }
local BLUE = { r = 0.56, g = 0.78, b = 1.0 }
local STATE_FONT = { ok = GREEN, poor = RED, lock = ORANGE, na = DIMER }

local GRID_COLS = 6
local RAIL_W = 220
local INSP_W = 320
local MAIN_H = 560
local RAIL_MINI_BAR = true
local MINI_BAR_H = 6

-- GUI 实证约束（违背＝建帧中断或观感塌陷）：
--   sprite-button 的 resize_to_sprite 只能写进 add 参数表（add 后设＝报错）；stretch_image_to_widget_size
--     仅 Image 可用；badge_text 仅 tab 可用；内建样式 inner_slot_button 不存在；
--   horizontal flow 不可设 vertical_spacing（spacing 属性与 flow 方向强绑定）；
--   元素类型名＝'progressbar'（非 'progress-bar'），style='achievement_progressbar' 实证可用；
--   on_gui_click 只在可交互元素触发（裸 flow/label 收不到点击）⇒ 行级点击一律挂带 tags 的按钮；
--   选中态不追像素级描边（逐元素描边可控性弱）＝灰图（draw_grayscale_picture）＋number 角标＋tooltip 状态句
--     ＋右栏检视台集中呈现，四表达已验收；
--   取控件走 frame['a']['b'] 逐级字面量（player.gui[名] 不递归深层）；事件 handler 直接消费 event.element。
local function add_label(parent, name, key, opts)
    local l = parent.add({ type = 'label', name = name, caption = key })
    if opts then
        if opts.font then l.style.font = opts.font end
        if opts.color then l.style.font_color = opts.color end
        if opts.width then l.style.minimal_width = opts.width; l.style.maximal_width = opts.width end
        if opts.align then l.style.horizontal_align = opts.align end
        if opts.multiline then l.style.single_line = false end
        if opts.stretch then l.style.horizontally_stretchable = true; l.style.horizontal_align = 'right' end
    end
    return l
end

-- 钉尺寸＝min/max 同值（不钉＝内建样式默认宽撑破栏宽）
local function square(el, n)
    el.style.minimal_width = n; el.style.maximal_width = n
    el.style.minimal_height = n; el.style.maximal_height = n
    return el
end

local function setw(el, w)
    el.style.minimal_width = w; el.style.maximal_width = w
    return el
end

local function setbar(el, w, h)
    el.style.minimal_width = w; el.style.maximal_width = w
    el.style.height = h
    return el
end

-- ===================== 面板构建（重建数据源恒＝账本＋加载期常量；不读引擎控件自身状态） =====================

-- 账本条（钉滚动区外；横排 flow 只设 horizontal_spacing）
local function build_ledger(player, frame, map, bal)
    local pname = player.name
    local spent = map.game_coin_spent[pname] or {}
    local bar = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_ledger' })
    bar.style.horizontal_spacing = 6

    local f_bal = bar.add({ type = 'frame', direction = 'horizontal', name = 'gcs_bal', style = 'inside_shallow_frame' })
    local num = add_label(f_bal, 'gcs_bal_num', { 'amap.game_coin_balance_num', bal }, { font = 'default-large-bold', color = GOLD })
    num.style.left_padding = 6; num.style.right_padding = 6
    local txt = f_bal.add({ type = 'flow', direction = 'vertical' })
    add_label(txt, 'gcs_bal_lab', { 'amap.game_coin_balance_lab' }, { font = 'default-bold', color = YELLOW })
    add_label(txt, 'gcs_bal_sub', { 'amap.game_coin_balance_sub', WAVE_PER_COIN, GameCoinNodes.FACE_VALUE }, { font = 'default-small', color = GREY })

    local f_prog = bar.add({ type = 'frame', direction = 'vertical', name = 'gcs_prog', style = 'inside_shallow_frame' })
    f_prog.style.horizontally_stretchable = true
    local prow = f_prog.add({ type = 'flow', direction = 'horizontal', name = 'gcs_prog_row' })
    add_label(prow, 'gcs_prog_lab', { 'amap.game_coin_prog_lab' }, { font = 'default-bold' })
    -- 点亮＝该件累计实付满线（唯一谓词 unlocked_by 同源）；总花费＝历史实付求和，不随调价回改
    local lit, total_spent = 0, 0
    for _, node in ipairs(GameCoinNodes.list) do
        local s = spent[node.id] or 0
        if s > 0 then
            total_spent = total_spent + s
        end
        if unlocked_by(spent, node.id) then
            lit = lit + 1
        end
    end
    add_label(prow, 'gcs_prog_cnt', { 'amap.game_coin_prog_cnt', lit, TOTAL_NODES }, { color = GREEN }).style.left_padding = 4
    local cost = add_label(prow, 'gcs_prog_cost', { 'amap.game_coin_prog_cost', TOTAL_UNLOCK_COST, total_spent }, { font = 'default-small', color = GREY })
    cost.style.horizontally_stretchable = true; cost.style.horizontal_align = 'right'; cost.style.right_padding = 6
    local pb = f_prog.add({ type = 'progressbar', name = 'gcs_prog_bar', value = (TOTAL_NODES > 0) and (lit / TOTAL_NODES) or 0 })
    pb.style = 'achievement_progressbar'
    pb.style.horizontally_stretchable = true; pb.style.minimal_width = 240

    local f_xp = bar.add({ type = 'frame', direction = 'horizontal', name = 'gcs_xp', style = 'inside_shallow_frame' })
    add_label(f_xp, 'gcs_xp_lab', { 'amap.game_coin_xp_label', XP_COST_COINS, XP_GAIN_AMOUNT }, { color = GREY })
    f_xp.add({
        type = 'button', name = 'gcs_xp_btn', caption = { 'amap.game_coin_xp_btn' },
        tags = { game_coin_shop = true, gcs_xp = true }
    })
end

-- 左栏类别目录：每类一行＝图标 sprite-button（点击挂它——flow/label 不触发 click）＋名/计数文字＋迷你条
local function build_rail(player, frame, map)
    local spent = map.game_coin_spent[player.name] or {}
    local u = ui_of(player)
    local rail = frame.add({ type = 'scroll-pane', name = 'gcs_rail' })
    rail.style.minimal_width = RAIL_W; rail.style.maximal_width = RAIL_W
    rail.style.minimal_height = MAIN_H; rail.style.maximal_height = MAIN_H
    local list = rail.add({ type = 'flow', direction = 'vertical', name = 'gcs_rail_list' })
    list.style.vertical_spacing = 2
    for _, cat in ipairs(CAT_ORDER) do
        local chains = cat_chains[cat]
        local lit = 0
        for _, ck in ipairs(chains) do
            for _, node in ipairs(chain_items[ck]) do
                if unlocked_by(spent, node.id) then
                    lit = lit + 1
                end
            end
        end
        local selected = (cat == u.cat)
        local row = list.add({ type = 'flow', direction = 'horizontal', name = 'gcs_rail_' .. cat })
        row.style.horizontal_spacing = 4
        square(row.add({
            type = 'sprite-button', name = 'gcs_railico_' .. cat,
            style = selected and 'slot_button' or 'transparent_slot',
            sprite = 'item/' .. chain_items[chains[1]][1].item,
            tooltip = { 'amap.game_coin_rail_tip' },
            tags = { game_coin_shop = true, gcs_cat = cat }
        }), 40)
        local txt = row.add({ type = 'flow', direction = 'vertical' })
        txt.style.horizontally_stretchable = true
        add_label(txt, 'gcs_railname_' .. cat, { 'amap.game_coin_cat_' .. cat },
            { font = 'default-bold', color = selected and YELLOW or nil })
        add_label(txt, 'gcs_railmeta_' .. cat, { 'amap.game_coin_rail_meta', lit, CAT_N[cat], #chains },
            { font = 'default-small', color = GREY })
        if RAIL_MINI_BAR then
            local b = row.add({ type = 'progressbar', name = 'gcs_railbar_' .. cat, value = (CAT_N[cat] > 0) and (lit / CAT_N[cat]) or 0 })
            b.style = 'achievement_progressbar'
            setbar(b, 44, MINI_BAR_H)
        end
    end
end

local function filter_match(node, filter, purchased, spent, bal, deal)
    if filter == 'ok' then
        return state_of(node, spent, bal, deal) == 'ok'
    elseif filter == 'own' then
        return (purchased[node.id] or 0) > 0
    elseif filter == 'lock' then
        return state_of(node, spent, bal, deal) == 'lock'
    end
    return true
end

-- 中栏：当前类标题＋筛选片＋按链分行图标网格。返回过滤后件数（页脚读数＝局部传参，派生可重算值不落账本）。
local function build_center(player, frame, map)
    local purchased = map.game_coin_nodes[player.name] or {}
    local spent = map.game_coin_spent[player.name] or {}
    local bal = balance_of(map, player.name)
    local u = ui_of(player)
    local center = frame.add({ type = 'flow', direction = 'vertical', name = 'gcs_center' })
    center.style.horizontally_stretchable = true
    center.style.minimal_width = GRID_COLS * 48 + 40

    local chead = center.add({ type = 'flow', direction = 'horizontal', name = 'gcs_chead' })
    chead.style.horizontal_spacing = 4
    add_label(chead, 'gcs_cat_name', { 'amap.game_coin_cat_' .. u.cat }, { font = 'default-large-bold' })
    for _, mode in ipairs({ 'all', 'ok', 'own', 'lock' }) do
        local b = chead.add({
            type = 'button', name = 'gcs_f_' .. mode, caption = { 'amap.game_coin_f_' .. mode },
            tags = { game_coin_shop = true, gcs_filter = mode }
        })
        b.style.font = 'default-small'
        if mode == u.filter then
            b.style.font_color = YELLOW
        end
    end

    -- 先算过滤后的链分组（纯数据），页脚计数与网格共用＝一处计算两处同值
    local groups = {}
    local shown = 0
    for _, ck in ipairs(cat_chains[u.cat]) do
        local keep = {}
        for _, node in ipairs(chain_items[ck]) do
            if filter_match(node, u.filter, purchased, spent, bal, deal_of(node)) then
                table.insert(keep, node)
            end
        end
        if #keep > 0 then
            table.insert(groups, { chain = ck, items = keep })
            shown = shown + #keep
        end
    end

    local scroll = center.add({ type = 'scroll-pane', name = 'gcs_grid_scroll' })
    scroll.style.horizontally_stretchable = true; scroll.style.vertically_stretchable = true
    scroll.style.minimal_height = MAIN_H - 60
    local grid = scroll.add({ type = 'flow', direction = 'vertical', name = 'gcs_grid' })
    grid.style.vertical_spacing = 6
    for _, g in ipairs(groups) do
        local cb = grid.add({ type = 'flow', direction = 'vertical', name = 'gcs_cb_' .. g.chain })
        local head = cb.add({ type = 'flow', direction = 'horizontal', name = 'gcs_cbhead_' .. g.chain })
        add_label(head, 'gcs_chainname_' .. g.chain, { 'amap.game_coin_chain_' .. g.chain }, { font = 'default-semibold', color = GOLD })
        add_label(head, 'gcs_chainspan_' .. g.chain, { 'amap.game_coin_chain_span', #chain_items[g.chain] }, { font = 'default-small', color = GREY })
        local tbl = cb.add({ type = 'table', name = 'gcs_gridtbl_' .. g.chain, column_count = GRID_COLS })
        for _, node in ipairs(g.items) do
            local owned = purchased[node.id] or 0
            local deal = deal_of(node)
            local st = state_of(node, spent, bal, deal)
            local cell = tbl.add({
                type = 'sprite-button', name = 'gcs_cell_' .. node.id, style = 'slot_button',
                sprite = 'item/' .. node.item,
                tooltip = row_tip(node, owned, deal, spent[node.id] or 0, state_sentence(node, spent, bal, deal)),
                tags = { game_coin_shop = true, gcs_select = node.id }
            })
            if owned > 0 then
                cell.number = owned
            end
            if st == 'lock' then
                cell.style.draw_grayscale_picture = true
            end
        end
    end
    return shown
end

-- 右栏检视台：选中件大图标＋键值表＋解锁进度条＋K 选择器＋本链横条＋下单钮。只读账本，现读现画。
-- K 草稿钳形＝不抬不压：重建只把「非数值草稿」初始化到下限档（缺省值非抬手）；上下限越界一律
-- 如实保留，由预览 k_below/k_over 如实表达、buy 拒单兜底（拒单真值源唯一在 M.buy，UI 不另立判定）。
local function build_inspect(player, insp, map)
    local purchased = map.game_coin_nodes[player.name] or {}
    local spent = map.game_coin_spent[player.name] or {}
    local bal = balance_of(map, player.name)
    local u = ui_of(player)
    local node = GameCoinNodes.by_id[u.sel] or chain_items[cat_chains[u.cat][1]][1]
    u.sel = node.id   -- 选中件非法（换世界/异常残留）＝自愈回写当前类首件
    local cat = CHAIN_CAT[node.chain]
    local deal = deal_of(node)
    local st = state_of(node, spent, bal, deal)
    local owned = purchased[node.id] or 0
    local spent_k = spent[node.id] or 0
    local unlocked = unlocked_by(spent, node.id)

    local ihead = insp.add({ type = 'flow', direction = 'horizontal', name = 'gcs_ihead' })
    add_label(ihead, 'gcs_detail_lab', { 'amap.game_coin_detail' }, { font = 'default-bold', color = YELLOW })
    add_label(ihead, 'gcs_detail_where', { 'amap.game_coin_inspect_where',
        { 'amap.game_coin_chain_' .. node.chain }, { 'amap.game_coin_cat_' .. cat } },
        { font = 'default-small', color = GREY, stretch = true })

    local body = insp.add({ type = 'flow', direction = 'vertical', name = 'gcs_ibody' })
    body.style.vertical_spacing = 6

    local irow = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_iiconrow' })
    -- 大图标＝72 槽；resize_to_sprite 进 add 参数表（add 后设＝报错）；不用 stretch（仅 Image 可用）
    local big = square(irow.add({ type = 'sprite-button', name = 'gcs_insp_icon', style = 'slot_button',
        sprite = 'item/' .. node.item, enabled = false, resize_to_sprite = false }), 72)
    if st == 'lock' then
        big.style.draw_grayscale_picture = true
    end
    local inamof = irow.add({ type = 'flow', direction = 'vertical' })
    add_label(inamof, 'gcs_iname', item_display(node), { font = 'default-large-bold' })
    add_label(inamof, 'gcs_iinternal', node.item, { font = 'default-small', color = DIMER })

    local kf = body.add({ type = 'frame', direction = 'vertical', style = 'deep_frame_in_shallow_frame' })
    local kv = kf.add({ type = 'table', name = 'gcs_insp_kv', column_count = 2 })
    kv.style.cell_padding = 2
    -- 两列各钉 maximal_width＋折行：value 列不钉＝长文案右缘被裁（真机教训）
    local function kv_row(key_name, key_ls, val_name, val_ls, color)
        local kl = kv.add({ type = 'label', name = key_name, caption = key_ls })
        kl.style.font = 'default-small'
        kl.style.font_color = GREY
        kl.style.left_padding = 2
        kl.style.single_line = false
        kl.style.maximal_width = 84
        local vl = kv.add({ type = 'label', name = val_name, caption = val_ls })
        vl.style.font = 'default-small'
        vl.style.single_line = false
        vl.style.maximal_width = 180
        if color then
            vl.style.font_color = color
        end
    end
    kv_row('k_tier', { 'amap.game_coin_inspect_tier_lab' }, 'v_tier', { 'amap.game_coin_inspect_tier', node.tier, #chain_items[node.chain] })
    local prev = prev_node_of[node.id]
    kv_row('k_pre', { 'amap.game_coin_inspect_prereq_lab' }, 'v_pre',
        prev and { 'amap.game_coin_inspect_prereq', item_display(prev),
            prog_clamp(spent[prev.id] or 0), UNLOCK_LINE }
        or { 'amap.game_coin_inspect_none' },
        st == 'lock' and ORANGE or nil)
    kv_row('k_sta', { 'amap.game_coin_inspect_status_lab' }, 'v_sta', state_sentence(node, spent, bal, deal), STATE_FONT[st])
    -- 明码标价行：付 pay 枚(paid_gold 金) → 得 qty 件/局＋找零 change 金（参数序与模板严格对位）
    kv_row('k_price', { 'amap.game_coin_inspect_price_lab' }, 'v_price',
        deal and { 'amap.game_coin_inspect_deal', deal.pay, deal.paid_gold, deal.qty, deal.change }
            or { 'amap.game_coin_grant_na' }, GREEN)
    kv_row('k_prog', { 'amap.game_coin_inspect_prog_lab' }, 'v_prog',
        { 'amap.game_coin_inspect_prog', prog_clamp(spent_k), UNLOCK_LINE, owned },
        unlocked and GREEN or (spent_k > 0 and BLUE or nil))
    local anchor = GameCoinNodes.get_item_value(node.item)
    kv_row('k_anchor', { 'amap.game_coin_inspect_anchor_lab' }, 'v_anchor',
        anchor and { 'amap.game_coin_inspect_anchor', anchor } or { 'amap.game_coin_grant_na' })

    local prow2 = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_unlock_row' })
    local ub = prow2.add({ type = 'progressbar', name = 'gcs_unlock_bar',
        value = prog_clamp(spent_k) / UNLOCK_LINE })
    ub.style = 'achievement_progressbar'
    ub.style.horizontally_stretchable = true; ub.style.minimal_width = 200; ub.style.height = 8

    -- ===== K 选择器（整付数量草稿）=====
    u.k_bad = false
    if not deal then
        u.k_sel = nil
    elseif type(u.k_sel) ~= 'number' then
        u.k_sel = deal.pay
    end
    local k_pd = k_deal_preview(u, deal, u.k_sel, GameCoinNodes.get_item_value(node.item))
    local krow = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_k_row' })
    krow.style.horizontal_spacing = 4
    add_label(krow, 'gcs_k_lab', { 'amap.game_coin_k_lab' }, { font = 'default-small', color = YELLOW })
    setw(krow.add({ type = 'button', name = 'gcs_k_down', caption = '-', tooltip = { 'amap.game_coin_k_step_tip' },
        tags = { game_coin_shop = true, gcs_kstep = -1 } }), 34)
    -- field_flags 不设：'numeric' 无场景内实证先例（LuaStyle/控件属性纪律），非法文本已由 k_bad 闸全权处理。
    setw(krow.add({ type = 'textfield', name = 'gcs_k_input',
        text = u.k_sel and tostring(u.k_sel) or '',
        tags = { game_coin_shop = true, gcs_k_input = true } }), 56)
    setw(krow.add({ type = 'button', name = 'gcs_k_up', caption = '+', tooltip = { 'amap.game_coin_k_step_tip' },
        tags = { game_coin_shop = true, gcs_kstep = 1 } }), 34)
    -- 预设档独立第二行：单条 horizontal flow 不折行，与第一行共挤＝右侧钮落面板缘外不可点（真机实证）。
    -- 钮钉宽 62：四钮 62×4＋间距 4×3＝260 < 320 栏内宽（内建 button 默认 80，不钉溢出）。
    local krow2 = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_k_preset_row' })
    krow2.style.horizontal_spacing = 4
    for _, p in ipairs({
        { name = 'gcs_k_preset_min', caption = { 'amap.game_coin_k_preset_min' }, val = 'min' },
        { name = 'gcs_k_preset_5', caption = '5', val = 5 },
        { name = 'gcs_k_preset_10', caption = '10', val = 10 },
        { name = 'gcs_k_preset_all', caption = { 'amap.game_coin_k_preset_all' }, val = 'all' },
    }) do
        setw(krow2.add({ type = 'button', name = p.name, caption = p.caption,
            tags = { game_coin_shop = true, gcs_kset = p.val } }), 62)
    end
    local kpv_ls, kpv_ok = k_preview_ls(u, deal, u.k_sel, k_pd, spent_k, bal)
    add_label(body, 'gcs_k_preview', kpv_ls,
        { font = 'default-semibold', color = kpv_ok and GREEN or ORANGE, multiline = true }).style.left_padding = 2

    -- 本链横条：链内每件 30×30 sprite-button＋箭头；点击＝选中（tags.gcs_select）
    local line = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_chainline' })
    line.style.horizontal_spacing = 2
    for i, cn in ipairs(chain_items[node.chain]) do
        if i > 1 then
            line.add({ type = 'label', caption = '›' }).style.font_color = GREY
        end
        local cowned = purchased[cn.id] or 0
        local cdeal = deal_of(cn)
        local cst = state_of(cn, spent, bal, cdeal)
        local mini = square(line.add({
            type = 'sprite-button', name = 'gcs_cline_' .. cn.id, style = 'slot_button',
            sprite = 'item/' .. cn.item,
            tooltip = row_tip(cn, cowned, cdeal, spent[cn.id] or 0, state_sentence(cn, spent, bal, cdeal)),
            tags = { game_coin_shop = true, gcs_select = cn.id }
        }), 30)
        if cowned > 0 then
            mini.number = cowned
        end
        if cst == 'lock' then
            mini.style.draw_grayscale_picture = true
        end
    end

    -- 下单钮：钮面随当前 K 现读；非可成交态回落下限档口径；仅 lock/na 置灰。
    -- poor/超余额/非法文本保持可点——点击进 M.buy 真拒＋聊天提示（真实下单路径唯一真值源在 buy）。
    local buy_caption
    if not deal then
        buy_caption = { 'amap.game_coin_buy1_na' }
    elseif kpv_ok then
        buy_caption = { 'amap.game_coin_buy_k', u.k_sel, k_pd.qty, k_pd.change }
    else
        buy_caption = { 'amap.game_coin_buy1', deal.pay, deal.qty, deal.change }
    end
    local buy = body.add({
        type = 'button', name = 'gcs_buy_' .. node.id,
        caption = buy_caption,
        tags = { game_coin_shop = true, gcs_buy = node.id }
    })
    buy.style.font = 'default-bold'
    if st == 'lock' then
        buy.enabled = false
        -- st=='lock' 由 node.prev 未满解锁线推出 ⇒ prev 必非 nil（state_of 判定序为证）
        buy.tooltip = { 'amap.game_coin_prev_locked', item_display(prev),
            prog_clamp(spent[prev.id] or 0), UNLOCK_LINE }
    elseif st == 'na' then
        buy.enabled = false
    end

    -- 尾提示：声明属性点零入口（本模块无任何属性点分配/出售路径）
    add_label(body, 'gcs_ihint', { 'amap.game_coin_inspect_hint' }, { font = 'default-small', color = GREY, multiline = true })
end

-- 页脚：shown＝build_center 局部传参（派生可重算值，不进账本）
local function build_foot(player, frame, map, u, shown)
    local bal = balance_of(map, player.name)
    local foot = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_foot' })
    add_label(foot, 'gcs_foot_cnt', { 'amap.game_coin_shown', shown, CAT_N[u.cat] }, { font = 'default-small', color = GREY })
    local tip = add_label(foot, 'gcs_foot_tip', { 'amap.game_coin_foot_b' }, { font = 'default-small', color = DIMER })
    tip.style.horizontally_stretchable = true
    tip.style.left_padding = 8
    add_label(foot, 'gcs_foot_bal', { 'amap.game_coin_balance', bal }, { font = 'default-small', color = GREY })
    foot.add({
        type = 'button', name = 'gcs_close2', caption = { 'amap.game_coin_close_btn' },
        tags = { game_coin_shop = true, gcs_close = true }
    })
end

local function build_body(player, frame)
    local map = ledger()
    local bal = balance_of(map, player.name)
    local u = ui_of(player)

    -- 标题栏：frame_title＋draggable_space＋frame_action_button 关闭钮（项目同款观感）
    local titlebar = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_titlebar' })
    titlebar.add({ type = 'label', name = 'gcs_title', style = 'frame_title', caption = { 'amap.game_coin_shop_title' }, ignored_by_interaction = true })
    local drag = titlebar.add({ type = 'empty-widget', style = 'draggable_space', ignored_by_interaction = true })
    drag.style.horizontally_stretchable = true
    titlebar.add({
        type = 'sprite-button', name = 'gcs_close_btn', style = 'frame_action_button',
        mouse_button_filter = { 'left' }, sprite = 'utility/close',
        hovered_sprite = 'utility/close_fat', clicked_sprite = 'utility/close_fat',
        tooltip = { 'amap.game_coin_close_tip' },
        tags = { game_coin_shop = true, gcs_close = true }
    })

    build_ledger(player, frame, map, bal)

    local main = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_main' })
    main.style.minimal_height = MAIN_H; main.style.horizontal_spacing = 6
    build_rail(player, main, map)
    local shown = build_center(player, main, map)
    local insp = main.add({ type = 'frame', direction = 'vertical', name = 'gcs_insp', style = 'inside_shallow_frame' })
    insp.style.minimal_width = INSP_W; insp.style.maximal_width = INSP_W
    build_inspect(player, insp, map)

    build_foot(player, frame, map, u, shown)
end

function M.refresh(player)
    if not player or not player.valid then
        return
    end
    local frame = player.gui.screen[SHOP_FRAME]
    if not frame or not frame.valid then
        return
    end
    frame.clear()
    build_body(player, frame)
end

-- 选中件局部刷新：点格只重建右栏（网格不闪）。取控件走字面量逐级路径（player.gui[名] 不递归深层）。
local function refresh_selection(player)
    local frame = player.gui.screen[SHOP_FRAME]
    if not frame or not frame.valid then
        return
    end
    local insp = frame['gcs_main'] and frame['gcs_main']['gcs_insp']
    if insp and insp.valid then
        local map = ledger()
        insp.clear()
        build_inspect(player, insp, map)
    end
end

function M.open_or_refresh(player)
    if not player or not player.valid then
        return
    end
    local frame = player.gui.screen[SHOP_FRAME]
    if frame and frame.valid then
        M.refresh(player)
        return
    end
    frame = player.gui.screen.add({ type = 'frame', name = SHOP_FRAME, direction = 'vertical' })
    -- 面板下移：y＝顶栏之下；x＝按玩家 display_resolution 居中，钳 ≥0（窄屏取 0）
    local res = player.display_resolution
    local x = math.max(0, math.floor(((res and res.width or 1440) - PANEL_EST_WIDTH) / 2))
    frame.location = { x = x, y = PANEL_TOP_Y }
    M.refresh(player)
end

function M.close(player)
    if not player or not player.valid then
        return
    end
    local frame = player.gui.screen[SHOP_FRAME]
    if frame and frame.valid then
        frame.destroy()
    end
end

-- ===================== GUI 事件（加载期注册、两参、不带 filters；分派序＝契约：
-- 顶栏入口钮按名拦截（无 tags）必须排 tags 归属守卫之前，其余 tags 面顺序即行为） =====================
-- ⚠ 前向声明：on_gui_click 内调用 step_k/set_k（Lua local 可见性＝定义在后则编译成全局引用，运行 nil 调用崩）
local step_k, set_k

-- 重建右栏共用前置/后置（step_k/set_k 两入口取数与重建同形＝防漂移收口；中段语义各异不合并）
local function k_draft_prepared(player)
    local frame = player.gui.screen[SHOP_FRAME]
    if not frame or not frame.valid then
        return nil
    end
    local u = ui_of(player)
    local node = GameCoinNodes.by_id[u.sel]
    if not node then
        return nil
    end
    local deal = deal_of(node)
    if not deal then
        return nil
    end
    return frame, u, deal, ledger()
end

local function rebuild_right_column(frame, player, map)
    local insp = frame['gcs_main'] and frame['gcs_main']['gcs_insp']
    if insp and insp.valid then
        insp.clear()
        build_inspect(player, insp, map)
    end
end

step_k = function(player, delta)
    local frame, u, deal, map = k_draft_prepared(player)
    if not frame then
        return
    end
    -- 基准＝数值草稿否则下限档；结果不钳上下限（越界由预览如实表达、buy 拒单兜底）
    local base = (type(u.k_sel) == 'number') and u.k_sel or deal.pay
    u.k_sel = base + delta
    u.k_bad = false
    rebuild_right_column(frame, player, map)
end

set_k = function(player, preset)
    local frame, u, deal, map = k_draft_prepared(player)
    if not frame then
        return
    end
    local bal = balance_of(map, player.name)
    local nk
    if preset == 'min' then
        nk = deal.pay
    elseif preset == 'all' then
        -- 如实取余额（bal<下限时落 bal）：所见即所输，点击被 buy 拒（NO_MONEY），不偷偷抬到下限
        nk = bal
    else
        nk = tonumber(preset) or deal.pay
    end
    u.k_sel = nk
    u.k_bad = false
    rebuild_right_column(frame, player, map)
end

local function on_gui_click(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    -- 顶栏入口按钮（gui.lua 建、无 tags）：按名寻址开/关面板。此分支必须在 tags 守卫之前。
    if element.name == 'game_coin_shop_top_button' then
        local player = game.get_player(event.player_index)
        if not (player and player.valid) then
            return
        end
        if player.gui.screen[SHOP_FRAME] then M.close(player) else M.open_or_refresh(player) end
        return
    end
    local tags = element.tags or {}
    if not tags.game_coin_shop then
        return
    end
    local player = game.get_player(event.player_index)
    if not (player and player.valid) then
        return
    end
    if tags.gcs_close then
        M.close(player)
        return
    end
    if tags.gcs_xp then
        M.exchange_xp(player)
        M.refresh(player)
        return
    end
    if tags.gcs_cat then
        local u = ui_of(player)
        u.cat = tags.gcs_cat
        u.filter = 'all'
        u.sel = chain_items[cat_chains[u.cat][1]][1].id
        u.k_sel = nil   -- 换类＝选中件复位链首、草稿复位（不同件下限各异，带旧 K 无意义）
        M.refresh(player)
        return
    end
    if tags.gcs_filter then
        local u = ui_of(player)
        u.filter = tags.gcs_filter
        M.refresh(player)
        return
    end
    if tags.gcs_select then
        local u = ui_of(player)
        if u.sel ~= tags.gcs_select then
            u.sel = tags.gcs_select
            u.k_sel = nil   -- 换件＝草稿复位（下限档随件变）
            refresh_selection(player)
        end
        return
    end
    if tags.gcs_kstep then
        step_k(player, tags.gcs_kstep)
        return
    end
    if tags.gcs_kset ~= nil then
        set_k(player, tags.gcs_kset)
        return
    end
    if tags.gcs_buy then
        -- 文本非法态下单＝如实送 0 枚 ⇒ BAD_AMOUNT 拒（所见即所买，不偷偷回落下限档成交）；
        -- 合法草稿＝当前 K。
        local u2 = ui_of(player)
        M.buy(player, tags.gcs_buy, u2.k_bad and 0 or u2.k_sel)
        M.refresh(player)
        return
    end
end

-- K 输入框实时校验＋活刷新。取值直接消费 event.element（引擎给源控件），不 player.gui[名] 反查。
-- 整枚解析＝tonumber＋floor 相等判定：不用 string.format('%d')——其取整行为随 Lua 版本漂移
-- （Factorio 内嵌 5.2 与静态尺 5.4 不同形）；小数/非数/NaN 一律非法（k_bad），不静默四舍五入。
-- 合法＝max(0, num) 落草稿、不钳上下限（所见即所输；负数整枚 floor 相等⇒落 0）。
-- 活刷新只改预览行＋下单钮 caption 两控件、不重建右栏：重建＝输入框失焦＝打字中断；
-- 面成本远低于一次 refresh_selection，无需防抖（text_changed 只在字符实变时触发；加计时器＝新增注册面）。
local function on_gui_text_changed(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    local tags = element.tags or {}
    if not (tags.game_coin_shop and tags.gcs_k_input) then
        return
    end
    local player = game.get_player(event.player_index)
    if not (player and player.valid) then
        return
    end
    local frame = player.gui.screen[SHOP_FRAME]
    if not frame or not frame.valid then
        return
    end
    local u = ui_of(player)
    local node = GameCoinNodes.by_id[u.sel]
    if not node then
        return
    end
    local deal = deal_of(node)
    local num = tonumber(element.text)
    if not num or num ~= num or num ~= math.floor(num) then
        u.k_bad = true
    else
        u.k_bad = false
        u.k_sel = math.max(0, num)
    end
    -- 逐控件引用走字面量逐级路径 frame→gcs_main→gcs_insp→gcs_ibody（深层不递归）
    local insp = frame['gcs_main'] and frame['gcs_main']['gcs_insp']
    if not (insp and insp.valid) then
        return
    end
    local body = insp['gcs_ibody']
    if not (body and body.valid) then
        return
    end
    local pv = body['gcs_k_preview']
    if not (pv and pv.valid) then
        return
    end
    local map = ledger()
    local bal = balance_of(map, player.name)
    local spent = map.game_coin_spent[player.name] or {}
    local spent_k = spent[node.id] or 0
    local k_pd = k_deal_preview(u, deal, u.k_sel, GameCoinNodes.get_item_value(node.item))
    local pv_ls, pv_ok = k_preview_ls(u, deal, u.k_sel, k_pd, spent_k, bal)
    pv.caption = pv_ls
    pv.style.font_color = pv_ok and GREEN or ORANGE
    local buy = body['gcs_buy_' .. node.id]
    if buy and buy.valid then
        if not deal then
            buy.caption = { 'amap.game_coin_buy1_na' }
        elseif u.k_bad then
            -- 钮面＝非法输入话术（与预览行同句）：点击送 0＝BAD_AMOUNT 拒——钮讲什么、点了就拒什么
            buy.caption = { 'amap.game_coin_k_bad' }
        elseif pv_ok then
            buy.caption = { 'amap.game_coin_buy_k', u.k_sel, k_pd.qty, k_pd.change }
        else
            buy.caption = { 'amap.game_coin_buy1', deal.pay, deal.qty, deal.change }
        end
    end
end

-- ESC/关帧：若引擎尚未销毁则补销毁（幂等）；重开走 open_or_refresh 全重建。
local function on_gui_closed(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    if element.name ~= SHOP_FRAME then
        return
    end
    local player = game.get_player(event.player_index)
    if not (player and player.valid) then
        return
    end
    local frame = player.gui.screen[SHOP_FRAME]
    if frame and frame.valid then
        frame.destroy()
    end
end

Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_gui_closed, on_gui_closed)
Event.add(defines.events.on_gui_text_changed, on_gui_text_changed)

-- 载入取证行（模块身份自证锚：读数＝frame 名/节点数/兑换率）
log('[game_coin_shop] loaded frame=' .. SHOP_FRAME .. ' nodes=' .. tostring(#GameCoinNodes.list) .. ' xp_cost=' .. XP_COST_COINS .. ' xp_gain=' .. XP_GAIN_AMOUNT)

return M
