-- maps/amap/game_coin_shop.lua — 局外商店面板（B 案「军需商店」终稿·制作人挑定 T13/T14/T16 批：店头横幅＋全宽购物进度＋
-- 左栏稀有层目录＋常驻价签格子货架（悬停多行价签卡）＋页脚收银台（含「重置已购 · 3 枚」）＋二次确认框）＋游戏币换经验口子。
-- 性质：消费侧 GUI＋函数级逻辑。零 utils/token 与 utils/global 设施（加载不占位次）；零旧档迁移；
--   零端判定分支；零随机；零运行期 require；事件面＝加载期两参 Event.add（不带 filters）。
-- 接口契约（QA 经 package.loaded['__level__/maps/amap/game_coin_shop.lua'] 直调；GUI handler 解析参数后调同名函数）：
--   M.open_or_refresh / M.refresh / M.close (player) → 无意义返回（无效 player／无帧静默）
--   M.buy(player, node_id, k) → ok, code（k 缺省＝该件下限档＝两参回归面）
--     码＝INVALID／DISABLED（不存在∨不入池（rarity≥300）∨取价 nil）／BAD_AMOUNT（非数/非整枚/<1）
--       ／K_SMALL／PREV（所在稀有度层未解锁）／NO_MONEY／OK
--   M.exchange_xp(player) → ok, code＝INVALID／NO_MONEY／NO_RPG（rpg 表未就绪＝拒兑不扣，静默+log）
--     ／CAPPED／CAPPED_SEASON／OK
--   M.paid_deal(k, value) → { k, paid_gold, qty, change } | nil（纯函数＝静态断言直调面）
--   M.reset_purchases(player) → ok, code＝INVALID／EMPTY（三本购买账全空＝「不用重置」拒绝不扣，制作人裁 Q4）
--     ／NO_MONEY（余额<3，复用现键 no_money 话术）／OK（★T16 重置销账；闸序即契约：EMPTY→NO_MONEY→执行，
--     任一拒码＝零扣币零清账，与 buy 同形无半态）
--   原子性＝任一拒码＝零扣币零入账；全部闸门排在扣与账之前，结构上不存在「扣了币没到账」半态。
-- 商店模型（买价公式唯一真值＝nodes.store_deal；层判据唯一真值＝nodes 导出面 layer_threshold／
--   open_layer_of／layer_open／total_spent_of，本文件只引用不重述公式）：每件明码标价固定＝付 ceil(现价÷50)
--   枚 → 得 floor(实付金币÷现价) 件＋找零金币，无数量输入（多买＝多点几次）；货架层＝商品自带 rarity 归层
--   （1..10；rarity≥300 不入池、不进任何层）；解锁第 k 层＝累计消费满 (k-1)×10 枚，数据源＝game_coin_spent
--   全表求和（含旧账/孤儿键，防调价回改：只读历史消费，与当次价无关）；层内商品无逐件前置，随便买，
--   大额单笔可一次越多层；所得成交时按现价定格进货账，此后调价不回改。
-- 重置已购语义（requirements §7＋推导稿 §2；销账非退款）：余额−3（手续费不退、不计入任何购物账）；
--   三本购买账（game_coin_nodes 次数／game_coin_spent 累计实付含旧链孤儿键／game_coin_granted 货账）整表清空；
--   累计兑换经验 game_coin_xp_total 一并清零（制作人裁定；已入账 rpg 经验不扣回、兑换所花币不退）；
--   稀有度层随 spent 清空自然回落到只剩第 1 层（派生值不单独存账）；面板层指针强制回 1；
--   本局车内已装货物不回收（发放读发车当时账）；记波结算（game_coin_waves／diff earning 侧）不动。
-- 账本（Diff.get() 现读＋or {} 回填骨架＝零迁移形状；只读面 nil 兜底不回填）：
--   game_coin[玩家名]＝余额枚；game_coin_nodes[名][id]＝每件累计购买次数（发放资格＋已购角标，不参与解锁判定）；
--   game_coin_spent[名][id]＝每件累计消费枚（层推进唯一数据源）；game_coin_granted[名][id]＝{items,gold}
--   （货账，外部读者＝tank.lua 发放段）；game_coin_xp_total[名]＝累计兑换经验（★T14 制作人获准新增键，上线起算，
--   历史兑换零记录不回补；exchange_xp 成功路径 +15，重置清 0，兑换不计入层推进）；
--   game_coin_ui[player.index]＝{ layer, confirm_reset }（跨帧交互态，索引＝index 非 name；旧档残留的
--   cat/sel/filter/k_sel/k_bad 字段不读、不清洗、不折算）。
-- 界面态自愈（读侧逐字段校验，只动界面指针、不碰账本数据）：ui 无 layer 或非 1..10 整数→取 1；
--   confirm_reset 非严格 true→归 nil。二次确认框（★T16）＝player.gui.screen 独立帧＋location 居中（同屏
--   浮框先例＝开局职业选择 choise_zhiye_frame；2.1 的 screen 层压在 center 层之上，center 框会被本面板
--   盖死＝T17_SHOTS3 实证；无 open_dialog 先例→纯 frame.add 实证原语）；其开合态＝
--   u.confirm_reset（复制账本界面态，同 u.layer 先例），显隐由 refresh 统一收口，零端私有可变状态。
--   「GUI 面仅面对已开层」不变量由写入面结构保证：layer 唯一交互写点＝左栏开层行（锁定层图标 disabled
--   收不到点击），层只开不关，当前层必为开层；重置成功路径强制 layer=1。
-- 界面（2026-10-12 B 案终稿，设计真值＝_scratch\商店重设计-UI稿\v2\方案B-军需商店.html＋交付包-★T13/T14/T16）：
--   店头横幅（店名＋标语｜钱包芯片｜兑换组＋「累计兑换经验 N」常驻小字）→ 全宽购物进度条 →
--   左栏 10 层货架牌（选中层＝高亮图标＋绿条；开层非选中不画条、锁定层画橙条＋「还差 N 枚解锁」＝稿 ⑥ 新决定）→
--   右侧 8 列 64px 大格货架（槽下常驻价签：金＝买得起／红＝不够，重建时逐格按余额定色＝稿 ⑨；
--   悬停＝多行价签卡（名/付→得＋找零/已买次数或还没买过/点击指令）；槽位 number 角标＝已购次数、
--   secondary_number＝本次可得件数（★T19 ③：其正上方））；
--   空位补整行＝无 sprite、enabled=false 的 slot_button＝稿 ⑧）→
--   主排右侧常驻第三栏「已购清单」（★T19 ④：跨层列出买过什么＋合计行，零购买显空态）→
--   页脚收银台（本层件数｜提示句｜余额｜「重置已购 · 3 枚」金字钮（font_color＝★T17 小样实证过）｜关闭钮）。
--   点击槽位＝直接按标价购买（tags.gcs_buy＝node.id，成交反馈走聊天流＋面板全量重建；零扣币拒单照 M.buy
--   原语义）；余额不足槽位不 disable（保 tooltip 与拒单话术，设计席接口纪律）。
--   常驻价签原语（table 单元内竖排 flow［sprite-button＋label］）＝★T17 小样真机实证过
--   ＝qa/out T17_TAGPROBE 轮＋t17_probe_tag.png（建帧零错＋客户端渲染＋嵌套槽收得到复制点击派发）。
-- 面板全量重建模式沿用 frame.clear 纪律：重建数据源恒＝账本＋加载期常量，不读引擎控件自身状态。
-- 界面态一律存 game_coin_ui（复制账本），零模块级可变 local：面板每次交互 frame.clear 全量重建＝把可见树
--   写进进哈希的 GUI 序列化面，状态源若为端私有 local 则两端 VM 各持各值＝同一次复制点击建出两棵不同的树
--   ＝CRC 分叉。面板无文本框，引擎控件自身状态无读取面。
-- 顶栏入口钮 game_coin_shop_top_button 在 gui.lua（无 tags）：按名拦截必须排在 tags 归属守卫之前，否则被守卫
--   吃掉。

