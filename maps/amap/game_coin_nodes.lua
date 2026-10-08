-- maps/amap/game_coin_nodes.lua — 局外成长·节点定义表（全量版＝工单 UAT-GC-C；制作人 2026-10-08 追加裁定：节点池＝商店（market）的全部物品）
-- 性质：纯数据表＋建表期取价校验。无 Token/Global.register、无事件注册、无世界特判、不改引擎状态；
--       节点增删只动本文件。消费点＝maps/amap/tank.lua item_build_car 尾部发放段（经 diff.lua :21 require＋:962 透传），
--       面板＝maps/amap/game_coin_shop.lua。消费侧读取面＝id/item/N/tier/chain/prev（与 R2 表形状一致）；
--       新增字段 loc/tech 为只读附加（loc＝引擎内建 locale 键组 item-name|entity-name|equipment-name，供面板按组发键；
--       tech＝所依本体科技，仅供人读与工具追溯）。旧 25 条 id（a1..j3）整体作废＝未上线无存量玩家，不做迁移（⛔铁律）。
-- 账本契约（R1 骨架，diff.lua :315-320）：map.game_coin_nodes[玩家名][节点id] = 已购层数（整数，永久累加）。
-- 语义（requirements.md 要点 3/4，冻结）：节点＝一份「每局汽车给的固定资源」增项；每购一层耗 N 枚游戏币（标称币价固定，不随市价改）；
--       每局放车时每层实发 floor(N×500 ÷ 现行单价)（最小 1 件），同节点 k 层叠发 k 份；
--       单价＝basic_markets.Public.get_item_value(item) 实时值（人工/改版调价只影响此后数量，已购层数与 N 不回改）。
-- 全量口径（2026-10-08 实算，尺可复跑）：basic_markets.lua market 15 类去重 146 件＝本表 135 条 ＋ 货架黑名单件 11 件无补给位
--       （cargo-wagon/locomotive/fluid-wagon/artillery-wagon/artillery-turret/discharge-defense-equipment/discharge-defense-remote/
--       car/tank/atomic-bomb/flamethrower-turret：在游戏内 market 货架被 blacklist 永不上架，入局外池＝绕过货架既有闸门并顶穿商店定价；
--       制作人一句话可推翻，逐件理由与补位行见 局外成长/节点清单-全量过目件.md §5）。spidertron 在黑名单且无价，不在 146 内；
--       land-mine 的黑名单行（basic_markets.lua:16）系注释＝未生效、货架可买 ⇒ 已入本表（expl2）。
-- 层级依据（制作人 2026-10-07 12:56 裁定）＝Factorio 本体科技解锁顺序：由本机官方数据文件（base+elevated-rails+quality+recycler+space-age，
--       与 qa/mod-pin.json 钉死的实机 mod 集同代）跑科技 DAG 拓扑序实算（尺＝_scratch/UAT-GC-C/tech_derive.py→tech_derived.json，
--       278 科技零环零缺前置）；链内按解锁科技拓扑序，同科技按现价升序。无凭记忆条目；仅 6 件人工补锚（证据行号注在 tech，过目件 §6）。
-- N 规则（可辩护锚）：N ＝ max(1, ceil(参考价 ÷ 500)) ⇒ 每层付出 N×500 金币购买力、到手价值 ≥ N×500−500（欠账恒小于 1 枚币），
--       且 floor(N×500÷价) ≥ 1（高价件不被「最小 1 件」兜底偷工）；参考价取跨类重复件各类最大值（bulk-inserter：logistic=32/logistic_2_0=48，
--       get_item_value 以 pairs 遍历取值不确定 ⇒ 按大值定 N 保守；调价后实发随价自动增减，N 不回改）。
-- 买满本表一遍（每件 1 层）合计＝810 枚；其中 N=1 的链首/低价档占 95 条（参考价 ≤500 一律单币）。
-- 取价断言（机制沿用 R2 报批单 §五）：建表期逐条 get_item_value~=nil ⇒ enabled；取不到记名回报（log disabled=…），不猜价、不改表结构。
local BasicMarkets = require 'maps.amap.basic_markets'

-- 每物品单次发放上限（件）：防撑爆背包的自保值，发放段封顶用；超出取上限（不追加落地）。
local MAX_GRANT_PER_ITEM = 10000

-- ===== ECON-IMPL（2026-10-08 制作人 15:0x 多退少补定形）：商店派生 =====
-- 本表逐条 N 字段（旧模型＝一次付清 max 币解锁一层、每层发 floor(N×500÷价)）随新模型整体弃用：
--   运行期单次付/得件/找零一律按 basic_markets 现价派生（store_deal），链结构（id/item/chain/tier/prev/loc）一字不动；
--   N 保留为只读历史参考（无消费点）。面值 F=50 金币/枚、解锁线 L=每件累计实付 10 枚——账本定稿参数。
-- 消费点：game_coin_shop.lua（购买/面板）、tank.lua item_build_car 尾部发放段。两消费点共用本函数＝单一真值源，
--   防买/发两套公式漂移（制作人亲算例＝gun-turret 64 金→付 2 枚(100)→1 塔＋36 金）。
local FACE_VALUE = 50    -- 1 游戏币 ＝ 50 金币购买力（制作人重锚原话「游戏币价值下降10倍」）
local UNLOCK_SPEND = 10  -- 层解锁线＝该件累计实付满 10 枚（原话「每一层最少花费10个游戏币（防止过快解锁高级物品）」）

-- store_deal(现价) → { pay=单次付(枚), paid_gold=实付金币, qty=每次得(件), change=找零(金币) }；无有效价 ⇒ nil
function store_deal(value)
    if not value or value <= 0 then
        return nil
    end
    local pay = math.max(1, math.ceil(value / FACE_VALUE))
    local paid_gold = pay * FACE_VALUE
    local qty = math.floor(paid_gold / value)
    return { pay = pay, paid_gold = paid_gold, qty = qty, change = paid_gold - qty * value }
end

-- 单次付 × 攒满解锁线所需次数（＝ceil(10/pay)）→ 该件解锁一遍的累计实付（备料尺 lead_store_calc.py 同式）
function unlock_spend(value)
    local d = store_deal(value)
    if not d then
        return nil
    end
    return math.max(1, math.ceil(UNLOCK_SPEND / d.pay)) * d.pay
end

