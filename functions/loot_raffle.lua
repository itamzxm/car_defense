--[[
roll(budget, max_slots, blacklist) returns a table with item-stacks
budget		-	the total value of the item stacks combined
max_slots	-	the maximum amount of item stacks to return
blacklist		-	optional list of item names that can not be rolled. example: {["substation"] = true, ["roboport"] = true,}
]]
-- 战利品抽取器：纯函数库，无 Token/Global/事件注册。
-- 加载位置：maps/amap/loot.lua。item_worths＝物品价值表（budget 计价单位）；
-- tech_tier_list＝科技分层序列，get_tech_blacklist(tier) 按比例从尾部锁高层物品（tier=1 全解锁）。
local Public = {}

local table_shuffle_table = table.shuffle_table
local table_insert = table.insert
local math_floor = math.floor

local item_worths = {
    ['tank-machine-gun'] = 14,
    ['wooden-chest'] = 2,
    ['iron-chest'] = 8,
    ['steel-chest'] = 32,
    ['storage-tank'] = 64,
    ['transport-belt'] = 2,
    ['fast-transport-belt'] = 16,
    ['express-transport-belt'] = 64,
    ['turbo-transport-belt'] = 120,
    ['underground-belt'] = 8,
    ['fast-underground-belt'] = 64,
    ['express-underground-belt'] = 256,
    ['turbo-underground-belt'] = 480,
    ['splitter'] = 16,
    ['fast-splitter'] = 64,
    ['express-splitter'] = 256,
    ['turbo-splitter'] = 960,
    ['loader'] = 128,
    ['fast-loader'] = 256,
    ['express-loader'] = 1024,
    ['burner-inserter'] = 2,
    ['inserter'] = 4,
    ['long-handed-inserter'] = 8,
    ['fast-inserter'] = 16,
    ['filter-inserter'] = 32,
    ['bulk-inserter'] = 128,
    ['stack-filter-inserter'] = 168,
    ['stack-inserter'] = 72,
    ['small-electric-pole'] = 2,
    ['medium-electric-pole'] = 32,
    ['big-electric-pole'] = 64,
    ['substation'] = 256,
    ['pipe'] = 1,
    ['pipe-to-ground'] = 8,
    ['pump'] = 32,
    ['rail'] = 4,
    ['rail-ramp'] = 225,
    ['train-stop'] = 64,
    ['rail-signal'] = 8,
    ['rail-chain-signal'] = 8,
    ['rail-support'] = 1000,
    ['locomotive'] = 512,
    ['cargo-wagon'] = 256,
    ['fluid-wagon'] = 256,
    ['artillery-wagon'] = 16384,
    ['car'] = 128,
    ['tank'] = 4096,
    ['logistic-robot'] = 256,
    ['construction-robot'] = 256,
    ['active-provider-chest'] = 256,
    ['passive-provider-chest'] = 256,
    ['storage-chest'] = 256,
    ['buffer-chest'] = 512,
    ['requester-chest'] = 512,
    ['roboport'] = 2048,
    ['small-lamp'] = 4,
    ['arithmetic-combinator'] = 16,
    ['decider-combinator'] = 16,
    ['constant-combinator'] = 8,
    ['power-switch'] = 16,
    ['programmable-speaker'] = 16,
    ['stone-brick'] = 2,
    ['concrete'] = 1,
    ['hazard-concrete'] = 1,
    ['refined-concrete'] = 2,
    ['refined-hazard-concrete'] = 2,
    ['cliff-explosives'] = 32,
    ['repair-pack'] = 8,
    ['boiler'] = 8,
    ['steam-engine'] = 32,
    ['solar-panel'] = 64,
    ['accumulator'] = 64,
    ['nuclear-reactor'] = 8192,
    ['heat-pipe'] = 128,
    ['heat-exchanger'] = 256,
    ['steam-turbine'] = 256,
    ['burner-mining-drill'] = 8,
    ['electric-mining-drill'] = 32,
    ['offshore-pump'] = 16,
    ['pumpjack'] = 64,
    ['stone-furnace'] = 4,
    ['steel-furnace'] = 64,
    ['electric-furnace'] = 256,
    ['assembling-machine-1'] = 32,
    ['assembling-machine-2'] = 128,
    ['assembling-machine-3'] = 512,
    ['oil-refinery'] = 256,
    ['chemical-plant'] = 128,
    ['centrifuge'] = 2048,
    ['lab'] = 64,
    ['beacon'] = 512,
    ['speed-module'] = 128,
    ['speed-module-2'] = 512,
    ['speed-module-3'] = 2048,
    ['quality-module'] = 128,
    ['quality-module-2'] = 512,
    ['quality-module-3'] = 2048,
    ['efficiency-module'] = 128,
    ['efficiency-module-2'] = 512,
    ['efficiency-module-3'] = 2048,
    ['productivity-module'] = 128,
    ['wood'] = 1,
    ['raw-fish'] = 10,
    ['iron-plate'] = 1,
    ['copper-plate'] = 1,
    ['solid-fuel'] = 16,
    ['steel-plate'] = 8,
    ['plastic-bar'] = 8,
    ['sulfur'] = 4,
    ['battery'] = 16,
    ['explosives'] = 3,
    ['crude-oil-barrel'] = 8,
    ['heavy-oil-barrel'] = 16,
    ['light-oil-barrel'] = 16,
    ['lubricant-barrel'] = 16,
    ['petroleum-gas-barrel'] = 16,
    ['sulfuric-acid-barrel'] = 16,
    ['water-barrel'] = 4,
    ['copper-cable'] = 1,
    ['iron-stick'] = 1,
    ['iron-gear-wheel'] = 2,
    ['empty-barrel'] = 4,
    ['electronic-circuit'] = 4,
    ['advanced-circuit'] = 16,
    ['processing-unit'] = 128,
    ['engine-unit'] = 8,
    ['electric-engine-unit'] = 64,
    ['flying-robot-frame'] = 128,
    ['satellite'] = 32768,
    ['rocket-control-unit'] = 256,
    ['low-density-structure'] = 64,
    ['rocket-fuel'] = 256,
    ['nuclear-fuel'] = 1024,
    ['uranium-235'] = 1024,
    ['uranium-238'] = 32,
    ['uranium-fuel-cell'] = 128,
    ['depleted-uranium-fuel-cell'] = 8,
    ['automation-science-pack'] = 4,
    ['logistic-science-pack'] = 16,
    ['military-science-pack'] = 64,
    ['chemical-science-pack'] = 128,
    ['production-science-pack'] = 256,
    ['utility-science-pack'] = 256,
    ['space-science-pack'] = 512,
    ['pistol'] = 10,
    ['submachine-gun'] = 32,
    ['shotgun'] = 16,
    ['combat-shotgun'] = 256,
    ['rocket-launcher'] = 128,
    ['flamethrower'] = 512,
    ['land-mine'] = 2,
    ['landfill'] = 20,
    ['firearm-magazine'] = 4,
    ['piercing-rounds-magazine'] = 8,
    ['uranium-rounds-magazine'] = 64,
    ['shotgun-shell'] = 4,
    ['piercing-shotgun-shell'] = 16,
    ['cannon-shell'] = 8,
    ['explosive-cannon-shell'] = 16,
    ['uranium-cannon-shell'] = 64,
    ['explosive-uranium-cannon-shell'] = 64,
    ['artillery-shell'] = 128,
    ['rocket'] = 6,
    ['explosive-rocket'] = 8,
    ['atomic-bomb'] = 8192,
    ['flamethrower-ammo'] = 32,
    ['grenade'] = 16,
    ['cluster-grenade'] = 64,
    ['poison-capsule'] = 32,
    ['slowdown-capsule'] = 16,
    ['defender-capsule'] = 48,
    ['distractor-capsule'] = 256,
    ['destroyer-capsule'] = 1024,
    ['light-armor'] = 50,
    ['heavy-armor'] = 250,
    ['modular-armor'] = 512,
    ['power-armor'] = 2048,
    ['power-armor-mk2'] = 32768,
    ['mech-armor'] = 60000,
    ['solar-panel-equipment'] = 256,
    ['fission-reactor-equipment'] = 13500,
    ['fusion-reactor-equipment'] = 27500,
    ['energy-shield-equipment'] = 128,
    ['energy-shield-mk2-equipment'] = 2048,
    ['battery-equipment'] = 96,
    ['battery-mk2-equipment'] = 2048,
    ['battery-mk3-equipment'] = 22500,
    ['toolbelt-equipment'] = 4000,
    ['personal-laser-defense-equipment'] = 1500,
    ['discharge-defense-equipment'] = 2048,
    ['discharge-defense-remote'] = 32,
    ['belt-immunity-equipment'] = 128,
    ['exoskeleton-equipment'] = 1500,
    ['personal-roboport-equipment'] = 512,
    ['personal-roboport-mk2-equipment'] = 4096,
    ['night-vision-equipment'] = 256,
    ['stone-wall'] = 5,
    ['gate'] = 16,
    ['gun-turret'] = 64,
    ['laser-turret'] = 1024,
    ['flamethrower-turret'] = 2048,
    ['rocket-turret'] = 10000,
    ['artillery-turret'] = 1024,
    ['radar'] = 32,
    ['rocket-silo'] = 65536,
    ['space-platform-foundation'] = 150,
    ['cargo-bay'] = 600,
    ['asteroid-collector'] = 1000,
    ['crusher'] = 525,
    ['thruster'] = 1800,
    ['foundry'] = 8000,
    ['big-mining-drill'] = 3000,
    ['lightning-rod'] = 450,
    ['electromagnetic-plant'] = 15000,
    ['recycler'] = 675,
    ['heating-tower'] = 900,
    ['agricultural-tower'] = 1200,
    ['nutrients'] = 6,
    ['bioflux'] = 250,
    ['artificial-yumako-soil'] = 500,
    ['artificial-jellynut-soil'] = 500,
    ['railgun'] = 20000,
    ['railgun-ammo'] = 500,
    ['tesla-turret'] = 35750,
    ['tesla-ammo'] = 220,
    ['teslagun'] = 9000,
    ['captive-biter-spawner'] = 22500
}