local Event = require 'utils.event'
local GameCoinNodes = require 'maps.amap.game_coin_nodes'
local Diff = require 'maps/amap/diff'
local Rpg = require 'modules.rpg.functions'

local SHOP_FRAME = 'game_coin_shop_frame'
local RESET_FRAME = 'game_coin_shop_reset_frame'
local XP_COST_COINS = 1
local XP_GAIN_AMOUNT = 15
local RESET_COST_COINS = 3   -- ★T16 重置手续费（制作人原话＝3 枚永久扣除；不计入任何购物账）

-- 面板落点（★T19 ② 改：贴屏幕左缘）：控件坐标/尺寸 API 在 2.1 恒 nil（无 get_positioned_rect）⇒ 定位只能
-- location＋观感实证；y＝顶栏之下（顶栏底缘实测 y≈40，＋2px 缝）；x 恒 0＝不许按屏宽估算、不做居中计算。
-- 落点只在建帧那一次写（M.refresh 走 frame.clear 全量重建、不重设 ⇒ 换层/购买/重建都不跳位）。
local PANEL_LEFT_X = 0
local PANEL_TOP_Y = 42
-- 记波门槛展示值（店头钱包副行）：结算唯一真值在 diff.lua settle_game_coin 的 /100，本行只做展示、禁作逻辑源。
local WAVE_PER_COIN = 100

local M = {}

-- ===================== 结构性不变量守卫（加载期） =====================
-- 在池节点（有价且 rarity<300，nodes.enabled 语义）必须带 1..10 的层号；缺层/越界＝nodes 构建与本文件
-- 消费失配＝结构性内部错误，加载期抛、不静默（rarity≥300 不入池是正常面，enabled=false 不到这里）。
for _, node in ipairs(GameCoinNodes.list) do
    if node.enabled then
        local k = node.layer
        if type(k) ~= 'number' or k ~= math.floor(k) or k < 1 or k > GameCoinNodes.LAYER_COUNT then
            error('[game_coin_shop] node ' .. node.id .. ' in pool but layer invalid: ' .. tostring(k))
        end
    end
end

-- ===================== 账本读取（写回前先 or {} 回填；只读面 nil 兜底不回填） =====================
local function ledger()
    local map = Diff.get()
    map.game_coin = map.game_coin or {}
    map.game_coin_nodes = map.game_coin_nodes or {}
    map.game_coin_spent = map.game_coin_spent or {}
    map.game_coin_granted = map.game_coin_granted or {}
    map.game_coin_xp_total = map.game_coin_xp_total or {}
    map.game_coin_ui = map.game_coin_ui or {}
    return map
end

local function balance_of(map, pname)
    return map.game_coin[pname] or 0
end

-- 累计兑换经验（★T14 新键；只读面 nil 兜底不回填，写点在 exchange_xp 成功路径）
local function xp_total_of(map, pname)
    return map.game_coin_xp_total[pname] or 0
end

-- 购买次数表（发放资格＋已购角标；不参与解锁判定）
local function layers_table(map, pname)
    map.game_coin_nodes[pname] = map.game_coin_nodes[pname] or {}
    return map.game_coin_nodes[pname]
end

-- 累计消费表（层推进唯一数据源；求和判据＝nodes.total_spent_of，含旧账/孤儿键）
local function spent_table(map, pname)
    map.game_coin_spent[pname] = map.game_coin_spent[pname] or {}
    return map.game_coin_spent[pname]
end

-- 三本购买账任一有记录＝「买过东西」（重置空账闸与页脚钮 tooltip／入口点击共用判据；只读，不回填骨架）
local function table_nonempty(t)
    if t then
        for _ in pairs(t) do
            return true
        end
    end
    return false
end

local function has_purchase_history(map, pname)
    return table_nonempty(map.game_coin_nodes[pname])
        or table_nonempty(map.game_coin_spent[pname])
        or table_nonempty(map.game_coin_granted[pname])
end

-- 下限档＝加载期定格值（★T30 A-1：node.deal 由 game_coin_nodes 构建循环一次定格；
-- 价格公式消费点从每次 refresh/每次点击收口成读字段——store_deal 真值源不变，取数时点挪进加载期）
local function deal_of(node)
    return node.deal
end

-- 锁定层「还差多少枚」显示值＝max(0, 门槛−累计消费)（钳 0 防负：大额越层后差额可能为负，显示与话术层
-- 不允许负数；门槛公式真值＝nodes.layer_threshold，这里只做显示钳制）
local function layer_need(k, total_spent)
    return math.max(0, GameCoinNodes.layer_threshold(k) - total_spent)
end

-- ===================== 纯逻辑 =====================
-- 整枚支付派生：M.paid_deal(k, 现价) → { k=实付枚, paid_gold=k×50, qty=floor(k×50÷现价), change=找零 }
-- 预览与成交共用本函数＝两处防漂移收口；无效入参 ⇒ nil。
-- 有界闸（外部输入边界容错，非吞内部错）：
--   ① k==math.huge 必须显式挡——floor(huge)==huge 能穿过整枚判定，后续 huge*50→inf、inf−inf*64→NaN
--     写脏货账＝静默错账（比报错更坏）；
--   ② 结果 NaN/inf（x~=x 判法）拒；
--   ③ paid_gold/qty/change 任一 ≥ 2^53（IEEE-754 双精度精确整数上界）拒——超界后不再是精确整数，
--     写进货账＝静默错账；超界支付本无余额可付，buy 余额闸同挡，此处是纯函数自守。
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

