-- world_function.lua —— 各世界地表/地形生成函数库：洞穴、星球主题岩石散布（雪原/冰晶/格里巴/火山/福尔格拉）、
-- 水域、十字路口、区域划分（quarter）、岛屿中心查找等，供各世界 terrain_generator 逐 tile/逐区块调用。
-- 加载位置：require 'maps.amap.world.world_function'＝world_main、world_helpers 与多个 worlds/world_XX。
-- 危险面：零 Token.register / 零 Global.register / 零直接事件注册（纯函数库）；noise/seed 直接决定地形——
--   同 seed 下改生成逻辑＝老地图重生成时地形突变。
-- 注意：本文件是纯 LF 换行（全库少数），编辑时保持。
local Public = {}
local simplex_noise = require 'utils.simplex_noise'.d2
local get_noise = require "utils.get_noise"
local IslandManager = require 'maps.amap.island_manager'


local rock_raffle = {"big-sand-rock","big-sand-rock", "big-rock","big-rock","big-rock","big-rock","big-rock","big-rock","big-rock","huge-rock"}
local size_of_rock_raffle = #rock_raffle

local function roll_ground_rock()
    return rock_raffle[math.random(1, size_of_rock_raffle)]
end

Public.roll_ground_rock = roll_ground_rock

local ore_raffle = {	"iron-ore", "iron-ore", "iron-ore", "copper-ore", "copper-ore", "coal", "stone"}


local aquilo_rock_raffle =
{
    'lithium-iceberg-big',
    'lithium-iceberg-huge',
    'lithium-iceberg-big',
    'lithium-iceberg-huge',
}
local gleba_rock_raffle =
{
    'copper-stromatolite',
    'iron-stromatolite',
    'copper-stromatolite',
    'iron-stromatolite'
}
local vulcanus_rock_raffle =
{
    'big-volcanic-rock',
    'huge-volcanic-rock',
    'big-volcanic-rock',
    'huge-volcanic-rock',
}
local fulgora_rock_raffle =
{
    'fulgoran-ruin-small',
    'fulgoran-ruin-small',
    'fulgoran-ruin-medium',
    'fulgoran-ruin-medium',
    'fulgoran-ruin-big',

 
}

local function is_scrap_area(noise)
	if noise > 0.63 then return end
	if noise < -0.63 then return end
	if noise > 0.33 then return true end
	if noise < -0.33 then return true end
end

local function is_scrap_area_buff(noise)
	if noise > 0.8 then return end
	if noise < -0.8 then return end
	if noise > 0.2 then return true end
	if noise < -0.2 then return true end
end


local SCRAP_CHUNK = {}

-- on_chunk_generated creates the individual positions and passes the same
-- seed to each. Validate that domain once without persistent state.
function Public.scrap_chunk_context_for(own_generator)
    return function(x, y, generator, seed)
        if generator == own_generator and type(x) == 'number' and type(y) == 'number' and type(seed) == 'number'
            and x >= -0x80000000 and x + 31 <= 0x80000000 and x % 32 == 0
            and y >= -0x80000000 and y + 31 <= 0x80000000 and y % 32 == 0
            and seed >= 0 and seed <= 0xffffffff and seed % 1 == 0 then
            return SCRAP_CHUNK
        end
    end
end

local function place_entity(surface, position)
	if math.random(1, 3) == 1 then
		surface.create_entity({name = roll_ground_rock(), position = position, force = "neutral"})
	end
end

function Public.tree_cave(surface,position,seed,get_tile)
	if math.random(1, 2)==2 then
		if not get_tile(position).collides_with("resource") then
		local noise = get_noise("scrapyard", position, seed)
			if is_scrap_area(noise) then
				if math.random(1, 2) == 1 then
					surface.create_entity({name = 'tree-05', position = position, force = "neutral"})
				end
			end
		end
	end
end

function Public.crate_water(surface,position,abc)
	if not abc then abc = 1 end
	for i=1,3 do
	  for b=1,3 do
		local p ={x=position.x-b+2,y=position.y-i-2}
		  surface.set_tiles({{name = "water", position = p}})
	  end
	end
	local entities = surface.find_entities_filtered{position={x=position.x,y=position.y+4},name = "crude-oil", radius = 25 }
  if #entities==0 then
  local e= surface.create_entity({name = "crude-oil", position = {x=position.x,y=position.y+4},amount=300000*abc})

  end
  end

