
-- Three gameplay caches keep their existing keys and defaults. The recipe walk is shared.
local RecipeValue = {}

local function calculate(cache, item, depth, missing_value)
    if depth > 10 then return 1 end
    local cached = cache[item]
    if cached then return cached end
    local recipe = prototypes.recipe[item]
    if not recipe then
        cache[item] = missing_value
        return missing_value
    end

    local total = recipe.energy
    local product_amount = 1
    for _, product in pairs(recipe.products) do
        if product.name == item then
            product_amount = product.amount or product.amount_min or 1
            break
        end
    end
    for _, ingredient in pairs(recipe.ingredients) do
        if ingredient.type == 'item' then
            local sub = calculate(cache, ingredient.name, depth + 1, missing_value)
            total = total + (sub * ingredient.amount / product_amount)
        end
    end
    cache[item] = total
    return total
end

function RecipeValue.bind(get_world, key, missing_value, initialize_before_limit)
    return function(item, depth)
        local world = get_world()
        if initialize_before_limit and not world[key] then world[key] = {} end
        depth = depth or 0
        if depth > 10 then return 1 end
        local cache = world[key]
        if not cache then
            cache = {}
            world[key] = cache
        end
        return calculate(cache, item, depth, missing_value)
    end
end

return RecipeValue