-- 物品显示名：运行期无 prototypes/本地化查询 API（实证）⇒ 静态按 node.loc 发引擎内建键组
-- （item-name / entity-name / equipment-name，映射真值＝_build/locale_prefix_map.json）；loc 缺按 item-name 兜底。
-- node 为 nil＝调用方违约（内部不变量）：直接索引暴露，不静默兜底。
local function item_display(node)
    local fam = node.loc or 'item-name'
    return { fam .. '.' .. node.item }
end

-- 悬停价签卡（B 案稿 ⑩；多行拼接＝{'', 段…, '\n', 段…} 组合形态，终观感截图复核）：
-- 名／付 X 枚→得 Y 件＋找零 Z 金（无找零变体句）／已买 N 次（未购＝「还没买过」）／末行点击指令。
-- 无价件（enabled=false 且有层号＝结构性下架面）走现键 row_tip_na 单行兜底。
local function row_tip(node, owned, deal)
    if not deal then
        return { 'amap.game_coin_row_tip_na', item_display(node), owned }
    end
    local price_line
    if deal.change > 0 then
        price_line = { 'amap.game_coin_tip_price', deal.pay, deal.qty, deal.change }
    else
        price_line = { 'amap.game_coin_tip_price_nochange', deal.pay, deal.qty }
    end
    local bought_line
    if owned > 0 then
        bought_line = { 'amap.game_coin_tip_bought', owned }
    else
        bought_line = { 'amap.game_coin_tip_none' }
    end
    return { '', item_display(node), '\n', price_line, '\n', bought_line, '\n', { 'amap.game_coin_tip_cta' } }
end

-- 界面态（game_coin_ui[player.index]＝{ layer, confirm_reset }）：读侧逐字段校验＋自愈，零清洗——旧档残留字段
-- （cat/sel/filter/k_sel/k_bad）不读不删；layer 缺失/非 1..10 整数→1；confirm_reset 非严格 true→nil。
-- 只动界面指针，不碰旧账数据。
local function ui_of(player)
    local map = ledger()
    local u = map.game_coin_ui[player.index]
    if not u then
        u = { layer = 1 }
        map.game_coin_ui[player.index] = u
        return u
    end
    if type(u.layer) ~= 'number' or u.layer ~= math.floor(u.layer)
        or u.layer < 1 or u.layer > GameCoinNodes.LAYER_COUNT then
        u.layer = 1
    end
    if u.confirm_reset ~= true then
        u.confirm_reset = nil
    end
    return u
end

-- 只读窥视界面态（帧销毁路径专用：不新建 ui 记录、不回填骨架——读侧自愈兜底；拿不到就 nil）
local function ui_peek(player)
    local map = Diff.get()
    local ui = map.game_coin_ui
    return ui and ui[player.index]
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
        return refuse(player, { 'amap.game_coin_disabled' }, 'DISABLED')
    end
    -- ★T30 A-1：value/deal 读加载期定格值（与 deal_of 同一枚 node.deal；成交仍按"定格时现价"，语义与逐次现算恒等）
    local value = node.value
    local deal = node.deal
    if not deal then
        return refuse(player, { 'amap.game_coin_disabled' }, 'DISABLED')
    end
    -- 支付枚数定形：缺省＝下限档（两参直调回归面）；非 nil 则必须整枚≥1（非数/小数/<1＝BAD_AMOUNT，拒且不扣）。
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
    -- 层闸（码名 PREV，语义＝所在稀有度层未解锁）：判据＝累计消费（含旧账键求和）未满该件所在层门槛。
    -- 门槛与开放判定唯一真值＝nodes 导出面。
    local total_before = GameCoinNodes.total_spent_of(spent)
    if not GameCoinNodes.layer_open(node.layer, total_before) then
        return refuse(player, { 'amap.game_coin_layer_required', layer_need(node.layer, total_before), node.layer }, 'PREV')
    end
    local bal = balance_of(map, pname)
    if kk > bal then
        return refuse(player, { 'amap.game_coin_no_money', bal, kk }, 'NO_MONEY')
    end
    map.game_coin[pname] = bal - kk
    local layers = layers_table(map, pname)
    layers[node.id] = (layers[node.id] or 0) + 1
    local spent_t = spent_table(map, pname)
    spent_t[node.id] = (spent_t[node.id] or 0) + kk
    -- 货账定格：本次所得件数/找零永久累进每局发放包；成交时读现价一次，此后调价不回改
    map.game_coin_granted[pname] = map.game_coin_granted[pname] or {}
    local gt = map.game_coin_granted[pname]
    gt[node.id] = gt[node.id] or { items = 0, gold = 0 }
    gt[node.id].items = gt[node.id].items + pd.qty
    gt[node.id].gold = gt[node.id].gold + pd.change
    -- 层解锁瞬间判定：was/now 都从局部变量算、不回读表——spent 与 spent_t 可能同引用，写回后重算旧值＝拿到
    -- 新值，was 失真⇒「新层已开」话术永不触发。大额单笔跨多层只报一次最高新开层（成交反馈一句话原则）。
    local total_after = GameCoinNodes.total_spent_of(spent_t)
    local now_layer = GameCoinNodes.open_layer_of(total_after)
    if now_layer > GameCoinNodes.open_layer_of(total_before) then
        player.print({ 'amap.game_coin_layer_unlocked', GameCoinNodes.layer_threshold(now_layer), now_layer })
    end
    -- 到账话术（5 参数，与 locale 模板严格对位：__1__=物品 __2__=付枚 __3__=得件 __4__=找零 __5__=余额）
    player.print({ 'amap.game_coin_bought_ok', item_display(node), kk, pd.qty, pd.change, bal - kk })
    return true, 'OK'
end

-- 经验兑换：rpg 表未就绪＝NO_RPG（拒兑不扣币——两顶闸判据依赖 level，缺 level 时放行＝扣币后 gain_xp
-- 行为不可知，扣与不扣都无依据，故拒；文案走静默+log，不新增 locale 键）；到顶（硬顶/赛季软顶）任一
-- 命中＝拒且未扣；余额不足拒、不部分扣。兑换只动余额不动 spent（非商品消费，不计入层推进）。
-- 成功路径写累计兑换经验新键（★T14：+XP_GAIN_AMOUNT，上线起算）并回执 4 参（本次枚/本次经验/累计/余额，
-- 与 locale xp_done 4 参模板严格对位＝D 工 ★T18 同批改键，调用与 cfg 同批生效）。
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
    local xp_total = xp_total_of(map, pname) + XP_GAIN_AMOUNT
    map.game_coin_xp_total[pname] = xp_total
    player.print({ 'amap.game_coin_xp_done', XP_COST_COINS, XP_GAIN_AMOUNT, xp_total, bal - XP_COST_COINS })
    return true, 'OK'
end

