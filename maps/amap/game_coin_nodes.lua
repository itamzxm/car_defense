-- game_coin_nodes.lua ── 局外商店·商品目录模型（从零重写轮 ★T36）
-- 契约真值：AIOS_workspace\坦克保卫战\_scratch\商店重写-G0\02-接口契约书.md
--   §2 = 本模块导出面与条目字段（名称冻结，B/C/E 工按此消费）；
--   §4 = 目录内容 135 条（id↔item↔loc 逐条誊录；id 空间冻结＝存量玩家账本
--        game_coin_nodes/spent/granted 的键位兼容，换 id＝已购断链）。
-- 定位：加载期一次构建、完成后只读的常量池（同 basic_markets item_index 先例）；
--   运行期零执行、零写点；模型层无事件面（零 Token 注册／零事件注册／零延迟任务／
--   零全局注册／零随机；加载依赖只许文件顶层，契约 §10）。
-- 性能四格（契约 §11「nodes 模型」行）：①加载期一次 ②O(135) 查表建索引
--   ③每秒总代价 0（运行期零执行）④纯加载期，与被删实现同量级。

local BasicMarkets = require 'maps.amap.basic_markets'

-- 依赖守卫：价表侧 rarity 查询口由接线契约 §8 提供；缺失＝接线未落地，
-- 锚明抛出让集成序问题当场暴露，不留给运行期一个「call a nil value」。
if BasicMarkets.get_item_rarity == nil then
    error('[game_coin_nodes] maps.amap.basic_markets has no get_item_rarity (wiring contract §8 not landed)')
end

-- ══ 冻结数值（契约 §0-6，不得擅改）══════════════════════════════════════
local MAX_GRANT_PER_ITEM = 10000 -- 每件物品单局发放上限（tank 发放段：先聚合后钳）
local FACE_VALUE         = 50    -- 1 枚游戏币 ＝ 50 金币
local UNLOCK_SPEND       = 10    -- 层解锁步长（枚）：解锁第 k 层 ＝ 累计实付满 (k-1)×10
local LAYER_COUNT        = 10    -- 货架层数（满 90 枚全开）

local POOL_RARITY_CEILING = 300  -- rarity ≥ 此值不入池（artillery-shell＝300 即此）
local FOLD_RARITY_FLOOR   = 11   -- rarity 11..299 一律并入第 LAYER_COUNT 层（12 并入＝armor6/reactor2）

-- 显示键族白名单：条目 loc 字段唯一合法取值；种子写错＝加载期抛，不让裸键上屏
local LOC_FAMILIES = {
    ['item-name']      = true,
    ['entity-name']    = true,
    ['equipment-name'] = true,
}

-- ══ 成交定价（唯一公式，全店统一；shop 只消费本函数结果，不各写一套）════
-- store_deal(单价金币) → { pay=应付枚数, paid_gold=实付金币, qty=可得件数, change=找零金币 }
--   pay       = max(1, ceil(单价 ÷ FACE_VALUE))    （下限 1 枚）
--   paid_gold = pay × FACE_VALUE
--   qty       = floor(paid_gold ÷ 单价)
--   change    = paid_gold − qty × 单价
-- 例：firearm-magazine(3 金)→付 1 枚得 16 件找零 2 金；mech-armor(55000 金)→付 1100 枚得 1 件找零 0 金。
-- 单价 nil 或 ≤0 → nil（无有效价，消费点按「暂不可购」拒绝；不在此改价兜底）。
local function store_deal(value)
    if not value or value <= 0 then
        return nil
    end
    local pay = math.max(1, math.ceil(value / FACE_VALUE))
    local paid_gold = pay * FACE_VALUE
    local qty = math.floor(paid_gold / value)
    return { pay = pay, paid_gold = paid_gold, qty = qty, change = paid_gold - qty * value }
end

-- 归层（全文件唯一判定源，shop 只调用不重述）：
--   1..10 归同号层；11..299 并入第 LAYER_COUNT 层；≥300 出池（nil，不进任何层）
local function layer_of_rarity(rarity)
    if rarity >= POOL_RARITY_CEILING then
        return nil
    end
    if rarity >= FOLD_RARITY_FLOOR then
        return LAYER_COUNT
    end
    return rarity
end

