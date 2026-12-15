-- 天赋命中效果。只绑定依赖与原模块的 Token 编号，不在这里注册回调或持有存档。
local Effects = {}
local color = {r = 1, g = 0.5, b = 0}
local ailunisi = {1.5, 2, 2.5, 3, 3.5}

local function hit(target, player, amount, kind)
    local position = target.position
    player.create_local_flying_text({
        text = tostring(math.floor(amount)),
        position = {x = position.x, y = position.y - 1.5},
        color = color,
        time_to_live = 60,
        speed = 1.5
    })
    target.damage(amount, 'player', kind, player.character)
end

-- 圣光重击保留小数。触发库先向下取整。飘字两者都只显示整数。
function Effects.direct(WPT, round_down)
    return function(target, player, amount, kind)
        if type(amount) ~= 'number' or amount <= 0 then return false end
        local damage = amount * (WPT.get().damage_multiplier or 1)
        if round_down then damage = math.floor(damage) end
        hit(target, player, damage, kind or 'explosion')
        return true
    end
end

-- 周期库先取整再算艾露尼斯。伤害可触发事件，回响必须在伤害之后重读启用位和鱼数。
function Effects.periodic(WPT, quality, Task, echo_token, coefficients)
    return function(target, player, amount, kind, _, echo)
        if type(amount) ~= 'number' or amount <= 0 then return false end
        local main = WPT.get()
        local damage = math.floor(amount * (main.damage_multiplier or 1))
        local enabled = main.tianfu_enabled[player.index]
        if enabled and enabled.ailunisi == true then
            local q = quality.idx(player, 'ailunisi') or 1
            if player.get_item_count('raw-fish') >= 3 then
                player.remove_item({name = 'raw-fish', count = 3})
                damage = damage * ailunisi[q]
            end
        end
        kind = kind or 'explosion'
        hit(target, player, damage, kind)
        if not echo then
            enabled = main.tianfu_enabled[player.index]
            if enabled and enabled.huixiang == true then
                local q = quality.idx(player, 'huixiang') or 1
                if player.get_item_count('raw-fish') >= 2 then
                    player.remove_item({name = 'raw-fish', count = 2})
                    Task.set_timeout_in_ticks(60, echo_token, {
                        target = target,
                        player = player,
                        damage = damage * 0.3 * coefficients[q],
                        damage_type = kind
                    })
                end
            end
        end
        return true
    end
end

local function chain_kill(chain, surface, position, amount, friendly, player, depth)
    local main = chain.WPT.get()
    local enabled = main.tianfu_enabled[player.index]
    if enabled and enabled.liansuofanying == true then
        local q = (main.skill[player.name] or {}).liansuofanying or 1
        chain.Task.set_timeout_in_ticks(10, chain.token, {
            surface = surface,
            position = position,
            damage = amount * 0.5 * chain.coefficients[q],
            no_friendly = friendly,
            player = player,
            depth = depth + 1
        })
    end
end

-- 周期溅射先验角色。仅触发库传入连锁配置，持有者在整轮前读取，启用位在每次击杀后读取。
function Effects.splash(cache, goal, deal_damage, chain)
    return function(surface, position, damage, radius, no_friendly, player, _, chain_depth)
        if not chain and (not player or not player.character or not player.character.valid) then
            return
        end
        -- 保留原实现对失效 surface 的首次访问时机。
        local _ = surface.create_entity
        local chain_enabled
        local depth = chain_depth or 1
        if chain then
            local state = chain.TPT.get()
            local owners = state.skill_owners and state.skill_owners.liansuofanying
            chain_enabled = owners and owners[player.index]
        end
        for _, entity in pairs(cache.find_entities_cached(surface, {
            position = position,
            radius = radius,
            type = goal,
            limit = 15
        })) do
            if entity.valid and entity.health and damage > 0 then
                local target_position = entity.position
                local distance = (target_position.x - position.x) ^ 2 + (target_position.y - position.y) ^ 2
                local modifier = 1 - distance / radius / radius
                if not no_friendly or entity.force.name ~= 'player' then
                    local amount = damage * modifier
                    deal_damage(entity, player, amount, 'explosion')
                    if chain_enabled and depth < 2 and (not entity.valid or (entity.health and entity.health <= 0)) then
                        chain_kill(chain, surface, target_position, amount, no_friendly, player, depth)
                    end
                end
            end
        end
    end
end

function Effects.insert_item(functions, player, name, count, quality)
    local recipient = functions.talent_item_recipient(player, name, count)
    if not recipient then return 0 end
    local stack = {name = name, count = count, quality = quality}
    if not recipient.can_insert(stack) then return 0 end
    return recipient.insert(stack)
end

local function health(entity)
    return entity and entity.valid and entity.health or 0
end

local function lower_health(a, b)
    return health(a) < health(b)
end