-- 重置已购（★T16；销账非退款，推导稿 §2＋制作人裁定）：闸序＝INVALID→EMPTY（空账拒绝不扣，Q4）→
-- NO_MONEY（余额<3 复用现键 no_money 话术，2 参原形状）→ 一口气执行：扣 3＋三本购买账整表清空＋
-- 累计兑换经验清 0（已入账 rpg 经验不扣回、兑换花的币不退）＋层指针强制回 1＋确认框态收口。
-- 稀有度层回落＝spent 清空后派生值自然回 1（不单独存账、不动派生面）；本局车内货物不回收（发放读发车
-- 当时账，Q5 默认）；记波结算/历史购买不退面零触碰。3 枚不进 spent（手续费非购物，Q3 裁定）。
function M.reset_purchases(player)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local map = ledger()
    local pname = player.name
    if not has_purchase_history(map, pname) then
        return refuse(player, { 'amap.game_coin_reset_empty' }, 'EMPTY')
    end
    local bal = balance_of(map, pname)
    if bal < RESET_COST_COINS then
        return refuse(player, { 'amap.game_coin_no_money', bal, RESET_COST_COINS }, 'NO_MONEY')
    end
    map.game_coin[pname] = bal - RESET_COST_COINS
    map.game_coin_nodes[pname] = nil
    map.game_coin_spent[pname] = nil
    map.game_coin_granted[pname] = nil
    map.game_coin_xp_total[pname] = nil
    local u = ui_of(player)
    u.layer = 1
    u.confirm_reset = nil
    player.print({ 'amap.game_coin_reset_done', bal - RESET_COST_COINS })
    return true, 'OK'
end

-- ===================== 版式常量 =====================
local GOLD = { r = 1.0, g = 0.81, b = 0.36 }    -- 大字金（余额/价签可购/重置钮字色——钮色＝★T17 小样实证）
local YELLOW = { r = 1.0, g = 0.83, b = 0.47 }  -- 黄（账本小标/选中层名）
local GREY = { r = 0.55, g = 0.56, b = 0.58 }
local DIMER = { r = 0.42, g = 0.43, b = 0.45 }
local GREEN = { r = 0.49, g = 0.88, b = 0.49 }
local ORANGE = { r = 1.0, g = 0.62, b = 0.25 }
local RED = { r = 0.95, g = 0.35, b = 0.3 }     -- 价签红＝买不起（★T17 小样实证色值渲染过）

local GRID_COLS = 8
local SLOT = 64                                  -- B 案大格（稿 ⑧：64px，弹药类小图标免眯眼）
local RAIL_W = 220
local MAIN_H = 560
local LIST_W = 214                               -- ★T19 ④ 第三栏「已购清单」宽（窄屏风险的唯一旋钮：214→按可用宽下调）

-- GUI 实证约束（违背＝建帧中断或观感塌陷）：
--   sprite-button 的 resize_to_sprite 只能写进 add 参数表（add 后设＝报错）；stretch_image_to_widget_size
--     仅 Image 可用；badge_text 仅 tab 可用；内建样式 inner_slot_button 不存在；
--   horizontal flow 不可设 vertical_spacing（spacing 属性与 flow 方向强绑定）；
--   元素类型名＝'progressbar'（非 'progress-bar'），style='achievement_progressbar' 实证可用；
--   on_gui_click 只在可交互元素触发（裸 flow/label 收不到点击）⇒ 行级点击一律挂带 tags 的按钮；
--   灰化不追像素级描边（逐元素描边可控性弱）＝draw_grayscale_picture＋number 角标＋tooltip（实证惯例，
--     锁定层行沿用）；
--   取控件走 frame['a']['b'] 逐级字面量（player.gui[名] 不递归深层）；事件 handler 直接消费 event.element；
--   table 单元内竖排 flow［sprite-button＋label］＝★T17 小样实证过（T17_TAGPROBE 轮：建帧零错＋客户端渲染
--     ＋嵌套槽收得到复制点击派发）；button/sprite-button 的 style.font_color 同轮实证过（回读逐值相等）。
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

local function stretch_space(parent, name)
    local sp = parent.add({ type = 'empty-widget', name = name, ignored_by_interaction = true })
    sp.style.horizontally_stretchable = true
    return sp
end

-- ===================== 面板构建（重建数据源恒＝账本＋加载期常量；不读引擎控件自身状态） =====================

-- 店头横幅（稿 ⑭）：店名＋副标语｜右：钱包芯片（币图＋大号金数＋标签/记波副行）＋兑换组（标签＋钮＋累计兑换小字）。
-- 币图＝内建 item/coin（base 原型实证存在）；ignored_by_interaction＝禁点面。
-- 累计兑换经验（★T14）：直读 game_coin_xp_total，零值＝更暗一档灰占位不消失（Lead 批复制定）。
local function build_banner(player, frame, snap)
    local map = snap.map
    local bal = snap.bal
    local pname = player.name
    -- inside_shallow_frame 样式两闸（T17_SLICE 两轮实证）：①只能挂 frame 元素（横排 flow 挂它＝"Style of
    --   type HorizontalFlow can't have parent style of type Frame"）；②其父元素样式型必须＝无样式
    --   flow/table（挂进带样式 frame＝"Expected Table or Flow or HorizontalFlow style type but was Frame"）。
    --   合规结构＝基线 gcs_ledger 同款：外层无样式 flow 横排，浅框芯片作 frame 挂其内。
    local banner = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_banner' })
    banner.style.horizontal_spacing = 8
    banner.style.padding = 8
    local shop = banner.add({ type = 'flow', direction = 'vertical', name = 'gcs_shop' })
    add_label(shop, 'gcs_shop_name', { 'amap.game_coin_shop_title' }, { font = 'default-large-bold', color = YELLOW })
    add_label(shop, 'gcs_slogan', { 'amap.game_coin_shop_slogan' }, { font = 'default-small', color = GREY })
    stretch_space(banner, 'gcs_banner_gap')

    -- 钱包芯片：inside_shallow_frame 样式型＝Frame，其上不可写 flow 专属属性（horizontal_spacing 等＝
    -- "Expected Table or Flow or HorizontalFlow style type but was Frame"，T17_SLICE3 实证）；间距走内层 flow。
    local chip = banner.add({ type = 'frame', direction = 'horizontal', name = 'gcs_bal', style = 'inside_shallow_frame' })
    local chipin = chip.add({ type = 'flow', direction = 'horizontal', name = 'gcs_bal_row' })
    chipin.style.horizontal_spacing = 4
    square(chipin.add({
        type = 'sprite-button', name = 'gcs_coin_ico', style = 'transparent_slot',
        sprite = 'item/coin', ignored_by_interaction = true
    }), 32)
    local num = add_label(chipin, 'gcs_bal_num', { 'amap.game_coin_balance_num', bal }, { font = 'default-large-bold', color = GOLD })
    num.style.left_padding = 2; num.style.right_padding = 2
    local txt = chipin.add({ type = 'flow', direction = 'vertical' })
    add_label(txt, 'gcs_bal_lab', { 'amap.game_coin_balance_lab' }, { font = 'default-bold', color = YELLOW })
    add_label(txt, 'gcs_bal_sub', { 'amap.game_coin_balance_sub', WAVE_PER_COIN, GameCoinNodes.FACE_VALUE }, { font = 'default-small', color = GREY })

    local xpgrp = banner.add({ type = 'flow', direction = 'vertical', name = 'gcs_xp' })
    xpgrp.style.vertical_spacing = 2
    local xprow = xpgrp.add({ type = 'flow', direction = 'horizontal', name = 'gcs_xp_row' })
    xprow.style.horizontal_spacing = 4
    add_label(xprow, 'gcs_xp_lab', { 'amap.game_coin_xp_label', XP_COST_COINS, XP_GAIN_AMOUNT }, { font = 'default-small', color = GREY })
    xprow.add({
        type = 'button', name = 'gcs_xp_btn', caption = { 'amap.game_coin_xp_btn' },
        tags = { game_coin_shop = true, gcs_xp = true }
    })
    local xpt = xp_total_of(map, pname)
    add_label(xpgrp, 'gcs_xp_total', { 'amap.game_coin_xp_total', xpt },
        { font = 'default-small', color = xpt > 0 and GREY or DIMER, align = 'center' })
