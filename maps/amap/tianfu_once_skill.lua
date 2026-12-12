local Token = require 'utils.token'
local Task = require 'utils.task'
local Loot = require 'maps.amap.loot'
local Alert = require 'utils.alert'
local rpgtable = require 'modules.rpg.table'
local TPT = require 'maps.amap.tianfu_table'
local WPT = require 'maps.amap.table'
local TianfuQuality = require 'maps.amap.tianfu_quality'  -- 天赋品质系统 helper（方案 D）

local Public = {}

local COEFF_LOW, COEFF_REG = TianfuQuality.low, TianfuQuality.regular
local GRADES = TianfuQuality.grades
-- 成品类天赋：物品品质名（q_idx 1..5 → normal..legendary），用于 player.insert 的 quality 字段
local QUALITY_NAMES = TianfuQuality.item_names

-- 辅助函数
local function new_print(player, text, q_idx)
    local this = WPT.get()
    local tick = game.tick
    local player_index = player.index

    if not this.print_cooldown then
        this.print_cooldown = {}
    end

    if this.print_cooldown[player_index] and tick - this.print_cooldown[player_index] < 30 then
        return
    end

    this.print_cooldown[player_index] = tick

    for _, target_player in pairs(game.connected_players) do
        if player.surface == target_player.surface then
            target_player.create_local_flying_text{
                text = text,
                color = player.color,
                position = player.physical_position,
                speed = 0.8
            }
        end
    end
end

-- 一次性技能函数定义
-- 帝国战歌（指挥部光环档1，T3-B1 补注册：取消注释并进抽取池）
local function dgzg(player, q_idx)
    local k = 'bullet'
    local e = game.forces.player
    local e_old = e.get_ammo_damage_modifier(k)
    e.set_ammo_damage_modifier(k, 0.1 + e_old)
    new_print(player, {'tianfu.dgzg_over'})
    return true
end

local function hc(player, q_idx)
    local index = player.index
    local main_table = WPT.get()
    if not main_table.qcdj[index] then
        main_table.qcdj[index] = 1
    end
    main_table.qcdj[index] = main_table.qcdj[index] + TianfuQuality.qround(5 * COEFF_LOW[q_idx or 1])
    new_print(player, {'tianfu.hc_over'})
    return true
end

local function rich_son(player, q_idx)
    player.insert({
        name = 'coin',
        count = math.floor(7000 * COEFF_REG[q_idx or 1])
    })
    new_print(player, {'tianfu.rich_son_over'})
    return true
end

local function shit_luck(player, q_idx)
    -- 随机决定抽奖次数（品质越高次数越多）
    local draw_count = GRADES.shit_luck[q_idx or 1]
    
    for i = 1, draw_count do
        local luck = math.floor(math.random(1, 150))
        new_print(player, {'amap.lucknb', luck})
        local magic = luck * 5 + 100
        local position = player.physical_surface.find_non_colliding_position("steel-chest", player.physical_position, 20, 1, true) or player.physical_position
        
        -- 50%概率升级为品质宝箱
        if math.random() <= 0.5 then
            -- 使用品质开箱函数
            Loot.cool_with_quality(
                player.physical_surface, 
                position, 
                'steel-chest',
                magic, player
            )
        else
            -- 使用普通开箱函数
            Loot.cool(player.physical_surface, position, 'steel-chest', magic, player)
        end
    end

    local msg = {'amap.whatopen'}
    Alert.alert_player(player, 5, msg)
    new_print(player, {'tianfu.shit_luck_over'})
    return true
end

local function tsxf(player, q_idx)
    local rpg_t = rpgtable.get('rpg_t')
    rpg_t[player.index].xp = rpg_t[player.index].xp + TianfuQuality.qround(4000 * COEFF_REG[q_idx or 1])
    return true
end

