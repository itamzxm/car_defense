-- maps/amap/game_coin_shop.lua — 局外商店面板（施工规格-B：三分栏「类别目录＋图标网格＋检视台」）＋游戏币换经验口子
-- 版式唯一设计依据＝局外成长/验收返工B-设计/施工规格-B.md（UAT-GC-D 工单）。逻辑层（账本/买/兑/入口/事件注册）
--   与 R3/A 票版逐字保持，不回归：层级前置（prev≥1层）、扣币原子性（先查顶后扣币、不足不部分扣）、
--   属性点零入口、/shop 命令与顶栏按钮入口、加载期两参事件注册（零新增 Token/事件注册面）。
-- 性质：消费侧 GUI＋函数级逻辑。自建 frame、字面量 snake_case 元素名、tags 字典、加载期注册事件、两参不带
--   filters、尾 return。不取用 utils/token 与 utils/global 的任何登记与计数器设施；无旧存档迁移；无端判定分支；无随机。
-- 账本（diff.lua reset_table 三键＋ECON-IMPL 新键 game_coin_spent）：
--   map.game_coin[玩家名]＝余额（枚）；map.game_coin_nodes[玩家名][id]＝已购次数（＝层数，整型形状不变）；
--   map.game_coin_spent[玩家名][id]＝该件累计实付枚数（ECON-IMPL 新键；解锁判定唯一依据；消费点 or {} 兜底，零迁移）。
-- ECON-IMPL 商店模型（制作人 2026-10-08 15:0x 多退少补定形，账本＝requirements.md 背景节）：
--   公式族＝付币→得 floor(实付金币/现价) 件＋找零（实付−件数×现价）金币；层解锁＝该件累计实付满 10 枚；
--   记波门槛 100 波/枚（diff.lua）；兑换 1 枚＝15 经验；属性点零入口不变。
-- ECON-IMPL2A 整付改造（制作人 2026-10-08 19:5x 整付裁决，原话「B是正确的算法」；账本＝唯一真值）：
--   购买 K 从代码固定档 ceil(现价/50) 改＝玩家一次自选 K 枚（下限＝ceil(单价/50) 保证到手≥1 件；上限＝余额；整枚）；
--   所得＝floor(K×50/现价) 件＋找零 (K×50−件数×现价) 金币；game_coin_spent 记增量 K（解锁线仍累计满 10 枚）；
--   每次所得（件＋找零）累进新账本键 map.game_coin_granted[玩家名][id]={items,gold}（＝发放包货账，
--   成交时定格、调价不回改；消费点 or {} nil 兜底，⛔铁律零迁移）；发放段（tank.lua）读该累计值。
--   K 缺省＝下限档（分次版回归面：旧 QA 直调 M.buy(p,id) 两参＝ECON-IMPL 行为逐字不变）。
-- 函数入口（QA 经 package.loaded['__level__/maps/amap/game_coin_shop.lua'] 直调；GUI handler 只解析参数后调同名函数）：
--   M.open_or_refresh(player) / M.close(player) / M.refresh(player) / M.buy(player, node_id, k) / M.exchange_xp(player)
--   M.paid_deal(k, 现价)＝整付派生纯函数（静态断言直调面）；M.min_pay(node)＝该件下限枚数。
--   返回 (ok, code)：code＝OK/PREV/NO_MONEY/K_SMALL/BAD_AMOUNT/DISABLED/CAPPED/CAPPED_SEASON 供断言与提示分派。
-- 经验兑换：一次固定消耗 1 枚得 15 经验（制作人 2026-10-08 13:5x 重锚，问答裁定原话「同步降到 1 枚＝15 经验」；
--   XP_COST_COINS=1 不动，载入标记行 xp_cost=1 xp_gain=15＝身份自证锚），调 Public.gain_xp(player, amount, added_to_pool, text)。
-- 属性点：本模块不提供任何属性点分配入口（零出现），页脚声明之。
-- 命令：/shop（不变）。顶栏入口按钮 game_coin_shop_top_button 在 gui.lua（R4，本票禁碰）；其按名路由必须仍在
--   tags 守卫之前（R4 施工注记，别挪）。
-- 版式要点（规格-B）：
--   * 三分栏＝左类别目录（rail，点击挂 sprite-button——flow/label 不触发 on_gui_click 实证）＋
--     中图标网格（table column_count=6，按链分行）＋右检视台（键值表＋本链横条＋下单钮）。
--   * 账本条钉滚动区外：余额大字＋全局进度 progressbar（achievement_progressbar，wave_defense/gui.lua:30 实证，
--     元素类型名＝'progressbar'，非规格示意里的 'progress-bar'）＋兑换 1 枚＝15（ECON-IMPL 重锚）。
--   * 状态四表达：灰图＝锁定（draw_grayscale_picture）、number 角标＝已购层数、tooltip＝状态句、
--     检视台＝决策详情。选中高亮按规格-B §4 不硬追描边（逐元素边框可控性弱，SKILL.md:65）。
--   * 类目录＝14 类（偏差回执：规格-B 写 15 类是 146 件 mock 读数；C 票定稿 135 件/45 链按链头件在
--     basic_markets 的文件序类归属实算收敛为 14 类，logistic_2_0 的成员全部作为他链高层级挂进别的类。
--     尺＝_scratch/UAT-GC-D/derive_chain_cat.py：135 件/45 链/买满 810 枚闭合）。
--   * item_display 按 node.loc 发键（A 票根因修复，保留）；45 链标题键已在盘（保留）。运行期无 prototypes API，
--     物品名只能静态按组发键（三探全灭实证，别走回头路）。
-- 刷新路径（规格-B §6）：点类/筛选/买/兑＝整帧 clear 重建（单类≤41 格，重建极快）；点格选中＝只重建右栏
--   检视台＋改选中角标（网格不闪）。面板数值全部现读账本，不缓存。

local Event = require 'utils.event'
local GameCoinNodes = require 'maps.amap.game_coin_nodes'
local Diff = require 'maps.amap.diff'
local Rpg = require 'modules.rpg.functions'

local SHOP_FRAME = 'game_coin_shop_frame'
-- 制作人 2026-10-08 13:5x 重锚（问答裁定「同步降到 1 枚＝15 经验」）：XP_GAIN 150→15；XP_COST=1 不动。
-- 载入标记行自动变 xp_cost=1 xp_gain=15＝本票身份自证锚。
local XP_COST_COINS = 1
local XP_GAIN_AMOUNT = 15

