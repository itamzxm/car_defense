-- 爆裂弹头：rpg_t.explosive_bullets 解锁后，枪械命中敌方实体 1/4 概率触发 3 格溅射爆炸。
-- 加载位置：经 rpg/core.lua 聚合（Public.explosive_bullet）；调用点在 rpg/main.lua 的伤害链。
-- 机制：伤害＝本次命中 final_damage_amount 的 3~4 倍，按离爆心距离线性衰减（1-dist/radius），
--   1/3 概率配爆炸特效；只对敌对 force 目标触发。
-- 危险面：无事件注册、无 storage——纯函数件，只吃 main.lua 的 tick 冷却（add_bullet）。

local Public = require 'modules.rpg.table'
local radius = 3
local floor = math.floor
local sqrt = math.sqrt

local function splash_damage(surface, position, final_damage_amount)
    local create = surface.create_entity
    local damage = math.random(floor(final_damage_amount * 3), floor(final_damage_amount * 4))
    
    -- 使用圆形区域搜索，比矩形搜索更高效
    for _, e in pairs(surface.find_entities_filtered({
        position = position,
        radius = radius
    })) do
        if e.valid and e.health and damage > 0 then
            local distance_from_center = sqrt((e.position.x - position.x) ^ 2 + (e.position.y - position.y) ^ 2)
            local damage_distance_modifier = 1 - distance_from_center / radius
            
            if math.random(1, 3) == 1 then
                create({name = 'explosion', position = e.position})
            end
            e.damage(damage * damage_distance_modifier, 'explosion')
        end
    end
end

function Public.explosive_bullets(event)

    if math.random(1, 4) ~= 1 then
        return false
    end
    local cause = event.cause
    local player = event.cause
    if not player or not player.valid then
        return
    end

    local p = event.cause.player
    if not p or not p.valid then
        return
    end

    local rpg_player = Public.get_value_from_player(p.index)
    if not rpg_player.explosive_bullets then
        return
    end
    if player.shooting_state.state == defines.shooting.not_shooting then
        return
    end

    local weapon = player.get_inventory(defines.inventory.character_guns)[player.selected_gun_index]
    local ammo = player.get_inventory(defines.inventory.character_ammo)[player.selected_gun_index]
    if not weapon.valid_for_read or not ammo.valid_for_read then
        return
    end
    if ammo.name ~= 'firearm-magazine' and ammo.name ~= 'piercing-rounds-magazine' and ammo.name ~= 'uranium-rounds-magazine' then
        return
    end
    local entity = event.entity
    if not entity or not entity.valid then
        return
    end

    local surface = player.surface
    local create = surface.create_entity

    if entity.force.index ~= player.force.index then
        create({name = 'explosion', position = entity.position})
        splash_damage(surface, entity.position, event.final_damage_amount)
    end
end
