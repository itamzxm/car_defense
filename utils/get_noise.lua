-- 地形噪声模板集：bb_biterland/cave_rivers 等具名八度组合（modifier＝频率缩放，weight＝该八度权重）。
-- 加载位置：maps/amap/world/world_function.lua require；底层采样走 utils.simplex_noise.d2。
-- 机制：get_noise(name, pos, seed) 逐八度采样后按权重归一，返回 -1..1；
--   每采一个八度 seed += 10000（魔法数：拉开各八度相位，模板内固定递进）。
-- 危险面：world 生成期调用——模板/权重一改，同种子地形形态即变；表不许运行期改写。

local simplex_noise = require 'utils.simplex_noise'.d2

--add or use noise templates from here
local noises = {
    ['bb_biterland'] = {
        {modifier = 0.001, weight = 1},
        {modifier = 0.01, weight = 0.35},
        {modifier = 0.1, weight = 0.015}
    },
    ['bb_ore'] = {{modifier = 0.0042, weight = 1}, {modifier = 0.031, weight = 0.08}, {modifier = 0.1, weight = 0.025}},
    ['cave_ponds'] = {{modifier = 0.01, weight = 1}, {modifier = 0.1, weight = 0.06}},
    ['smol_areas'] = {{modifier = 0.01, weight = 1}, {modifier = 0.1, weight = 0.02}, {modifier = 0.1, weight = 0.03}},
    ['cave_worms'] = {{modifier = 0.001, weight = 1}, {modifier = 0.1, weight = 0.06}},
    ['cave_rivers'] = {
        {modifier = 0.005, weight = 1},
        {modifier = 0.01, weight = 0.25},
        {modifier = 0.05, weight = 0.01}
    },
    ['cave_rivers_2'] = {
        {modifier = 0.003, weight = 1},
        {modifier = 0.01, weight = 0.21},
        {modifier = 0.05, weight = 0.01}
    },
    ['cave_rivers_3'] = {
        {modifier = 0.002, weight = 1},
        {modifier = 0.01, weight = 0.15},
        {modifier = 0.05, weight = 0.01}
    },
    ['cave_rivers_4'] = {
        {modifier = 0.001, weight = 1},
        {modifier = 0.01, weight = 0.11},
        {modifier = 0.05, weight = 0.01}
    },
    ['decoratives'] = {{modifier = 0.03, weight = 1}, {modifier = 0.05, weight = 0.25}, {modifier = 0.1, weight = 0.05}},
    ['dungeons'] = {{modifier = 0.0025, weight = 1}, {modifier = 0.005, weight = 0.25}},
    ['dungeon_sewer'] = {
        {modifier = 0.0005, weight = 1},
        {modifier = 0.005, weight = 0.015},
        {modifier = 0.025, weight = 0.0015}
    },
    ['large_caves'] = {
        {modifier = 0.0033, weight = 1},
        {modifier = 0.01, weight = 0.22},
        {modifier = 0.05, weight = 0.05},
        {modifier = 0.1, weight = 0.04}
    },
    ['n1'] = {{modifier = 0.0001, weight = 1}},
    ['n2'] = {{modifier = 0.001, weight = 1}},
    ['n3'] = {{modifier = 0.01, weight = 1}},
    ['n4'] = {{modifier = 0.1, weight = 1}},
    ['n5'] = {{modifier = 0.07, weight = 1}},
    ['watery_world'] = {
        {modifier = 0.002, weight = 1},
        {modifier = 0.02, weight = 0.05},
        {modifier = 0.1, weight = 0.02}
    },
    ['no_rocks'] = {
        {modifier = 0.0033, weight = 1},
        {modifier = 0.01, weight = 0.22},
        {modifier = 0.05, weight = 0.05},
        {modifier = 0.1, weight = 0.04}
    },
    ['no_rocks_2'] = {{modifier = 0.013, weight = 1}, {modifier = 0.1, weight = 0.1}},
    ['oasis'] = {
        {modifier = 0.0015, weight = 1},
        {modifier = 0.0025, weight = 0.5},
        {modifier = 0.01, weight = 0.15},
        {modifier = 0.1, weight = 0.017}
    },
    ['scrapyard'] = {
        {modifier = 0.005, weight = 1},
        {modifier = 0.01, weight = 0.35},
        {modifier = 0.05, weight = 0.23},
        {modifier = 0.1, weight = 0.11}
    },
    ['big_cave'] = {
        {modifier = 0.003, weight = 1},
        {modifier = 0.02, weight = 0.05},
        {modifier = 0.15, weight = 0.02}
    },
    ['small_caves'] = {
        {modifier = 0.008, weight = 1},
        {modifier = 0.03, weight = 0.15},
        {modifier = 0.25, weight = 0.05}
    },
    ['small_caves_2'] = {
        {modifier = 0.009, weight = 1},
        {modifier = 0.05, weight = 0.25},
        {modifier = 0.25, weight = 0.05}
    },
    ['forest_location'] = {
        {modifier = 0.006, weight = 1},
        {modifier = 0.01, weight = 0.25},
        {modifier = 0.05, weight = 0.15},
        {modifier = 0.1, weight = 0.05}
    },
    ['forest_density'] = {
        {modifier = 0.01, weight = 1},
        {modifier = 0.05, weight = 0.5},
        {modifier = 0.1, weight = 0.025}
    },
    ['cave_miner_01'] = {
        {modifier = 0.0015, weight = 1},
        {modifier = 0.0030, weight = 0.15},
        {modifier = 0.0100, weight = 0.025},
        {modifier = 0.1000, weight = 0.01}
    },
    ['cave_miner_02'] = {
        {modifier = 0.006, weight = 1},
        {modifier = 0.02, weight = 0.15},
        {modifier = 0.25, weight = 0.025}
    },
    ['cm_ponds'] = {{modifier = 0.025, weight = 1}, {modifier = 0.05, weight = 0.25}, {modifier = 0.1, weight = 0.05}},
    ['cm_ocean'] = {
        {modifier = 0.002, weight = 1},
        {modifier = 0.004, weight = 1},
        {modifier = 0.02, weight = 0.05}
    },
	['journey_swamps'] = {{modifier = 0.02, weight = 1}, {modifier = 0.04, weight = 0.35}, {modifier = 0.1, weight = 0.08}},
}