-- ══ 目录种子（契约 §4.1 全表 135 条，逐条誊录；禁增删改序）══════════════
-- 行格式＝{ id, item, loc }；数组顺序即 M.list 顺序、即货架与账本遍历序（确定性锚，E 工按此对撞）。
-- 价值/稀有度不进本表——加载期从 basic_markets 现读（内容真值单一来源）；层号由 rarity 派生，不誊录。
local SEED = {
    {'mag1', 'firearm-magazine', 'item-name'},
    {'mag2', 'piercing-rounds-magazine', 'item-name'},
    {'mag3', 'uranium-rounds-magazine', 'item-name'},
    {'shot1', 'shotgun-shell', 'item-name'},
    {'shot2', 'piercing-shotgun-shell', 'item-name'},
    {'cannon1', 'cannon-shell', 'item-name'},
    {'cannon2', 'uranium-cannon-shell', 'item-name'},
    {'hcannon1', 'explosive-cannon-shell', 'item-name'},
    {'hcannon2', 'explosive-uranium-cannon-shell', 'item-name'},
    {'rocket1', 'rocket', 'item-name'},
    {'rocket2', 'explosive-rocket', 'item-name'},
    {'flame1', 'flamethrower-ammo', 'item-name'},
    {'arty1', 'artillery-shell', 'item-name'},
    {'newammo1', 'tesla-ammo', 'item-name'},
    {'newammo2', 'railgun-ammo', 'item-name'},
    {'expl1', 'explosives', 'item-name'},
    {'expl2', 'land-mine', 'entity-name'},
    {'gun1', 'shotgun', 'item-name'},
    {'gun2', 'submachine-gun', 'item-name'},
    {'gun3', 'tank-machine-gun', 'item-name'},
    {'gun4', 'combat-shotgun', 'item-name'},
    {'launcher1', 'rocket-launcher', 'item-name'},
    {'launcher2', 'teslagun', 'item-name'},
    {'launcher3', 'railgun', 'item-name'},
    {'armor1', 'light-armor', 'item-name'},
    {'armor2', 'heavy-armor', 'item-name'},
    {'armor3', 'modular-armor', 'item-name'},
    {'armor4', 'power-armor', 'item-name'},
    {'armor5', 'power-armor-mk2', 'item-name'},
    {'armor6', 'mech-armor', 'item-name'},
    {'battery1', 'battery-equipment', 'equipment-name'},
    {'battery2', 'battery-mk2-equipment', 'equipment-name'},
    {'battery3', 'battery-mk3-equipment', 'equipment-name'},
    {'shield1', 'energy-shield-equipment', 'equipment-name'},
    {'shield2', 'energy-shield-mk2-equipment', 'equipment-name'},
    {'roboport_eq1', 'personal-roboport-equipment', 'equipment-name'},
    {'roboport_eq2', 'personal-roboport-mk2-equipment', 'equipment-name'},
    {'solar1', 'solar-panel-equipment', 'equipment-name'},
    {'vision1', 'belt-immunity-equipment', 'item-name'},
    {'vision2', 'night-vision-equipment', 'equipment-name'},
    {'exo1', 'exoskeleton-equipment', 'equipment-name'},
    {'exo2', 'toolbelt-equipment', 'equipment-name'},
    {'laserdef1', 'personal-laser-defense-equipment', 'equipment-name'},
    {'reactor1', 'fission-reactor-equipment', 'equipment-name'},
    {'reactor2', 'fusion-reactor-equipment', 'equipment-name'},
    {'wall1', 'stone-wall', 'entity-name'},
    {'wall2', 'gate', 'entity-name'},
    {'turret1', 'gun-turret', 'entity-name'},
    {'turret2', 'laser-turret', 'item-name'},
    {'turret3', 'tesla-turret', 'entity-name'},
    {'turret4', 'rocket-turret', 'entity-name'},
    {'repair1', 'repair-pack', 'item-name'},
    {'belt1', 'transport-belt', 'entity-name'},
    {'belt2', 'fast-transport-belt', 'entity-name'},
    {'belt3', 'express-transport-belt', 'entity-name'},
    {'belt4', 'turbo-transport-belt', 'item-name'},
    {'ubelt1', 'underground-belt', 'entity-name'},
    {'ubelt2', 'fast-underground-belt', 'entity-name'},
    {'ubelt3', 'express-underground-belt', 'entity-name'},
    {'ubelt4', 'turbo-underground-belt', 'item-name'},
    {'splitter1', 'splitter', 'entity-name'},
    {'splitter2', 'fast-splitter', 'entity-name'},
    {'splitter3', 'express-splitter', 'entity-name'},
    {'splitter4', 'turbo-splitter', 'item-name'},
    {'loader1', 'loader', 'entity-name'},
    {'loader2', 'fast-loader', 'entity-name'},
    {'loader3', 'express-loader', 'entity-name'},
    {'inserter1', 'burner-inserter', 'entity-name'},
    {'inserter2', 'inserter', 'entity-name'},
    {'inserter3', 'long-handed-inserter', 'entity-name'},
    {'inserter4', 'fast-inserter', 'entity-name'},
    {'inserter5', 'bulk-inserter', 'entity-name'},
    {'inserter6', 'stack-inserter', 'entity-name'},
    {'chest1', 'wooden-chest', 'entity-name'},
    {'chest2', 'iron-chest', 'entity-name'},
    {'chest3', 'steel-chest', 'entity-name'},
    {'fluid1', 'pipe', 'entity-name'},
    {'fluid2', 'pipe-to-ground', 'entity-name'},
    {'fluid3', 'pump', 'entity-name'},
    {'fluid4', 'storage-tank', 'entity-name'},
    {'pole1', 'small-electric-pole', 'entity-name'},
    {'pole2', 'medium-electric-pole', 'entity-name'},
    {'pole3', 'big-electric-pole', 'entity-name'},
    {'pole4', 'substation', 'entity-name'},
    {'beacon1', 'beacon', 'entity-name'},
    {'bot1', 'construction-robot', 'entity-name'},
    {'bot2', 'passive-provider-chest', 'entity-name'},
    {'bot3', 'storage-chest', 'entity-name'},
    {'bot4', 'roboport', 'entity-name'},
    {'bot5', 'logistic-robot', 'entity-name'},
    {'bot6', 'active-provider-chest', 'entity-name'},
    {'bot7', 'buffer-chest', 'entity-name'},
    {'bot8', 'requester-chest', 'entity-name'},
    {'rail1', 'rail', 'item-name'},
    {'rail2', 'rail-chain-signal', 'entity-name'},
    {'rail3', 'rail-signal', 'entity-name'},
    {'rail4', 'train-stop', 'entity-name'},
    {'rail5', 'rail-ramp', 'entity-name'},
    {'rail6', 'rail-support', 'entity-name'},
    {'wire1', 'small-lamp', 'entity-name'},
    {'wire2', 'arithmetic-combinator', 'entity-name'},
    {'wire3', 'constant-combinator', 'entity-name'},
    {'wire4', 'decider-combinator', 'entity-name'},
    {'wire5', 'power-switch', 'entity-name'},
    {'wire6', 'programmable-speaker', 'entity-name'},
    {'terrain1', 'landfill', 'item-name'},
    {'space1', 'space-platform-foundation', 'item-name'},
    {'space2', 'crusher', 'item-name'},
    {'space3', 'cargo-bay', 'entity-name'},
    {'space4', 'asteroid-collector', 'entity-name'},
    {'space5', 'thruster', 'entity-name'},
    {'vulcanus1', 'foundry', 'entity-name'},
    {'vulcanus2', 'big-mining-drill', 'item-name'},
    {'fulgora1', 'recycler', 'entity-name'},
    {'fulgora2', 'electromagnetic-plant', 'entity-name'},
    {'fulgora3', 'lightning-rod', 'entity-name'},
    {'gleba1', 'nutrients', 'item-name'},
    {'gleba2', 'agricultural-tower', 'entity-name'},
    {'gleba3', 'heating-tower', 'entity-name'},
    {'gleba4', 'artificial-jellynut-soil', 'item-name'},
    {'gleba5', 'artificial-yumako-soil', 'item-name'},
    {'gleba6', 'bioflux', 'item-name'},
    {'nester1', 'captive-biter-spawner', 'item-name'},
    {'quality1', 'quality-module', 'item-name'},
    {'quality2', 'quality-module-2', 'item-name'},
    {'quality3', 'quality-module-3', 'item-name'},
    {'grenade1', 'grenade', 'item-name'},
    {'grenade2', 'cliff-explosives', 'item-name'},
    {'grenade3', 'cluster-grenade', 'item-name'},
    {'capsule1', 'defender-capsule', 'item-name'},
    {'capsule2', 'slowdown-capsule', 'item-name'},
    {'capsule3', 'poison-capsule', 'item-name'},
    {'capsule4', 'distractor-capsule', 'item-name'},
    {'capsule5', 'destroyer-capsule', 'item-name'},
    {'fish1', 'raw-fish', 'item-name'},
}