local list = {
    -- firearm-magazine｜弹匣链 tier 1/3｜科技 order 0｜价 3｜N=1 → 每层实发 166 件
    { id = 'mag1', item = 'firearm-magazine', N = 1, tier = 1, chain = 'mag', prev = nil, loc = 'item-name', tech = '开局可造（触发科技/初始配方）' },
    -- piercing-rounds-magazine｜弹匣链 tier 2/3｜科技 order 28｜价 6｜N=1 → 每层实发 83 件
    { id = 'mag2', item = 'piercing-rounds-magazine', N = 1, tier = 2, chain = 'mag', prev = 'mag1', loc = 'item-name', tech = 'military-2' },
    -- uranium-rounds-magazine｜弹匣链 tier 3/3｜科技 order 222｜价 20｜N=1 → 每层实发 25 件
    { id = 'mag3', item = 'uranium-rounds-magazine', N = 1, tier = 3, chain = 'mag', prev = 'mag2', loc = 'item-name', tech = 'uranium-ammo' },
    -- shotgun-shell｜霰弹链 tier 1/2｜科技 order 14｜价 3｜N=1 → 每层实发 166 件
    { id = 'shot1', item = 'shotgun-shell', N = 1, tier = 1, chain = 'shot', prev = nil, loc = 'item-name', tech = 'military' },
    -- piercing-shotgun-shell｜霰弹链 tier 2/2｜科技 order 97｜价 8｜N=1 → 每层实发 62 件
    { id = 'shot2', item = 'piercing-shotgun-shell', N = 1, tier = 2, chain = 'shot', prev = 'shot1', loc = 'item-name', tech = 'military-3' },
    -- cannon-shell｜炮弹链 tier 1/2｜科技 order 149｜价 8｜N=1 → 每层实发 62 件
    { id = 'cannon1', item = 'cannon-shell', N = 1, tier = 1, chain = 'cannon', prev = nil, loc = 'item-name', tech = 'tank' },
    -- uranium-cannon-shell｜炮弹链 tier 2/2｜科技 order 222｜价 16｜N=1 → 每层实发 31 件
    { id = 'cannon2', item = 'uranium-cannon-shell', N = 1, tier = 2, chain = 'cannon', prev = 'cannon1', loc = 'item-name', tech = 'uranium-ammo' },
    -- explosive-cannon-shell｜高爆炮弹链 tier 1/2｜科技 order 149｜价 12｜N=1 → 每层实发 41 件
    { id = 'hcannon1', item = 'explosive-cannon-shell', N = 1, tier = 1, chain = 'hcannon', prev = nil, loc = 'item-name', tech = 'tank' },
    -- explosive-uranium-cannon-shell｜高爆炮弹链 tier 2/2｜科技 order 222｜价 20｜N=1 → 每层实发 25 件
    { id = 'hcannon2', item = 'explosive-uranium-cannon-shell', N = 1, tier = 2, chain = 'hcannon', prev = 'hcannon1', loc = 'item-name', tech = 'uranium-ammo' },
    -- rocket｜火箭弹链 tier 1/2｜科技 order 142｜价 45｜N=1 → 每层实发 11 件
    { id = 'rocket1', item = 'rocket', N = 1, tier = 1, chain = 'rocket', prev = nil, loc = 'item-name', tech = 'rocketry' },
    -- explosive-rocket｜火箭弹链 tier 2/2｜科技 order 143｜价 50｜N=1 → 每层实发 10 件
    { id = 'rocket2', item = 'explosive-rocket', N = 1, tier = 2, chain = 'rocket', prev = 'rocket1', loc = 'item-name', tech = 'explosive-rocketry' },
    -- flamethrower-ammo｜燃烧弹链 tier 1/1｜科技 order 59｜价 20｜N=1 → 每层实发 25 件
    { id = 'flame1', item = 'flamethrower-ammo', N = 1, tier = 1, chain = 'flame', prev = nil, loc = 'item-name', tech = 'flamethrower' },
    -- artillery-shell｜火炮弹药链 tier 1/1｜科技 order 169｜价 64｜N=1 → 每层实发 7 件
    { id = 'arty1', item = 'artillery-shell', N = 1, tier = 1, chain = 'arty', prev = nil, loc = 'item-name', tech = 'artillery' },
    -- tesla-ammo｜新武器弹药链 tier 1/2｜科技 order 210｜价 170｜N=1 → 每层实发 2 件
    { id = 'newammo1', item = 'tesla-ammo', N = 1, tier = 1, chain = 'newammo', prev = nil, loc = 'item-name', tech = 'tesla-weapons' },
    -- railgun-ammo｜新武器弹药链 tier 2/2｜科技 order 266｜价 500｜N=1 → 每层实发 1 件
    { id = 'newammo2', item = 'railgun-ammo', N = 1, tier = 2, chain = 'newammo', prev = 'newammo1', loc = 'item-name', tech = 'railgun' },
    -- explosives｜炸药与地雷链 tier 1/2｜科技 order 79｜价 3｜N=1 → 每层实发 166 件
    { id = 'expl1', item = 'explosives', N = 1, tier = 1, chain = 'expl', prev = nil, loc = 'item-name', tech = 'explosives' },
    -- land-mine｜炸药与地雷链 tier 2/2｜科技 order 83｜价 10｜N=1 → 每层实发 50 件
    { id = 'expl2', item = 'land-mine', N = 1, tier = 2, chain = 'expl', prev = 'expl1', loc = 'entity-name', tech = 'land-mine' },
    -- shotgun｜枪械链 tier 1/4｜科技 order 14｜价 40｜N=1 → 每层实发 12 件
    { id = 'gun1', item = 'shotgun', N = 1, tier = 1, chain = 'gun', prev = nil, loc = 'item-name', tech = 'military' },
    -- submachine-gun｜枪械链 tier 2/4｜科技 order 14｜价 50｜N=1 → 每层实发 10 件
    { id = 'gun2', item = 'submachine-gun', N = 1, tier = 2, chain = 'gun', prev = 'gun1', loc = 'item-name', tech = 'military' },
    -- tank-machine-gun｜枪械链 tier 3/4｜科技 order 149｜价 600｜N=2 → 每层实发 1 件
    { id = 'gun3', item = 'tank-machine-gun', N = 2, tier = 3, chain = 'gun', prev = 'gun2', loc = 'item-name', tech = 'tank（无生产配方：坦克自带枪管，item.lua:3294 type=gun hidden=true）' },
    -- combat-shotgun｜枪械链 tier 4/4｜科技 order 168｜价 400｜N=1 → 每层实发 1 件
    { id = 'gun4', item = 'combat-shotgun', N = 1, tier = 4, chain = 'gun', prev = 'gun3', loc = 'item-name', tech = 'military-4' },
    -- rocket-launcher｜发射器链 tier 1/3｜科技 order 142｜价 500｜N=1 → 每层实发 1 件
    { id = 'launcher1', item = 'rocket-launcher', N = 1, tier = 1, chain = 'launcher', prev = nil, loc = 'item-name', tech = 'rocketry' },
    -- teslagun｜发射器链 tier 2/3｜科技 order 210｜价 6000｜N=12 → 每层实发 1 件
    { id = 'launcher2', item = 'teslagun', N = 12, tier = 2, chain = 'launcher', prev = 'launcher1', loc = 'item-name', tech = 'tesla-weapons' },
    -- railgun｜发射器链 tier 3/3｜科技 order 266｜价 20000｜N=40 → 每层实发 1 件
    { id = 'launcher3', item = 'railgun', N = 40, tier = 3, chain = 'launcher', prev = 'launcher2', loc = 'item-name', tech = 'railgun' },
    -- light-armor｜护甲链 tier 1/6｜科技 order 0｜价 25｜N=1 → 每层实发 20 件
    { id = 'armor1', item = 'light-armor', N = 1, tier = 1, chain = 'armor', prev = nil, loc = 'item-name', tech = '开局可造（触发科技/初始配方）' },
    -- heavy-armor｜护甲链 tier 2/6｜科技 order 27｜价 250｜N=1 → 每层实发 2 件
    { id = 'armor2', item = 'heavy-armor', N = 1, tier = 2, chain = 'armor', prev = 'armor1', loc = 'item-name', tech = 'heavy-armor' },
    -- modular-armor｜护甲链 tier 3/6｜科技 order 38｜价 750｜N=2 → 每层实发 1 件
    { id = 'armor3', item = 'modular-armor', N = 2, tier = 3, chain = 'armor', prev = 'armor2', loc = 'item-name', tech = 'modular-armor' },
    -- power-armor｜护甲链 tier 4/6｜科技 order 104｜价 5000｜N=10 → 每层实发 1 件
    { id = 'armor4', item = 'power-armor', N = 10, tier = 4, chain = 'armor', prev = 'armor3', loc = 'item-name', tech = 'power-armor' },
    -- power-armor-mk2｜护甲链 tier 5/6｜科技 order 178｜价 35000｜N=70 → 每层实发 1 件
    { id = 'armor5', item = 'power-armor-mk2', N = 70, tier = 5, chain = 'armor', prev = 'armor4', loc = 'item-name', tech = 'power-armor-mk2' },
    -- mech-armor｜护甲链 tier 6/6｜科技 order 179｜价 55000｜N=110 → 每层实发 1 件
    { id = 'armor6', item = 'mech-armor', N = 110, tier = 6, chain = 'armor', prev = 'armor5', loc = 'item-name', tech = 'mech-armor' },
    -- battery-equipment｜电池装备链 tier 1/3｜科技 order 70｜价 160｜N=1 → 每层实发 3 件
    { id = 'battery1', item = 'battery-equipment', N = 1, tier = 1, chain = 'battery', prev = nil, loc = 'equipment-name', tech = 'battery-equipment' },
    -- battery-mk2-equipment｜电池装备链 tier 2/3｜科技 order 105｜价 5000｜N=10 → 每层实发 1 件
    { id = 'battery2', item = 'battery-mk2-equipment', N = 10, tier = 2, chain = 'battery', prev = 'battery1', loc = 'equipment-name', tech = 'battery-mk2-equipment' },
    -- battery-mk3-equipment｜电池装备链 tier 3/3｜科技 order 130｜价 17500｜N=35 → 每层实发 1 件
    { id = 'battery3', item = 'battery-mk3-equipment', N = 35, tier = 3, chain = 'battery', prev = 'battery2', loc = 'equipment-name', tech = 'battery-mk3-equipment' },
    -- energy-shield-equipment｜护盾装备链 tier 1/2｜科技 order 58｜价 400｜N=1 → 每层实发 1 件
    { id = 'shield1', item = 'energy-shield-equipment', N = 1, tier = 1, chain = 'shield', prev = nil, loc = 'equipment-name', tech = 'energy-shield-equipment' },
    -- energy-shield-mk2-equipment｜护盾装备链 tier 2/2｜科技 order 107｜价 4000｜N=8 → 每层实发 1 件
    { id = 'shield2', item = 'energy-shield-mk2-equipment', N = 8, tier = 2, chain = 'shield', prev = 'shield1', loc = 'equipment-name', tech = 'energy-shield-mk2-equipment' },
    -- personal-roboport-equipment｜随身机器人库链 tier 1/2｜科技 order 140｜价 1000｜N=2 → 每层实发 1 件
    { id = 'roboport_eq1', item = 'personal-roboport-equipment', N = 2, tier = 1, chain = 'roboport_eq', prev = nil, loc = 'equipment-name', tech = 'personal-roboport-equipment' },
    -- personal-roboport-mk2-equipment｜随身机器人库链 tier 2/2｜科技 order 176｜价 5000｜N=10 → 每层实发 1 件
    { id = 'roboport_eq2', item = 'personal-roboport-mk2-equipment', N = 10, tier = 2, chain = 'roboport_eq', prev = 'roboport_eq1', loc = 'equipment-name', tech = 'personal-roboport-mk2-equipment' },
    -- solar-panel-equipment｜太阳能装备链 tier 1/1｜科技 order 49｜价 240｜N=1 → 每层实发 2 件
    { id = 'solar1', item = 'solar-panel-equipment', N = 1, tier = 1, chain = 'solar', prev = nil, loc = 'equipment-name', tech = 'solar-panel-equipment' },
    -- belt-immunity-equipment｜夜视与带免装备链 tier 1/2｜科技 order 50｜价 200｜N=1 → 每层实发 2 件
    { id = 'vision1', item = 'belt-immunity-equipment', N = 1, tier = 1, chain = 'vision', prev = nil, loc = 'item-name', tech = 'belt-immunity-equipment' },
    -- night-vision-equipment｜夜视与带免装备链 tier 2/2｜科技 order 51｜价 250｜N=1 → 每层实发 2 件
    { id = 'vision2', item = 'night-vision-equipment', N = 1, tier = 2, chain = 'vision', prev = 'vision1', loc = 'equipment-name', tech = 'night-vision-equipment' },
    -- exoskeleton-equipment｜外骨骼与工具带链 tier 1/2｜科技 order 103｜价 1000｜N=2 → 每层实发 1 件
    { id = 'exo1', item = 'exoskeleton-equipment', N = 2, tier = 1, chain = 'exo', prev = nil, loc = 'equipment-name', tech = 'exoskeleton-equipment' },
    -- toolbelt-equipment｜外骨骼与工具带链 tier 2/2｜科技 order 274｜价 3000｜N=6 → 每层实发 1 件
    { id = 'exo2', item = 'toolbelt-equipment', N = 6, tier = 2, chain = 'exo', prev = 'exo1', loc = 'equipment-name', tech = 'toolbelt-equipment' },
    -- personal-laser-defense-equipment｜个人激光防御链 tier 1/1｜科技 order 108｜价 4000｜N=8 → 每层实发 1 件
    { id = 'laserdef1', item = 'personal-laser-defense-equipment', N = 8, tier = 1, chain = 'laserdef', prev = nil, loc = 'equipment-name', tech = 'personal-laser-defense-equipment' },
    -- fission-reactor-equipment｜反应堆装备链 tier 1/2｜科技 order 160｜价 9500｜N=19 → 每层实发 1 件
    { id = 'reactor1', item = 'fission-reactor-equipment', N = 19, tier = 1, chain = 'reactor', prev = nil, loc = 'equipment-name', tech = 'fission-reactor-equipment' },
    -- fusion-reactor-equipment｜反应堆装备链 tier 2/2｜科技 order 265｜价 27500｜N=55 → 每层实发 1 件
    { id = 'reactor2', item = 'fusion-reactor-equipment', N = 55, tier = 2, chain = 'reactor', prev = 'reactor1', loc = 'equipment-name', tech = 'fusion-reactor-equipment' },
    -- stone-wall｜城墙链 tier 1/2｜科技 order 54｜价 4｜N=1 → 每层实发 125 件
    { id = 'wall1', item = 'stone-wall', N = 1, tier = 1, chain = 'wall', prev = nil, loc = 'entity-name', tech = 'stone-wall' },
    -- gate｜城墙链 tier 2/2｜科技 order 55｜价 8｜N=1 → 每层实发 62 件
    { id = 'wall2', item = 'gate', N = 1, tier = 2, chain = 'wall', prev = 'wall1', loc = 'entity-name', tech = 'gate' },
    -- gun-turret｜炮塔链 tier 1/4｜科技 order 7｜价 64｜N=1 → 每层实发 7 件
    { id = 'turret1', item = 'gun-turret', N = 1, tier = 1, chain = 'turret', prev = nil, loc = 'entity-name', tech = 'gun-turret' },
    -- laser-turret｜炮塔链 tier 2/4｜科技 order 89｜价 1024｜N=3 → 每层实发 1 件
    { id = 'turret2', item = 'laser-turret', N = 3, tier = 2, chain = 'turret', prev = 'turret1', loc = 'item-name', tech = 'laser-turret' },
    -- tesla-turret｜炮塔链 tier 3/4｜科技 order 210｜价 30750｜N=62 → 每层实发 1 件
    { id = 'turret3', item = 'tesla-turret', N = 62, tier = 3, chain = 'turret', prev = 'turret2', loc = 'entity-name', tech = 'tesla-weapons' },
    -- rocket-turret｜炮塔链 tier 4/4｜科技 order 256｜价 10000｜N=20 → 每层实发 1 件
    { id = 'turret4', item = 'rocket-turret', N = 20, tier = 4, chain = 'turret', prev = 'turret3', loc = 'entity-name', tech = 'rocket-turret' },
    -- repair-pack｜维修包链 tier 1/1｜科技 order 18｜价 8｜N=1 → 每层实发 62 件
    { id = 'repair1', item = 'repair-pack', N = 1, tier = 1, chain = 'repair', prev = nil, loc = 'item-name', tech = 'repair-pack' },
    -- transport-belt｜传送带链 tier 1/4｜科技 order 0｜价 4｜N=1 → 每层实发 125 件
    { id = 'belt1', item = 'transport-belt', N = 1, tier = 1, chain = 'belt', prev = nil, loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- fast-transport-belt｜传送带链 tier 2/4｜科技 order 13｜价 8｜N=1 → 每层实发 62 件
    { id = 'belt2', item = 'fast-transport-belt', N = 1, tier = 2, chain = 'belt', prev = 'belt1', loc = 'entity-name', tech = 'logistics-2' },
    -- express-transport-belt｜传送带链 tier 3/4｜科技 order 121｜价 24｜N=1 → 每层实发 20 件
    { id = 'belt3', item = 'express-transport-belt', N = 1, tier = 3, chain = 'belt', prev = 'belt2', loc = 'entity-name', tech = 'logistics-3' },
    -- turbo-transport-belt｜传送带链 tier 4/4｜科技 order 221｜价 120｜N=1 → 每层实发 4 件
    { id = 'belt4', item = 'turbo-transport-belt', N = 1, tier = 4, chain = 'belt', prev = 'belt3', loc = 'item-name', tech = 'turbo-transport-belt' },
    -- underground-belt｜地下传送带链 tier 1/4｜科技 order 12｜价 8｜N=1 → 每层实发 62 件
    { id = 'ubelt1', item = 'underground-belt', N = 1, tier = 1, chain = 'ubelt', prev = nil, loc = 'entity-name', tech = 'logistics' },
    -- fast-underground-belt｜地下传送带链 tier 2/4｜科技 order 13｜价 32｜N=1 → 每层实发 15 件
    { id = 'ubelt2', item = 'fast-underground-belt', N = 1, tier = 2, chain = 'ubelt', prev = 'ubelt1', loc = 'entity-name', tech = 'logistics-2' },
    -- express-underground-belt｜地下传送带链 tier 3/4｜科技 order 121｜价 64｜N=1 → 每层实发 7 件
    { id = 'ubelt3', item = 'express-underground-belt', N = 1, tier = 3, chain = 'ubelt', prev = 'ubelt2', loc = 'entity-name', tech = 'logistics-3' },
    -- turbo-underground-belt｜地下传送带链 tier 4/4｜科技 order 221｜价 480｜N=1 → 每层实发 1 件
    { id = 'ubelt4', item = 'turbo-underground-belt', N = 1, tier = 4, chain = 'ubelt', prev = 'ubelt3', loc = 'item-name', tech = 'turbo-transport-belt' },
    -- splitter｜分流器链 tier 1/4｜科技 order 12｜价 16｜N=1 → 每层实发 31 件
    { id = 'splitter1', item = 'splitter', N = 1, tier = 1, chain = 'splitter', prev = nil, loc = 'entity-name', tech = 'logistics' },
    -- fast-splitter｜分流器链 tier 2/4｜科技 order 13｜价 48｜N=1 → 每层实发 10 件
    { id = 'splitter2', item = 'fast-splitter', N = 1, tier = 2, chain = 'splitter', prev = 'splitter1', loc = 'entity-name', tech = 'logistics-2' },
    -- express-splitter｜分流器链 tier 3/4｜科技 order 121｜价 128｜N=1 → 每层实发 3 件
    { id = 'splitter3', item = 'express-splitter', N = 1, tier = 3, chain = 'splitter', prev = 'splitter2', loc = 'entity-name', tech = 'logistics-3' },
    -- turbo-splitter｜分流器链 tier 4/4｜科技 order 221｜价 960｜N=2 → 每层实发 1 件
    { id = 'splitter4', item = 'turbo-splitter', N = 2, tier = 4, chain = 'splitter', prev = 'splitter3', loc = 'item-name', tech = 'turbo-transport-belt' },
    -- loader｜装载器链 tier 1/3｜科技 order 12｜价 256｜N=1 → 每层实发 1 件
    { id = 'loader1', item = 'loader', N = 1, tier = 1, chain = 'loader', prev = nil, loc = 'entity-name', tech = '本体无解锁科技（recipe.lua:1096 enabled=false＋hidden=true，全数据树无 unlock-recipe 记录）' },
    -- fast-loader｜装载器链 tier 2/3｜科技 order 13｜价 512｜N=2 → 每层实发 1 件
    { id = 'loader2', item = 'fast-loader', N = 2, tier = 2, chain = 'loader', prev = 'loader1', loc = 'entity-name', tech = '本体无解锁科技（recipe.lua:2053 enabled=false＋hidden=true）' },
    -- express-loader｜装载器链 tier 3/3｜科技 order 121｜价 768｜N=2 → 每层实发 1 件
    { id = 'loader3', item = 'express-loader', N = 2, tier = 3, chain = 'loader', prev = 'loader2', loc = 'entity-name', tech = '本体无解锁科技（recipe.lua:2066 enabled=false＋hidden=true）' },
    -- burner-inserter｜机械臂链 tier 1/6｜科技 order 0｜价 4｜N=1 → 每层实发 125 件
    { id = 'inserter1', item = 'burner-inserter', N = 1, tier = 1, chain = 'inserter', prev = nil, loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- inserter｜机械臂链 tier 2/6｜科技 order 1｜价 8｜N=1 → 每层实发 62 件
    { id = 'inserter2', item = 'inserter', N = 1, tier = 2, chain = 'inserter', prev = 'inserter1', loc = 'entity-name', tech = 'electronics' },
    -- long-handed-inserter｜机械臂链 tier 3/6｜科技 order 4｜价 12｜N=1 → 每层实发 41 件
    { id = 'inserter3', item = 'long-handed-inserter', N = 1, tier = 3, chain = 'inserter', prev = 'inserter2', loc = 'entity-name', tech = 'automation' },
    -- fast-inserter｜机械臂链 tier 4/6｜科技 order 6｜价 16｜N=1 → 每层实发 31 件
    { id = 'inserter4', item = 'fast-inserter', N = 1, tier = 4, chain = 'inserter', prev = 'inserter3', loc = 'entity-name', tech = 'fast-inserter' },
    -- bulk-inserter｜机械臂链 tier 5/6｜科技 order 34｜价 48｜N=1 → 每层实发 10 件
    { id = 'inserter5', item = 'bulk-inserter', N = 1, tier = 5, chain = 'inserter', prev = 'inserter4', loc = 'entity-name', tech = 'bulk-inserter' },
    -- stack-inserter｜机械臂链 tier 6/6｜科技 order 270｜价 72｜N=1 → 每层实发 6 件
    { id = 'inserter6', item = 'stack-inserter', N = 1, tier = 6, chain = 'inserter', prev = 'inserter5', loc = 'entity-name', tech = 'stack-inserter' },
    -- wooden-chest｜箱子链 tier 1/3｜科技 order 0｜价 3｜N=1 → 每层实发 166 件
    { id = 'chest1', item = 'wooden-chest', N = 1, tier = 1, chain = 'chest', prev = nil, loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- iron-chest｜箱子链 tier 2/3｜科技 order 0｜价 10｜N=1 → 每层实发 50 件
    { id = 'chest2', item = 'iron-chest', N = 1, tier = 2, chain = 'chest', prev = 'chest1', loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- steel-chest｜箱子链 tier 3/3｜科技 order 19｜价 24｜N=1 → 每层实发 20 件
    { id = 'chest3', item = 'steel-chest', N = 1, tier = 3, chain = 'chest', prev = 'chest2', loc = 'entity-name', tech = 'steel-processing' },
    -- pipe｜管道与储液链 tier 1/4｜科技 order 2｜价 2｜N=1 → 每层实发 250 件
    { id = 'fluid1', item = 'pipe', N = 1, tier = 1, chain = 'fluid', prev = nil, loc = 'entity-name', tech = 'steam-power' },
    -- pipe-to-ground｜管道与储液链 tier 2/4｜科技 order 2｜价 8｜N=1 → 每层实发 62 件
    { id = 'fluid2', item = 'pipe-to-ground', N = 1, tier = 2, chain = 'fluid', prev = 'fluid1', loc = 'entity-name', tech = 'steam-power' },
    -- pump｜管道与储液链 tier 3/4｜科技 order 26｜价 16｜N=1 → 每层实发 31 件
    { id = 'fluid3', item = 'pump', N = 1, tier = 3, chain = 'fluid', prev = 'fluid2', loc = 'entity-name', tech = 'fluid-handling' },
    -- storage-tank｜管道与储液链 tier 4/4｜科技 order 26｜价 32｜N=1 → 每层实发 15 件
    { id = 'fluid4', item = 'storage-tank', N = 1, tier = 4, chain = 'fluid', prev = 'fluid3', loc = 'entity-name', tech = 'fluid-handling' },
    -- small-electric-pole｜电网杆链 tier 1/4｜科技 order 1｜价 2｜N=1 → 每层实发 250 件
    { id = 'pole1', item = 'small-electric-pole', N = 1, tier = 1, chain = 'pole', prev = nil, loc = 'entity-name', tech = 'electronics' },
    -- medium-electric-pole｜电网杆链 tier 2/4｜科技 order 23｜价 12｜N=1 → 每层实发 41 件
    { id = 'pole2', item = 'medium-electric-pole', N = 1, tier = 2, chain = 'pole', prev = 'pole1', loc = 'entity-name', tech = 'electric-energy-distribution-1' },
    -- big-electric-pole｜电网杆链 tier 3/4｜科技 order 23｜价 24｜N=1 → 每层实发 20 件
    { id = 'pole3', item = 'big-electric-pole', N = 1, tier = 3, chain = 'pole', prev = 'pole2', loc = 'entity-name', tech = 'electric-energy-distribution-1' },
    -- substation｜电网杆链 tier 4/4｜科技 order 78｜价 96｜N=1 → 每层实发 5 件
    { id = 'pole4', item = 'substation', N = 1, tier = 4, chain = 'pole', prev = 'pole3', loc = 'entity-name', tech = 'electric-energy-distribution-2' },
    -- beacon｜信标链 tier 1/1｜科技 order 115｜价 5096｜N=11 → 每层实发 1 件
    { id = 'beacon1', item = 'beacon', N = 11, tier = 1, chain = 'beacon', prev = nil, loc = 'entity-name', tech = 'effect-transmission' },
    -- construction-robot｜机器人与物流箱链 tier 1/8｜科技 order 138｜价 28｜N=1 → 每层实发 17 件
    { id = 'bot1', item = 'construction-robot', N = 1, tier = 1, chain = 'bot', prev = nil, loc = 'entity-name', tech = 'construction-robotics' },
    -- passive-provider-chest｜机器人与物流箱链 tier 2/8｜科技 order 138｜价 128｜N=1 → 每层实发 3 件
    { id = 'bot2', item = 'passive-provider-chest', N = 1, tier = 2, chain = 'bot', prev = 'bot1', loc = 'entity-name', tech = 'construction-robotics' },
    -- storage-chest｜机器人与物流箱链 tier 3/8｜科技 order 138｜价 128｜N=1 → 每层实发 3 件
    { id = 'bot3', item = 'storage-chest', N = 1, tier = 3, chain = 'bot', prev = 'bot2', loc = 'entity-name', tech = 'construction-robotics' },
    -- roboport｜机器人与物流箱链 tier 4/8｜科技 order 138｜价 4096｜N=9 → 每层实发 1 件
    { id = 'bot4', item = 'roboport', N = 9, tier = 4, chain = 'bot', prev = 'bot3', loc = 'entity-name', tech = 'construction-robotics' },
    -- logistic-robot｜机器人与物流箱链 tier 5/8｜科技 order 139｜价 28｜N=1 → 每层实发 17 件
    { id = 'bot5', item = 'logistic-robot', N = 1, tier = 5, chain = 'bot', prev = 'bot4', loc = 'entity-name', tech = 'logistic-robotics' },
    -- active-provider-chest｜机器人与物流箱链 tier 6/8｜科技 order 167｜价 128｜N=1 → 每层实发 3 件
    { id = 'bot6', item = 'active-provider-chest', N = 1, tier = 6, chain = 'bot', prev = 'bot5', loc = 'entity-name', tech = 'logistic-system' },
    -- buffer-chest｜机器人与物流箱链 tier 7/8｜科技 order 167｜价 128｜N=1 → 每层实发 3 件
    { id = 'bot7', item = 'buffer-chest', N = 1, tier = 7, chain = 'bot', prev = 'bot6', loc = 'entity-name', tech = 'logistic-system' },
    -- requester-chest｜机器人与物流箱链 tier 8/8｜科技 order 167｜价 128｜N=1 → 每层实发 3 件
    { id = 'bot8', item = 'requester-chest', N = 1, tier = 8, chain = 'bot', prev = 'bot7', loc = 'entity-name', tech = 'logistic-system' },
    -- rail｜铁路链 tier 1/6｜科技 order 43｜价 4｜N=1 → 每层实发 125 件
    { id = 'rail1', item = 'rail', N = 1, tier = 1, chain = 'rail', prev = nil, loc = 'item-name', tech = 'railway' },
    -- rail-chain-signal｜铁路链 tier 2/6｜科技 order 44｜价 8｜N=1 → 每层实发 62 件
    { id = 'rail2', item = 'rail-chain-signal', N = 1, tier = 2, chain = 'rail', prev = 'rail1', loc = 'entity-name', tech = 'automated-rail-transportation' },
    -- rail-signal｜铁路链 tier 3/6｜科技 order 44｜价 8｜N=1 → 每层实发 62 件
    { id = 'rail3', item = 'rail-signal', N = 1, tier = 3, chain = 'rail', prev = 'rail2', loc = 'entity-name', tech = 'automated-rail-transportation' },
    -- train-stop｜铁路链 tier 4/6｜科技 order 44｜价 32｜N=1 → 每层实发 15 件
    { id = 'rail4', item = 'train-stop', N = 1, tier = 4, chain = 'rail', prev = 'rail3', loc = 'entity-name', tech = 'automated-rail-transportation' },
    -- rail-ramp｜铁路链 tier 5/6｜科技 order 117｜价 225｜N=1 → 每层实发 2 件
    { id = 'rail5', item = 'rail-ramp', N = 1, tier = 5, chain = 'rail', prev = 'rail4', loc = 'entity-name', tech = 'elevated-rail' },
    -- rail-support｜铁路链 tier 6/6｜科技 order 117｜价 1000｜N=2 → 每层实发 1 件
    { id = 'rail6', item = 'rail-support', N = 2, tier = 6, chain = 'rail', prev = 'rail5', loc = 'entity-name', tech = 'elevated-rail' },
    -- small-lamp｜线路与组合器链 tier 1/6｜科技 order 8｜价 4｜N=1 → 每层实发 125 件
    { id = 'wire1', item = 'small-lamp', N = 1, tier = 1, chain = 'wire', prev = nil, loc = 'entity-name', tech = 'lamp' },
    -- arithmetic-combinator｜线路与组合器链 tier 2/6｜科技 order 10｜价 16｜N=1 → 每层实发 31 件
    { id = 'wire2', item = 'arithmetic-combinator', N = 1, tier = 2, chain = 'wire', prev = 'wire1', loc = 'entity-name', tech = 'circuit-network' },
    -- constant-combinator｜线路与组合器链 tier 3/6｜科技 order 10｜价 16｜N=1 → 每层实发 31 件
    { id = 'wire3', item = 'constant-combinator', N = 1, tier = 3, chain = 'wire', prev = 'wire2', loc = 'entity-name', tech = 'circuit-network' },
    -- decider-combinator｜线路与组合器链 tier 4/6｜科技 order 10｜价 16｜N=1 → 每层实发 31 件
    { id = 'wire4', item = 'decider-combinator', N = 1, tier = 4, chain = 'wire', prev = 'wire3', loc = 'entity-name', tech = 'circuit-network' },
    -- power-switch｜线路与组合器链 tier 5/6｜科技 order 10｜价 16｜N=1 → 每层实发 31 件
    { id = 'wire5', item = 'power-switch', N = 1, tier = 5, chain = 'wire', prev = 'wire4', loc = 'entity-name', tech = 'circuit-network' },
    -- programmable-speaker｜线路与组合器链 tier 6/6｜科技 order 10｜价 24｜N=1 → 每层实发 20 件
    { id = 'wire6', item = 'programmable-speaker', N = 1, tier = 6, chain = 'wire', prev = 'wire5', loc = 'entity-name', tech = 'circuit-network' },
    -- landfill｜填土链 tier 1/1｜科技 order 11｜价 5｜N=1 → 每层实发 100 件
    { id = 'terrain1', item = 'landfill', N = 1, tier = 1, chain = 'terrain', prev = nil, loc = 'item-name', tech = 'landfill' },
    -- space-platform-foundation｜太空平台链 tier 1/5｜科技 order 184｜价 150｜N=1 → 每层实发 3 件
    { id = 'space1', item = 'space-platform-foundation', N = 1, tier = 1, chain = 'space', prev = nil, loc = 'item-name', tech = 'rocket-silo（space-age/base-data-updates.lua:65 重写发射井效果解锁）' },
    -- crusher｜太空平台链 tier 2/5｜科技 order 185｜价 525｜N=2 → 每层实发 1 件
    { id = 'space2', item = 'crusher', N = 2, tier = 2, chain = 'space', prev = 'space1', loc = 'item-name', tech = 'space-platform' },
    -- cargo-bay｜太空平台链 tier 3/5｜科技 order 185｜价 600｜N=2 → 每层实发 1 件
    { id = 'space3', item = 'cargo-bay', N = 2, tier = 3, chain = 'space', prev = 'space2', loc = 'entity-name', tech = 'space-platform' },
    -- asteroid-collector｜太空平台链 tier 4/5｜科技 order 185｜价 1000｜N=2 → 每层实发 1 件
    { id = 'space4', item = 'asteroid-collector', N = 2, tier = 4, chain = 'space', prev = 'space3', loc = 'entity-name', tech = 'space-platform' },
    -- thruster｜太空平台链 tier 5/5｜科技 order 197｜价 1800｜N=4 → 每层实发 1 件
    { id = 'space5', item = 'thruster', N = 4, tier = 5, chain = 'space', prev = 'space4', loc = 'entity-name', tech = 'space-platform-thruster' },
    -- foundry｜熔岩星链 tier 1/2｜科技 order 214｜价 15000｜N=30 → 每层实发 1 件
    { id = 'vulcanus1', item = 'foundry', N = 30, tier = 1, chain = 'vulcanus', prev = nil, loc = 'entity-name', tech = 'foundry' },
    -- big-mining-drill｜熔岩星链 tier 2/2｜科技 order 215｜价 5000｜N=10 → 每层实发 1 件
    { id = 'vulcanus2', item = 'big-mining-drill', N = 10, tier = 2, chain = 'vulcanus', prev = 'vulcanus1', loc = 'item-name', tech = 'big-mining-drill' },
    -- recycler｜闪电星链 tier 1/3｜科技 order 126｜价 1500｜N=3 → 每层实发 1 件
    { id = 'fulgora1', item = 'recycler', N = 3, tier = 1, chain = 'fulgora', prev = nil, loc = 'entity-name', tech = 'recycling' },
    -- electromagnetic-plant｜闪电星链 tier 2/3｜科技 order 128｜价 25000｜N=50 → 每层实发 1 件
    { id = 'fulgora2', item = 'electromagnetic-plant', N = 50, tier = 2, chain = 'fulgora', prev = 'fulgora1', loc = 'entity-name', tech = 'electromagnetic-plant' },
    -- lightning-rod｜闪电星链 tier 3/3｜科技 order 198｜价 450｜N=1 → 每层实发 1 件
    { id = 'fulgora3', item = 'lightning-rod', N = 1, tier = 3, chain = 'fulgora', prev = 'fulgora2', loc = 'entity-name', tech = 'planet-discovery-fulgora' },
    -- nutrients｜沼泽星链 tier 1/6｜科技 order 200｜价 6｜N=1 → 每层实发 83 件
    { id = 'gleba1', item = 'nutrients', N = 1, tier = 1, chain = 'gleba', prev = nil, loc = 'item-name', tech = 'agriculture' },
    -- agricultural-tower｜沼泽星链 tier 2/6｜科技 order 200｜价 1200｜N=3 → 每层实发 1 件
    { id = 'gleba2', item = 'agricultural-tower', N = 3, tier = 2, chain = 'gleba', prev = 'gleba1', loc = 'entity-name', tech = 'agriculture' },
    -- heating-tower｜沼泽星链 tier 3/6｜科技 order 201｜价 900｜N=2 → 每层实发 1 件
    { id = 'gleba3', item = 'heating-tower', N = 2, tier = 3, chain = 'gleba', prev = 'gleba2', loc = 'entity-name', tech = 'heating-tower' },
    -- artificial-jellynut-soil｜沼泽星链 tier 4/6｜科技 order 240｜价 400｜N=1 → 每层实发 1 件
    { id = 'gleba4', item = 'artificial-jellynut-soil', N = 1, tier = 4, chain = 'gleba', prev = 'gleba3', loc = 'item-name', tech = 'artificial-soil' },
    -- artificial-yumako-soil｜沼泽星链 tier 5/6｜科技 order 240｜价 400｜N=1 → 每层实发 1 件
    { id = 'gleba5', item = 'artificial-yumako-soil', N = 1, tier = 5, chain = 'gleba', prev = 'gleba4', loc = 'item-name', tech = 'artificial-soil' },
    -- bioflux｜沼泽星链 tier 6/6｜科技 order 242｜价 250｜N=1 → 每层实发 2 件
    { id = 'gleba6', item = 'bioflux', N = 1, tier = 6, chain = 'gleba', prev = 'gleba5', loc = 'item-name', tech = 'bioflux' },
    -- captive-biter-spawner｜虫巢捕获链 tier 1/1｜科技 order 261｜价 22500｜N=45 → 每层实发 1 件
    { id = 'nester1', item = 'captive-biter-spawner', N = 45, tier = 1, chain = 'nester', prev = nil, loc = 'item-name', tech = 'captive-biter-spawner' },
    -- quality-module｜品质模块链 tier 1/3｜科技 order 42｜价 750｜N=2 → 每层实发 1 件
    { id = 'quality1', item = 'quality-module', N = 2, tier = 1, chain = 'quality', prev = nil, loc = 'item-name', tech = 'quality-module' },
    -- quality-module-2｜品质模块链 tier 2/3｜科技 order 124｜价 3750｜N=8 → 每层实发 1 件
    { id = 'quality2', item = 'quality-module-2', N = 8, tier = 2, chain = 'quality', prev = 'quality1', loc = 'item-name', tech = 'quality-module-2' },
    -- quality-module-3｜品质模块链 tier 3/3｜科技 order 125｜价 18750｜N=38 → 每层实发 1 件
    { id = 'quality3', item = 'quality-module-3', N = 38, tier = 3, chain = 'quality', prev = 'quality2', loc = 'item-name', tech = 'quality-module-3' },
    -- grenade｜手雷与破崖炸药链 tier 1/3｜科技 order 28｜价 16｜N=1 → 每层实发 31 件
    { id = 'grenade1', item = 'grenade', N = 1, tier = 1, chain = 'grenade', prev = nil, loc = 'item-name', tech = 'military-2' },
    -- cliff-explosives｜手雷与破崖炸药链 tier 2/3｜科技 order 80｜价 70｜N=1 → 每层实发 7 件
    { id = 'grenade2', item = 'cliff-explosives', N = 1, tier = 2, chain = 'grenade', prev = 'grenade1', loc = 'item-name', tech = 'cliff-explosives' },
    -- cluster-grenade｜手雷与破崖炸药链 tier 3/3｜科技 order 168｜价 90｜N=1 → 每层实发 5 件
    { id = 'grenade3', item = 'cluster-grenade', N = 1, tier = 3, chain = 'grenade', prev = 'grenade2', loc = 'item-name', tech = 'military-4' },
    -- defender-capsule｜胶囊链 tier 1/5｜科技 order 57｜价 10｜N=1 → 每层实发 50 件
    { id = 'capsule1', item = 'defender-capsule', N = 1, tier = 1, chain = 'capsule', prev = nil, loc = 'item-name', tech = 'defender' },
    -- slowdown-capsule｜胶囊链 tier 2/5｜科技 order 97｜价 8｜N=1 → 每层实发 62 件
    { id = 'capsule2', item = 'slowdown-capsule', N = 1, tier = 2, chain = 'capsule', prev = 'capsule1', loc = 'item-name', tech = 'military-3' },
    -- poison-capsule｜胶囊链 tier 3/5｜科技 order 97｜价 50｜N=1 → 每层实发 10 件
    { id = 'capsule3', item = 'poison-capsule', N = 1, tier = 3, chain = 'capsule', prev = 'capsule2', loc = 'item-name', tech = 'military-3' },
    -- distractor-capsule｜胶囊链 tier 4/5｜科技 order 98｜价 30｜N=1 → 每层实发 16 件
    { id = 'capsule4', item = 'distractor-capsule', N = 1, tier = 4, chain = 'capsule', prev = 'capsule3', loc = 'item-name', tech = 'distractor' },
    -- destroyer-capsule｜胶囊链 tier 5/5｜科技 order 172｜价 90｜N=1 → 每层实发 5 件
    { id = 'capsule5', item = 'destroyer-capsule', N = 1, tier = 5, chain = 'capsule', prev = 'capsule4', loc = 'item-name', tech = 'destroyer' },
    -- raw-fish｜生鱼链 tier 1/1｜科技 order 278｜价 7｜N=1 → 每层实发 71 件
    { id = 'fish1', item = 'raw-fish', N = 1, tier = 1, chain = 'fish', prev = nil, loc = 'item-name', tech = 'fish-breeding' },
}

local by_id = {}
local disabled = {}
for _, node in ipairs(list) do
    by_id[node.id] = node
    -- 建表期逐条断言可取价（basic_markets.lua :434-442，market 为装载期静态表，require 时即可取）。
    -- 取不到 ⇒ enabled=false 并记名（不许猜价）；回报逐条点名。发放段运行期另有 qty=1 兜底（报批单 §五）。
    node.enabled = BasicMarkets.get_item_value(node.item) ~= nil
    if not node.enabled then
        table.insert(disabled, node.id .. '(' .. node.item .. ')')
    end
end

-- 载入取证行（自检 2 用）：表长＋取价失败清单，落 factorio-current.log。
log('[game_coin_nodes] loaded=' .. tostring(#list) .. ' disabled='
    .. (#disabled == 0 and 'none' or table.concat(disabled, ',')))

return {
    list = list,
    by_id = by_id,
    MAX_GRANT_PER_ITEM = MAX_GRANT_PER_ITEM,
    FACE_VALUE = FACE_VALUE,
    UNLOCK_SPEND = UNLOCK_SPEND,
    store_deal = store_deal,
    unlock_spend = unlock_spend,
    get_item_value = function(name)
        return BasicMarkets.get_item_value(name)
    end,
}