-- 同血量的次序由引擎排序决定，继续排原表。读数只在本次排序有效。
function Effects.sort_lowest_health(enemies)
    if #enemies < 2 then return end
    if #enemies <= 3 then
        table.sort(enemies, lower_health)
        return
    end
    local values = {}
    for i = 1, #enemies do
        local entity = enemies[i]
        values[entity] = health(entity)
    end
    table.sort(enemies, function(a, b) return values[a] < values[b] end)
end
-- 排序原地改变查询结果。沿用 table.sort 的比较和同距次序，不能改成只取前几个。
-- 排序中没有技能回调。仅在这一次排序内共享原点与距离，少量目标免建索引。
local function squared_distance(pos, origin)
    return (pos.x - origin.x) ^ 2 + (pos.y - origin.y) ^ 2
end

function Effects.sort_nearest(enemies, player)
    if #enemies < 2 then return end
    local origin
    local distances = #enemies > 3 and {}
    local function distance(entity)
        if not entity or not entity.valid then return math.huge end
        local pos = entity.position
        origin = origin or player.physical_position
        local d = squared_distance(pos, origin)
        if distances then distances[entity] = d end
        return d
    end
    table.sort(enemies, function(a, b)
        if distances then
            return (distances[a] or distance(a)) < (distances[b] or distance(b))
        end
        return distance(a) < distance(b)
    end)
end
-- 只用于一次性结果、且调用者只需第一名。最小值同距时保留旧排序的选择。
function Effects.nearest(enemies, player)
    local count = #enemies
    if count <= 1 then return enemies[1] end
    if count <= 3 then
        Effects.sort_nearest(enemies, player)
        return enemies[1]
    end
    local origin, best
    local distances, best_distance, tied = {}, math.huge, false
    for i = 1, count do
        local entity = enemies[i]
        local d = math.huge
        if entity.valid then
            local pos = entity.position
            origin = origin or player.physical_position
            d = squared_distance(pos, origin)
        end
        distances[entity] = d
        if d < best_distance then
            best, best_distance, tied = entity, d, false
        elseif d == best_distance then
            tied = true
        end
    end
    if tied or not best then
        -- Same input order, distances and strict comparator as the legacy sort.
        table.sort(enemies, function(a, b) return distances[a] < distances[b] end)
        return enemies[1]
    end
    return best
end
-- 空区只做存在性检查，非空时仍完整取回，保留引擎返回的次序。
-- filter 仅供本次查询使用，不能把计数上限带进 find。
function Effects.find_if_any(surface, filter)
    filter.limit = 1
    if surface.count_entities_filtered(filter) == 0 then return end
    filter.limit = nil
    return surface.find_entities_filtered(filter)
end

-- 召唤预算和被动抽取共用原顺序。价格相同的两类在抽取排序中不可对调。
Effects.biter_costs = {
    ['behemoth-biter'] = 128,
    ['behemoth-spitter'] = 128,
    ['big-biter'] = 64,
    ['big-spitter'] = 64,
    ['medium-biter'] = 16,
    ['medium-spitter'] = 16,
    ['small-biter'] = 4,
    ['small-spitter'] = 4
}

function Effects.pet_label(player, entity, color)
    local name = player.name
    local surface = player.physical_surface
    if not color then
        local tint = player.color
        color = {
            r = tint.r * 0.6 + 0.25,
            g = tint.g * 0.6 + 0.25,
            b = tint.b * 0.6 + 0.25,
            a = 1
        }
    end
    rendering.draw_text {
        text = {'amap.pet_label', name},
        surface = surface,
        target = entity,
        target_offset = {0, -2.6},
        color = color,
        scale = 1.05,
        font = 'default-large-semibold',
        alignment = 'center',
        scale_with_zoom = false
    }
end
-- 共用击退方向。目标与施法者重合时保持原地。
function Effects.push_destination(origin, position, distance)
    local dx, dy = position.x - origin.x, position.y - origin.y
    local length = math.sqrt(dx^2 + dy^2)
    if length > 0 then dx, dy = dx / length, dy / length end
    return {x = position.x + dx * distance, y = position.y + dy * distance}, dx, dy
end

function Effects.water_charges(state, index)
    local charges = state.shui_hu_fu_charge
    if not charges then
        charges = {}
        state.shui_hu_fu_charge = charges
    end
    if not charges[index] then charges[index] = 0 end
    return charges
end

-- 仅用于回蓝有硬上限的技能。命中后结算时可显式传入施法前的上限。
function Effects.restore_mana(stats, amount, limit)
    stats.mana = math.min(stats.mana + amount, limit or stats.mana_max)
end

-- 保护与角色绑定。同一角色只留最晚到期的记录，旧任务不能解除新保护。
function Effects.protect(state, task, token, player, ticks)
    local index, character = player.index, player.character
    local active = state.talent_protection
    if not active then
        active = {}
        state.talent_protection = active
    end
    character.destructible = false
    local expires = game.tick + ticks
    local current = active[index]
    if current and current.character == character and current.expires >= expires then return end
    local entry = {owner = player, index = index, character = character, expires = expires}
    active[index] = entry
    task.set_timeout_in_ticks(ticks, token, entry)
