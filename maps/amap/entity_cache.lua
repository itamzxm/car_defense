-- RPG、天赋共用敌方快照。按地表和 10 格网格索引，原始采集半径仍为 35。
-- 缓存从不交给调用方，避免选目标时 table.remove 改掉下一次查询的结果。
local Public = {}
local Table = require 'maps.amap.table'
local SEARCH_RADIUS, LIFETIME, CELL = 35, 180, 10
local types = {'unit', 'turret', 'unit-spawner', 'combat-robot', 'spider-leg', 'spider-unit'}

local function cleanup_expired_cache()
    local cache = Table.get().entity_search_cache
    if not cache then return end
    local tick = game.tick
    for key, entry in pairs(cache) do
        if tick - entry.tick >= LIFETIME then cache[key] = nil end
    end
end

-- 原生注册位置和周期保持不变，读取时也校验年龄。
script.on_nth_tick(180, cleanup_expired_cache)

local function get_position(source)
    if type(source) == 'table' and source.x and source.y then return source end
    if type(source) == 'userdata' and source.valid then return source.position end
end

local function covers(entry, tick, pos, radius)
    -- 旧存档只保存了首个技能的窄范围结果，没有采集中心，首次读取重采。
    if not entry or not entry.x or tick - entry.tick >= LIFETIME then return false end
    local dx, dy = math.abs(pos.x - entry.x), math.abs(pos.y - entry.y)
    if dx == 0 and dy == 0 then return true end
    -- 中心移动后，只有当查询矩形完全在原采集圆内才复用。
    return (dx + radius)^2 + (dy + radius)^2 <= SEARCH_RADIUS^2
end

local function matches(list, value)
    if type(list) ~= 'table' then return list == value end
    for i = 1, #list do
        if list[i] == value then return true end
    end
    return false
end

local function type_filter(requested)
    -- RPG 和天赋传递的完整白名单只有第 4、5 项顺序不同，整表匹配时免逐实体读 type。
    if type(requested) == 'table' and #requested == #types
        and requested[1] == types[1] and requested[2] == types[2]
        and requested[3] == types[3] and requested[6] == types[6]
        and ((requested[4] == types[4] and requested[5] == types[5])
            or (requested[4] == types[5] and requested[5] == types[4])) then return nil end
    return requested
end

local function select_targets(entities, pos, filters, fresh)
    local result = {}
    local limit = filters.limit and math.floor(filters.limit)
    if #entities == 0 or (limit and limit < 1) then return result end
    local radius = filters.radius
    local x0, x1 = pos.x - radius, pos.x + radius
    local y0, y1 = pos.y - radius, pos.y + radius
    local kind, name, enemy = type_filter(filters.type), filters.name, game.forces.enemy
    for _, entity in pairs(entities) do
        if entity and entity.valid then
            local p = entity.position
            if p.x >= x0 and p.x <= x1 and p.y >= y0 and p.y <= y1
                and (fresh or entity.force == enemy)
                and (not kind or matches(kind, entity.type))
                and (not name or matches(name, entity.name)) then
                local health = entity.health
                if health and health > 0 then
                    result[#result + 1] = entity
                    if limit and #result == limit then break end
                end
            end
        end
    end
    return result
end

function Public.find_entities_cached(surface, filters)
    if filters.area then return surface.find_entities_filtered(filters) end
    local pos = get_position(filters.position)
    if not pos then game.print('没有位置，拒绝搜索') return {} end
    if not filters.radius then game.print('没有半径，拒绝搜索') return {} end

    local state, tick = Table.get(), game.tick
    local cache = state.entity_search_cache
    if not cache then
        cache = {}
        state.entity_search_cache = cache
    end
    local key = surface.name .. '_' .. math.floor(pos.x / CELL) .. '_' .. math.floor(pos.y / CELL)
    local entry = cache[key]
    local fresh = not covers(entry, tick, pos, filters.radius)
    if fresh then
        local entities = surface.find_entities_filtered {
            position = pos, radius = SEARCH_RADIUS, type = types, force = 'enemy'
        }
        entry = {tick = tick, x = pos.x, y = pos.y, entities = entities}
        cache[key] = entry
    end
    return select_targets(entry.entities, pos, filters, fresh)
end
return Public