local tech_tier_list = {
    'iron-gear-wheel',
    'iron-plate',
    'iron-stick',
    'stone-brick',
    'copper-cable',
    'copper-plate',
    'pipe',
    'pipe-to-ground',
    'automation-science-pack',
    'boiler',
    'burner-inserter',
    'burner-mining-drill',
    'electronic-circuit',
    'firearm-magazine',
    'inserter',
    'iron-chest',
    'lab',
    'light-armor',
    'offshore-pump',
    'electric-mining-drill',
    'pistol',
    'radar',
    'repair-pack',
    'small-electric-pole',
    'steam-engine',
    'stone-furnace',
    'transport-belt',
    'wooden-chest',
    'assembling-machine-1',
    'long-handed-inserter',
    'fast-inserter',
    'filter-inserter',
    'underground-belt',
    'splitter',
    'loader',
    'small-lamp',
    'gun-turret',
    'stone-wall',
    'logistic-science-pack',
    'steel-plate',
    'steel-chest',
    'submachine-gun',
    'shotgun',
    'shotgun-shell',
    'heavy-armor',
    'assembling-machine-2',
    'explosives',
    'advanced-circuit',
    'red-wire',
    'green-wire',
    'arithmetic-combinator',
    'decider-combinator',
    'constant-combinator',
    'power-switch',
    'programmable-speaker',
    'landfill',
    'fast-transport-belt',
    'fast-underground-belt',
    'fast-splitter',
    'fast-loader',
    'solar-panel',
    'gate',
    'engine-unit',
    'battery',
    'chemical-science-pack',
    'military-science-pack',
    'steel-furnace',
    'concrete',
    'hazard-concrete',
    'accumulator',
    'medium-electric-pole',
    'big-electric-pole',
    'rail',
    'locomotive',
    'cargo-wagon',
    'fluid-wagon',
    'train-stop',
    'rail-signal',
    'rail-chain-signal',
    'rail-ramp',
    'rail-support',
    'bulk-inserter',
    'stack-inserter',
    'pumpjack',
    'oil-refinery',
    'chemical-plant',
    'solid-fuel',
    'storage-tank',
    'pump',
    'empty-barrel',
    'water-barrel',
    'crude-oil-barrel',
    'land-mine',
    'rocket-launcher',
    'rocket',
    'sulfur',
    'plastic-bar',
    'piercing-rounds-magazine',
    'grenade',
    'defender-capsule',
    'car',
	'refined-concrete',
    'refined-hazard-concrete',
    'modular-armor',
    'night-vision-equipment',
    'belt-immunity-equipment',
    'heavy-oil-barrel',
    'light-oil-barrel',
    'lubricant-barrel',
    'petroleum-gas-barrel',
    'sulfuric-acid-barrel',
    'battery-equipment',
    'solar-panel-equipment',
    'toolbelt-equipment',
    'speed-module',
    
    'productivity-module',
    'efficiency-module',
    'cliff-explosives',
    'processing-unit',
    'electric-engine-unit',
    'production-science-pack',
    'utility-science-pack',
    'electric-furnace',
    'substation',
    'flying-robot-frame',
    'roboport',
    'passive-provider-chest',
    'storage-chest',
    'construction-robot',
    'roboport',
    'passive-provider-chest',
    'storage-chest',
    'logistic-robot',
    'personal-roboport-equipment',
    'flamethrower',
    'flamethrower-ammo',
    'flamethrower-turret',
    'piercing-shotgun-shell',
    'cluster-grenade',
    'destroyer-capsule',
    'poison-capsule',
    'slowdown-capsule',
    'combat-shotgun',
    'tank',
    'cannon-shell',
    'explosive-cannon-shell',
    'explosive-rocket',
    'distractor-capsule',
    'nuclear-reactor',
    'heat-exchanger',
    'heat-pipe',
    'steam-turbine',
    'centrifuge',
    'uranium-fuel-cell',
    'depleted-uranium-fuel-cell',
    'uranium-235',
    'uranium-238',
    'power-armor',
    'energy-shield-equipment',
    'exoskeleton-equipment',
    'battery-mk2-equipment',
    'speed-module-2',
    'quality-module',
    'quality-module-2',
    'quality-module-3',
    'efficiency-module-2',
    'low-density-structure',
    'rocket-fuel',
    'assembling-machine-3',
    'express-transport-belt',
    'turbo-transport-belt',
    'express-underground-belt',
    'turbo-underground-belt',
    'express-splitter',
    'turbo-splitter',
    'express-loader',
    'laser-turret',
    'rocket-turret',
    'active-provider-chest',
    'requester-chest',
    'buffer-chest',
    'personal-roboport-mk2-equipment',
    'nuclear-fuel',
    'energy-shield-mk2-equipment',
    'personal-laser-defense-equipment',
    'discharge-defense-equipment',
    'discharge-defense-remote',
    'speed-module-3',
    'efficiency-module-3',
    'space-science-pack',
    'beacon',
    'rocket-control-unit',
    'fusion-reactor-equipment',
    'artillery-wagon',
    'artillery-turret',
    'artillery-shell',
    'artillery-targeting-remote',
    'uranium-rounds-magazine',
    'uranium-cannon-shell',
    'explosive-uranium-cannon-shell',
    'atomic-bomb',
    'power-armor-mk2',
    'mech-armor',
    'satellite',
    'rocket-silo',
    'space-platform-foundation',
    'cargo-bay',
    'asteroid-collector',
    'crusher',
    'thruster',
    'space-platform-hub',
    'nutrients',
    'bioflux',
    'heating-tower',
    'agricultural-tower',
    'artificial-yumako-soil',
    'artificial-jellynut-soil',
    'lightning-rod',
    'recycler',
    'big-mining-drill',
    'foundry',
    'electromagnetic-plant',
    'railgun-ammo',
    'tesla-ammo',
    'railgun',
    'teslagun',
    'tesla-turret',
    'captive-biter-spawner',
    'battery-mk3-equipment',
    'fission-reactor-equipment',
    'fusion-reactor-equipment'
}

