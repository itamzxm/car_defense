-- Shared portal placement for the vehicle and train interior room builders.
-- The caller owns surface lookup and old-room teardown.
local Public = {}

function Public.place_pair(surface, area, owner, doors, floor_tile)
    for _, x in pairs({area.left_top.x - 1.5, area.right_bottom.x + 1.5}) do
        local p = {x = x, y = area.left_top.y + ((area.right_bottom.y - area.left_top.y) * 0.5)}
        if p.x < 0 then
            surface.set_tiles({{name = floor_tile, position = {x = p.x + 0.5, y = p.y}}}, true)
        else
            surface.set_tiles({{name = floor_tile, position = {x = p.x - 1, y = p.y}}}, true)
        end
        -- Re-read the midpoint: set_tiles precedes creation in both rooms.
        local e = surface.create_entity({
            name = 'car',
            position = {x, area.left_top.y + ((area.right_bottom.y - area.left_top.y) * 0.5)},
            force = 'neutral',
            create_build_effect_smoke = false
        })
        e.destructible = false
        e.minable_flag = false
        e.operable = false
        e.get_inventory(defines.inventory.fuel).insert({name = 'coal', count = 1})
        if type(owner.entity) == 'boolean' then
            return
        end
        doors[e.unit_number] = owner.entity.unit_number
        owner.doors[#owner.doors + 1] = e
    end
end

return Public
