-- entity_cache.lua —— 敌方实体搜索缓存：按「surface 名 + 10 格网格坐标」缓存 find_entities_filtered 结果，命中后在缓存上复跑半径过滤。
-- 加载位置：require 'maps.amap.entity_cache'，消费方＝biter_class、tianfu_time_skill、tianfu_trigger_skill、tianfu_clay_bomb、modules/rpg 的 functions+spells。
-- 危险面：script.on_nth_tick(180) 是裸注册（全库唯一不经统一事件核心的 tick 事件），只负责过期条目清理；
--   缓存表 entity_search_cache 挂在 maps.amap.table 的全局状态上（Global.register 恢复，reset_table 时整体清空）；
--   缓存的是实体引用快照（180 tick 内可能失效），取用方必须自行 valid 过滤。
local Public = {}
local Table = require 'maps.amap.table'

-- 魔法数：SEARCH_RADIUS=35 是缓存采集半径（也是硬上限：调用方传更大的 radius 也只会拿到 35 内采到的实体）；
-- CACHE_EXPIRE_TIME=180（tick）与下方 on_nth_tick 周期同为 180：条目过期后最多再滞留一个清理周期才被删；
-- NEARBY_DISTANCE_THRESHOLD=10 是缓存 key 的网格边长。
local SEARCH_RADIUS = 35
local CACHE_EXPIRE_TIME = 180
local NEARBY_DISTANCE_THRESHOLD = 10
local INTERESTING_TYPES =  {'unit', 'turret', 'unit-spawner','combat-robot','spider-leg','spider-unit'}

local function cleanup_expired_cache()
    local current_tick = game.tick
    if not Table.get().entity_search_cache then
        return
    end
    
    local cache = Table.get().entity_search_cache
    for key, cache_entry in pairs(cache) do
        if current_tick - cache_entry.tick >= CACHE_EXPIRE_TIME then
            cache[key] = nil
        end
    end
end

-- 危险面：裸 script.on_nth_tick(180)——全库唯一绕过事件核心的裸注册，勿仿照；cleanup 只做软删除（key 置 nil）。
script.on_nth_tick(180, cleanup_expired_cache)


--只支持搜索敌方阵营
--并且类型必须完全相同！
local function get_position(source)
    if not source then
        return nil
    end
    
    if type(source) == 'table' and source.x and source.y then
        return {x = source.x, y = source.y}
    end
    
    if type(source) == 'userdata' and source.valid and source.position then
        return {x = source.position.x, y = source.position.y}
    end
    
    return nil
end

-- 缓存 key 用网格坐标而非精确坐标：同格内（±10 格）不同位置的请求共享同一份缓存，
-- 采集以「首次请求点」为中心做半径 35 搜索，后续同格命中只复跑盒式过滤——只会漏采靠边实体，不会多给。
local function get_position_key(surface, position)
    local grid_x = math.floor(position.x / NEARBY_DISTANCE_THRESHOLD)
    local grid_y = math.floor(position.y / NEARBY_DISTANCE_THRESHOLD)
    return surface.name .. '_' .. grid_x .. '_' .. grid_y
end

local function build_lookup_table(array)
    local lookup = {}
    for _, value in ipairs(array) do
        lookup[value] = true
    end
    return lookup
end

local function matches_value(value, target)
    if type(target) == 'table' then
        return target[value] == true
    end
    return value == target
end

local function filter_entities(entities, filters, position)
    local result = {}
    local radius = filters.radius or SEARCH_RADIUS
    local min_x = position.x - radius
    local max_x = position.x + radius
    local min_y = position.y - radius
    local max_y = position.y + radius
    local insert = table.insert
    
    for _, entity in pairs(entities) do
        if entity and entity.valid and entity.health and entity.health > 0 then
            local pos = entity.position
            local px = pos.x
            local py = pos.y
            
            if px >= min_x and px <= max_x and py >= min_y and py <= max_y then
                insert(result, entity)
            end
        end
    end
    return result
end

-- 主入口：带 area 的请求直接透传不缓存；只支持敌对阵营 + INTERESTING_TYPES 白名单类型。
-- 流程：算网格 key → 命中缓存则在缓存上复跑盒式过滤（可再按 filters.limit 截断）→ 未命中则按敌对阵营全量采集、
-- 装箱入缓存、再过滤返回。缺 position/radius 时拒绝搜索并返回空表（game.print 提示）。
function Public.find_entities_cached(surface, filters)
    if filters.area then
        return surface.find_entities_filtered(filters)
    end
    
    local position = get_position(filters.position)
    
    if not position then
        game.print("没有位置，拒绝搜索")
        return {}
    end

    if not filters.radius then
        game.print("没有半径，拒绝搜索")
        return {}
    end

    local pos_key = get_position_key(surface, position)
    local cache_key = pos_key
    local current_tick = game.tick
    if not Table.get().entity_search_cache then
        Table.get().entity_search_cache = {}
    end
    
    local cache = Table.get().entity_search_cache
    if Table.get().entity_search_cache[cache_key] then
        local cache_entry = Table.get().entity_search_cache[cache_key]
        local result = filter_entities(cache_entry.entities, filters, position)
        
        if filters.limit and #result > filters.limit then
            local limited_result = {}
            for i = 1, filters.limit do
                limited_result[i] = result[i]
            end
            return limited_result
        end
        return result
    end

    local search_filters = {
        position = position,
        radius = SEARCH_RADIUS,
        type = INTERESTING_TYPES,
        force = 'enemy'
    }

    local entity_count = surface.count_entities_filtered(search_filters)

    if entity_count == 0 then
        Table.get().entity_search_cache[cache_key] = {
            entities = {},
            tick = current_tick
        }
        return {}
    end

    local entities = surface.find_entities_filtered(search_filters)
    local all_entities = {}
    local search_radius = filters.radius or SEARCH_RADIUS
    local min_x = position.x - search_radius
    local max_x = position.x + search_radius
    local min_y = position.y - search_radius
    local max_y = position.y + search_radius
    local insert = table.insert

    for _, entity in pairs(entities) do
        if entity and entity.valid then
            local pos = entity.position
            local px = pos.x
            local py = pos.y
            
            if px >= min_x and px <= max_x and py >= min_y and py <= max_y then
                insert(all_entities, entity)
            end
        end
    end

    Table.get().entity_search_cache[cache_key] = {
        entities = all_entities,
        tick = current_tick
    }

    local result = filter_entities(all_entities, filters, position)
    
    if filters.limit and #result > filters.limit then
        local limited_result = {}
        for i = 1, filters.limit do
            limited_result[i] = result[i]
        end
        return limited_result
    end

    return result
end

function Public.clear_cache()
    Table.get().entity_search_cache = {}
end

function Public.get_cache_size()
    local count = 0
    for _ in pairs(Table.get().entity_search_cache) do
        count = count + 1
    end
    return count
end

return Public