-- 面板落点（G 票并入：制作人原话「他把顶部的一排GUI全部挡掉了…要下滑一些的」）。
-- 顶栏实际高度＝真机截图实测（本票截图轮验收判据＝面板打开态顶栏完整可见）：mod_gui 顶栏行底缘 y≈40，
--   与 gui.lua:298-299 主信息框既有钉法（location y=40、高 40 对齐顶栏按钮）互证；此处取 40＋2px 缝＝42。
--   ⚠ 2.1.21 无 get_positioned_rect（那是 2.2 API，docs 实读），控件尺寸拿不到 ⇒ 只能 location＋截图实证。
local PANEL_TOP_Y = 42
local PANEL_EST_WIDTH = 900   -- 版式宽≈ 220 rail＋328 网格最小宽＋320 检视＋间距边距（x 居中估算用）
-- 记波门槛读数（账本条 sub 行展示；结算唯一真值在 diff.lua settle_game_coin 的 /100——
--   ⚠ diff.lua :120 的 1000＝野 Factorio 解锁阈值与本链无关，此处展示的不是它。两值同改需人工对撞，回执登记）。
local WAVE_PER_COIN = 100
-- 记波门槛读数（面板 sub 行展示用；唯一真值在 diff.lua settle_game_coin 的 /100，本行只做展示、禁作逻辑源）
local WAVE_PER_COIN = 100

local M = {}

-- 每玩家界面态（HOTFIX-20261010 根修：原＝模块 local ⇒ 端私有态，本面板每次交互 frame.clear
--   全量重建＝把它写进进哈希的 GUI 树（level.dat 序列化面）；服务端 VM 跨重连持旧值、客户端 VM
--   重建即空 ⇒ 同一发复制点击两端各建各的树＝CRC 分叉。实锤＝desync-report-2026-10-09_23-51-53：
--   两变体唯一内容差＝+14,921B logistic-vs-armor 商店子树，引爆 tick＝复制的 GuiClick(37367410)。
--   现改存 diff 账本键 game_coin_ui（＝Global 注册复制表，两端同读＝同树；先例＝本文件
--   game_coin_granted 的 or {} 零迁移形状；GUI 态入账本的项目模式＝ic/gui.lua WPT.get()、
--   rpg/gui.lua rpg_t、utils/gui.lua Global.register）。形状不变：
--   game_coin_ui[player_index] = { cat = <类符号>, sel = <节点id>, filter = 'all'|'ok'|'own'|'lock',
--                      k_sel = <整付草稿枚数（整型，build_inspect 期钳到 [下限,余额]）>,
--                      k_bad = <输入框文本非法标记（true＝预览/下单钮走非法态）> }

-- ===================== 类/链结构（构建期常量，真值尺见头部注释） =====================
-- 类展示序＝候选 B mock（data.json cat_order）的类序，滤掉 135 件表后无成员的 logistic_2_0。
local CAT_ORDER = {
    'logistic', 'ammo', 'armor', 'defense', 'wire', 'weapons', 'vehicles',
    'caspules', 'equipment', 'equipment_2_0', 'quality_modules', 'new_weapons',
    'space_platform', 'planetary_buildings',
}
-- 链→类：链头件（tier1）在 basic_markets market 15 类价表中按文件序首现的类（caspules 拼写＝market 原键，勿"修正"）。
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

-- 类→链序（链序＝节点表出现序＝本体科技拓扑序）＋链→件序（tier 升序）＋静态聚合数
local cat_chains = {}      -- cat -> { chain 符号，链首出现序 }
local chain_items = {}     -- chain -> { node, ... }（tier 升序）
local CAT_N = {}           -- cat -> 件数
local TOTAL_NODES = 0
-- 全局进度新口径（ECON-IMPL2A 整付版）：买满一遍＝每件解锁一遍的**最低累计花销**之和。
--   整付下 K 自选（K≥下限 任意整枚）⇒ 单件解锁一遍最低＝max(10, 下限档)：低价件一次递满 10 枚即跨线
--   （旧固定档模型＝ceil(10/pay)×pay 的 10 之上最小 pay 倍数，随"每次只能付 pay"作废）；高价件付不起低于
--   其下限的单，一次付清即跨线。取价失败件不计。旧 nodes.unlock_spend 保留不再消费（本票写域外，字节冻结）。
local TOTAL_UNLOCK_COST = 0
for _, node in ipairs(GameCoinNodes.list) do
    TOTAL_NODES = TOTAL_NODES + 1
    local d = GameCoinNodes.store_deal(GameCoinNodes.get_item_value(node.item))
    if d then
        TOTAL_UNLOCK_COST = TOTAL_UNLOCK_COST + math.max(GameCoinNodes.UNLOCK_SPEND, d.pay)
    end
    local cat = CHAIN_CAT[node.chain]
    if not cat then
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

-- 前置件反查（检视台/状态句用；节点表只读，链内 prev 即上一级——链内 tier 连续性由构建期尺闭合验证）
local prev_node_of = {}
for _, node in ipairs(GameCoinNodes.list) do
    if node.prev then
        prev_node_of[node.id] = GameCoinNodes.by_id[node.prev]
    end
end

-- ===================== 账本读取（全部 nil 兜底；写回前先 or {} 回填——diff.lua :57-58 注释） =====================
local function ledger()
    local map = Diff.get()
    map.game_coin = map.game_coin or {}
    map.game_coin_nodes = map.game_coin_nodes or {}
    map.game_coin_spent = map.game_coin_spent or {}
    -- ECON-IMPL2A 新键：[玩家名][id] = { items=累计得件, gold=累计找零金币 }（整付成交时定格＝发放包货账；
    --   ⛔铁律零迁移：不进 diff.lua reset_table 骨架（本票禁碰 diff），消费点 or {} 兜底自然消化。）
    map.game_coin_granted = map.game_coin_granted or {}
    -- HOTFIX-20261010 新键：[player_index] = 面板界面态（见 :68 注释块；同 or {} 零迁移形状。
    --   进 Global＝进 script.dat＝随地图快照下发给新客户端 ⇒ 两端同值 ⇒ 重建同树＝不分叉。）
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

-- 累计实付表（ECON-IMPL 新键；只读面 nil 兜底、不回填——写面只在 buy 内）
local function spent_table(map, pname)
    map.game_coin_spent[pname] = map.game_coin_spent[pname] or {}
    return map.game_coin_spent[pname]
end

-- 单次交易派生（下限档真值源＝game_coin_nodes.store_deal，ECON-IMPL 保留：下限＝max(1,ceil(现价/50))）
local function deal_of(node)
    return GameCoinNodes.store_deal(GameCoinNodes.get_item_value(node.item))
end

function M.min_pay(node)
    local d = deal_of(node)
    return d and d.pay or nil
end

