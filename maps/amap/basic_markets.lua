local Public = {}
local market = {}

local random = math.random
local floor = math.floor
local WPT = require 'maps.amap.table'
local World = require 'maps.amap.world.framework'


local blacklist = {
  ['cargo-wagon'] = true,
  ['locomotive'] = true,
  ['fluid-wagon'] = true,
  ['artillery-wagon'] = true,
  ['artillery-turret'] = true,
  ['discharge-defense-remote'] = true,
    ['discharge-defense-equipment'] = true,
   ['car'] = true,
   ['tank'] = true,
   ['spidertron'] = true,
   ['atomic-bomb'] = true,
   ['flamethrower-turret'] = true
}

market.weapons = {
    ['submachine-gun'] = {value = 50, rarity = 2},
    ['shotgun'] = {value = 40, rarity = 2},
    ['tank-machine-gun'] = {value = 600, rarity = 3},
    ['combat-shotgun'] = {value = 400, rarity = 5},
    ['rocket-launcher'] = {value = 500, rarity = 5},
    ['flamethrower-turret'] = {value = 2000, rarity = 5},
    ['land-mine'] = {value = 10, rarity = 4}
}

market.ammo = {
    ['firearm-magazine'] = {value = 3, rarity = 1},
    ['piercing-rounds-magazine'] = {value = 6, rarity = 4},
    ['uranium-rounds-magazine'] = {value = 20, rarity = 8},
    ['shotgun-shell'] = {value = 3, rarity = 1},
    ['piercing-shotgun-shell'] = {value = 8, rarity = 5},
    ['cannon-shell'] = {value = 8, rarity = 4},
    ['explosive-cannon-shell'] = {value = 12, rarity = 5},
    ['uranium-cannon-shell'] = {value = 16, rarity = 7},
    ['explosive-uranium-cannon-shell'] = {value = 20, rarity = 8},
    ['artillery-shell'] = {value = 64, rarity = 300},
    ['rocket'] = {value = 45, rarity = 7},
    ['explosive-rocket'] = {value = 50, rarity = 7},
    ['atomic-bomb'] = {value = 15000, rarity = 10},
    ['flamethrower-ammo'] = {value = 20, rarity = 6},
    ['explosives'] = {value = 3, rarity = 1}
}

market.caspules = {
    ['grenade'] = {value = 16, rarity = 2},
    ['cluster-grenade'] = {value = 90, rarity = 6},
    ['poison-capsule'] = {value = 50, rarity = 6},
    ['slowdown-capsule'] = {value = 8, rarity = 1},
    ['defender-capsule'] = {value = 10, rarity = 1},
    ['distractor-capsule'] = {value = 30, rarity = 3},
    ['destroyer-capsule'] = {value = 90, rarity = 5},
    ['discharge-defense-remote'] = {value = 7000, rarity = 8},
    ['raw-fish'] = {value = 7, rarity = 1},
    ['cliff-explosives'] = {value = 70, rarity = 5}
}

market.armor = {
    ['light-armor'] = {value = 25, rarity = 1},
    ['heavy-armor'] = {value = 250, rarity = 4},
    ['modular-armor'] = {value = 750, rarity = 5},
    ['power-armor'] = {value = 5000, rarity = 6},
    ['power-armor-mk2'] = {value = 35000, rarity = 10},
    ['mech-armor'] = {value = 55000, rarity = 12}
}

market.equipment = {
    ['solar-panel-equipment'] = {value = 240, rarity = 3},
    ['energy-shield-equipment'] = {value = 400, rarity = 6},
    ['energy-shield-mk2-equipment'] = {value = 4000, rarity = 8},
    ['battery-equipment'] = {value = 160, rarity = 2},
    ['battery-mk2-equipment'] = {value = 5000, rarity = 8},
    ['personal-laser-defense-equipment'] = {value = 4000, rarity = 7},
    ['discharge-defense-equipment'] = {value = 7000, rarity = 8},
    ['belt-immunity-equipment'] = {value = 200, rarity = 1},
    ['exoskeleton-equipment'] = {value = 1000, rarity = 3},
    ['personal-roboport-equipment'] = {value = 1000, rarity = 3},
    ['personal-roboport-mk2-equipment'] = {value = 5000, rarity = 8},
    ['night-vision-equipment'] = {value = 250, rarity = 1}
}