local item_names = {}
local highest_item_value = 0
for k, v in pairs(item_worths) do
    table_insert(item_names, k)
    if v > highest_item_value then highest_item_value = v end
end
local size_of_item_names = #item_names

local usual_raffle_random, usual_raffle_pairs = math.random, pairs

local SHUFFLE_PACK = 2048 -- All dense raffle indexes fit in the lower eleven bits.

local function get_raffle_keys(raffle_keys)
    for i = 1, size_of_item_names do
        raffle_keys[i] = i
    end
    table_shuffle_table(raffle_keys)
    return raffle_keys
end

local function replay_raffle_keys(raffle_keys)
    -- Low bits keep each draw; high bits temporarily hold the shuffled item.
    raffle_keys[1] = 0
    for i = size_of_item_names, 2, -1 do
        local from = raffle_keys[i]
        local j = from % SHUFFLE_PACK
        local to = raffle_keys[j]
        local a, b = math_floor(from / SHUFFLE_PACK), math_floor(to / SHUFFLE_PACK)
        if a == 0 then a = i end
        if b == 0 then b = j end
        raffle_keys[i] = b * SHUFFLE_PACK + j
        raffle_keys[j] = a * SHUFFLE_PACK + to % SHUFFLE_PACK
    end
    for i = 1, size_of_item_names do
        local item = math_floor(raffle_keys[i] / SHUFFLE_PACK)
        raffle_keys[i] = item == 0 and i or item
    end
    return raffle_keys