-- 整付派生（ECON-IMPL2A，制作人 2026-10-08 19:5x 裁决「B是正确的算法」＝公式为准）：
--   M.paid_deal(k, 现价) → { k=实付枚, paid_gold=k×50, qty=floor(k×50÷现价), change=k×50−qty×现价 }
--   纯函数、零引擎依赖＝静态断言直调面；成交定格与面板预览同源，防两处漂移。
--   无效入参（k 非整枚/≤0/inf/NaN、现价缺失/≤0）⇒ nil；下限/余额闸在 M.buy（min_pay＝deal.pay）。
--   ⚠ 有界闸：k==math.huge 时 floor(huge)==huge 能穿过整枚判定，后续 huge*50→inf、inf−inf*64→NaN
--     会写脏货账＝静默错账（比报错更坏），故显式挡（外部输入边界容错，非吞内部错）。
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
    -- 有限且整数精确闸（外部输入边界容错，非吞内部错）：非有限数（NaN/inf）或超出 IEEE-754 双精度
    --   精确整数上界 2^53 时，qty/change 不再是精确整数——写进货账＝静默错账（比报错更坏），故显式拒。
    --   依据＝IEEE-754 数学界（非玩法数值），超界 K（如 1e306）本无余额可付，M.buy 的余额闸同挡。
    local INT_SAFE_LIMIT = 2 ^ 53
    if paid_gold ~= paid_gold or change ~= change then
        return nil
    end
    if paid_gold >= INT_SAFE_LIMIT or qty >= INT_SAFE_LIMIT or change >= INT_SAFE_LIMIT then
        return nil
    end
    return { k = k, paid_gold = paid_gold, qty = qty, change = change }
end

-- 该件是否已解锁下一级＝累计实付满 10 枚线（低价件多次买攒；单次≥10 枚的高价值件买一次即解锁）。
-- 唯一解锁谓词：state_of／M.buy／账本条／类目录／检视台 五处判定全走本函数（旧「层数<1」五处随新语义收口）。
-- 依据＝历史实付而非 层数×当次价：人工调价后 ceil(现价/50) 会漂移，用当次价反推会让已解锁随涨价
--   退回锁定／随降价凭空点亮——违反"已购与花费不回改"（requirements.md 要点 4）。
local function unlocked_by(spent, node_id)
    return (spent[node_id] or 0) >= GameCoinNodes.UNLOCK_SPEND
end

-- K 预览话术（ECON-IMPL2A 整付）：build_inspect 首绘与 text_changed 活刷新共用＝两处逐字同源不漂移。
--   态序（判定即态、态序＝优先级）：非法文本→k_bad；无 deal→na；K<下限→k_below；K>余额→k_over（如实读数、
--   预览仍给件数/找零，点击被 buy 拒）；其余→k_preview（付 K→+件＋找零·进度 spent+K 对 10 钳值）。
--   返回 (LocalisedString, payable_bool)：payable＝可成交态（驱动绿/橙与下单钮形态）。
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
        math.min(spent_k + k, GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND }, true
end

-- ===================== 发键与状态（A 票收口面保留） =====================
-- 物品显示名键族：运行期无 prototypes API（2.1.21 三探实证）⇒ 静态按节点 loc 字段发内建键
-- （item-name / entity-name / equipment-name，键组映射尺＝_build/locale_prefix_map.json）。缺字段按 item-name 兜底。
local function item_display(node)
    local fam = (node and node.loc) or 'item-name'
    return { fam .. '.' .. node.item }
end

-- 状态口径（ECON-IMPL 新语义）：取价失败 ⇒ 'na'；prev 件累计未满 10 枚 ⇒ 'lock'；
--   bal < 单次付（max(1,ceil(现价/50))）⇒ 'poor'；else 'ok'。
-- 五处解锁判定统一走 unlocked_by（历史累计实付），不再用「层数 < 1」旧式。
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

