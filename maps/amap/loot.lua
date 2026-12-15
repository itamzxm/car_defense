local LootRaffle = require 'functions.loot_raffle'
local WPT = require 'maps.amap.table'
local TianfuQuality = require 'maps.amap.tianfu_quality'

local Public = {}
local abs = math.abs
local floor = math.floor
local sqrt = math.sqrt

local blacklist = {
    ['atomic-bomb'] = true,
    ['car'] = true,
    ['tank'] = true,
    ['spidertron'] = true,
    ['artillery-wagon'] = true,
    ['artillery-turret'] = true,
    ['discharge-defense-equipment'] = true,
    ['discharge-defense-remote'] = true,
    ['flamethrower-turret'] = true,
    ['locomotive'] = true,
    ['cargo-wagon'] = true,
    ['fluid-wagon'] = true,
}

function Public.get_distance(position)
    local difficulty = sqrt(position.x ^ 2 + position.y ^ 2) * 0.0001
    return difficulty
end

-- 两次独立抽签；第二次命中仍会覆盖箱型并叠加预算。
local function crash_chest(chest, budget, second_denominator, multiplier)
    for attempt = 1, 2 do
        if math.random(1, attempt == 1 and 128 or second_denominator) == 1 then
            budget = budget * multiplier
            chest = 'crash-site-chest-' .. math.random(1, 2)
        end
    end
    return chest, budget
end

local function open_container(surface, position, chest, result)
    local c = prototypes.entity[chest]
    local slots = c.get_inventory_size(defines.inventory.chest)
    local item_stacks = LootRaffle.roll(result, slots, blacklist, true)
    local container = surface.create_entity({name = chest, position = position, force = 'neutral'})
    return container, item_stacks
end

local function open_magic_container(surface, position, chest, budget)
    budget = budget * math.random(25, 175) * 0.01
    chest, budget = crash_chest(chest, budget, 128, 6)
    local base_amount = 12 * math.random(1, 5)
    local distance_mod = Public.get_distance(position)
    budget = floor(budget) + 1
    return open_container(surface, position, chest, base_amount + budget + distance_mod)
end

local function insert_original_stacks(container, item_stacks)
    for _, item_stack in pairs(item_stacks) do
        container.insert(item_stack)
    end
end

local function insert_explosives(container)
    for _ = 1, 3 do
        if math.random(1, 8) ~= 1 then break end
        container.insert({name = 'explosives', count = math.random(25, 50)})
    end
end

function Public.add(surface, position, chest, mult)
    local x = position.x
    local y = position.y
    local dist = math.sqrt(x*x+y*y)
    local budget = 48 + dist*1.45
    budget = budget * math.random(25, 175) * 0.01

    -- 世界21熔岩之心火星区：只放大区域基础预算。
    if mult and mult > 1 then
        budget = budget * mult
    end
    chest, budget = crash_chest(chest, budget, 256, 4)
    budget = floor(budget) + 1

    local base_amount = 12 * math.random(1, 5)
    local distance_mod = Public.get_distance(position)
    local container, item_stacks = open_container(surface, position, chest, base_amount + budget + distance_mod)
    insert_original_stacks(container, item_stacks)

    if math.random(1, 8) == 1 then
        container.insert({name = 'coin', count = math.random(1, 32)})
    elseif math.random(1, 32) == 1 then
        container.insert({name = 'coin', count = math.random(1, 128)})
    elseif math.random(1, 128) == 1 then
        container.insert({name = 'coin', count = math.random(1, 256)})
    end

    insert_explosives(container)
end

function Public.add_rare(surface, position, chest, magic)
    local container, item_stacks = open_magic_container(surface, position, chest, magic * 33)
    insert_original_stacks(container, item_stacks)
    container.minable_flag = false
    insert_explosives(container)
end

-- ===== 转运（zhuanyun）开箱保底 =====
-- 语义：每次开箱=一次抽奖；箱内没有史诗/传说→手气+1；手气≥阈值→本次开箱强制随机一件为史诗/传说（各半）；
--       开出史诗/传说（自然或保底）→手气清零。阈值随转运品质逐档 {3,3,2,2,2}（TianfuQuality.zhuanyun_threshold）。
-- 仅在 quality mod 启用时结算/强制品质（无 quality mod 不产生品质，与 cool_with_quality 回落语义一致）。
-- 返回 nil（未学转运 / 非玩家 / 无 quality mod）或 threshold, force（force=本次开箱保底兑现）。
local function zhuanyun_begin(player)
    if not player or not script.active_mods['quality'] then
        return nil
    end
    local this = WPT.get()
    local learned = this.skill and this.skill[player.name]
    local q_idx = learned and learned.zhuanyun
    if not q_idx then
        return nil
    end
    if not this.zhuanyun_pity then
        this.zhuanyun_pity = {}
    end
    local threshold = TianfuQuality.zhuanyun_threshold[q_idx]
    local streak = this.zhuanyun_pity[player.index] or 0
    return threshold, streak >= threshold
end

-- 开箱后结算：开出史诗/传说（自然或保底）→手气清零；否则手气+1
local function zhuanyun_settle(player, got_high)
    local this = WPT.get()
    local streak = this.zhuanyun_pity[player.index] or 0
    this.zhuanyun_pity[player.index] = got_high and 0 or (streak + 1)
end

local function natural_quality()
    local roll = math.random()
    if roll <= 0.01 then
        return 'legendary', true
    elseif roll <= 0.01 + 0.03 then
        return 'epic', true
    elseif roll <= 0.01 + 0.03 + 0.05 then
        return 'rare'
    elseif roll <= 0.01 + 0.03 + 0.05 + 0.10 then
        return 'uncommon'
    end
end

local function open_reward_chest(surface, position, chest, magic, player, roll_quality)
    local container, item_stacks = open_magic_container(surface, position, chest, magic * 48 + abs(position.y) * 1.75)
    local threshold, force = zhuanyun_begin(player)
    local force_index
    if force then
        force_index = math.random(1, #item_stacks)
    end
    local got_high = false

    for idx, item_stack in pairs(item_stacks) do
        local quality, is_high
        if idx == force_index then
            quality = math.random(1, 2) == 1 and 'epic' or 'legendary'
            is_high = true
        elseif roll_quality then
            quality, is_high = natural_quality()
        end
        if quality then
            container.insert({name = item_stack.name, count = item_stack.count, quality = quality})
            if is_high then got_high = true end
        else
            container.insert(item_stack)
        end
    end
    if threshold then
        zhuanyun_settle(player, got_high)
    end
    insert_explosives(container)
    return container
end

function Public.cool(surface, position, chest, magic, player)
    return open_reward_chest(surface, position, chest, magic, player, false)
end

function Public.cool_with_quality(surface, position, chest, magic, player)
    if not script.active_mods['quality'] then
        return Public.cool(surface, position, chest, magic+100, player)
    end
    return open_reward_chest(surface, position, chest, magic, player, true)
end

return Public