end

local function first_raffle_index(decisions)
    -- Consume exactly the Fisher-Yates draws, from N down to 2. Follow
    -- position 1 backwards: before the inverse step i it is strictly
    -- below i, so only a draw pointing at it can move its origin to i.
    for i = size_of_item_names, 2, -1 do
        decisions[i] = math.random(i)
    end
    local index = 1
    for i = 2, size_of_item_names do
        if decisions[i] == index then index = i end
    end
    return index
end

local function item_from_order(raffle_keys, remaining_budget, blacklist)
    local item_name = false
    local item_worth = 0
    for _, index in pairs(raffle_keys) do
        item_name = item_names[index]
        item_worth = item_worths[item_name]
        if not blacklist[item_name] and item_worth <= remaining_budget then
            break
        end
    end
    return item_name, item_worth
end

local function roll_item_count(item_name, item_worth, remaining_budget)
    local prototype = item_name and prototypes.item[item_name]
    if not prototype then return nil end

    -- 保留原来的一次件数抽签及保底1件。只消掉从1试到上限的价格重算。
    local rolled = math.random(1, prototype.stack_size)
    local item_count = 1
    if rolled * item_worth <= remaining_budget then
        item_count = rolled
    elseif item_worth <= remaining_budget then
        item_count = math_floor(remaining_budget / item_worth)
        -- 浮点边界以旧版的乘法比较为准。
        if item_count * item_worth > remaining_budget then item_count = item_count - 1 end
        local next_count = item_count + 1
        if next_count <= rolled and next_count * item_worth <= remaining_budget then
            item_count = next_count
        end
    end

    return {name = item_name, count = item_count}
