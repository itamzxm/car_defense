local BasicMarkets = require 'maps.amap.basic_markets'

local MAX_GRANT_PER_ITEM = 10000

local FACE_VALUE = 50    
local UNLOCK_SPEND = 10  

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

-- 层门槛步长：第 k 层解锁门槛 = (k-1) * UNLOCK_SPEND（名沿旧、值不动，语义＝层推进步长）
local LAYER_COUNT = 10

-- 归层规则（全文件唯一）：rarity 1..10 → 同号层；11..299 → 并入第 10 层；>=300 → nil（不入池）
local function layer_of(rarity)
    if rarity >= 300 then
        return nil
    end
    if rarity >= 11 then
        return LAYER_COUNT
    end
    return rarity
end

local list = {
    -- firearm-magazine｜弹匣链 tier 1/3｜科技 order 0｜价 3｜rarity 1
    { id = 'mag1', item = 'firearm-magazine', N = 1, tier = 1, chain = 'mag', loc = 'item-name', tech = '开局可造（触发科技/初始配方）' },
    -- piercing-rounds-magazine｜弹匣链 tier 2/3｜科技 order 28｜价 6｜rarity 4
    { id = 'mag2', item = 'piercing-rounds-magazine', N = 1, tier = 2, chain = 'mag', loc = 'item-name', tech = 'military-2' },
    -- uranium-rounds-magazine｜弹匣链 tier 3/3｜科技 order 222｜价 20｜rarity 8
    { id = 'mag3', item = 'uranium-rounds-magazine', N = 1, tier = 3, chain = 'mag', loc = 'item-name', tech = 'uranium-ammo' },
    -- shotgun-shell｜霰弹链 tier 1/2｜科技 order 14｜价 3｜rarity 1
    { id = 'shot1', item = 'shotgun-shell', N = 1, tier = 1, chain = 'shot', loc = 'item-name', tech = 'military' },
    -- piercing-shotgun-shell｜霰弹链 tier 2/2｜科技 order 97｜价 8｜rarity 5
    { id = 'shot2', item = 'piercing-shotgun-shell', N = 1, tier = 2, chain = 'shot', loc = 'item-name', tech = 'military-3' },
    -- cannon-shell｜炮弹链 tier 1/2｜科技 order 149｜价 8｜rarity 4
    { id = 'cannon1', item = 'cannon-shell', N = 1, tier = 1, chain = 'cannon', loc = 'item-name', tech = 'tank' },
    -- uranium-cannon-shell｜炮弹链 tier 2/2｜科技 order 222｜价 16｜rarity 7
    { id = 'cannon2', item = 'uranium-cannon-shell', N = 1, tier = 2, chain = 'cannon', loc = 'item-name', tech = 'uranium-ammo' },
    -- explosive-cannon-shell｜高爆炮弹链 tier 1/2｜科技 order 149｜价 12｜rarity 5
    { id = 'hcannon1', item = 'explosive-cannon-shell', N = 1, tier = 1, chain = 'hcannon', loc = 'item-name', tech = 'tank' },
    -- explosive-uranium-cannon-shell｜高爆炮弹链 tier 2/2｜科技 order 222｜价 20｜rarity 8
    { id = 'hcannon2', item = 'explosive-uranium-cannon-shell', N = 1, tier = 2, chain = 'hcannon', loc = 'item-name', tech = 'uranium-ammo' },
    -- rocket｜火箭弹链 tier 1/2｜科技 order 142｜价 45｜rarity 7
    { id = 'rocket1', item = 'rocket', N = 1, tier = 1, chain = 'rocket', loc = 'item-name', tech = 'rocketry' },
    -- explosive-rocket｜火箭弹链 tier 2/2｜科技 order 143｜价 50｜rarity 7
    { id = 'rocket2', item = 'explosive-rocket', N = 1, tier = 2, chain = 'rocket', loc = 'item-name', tech = 'explosive-rocketry' },
    -- flamethrower-ammo｜燃烧弹链 tier 1/1｜科技 order 59｜价 20｜rarity 6
    { id = 'flame1', item = 'flamethrower-ammo', N = 1, tier = 1, chain = 'flame', loc = 'item-name', tech = 'flamethrower' },
    -- artillery-shell｜火炮弹药链 tier 1/1｜科技 order 169｜价 64｜rarity 300
    { id = 'arty1', item = 'artillery-shell', N = 1, tier = 1, chain = 'arty', loc = 'item-name', tech = 'artillery' },
    -- tesla-ammo｜新武器弹药链 tier 1/2｜科技 order 210｜价 170｜rarity 7
    { id = 'newammo1', item = 'tesla-ammo', N = 1, tier = 1, chain = 'newammo', loc = 'item-name', tech = 'tesla-weapons' },
    -- railgun-ammo｜新武器弹药链 tier 2/2｜科技 order 266｜价 500｜rarity 8
    { id = 'newammo2', item = 'railgun-ammo', N = 1, tier = 2, chain = 'newammo', loc = 'item-name', tech = 'railgun' },
    -- explosives｜炸药与地雷链 tier 1/2｜科技 order 79｜价 3｜rarity 1
    { id = 'expl1', item = 'explosives', N = 1, tier = 1, chain = 'expl', loc = 'item-name', tech = 'explosives' },
    -- land-mine｜炸药与地雷链 tier 2/2｜科技 order 83｜价 10｜rarity 4
    { id = 'expl2', item = 'land-mine', N = 1, tier = 2, chain = 'expl', loc = 'entity-name', tech = 'land-mine' },
    -- shotgun｜枪械链 tier 1/4｜科技 order 14｜价 40｜rarity 2
    { id = 'gun1', item = 'shotgun', N = 1, tier = 1, chain = 'gun', loc = 'item-name', tech = 'military' },
    -- submachine-gun｜枪械链 tier 2/4｜科技 order 14｜价 50｜rarity 2
    { id = 'gun2', item = 'submachine-gun', N = 1, tier = 2, chain = 'gun', loc = 'item-name', tech = 'military' },
    -- tank-machine-gun｜枪械链 tier 3/4｜科技 order 149｜价 600｜rarity 3
    { id = 'gun3', item = 'tank-machine-gun', N = 2, tier = 3, chain = 'gun', loc = 'item-name', tech = 'tank（无生产配方：坦克自带枪管，item.lua:3294 type=gun hidden=true）' },
    -- combat-shotgun｜枪械链 tier 4/4｜科技 order 168｜价 400｜rarity 5
    { id = 'gun4', item = 'combat-shotgun', N = 1, tier = 4, chain = 'gun', loc = 'item-name', tech = 'military-4' },
    -- rocket-launcher｜发射器链 tier 1/3｜科技 order 142｜价 500｜rarity 5
    { id = 'launcher1', item = 'rocket-launcher', N = 1, tier = 1, chain = 'launcher', loc = 'item-name', tech = 'rocketry' },
    -- teslagun｜发射器链 tier 2/3｜科技 order 210｜价 6000｜rarity 8
    { id = 'launcher2', item = 'teslagun', N = 12, tier = 2, chain = 'launcher', loc = 'item-name', tech = 'tesla-weapons' },
    -- railgun｜发射器链 tier 3/3｜科技 order 266｜价 20000｜rarity 9
    { id = 'launcher3', item = 'railgun', N = 40, tier = 3, chain = 'launcher', loc = 'item-name', tech = 'railgun' },
    -- light-armor｜护甲链 tier 1/6｜科技 order 0｜价 25｜rarity 1
    { id = 'armor1', item = 'light-armor', N = 1, tier = 1, chain = 'armor', loc = 'item-name', tech = '开局可造（触发科技/初始配方）' },
    -- heavy-armor｜护甲链 tier 2/6｜科技 order 27｜价 250｜rarity 4
    { id = 'armor2', item = 'heavy-armor', N = 1, tier = 2, chain = 'armor', loc = 'item-name', tech = 'heavy-armor' },
    -- modular-armor｜护甲链 tier 3/6｜科技 order 38｜价 750｜rarity 5
    { id = 'armor3', item = 'modular-armor', N = 2, tier = 3, chain = 'armor', loc = 'item-name', tech = 'modular-armor' },
    -- power-armor｜护甲链 tier 4/6｜科技 order 104｜价 5000｜rarity 6
    { id = 'armor4', item = 'power-armor', N = 10, tier = 4, chain = 'armor', loc = 'item-name', tech = 'power-armor' },
    -- power-armor-mk2｜护甲链 tier 5/6｜科技 order 178｜价 35000｜rarity 10
    { id = 'armor5', item = 'power-armor-mk2', N = 70, tier = 5, chain = 'armor', loc = 'item-name', tech = 'power-armor-mk2' },
    -- mech-armor｜护甲链 tier 6/6｜科技 order 179｜价 55000｜rarity 12
    { id = 'armor6', item = 'mech-armor', N = 110, tier = 6, chain = 'armor', loc = 'item-name', tech = 'mech-armor' },
    -- battery-equipment｜电池装备链 tier 1/3｜科技 order 70｜价 160｜rarity 2
    { id = 'battery1', item = 'battery-equipment', N = 1, tier = 1, chain = 'battery', loc = 'equipment-name', tech = 'battery-equipment' },
    -- battery-mk2-equipment｜电池装备链 tier 2/3｜科技 order 105｜价 5000｜rarity 8
    { id = 'battery2', item = 'battery-mk2-equipment', N = 10, tier = 2, chain = 'battery', loc = 'equipment-name', tech = 'battery-mk2-equipment' },
    -- battery-mk3-equipment｜电池装备链 tier 3/3｜科技 order 130｜价 17500｜rarity 10
    { id = 'battery3', item = 'battery-mk3-equipment', N = 35, tier = 3, chain = 'battery', loc = 'equipment-name', tech = 'battery-mk3-equipment' },
    -- energy-shield-equipment｜护盾装备链 tier 1/2｜科技 order 58｜价 400｜rarity 6
    { id = 'shield1', item = 'energy-shield-equipment', N = 1, tier = 1, chain = 'shield', loc = 'equipment-name', tech = 'energy-shield-equipment' },
    -- energy-shield-mk2-equipment｜护盾装备链 tier 2/2｜科技 order 107｜价 4000｜rarity 8
    { id = 'shield2', item = 'energy-shield-mk2-equipment', N = 8, tier = 2, chain = 'shield', loc = 'equipment-name', tech = 'energy-shield-mk2-equipment' },
    -- personal-roboport-equipment｜随身机器人库链 tier 1/2｜科技 order 140｜价 1000｜rarity 3
    { id = 'roboport_eq1', item = 'personal-roboport-equipment', N = 2, tier = 1, chain = 'roboport_eq', loc = 'equipment-name', tech = 'personal-roboport-equipment' },
    -- personal-roboport-mk2-equipment｜随身机器人库链 tier 2/2｜科技 order 176｜价 5000｜rarity 8
    { id = 'roboport_eq2', item = 'personal-roboport-mk2-equipment', N = 10, tier = 2, chain = 'roboport_eq', loc = 'equipment-name', tech = 'personal-roboport-mk2-equipment' },
    -- solar-panel-equipment｜太阳能装备链 tier 1/1｜科技 order 49｜价 240｜rarity 3
    { id = 'solar1', item = 'solar-panel-equipment', N = 1, tier = 1, chain = 'solar', loc = 'equipment-name', tech = 'solar-panel-equipment' },
    -- belt-immunity-equipment｜夜视与带免装备链 tier 1/2｜科技 order 50｜价 200｜rarity 1
    { id = 'vision1', item = 'belt-immunity-equipment', N = 1, tier = 1, chain = 'vision', loc = 'item-name', tech = 'belt-immunity-equipment' },
    -- night-vision-equipment｜夜视与带免装备链 tier 2/2｜科技 order 51｜价 250｜rarity 1
    { id = 'vision2', item = 'night-vision-equipment', N = 1, tier = 2, chain = 'vision', loc = 'equipment-name', tech = 'night-vision-equipment' },
    -- exoskeleton-equipment｜外骨骼与工具带链 tier 1/2｜科技 order 103｜价 1000｜rarity 3
    { id = 'exo1', item = 'exoskeleton-equipment', N = 2, tier = 1, chain = 'exo', loc = 'equipment-name', tech = 'exoskeleton-equipment' },
    -- toolbelt-equipment｜外骨骼与工具带链 tier 2/2｜科技 order 274｜价 3000｜rarity 7
    { id = 'exo2', item = 'toolbelt-equipment', N = 6, tier = 2, chain = 'exo', loc = 'equipment-name', tech = 'toolbelt-equipment' },
    -- personal-laser-defense-equipment｜个人激光防御链 tier 1/1｜科技 order 108｜价 4000｜rarity 7
    { id = 'laserdef1', item = 'personal-laser-defense-equipment', N = 8, tier = 1, chain = 'laserdef', loc = 'equipment-name', tech = 'personal-laser-defense-equipment' },
    -- fission-reactor-equipment｜反应堆装备链 tier 1/2｜科技 order 160｜价 9500｜rarity 8
    { id = 'reactor1', item = 'fission-reactor-equipment', N = 19, tier = 1, chain = 'reactor', loc = 'equipment-name', tech = 'fission-reactor-equipment' },
    -- fusion-reactor-equipment｜反应堆装备链 tier 2/2｜科技 order 265｜价 27500｜rarity 12
    { id = 'reactor2', item = 'fusion-reactor-equipment', N = 55, tier = 2, chain = 'reactor', loc = 'equipment-name', tech = 'fusion-reactor-equipment' },
    -- stone-wall｜城墙链 tier 1/2｜科技 order 54｜价 4｜rarity 1
    { id = 'wall1', item = 'stone-wall', N = 1, tier = 1, chain = 'wall', loc = 'entity-name', tech = 'stone-wall' },
    -- gate｜城墙链 tier 2/2｜科技 order 55｜价 8｜rarity 1
    { id = 'wall2', item = 'gate', N = 1, tier = 2, chain = 'wall', loc = 'entity-name', tech = 'gate' },
    -- gun-turret｜炮塔链 tier 1/4｜科技 order 7｜价 64｜rarity 1
    { id = 'turret1', item = 'gun-turret', N = 1, tier = 1, chain = 'turret', loc = 'entity-name', tech = 'gun-turret' },
    -- laser-turret｜炮塔链 tier 2/4｜科技 order 89｜价 1024｜rarity 6
    { id = 'turret2', item = 'laser-turret', N = 3, tier = 2, chain = 'turret', loc = 'item-name', tech = 'laser-turret' },
    -- tesla-turret｜炮塔链 tier 3/4｜科技 order 210｜价 30750｜rarity 8
    { id = 'turret3', item = 'tesla-turret', N = 62, tier = 3, chain = 'turret', loc = 'entity-name', tech = 'tesla-weapons' },
    -- rocket-turret｜炮塔链 tier 4/4｜科技 order 256｜价 10000｜rarity 8
    { id = 'turret4', item = 'rocket-turret', N = 20, tier = 4, chain = 'turret', loc = 'entity-name', tech = 'rocket-turret' },
    -- repair-pack｜维修包链 tier 1/1｜科技 order 18｜价 8｜rarity 1
    { id = 'repair1', item = 'repair-pack', N = 1, tier = 1, chain = 'repair', loc = 'item-name', tech = 'repair-pack' },
    -- transport-belt｜传送带链 tier 1/4｜科技 order 0｜价 4｜rarity 1
    { id = 'belt1', item = 'transport-belt', N = 1, tier = 1, chain = 'belt', loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- fast-transport-belt｜传送带链 tier 2/4｜科技 order 13｜价 8｜rarity 4
    { id = 'belt2', item = 'fast-transport-belt', N = 1, tier = 2, chain = 'belt', loc = 'entity-name', tech = 'logistics-2' },
    -- express-transport-belt｜传送带链 tier 3/4｜科技 order 121｜价 24｜rarity 7
    { id = 'belt3', item = 'express-transport-belt', N = 1, tier = 3, chain = 'belt', loc = 'entity-name', tech = 'logistics-3' },
    -- turbo-transport-belt｜传送带链 tier 4/4｜科技 order 221｜价 120｜rarity 9
    { id = 'belt4', item = 'turbo-transport-belt', N = 1, tier = 4, chain = 'belt', loc = 'item-name', tech = 'turbo-transport-belt' },
    -- underground-belt｜地下传送带链 tier 1/4｜科技 order 12｜价 8｜rarity 1
    { id = 'ubelt1', item = 'underground-belt', N = 1, tier = 1, chain = 'ubelt', loc = 'entity-name', tech = 'logistics' },
    -- fast-underground-belt｜地下传送带链 tier 2/4｜科技 order 13｜价 32｜rarity 4
    { id = 'ubelt2', item = 'fast-underground-belt', N = 1, tier = 2, chain = 'ubelt', loc = 'entity-name', tech = 'logistics-2' },
    -- express-underground-belt｜地下传送带链 tier 3/4｜科技 order 121｜价 64｜rarity 7
    { id = 'ubelt3', item = 'express-underground-belt', N = 1, tier = 3, chain = 'ubelt', loc = 'entity-name', tech = 'logistics-3' },
    -- turbo-underground-belt｜地下传送带链 tier 4/4｜科技 order 221｜价 480｜rarity 9
    { id = 'ubelt4', item = 'turbo-underground-belt', N = 1, tier = 4, chain = 'ubelt', loc = 'item-name', tech = 'turbo-transport-belt' },
    -- splitter｜分流器链 tier 1/4｜科技 order 12｜价 16｜rarity 1
    { id = 'splitter1', item = 'splitter', N = 1, tier = 1, chain = 'splitter', loc = 'entity-name', tech = 'logistics' },
    -- fast-splitter｜分流器链 tier 2/4｜科技 order 13｜价 48｜rarity 4
    { id = 'splitter2', item = 'fast-splitter', N = 1, tier = 2, chain = 'splitter', loc = 'entity-name', tech = 'logistics-2' },
    -- express-splitter｜分流器链 tier 3/4｜科技 order 121｜价 128｜rarity 7
    { id = 'splitter3', item = 'express-splitter', N = 1, tier = 3, chain = 'splitter', loc = 'entity-name', tech = 'logistics-3' },
    -- turbo-splitter｜分流器链 tier 4/4｜科技 order 221｜价 960｜rarity 9
    { id = 'splitter4', item = 'turbo-splitter', N = 2, tier = 4, chain = 'splitter', loc = 'item-name', tech = 'turbo-transport-belt' },
    -- loader｜装载器链 tier 1/3｜科技 order 12｜价 256｜rarity 2
    { id = 'loader1', item = 'loader', N = 1, tier = 1, chain = 'loader', loc = 'entity-name', tech = '本体无解锁科技（recipe.lua:1096 enabled=false＋hidden=true，全数据树无 unlock-recipe 记录）' },
    -- fast-loader｜装载器链 tier 2/3｜科技 order 13｜价 512｜rarity 5
    { id = 'loader2', item = 'fast-loader', N = 2, tier = 2, chain = 'loader', loc = 'entity-name', tech = '本体无解锁科技（recipe.lua:2053 enabled=false＋hidden=true）' },
    -- express-loader｜装载器链 tier 3/3｜科技 order 121｜价 768｜rarity 8
    { id = 'loader3', item = 'express-loader', N = 2, tier = 3, chain = 'loader', loc = 'entity-name', tech = '本体无解锁科技（recipe.lua:2066 enabled=false＋hidden=true）' },
    -- burner-inserter｜机械臂链 tier 1/6｜科技 order 0｜价 4｜rarity 1
    { id = 'inserter1', item = 'burner-inserter', N = 1, tier = 1, chain = 'inserter', loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- inserter｜机械臂链 tier 2/6｜科技 order 1｜价 8｜rarity 1
    { id = 'inserter2', item = 'inserter', N = 1, tier = 2, chain = 'inserter', loc = 'entity-name', tech = 'electronics' },
    -- long-handed-inserter｜机械臂链 tier 3/6｜科技 order 4｜价 12｜rarity 2
    { id = 'inserter3', item = 'long-handed-inserter', N = 1, tier = 3, chain = 'inserter', loc = 'entity-name', tech = 'automation' },
    -- fast-inserter｜机械臂链 tier 4/6｜科技 order 6｜价 16｜rarity 4
    { id = 'inserter4', item = 'fast-inserter', N = 1, tier = 4, chain = 'inserter', loc = 'entity-name', tech = 'fast-inserter' },
    -- bulk-inserter｜机械臂链 tier 5/6｜科技 order 34｜价 32（logistic 分支生效；logistic_2_0 的 48 为双登记旧抄，索引按声明序仲裁）｜rarity 5
    { id = 'inserter5', item = 'bulk-inserter', N = 1, tier = 5, chain = 'inserter', loc = 'entity-name', tech = 'bulk-inserter' },
    -- stack-inserter｜机械臂链 tier 6/6｜科技 order 270｜价 72｜rarity 6
    { id = 'inserter6', item = 'stack-inserter', N = 1, tier = 6, chain = 'inserter', loc = 'entity-name', tech = 'stack-inserter' },
    -- wooden-chest｜箱子链 tier 1/3｜科技 order 0｜价 3｜rarity 1
    { id = 'chest1', item = 'wooden-chest', N = 1, tier = 1, chain = 'chest', loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- iron-chest｜箱子链 tier 2/3｜科技 order 0｜价 10｜rarity 2
    { id = 'chest2', item = 'iron-chest', N = 1, tier = 2, chain = 'chest', loc = 'entity-name', tech = '开局可造（触发科技/初始配方）' },
    -- steel-chest｜箱子链 tier 3/3｜科技 order 19｜价 24｜rarity 3
    { id = 'chest3', item = 'steel-chest', N = 1, tier = 3, chain = 'chest', loc = 'entity-name', tech = 'steel-processing' },
    -- pipe｜管道与储液链 tier 1/4｜科技 order 2｜价 2｜rarity 1
    { id = 'fluid1', item = 'pipe', N = 1, tier = 1, chain = 'fluid', loc = 'entity-name', tech = 'steam-power' },
    -- pipe-to-ground｜管道与储液链 tier 2/4｜科技 order 2｜价 8｜rarity 1
    { id = 'fluid2', item = 'pipe-to-ground', N = 1, tier = 2, chain = 'fluid', loc = 'entity-name', tech = 'steam-power' },
    -- pump｜管道与储液链 tier 3/4｜科技 order 26｜价 16｜rarity 4
    { id = 'fluid3', item = 'pump', N = 1, tier = 3, chain = 'fluid', loc = 'entity-name', tech = 'fluid-handling' },
    -- storage-tank｜管道与储液链 tier 4/4｜科技 order 26｜价 32｜rarity 4
    { id = 'fluid4', item = 'storage-tank', N = 1, tier = 4, chain = 'fluid', loc = 'entity-name', tech = 'fluid-handling' },
    -- small-electric-pole｜电网杆链 tier 1/4｜科技 order 1｜价 2｜rarity 1
    { id = 'pole1', item = 'small-electric-pole', N = 1, tier = 1, chain = 'pole', loc = 'entity-name', tech = 'electronics' },
    -- medium-electric-pole｜电网杆链 tier 2/4｜科技 order 23｜价 12｜rarity 4
    { id = 'pole2', item = 'medium-electric-pole', N = 1, tier = 2, chain = 'pole', loc = 'entity-name', tech = 'electric-energy-distribution-1' },
    -- big-electric-pole｜电网杆链 tier 3/4｜科技 order 23｜价 24｜rarity 5
    { id = 'pole3', item = 'big-electric-pole', N = 1, tier = 3, chain = 'pole', loc = 'entity-name', tech = 'electric-energy-distribution-1' },
    -- substation｜电网杆链 tier 4/4｜科技 order 78｜价 96｜rarity 8
    { id = 'pole4', item = 'substation', N = 1, tier = 4, chain = 'pole', loc = 'entity-name', tech = 'electric-energy-distribution-2' },
    -- beacon｜信标链 tier 1/1｜科技 order 115｜价 5096｜rarity 8
    { id = 'beacon1', item = 'beacon', N = 11, tier = 1, chain = 'beacon', loc = 'entity-name', tech = 'effect-transmission' },
    -- construction-robot｜机器人与物流箱链 tier 1/8｜科技 order 138｜价 28｜rarity 3
    { id = 'bot1', item = 'construction-robot', N = 1, tier = 1, chain = 'bot', loc = 'entity-name', tech = 'construction-robotics' },
    -- passive-provider-chest｜机器人与物流箱链 tier 2/8｜科技 order 138｜价 128｜rarity 6
    { id = 'bot2', item = 'passive-provider-chest', N = 1, tier = 2, chain = 'bot', loc = 'entity-name', tech = 'construction-robotics' },
    -- storage-chest｜机器人与物流箱链 tier 3/8｜科技 order 138｜价 128｜rarity 6
    { id = 'bot3', item = 'storage-chest', N = 1, tier = 3, chain = 'bot', loc = 'entity-name', tech = 'construction-robotics' },
    -- roboport｜机器人与物流箱链 tier 4/8｜科技 order 138｜价 4096｜rarity 8
    { id = 'bot4', item = 'roboport', N = 9, tier = 4, chain = 'bot', loc = 'entity-name', tech = 'construction-robotics' },
    -- logistic-robot｜机器人与物流箱链 tier 5/8｜科技 order 139｜价 28｜rarity 5
    { id = 'bot5', item = 'logistic-robot', N = 1, tier = 5, chain = 'bot', loc = 'entity-name', tech = 'logistic-robotics' },
    -- active-provider-chest｜机器人与物流箱链 tier 6/8｜科技 order 167｜价 128｜rarity 7
    { id = 'bot6', item = 'active-provider-chest', N = 1, tier = 6, chain = 'bot', loc = 'entity-name', tech = 'logistic-system' },
    -- buffer-chest｜机器人与物流箱链 tier 7/8｜科技 order 167｜价 128｜rarity 7
    { id = 'bot7', item = 'buffer-chest', N = 1, tier = 7, chain = 'bot', loc = 'entity-name', tech = 'logistic-system' },
    -- requester-chest｜机器人与物流箱链 tier 8/8｜科技 order 167｜价 128｜rarity 7
    { id = 'bot8', item = 'requester-chest', N = 1, tier = 8, chain = 'bot', loc = 'entity-name', tech = 'logistic-system' },
    -- rail｜铁路链 tier 1/6｜科技 order 43｜价 4｜rarity 1
    { id = 'rail1', item = 'rail', N = 1, tier = 1, chain = 'rail', loc = 'item-name', tech = 'railway' },
    -- rail-chain-signal｜铁路链 tier 2/6｜科技 order 44｜价 8｜rarity 5
    { id = 'rail2', item = 'rail-chain-signal', N = 1, tier = 2, chain = 'rail', loc = 'entity-name', tech = 'automated-rail-transportation' },
    -- rail-signal｜铁路链 tier 3/6｜科技 order 44｜价 8｜rarity 5
    { id = 'rail3', item = 'rail-signal', N = 1, tier = 3, chain = 'rail', loc = 'entity-name', tech = 'automated-rail-transportation' },
    -- train-stop｜铁路链 tier 4/6｜科技 order 44｜价 32｜rarity 3
    { id = 'rail4', item = 'train-stop', N = 1, tier = 4, chain = 'rail', loc = 'entity-name', tech = 'automated-rail-transportation' },
    -- rail-ramp｜铁路链 tier 5/6｜科技 order 117｜价 225｜rarity 5
    { id = 'rail5', item = 'rail-ramp', N = 1, tier = 5, chain = 'rail', loc = 'entity-name', tech = 'elevated-rail' },
    -- rail-support｜铁路链 tier 6/6｜科技 order 117｜价 1000｜rarity 5
    { id = 'rail6', item = 'rail-support', N = 2, tier = 6, chain = 'rail', loc = 'entity-name', tech = 'elevated-rail' },
    -- small-lamp｜线路与组合器链 tier 1/6｜科技 order 8｜价 4｜rarity 1
    { id = 'wire1', item = 'small-lamp', N = 1, tier = 1, chain = 'wire', loc = 'entity-name', tech = 'lamp' },
    -- arithmetic-combinator｜线路与组合器链 tier 2/6｜科技 order 10｜价 16｜rarity 1
    { id = 'wire2', item = 'arithmetic-combinator', N = 1, tier = 2, chain = 'wire', loc = 'entity-name', tech = 'circuit-network' },
    -- constant-combinator｜线路与组合器链 tier 3/6｜科技 order 10｜价 16｜rarity 1
    { id = 'wire3', item = 'constant-combinator', N = 1, tier = 3, chain = 'wire', loc = 'entity-name', tech = 'circuit-network' },
    -- decider-combinator｜线路与组合器链 tier 4/6｜科技 order 10｜价 16｜rarity 1
    { id = 'wire4', item = 'decider-combinator', N = 1, tier = 4, chain = 'wire', loc = 'entity-name', tech = 'circuit-network' },
    -- power-switch｜线路与组合器链 tier 5/6｜科技 order 10｜价 16｜rarity 1
    { id = 'wire5', item = 'power-switch', N = 1, tier = 5, chain = 'wire', loc = 'entity-name', tech = 'circuit-network' },
    -- programmable-speaker｜线路与组合器链 tier 6/6｜科技 order 10｜价 24｜rarity 1
    { id = 'wire6', item = 'programmable-speaker', N = 1, tier = 6, chain = 'wire', loc = 'entity-name', tech = 'circuit-network' },
    -- landfill｜填土链 tier 1/1｜科技 order 11｜价 5｜rarity 3
    { id = 'terrain1', item = 'landfill', N = 1, tier = 1, chain = 'terrain', loc = 'item-name', tech = 'landfill' },
    -- space-platform-foundation｜太空平台链 tier 1/5｜科技 order 184｜价 150｜rarity 6
    { id = 'space1', item = 'space-platform-foundation', N = 1, tier = 1, chain = 'space', loc = 'item-name', tech = 'rocket-silo（space-age/base-data-updates.lua:65 重写发射井效果解锁）' },
    -- crusher｜太空平台链 tier 2/5｜科技 order 185｜价 525｜rarity 6
    { id = 'space2', item = 'crusher', N = 2, tier = 2, chain = 'space', loc = 'item-name', tech = 'space-platform' },
    -- cargo-bay｜太空平台链 tier 3/5｜科技 order 185｜价 600｜rarity 6
    { id = 'space3', item = 'cargo-bay', N = 2, tier = 3, chain = 'space', loc = 'entity-name', tech = 'space-platform' },
    -- asteroid-collector｜太空平台链 tier 4/5｜科技 order 185｜价 1000｜rarity 6
    { id = 'space4', item = 'asteroid-collector', N = 2, tier = 4, chain = 'space', loc = 'entity-name', tech = 'space-platform' },
    -- thruster｜太空平台链 tier 5/5｜科技 order 197｜价 1800｜rarity 7
    { id = 'space5', item = 'thruster', N = 4, tier = 5, chain = 'space', loc = 'entity-name', tech = 'space-platform-thruster' },
    -- foundry｜熔岩星链 tier 1/2｜科技 order 214｜价 15000｜rarity 7
    { id = 'vulcanus1', item = 'foundry', N = 30, tier = 1, chain = 'vulcanus', loc = 'entity-name', tech = 'foundry' },
    -- big-mining-drill｜熔岩星链 tier 2/2｜科技 order 215｜价 5000｜rarity 7
    { id = 'vulcanus2', item = 'big-mining-drill', N = 10, tier = 2, chain = 'vulcanus', loc = 'item-name', tech = 'big-mining-drill' },
    -- recycler｜闪电星链 tier 1/3｜科技 order 126｜价 1500｜rarity 6
    { id = 'fulgora1', item = 'recycler', N = 3, tier = 1, chain = 'fulgora', loc = 'entity-name', tech = 'recycling' },
    -- electromagnetic-plant｜闪电星链 tier 2/3｜科技 order 128｜价 25000｜rarity 7
    { id = 'fulgora2', item = 'electromagnetic-plant', N = 50, tier = 2, chain = 'fulgora', loc = 'entity-name', tech = 'electromagnetic-plant' },
    -- lightning-rod｜闪电星链 tier 3/3｜科技 order 198｜价 450｜rarity 6
    { id = 'fulgora3', item = 'lightning-rod', N = 1, tier = 3, chain = 'fulgora', loc = 'entity-name', tech = 'planet-discovery-fulgora' },
    -- nutrients｜沼泽星链 tier 1/6｜科技 order 200｜价 6｜rarity 5
    { id = 'gleba1', item = 'nutrients', N = 1, tier = 1, chain = 'gleba', loc = 'item-name', tech = 'agriculture' },
    -- agricultural-tower｜沼泽星链 tier 2/6｜科技 order 200｜价 1200｜rarity 6
    { id = 'gleba2', item = 'agricultural-tower', N = 3, tier = 2, chain = 'gleba', loc = 'entity-name', tech = 'agriculture' },
    -- heating-tower｜沼泽星链 tier 3/6｜科技 order 201｜价 900｜rarity 6
    { id = 'gleba3', item = 'heating-tower', N = 2, tier = 3, chain = 'gleba', loc = 'entity-name', tech = 'heating-tower' },
    -- artificial-jellynut-soil｜沼泽星链 tier 4/6｜科技 order 240｜价 400｜rarity 6
    { id = 'gleba4', item = 'artificial-jellynut-soil', N = 1, tier = 4, chain = 'gleba', loc = 'item-name', tech = 'artificial-soil' },
    -- artificial-yumako-soil｜沼泽星链 tier 5/6｜科技 order 240｜价 400｜rarity 6
    { id = 'gleba5', item = 'artificial-yumako-soil', N = 1, tier = 5, chain = 'gleba', loc = 'item-name', tech = 'artificial-soil' },
    -- bioflux｜沼泽星链 tier 6/6｜科技 order 242｜价 250｜rarity 5
    { id = 'gleba6', item = 'bioflux', N = 1, tier = 6, chain = 'gleba', loc = 'item-name', tech = 'bioflux' },
    -- captive-biter-spawner｜虫巢捕获链 tier 1/1｜科技 order 261｜价 22500｜rarity 9
    { id = 'nester1', item = 'captive-biter-spawner', N = 45, tier = 1, chain = 'nester', loc = 'item-name', tech = 'captive-biter-spawner' },
    -- quality-module｜品质模块链 tier 1/3｜科技 order 42｜价 750｜rarity 5
    { id = 'quality1', item = 'quality-module', N = 2, tier = 1, chain = 'quality', loc = 'item-name', tech = 'quality-module' },
    -- quality-module-2｜品质模块链 tier 2/3｜科技 order 124｜价 3750｜rarity 7
    { id = 'quality2', item = 'quality-module-2', N = 8, tier = 2, chain = 'quality', loc = 'item-name', tech = 'quality-module-2' },
    -- quality-module-3｜品质模块链 tier 3/3｜科技 order 125｜价 18750｜rarity 9
    { id = 'quality3', item = 'quality-module-3', N = 38, tier = 3, chain = 'quality', loc = 'item-name', tech = 'quality-module-3' },
    -- grenade｜手雷与破崖炸药链 tier 1/3｜科技 order 28｜价 16｜rarity 2
    { id = 'grenade1', item = 'grenade', N = 1, tier = 1, chain = 'grenade', loc = 'item-name', tech = 'military-2' },
    -- cliff-explosives｜手雷与破崖炸药链 tier 2/3｜科技 order 80｜价 70｜rarity 5
    { id = 'grenade2', item = 'cliff-explosives', N = 1, tier = 2, chain = 'grenade', loc = 'item-name', tech = 'cliff-explosives' },
    -- cluster-grenade｜手雷与破崖炸药链 tier 3/3｜科技 order 168｜价 90｜rarity 6
    { id = 'grenade3', item = 'cluster-grenade', N = 1, tier = 3, chain = 'grenade', loc = 'item-name', tech = 'military-4' },
    -- defender-capsule｜胶囊链 tier 1/5｜科技 order 57｜价 10｜rarity 1
    { id = 'capsule1', item = 'defender-capsule', N = 1, tier = 1, chain = 'capsule', loc = 'item-name', tech = 'defender' },
    -- slowdown-capsule｜胶囊链 tier 2/5｜科技 order 97｜价 8｜rarity 1
    { id = 'capsule2', item = 'slowdown-capsule', N = 1, tier = 2, chain = 'capsule', loc = 'item-name', tech = 'military-3' },
    -- poison-capsule｜胶囊链 tier 3/5｜科技 order 97｜价 50｜rarity 6
    { id = 'capsule3', item = 'poison-capsule', N = 1, tier = 3, chain = 'capsule', loc = 'item-name', tech = 'military-3' },
    -- distractor-capsule｜胶囊链 tier 4/5｜科技 order 98｜价 30｜rarity 3
    { id = 'capsule4', item = 'distractor-capsule', N = 1, tier = 4, chain = 'capsule', loc = 'item-name', tech = 'distractor' },
    -- destroyer-capsule｜胶囊链 tier 5/5｜科技 order 172｜价 90｜rarity 5
    { id = 'capsule5', item = 'destroyer-capsule', N = 1, tier = 5, chain = 'capsule', loc = 'item-name', tech = 'destroyer' },
    -- raw-fish｜生鱼链 tier 1/1｜科技 order 278｜价 7｜rarity 1
    { id = 'fish1', item = 'raw-fish', N = 1, tier = 1, chain = 'fish', loc = 'item-name', tech = 'fish-breeding' },
}

local by_id = {}
local by_layer = {}
local disabled = {}
for _, node in ipairs(list) do
    by_id[node.id] = node
    node.rarity = BasicMarkets.get_item_rarity(node.item)
    if node.rarity == nil then
        -- 结构性不一致＝内部逻辑错误：加载期抛、不静默（rarity>=300 是正常不入池，不是错误）
        error('[game_coin_nodes] node ' .. node.id .. '(' .. node.item .. ') has no rarity in basic_markets')
    end
    node.layer = layer_of(node.rarity)
    -- ★T30 A-1：现价与下限档成交价在加载期一次定格（node.value／node.deal）。
    -- 合法依据＝market 价表全部分支只有定义期赋值、零运行期写点（★T29 A-1 安全性论证已核）⇒
    -- 运行期"现价"恒＝加载期价，定格＝把"成交时按现价定格"契约的取数时点从每次交互挪到加载一次，语义不变。
    -- 定格字段挂 node 表、加载完成后只读——与 by_id／by_layer 同族性质（加载期常量池，非模块级可变 local、
    -- 不碰 game_coin_ui 界面态面）。
    node.value = BasicMarkets.get_item_value(node.item)
    -- enabled＝在售（对外语义名 in_pool）：有价 且 rarity<300；rarity~=nil 已由上方守卫保证
    node.enabled = node.value ~= nil and node.rarity < 300
    -- 无有效价（value nil 或 <=0）⇒ store_deal 返回 nil，deal 定格同＝nil（消费点判 nil 的语义未动）
    node.deal = store_deal(node.value)
    if node.layer then
        local bucket = by_layer[node.layer]
        if not bucket then
            bucket = {}
            by_layer[node.layer] = bucket
        end
        bucket[#bucket + 1] = node
    end
    if not node.enabled then
        table.insert(disabled, node.id .. '(' .. node.item .. ')')
    end
end

log('[game_coin_nodes] loaded=' .. tostring(#list) .. ' pool=' .. tostring(#list - #disabled) .. ' disabled='
    .. (#disabled == 0 and 'none' or table.concat(disabled, ',')))

-- 新导出全部为加载期常量或纯函数，加载完成后零写入（层判定公式的唯一来源，shop 只调用不重述）
local function layer_threshold(k)
    if not k or k < 1 or k > LAYER_COUNT then
        return nil
    end
    return (k - 1) * UNLOCK_SPEND
end

-- nil＝无购买记录（新玩家常态输入）＝空和 0，语义如此、非默认值兜底
local function total_spent_of(spent)
    local total = 0
    for _, v in pairs(spent or {}) do
        total = total + v
    end
    return total
end

local function open_layer_of(total)
    return math.min(LAYER_COUNT, math.floor(total / UNLOCK_SPEND) + 1)
end

local function layer_open(k, total)
    return total >= layer_threshold(k)
end

return {
    list = list,
    by_id = by_id,
    by_layer = by_layer,
    MAX_GRANT_PER_ITEM = MAX_GRANT_PER_ITEM,
    FACE_VALUE = FACE_VALUE,
    UNLOCK_SPEND = UNLOCK_SPEND,
    LAYER_COUNT = LAYER_COUNT,
    store_deal = store_deal,
    get_item_value = function(name)
        return BasicMarkets.get_item_value(name)
    end,
    layer_threshold = layer_threshold,
    total_spent_of = total_spent_of,
    open_layer_of = open_layer_of,
    layer_open = layer_open,
}