-- 状态句（检视台/tooltip 共用）：ok/poor/lock/na；lock 句带前置物品名＋其累计进度 k/10；poor 带单次付枚数
local function state_sentence(node, spent, bal, deal)
    local st = state_of(node, spent, bal, deal)
    if st == 'lock' then
        local prev = prev_node_of[node.id]
        return { 'amap.game_coin_state_lock', item_display(prev),
            math.min(spent[prev.id] or 0, GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND }
    elseif st == 'poor' then
        return { 'amap.game_coin_state_poor', deal.pay }
    elseif st == 'na' then
        return { 'amap.game_coin_state_na' }
    end
    return { 'amap.game_coin_state_ok' }
end

-- 行 tooltip（新口径：名称·单次付→得件＋找零·累计进度·已购次数＋状态句）
local function row_tip(node, owned, deal, spent_k, sentence)
    if not deal then
        return { 'amap.game_coin_row_tip_na', item_display(node), owned, sentence }
    end
    return { 'amap.game_coin_row_tip', item_display(node), deal.pay, deal.qty, deal.change,
        math.min(spent_k, GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND, owned, sentence }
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

-- ===================== 写操作（ECON-IMPL2A 整付商店逻辑：自选 K 枚→得件＋找零定格货账→累计满 10 枚解锁） =====================
-- 整付（制作人 2026-10-08 19:5x 裁决「B是正确的算法」＝公式为准，账本＝requirements.md 背景节整付裁决段）：
--   玩家一次自选付 K 枚（下限＝ceil(现价÷50) 保证到手 ≥1 件；上限＝余额；整枚）→
--   所得＝floor(K×50÷现价) 件＋找零 (K×50−件数×现价) 金币；game_coin_spent 记增量 K（解锁线仍累计满 10 枚）；
--   成交时件数/找零定格并入 game_coin_granted 货账（发放包内容＝历史成交累计，人工调价不回改——要点 4）。
--   K 缺省（旧两参直调）＝下限档 ⇒ ECON-IMPL 分次版行为逐字回归（枪炮塔 2 枚→1 塔＋36 金 不变）。
-- 前置判定：node.prev 件累计实付满 10 枚方可购本级（五处解锁判定同源＝game_coin_spent 历史实付）。
-- 扣币原子性保持：K 合法性/顶/前置/余额任一不满足⇒拒、零扣（不部分扣）；K 超余额拒整单。
function M.buy(player, node_id, k)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local node = GameCoinNodes.by_id[node_id]
    if not node or not node.enabled then
        player.print({ 'amap.game_coin_disabled', node_id or '?' })
        return false, 'DISABLED'
    end
    local value = GameCoinNodes.get_item_value(node.item)
    local deal = GameCoinNodes.store_deal(value)
    if not deal then
        player.print({ 'amap.game_coin_disabled', node_id or '?' })
        return false, 'DISABLED'
    end
    -- K 定形：缺省＝下限档（回归面）；非 nil 则必须整枚 ≥1（非数/小数/≤0＝BAD_AMOUNT，拒且不扣）。
    local kk = k
    if kk == nil then
        kk = deal.pay
    end
    if type(kk) ~= 'number' or kk ~= math.floor(kk) or kk < 1 then
        player.print({ 'amap.game_coin_bad_amount', tostring(k) })
        return false, 'BAD_AMOUNT'
    end
    if kk < deal.pay then
        player.print({ 'amap.game_coin_k_small', kk, deal.pay })
        return false, 'K_SMALL'
    end
    -- 整付派生（先算后扣：paid_deal 对 NaN/异常入参回 nil＝闸门，绝不出「扣了币没到账」的半态）
    local pd = M.paid_deal(kk, value)
    if not pd then
        player.print({ 'amap.game_coin_bad_amount', tostring(k) })
        return false, 'BAD_AMOUNT'
    end
    local map = ledger()
    local pname = player.name
    local spent = map.game_coin_spent[pname] or {}
    if node.prev and not unlocked_by(spent, node.prev) then
        local prev = prev_node_of[node.id]
        player.print({ 'amap.game_coin_prev_locked', item_display(prev),
            math.min(spent[node.prev] or 0, GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND })
        return false, 'PREV'
    end
    local bal = balance_of(map, pname)
    if kk > bal then
        player.print({ 'amap.game_coin_no_money', bal, kk })
        return false, 'NO_MONEY'
    end
    map.game_coin[pname] = bal - kk
    local layers = layers_table(map, pname)
    layers[node.id] = (layers[node.id] or 0) + 1
    local spent_t = spent_table(map, pname)
    local spent_before = spent_t[node.id] or 0
    spent_t[node.id] = spent_before + kk
    -- 货账定格（ECON-IMPL2A 新键 game_coin_granted）：本次所得件数/找零永久累进每局发放包；
    --   成交时读现价一次，此后调价不回改（requirements.md 要点 4「整付下每次购买的件数/找零随 K 不同，账本记累计值」）。
    map.game_coin_granted[pname] = map.game_coin_granted[pname] or {}
    local gt = map.game_coin_granted[pname]
    gt[node.id] = gt[node.id] or { items = 0, gold = 0 }
    gt[node.id].items = gt[node.id].items + pd.qty
    gt[node.id].gold = gt[node.id].gold + pd.change
    -- ⚠ was/now 都从 spent_before 与写入值算，不回读表（spent 与 spent_t 可能同引用＝读后失真）
    local was_unlocked = spent_before >= GameCoinNodes.UNLOCK_SPEND
    local now_unlocked = spent_t[node.id] >= GameCoinNodes.UNLOCK_SPEND
    local unlocked_now = unlocked_by(spent_t, node.id)   -- 面板统一显示口径＝账本现值（与 state_of/账本条同源）
    if (not was_unlocked) and now_unlocked then
        -- 解锁瞬间话术（ECON-IMPL 键复用）：该件累计实付跨过 10 枚线，下一级补给点亮
        player.print({ 'amap.game_coin_chain_unlocked', item_display(node) })
    end
    -- 到账话术（bought_ok 整付模板，11 参数≤20；与 locale 模板严格对位：
    --   __1__=物品 __2__=本次付 K __3__=得件 __4__=找零 __5__=累计次数 __6__/__7__=进度钳值
    --   __8__=解锁句 __9__=余额 __10__/__11__=货账累计件/金）
    player.print({ 'amap.game_coin_bought_ok', item_display(node), kk, pd.qty, pd.change,
        layers[node.id],
        math.min(spent_t[node.id], GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND,
        (unlocked_now and { 'amap.game_coin_bought_unlocked' } or { 'amap.game_coin_bought_locked' }),
        bal - kk, gt[node.id].items, gt[node.id].gold })
    return true, 'OK'
end

-- 经验兑换：先查顶（硬顶/赛季软顶，到顶不扣币），后扣币调 gain_xp（added_to_pool＝true 保证一次固定 15 经验）。
function M.exchange_xp(player)
    if not player or not player.valid then
        return false, 'INVALID'
    end
    local map = ledger()
    local pname = player.name
    local bal = balance_of(map, pname)
    if bal < XP_COST_COINS then
        player.print({ 'amap.game_coin_no_money', bal, XP_COST_COINS })
        return false, 'NO_MONEY'
    end
    local rpg_t = Rpg.get_value_from_player(player.index)
    if type(rpg_t) == 'table' and rpg_t.level then
        if not Rpg.experience_levels[rpg_t.level + 1] then
            player.print({ 'amap.game_coin_xp_capped' })
            return false, 'CAPPED'
        end
        if Rpg.level_limit_exceeded(player) then
            player.print({ 'amap.game_coin_xp_capped_season', Rpg.level_limit_exceeded(player, true) })
            return false, 'CAPPED_SEASON'
        end
    end
    map.game_coin[pname] = bal - XP_COST_COINS
    Rpg.gain_xp(player, XP_GAIN_AMOUNT, true, true)
    player.print({ 'amap.game_coin_xp_done', XP_COST_COINS, XP_GAIN_AMOUNT, bal - XP_COST_COINS })
    return true, 'OK'
end

-- ===================== 版式常量与小样闸（施工规格-B §4；⚠ 项经真客户端探针 UATD 轮验证） =====================
local GOLD = { r = 1.0, g = 0.81, b = 0.36 }    -- 大字金（余额/链名）
local YELLOW = { r = 1.0, g = 0.83, b = 0.47 }  -- 黄（账本小标/选中类名）
local GREY = { r = 0.55, g = 0.56, b = 0.58 }
local DIMMER = { r = 0.42, g = 0.43, b = 0.45 }
local GREEN = { r = 0.49, g = 0.88, b = 0.49 }
local ORANGE = { r = 1.0, g = 0.62, b = 0.25 }
local RED = { r = 1.0, g = 0.42, b = 0.42 }
local BLUE = { r = 0.56, g = 0.78, b = 1.0 }
local STATE_FONT = { ok = GREEN, poor = RED, lock = ORANGE, na = DIMMER }

local GRID_COLS = 6           -- 网格列数（规格-B：table column_count=6）
local RAIL_W = 220            -- 左栏宽
local INSP_W = 320            -- 右栏宽
local MAIN_H = 560            -- 主体高（规格-B：gcs_main minimal_height）
-- ===== 小样实证记录（真客户端 UATD 诊断轮＋U 验证轮 2026-10-08，逐元素二分原文，回执附全文） =====
-- T02 定罪：horizontal flow 设 vertical_spacing＝报错 "Expected ... but was HorizontalFlow" ⇒ gcs_ledger 不设该属性
-- T06 定罪：sprite-button.badge_text＝报错 "Only callable on tab."（badge_text 属 tab 专用）⇒ 选中角标不可用
-- U01 定罪：内建样式 inner_slot_button 不存在（"Unknown style inner_slot_button"）⇒ 选中态走规格-B §4 零风险
--   降级：不加网格高亮，"当前在看谁"由右栏检视台集中呈现（点格＝选中＝右栏即变）；网格内状态区分＝灰图（锁定）
--   ＋number（已购）＋tooltip（状态句），与规格-B §4"不硬追描边"明训一致（SKILL.md:65）。
-- T09/U04 定罪：resize_to_sprite 在 add 之后设＝报错 "Expected sprite."；U02 实证 add 期内设安全
--   ⇒ 检视台大图标＝slot_button 钉 72＋resize_to_sprite=false 写进 add 参数表。
-- U03 定罪：stretch_image_to_widget_size 设 sprite-button＝报错 "Expected Image style type but was Button."（仅 Image 可用）
--   ⇒ 大图标不用 stretch（图标按原生尺寸居中于 72 槽＝Factorio 常规观感，mock 的撑满效果降级）。
-- 全绿项：T07 number、T08/T10 灰图（slot/transparent 皆可）、T11/T13/T14 progressbar 赋值 style＋height=6 接受、
--   T15/T16 深浅 frame、T17~T28 文字/字体/嵌套 LS/组合 tooltip、T29 40 格、T30/T31 定位与 tags。
local RAIL_MINI_BAR = true    -- 左栏迷你进度条开关（T13/T14 实证可建可设高）
local MINI_BAR_H = 6          -- 迷你条高（height 赋值实证接受；视觉以截图为准）

-- ===================== 绘制小工具 =====================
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

-- 账本条（钉滚动区外，规格-B §1；ECON-IMPL 新口径：点亮＝累计满 10 枚解锁，总花费＝历史实付求和）
local function build_ledger(player, frame, map, bal)
    local pname = player.name
    local spent = map.game_coin_spent[pname] or {}
    local bar = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_ledger' })
    bar.style.horizontal_spacing = 6

    local f_bal = bar.add({ type = 'frame', direction = 'horizontal', name = 'gcs_bal', style = 'inside_shallow_frame' })
    local num = add_label(f_bal, 'gcs_bal_num', { 'amap.game_coin_balance_num', bal }, { font = 'default-large-bold', color = GOLD })
    num.style.left_padding = 6
    num.style.right_padding = 6
    local txt = f_bal.add({ type = 'flow', direction = 'vertical' })
    add_label(txt, 'gcs_bal_lab', { 'amap.game_coin_balance_lab' }, { font = 'default-bold', color = YELLOW })
    add_label(txt, 'gcs_bal_sub', { 'amap.game_coin_balance_sub', WAVE_PER_COIN, GameCoinNodes.FACE_VALUE }, { font = 'default-small', color = GREY })

    local f_prog = bar.add({ type = 'frame', direction = 'vertical', name = 'gcs_prog', style = 'inside_shallow_frame' })
    f_prog.style.horizontally_stretchable = true
    local prow = f_prog.add({ type = 'flow', direction = 'horizontal', name = 'gcs_prog_row' })
    add_label(prow, 'gcs_prog_lab', { 'amap.game_coin_prog_lab' }, { font = 'default-bold' })
    -- 点亮＝该件累计实付满 10 枚（新解锁线）；总花费＝历史实付求和（spent 表），不随调价回改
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
    local cnt = add_label(prow, 'gcs_prog_cnt', { 'amap.game_coin_prog_cnt', lit, TOTAL_NODES }, { color = GREEN })
    cnt.style.left_padding = 4
    local cost = add_label(prow, 'gcs_prog_cost', { 'amap.game_coin_prog_cost', TOTAL_UNLOCK_COST, total_spent }, { font = 'default-small', color = GREY })
    cost.style.horizontally_stretchable = true
    cost.style.horizontal_align = 'right'
    cost.style.right_padding = 6
    local pb = f_prog.add({ type = 'progressbar', name = 'gcs_prog_bar', value = (TOTAL_NODES > 0) and (lit / TOTAL_NODES) or 0 })
    pb.style = 'achievement_progressbar'
    pb.style.horizontally_stretchable = true
    pb.style.minimal_width = 240

    local f_xp = bar.add({ type = 'frame', direction = 'horizontal', name = 'gcs_xp', style = 'inside_shallow_frame' })
    add_label(f_xp, 'gcs_xp_lab', { 'amap.game_coin_xp_label', XP_COST_COINS, XP_GAIN_AMOUNT }, { color = GREY })
    f_xp.add({
        type = 'button', name = 'gcs_xp_btn', caption = { 'amap.game_coin_xp_btn' },
        tags = { game_coin_shop = true, gcs_xp = true }
    })
end

-- 左栏类别目录（§3.1）：每类一行＝图标 sprite-button（点击挂它，flow 不触发 click）＋名/计数文字＋迷你条
local function build_rail(player, frame, map)
    local spent = map.game_coin_spent[player.name] or {}
    local u = ui_of(player)
    local rail = frame.add({ type = 'scroll-pane', name = 'gcs_rail' })
    rail.style.minimal_width = RAIL_W
    rail.style.maximal_width = RAIL_W
    rail.style.minimal_height = MAIN_H
    rail.style.maximal_height = MAIN_H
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
        local head_item = chain_items[chains[1]][1]
        local icon = row.add({
            type = 'sprite-button', name = 'gcs_railico_' .. cat,
            style = selected and 'slot_button' or 'transparent_slot',
            sprite = 'item/' .. head_item.item,
            tooltip = { 'amap.game_coin_rail_tip' },
            tags = { game_coin_shop = true, gcs_cat = cat }
        })
        icon.style.minimal_width = 40
        icon.style.maximal_width = 40
        icon.style.minimal_height = 40
        icon.style.maximal_height = 40
        local txt = row.add({ type = 'flow', direction = 'vertical' })
        txt.style.horizontally_stretchable = true
        add_label(txt, 'gcs_railname_' .. cat, { 'amap.game_coin_cat_' .. cat },
            { font = 'default-bold', color = selected and YELLOW or nil })
        add_label(txt, 'gcs_railmeta_' .. cat, { 'amap.game_coin_rail_meta', lit, CAT_N[cat], #chains },
            { font = 'default-small', color = GREY })
        if RAIL_MINI_BAR then
            local b = row.add({ type = 'progressbar', name = 'gcs_railbar_' .. cat, value = (CAT_N[cat] > 0) and (lit / CAT_N[cat]) or 0 })
            b.style = 'achievement_progressbar'
            b.style.minimal_width = 44
            b.style.maximal_width = 44
            b.style.height = MINI_BAR_H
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

-- 中栏：当前类标题＋筛选片＋按链分行图标网格（§3.2）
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

    -- 先算过滤后的链分组（纯数据），页脚计数与网格共用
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
    scroll.style.horizontally_stretchable = true
    scroll.style.vertically_stretchable = true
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
    u.shown = shown   -- 页脚读数（build_foot 用；端私有 UI 态，非账本）
end

-- 右栏检视台（§3.3；ECON-IMPL 新信息架构）：选中件大图标＋键值表（单次价→得件＋找零／累计 k/10 解锁进度）
--   ＋解锁进度条＋本链横条＋下单钮。只读账本，现读现画。
local function build_inspect(player, insp, map)
    local purchased = map.game_coin_nodes[player.name] or {}
    local spent = map.game_coin_spent[player.name] or {}
    local bal = balance_of(map, player.name)
    local u = ui_of(player)
    local node = GameCoinNodes.by_id[u.sel] or chain_items[cat_chains[u.cat][1]][1]
    u.sel = node.id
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
    -- 大图标＝72 槽位；resize_to_sprite 必须写进 add 参数表（U02 实证；add 后设＝U04 定罪报错）；
    -- 不用 stretch_image_to_widget_size（U03 定罪＝仅 Image 元素可用）。
    local big = irow.add({ type = 'sprite-button', name = 'gcs_insp_icon', style = 'slot_button',
        sprite = 'item/' .. node.item, enabled = false, resize_to_sprite = false })
    big.style.minimal_width = 72
    big.style.maximal_width = 72
    big.style.minimal_height = 72
    big.style.maximal_height = 72
    if st == 'lock' then
        big.style.draw_grayscale_picture = true
    end
    local inamof = irow.add({ type = 'flow', direction = 'vertical' })
    add_label(inamof, 'gcs_iname', item_display(node), { font = 'default-large-bold' })
    add_label(inamof, 'gcs_iinternal', node.item, { font = 'default-small', color = DIMMER })

    local kf = body.add({ type = 'frame', direction = 'vertical', style = 'deep_frame_in_shallow_frame' })
    local kv = kf.add({ type = 'table', name = 'gcs_insp_kv', column_count = 2 })
    kv.style.cell_padding = 2
    local function kv_row(key_name, key_ls, val_name, val_ls, color)
        local kl = kv.add({ type = 'label', name = key_name, caption = key_ls })
        kl.style.font = 'default-small'
        kl.style.font_color = GREY
        kl.style.left_padding = 2
        -- D-2B-1 同根连带修复（en「Minimum deal」行右缘截断）：value 列长文案单行不折字＝超栏被裁。
        --   两列各钉 maximal_width（key 84＋value 180＋间距/框边距 ≈280 < 320 右栏可用宽），
        --   并开折行（single_line=false＝本文件既有实证属性，add_label opts.multiline 同款）。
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
            math.min(spent[prev.id] or 0, GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND }
        or { 'amap.game_coin_inspect_none' },
        st == 'lock' and ORANGE or nil)
    kv_row('k_sta', { 'amap.game_coin_inspect_status_lab' }, 'v_sta', state_sentence(node, spent, bal, deal), STATE_FONT[st])
    -- 明码标价行（新键 deal）：付 pay 枚(paid_gold 金) → 得 qty 件/局＋找零 change 金。
    -- 参数序与 locale 模板严格对位：__1__=pay __2__=实付金币 __3__=件数 __4__=找零
    kv_row('k_price', { 'amap.game_coin_inspect_price_lab' }, 'v_price',
        deal and { 'amap.game_coin_inspect_deal', deal.pay, deal.paid_gold, deal.qty, deal.change }
            or { 'amap.game_coin_grant_na' }, GREEN)
    -- 累计解锁进度行（新键）：k/10 枚（钳到线；满＝已解锁下一级）
    kv_row('k_prog', { 'amap.game_coin_inspect_prog_lab' }, 'v_prog',
        { 'amap.game_coin_inspect_prog', math.min(spent_k, GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND,
            owned },
        unlocked and GREEN or (spent_k > 0 and BLUE or nil))
    local anchor = GameCoinNodes.get_item_value(node.item)
    kv_row('k_anchor', { 'amap.game_coin_inspect_anchor_lab' }, 'v_anchor',
        anchor and { 'amap.game_coin_inspect_anchor', anchor } or { 'amap.game_coin_grant_na' })

    -- 累计进度条（k/10 枚；achievement_progressbar 实证可建可设高＝T13/T14）
    local prow2 = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_unlock_row' })
    local ub = prow2.add({ type = 'progressbar', name = 'gcs_unlock_bar',
        value = math.min(spent_k, GameCoinNodes.UNLOCK_SPEND) / GameCoinNodes.UNLOCK_SPEND })
    ub.style = 'achievement_progressbar'
    ub.style.horizontally_stretchable = true
    ub.style.minimal_width = 200
    ub.style.height = 8

    -- ===== 整付数量选择（ECON-IMPL2A：递一把钱、拿回货和找零）=====
    -- K 定形：端私草稿态 u.k_sel（整枚）。重建检视台时钳 [deal.pay, bal]（bal<下限⇒取下限＝poor 态可见拒单）；
    --   text_changed 不钳（用户所见即所输，非法/低于下限在预览行如实表达，拒单闸唯一在 M.buy）。
    u.k_bad = false
    if not deal then
        u.k_sel = nil
    else
        if type(u.k_sel) ~= 'number' then
            u.k_sel = deal.pay
        end
        if u.k_sel > bal then
            u.k_sel = bal
        end
        if u.k_sel < deal.pay then
            u.k_sel = deal.pay
        end
    end
    -- 件数/找零预览＝成交事实（公式对任何合法 K 都成立），即便超余额态也照实读数——所见即所输，
    --   拒单只在 M.buy（真实下单路径唯一真值源，UI 不另立判定）。可成交性由 kpv_ok 统一驱动（下方预览＋钮面）。
    local k_pd = (not u.k_bad and deal and type(u.k_sel) == 'number' and u.k_sel >= deal.pay) and M.paid_deal(u.k_sel, GameCoinNodes.get_item_value(node.item)) or nil
    local krow = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_k_row' })
    krow.style.horizontal_spacing = 4
    add_label(krow, 'gcs_k_lab', { 'amap.game_coin_k_lab' }, { font = 'default-small', color = YELLOW })
    local kdown = krow.add({
        type = 'button', name = 'gcs_k_down', caption = '-', tooltip = { 'amap.game_coin_k_step_tip' },
        tags = { game_coin_shop = true, gcs_kstep = -1 }
    })
    -- D-2B-1 修复：步进钮钉宽 34（内建 button 默认 minimal_width=80，钮面只有 ± 一字＝纯浪费；
    --   原行 −/输入/+ 已贴满 320 栏缘）。钉宽法＝本文件既有实证（rail 钮 44/链格 30 同式）。
    kdown.style.minimal_width = 34
    kdown.style.maximal_width = 34
    -- field_flags 不设：'numeric' 在本场景既有工装零实证先例（SKILL 控件属性纪律），
    --   非法文本（空/小数/非数字）已由 k_bad 闸全权处理＝所见即所输＋如实拒单。
    local kinput = krow.add({
        type = 'textfield', name = 'gcs_k_input',
        text = u.k_sel and tostring(u.k_sel) or '',
        tags = { game_coin_shop = true, gcs_k_input = true }
    })
    kinput.style.minimal_width = 56
    kinput.style.maximal_width = 56
    local kup = krow.add({
        type = 'button', name = 'gcs_k_up', caption = '+', tooltip = { 'amap.game_coin_k_step_tip' },
        tags = { game_coin_shop = true, gcs_kstep = 1 }
    })
    kup.style.minimal_width = 34
    kup.style.maximal_width = 34
    -- D-2B-1 修复（ECON-IMPL2C）：预设档四钮挪至独立第二行。
    --   病因＝单条 horizontal flow 不折行，标签+−/输入/+ 与四预设档共挤一行，预设档整体落在面板
    --   右缘之外＝真人看不见点不到（2B 截图定罪）。逻辑零改动：元素 name/tags.gcs_kset 值/
    --   handler 派发逐字不变，仅父容器换行。
    --   钮钉宽 62＝四钮 62×4＋间距 4×3＝260 < 320 栏内宽（内建 button 默认宽 80，不钉则
    --   4×80＋12＝332 仍溢出）。zh「最低/全干」两字、en「Min/All」均在 62px 宽内。
    local krow2 = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_k_preset_row' })
    krow2.style.horizontal_spacing = 4
    local function preset_btn(name, caption, val)
        local b = krow2.add({
            type = 'button', name = name, caption = caption,
            tags = { game_coin_shop = true, gcs_kset = val }
        })
        b.style.minimal_width = 62
        b.style.maximal_width = 62
        return b
    end
    preset_btn('gcs_k_preset_min', { 'amap.game_coin_k_preset_min' }, 'min')
    preset_btn('gcs_k_preset_5', '5', 5)
    preset_btn('gcs_k_preset_10', '10', 10)
    preset_btn('gcs_k_preset_all', { 'amap.game_coin_k_preset_all' }, 'all')
    local kpv_ls, kpv_ok = k_preview_ls(u, deal, u.k_sel, k_pd, spent_k, bal)
    local kpv = add_label(body, 'gcs_k_preview', kpv_ls,
        { font = 'default-semibold', color = kpv_ok and GREEN or ORANGE, multiline = true })
    kpv.style.left_padding = 2

    -- 本链横条：链内每件 30×30 sprite-button＋箭头；点击＝选中（tags.gcs_select）
    local line = body.add({ type = 'flow', direction = 'horizontal', name = 'gcs_chainline' })
    line.style.horizontal_spacing = 2
    for i, cn in ipairs(chain_items[node.chain]) do
        if i > 1 then
            local arrow = line.add({ type = 'label', caption = '›' })
            arrow.style.font_color = GREY
        end
        local cowned = purchased[cn.id] or 0
        local cdeal = deal_of(cn)
        local cst = state_of(cn, spent, bal, cdeal)
        local mini = line.add({
            type = 'sprite-button', name = 'gcs_cline_' .. cn.id, style = 'slot_button',
            sprite = 'item/' .. cn.item,
            tooltip = row_tip(cn, cowned, cdeal, spent[cn.id] or 0, state_sentence(cn, spent, bal, cdeal)),
            tags = { game_coin_shop = true, gcs_select = cn.id }
        })
        mini.style.minimal_width = 30
        mini.style.maximal_width = 30
        mini.style.minimal_height = 30
        mini.style.maximal_height = 30
        if cowned > 0 then
            mini.number = cowned
        end
        if cst == 'lock' then
            mini.style.draw_grayscale_picture = true
        end
    end

    -- 下单钮（ECON-IMPL2A 整付新口径：钮面随当前 K 现读「付 K 枚 → +qty 件＋找零 change 金」；
    --   非可成交态（deal 缺失/文本非法/低于下限/超余额）⇒ 钮面回落下限档旧口径 buy1，na 置灰照旧。
    --   点击＝M.buy(player, node.id, u.k_sel)：拒单真值源全在 buy（poor 保持可点、点后拒＋聊天提示，契约不变）。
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
    -- 行为契约（R3 版语义保留）：仅 lock/na 置灰钮；poor 保持可点，点击仍走 M.buy 被拒＋聊天提示
    -- （"不足不部分扣"由 buy 内部保证＝真实下单路径的唯一真值源，不在 UI 层另立第二套判定）。
    if st == 'lock' then
        buy.enabled = false
        -- st=='lock' 由 node.prev 未满解锁线推出 ⇒ prev 必非 nil（state_of 判定序为证），直接取
        buy.tooltip = { 'amap.game_coin_prev_locked', item_display(prev),
            math.min(spent[prev.id] or 0, GameCoinNodes.UNLOCK_SPEND), GameCoinNodes.UNLOCK_SPEND }
    elseif st == 'na' then
        buy.enabled = false
    end

    add_label(body, 'gcs_ihint', { 'amap.game_coin_inspect_hint' }, { font = 'default-small', color = GREY, multiline = true })
end

-- 页脚（§1 同 A）：计数＋提示＋关闭钮
local function build_foot(player, frame, map, u)
    local bal = balance_of(map, player.name)
    local foot = frame.add({ type = 'flow', direction = 'horizontal', name = 'gcs_foot' })
    add_label(foot, 'gcs_foot_cnt', { 'amap.game_coin_shown', u.shown or 0, CAT_N[u.cat] }, { font = 'default-small', color = GREY })
    local tip = add_label(foot, 'gcs_foot_tip', { 'amap.game_coin_foot_b' }, { font = 'default-small', color = DIMMER })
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

    -- 标题栏（comfy_panel/main.lua:162-184 同款：frame_title＋draggable_space＋frame_action_button 关闭钮）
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
    main.style.minimal_height = MAIN_H
    main.style.horizontal_spacing = 6
    build_rail(player, main, map)
    build_center(player, main, map)
    local insp = main.add({ type = 'frame', direction = 'vertical', name = 'gcs_insp', style = 'inside_shallow_frame' })
    insp.style.minimal_width = INSP_W
    insp.style.maximal_width = INSP_W
    build_inspect(player, insp, map)

    build_foot(player, frame, map, u)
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

-- 选中件局部刷新（§6：点格只重建右栏检视台，网格不闪＝B 相对 A 的刷新优势）。
-- 取控件走字面量逐级路径 frame→gcs_main→gcs_insp（每级＝上一级直接子；SKILL 硬约束：player.gui[名] 不递归深层）。
-- 网格内不加选中高亮（T06/U01 实证逐元素角标/描边不可用，规格-B §4 降级：选中态由右栏集中呈现）。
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
    -- 面板下移（G 票并入，制作人原话「他把顶部的一排GUI全部挡掉了…要下滑一些的」）：
    --   y＝顶栏之下（顶栏底缘实测 40→落点 42，见 PANEL_TOP_Y 注释；验收截图＝面板打开态顶栏完整可见）；
    --   x＝按玩家 display_resolution 居中（2.1.21 LuaPlayer 成员实证存在），钳 ≥0；窄屏取 0。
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

-- ===== GUI 事件（加载期注册、两参、不带 filters；先例 comfy_panel/main.lua:311-312。=====
-- ⚠ 前向声明：on_gui_click 内调用 step_k/set_k（Lua local 可见性＝定义在后则编译成全局引用，运行 nil 调用崩）。
local step_k, set_k
local function on_gui_click(event)
    local element = event.element
    if not element or not element.valid then
        return
    end
    -- 顶栏入口按钮（报批单 R4 §2.2）：按名寻址（无 tags，须在下方 tags 守卫之前拦截），点一下开/关面板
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
        u.k_sel = nil   -- 换类＝选中件复位到链首，草稿同步复位（与换件同纪律：不同件下限各异）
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
            u.k_sel = nil   -- 换件＝草稿复位（build_inspect 钳形回填新件下限；不同件下限各异，带旧 K 无意义）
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
        -- 整付（ECON-IMPL2A）：K＝检视台当前草稿（build_inspect 已钳形/文本期未钳＝buy 内闸兜底）；
        --   文本非法态（k_bad）下单＝如实送 0 枚被拒（K_SMALL），不偷偷回落成下限档成交（所见即所买）。
        local u2 = ui_of(player)
        M.buy(player, tags.gcs_buy, u2.k_bad and 0 or u2.k_sel)
        M.refresh(player)
        return
    end
end

-- K 步进（±1 枚）：以检视台当前草稿为基准钳到 [deal.pay, bal]；文本非法＝视为草稿不动、标记清除后回钳。
step_k = function(player, delta)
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
    if not deal then
        return
    end
    local map = ledger()
    local bal = balance_of(map, player.name)
    local base = (type(u.k_sel) == 'number' and u.k_sel >= deal.pay) and u.k_sel or deal.pay
    local nk = base + delta
    if nk > bal then
        nk = bal
    end
    if nk < deal.pay then
        nk = deal.pay
    end
    u.k_sel = nk
    u.k_bad = false
    local insp = frame['gcs_main'] and frame['gcs_main']['gcs_insp']
    if insp and insp.valid then
        insp.clear()
        build_inspect(player, insp, map)
    end
end

-- K 预设档（min/5/10/all）：all＝余额（<下限也如实设，拒单在 buy）；其余钳 [deal.pay, bal]。
set_k = function(player, preset)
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
    if not deal then
        return
    end
    local map = ledger()
    local bal = balance_of(map, player.name)
    local nk
    if preset == 'min' then
        nk = deal.pay
    elseif preset == 'all' then
        nk = math.max(deal.pay, bal)
    else
        nk = tonumber(preset) or deal.pay
    end
    if bal < deal.pay then
        -- 余额低于下限：如实取余额（面板可点、点击被 buy 拒＝真实下单路径唯一真值源，UI 不另立判定）
        nk = bal
    elseif nk > bal then
        nk = bal
    end
    if nk < deal.pay and bal >= deal.pay then
        nk = deal.pay
    end
    u.k_sel = math.floor(nk)
    u.k_bad = false
    local insp = frame['gcs_main'] and frame['gcs_main']['gcs_insp']
    if insp and insp.valid then
        insp.clear()
        build_inspect(player, insp, map)
    end
end

-- K 输入框实时校验＋预览（ECON-IMPL2A；加载期两参注册、零新增 Token）。
-- ⚠ 取值不递归深层：直接消费 event.element（引擎给源控件）＋tags 判定，不 player.gui[名] 寻址（SKILL 硬约束）。
--   整枚解析＝tonumber＋floor(num+0.5)（round-half-up，版本无关写法：'6'→6、'6.9'→7、'-1'→钳 0、'abc'/''→非法；
--   不用 string.format('%d')——其取整行为随 Lua 版本漂移，Factorio 内嵌 5.2 与静态尺 5.4 不同形，禁踩）。
--   文本非法（空/非数字）＝k_bad 标记＋预览行更新，不动草稿 K 值（拒单闸唯一在 M.buy）。
--   超余额＝如实预览 k_over（所见即所输，不硬钳），点击被 buy 拒。
--   节流（放权项·依据）：不防抖——text_changed 只在字符实变时触发、活刷新面＝预览行＋下单钮两控件、
--   成本远低于一次 refresh_selection（既有惯例），加计时器＝新增 Token 注册面（禁区）。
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
    local raw = element.text
    local num = tonumber(raw)
    if not num or num ~= num or num ~= math.floor(num) then
        -- 非数/NaN/小数＝非法（需整枚）。不静默四舍五入：预览 K 与框内文本必须一致（所见即所输）。
        u.k_bad = true
    else
        u.k_bad = false
        u.k_sel = math.max(0, num)
    end
    -- 活刷新预览行＋下单钮 caption（不重建整个右栏：输入框持焦点，重建＝打字中断＝体验坏；
    --   逐控件引用走字面量逐级路径 insp→gcs_ibody→（build_inspect 内 body 直属子；SKILL：深层不递归）。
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
    local value = GameCoinNodes.get_item_value(node.item)
    local k_pd = (not u.k_bad and deal and type(u.k_sel) == 'number' and u.k_sel >= deal.pay) and M.paid_deal(u.k_sel, value) or nil
    local pv_ls, pv_ok = k_preview_ls(u, deal, u.k_sel, k_pd, spent_k, bal)
    pv.caption = pv_ls
    pv.style.font_color = pv_ok and GREEN or ORANGE
    local buy = body['gcs_buy_' .. node.id]
    if buy and buy.valid then
        if not deal then
            buy.caption = { 'amap.game_coin_buy1_na' }
        elseif u.k_bad then
            -- 钮面＝非法输入话术（与预览行同句）：点击送 0＝BAD_AMOUNT 拒——钮讲什么、点了就拒什么。
            buy.caption = { 'amap.game_coin_k_bad' }
        elseif pv_ok then
            buy.caption = { 'amap.game_coin_buy_k', u.k_sel, k_pd.qty, k_pd.change }
        else
            buy.caption = { 'amap.game_coin_buy1', deal.pay, deal.qty, deal.change }
        end
    end
end

-- ESC/关闭：本 frame 无遮挡恢复项；若引擎未销毁则补销毁，重开走 open_or_refresh 重建，全程不报错。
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

-- 命令入口：/shop 开/刷面板（无 admin 门槛；game.player＝打命令的玩家，SKILL 契约 :53；RCON 场景为 nil⇒无操作）。
commands.add_command('shop', { 'amap.game_coin_cmd_help' }, function()
    local player = game.player
    if not player or not player.valid then
        return
    end
    M.open_or_refresh(player)
end)

Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_gui_closed, on_gui_closed)
-- ECON-IMPL2A 整付 K 输入实时预览（加载期两参注册、不带 filters；同事件已有他模块注册先例＝comfy_panel/admin.lua:805，
--   event_core 多播安全，零新增 Token 编号面）。
Event.add(defines.events.on_gui_text_changed, on_gui_text_changed)

-- 载入取证行（身份自证，R2 同款管线：log 进 factorio-current.log。ECON-IMPL 锚＝xp_cost=1 xp_gain=15：
--   13:5x 重锚问答裁定「同步降到 1 枚＝15 经验」覆盖 A 票 150 锚；本行读数＝本票身份自证）
log('[game_coin_shop] loaded frame=' .. SHOP_FRAME .. ' nodes=' .. tostring(#GameCoinNodes.list) .. ' xp_cost=' .. XP_COST_COINS .. ' xp_gain=' .. XP_GAIN_AMOUNT)

return M