end

local function roll_item_stack(remaining_budget, blacklist, workspace)
    if remaining_budget <= 0 then return end
    local item, worth = item_from_order(get_raffle_keys(workspace or {}), remaining_budget, blacklist)
    return roll_item_count(item, worth, remaining_budget)
end

local function roll_large_chest_stack(remaining_budget, blacklist, workspace)
    if remaining_budget >= highest_item_value
        and math.random == usual_raffle_random and pairs == usual_raffle_pairs
        and table.shuffle_table == table_shuffle_table then
        -- At this budget, only an exclusion can reject slot 1.
        local name = item_names[first_raffle_index(workspace)]
        if not blacklist[name] then
            return roll_item_count(name, item_worths[name], remaining_budget)
        end
        local item, worth = item_from_order(replay_raffle_keys(workspace), remaining_budget, blacklist)
        return roll_item_count(item, worth, remaining_budget)
    end
    return roll_item_stack(remaining_budget, blacklist, workspace)
end

function Public.roll_item_stack(remaining_budget, blacklist)
    return roll_item_stack(remaining_budget, blacklist)
end

local function roll_item_stacks(remaining_budget, max_slots, blacklist, workspace, roll_stack)
    local item_stack_set = {}
    local item_stack_set_worth = 0

    for i = 1, max_slots, 1 do
        if remaining_budget <= 0 then
            break
        end
        local item_stack = roll_stack(remaining_budget, blacklist, workspace)
        if item_stack then
            item_stack_set[i] = item_stack
            local worth = item_stack.count * item_worths[item_stack.name]
            remaining_budget = remaining_budget - worth
            item_stack_set_worth = item_stack_set_worth + worth
        else
            break
        end
    end

    return item_stack_set, item_stack_set_worth