local function bulider(player, q_idx)
    local rpg_t = rpgtable.get('rpg_t')
    local c = q_idx or 1
    rpg_t[player.index].dexterity = rpg_t[player.index].dexterity + TianfuQuality.qround(15 * COEFF_REG[c])
    rpg_t[player.index].crafting_speed = rpg_t[player.index].crafting_speed + TianfuQuality.qround(1 * COEFF_LOW[c])
    -- 增加背包格子+10（低基础值，用 LOW 系数）
    if player.character and player.character.valid then
        player.character.character_inventory_slots_bonus = (player.character.character_inventory_slots_bonus or 0) + TianfuQuality.qround(10 * COEFF_LOW[c])
    end
    return true
end

local function chishang(player, q_idx)
    local amount = math.floor(3000 * COEFF_REG[q_idx or 1])
    for l, player1 in pairs(game.connected_players) do
        player1.insert({
            name = 'coin',
            count = amount
        })
        player1.print({'tianfu.chishang_over', player.name})
    end
    player.remove_item {
        name = 'coin',
        count = amount
    }

    return true
end

local function quanneng(player, q_idx)
    local rpg_t = rpgtable.get('rpg_t')
    local v = TianfuQuality.qround(15 * COEFF_REG[q_idx or 1])
    rpg_t[player.index].vitality = rpg_t[player.index].vitality + v
    rpg_t[player.index].magicka = rpg_t[player.index].magicka + v
    rpg_t[player.index].strength = rpg_t[player.index].strength + v
    rpg_t[player.index].dexterity = rpg_t[player.index].dexterity + v
    return true
end

-- 不经过周期补给，逐项直接发给学习者。背包不足时发放顺序会影响结果。
local function gift(message, items)
    return function(player, q_idx)
        local quality = QUALITY_NAMES[q_idx or 1]
        for _, item in ipairs(items) do
            player.insert({name = item.name, count = item.count, quality = quality})
        end
        new_print(player, {message})
        return true
    end
end

local mokuaizhuangjia = gift('tianfu.mokuaizhuangjia_over', {
    {name = 'modular-armor', count = 1},
    {name = 'construction-robot', count = 10},
    {name = 'personal-roboport-equipment', count = 1},
    {name = 'battery-equipment', count = 2},
    {name = 'solar-panel-equipment', count = 10}
})

local waixinglaike = gift('tianfu.waixinglaike_over', {
    {name = 'biolab', count = 1}
})

local jqrpu = gift('tianfu.jqrpu_over', {
    {name = 'roboport', count = 2},
    {name = 'storage-chest', count = 1},
    {name = 'construction-robot', count = 130}
})

local function rs(player, q_idx)
    local rpg_t = rpgtable.get('rpg_t')
    local rs_gain = TianfuQuality.qround(80 * COEFF_REG[q_idx or 1])
    rpg_t[player.index].vitality = rpg_t[player.index].vitality + rs_gain
    new_print(player, {'tianfu.rs_over', rs_gain})
    return true
end

local function xuetu(player, q_idx)
    local main_table = WPT.get()
    -- 手搓经验倍数+1.5（低基础值，用 LOW 系数）
    main_table.crafting_exp_multiplier[player.index] = main_table.crafting_exp_multiplier[player.index] + 1.5 * COEFF_LOW[q_idx or 1]
    new_print(player, {'tianfu.xuetu_over'})
    return true
end

-- 一次性技能表
-- 同一注册表同时提供抽选记录和按技能 ID 调用的入口。
Public.once_skills = {
    dgzg = {name = dgzg},
    hc = {name = hc},
    rich_son = {name = rich_son},
    shit_luck = {name = shit_luck},
    rs = {name = rs},
    tsxf = {name = tsxf},
    bulider = {name = bulider},
    chishang = {name = chishang},
    quanneng = {name = quanneng},
    mokuaizhuangjia = {name = mokuaizhuangjia},
    xuetu = {name = xuetu},
    waixinglaike = {name = waixinglaike},
    jqrpu = {name = jqrpu},
}
for id, entry in pairs(Public.once_skills) do
    Public[id] = entry.name
end

return Public