market.defense = {
    ['stone-wall'] = {value = 4, rarity = 1},
    ['gate'] = {value = 8, rarity = 1},
    ['repair-pack'] = {value = 8, rarity = 1},
    ['gun-turret'] = {value = 64, rarity = 1},
    ['laser-turret'] = {value = 1024, rarity = 6},
    ['flamethrower-turret'] = {value = 2048, rarity = 6},
    ['artillery-turret'] = {value = 15192, rarity = 8}
}

market.logistic = {
    ['wooden-chest'] = {value = 3, rarity = 1},
    ['iron-chest'] = {value = 10, rarity = 2},
    ['steel-chest'] = {value = 24, rarity = 3},
    ['storage-tank'] = {value = 32, rarity = 4},
    ['transport-belt'] = {value = 4, rarity = 1},
    ['fast-transport-belt'] = {value = 8, rarity = 4},
    ['express-transport-belt'] = {value = 24, rarity = 7},
    ['underground-belt'] = {value = 8, rarity = 1},
    ['fast-underground-belt'] = {value = 32, rarity = 4},
    ['express-underground-belt'] = {value = 64, rarity = 7},
    ['splitter'] = {value = 16, rarity = 1},
    ['fast-splitter'] = {value = 48, rarity = 4},
    ['express-splitter'] = {value = 128, rarity = 7},
    ['loader'] = {value = 256, rarity = 2},
    ['fast-loader'] = {value = 512, rarity = 5},
    ['express-loader'] = {value = 768, rarity = 8},
    ['burner-inserter'] = {value = 4, rarity = 1},
    ['inserter'] = {value = 8, rarity = 1},
    ['long-handed-inserter'] = {value = 12, rarity = 2},
    ['fast-inserter'] = {value = 16, rarity = 4},
    ['bulk-inserter'] = {value = 32, rarity = 5},
    ['small-electric-pole'] = {value = 2, rarity = 1},
    ['medium-electric-pole'] = {value = 12, rarity = 4},
    ['big-electric-pole'] = {value = 24, rarity = 5},
    ['substation'] = {value = 96, rarity = 8},
    ['pipe'] = {value = 2, rarity = 1},
    ['pipe-to-ground'] = {value = 8, rarity = 1},
    ['pump'] = {value = 16, rarity = 4},
    ['logistic-robot'] = {value = 28, rarity = 5},
    ['construction-robot'] = {value = 28, rarity = 3},
    ['active-provider-chest'] = {value = 128, rarity = 7},
    ['passive-provider-chest'] = {value = 128, rarity = 6},
    ['storage-chest'] = {value = 128, rarity = 6},
    ['buffer-chest'] = {value = 128, rarity = 7},
    ['requester-chest'] = {value = 128, rarity = 7},
    ['roboport'] = {value = 4096, rarity = 8},
    ['beacon'] = {value = 5096, rarity = 8}
}

market.vehicles = {
    ['rail'] = {value = 4, rarity = 1},
    ['train-stop'] = {value = 32, rarity = 3},
    ['rail-signal'] = {value = 8, rarity = 5},
    ['rail-chain-signal'] = {value = 8, rarity = 5},
    ['locomotive'] = {value = 400, rarity = 4},
    ['cargo-wagon'] = {value = 200, rarity = 4},
    ['fluid-wagon'] = {value = 300, rarity = 5},
    ['artillery-wagon'] = {value = 8192, rarity = 8},
    ['car'] = {value = 80, rarity = 1},
    ['tank'] = {value = 1800, rarity = 5}
}

