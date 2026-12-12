local BiterRolls = require 'modules.wave_defense.biter_rolls'
local threat_values = require 'modules.wave_defense.threat_values'
local WD = require 'modules.wave_defense.table'
local diff = require 'maps.amap.diff'
local WPT = require 'maps.amap.table'
local World = require 'maps.amap.world.framework'
local math_floor = math.floor
local math_round = math.round

local Progression = {}

-- 换波只剔除失效实体。非空时沿用原威胁值，不提前结算超时或重算。
local function prune_inactive()
    local active_biters = WD.get('active_biters')
    local count = 0
    for id, biter in pairs(active_biters) do
        local entity = biter.entity
        if entity and entity.valid then
            count = count + 1
        else
            active_biters[id] = nil
        end
    end
    if count == 0 then WD.set('active_biter_threat', 0) end
    WD.set('active_biter_count', count)
end

local function recount(check_timeout)
    local active_biters = WD.get('active_biters')
    local max_biter_age = WD.get('max_biter_age')
    local count, threat, loss = 0, 0, 0
    local destroyed, stomper, strafer = false, 0, 0
    for id, biter in pairs(active_biters) do
        local entity = biter.entity
        if not (entity and entity.valid) then
            active_biters[id] = nil
        elseif not check_timeout or biter.spawn_tick + max_biter_age >= game.tick then
            local name = entity.name
            threat = threat + threat_values[name]
            if check_timeout then
                local category = WD.get_biter_category(name)
                if category == 'stomper' then stomper = stomper + 1 end
                if category == 'strafer' then strafer = strafer + 1 end
            end
            count = count + 1
        else
            local name = entity.name
            loss = loss + threat_values[name]
            if entity.force.index == 2 then
                WD.dec_type_counter(name)
                active_biters[id] = nil
                entity.destroy()
                destroyed = true
            end
            active_biters[id] = nil
        end
    end

    if loss > 0 then
        WD.set('active_biter_threat', math.max(0, WD.get('active_biter_threat') - loss))
    end
    local total = count == 0 and 0 or math_round(threat, 2)
    WD.set('active_biter_threat', total)
    WD.set('active_biter_count', count)
    return destroyed, total, count, stomper, strafer
end

function Progression.reconcile(tick)
    local destroyed, threat, count, stomper, strafer
    if tick % 3600 == 0 then
        destroyed, threat, count, stomper, strafer = recount(true)
    end
    -- 销毁可能改变已数过的单位。只有稳定遍历才复用计数，限流仍由 WD 统一裁决。
    if destroyed then
        WD.reconcile_pentapod_counts()
    else
        WD.reconcile_pentapod_counts(stomper, strafer)
    end

    if tick % 7200 == 0 then
        -- 同刻刚完成超时结算。仅销毁实体可能联动已访问的成员，需二次核实。
        if destroyed then
            recount(false)
        else
            WD.set('active_biter_threat', threat)
            WD.set('active_biter_count', count)
        end
    end
end

function Progression.evolve()
    local wave_number = WD.get('wave_number')
    local evolution_factor = wave_number * 0.001
    local enemy = game.forces.enemy
    local map = diff.get()
    if map and World.get_field(map.world, 'use_native_evolution') then
        return
    end

    if evolution_factor > 1 then
        evolution_factor = 1
    end
    local surface_index = WD.get('surface_index')
    if enemy.get_evolution_factor(surface_index) == 1 and evolution_factor == 1 then
        return
    end
    enemy.set_evolution_factor(evolution_factor, surface_index)
end

local function apply_wave_hooks(this, wave_number)
    local boss_fn = World.get_field(this.world_number, 'spawn_boss')
    if boss_fn and wave_number > 0 then
        local boss_interval = World.get_field(this.world_number, 'boss_interval') or 100
        if wave_number % boss_interval == 0 then
            local ok, err = pcall(boss_fn, wave_number)
            if not ok then
                log('[world' .. tostring(this.world_number) .. '] spawn_boss 错误: ' .. tostring(err))
                game.print('[world' .. tostring(this.world_number) .. '] spawn_boss 错误: ' .. tostring(err))
            end
        end
    end

    local unlock_fn = World.get_field(this.world_number, 'unlock_progressive_techs')
    if unlock_fn and wave_number > 0 then
        unlock_fn(wave_number)
    end
end

function Progression.advance()
    local wave_number = WD.get('wave_number')
    local this = WPT.get()
    wave_number = WD.set('wave_number', wave_number + 1)
    apply_wave_hooks(this, wave_number)
    BiterRolls.wave_defense_set_unit_raffle(wave_number)

    -- 乘法顺序会影响最终下取整。
    local threat_gain = wave_number * WD.get('threat_gain_multiplier')
    threat_gain = threat_gain * 0.8
    if this.world_number == 10 then
        local arty_num = this.baolei_count
        if arty_num < 3 then
            local reduction = (3 - arty_num) * 0.15
            threat_gain = threat_gain * (1 - reduction)
        elseif arty_num > 6 then
            local increase = (arty_num - 6) * 0.15
            threat_gain = threat_gain * (1 + increase)
        end
    end

    prune_inactive()
    if wave_number > 1000 then
        threat_gain = threat_gain * (wave_number * 0.001)
    end

    local death_rattle_overflow = this.death_rattle_overflow
    if death_rattle_overflow and death_rattle_overflow > 0 then
        threat_gain = threat_gain * (1 + 0.04 * death_rattle_overflow)
        this.death_rattle_overflow = 0
    end

    local threat = WD.get('threat')
    WD.set('threat', threat + math_floor(threat_gain))
    local wave_enforced = WD.get('wave_enforced')
    local next_wave = WD.get('next_wave')
    local wave_interval = WD.get('wave_interval')
    if not wave_enforced then
        WD.set('last_wave', next_wave)
        WD.set('next_wave', game.tick + wave_interval)
    end
end

return Progression