end

-- roll：抽样至多 5 轮取总价值最高的一组；按旧随机件数与预算上限取数量
function Public.roll(budget, max_slots, blacklist, known_chest)
    if not budget then
        return
    end
    if not max_slots then
        return
    end

    local b
    if not blacklist then
        b = {}
    else
        b = blacklist
    end

    budget = math_floor(budget)
    if budget == 0 then
        return
    end

    local final_stack_set
    local final_stack_set_worth = 0

    -- 每轮只用一张临时工作表，每栈消耗独立且完整的洗牌抽签。
    local workspace = {}
    -- Only the scenario's plain, sparse chest exclusion list opts in.
    -- Factorio visits dense numeric keys up to 1024 in ascending order.
    local roll_stack = roll_item_stack
    if known_chest == true and type(budget) == 'number' and budget >= highest_item_value and budget < math.huge
        and type(b) == 'table' and getmetatable(b) == nil and size_of_item_names > 0 and size_of_item_names <= 1024 then
        roll_stack = roll_large_chest_stack
    end
    for attempt = 1, 5, 1 do
        local item_stack_set, item_stack_set_worth = roll_item_stacks(budget, max_slots, b, workspace, roll_stack)
        if item_stack_set_worth > final_stack_set_worth or item_stack_set_worth == budget then
            final_stack_set = item_stack_set
            final_stack_set_worth = item_stack_set_worth
        end
    end
    --[[
	for k, item_stack in pairs(final_stack_set) do
		game.print(item_stack.count .. "x " .. item_stack.name)
	end
	game.print(final_stack_set_worth)
	]]
    return final_stack_set
end

--tier = float 0-1; 1 = everything unlocked
function Public.get_tech_blacklist(tier)
    local blacklist = {}
    local size_of_tech_tier_list = #tech_tier_list
    local min_index = math_floor(size_of_tech_tier_list * tier)
    for i = size_of_tech_tier_list, min_index, -1 do
        blacklist[tech_tier_list[i]] = true
    end
    return blacklist
end

function Public.get_item_value(item)
    local value = item_worths[item]
    return value
end

return Public