market.wire = {
    ['small-lamp'] = {value = 4, rarity = 1},
    ['arithmetic-combinator'] = {value = 16, rarity = 1},
    ['decider-combinator'] = {value = 16, rarity = 1},
    ['constant-combinator'] = {value = 16, rarity = 1},
    ['power-switch'] = {value = 16, rarity = 1},
    ['programmable-speaker'] = {value = 24, rarity = 1},
    ['landfill'] = {value = 5, rarity = 3}
}
market.logistic_2_0 = {
    ['stack-inserter'] = {value = 72, rarity = 6},
    -- 原 1.0 的白色堆叠机械臂现在改名为大容量机械臂 (Bulk Inserter)
    ['bulk-inserter'] = {value = 48, rarity = 5},
    
    ['turbo-transport-belt'] = {value = 120, rarity = 9},
    ['turbo-underground-belt'] = {value = 480, rarity = 9},
    ['turbo-splitter'] = {value = 960, rarity = 9},
    
    ['rail-ramp'] = {value = 225, rarity = 5},
    ['rail-support'] = {value = 1000, rarity = 5},
}
market.space_platform = {
    ['space-platform-foundation'] = {value = 150, rarity = 6},
    ['cargo-bay'] = {value = 600, rarity = 6},
    ['asteroid-collector'] = {value = 1000, rarity = 6},
    ['crusher'] = {value = 525, rarity = 6},
    ['thruster'] = {value = 1800, rarity = 7}
}
market.planetary_buildings = {
    ['foundry'] = {value = 15000, rarity = 7},
    ['big-mining-drill'] = {value = 5000, rarity = 7},
    
    ['lightning-rod'] = {value = 450, rarity = 6},
    ['electromagnetic-plant'] = {value = 25000, rarity = 7},
    ['recycler'] = {value = 1500, rarity = 6},
    
    ['heating-tower'] = {value = 900, rarity = 6},
    ['agricultural-tower'] = {value = 1200, rarity = 6},
    ['nutrients'] = {value = 6, rarity = 5},
    ['bioflux'] = {value = 250, rarity = 5},
    
    ['artificial-yumako-soil'] = {value = 400, rarity = 6},
    ['artificial-jellynut-soil'] = {value = 400, rarity = 6}
}

market.new_weapons = {
    ['railgun'] = {value = 20000, rarity = 9},
    ['railgun-ammo'] = {value = 500, rarity = 8},
    ['tesla-turret'] = {value = 30750, rarity = 8},
    ['tesla-ammo'] = {value = 170, rarity = 7},
    ['teslagun'] = {value = 6000, rarity = 8},
    ['rocket-turret'] = {value = 10000, rarity = 8},
    ['captive-biter-spawner'] = {value = 22500, rarity = 9}
}
market.quality_modules = {
    ['quality-module'] = {value = 750, rarity = 5},
    ['quality-module-2'] = {value = 3750, rarity = 7},
    ['quality-module-3'] = {value = 18750, rarity = 9}
}

market.equipment_2_0 = {
    ['battery-mk3-equipment'] = {value = 17500, rarity = 10},
    ['fission-reactor-equipment'] = {value = 9500, rarity = 8},
    ['fusion-reactor-equipment'] = {value = 27500, rarity = 12},
    ['toolbelt-equipment'] = {value = 3000, rarity = 7}
}


