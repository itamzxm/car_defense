local List = {}

local function add(id, jump_min, name, kind, base_time, weight, recipe_override)
    List[id] = {
        id = id,
        jump_min = jump_min,
        name = name,
        recipe_override = recipe_override,
        kind = kind,
        base_time = base_time,
        weight = weight
    }
end

-- 固定 ID、起始等级、产物、设备、基础时间、权重、可选配方。
add(1, 3, "iron-plate", "furnace", 1, 5)
add(2, 3, "copper-plate", "furnace", 1, 5)
add(3, 4, "stone-brick", "furnace", 3, 5)
add(4, 5, "steel-plate", "furnace", 5, 4)
add(5, 4, "iron-gear-wheel", "assembler", 2, 5)
add(6, 8, "crude-oil-barrel", "fluid-assembler", 8, 3, "crude-oil-barrel")
add(7, 6, "defender-capsule", "assembler", 11, 3)
add(8, 7, "firearm-magazine", "assembler", 10, 4)
add(9, 6, "electronic-circuit", "assembler", 5, 6)
add(10, 10, "advanced-circuit", "assembler", 12, 5)
add(11, 16, "processing-unit", "fluid-assembler", 18, 4)
add(12, 10, "engine-unit", "assembler", 10, 4)
add(13, 15, "electric-engine-unit", "fluid-assembler", 14, 3)
add(14, 17, "low-density-structure", "assembler", 16, 5)
add(15, 3, "automation-science-pack", "assembler", 8, 5)
add(16, 4, "logistic-science-pack", "assembler", 10, 5)
add(17, 6, "military-science-pack", "assembler", 13, 4)
add(18, 11, "chemical-science-pack", "assembler", 17, 4)
add(19, 14, "production-science-pack", "assembler", 20, 3)
add(20, 17, "utility-science-pack", "assembler", 24, 3)

return List