end

function Effects.expire_protection(state, data)
    local active = state.talent_protection
    -- 老存档的任务直接保存 LuaPlayer。只在普通载荷表中读取 owner。
    if type(data) == 'table' and rawget(data, 'owner') then
        if not active or active[data.index] ~= data then return end
        active[data.index] = nil
        local player = data.owner
        if player.valid and data.character.valid and player.character == data.character then
            data.character.destructible = true
        end
    elseif data and data.valid and not (active and active[data.index]) then
        local character = data.character
        if character and character.valid then character.destructible = true end
    end
end

-- Recovery after a base teleport or a summon. Other worlds keep their own
-- relocation rules; the queried surface is the one used for teleport.
function Effects.unstuck_nauvis(index)
    local player = game.get_player(index)
    local surface = player.physical_surface
    if player.physical_surface.name ~= 'nauvis' then return end
    local position = surface.find_non_colliding_position('character', player.physical_position, 32, 0.5)
    if not position then return end
    player.teleport(position, surface)
end

-- Periodic and triggered treasure use one chest handoff. Callers keep
-- their own luck roll, cooldown, quality input and success message.
function Effects.award_steel_treasure(Loot, Alert, player, magic)
    Loot.cool_with_quality(player.physical_surface, player.physical_surface
        .find_non_colliding_position('steel-chest', player.physical_position, 20, 1, true) or
        player.physical_position, 'steel-chest', magic, player)
    Alert.alert_player(player, 5, {'amap.whatopen'})
end

-- A summoned unit is owned by its cast batch before its visible label is drawn.
-- Non-unit summons still get a label and expiry, but never join a unit group.
function Effects.enrol_summon(player, unit, batch, group)
    batch[#batch + 1] = unit
    Effects.pet_label(player, unit)
    if unit and unit.valid and (unit.type == 'unit' or unit.type == 'spider-unit') then
        group.add_member(unit)
    end
end

function Effects.retire_summons(batch)
    for _, unit in pairs(batch) do
        if unit and unit.valid then unit.destroy() end
    end
end

-- Cone geometry belongs here, not the cache/native candidate acquisition.
-- Keep the legacy diagonal factors and arithmetic order at the 80-degree boundary.
local facing_directions = {
    [defines.direction.north] = {x = 0, y = -1},
    [defines.direction.northeast] = {x = 0.707, y = -0.707},
    [defines.direction.east] = {x = 1, y = 0},
    [defines.direction.southeast] = {x = 0.707, y = 0.707},
    [defines.direction.south] = {x = 0, y = 1},
    [defines.direction.southwest] = {x = -0.707, y = 0.707},
    [defines.direction.west] = {x = -1, y = 0},
    [defines.direction.northwest] = {x = -0.707, y = -0.707}
}
local facing_north = facing_directions[defines.direction.north]
local facing_threshold = math.cos(math.rad(80))

function Effects.select_facing_targets(candidates, origin, direction)
    local facing = facing_directions[direction] or facing_north
    local selected = {}
    for _, target in pairs(candidates) do
        if target.valid then
            local dx = target.position.x - origin.x
            local dy = target.position.y - origin.y
            local distance = math.sqrt(dx^2 + dy^2)
            if distance == 0 or (distance > 0 and
                facing.x * (dx / distance) + facing.y * (dy / distance) >= facing_threshold) then
                selected[#selected + 1] = target
            end
        end
    end
    return selected
end

-- 两条激光技能共用齐射机制，数量、目标白名单和旧 Token 仍由各入口负责。
function Effects.schedule_laser_volley(task, token, player, count)
    for i = 1, count do
        task.set_timeout_in_ticks(i * 15, token, player)
    end
end

function Effects.fire_laser_volley(cache, player, goal)
    local shots = 5
    local entities = cache.find_entities_cached(player.physical_surface, {
        position = player.physical_position,
        type = goal,
        radius = 16,
        force = game.forces.enemy,
        limit = shots
    })
    for i = 1, shots do
        if #entities ~= 0 and i <= #entities then
            player.physical_surface.create_entity({
                name = 'laser',
                position = player.physical_position,
                force = 'player',
                source = player.character,
                target = entities[i],
                speed = 1,
                player = player
            })
        end
    end
end

-- Do not cache the origin surface: emitting to one recipient can change
-- what the next recipient sees. Only once-talents test the viewed surface.
function Effects.flying_text_nearby(player, text, viewed_surface)
    for _, target_player in pairs(game.connected_players) do
        local origin_surface
        if viewed_surface then
            origin_surface = player.surface
        else
            origin_surface = player.physical_surface
        end
        if origin_surface == target_player.surface then
            target_player.create_local_flying_text{
                text = text,
                color = player.color,
                position = player.physical_position,
                speed = 0.8
            }
        end
    end
end

function Effects.talent_notice(WPT, player, text, viewed_surface)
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
    Effects.flying_text_nearby(player, text, viewed_surface)
end

return Effects