-- ===================== 加载期反查索引（★T30 A-2：查价 O(1) ＋ 跨分支重复键仲裁显式定死） =====================
-- BRANCH_ORDER ＝ market 各分支在源文件里的声明序（L26→L222 赋值先后），即仲裁序：跨分支同名键**先声明者胜**。
-- 此序显式写死、不依赖 pairs 遍历序（pairs 序非语言层保证；钉死取值＝引擎升版/加载序变化也不漂移）。
-- 本表＝加载期常量池、此后只读（market 十五分支全部只有定义期赋值、零运行期写点，★T29 A-1 安全性论证已核）；
-- 与 by_id／by_layer 先例同族性质。双登记数据行**不删不改**（抄来的价表原样，仲裁在本索引层做）：
--   bulk-inserter       logistic(32, L122) ∥ logistic_2_0(48, L168)  → 先声明胜＝32（与取证实测一致：商店找零 18 金、物资塔 8 鱼/件）
--   flamethrower-turret weapons(2000, L32) ∥ defense(2048, L97)      → 先声明胜＝2000（与取证实测一致）
local BRANCH_ORDER = {
    'weapons', 'ammo', 'caspules', 'armor', 'equipment', 'defense', 'logistic', 'vehicles',
    'wire', 'logistic_2_0', 'space_platform', 'planetary_buildings', 'new_weapons',
    'quality_modules', 'equipment_2_0'
}