end

-- 全宽购物进度条（稿 ④/⑭）：标签＋已开层数/总层数＋进度条（拉伸）＋累计花费读数（求和含旧账键＝存量消费直接计入推进）。
-- ★T30 A-3：total_spent＝build_body 入口同源快照（读数单点，三栏同一棵树同一数值只算一次）。
local function build_progress(player, frame, snap)
    local total_spent = snap.total_spent
    local open_layers = GameCoinNodes.open_layer_of(total_spent)
    local row = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_progbar' })
    row.style.horizontal_spacing = 6
    add_label(row, 'gcs_prog_lab', { 'amap.game_coin_prog_lab' }, { font = 'default-bold' })
    add_label(row, 'gcs_prog_cnt', { 'amap.game_coin_prog_cnt', open_layers, GameCoinNodes.LAYER_COUNT }, { color = GREEN })
    local pb = row.add({ type = 'progressbar', name = 'gcs_prog_bar', value = open_layers / GameCoinNodes.LAYER_COUNT })
    pb.style = 'achievement_progressbar'
    pb.style.horizontally_stretchable = true; pb.style.minimal_width = 240
    add_label(row, 'gcs_prog_cost', { 'amap.game_coin_prog_cost', total_spent }, { font = 'default-small', color = GREY, stretch = true })
end

