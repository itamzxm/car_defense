-- 顺序决定旧档的法术槽索引。每项独立构造，禁用项也保留在原位。
local Data = {}

local function belt(name, level, mana_cost)
    return {
        name = {'entity-name.' .. name}, entityName = name, level = level,
        type = 'item', mana_cost = mana_cost, tick = 300, enabled = true, sprite = 'recipe/' .. name
    }
end

local function summon(name, level, mana_cost, tick, enabled)
    return {
        name = {'entity-name.' .. name}, entityName = name, level = level, biter = true,
        type = 'entity', mana_cost = mana_cost, tick = tick, enabled = enabled, sprite = 'entity/' .. name
    }
end

local function projectile(name, amount, level, mana_cost, tick, force, range)
    return {
        name = {'item-name.' .. name}, entityName = name, range = range, target = true,
        amount = amount, damage = true, force = force, level = level, type = 'item',
        mana_cost = mana_cost, tick = tick, enabled = true, sprite = 'recipe/' .. name
    }
end

local function magic(name, level, mana_cost, sprite, options)
    return {
        name = {'spells.' .. name}, itam_code = true, entityName = name,
        insert = options and options.insert, target = not (options and options.untargeted),
        force = 'player', level = level, type = 'special', mana_cost = mana_cost,
        tick = options and options.tick or 100, enabled = not (options and options.disabled), sprite = sprite
    }
end

Data.spells = {
    belt('express-transport-belt', 45, 150),
    belt('express-underground-belt', 40, 200),
    {
        name = {'entity-name.big-sand-rock'}, entityName = 'big-sand-rock', level = 60, type = 'entity',
        mana_cost = 100, tick = 350, enabled = false, sprite = 'entity/big-sand-rock'
    },
    summon('small-biter', 10, 45, 200, false),
    summon('small-spitter', 10, 45, 200, false),
    summon('medium-biter', 35, 75, 300, false),
    summon('medium-spitter', 35, 75, 300, false),
    summon('big-biter', 50, 120, 300, false),
    summon('big-spitter', 50, 120, 300, false),
    summon('behemoth-biter', 80, 200, 300, false),
    summon('behemoth-spitter', 80, 200, 300, false),
    summon('small-worm-turret', 35, 200, 300, true),
    summon('medium-worm-turret', 50, 300, 300, true),
    summon('big-worm-turret', 80, 450, 300, true),
    summon('behemoth-worm-turret', 120, 700, 300, true),
    summon('biter-spawner', 90, 500, 1420, true),
    summon('spitter-spawner', 90, 500, 1420, true),
    projectile('slowdown-capsule', 1, 25, 175, 150, 'player'),
    projectile('grenade', 1, 10, 50, 50, 'player'),
    projectile('cluster-grenade', 2, 30, 250, 200, 'player'),
    {
        name = {'spells.repair_aoe'}, entityName = 'repair_aoe', target = true, amount = 1, range = 50,
        damage = false, force = 'player', level = 45, type = 'special', mana_cost = 150, tick = 100,
        enabled = true, sprite = 'recipe/repair-pack'
    },
    {
        name = {'spells.raw_fish'}, entityName = 'raw-fish', target = false, amount = 4, capsule = true,
        damage = false, range = 30, force = 'player', level = 10, type = 'special', mana_cost = 100,
        tick = 320, enabled = true, sprite = 'item/raw-fish'
    },
    {
        name = {'spells.warp'}, entityName = 'warp-gate', target = true, force = 'player', level = 45,
        type = 'special', mana_cost = 400, tick = 2000, enabled = true,
        sprite = 'virtual-signal/signal-W'
    },
    magic('wudi_turret', 35, 200, 'recipe/gun-turret', {insert = 'firearm-magazine'}),
    magic('biter_special_forces', 50, 250, 'item/submachine-gun'),
    magic('jgq', 15, 100, 'virtual-signal/signal-B'),
    magic('ufo', 100, 750, 'virtual-signal/signal-C'),
    magic('lightning_chain', 30, 200, 'virtual-signal/signal-L'),
    magic('jx', 30, 350, 'item/exoskeleton-equipment'),
    magic('lyly', 35, 75, 'item/flamethrower-ammo', {disabled = true}),
    magic('ssz', 30, 200, 'recipe/stone-wall'),
    {
        name = {'spells.distractor'}, entityName = 'distractor-capsule', target = true, amount = 1,
        damage = false, range = 30, force = 'player', level = 25, type = 'special', mana_cost = 125,
        tick = 320, enabled = true, sprite = 'recipe/distractor-capsule'
    },
    projectile('atomic-bomb', 1, 120, 1000, 1500, 'enemy', 64),
    magic('ch', 60, 800, 'entity/biter-spawner'),
    magic('huo_dun', 40, 250, 'item/flamethrower-ammo'),
    magic('advanced_fishing', 20, 80, 'item/raw-fish', {tick = 320, untargeted = true}),
    magic('shui_long_dan', 50, 300, 'item/offshore-pump'),
    magic('huanxing_huoshan_penfa', 70, 500, 'entity/small-demolisher-fissure'),
    magic('leizhenyu', 60, 350, 'entity/lightning'),
    magic('diankuang', 90, 600, 'virtual-signal/signal-Z'),
}

local function continuous_upgrade()
    return {max_range = 36, tick_speed = 1, need_times = 50, bonus = 1, base = 1}
end

Data.itam_spell = {
    ['wudi_turret'] = {max_range = 36, tick_speed = 1, need_list = {1, 200, 1000}, upgrade_list = {'firearm-magazine', 'piercing-rounds-magazine', 'uranium-rounds-magazine'}},
    ['biter_special_forces'] = {max_range = 36, tick_speed = 1, need_list = {1, 300, 500, 1000}, upgrade_list = {'1', '2', '3', '4'}},
    ['ch'] = continuous_upgrade(),
    ['ssz'] = continuous_upgrade(),
    ['jx'] = continuous_upgrade(),
    ['lyly'] = continuous_upgrade(),
    ['jgq'] = continuous_upgrade(),
    ['ufo'] = continuous_upgrade(),
    ['lightning_chain'] = continuous_upgrade(),
    ['leizhenyu'] = continuous_upgrade(),
    ['huo_dun'] = continuous_upgrade(),
    ['shui_long_dan'] = continuous_upgrade(),
    ['advanced_fishing'] = continuous_upgrade(),
    ['yjjn'] = continuous_upgrade(),
    ['huanxing_huoshan_penfa'] = continuous_upgrade(),
    ['diankuang'] = continuous_upgrade(),
}

Data.projectile_types = {
    ['distractor-capsule'] = {name = 'distractor-capsule', count = 1, max_range = 36, tick_speed = 1},
    ['grenade'] = {name = 'grenade', count = 1, max_range = 36, tick_speed = 1},
    ['cluster-grenade'] = {name = 'cluster-grenade', count = 1, max_range = 36, tick_speed = 1},
    ['slowdown-capsule'] = {name = 'slowdown-capsule', count = 1, max_range = 36, tick_speed = 1},
    ['atomic-bomb'] = {name = 'atomic-bomb', count = 1, max_range = 36, tick_speed = 1},
    ['warp-gate'] = {name = 'warp-gate', count = 1, max_range = 36, tick_speed = 1},
}

return Data
