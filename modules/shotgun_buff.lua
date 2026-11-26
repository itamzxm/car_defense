-- 霰弹枪增益：物理弹药研究完成时，把霰弹弹伤害增量的收益放大 4 倍（gain_multiplier）。
-- 加载位置：maps/amap/main.lua require。
-- 机制：on_init 把霰弹基础伤害 modifier 直接抬到 1 并建基线表；此后每次 physical-projectile-damage 研究，
--   按"本次研究实际增量 ×(multiplier-1)"追加到当前值，基线表滚动更新为研究后的当前值。
-- 危险面：storage.shotgun_shell_damage_modifier_old 在 on_init 直建（非 Global.register 管道），本文件自产自销。

local Event = require 'utils.event'
local gain_multiplier = 4

local function on_research_finished(event)
    local research = event.research
    local force_name = research.force.name

    if not storage.shotgun_shell_damage_modifier_old[force_name] then
        storage.shotgun_shell_damage_modifier_old[force_name] = game.forces[force_name].get_ammo_damage_modifier('shotgun-shell') - 0.1
    end

    if string.sub(research.name, 0, 26) == 'physical-projectile-damage' then
        local current_damage = game.forces[force_name].get_ammo_damage_modifier('shotgun-shell')
        local vanilla_gain = current_damage - storage.shotgun_shell_damage_modifier_old[force_name]
        local additional_gain = vanilla_gain * (gain_multiplier - 1)
        game.forces[force_name].set_ammo_damage_modifier('shotgun-shell', current_damage + additional_gain)
    end

    storage.shotgun_shell_damage_modifier_old[force_name] = game.forces[force_name].get_ammo_damage_modifier('shotgun-shell')
end

local function on_init()
    game.forces.player.set_ammo_damage_modifier('shotgun-shell', 1)
    storage.shotgun_shell_damage_modifier_old = {}
end

Event.on_init(on_init)
Event.add(defines.events.on_research_finished, on_research_finished)