-- The dungeon used pairs over its private octave arrays. Sort nothing: copy
-- that traversal once, while the shared templates retain their numeric order.
local function legacy_order(template)
    local sequence = {}
    for _, octave in pairs(template) do sequence[#sequence + 1] = octave end
    return sequence
end
noises.water_dungeon_caves = legacy_order(noises.large_caves)
noises.water_dungeon_rivers = legacy_order(noises.cave_rivers)

local weight_totals = {}
for name, template in pairs(noises) do
    local total = 0
    for i = 1, #template do total = total + template[i].weight end
    weight_totals[name] = total
end

-- A terrain window needs a yes/no result, not all octave values. With the
-- existing gradient lengths, each simplex corner is at most
-- sqrt(2)*r*(0.5-r^2)^4. Its maximum at r^2=1/18 gives total < 3.
-- The remaining weights below are positive. The margin also covers the
-- floating additions/multiplications and the final division near equality.
local function remaining_octave_bound(template, sample_bound)
    local result, tail = {}, 0
    for i = #template, 1, -1 do
        if i < #template then result[i] = sample_bound * tail + 1e-9 end
        tail = tail + template[i].weight
    end
    return result
end

local window_bounds = {
    watery_world = remaining_octave_bound(noises.watery_world, 3),
    water_dungeon_caves = remaining_octave_bound(noises.water_dungeon_caves, 3),
}

-- The vendor's three corners form an equilateral triangle (side sqrt(2/3)).
-- At most one squared distance is below .16 (two radii .4 cannot meet)
-- and at least one is above .21 (the mean square reaches 2/9 at the centre).
-- The radial factor decays after 1/18, giving scaled contributions at most
-- .911 + .530 + .321 < 1.8. The gaps cover rounding in the corner offsets.
local SIMPLEX_SAMPLE_BOUND = 1.8
local numeric_window_bounds = {
    watery_world = remaining_octave_bound(noises.watery_world, SIMPLEX_SAMPLE_BOUND),
    water_dungeon_caves = remaining_octave_bound(noises.water_dungeon_caves, SIMPLEX_SAMPLE_BOUND),
}

local absolute = math.abs
local function in_window(template, bounds, total, pos, seed, radius, strict)
    local weighted_radius = total * radius
    local noise = 0
    for i = 1, #template do
        local octave = template[i]
        local modifier = octave.modifier
        noise = noise + simplex_noise(pos.x * modifier, pos.y * modifier, seed) * octave.weight
        seed = seed + 10000
        local unseen = bounds[i]
        if unseen then
            local magnitude = absolute(noise)
            if magnitude < weighted_radius - unseen then return true end
            if magnitude > weighted_radius + unseen then return false end
        end
    end
    local value = noise / total
    if strict then return value > -radius and value < radius end
    return not (value > radius or value < -radius)
end

local scrap = noises.scrapyard
local scrap_octaves = #scrap
local scrap_total = weight_totals.scrapyard
local last_scrap = scrap[scrap_octaves]
local scrap_unseen = SIMPLEX_SAMPLE_BOUND * last_scrap.weight + 1e-9

local function scrap_limits(inner, outer)
    local lo, hi = inner * scrap_total, outer * scrap_total
    return {inner = inner, outer = outer, low_out = lo - scrap_unseen, high_out = hi + scrap_unseen,
        low_in = lo + scrap_unseen, high_in = hi - scrap_unseen}
end
local scrap_bands = {[0.63] = scrap_limits(0.33, 0.63), [0.8] = scrap_limits(0.2, 0.8)}

-- An annulus has two edges. Testing every octave costs more than it saves:
-- take only one look before the final (smallest weight) sample.
local function in_scrap_band(pos, seed, band)
    local x, y = pos.x, pos.y
    local noise = 0
    for i = 1, scrap_octaves - 1 do
        local octave = scrap[i]
        local m = octave.modifier
        noise = noise + simplex_noise(x * m, y * m, seed) * octave.weight
        seed = seed + 10000
    end
    local magnitude = absolute(noise)
    if magnitude < band.low_out or magnitude > band.high_out then return end
    if magnitude > band.low_in and magnitude < band.high_in then return true end
    local m = last_scrap.modifier
    local value = (noise + simplex_noise(x * m, y * m, seed) * last_scrap.weight) / scrap_total
    if value > band.outer or value < -band.outer then return end
    if value > band.inner or value < -band.inner then return true end
end

-- Keep the original addition, seed progression and final division for
-- all value callers. Two terrain windows may request a boolean instead.
local function get_noise(name, pos, seed, radius, strict, finite_tile)
    local template = noises[name]
    if radius then
        local bounds = (finite_tile and numeric_window_bounds or window_bounds)[name]
        if bounds then
            return in_window(template, bounds, weight_totals[name], pos, seed, radius, strict)
        end
        if finite_tile and name == 'scrapyard' and scrap_bands[radius] then
            return in_scrap_band(pos, seed, scrap_bands[radius])
        end
    end
    local noise = 0
    for i = 1, #template do
        local octave = template[i]
        local modifier = octave.modifier
        noise = noise + simplex_noise(pos.x * modifier, pos.y * modifier, seed) * octave.weight
        seed = seed + 10000
    end
    return noise / weight_totals[name]
end

return get_noise