-- 左栏货架层目录（稿 ⑥，制作人锚「左边稀有层级没有问题」）：10 层各一行＝图标 sprite-button（点击挂它——
-- flow/label 不触发 click）＋层名＋meta。开层行可点（换层）；锁定层行图标 disabled＋灰化，meta＝还差枚数。
-- 条面＝稿 ⑥ 新决定：选中层画绿满条（高亮指示）、开层非选中不画条、锁定层画橙条（进度 total/门槛）。
-- 图标＝该层首件物品图（确定性纯版式，锁定层同样显示）。
-- ★T30 A-3：total_spent/u＝build_body 入口同源快照（旧＝本栏自取一遍＋ui_of 一遍）。
local function build_rail(player, frame, snap)
    local total_spent = snap.total_spent
    local u = snap.u
    local rail = frame.add({ type = 'scroll-pane', name = 'gcs_rail' })
    rail.style.minimal_width = RAIL_W; rail.style.maximal_width = RAIL_W
    rail.style.minimal_height = MAIN_H; rail.style.maximal_height = MAIN_H
    local list = rail.add({ type = 'flow', direction = 'vertical', name = 'gcs_rail_list' })
    list.style.vertical_spacing = 2
    for k = 1, GameCoinNodes.LAYER_COUNT do
        local open = GameCoinNodes.layer_open(k, total_spent)
        local items = GameCoinNodes.by_layer[k]
        local row = list.add({ type = 'flow', direction = 'vertical', name = 'gcs_rail_L' .. k })
        row.style.vertical_spacing = 2
        local head = row.add({ type = 'flow', direction = 'horizontal', name = 'gcs_rail_head_L' .. k })
        head.style.horizontal_spacing = 4
        local selected = (k == u.layer)
        local ico = square(head.add({
            type = 'sprite-button', name = 'gcs_railico_L' .. k,
            style = selected and 'slot_button' or 'transparent_slot',
            sprite = 'item/' .. items[1].item,
            tags = { game_coin_shop = true, gcs_layer = k }
        }), 40)
        if not open then
            ico.enabled = false
            ico.style.draw_grayscale_picture = true
        end
        local txt = head.add({ type = 'flow', direction = 'vertical' })
        txt.style.horizontally_stretchable = true
        add_label(txt, 'gcs_railname_L' .. k, { 'amap.game_coin_layer_name', k },
            { font = 'default-bold', color = selected and YELLOW or (open and nil or GREY) })
        local meta
        if open then
            meta = { 'amap.game_coin_layer_items', #items }
        else
            meta = { 'amap.game_coin_layer_need', layer_need(k, total_spent) }
        end
        add_label(txt, 'gcs_railmeta_L' .. k, meta, { font = 'default-small', color = open and GREY or ORANGE })
        if selected then
            -- 选中层＝绿满条高亮指示（稿面选中行横条）
            local b = row.add({ type = 'progressbar', name = 'gcs_railbar_sel_L' .. k, value = 1 })
            b.style = 'achievement_progressbar'
            b.style.horizontally_stretchable = true
        elseif not open then
            -- 锁定层才走除法（threshold≥UNLOCK_SPEND≥1；第 1 层门槛 0 恒开，不到这里）
            local b = row.add({ type = 'progressbar', name = 'gcs_railbar_L' .. k,
                value = total_spent / GameCoinNodes.layer_threshold(k) })
            b.style = 'achievement_progressbar'
            b.style.horizontally_stretchable = true
            -- ★T17 修复段：锁定条上色＝稿 ⑥ 橙（style.color 上色路＝qa/out/T17_PCOLOR 真机实证：
            --   achievement_progressbar 面写入回读 1,0.62,0.25 生效；background_color 该样式无此键）
            b.style.color = ORANGE
        end
    end
end

-- 中栏：层标题行（层名＋件数｜右悬停提示）＋常驻价签格子货架（稿 ⑧/⑨/⑩）。
-- 每件一槽＝table 单元内竖排 flow［sprite-button（number 角标＝已购次数）＋label 价签］（★T17 小样实证原语）；
-- 价签色＝重建时逐格按余额定（金＝付得起/红＝不够，稿 ⑨）；余额不足槽位不 disable（保 tooltip 与拒单话术）；
-- 空位补整行＝无 sprite、enabled=false 的 slot_button（稿 ⑧）；点击槽位＝按标价买下限档（tags.gcs_buy）。
-- 层内序＝list 文件序（确定性）。返回本层件数（页脚读数＝局部传参，派生可重算值不落账本）。
local function build_center(player, frame, snap)
    local bal = snap.bal
    local purchased = snap.purchased
    local u = snap.u
    local center = frame.add({ type = 'flow', direction = 'vertical', name = 'gcs_center' })
    center.style.horizontally_stretchable = true
    center.style.minimal_width = GRID_COLS * (SLOT + 6)

    local chead = center.add({ type = 'flow', direction = 'horizontal', name = 'gcs_chead' })
    chead.style.horizontal_spacing = 4
    add_label(chead, 'gcs_layer_title', { 'amap.game_coin_layer_title', u.layer }, { font = 'default-large-bold' })
    add_label(chead, 'gcs_layer_cnt', { 'amap.game_coin_layer_items', #GameCoinNodes.by_layer[u.layer] },
        { font = 'default-small', color = GREY })
    stretch_space(chead, 'gcs_chead_gap')
    add_label(chead, 'gcs_grid_hint', { 'amap.game_coin_grid_hint' }, { font = 'default-small', color = DIMER })

    local scroll = center.add({ type = 'scroll-pane', name = 'gcs_grid_scroll' })
    scroll.style.horizontally_stretchable = true; scroll.style.vertically_stretchable = true
    scroll.style.minimal_height = MAIN_H - 60
    local grid = scroll.add({ type = 'flow', direction = 'vertical', name = 'gcs_grid' })
    grid.style.vertical_spacing = 6
    local tbl = grid.add({ type = 'table', name = 'gcs_gridtbl', column_count = GRID_COLS })
    tbl.style.horizontal_spacing = 6
    tbl.style.vertical_spacing = 6
    local shown = 0
    for _, node in ipairs(GameCoinNodes.by_layer[u.layer]) do
        shown = shown + 1
        local owned = purchased[node.id] or 0
        local deal = deal_of(node)
        local cell = tbl.add({ type = 'flow', direction = 'vertical', name = 'gcs_cellw_' .. node.id })
        cell.style.horizontal_align = 'center'
        cell.style.vertical_spacing = 0
        local slot = square(cell.add({
            type = 'sprite-button', name = 'gcs_cell_' .. node.id, style = 'slot_button',
            sprite = 'item/' .. node.item,
            tooltip = row_tip(node, owned, deal),
            tags = { game_coin_shop = true, gcs_buy = node.id }
        }), SLOT)
        if owned > 0 then
            slot.number = owned
        end
        -- ★T19 ③：本次可得件数落在槽内「已购次数」正上方（引擎逐字：secondary_number 画在 number 正上方）。
        -- 两个数字各归其位、都画在 sprite-button 内⇒落在槽底部一带；价签维持现状（只载 N 枚，加注已裁撤）。
        if deal then
            slot.secondary_number = deal.qty
        end
        if deal then
            add_label(cell, 'gcs_tag_' .. node.id, { 'amap.game_coin_price_tag', deal.pay },
                { font = 'default-small-bold', color = deal.pay <= bal and GOLD or RED, align = 'center' })
        else
            add_label(cell, 'gcs_tag_' .. node.id, { 'amap.game_coin_disabled' },
                { font = 'default-small', color = DIMER, align = 'center' })
        end
    end
    -- 空位补整行（稿 ⑧）：disabled 空格只补槽面、不带 tags/价签（收不到点击、无购物语义）；
    -- 命名前缀＝gcs_fill_（勿用 gcs_cell_——E 工按该前缀计数真实槽位，空格不得混入）
    local fill = (GRID_COLS - shown % GRID_COLS) % GRID_COLS
    for i = 1, fill do
        square(tbl.add({
            type = 'sprite-button', name = 'gcs_fill_' .. i, style = 'slot_button',
            enabled = false, ignored_by_interaction = true
        }), SLOT)
    end
    return shown
end

-- 已购清单（★T19 ④，主排右侧常驻第三栏）：跨 10 层列出「我已经买了什么」——图标＋名＋已买次数/累计枚＋
-- 每次得件数；顶上合计（种数＋累计枚），零购买显空态两句（不是隐藏、不是灰掉）。
-- 数据源＝game_coin_nodes（购次）＋game_coin_spent（逐件累计枚）＋GameCoinNodes 加载期常量 ⇒ 零新增账本键、
-- 不写 game_coin_ui（常驻栏无「当前视图」指针）。合计枚＝total_spent_of(spent)，与店头「累计已花费」同一函数
-- 同一入参 ⇒ 恒咬合（若存档含「只在 spent、不在 nodes」的孤儿键，合计与各行之和可能不等——非缺陷、如实登记）。
-- 行集与行序只由账本决定、与 game_coin_ui 当前层无关 ⇒ 换层时清单一字不变（这正是 ④ 的要害：现状换层后上一层角标离开视野）。
-- 只读性：全部元素不带 tags（裸 flow/label 收不到点击）＋图标 ignored_by_interaction ⇒ 点击零副作用。
local function build_list(player, frame, snap)
    local purchased = snap.purchased
    local spent = snap.spent
    local col = frame.add({ type = 'flow', direction = 'vertical', name = 'gcs_list' })
    col.style.minimal_width = LIST_W; col.style.maximal_width = LIST_W
    add_label(col, 'gcs_list_title', { 'amap.game_coin_list_title' }, { font = 'default-bold' })
    -- 行集（唯一口径）：①购次 > 0 ∧ ②by_id 有本件 ∧ ③有价（deal≠nil）。当前池 134 件全有价、全部在池内
    -- ⇒ ②③ 不可达，仍照写（防 nil 崩溃）并如实登记为不可达分支。
    -- 行序＝table.sort 两键比较器（主键购次降序、副键池内数组序升序）＝全序、确定性、两端一致；**不依赖
    -- pairs() 遍历序**——可见树进哈希，遍历序不稳＝分叉风险。idx 取自行序遍历本身。
    local rows = {}
    for idx, node in ipairs(GameCoinNodes.list) do
        -- ①购次 > 0 排在最前＝短路闸：绝大多数件没买过，一次取价都不用做（每次 refresh 只对该件的已购件取价）
        local times = purchased[node.id] or 0
        if times > 0 then
            local deal = deal_of(node)
            if GameCoinNodes.by_id[node.id] and deal then
                rows[#rows + 1] = { id = node.id, node = node, deal = deal, times = times,
                    spent = spent[node.id] or 0, idx = idx }
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.times ~= b.times then
            return a.times > b.times
        end
        return a.idx < b.idx
    end)
    if #rows == 0 then
        add_label(col, 'gcs_list_empty', { 'amap.game_coin_list_empty' },
            { font = 'default-bold', color = GREY, align = 'center' })
        add_label(col, 'gcs_list_empty_hint', { 'amap.game_coin_list_empty_hint' },
            { font = 'default-small', color = DIMER, align = 'center', multiline = true, width = LIST_W - 16 })
        return
    end
    add_label(col, 'gcs_list_sum', { 'amap.game_coin_list_sum', #rows, snap.total_spent },
        { font = 'default-small', color = GREY })
    -- 滚动区与中栏货架等高对齐（同 gcs_grid_scroll 的 MAIN_H-60）
    local scroll = col.add({ type = 'scroll-pane', name = 'gcs_list_scroll' })
    scroll.style.vertically_stretchable = true
    scroll.style.minimal_height = MAIN_H - 60
    local flow = scroll.add({ type = 'flow', direction = 'vertical', name = 'gcs_list_rows' })
    flow.style.vertical_spacing = 2
    for _, r in ipairs(rows) do
        local row = flow.add({ type = 'flow', direction = 'horizontal', name = 'gcs_listrow_' .. r.id })
        row.style.horizontal_spacing = 8
        square(row.add({
            type = 'sprite-button', name = 'gcs_listico_' .. r.id, style = 'transparent_slot',
            sprite = 'item/' .. r.node.item, ignored_by_interaction = true
        }), 32)
        local meta = row.add({ type = 'flow', direction = 'vertical', name = 'gcs_listmeta_' .. r.id })
        meta.style.horizontally_stretchable = true
        add_label(meta, 'gcs_listname_' .. r.id, item_display(r.node), { font = 'default-bold' })
        add_label(meta, 'gcs_listtimes_' .. r.id, { 'amap.game_coin_list_row_times', r.times, r.spent },
            { font = 'default-small', color = GREY })
        -- 每次得件数＝行内最右（靠 gcs_listmeta_ 拉伸把位）
        add_label(row, 'gcs_listqty_' .. r.id, { 'amap.game_coin_list_row_qty', r.deal.qty },
            { font = 'default-small', color = GOLD })
    end
end

-- 页脚收银台（稿 ⑮/⑰）：本层件数｜提示句｜右：余额读数＋「重置已购 · 3 枚」金字钮＋关闭钮。
-- 重置钮＝button（caption 带价）＋tags.gcs_reset；空账不 disable（Lead 批复②：点击走拒绝话术，
-- tooltip 切空账句——与「余额不足槽位不 disable」同纪律）；钮色金字＝★T17 小样实证过。
local function build_foot(player, frame, map, shown, bal)
    local foot = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_foot' })
    foot.style.horizontal_spacing = 8
    add_label(foot, 'gcs_foot_cnt', { 'amap.game_coin_shown', shown }, { font = 'default-small', color = GREY })
    local tip = add_label(foot, 'gcs_foot_tip', { 'amap.game_coin_foot_b' }, { font = 'default-small', color = DIMER })
    tip.style.horizontally_stretchable = true
    tip.style.left_padding = 8
    add_label(foot, 'gcs_foot_bal', { 'amap.game_coin_balance', bal }, { font = 'default-small', color = GREY })
    local reset_btn = foot.add({
        type = 'button', name = 'gcs_reset_btn', caption = { 'amap.game_coin_reset_btn' },
        tooltip = has_purchase_history(map, player.name)
            and { 'amap.game_coin_reset_tip' } or { 'amap.game_coin_reset_tip_empty' },
        tags = { game_coin_shop = true, gcs_reset = true }
    })
    reset_btn.style.font_color = GOLD
    foot.add({
        type = 'button', name = 'gcs_close2', caption = { 'amap.game_coin_close_btn' },
        tags = { game_coin_shop = true, gcs_close = true }
    })
end

-- 二次确认框（稿 ⑱；★T16 制作人裁「要二次确认」）：player.gui.screen 独立帧＋location 居中＝浮在面板正中、
-- 其余照常可见（引擎无原生 modal 遮罩，稿面暗底仅网页示意＝已按批复向制作人披露）。
-- ⚠ 层序实证（T17_SHOTS3 轮）：2.1 的 screen 层绘制在 center 层之上＝建在 gui.center 的框会被本面板
--   （screen 层）整体盖住（服务器回包帧在场、屏幕不可见）。同屏浮框先例＝开局职业选择 choise_zhiye_frame
--   （gui.screen＋居中）。无 open_dialog 先例（取证零命中）⇒ 纯 frame.add＋location 实证原语。
-- 开合态＝u.confirm_reset（复制账本界面态），显隐由 M.refresh 统一收口；正文三行＝标题/正文/绿字安心行，
-- 双钮＝取消（gcs_reset_no 只关子框）／确认（gcs_reset_yes 执行重置，caption 自带警示价＝红底钮的降级面）。
local function build_reset_dialog(player)
    local dlg = player.gui.screen.add({ type = 'frame', name = RESET_FRAME, direction = 'vertical' })
    -- 居中估算：正文 maximal_width 460＋padding ⇒ 框宽≈500、高≈250（location API 只写不读，尺寸渲染后
    -- 才可知＝按上界估算居中，观感实证于终观感截图）
    local res = player.display_resolution
    local w = res and res.width or 1440
    local h = res and res.height or 810
    dlg.location = { x = math.max(0, (w - 500) / 2), y = math.max(0, (h - 250) / 2) }
    -- frame 样式型不吃 padding/spacing（"Expected Table or Flow or VerticalFlow or TabbedPane style type
    -- but was Frame"，T17_DLGPROBE 轮实证）＝外层裸 frame＋内层竖排 flow 承载间距
    local inner = dlg.add({ type = 'flow', direction = 'vertical', name = 'gcs_dlg_inner' })
    inner.style.padding = 14
    inner.style.vertical_spacing = 8
    add_label(inner, 'gcs_dlg_title', { 'amap.game_coin_reset_confirm_title' }, { font = 'default-large-bold', color = YELLOW })
    local body = add_label(inner, 'gcs_dlg_body', { 'amap.game_coin_reset_confirm_body' }, { multiline = true })
    body.style.maximal_width = 460
    local safe = add_label(inner, 'gcs_dlg_safe', { 'amap.game_coin_reset_confirm_safe' }, { color = GREEN, multiline = true })
    safe.style.maximal_width = 460
    local row = inner.add({ type = 'flow', direction = 'horizontal', name = 'gcs_dlg_row' })
    row.style.horizontal_spacing = 8
    local no = row.add({
        type = 'button', name = 'gcs_dlg_no', caption = { 'amap.game_coin_reset_cancel' },
        tags = { game_coin_shop = true, gcs_reset_no = true }
    })
    no.style.horizontally_stretchable = true
    local yes = row.add({
        type = 'button', name = 'gcs_dlg_yes', caption = { 'amap.game_coin_reset_yes' },
        tags = { game_coin_shop = true, gcs_reset_yes = true }
    })
    yes.style.horizontally_stretchable = true
end

local function build_body(player, frame)
    local map = ledger()
    local bal = balance_of(map, player.name)
    -- ★T30 A-3 同源读数快照（build_body 入口一次算齐、参数下发各 build_*；快照表＝每次 refresh 局部构造、
    -- 不入账本不入模块态——同一次 refresh 各栏读同一份数是结构保证，非约定）：
    --   purchased/spent＝本玩家购买次数表/累计实付表——nil 兜底与旧逐栏取法逐字同形（**只读面 nil 兜底不回填**，
    --   写点仍只在 layers_table/spent_table 既有函数）；
    --   total_spent＝对 spent 求和一次（旧＝progress/rail/list 三栏各算一遍）；
    --   u＝界面态记录（旧＝rail/center/refresh 尾各调一遍 ui_of；ui_of 首调可建记录，此处恒先执行）。
    local pname = player.name
    local snap_purchased = map.game_coin_nodes[pname] or {}
    local snap_spent = map.game_coin_spent[pname] or {}
    local snap = {
        map = map,
        bal = bal,
        purchased = snap_purchased,
        spent = snap_spent,
        total_spent = GameCoinNodes.total_spent_of(snap_spent),
        u = ui_of(player)
    }

    -- 标题栏：frame_title＋draggable_space＋frame_action_button 关闭钮（项目同款观感）
    -- ★T19 ① 收口（制作人终局裁定「依然无法拖动窗口，但这个不重要，不做也没有关系」＋「不应该有这个按钮，
    --   已经是默认靠左了」）：拖动接线、「靠左」钮、拖动提示**整条撤除**，恢复原状。理由＝钮与提示写着
    --   「按住这一条拖动面板」而真机拖不动 ⇒ 对玩家说谎。撤除后标题栏与本轮前逐字同形（无名 empty-widget
    --   ＋draggable_space＋ignored_by_interaction），面板靠 ② 的建帧贴左（x＝PANEL_LEFT_X）落在最左。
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

    build_banner(player, frame, snap)
    build_progress(player, frame, snap)

    local main = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_main' })
    main.style.minimal_height = MAIN_H; main.style.horizontal_spacing = 6
    build_rail(player, main, snap)
    local shown = build_center(player, main, snap)
    build_list(player, main, snap)   -- ★T19 ④：左栏 → 中栏 → 右栏（与案 B 稿面三栏并排一致）

    build_foot(player, frame, map, shown, bal)
    return snap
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
    -- ★T30 A-3：确认框显隐复用 build_body 同一份界面态（旧＝这里再调一遍 ui_of；ui_of 返回同一 table 引用，
    -- 语义不变，读数单点）
    local snap = build_body(player, frame)
    local u = snap.u
    local dlg = player.gui.screen[RESET_FRAME]
    if u.confirm_reset then
        if not (dlg and dlg.valid) then
            build_reset_dialog(player)
        end
    else
        if dlg and dlg.valid then
            dlg.destroy()
        end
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
    -- 面板落点（★T19 ②）：建出来即贴屏幕左缘（x 恒 PANEL_LEFT_X＝0，不按屏宽估算）；y＝顶栏之下。
    -- location 只在建帧这一次写：refresh 走 frame.clear 全量重建、不重设 ⇒ 换层/购买/重建都不跳位。
    frame.location = { x = PANEL_LEFT_X, y = PANEL_TOP_Y }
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
    -- 关面板＝确认框一并收口（帧拆掉＋界面态清掉，重开不残留）
    local dlg = player.gui.screen[RESET_FRAME]
    if dlg and dlg.valid then
        dlg.destroy()
    end
    local u = ui_peek(player)
    if u then
        u.confirm_reset = nil
    end
end

-- ===================== GUI 事件（加载期注册、两参、不带 filters；分派序＝契约：
-- 顶栏入口钮按名拦截（无 tags）必须排 tags 归属守卫之前，其余 tags 面顺序即行为） =====================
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
    if tags.gcs_reset then
        -- 空账＝点击直接走拒绝话术（Lead 批复②：不 disable、不开框、不扣币）；有账＝开二次确认框
        -- （界面态写复制账本，refresh 收口显隐；已开＝幂等）。
        local map = ledger()
        if not has_purchase_history(map, player.name) then
            player.print({ 'amap.game_coin_reset_empty' })
            return
        end
        local u = ui_of(player)
        u.confirm_reset = true
        M.refresh(player)
        return
    end
    if tags.gcs_reset_no then
        local u = ui_of(player)
        u.confirm_reset = nil
        M.refresh(player)
        return
    end
    if tags.gcs_reset_yes then
        -- 执行重置销账（闸序与原子性在 M.reset_purchases 收口；框开→确认之间账可能已变，EMPTY/NO_MONEY
        -- 二道闸在函数内重查）。拒单＝框留着（聊天流已给拒因句）；成交＝reset_purchases 内清 confirm＋
        -- 层回 1，随后全量重建对齐账本。
        M.reset_purchases(player)
        M.refresh(player)
        return
    end
    if tags.gcs_layer then
        local u = ui_of(player)
        if u.layer ~= tags.gcs_layer then
            u.layer = tags.gcs_layer   -- 换层＝整面板重建（层标题＋货架内容＋左栏高亮）
            M.refresh(player)
        end
        return
    end
    if tags.gcs_buy then
        -- 点槽位＝直接按标价买下限档（与两参直调同形）；成交/拒单话术在 M.buy 收口，随后全量重建对齐账本。
        M.buy(player, tags.gcs_buy, nil)
        M.refresh(player)
        return
    end
end

-- ESC/关帧：若引擎尚未销毁则补销毁（幂等）；重开走 open_or_refresh 全重建。
-- 确认框帧单独收口：关掉＝清 confirm 态（面板不动、不重建——面板内容未因框开合而变化）。
local function on_gui_closed(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    local player = game.get_player(event.player_index)
    if not (player and player.valid) then
        return
    end
    if element.name == RESET_FRAME then
        local u = ui_peek(player)
        if u then
            u.confirm_reset = nil
        end
        local dlg = player.gui.screen[RESET_FRAME]
        if dlg and dlg.valid then
            dlg.destroy()
        end
        return
    end
    if element.name ~= SHOP_FRAME then
        return
    end
    M.close(player)
end

Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_gui_closed, on_gui_closed)

-- 载入取证行（模块身份自证锚：读数＝frame 名/节点数/层数/兑换率/重置费）
log('[game_coin_shop] loaded frame=' .. SHOP_FRAME .. ' nodes=' .. tostring(#GameCoinNodes.list)
    .. ' layers=' .. GameCoinNodes.LAYER_COUNT
    .. ' xp_cost=' .. XP_COST_COINS .. ' xp_gain=' .. XP_GAIN_AMOUNT
    .. ' reset_cost=' .. RESET_COST_COINS)

return M