-- Each quad stores {name, x direction, y direction, spacing, amount per cell}.
local uranium_quadrants = {
    {'uranium-ore',  1,  1, 1, 250},
    {'uranium-ore', -1,  1, 1, 250},
    {'crude-oil',    1, -1, 5, 300000},
    {'crude-oil',   -1, -1, 5, 300000},
}
local starter_quadrants = {
    {'iron-ore',   1,  1, 1, 250},
    {'copper-ore',-1,  1, 1, 250},
    {'stone',      1, -1, 1, 250},
    {'coal',      -1, -1, 1, 250},
}

local function create_ore_quadrants(surface, position, units, size, quadrants)
    size, units = size or 20, units or 1
    for _, quad in ipairs(quadrants) do
        local name, sx, sy, step, per_cell = table.unpack(quad)
        for a = 1, size, step do
            local x = position.x + sx * a + sx * 3
            for row = 1, size, step do
                surface.create_entity({
                    name = name,
                    position = {x, position.y + sy * row + sy * 3},
                    amount = per_cell * units
                })
            end
        end
    end
end

function Public.crate_uore(surface, position, units, size)
    create_ore_quadrants(surface, position, units, size, uranium_quadrants)
end

function Public.crate_ore(surface, position, units, size)
    create_ore_quadrants(surface, position, units, size, starter_quadrants)
end

function Public.world_cave(surface, position, seed, get_tile, _, context)
    if math.random(1, 5) <= 2 and not get_tile(position).collides_with("resource") then
        local allowed
        if context == SCRAP_CHUNK then
            allowed = get_noise('scrapyard', position, seed, 0.63, false, true)
        else
            allowed = is_scrap_area(get_noise('scrapyard', position, seed))
        end
        if allowed then place_entity(surface, position) end
    end
end

function Public.world_cave_buff(surface, position, seed, get_tile, _, context)
    if not get_tile(position).collides_with("resource") then
        local allowed
        if context == SCRAP_CHUNK then
            allowed = get_noise('scrapyard', position, seed, 0.8, false, true)
        else
            allowed = is_scrap_area_buff(get_noise('scrapyard', position, seed))
        end
        if allowed then place_entity(surface, position) end
    end
end