-- ══ 加载期构建：种子 → 目录条目 → 三索引（list / by_id / by_layer）══════
-- 结构性守卫（契约 §10-9：目录/价表/层号失配＝加载期 error，不许静默跳过）：
--   ①种子 loc 越白名单 ②id 重复（账本键位互踏）③价表查无 rarity ④在池件层号非法。
-- 条目为新建表（list/by_id/by_layer 共享同一引用），种子表保持原样不被改写。
local function build_catalog()
    local list, by_id, by_layer = {}, {}, {}
    for row_index, row in ipairs(SEED) do
        local id, item, loc = row[1], row[2], row[3]
        if not LOC_FAMILIES[loc] then
            error('[game_coin_nodes] seed row #' .. row_index .. ' (' .. tostring(id)
                .. '): loc family ' .. tostring(loc) .. ' not in {item-name, entity-name, equipment-name}')
        end
        if by_id[id] then
            error('[game_coin_nodes] duplicate catalog id: ' .. tostring(id) .. ' (row #' .. row_index .. ')')
        end
        local rarity = BasicMarkets.get_item_rarity(item)
        if rarity == nil then
            -- rarity≥300 是正常出池，不是错误；查无此件才是价表/目录失配
            error('[game_coin_nodes] item ' .. tostring(item) .. ' (id ' .. tostring(id) .. ') has no rarity in basic_markets')
        end
        local value = BasicMarkets.get_item_value(item)
        local enabled = value ~= nil and rarity < POOL_RARITY_CEILING
        local entry = {
            id = id,
            item = item,
            loc = loc,
            rarity = rarity,
            layer = layer_of_rarity(rarity),
            value = value,
            enabled = enabled,
            deal = store_deal(value),
        }
        list[#list + 1] = entry
        by_id[id] = entry
        if enabled then
            local layer = entry.layer
            if type(layer) ~= 'number' or layer < 1 or layer > LAYER_COUNT then
                error('[game_coin_nodes] pooled item ' .. id .. '(' .. item .. ') has invalid layer: ' .. tostring(layer))
            end
            if not by_layer[layer] then
                by_layer[layer] = {}
            end
            by_layer[layer][#by_layer[layer] + 1] = entry
        end
    end
    return list, by_id, by_layer
end

local list, by_id, by_layer = build_catalog()

-- 加载读数（契约 §2：一行 [game_coin_nodes]，含 loaded/pool/disabled 计数；按 list 序遍历＝确定性）
local pool_count = 0
local off_pool = {}
for i = 1, #list do
    if list[i].enabled then
        pool_count = pool_count + 1
    else
        off_pool[#off_pool + 1] = list[i].id .. '(' .. list[i].item .. ')'
    end
end
log('[game_coin_nodes] loaded=' .. #list .. ' pool=' .. pool_count .. ' disabled=' .. #off_pool
    .. (#off_pool > 0 and (' [' .. table.concat(off_pool, ', ') .. ']') or ''))

-- ══ 层推进纯函数 ════════════════════════════════════════════════════════
-- 解锁语义唯一真值：解锁第 k 层 ＝ 累计实付满 (k-1)×UNLOCK_SPEND 枚；
-- 累计实付 ＝ game_coin_spent 全表求和（含历史/孤儿键，不按目录过滤）。shop 只调用不重述。

-- k∈1..10 → (k-1)×10；越界/非数 → nil。tonumber 归一＝外部边界容错
-- （GUI 元件名里取回的层号是字符串，契约 §10-9 允许输入形态容错）。
local function layer_threshold(k)
    local n = tonumber(k)
    if not n or n < 1 or n > LAYER_COUNT or n % 1 ~= 0 then
        return nil
    end
    return (n - 1) * UNLOCK_SPEND
end

-- 实付表求和：全键求和、不按目录过滤；t 为 nil → 0（新玩家常态输入，契约 §2 明定，非兜底）。
-- 值域为整数枚数，整数求和与遍历序无关 ⇒ pairs 不构成分叉面。
local function total_spent_of(spent)
    local total = 0
    for _, v in pairs(spent or {}) do
        total = total + v
    end
    return total
end

-- 已开层数：min(LAYER_COUNT, floor(total ÷ UNLOCK_SPEND) + 1)；total=0 → 1（第 1 层开局即开）
local function open_layer_of(total)
    return math.min(LAYER_COUNT, math.floor(total / UNLOCK_SPEND) + 1)
end

-- 第 k 层是否已开（total ≥ 门槛；第 1 层门槛 0 恒开）
local function layer_open(k, total)
    return total >= layer_threshold(k)
end

-- 导出面＝契约 §2 成员清单，逐字对应；加载完成后全表只读（加载期常量池纪律）
return {
    list = list,
    by_id = by_id,
    by_layer = by_layer,
    MAX_GRANT_PER_ITEM = MAX_GRANT_PER_ITEM,
    FACE_VALUE = FACE_VALUE,
    UNLOCK_SPEND = UNLOCK_SPEND,
    LAYER_COUNT = LAYER_COUNT,
    store_deal = store_deal,
    layer_threshold = layer_threshold,
    total_spent_of = total_spent_of,
    open_layer_of = open_layer_of,
    layer_open = layer_open,
}