local item_index = {}
do
    local branch_count = 0
    for _ in pairs(market) do
        branch_count = branch_count + 1
    end
    if branch_count ~= #BRANCH_ORDER then
        -- 结构性不一致＝market 增删了分支而 BRANCH_ORDER 未同步登记（新分支必须显式定仲裁位）：加载期抛、不静默
        error('[basic_markets] BRANCH_ORDER count ' .. #BRANCH_ORDER .. ' ~= market branches ' .. branch_count)
    end
    for _, branch_name in ipairs(BRANCH_ORDER) do
        local branch = market[branch_name]
        if type(branch) ~= 'table' then
            error('[basic_markets] BRANCH_ORDER names missing branch: ' .. branch_name)
        end
        for item_name, entry in pairs(branch) do
            if type(entry) ~= 'table' then
                error('[basic_markets] non-table price entry: ' .. branch_name .. '.' .. tostring(item_name))
            end
            if not item_index[item_name] then
                item_index[item_name] = { value = entry.value, rarity = entry.rarity }
            end
        end
    end
end

local function get_types()
    local types = {}
    for k, _ in pairs(market) do
        types[#types + 1] = k
    end
    return types
end

-- 报价用原市场遍历序，不能用去重后的查价索引。只索引原档位和条目，
-- 每次仍现场抽价格；同名跨分支的条目、抽签顺序及原有价格上限都保留。
local quote_names, quote_entries = {}, {}
for _, branch in ipairs(get_types()) do
    for name, entry in pairs(market[branch]) do
        local index = #quote_names + 1
        quote_names[index], quote_entries[index] = name, entry
    end
end

local function get_resource_market_sells()
    local sells = {
        {price = {{name = 'coin', count = random(5, 10)}}, offer = {type = 'give-item', item = 'wood', count = 50}},
        {price = {{name = 'coin', count = random(5, 10)}}, offer = {type = 'give-item', item = 'iron-ore', count = 50}},
        {price = {{name = 'coin', count = random(5, 10)}}, offer = {type = 'give-item', item = 'copper-ore', count = 50}},
        {price = {{name = 'coin', count = random(5, 10)}}, offer = {type = 'give-item', item = 'stone', count = 50}},
        {price = {{name = 'coin', count = random(5, 10)}}, offer = {type = 'give-item', item = 'coal', count = 50}},
        {price = {{name = 'coin', count = random(8, 16)}}, offer = {type = 'give-item', item = 'uranium-ore', count = 50}},
        {price = {{name = 'coin', count = random(2, 4)}}, offer = {type = 'give-item', item = 'crude-oil-barrel', count = 1}}
    }
    table.shuffle_table(sells)
    return sells
end

local function get_resource_market_buys()
    local buys = {
        {price = {{name = 'wood', count = random(10, 12)}}, offer = {type = 'give-item', item = 'coin'}},
        {price = {{name = 'iron-ore', count = random(10, 12)}}, offer = {type = 'give-item', item = 'coin'}},
        {price = {{name = 'copper-ore', count = random(10, 12)}}, offer = {type = 'give-item', item = 'coin'}},
        {price = {{name = 'stone', count = random(10, 12)}}, offer = {type = 'give-item', item = 'coin'}},
        {price = {{name = 'coal', count = random(10, 12)}}, offer = {type = 'give-item', item = 'coin'}},
        {price = {{name = 'uranium-ore', count = random(8, 10)}}, offer = {type = 'give-item', item = 'coin'}},
        {price = {{name = 'water-barrel', count = 1}}, offer = {type = 'give-item', item = 'coin', count = random(1, 2)}},
        {price = {{name = 'lubricant-barrel', count = 1}}, offer = {type = 'give-item', item = 'coin', count = random(3, 6)}},
        {price = {{name = 'sulfuric-acid-barrel', count = 1}}, offer = {type = 'give-item', item = 'coin', count = random(4, 8)}},
        {price = {{name = 'light-oil-barrel', count = 1}}, offer = {type = 'give-item', item = 'coin', count = random(2, 4)}},
        {price = {{name = 'heavy-oil-barrel', count = 1}}, offer = {type = 'give-item', item = 'coin', count = random(2, 4)}},
        {price = {{name = 'petroleum-gas-barrel', count = 1}}, offer = {type = 'give-item', item = 'coin', count = random(3, 5)}}
    }
    table.shuffle_table(buys)
    return buys
end

local function get_market_item_list(rarity, min_rarity)
    if rarity < 1 then
        rarity = 1
    end
    if rarity > 12 then
        rarity = 12
    end
    
    if not min_rarity then
        min_rarity = 1
    end
    
    local this = WPT.get()
    local world_number = this.world_number or 1
    local disable_atomic_bomb = (world_number == 2 or world_number == 7 or world_number == 8)
    
    local list, prices = {}, {}
    for index = 1, #quote_names do
        local k, item = quote_names[index], quote_entries[index]
        if item.rarity <= rarity and item.rarity >= min_rarity and not (disable_atomic_bomb and k == 'atomic-bomb') then
            local price = random(floor(item.value * 0.8), floor(item.value * 1.2))
            if price < 1 then
                price = 1
            end
            if price > 64000 then
                price = 64000
            end
            list[#list + 1] = index
            prices[index] = price
        end
    end
    if #list == 0 then
        return false
    end
    return list, prices
end

-- 只为实际展示/上架项构造报价表；所有入围者仍按原序抽价和完整洗牌。
local function make_visible_quote(index, prices, disable_atomic_bomb)
    local name = quote_names[index]
    if (disable_atomic_bomb and name == 'atomic-bomb') or blacklist[name] then
        return nil
    end
    return {price = {{name = 'coin', count = prices[index]}}, offer = {type = 'give-item', item = name}}
end

function Public.get_random_item(rarity, sell, buy, min_rarity)
    rarity = rarity or 0
    local items, prices = get_market_item_list(rarity, min_rarity)
    if not items then
        return
    end
    if #items > 0 then
        table.shuffle_prefix(items, 25)
    end

    local this = WPT.get()
    local world_number = this.world_number or 1
    local disable_atomic_bomb = (world_number == 2 or world_number == 7 or world_number == 8)

    local items_return = {}
    for i = 1, 25 do
        local index = items[i]
        if not index then break end
        local offer = make_visible_quote(index, prices, disable_atomic_bomb)
        if offer then items_return[#items_return + 1] = offer end
    end

    if sell then
        local sells = get_resource_market_sells()
        for i = 1, random(1, 25), 1 do
            items_return[#items_return + 1] = sells[i]
        end
    end

    if buy then
        local buys = get_resource_market_buys()
        for i = 1, random(1, 25), 1 do
            items_return[#items_return + 1] = buys[i]
        end
    end

    return items_return
end

function Public.mountain_market(surface, position, rarity, buy)
    if (rarity <= 1)
	then
	rarity = 1
	end
	
    local this = WPT.get()
    local world_number = this.world_number or 1
    local disable_atomic_bomb = (world_number == 2 or world_number == 7 or world_number == 8)
    
    -- 保留旧版洗牌的随机消耗；这个临时顺序不用于报价筛选。
    local types = get_types()
    table.shuffle_prefix(types, 0)
    local items, prices = get_market_item_list(rarity)
    if not items then
        return
    end
    if #items > 0 then
        table.shuffle_prefix(items, 10)
    end
    local mrk = surface.create_entity({name = 'market', position = position, force = 'neutral'})
    mrk.destructible = false
    for i = 1, random(5, 10) do
        local index = items[i]
        if not index then break end
        local offer = make_visible_quote(index, prices, disable_atomic_bomb)
        if offer then mrk.add_market_item(offer) end
    end

    local sells = get_resource_market_sells()
    for i = 1, random(1, 3), 1 do
        mrk.add_market_item(sells[i])
    end

    if buy then
        local buys = get_resource_market_buys()
        for i = 1, random(1, 3), 1 do
            mrk.add_market_item(buys[i])
        end
    end

    -- World 框架：market_price_multiplier（以各 world_*.lua 的 World.register 现值为准；21 号已撤回 8 折声明）——野外市场价格按声明倍率调整
    local price_mult = World.get_field(world_number, 'market_price_multiplier')
    if price_mult and price_mult ~= 1 then
        local items = mrk.get_market_items()
        for _, item in ipairs(items) do
            if item.price and item.price[1] and item.price[1].count then
                item.price[1].count = math.floor(item.price[1].count * price_mult + 0.5)
            end
        end
        mrk.clear_market_items()
        for _, item in ipairs(items) do
            mrk.add_market_item(item)
        end
    end

    return mrk
end

-- 取物品的基准市场价值（供 game_coin_nodes 商店定价）。
-- ★T30 A-2：实现＝加载期反查索引直读 O(1)（旧＝pairs 逐分支线性扫首个命中）；签名与返回语义不变
-- （无此件 → nil），取值仲裁已显式钉死在 BRANCH_ORDER 声明序＝first-wins，与取证实测逐字一致。
function Public.get_item_value(name)
    if not name then return nil end
    local hit = item_index[name]
    if not hit then return nil end
    return hit.value
end

-- 取物品的市场稀有度（供商店节点归层；与 get_item_value 同一索引同一仲裁序，无 → nil）
function Public.get_item_rarity(name)
    if not name then return nil end
    local hit = item_index[name]
    if not hit then return nil end
    return hit.rarity
end

-- 主市场、岛屿市场的价格和购买索引不同，只共享商品结构和相同标价。
function Public.upgrade_offer(price, description)
    return {
        price = {{name = 'coin', count = price}},
        offer = {type = 'nothing', effect_description = description}
    }
end

local function sell(item, price)
    return {
        price = {{name = 'coin', count = price}},
        offer = {type = 'give-item', item = item, count = 1}
    }
end

function Public.fish_offers()
    return {
        sell('raw-fish', 4),
        {
            price = {{name = 'raw-fish', count = 1}},
            offer = {type = 'give-item', item = 'coin', count = 4}
        }
    }
end

function Public.loader_offers()
    return {
        sell('loader', 128),
        sell('fast-loader', 512),
        sell('express-loader', 4096),
        sell('turbo-loader', 12288)
    }
end

-- 每次返回独立商品及价格表，主市场刷新不影响岛屿。
function Public.fixed_offers(cannon_price)
    local goods = Public.fish_offers()
    goods[#goods + 1] = sell('car', 1000)
    goods[#goods + 1] = sell('tank', 6000)
    goods[#goods + 1] = sell('spidertron', 60000)
    goods[#goods + 1] = sell('tank-cannon', cannon_price)
    for _, offer in ipairs(Public.loader_offers()) do
        goods[#goods + 1] = offer
    end
    goods[#goods + 1] = sell('artillery-shell', 400)
    return goods
end

return Public