local function rock_generator(raffle, check_noise)
    return function(surface, position, seed, get_tile)
        if check_noise then
            if get_tile(position).collides_with('resource') then return end
            if not is_scrap_area_buff(get_noise('scrapyard', position, seed)) then return end
            if math.random(1, 3) ~= 1 then return end
        end
        surface.create_entity({
            name = raffle[math.random(1, #raffle)], position = position, force = 'neutral'
        })
    end
end

Public.snowy_rock_generator   = rock_generator(aquilo_rock_raffle, true)
Public.aquilo_rock_generator  = rock_generator(aquilo_rock_raffle, true)
Public.gleba_rock_generator   = rock_generator(gleba_rock_raffle, true)
Public.vulcanus_rock_generator = rock_generator(vulcanus_rock_raffle, true)
Public.fulgora_rock_generator  = rock_generator(fulgora_rock_raffle, true)
Public.aquilo_rock_generator2  = rock_generator(aquilo_rock_raffle, false)
Public.gleba_rock_generator2   = rock_generator(gleba_rock_raffle, false)
Public.vulcanus_rock_generator2 = rock_generator(vulcanus_rock_raffle, false)
Public.fulgora_rock_generator2  = rock_generator(fulgora_rock_raffle, false)

local function quarter_generator(base_size, wall_thickness, ore_amount, cut_water)
	local function is_spawn_wall(p)
		if p.x >= base_size - wall_thickness then return true end
		if p.x < base_size * -1 + wall_thickness then return true end
		if p.y >= base_size - wall_thickness then return true end
		if p.y < base_size * -1 + wall_thickness then return true end
		return false
	end


	return function(event, x, y)
		local left_top = event.area.left_top
		if left_top.x < base_size and left_top.y < base_size and left_top.x >= base_size * -1 and left_top.y >= base_size * -1 then

			--建设墙
			local p = {x = left_top.x + x, y = left_top.y + y}
			event.surface.set_tiles({{name = "stone-path", position = p}})
			if is_spawn_wall(p) then
				event.surface.create_entity({name = "stone-wall", position = p, force = "player"})
			end
			--生成矿物
			local ore = false
			if left_top.x == -64 and left_top.y == -64 then ore = "coal" end
			if left_top.x == 32 and left_top.y == 32 then ore = "stone" end
			if left_top.x == 32 and left_top.y == -64 then ore = "iron-ore" end
			if left_top.x == -64 and left_top.y == 32 then ore = "copper-ore" end


			if not ore then return end
			local p = {x = left_top.x + x, y = left_top.y + y}
			event.surface.create_entity({name = ore, position = p, amount = ore_amount})
		end

		if not cut_water then return end

		--切割水域
		local pos = {left_top.x + x, left_top.y + y}
		local area=event.area
		local surface=event.surface
		if left_top.x == 0 or left_top.x == -32 then
			surface.set_tiles({{name = "deepwater", position = pos}})
			surface.destroy_decoratives({area = area})

		end
		if left_top.y == 0 or left_top.y == -32 then
			surface.set_tiles({{name = "deepwater", position = pos}})
			surface.destroy_decoratives({area = area})
		end
	end
end

-- Independent world dimensions: tuning either does not change the other.
Public.quarter = quarter_generator(96, 3, 1000, true)
Public.world14_quarter = quarter_generator(96, 3, 500, false)


function Public.crossing(surface,position,left_top)

local noise_1 =1
if left_top.x < 64 and left_top.x > -64 then
	if position.x > -80 + (noise_1 * 8) and position.x < 80 + (noise_1 * 8) then
		local tile = surface.get_tile(position)
		if tile.name == "water" or tile.name == "deepwater" then
			surface.set_tiles({{name = "grass-2", position = position}})
		end

		if position.x > -26  and position.x < 28  then
			if position.y > 0 then
				surface.create_entity({name = "stone", position = position, amount = 1 + position.y * 0.5})
			else
				surface.create_entity({name = "coal", position = position, amount = 1 + position.y * -1 * 0.5})
			end
		end
	end
end

	if left_top.y < 64 and left_top.y > -64 then
		if position.y > -80 + (noise_1 * 8) and position.y < 80 + (noise_1 * 8) then
			local tile = surface.get_tile(position)
			if tile.name == "water" or tile.name == "deepwater" then
				surface.set_tiles({{name = "grass-2", position = position}})
			end
		end

		if position.y > -26  and position.y < 28  then
			if position.x > 0 then
				surface.create_entity({name = "copper-ore", position = position, amount = 1 + position.x * 0.5})
			else
				surface.create_entity({name = "iron-ore", position = position, amount = 1 + position.x * -1 * 0.5})
			end
		end
	end
end
local spawn_size = 160
local spawn_check = spawn_size + 96
--blue-refined-concrete
local waters = {"water-shallow","water"}

local normal_water_abs, normal_water_random, normal_water_insert = math.abs, math.random, table.insert

-- A simplex corner is bounded by sqrt(2)*r*(0.5-r^2)^4, maximized
-- at r^2=1/18. The three corners times 70 and the positive normalized
-- cave_ponds weights stay below 3: the border moves by under 30 tiles.
-- Classify only whole ordinary chunks outside a 32-tile guard band.
local function water_chunk_form(area, seed)
    if type(area) ~= 'table' or getmetatable(area) ~= nil
        or math.abs ~= normal_water_abs or math.random ~= normal_water_random or table.insert ~= normal_water_insert
        or type(seed) ~= 'number' or not (seed >= 0 and seed <= 0xffffffff) or seed % 1 ~= 0 then return end
    local first, last = area.left_top, area.right_bottom
    if type(first) ~= 'table' or getmetatable(first) ~= nil or type(last) ~= 'table' or getmetatable(last) ~= nil then return end
    local x0, y0, x1, y1 = first.x, first.y, last.x, last.y
    if type(x0) ~= 'number' or type(y0) ~= 'number' or type(x1) ~= 'number' or type(y1) ~= 'number'
        or not (x0 >= -0x80000000 and x1 <= 0x80000000 and y0 >= -0x80000000 and y1 <= 0x80000000)
        or x0 % 32 ~= 0 or y0 % 32 ~= 0 or x0 + 32 ~= x1 or y0 + 32 ~= y1 then return end
    local xmax, ymax = x1 - 1, y1 - 1
    if x0 >= -128 and xmax <= 128 and y0 >= -128 and ymax <= 128 then return 'dry' end
    if x0 >= 224 or y0 >= 224 or xmax <= -224 or ymax <= -224 then return 'open' end
    return 'shore'
end

local function is_water(position, seed, form)
    if form == 'shore' then
        -- Finite simplex samples are bounded by 1.8; normalized cave_ponds
        -- cannot shift the border by 18 tiles. Retain a one-tile margin.
        local distance = math.max(math.abs(position.x), math.abs(position.y))
        if distance <= 141 then return false end
        if distance >= 211 then form = 'open' end
    end
	if form == 'open' then
		if get_noise('watery_world', position, seed, 0.55, false, true) then return true end
		return
	end
	if math.abs(position.y) <= spawn_check or math.abs(position.x) <= spawn_check then
		local border_noise = get_noise("cave_ponds", position, seed)
		if math.abs(position.x) + border_noise * 10 < spawn_size and math.abs(position.y) + border_noise * 10 < spawn_size then return false end
		if math.abs(position.x) + border_noise * 10 < spawn_size + 32 and math.abs(position.y) + border_noise * 10 < spawn_size + 32 then return true end
	end
	-- The spawn rules may decide the tile without sampling open-water noise.
	local noise = get_noise("watery_world", position, seed)
	if noise > 0.55 then return end
	if noise < -0.55 then return end
	if noise > 0.55 then return true end
	if noise < -0.55 then return true end
	return true
end

function Public.water(surface, area, seed)
	-- 1. 本地化性能优化
	local insert = table.insert
	local floor = math.floor
	local random = math.random

	-- 2. 参数调整 (针对 modifier 0.002 的平滑地形)
	-- GRID_SIZE: 160 (5个区块宽)。
	-- 这比之前的 320 小一半，能捕获更多岛屿，但通过限制搜索半径防止重叠。
	local GRID_SIZE = 160 

	-- SEARCH_RADIUS: 64。
	-- 如果锚点落在水里，允许向周围 64 格内寻找陆地。
	-- 关键点：64 < (160 / 2)，保证了相邻网格的搜索区互不接触。
	local SEARCH_RADIUS = 64

	-- SEARCH_STEP: 16。
	-- 搜索时的步长，越小越精准但计算量稍大。16 是半个区块，足够应付平滑地形。
	local SEARCH_STEP = 16

	local water_tiles = {}
	local fish_entities = {}

	-- 3. 地形与鱼生成 (标准流程)
	local form = water_chunk_form(area, seed)
	if form ~= 'dry' then
		for x = area.left_top.x, area.right_bottom.x - 1 do
			for y = area.left_top.y, area.right_bottom.y - 1 do
				local position = {x = x, y = y}
				if is_water(position, seed, form) then
					insert(water_tiles, {name = "water", position = position})
					if random(1, 200) == 1 then
						insert(fish_entities, position)
					end
				end
			end
		end
	end

	-- 4. 批量修改地砖
	if #water_tiles > 0 then
		surface.set_tiles(water_tiles, true)
	end

	-- 5. 生成鱼
	local fish_types = storage.watery_world_fishes or {"fish"}
	local num_fish_types = #fish_types
	for _, fish_pos in ipairs(fish_entities) do
		surface.create_entity({
			name = fish_types[random(1, num_fish_types)],
			position = fish_pos
		})
	end

	-- 6. 市场生成算法 (搜寻优化版)
	local min_grid_x = floor(area.left_top.x / GRID_SIZE)
	local max_grid_x = floor((area.right_bottom.x - 1) / GRID_SIZE)
	local min_grid_y = floor(area.left_top.y / GRID_SIZE)
	local max_grid_y = floor((area.right_bottom.y - 1) / GRID_SIZE)

	for gx = min_grid_x, max_grid_x do
		for gy = min_grid_y, max_grid_y do
			
			-- 计算该 Grid 的绝对中心点
			local base_center_x = gx * GRID_SIZE + (GRID_SIZE / 2)
			local base_center_y = gy * GRID_SIZE + (GRID_SIZE / 2)
			
			-- 增加一点确定性的随机抖动 (Jitter)，让市场看起来不那么像棋盘
			-- 使用 hash 保证跨区块一致性
			local hash = (gx * 5147 + gy * 3499 + seed) % 2147483647
			local jitter_x = (hash % 32) - 16 -- +/- 16 格微调
			local jitter_y = (floor(hash / 32) % 32) - 16
			
			local center_x = base_center_x + jitter_x
			local center_y = base_center_y + jitter_y

			-- 确定市场位置的搜索逻辑
			local valid_market_pos = nil

			-- 优化：只有当中心点在当前生成的 Chunk 附近时才计算，避免重复计算
			-- 我们只在负责该中心点的那个 Chunk 触发搜索
			if center_x >= area.left_top.x and center_x < area.right_bottom.x and
			   center_y >= area.left_top.y and center_y < area.right_bottom.y then
				
				-- 开始搜索：先看中心点
				local center_pos = {x = center_x, y = center_y}
				if not is_water(center_pos, seed) then
					valid_market_pos = center_pos
				else
					-- 如果中心点是水，向四周扩散搜索陆地 (十字型或螺旋型)
					-- 这种方式极大增加了命中岛屿边缘的概率
					local found = false
					for r = SEARCH_STEP, SEARCH_RADIUS, SEARCH_STEP do
						-- 检查 上下左右 四个方向
						local offsets = {
							{0, r}, {0, -r}, {r, 0}, {-r, 0},
							{r, r}, {r, -r}, {-r, r}, {-r, -r} -- 八向搜索，提高命中率
						}
						
						for _, offset in ipairs(offsets) do
							local check_pos = {x = center_x + offset[1], y = center_y + offset[2]}
							if not is_water(check_pos, seed) then
								valid_market_pos = check_pos
								found = true
								break
							end
						end
						if found then break end
					end
				end

				-- 如果找到了有效的陆地点，生成市场
				if valid_market_pos then
					-- 检查周围60米内是否已有市场
					local market_count = surface.count_entities_filtered({
						name = "market",
						position = valid_market_pos,
						radius = 60
					})
					
					-- 如果附近没有市场，才生成新市场
					if market_count == 0 then
						-- 最后确认该点允许放置实体 (非必要，但为了保险)
						if surface.can_place_entity({name = "market", position = valid_market_pos}) then
							local market = surface.create_entity({
								name = "market",
								position = valid_market_pos,
								force = "neutral"
							})
							if market and market.valid then
								market.destructible = false
								market.minable_flag = false
								
								local island_id = IslandManager.register_island(surface, market)
								IslandManager.setup_island_market(market, island_id)
							end
						end
					end
				end
			end
		end
	end

	return nil

end

-- For ordinary map coordinates the two noise passes are pure. Keep all
-- three legacy evaluations for unusual callers (including metatable reads).
local function is_numeric_water_tile(position, seed)
    if type(position) ~= 'table' or getmetatable(position) ~= nil or type(seed) ~= 'number'
        or seed < 0 or not (seed <= 0xffffffff) then return false end
    local x, y = position.x, position.y
    return type(x) == 'number' and type(y) == 'number'
        and x >= -0x80000000 and x <= 0x80000000 and y >= -0x80000000 and y <= 0x80000000
end

function Public.water_dungle(surface, position, seed)
    if surface.get_tile(position).collides_with('resource') then return end
    local can_skip = is_numeric_water_tile(position, seed)
    local cave
    if can_skip then
        if not get_noise('water_dungeon_caves', position, seed, 0.05, true, true) then return end
    else
        cave = get_noise('water_dungeon_caves', position, seed)
    end

    local river = get_noise('water_dungeon_rivers', position, seed)
    if can_skip and type(river) == 'number' and not (river < 0.25) then return end

    local water = get_noise('watery_world', position, seed)
    if (can_skip or (cave > -0.05 and cave < 0.05)) and river < 0.25 then
        surface.set_tiles({{name = waters[math.floor(water * 10 % 2 + 1)], position = position}}, true)
        if math.random(1, 128) == 1 then
            surface.create_entity({
                name = storage.watery_world_fishes[math.random(1, #storage.watery_world_fishes)],
                position = position
            })
        end
    end
end

function Public.winter(surface,event,seed)

	local ores = surface.find_entities_filtered({area = event.area, name = {"iron-ore", "copper-ore", "coal", "stone"}})
	for _, ore in pairs(ores) do
		local pos = ore.position
		local noise = simplex_noise(pos.x * 0.005, pos.y * 0.005, seed) + simplex_noise(pos.x * 0.01, pos.y * 0.01, seed) * 0.3 + simplex_noise(pos.x * 0.05, pos.y * 0.05, seed) * 0.2

		local i = (math.floor(noise * 100) % 7) + 1
		surface.create_entity({name = ore_raffle[i], position = ore.position, amount = ore.amount})
		ore.destroy()
	end

end

function Public.chaos_rock_generator(surface,position,seed,get_tile)
	if math.random(1, 5)<=2 then
		if not get_tile(position).collides_with("resource") then
			local noise = get_noise("scrapyard", position, seed)
			if is_scrap_area(noise) then
				local rock_type = math.random(1, 5)
				local selected_raffle
				if rock_type == 1 then
					selected_raffle = rock_raffle
				elseif rock_type == 2 then
					selected_raffle = aquilo_rock_raffle
				elseif rock_type == 3 then
					selected_raffle = fulgora_rock_raffle
				elseif rock_type == 4 then
					selected_raffle = gleba_rock_raffle
				else
					selected_raffle = vulcanus_rock_raffle
				end
				if math.random(1, 3) == 1 then
					surface.create_entity({
						name = selected_raffle[math.random(1, #selected_raffle)],
						position = position,
						force = "neutral"
					})
				end
			end
		end
	end
end

function Public.find_island_centers(seed, area, grid_size, water_threshold)
	if not area then
		area = {
			left_top = {x = -1000, y = -1000},
			right_bottom = {x = 1000, y = 1000}
		}
	end
	
	if not grid_size then
		grid_size = 5
	end
	
	if not water_threshold then
		water_threshold = 0.55
	end
	
	local island_centers = {}
	
	for x = area.left_top.x, area.right_bottom.x, grid_size do
		for y = area.left_top.y, area.right_bottom.y, grid_size do
			local position = {x = x, y = y}
			local noise = get_noise("watery_world", position, seed)
			
			if math.abs(noise) < water_threshold then
				local is_local_min = true
				
				for dx = -grid_size, grid_size, grid_size do
					for dy = -grid_size, grid_size, grid_size do
						if dx ~= 0 or dy ~= 0 then
							local neighbor_pos = {x = x + dx, y = y + dy}
							local neighbor_noise = get_noise("watery_world", neighbor_pos, seed)
							
							if math.abs(neighbor_noise) < math.abs(noise) then
								is_local_min = false
								break
							end
						end
					end
					if not is_local_min then
						break
					end
				end
				
				if is_local_min then
					table.insert(island_centers, {
						x = x,
						y = y,
						noise = noise
					})
				end
			end
		end
	end
	
	return island_centers
end

function Public.find_island_center_in_chunk(chunk_position, seed, water_threshold)
	if not water_threshold then
		water_threshold = 0.55
	end
	
	local chunk_x = chunk_position.x
	local chunk_y = chunk_position.y
	
	local chunk_left_top = {x = chunk_x * 32, y = chunk_y * 32}
	local chunk_right_bottom = {x = (chunk_x + 1) * 32, y = (chunk_y + 1) * 32}
	
	local has_land = false
	for x = chunk_left_top.x, chunk_right_bottom.x, 8 do
		for y = chunk_left_top.y, chunk_right_bottom.y, 8 do
			local position = {x = x, y = y}
			local noise = get_noise("watery_world", position, seed)
			
			if math.abs(noise) < water_threshold then
				has_land = true
				break
			end
		end
		if has_land then
			break
		end
	end
	
	if not has_land then
		return nil
	end
	
	local island_center = nil
	local min_noise_abs = water_threshold
	local scan_step = 4
	
	for x = chunk_left_top.x, chunk_right_bottom.x, scan_step do
		for y = chunk_left_top.y, chunk_right_bottom.y, scan_step do
			local position = {x = x, y = y}
			local noise = get_noise("watery_world", position, seed)
			local noise_abs = math.abs(noise)
			
			if noise_abs < water_threshold then
				local is_local_min = true
				
				for dx = -scan_step, scan_step, scan_step do
					for dy = -scan_step, scan_step, scan_step do
						if dx ~= 0 or dy ~= 0 then
							local neighbor_pos = {x = x + dx, y = y + dy}
							local neighbor_noise = get_noise("watery_world", neighbor_pos, seed)
							
							if math.abs(neighbor_noise) < noise_abs then
								is_local_min = false
								break
							end
						end
					end
					if not is_local_min then
						break
					end
				end
				
				if is_local_min and noise_abs < min_noise_abs then
					min_noise_abs = noise_abs
					island_center = {
						x = x,
						y = y,
						noise = noise
					}
				end
			end
		end
	end
	
	return island_center
end

return Public
