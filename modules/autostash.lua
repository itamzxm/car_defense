local Ui = require 'utils.gui_theme'
-- 一键整理背包：把背包物品按「同类→空箱→同类别→混箱」次序塞进附近箱子（mewmew 件，gerkiz 改）。
-- 加载位置：maps/amap/main.lua require。
-- 机制：
--   * 触发：顶栏木箱按钮或底栏按钮（bottom_button 模式）；左键全收、右键只收矿石、CTRL+右键入炉、
--     SHIFT 系上 wagon（insert_into_furnace/wagon 由 Public setter 开，默认 false）。
--   * 找箱半径＝character_reach_distance_bonus+10（wagon 模式用 small_radius=2 小域）；
--     chest_is_valid 拒收正被机械臂喂料的箱子（含长臂四向探测），wagon 模式只填过滤槽。
--   * whitelist 在 on_init/on_configuration_changed 从 prototypes 的 mineable products 自动构建。
-- 危险面：
--   * Global.register 发（下方 this 六键）：floating_text_y_offsets 是本轮飘字偏移暂存，stash 尾部清空。
--   * 覆写 Event.on_configuration_changed 本体（文件尾）：本模块加载后该函数被换成只重建 whitelist——
--     本件加载很晚、现网无人再注册该事件，但续写代码禁用此写法。
--   * SHIFT+wagon 分支调用的 insert_into_wagon/insert_into_wagon_filtered 在文件内不存在（只有 Public 方法）：
--     开 wagon 模式即 nil 调用，别开、别学。

local Global = require 'utils.global'
local Event = require 'utils.event'
local BottomFrame = require 'comfy_panel.bottom_frame'
local Gui = require 'utils.gui'
local print_color = {r = 120, g = 255, b = 0}
local floor = math.floor

Gui.allow_player_to_toggle_top_element_visibility('auto_stash')

local this = {
    floating_text_y_offsets = {},
    whitelist = {},
    insert_into_furnace = false,
    insert_into_wagon = false,
    bottom_button = false,
    small_radius = 2
}

local Public = {}

Global.register(
    this,
    function(t)
        this = t
    end
)

local function create_floaty_text(surface, position, name, count)
    if this.floating_text_y_offsets[position.x .. '_' .. position.y] then
        this.floating_text_y_offsets[position.x .. '_' .. position.y] = this.floating_text_y_offsets[position.x .. '_' .. position.y] - 0.5
    else
        this.floating_text_y_offsets[position.x .. '_' .. position.y] = 0
    end

    if not surface.valid then return end

    for _, player in pairs(game.connected_players) do
        if player.physical_surface_index == surface.index then
            player.create_local_flying_text(
                {
                    position = {
                        position.x,
                        position.y + this.floating_text_y_offsets[position.x .. '_' .. position.y]
                    },
                    text = {'', '-', count, ' ', prototypes.item[name].localised_name},
                    color = {r = 255, g = 255, b = 255}
                }
            )
        end
    end
end

local function chest_is_valid(chest, inventory)
    if chest.type == 'cargo-wagon' then
        local t = {}
        local chest_inventory = chest.get_inventory(defines.inventory.cargo_wagon)
        local contents = inventory.get_contents()
    inventory = {}
    for _, item_data in pairs(contents) do
        inventory[item_data.name] = item_data.count
    end
        for index = 1, 40 do
            if chest_inventory.get_filter(index) ~= nil then
                local n = chest_inventory.get_filter(index)
                if inventory[n] then
                    if (t[n] and t[n].valid) then
                        t[n].count = inventory[n]
                    else
                        t[n] = {count = inventory[n], valid = true}
                    end
                end
            end
        end

        if not next(t) then
            return false, {}
        end

        return true, t
    end

    for _, e in pairs(
        chest.surface.find_entities_filtered(
            {
                type = {'inserter', 'loader'},
                area = {{chest.position.x - 1, chest.position.y - 1}, {chest.position.x + 1, chest.position.y + 1}}
            }
        )
    ) do
        if e.name ~= 'long-handed-inserter' then
            if e.position.x == chest.position.x then
                if e.direction == 0 or e.direction == 16 then
                    return false
                end
            end
            if e.position.y == chest.position.y then
                if e.direction == 8 or e.direction == 24 then
                    return false
                end
            end
        end
    end

    local i1 = chest.surface.find_entity('long-handed-inserter', {chest.position.x - 2, chest.position.y})
    if i1 then
        if i1.direction == 8 or i1.direction == 24 then
            return false
        end
    end
    local i2 = chest.surface.find_entity('long-handed-inserter', {chest.position.x + 2, chest.position.y})
    if i2 then
        if i2.direction == 8 or i2.direction == 24 then
            return false
        end
    end

    local i3 = chest.surface.find_entity('long-handed-inserter', {chest.position.x, chest.position.y - 2})
    if i3 then
        if i3.direction == 0 or i3.direction == 16 then
            return false
        end
    end
    local i4 = chest.surface.find_entity('long-handed-inserter', {chest.position.x, chest.position.y + 2})
    if i4 then
        if i4.direction == 0 or i4.direction == 16 then
            return false
        end
    end

    return true
end

local function sort_entities_by_distance(position, entities, distances)
    local t = {}
    local distance
    local index
    local size_of_entities = #entities
    if size_of_entities < 2 then
        return
    end

    for slot, entity in pairs(entities) do
        distance = distances and distances[slot]
            or (entity.position.x - position.x) ^ 2 + (entity.position.y - position.y) ^ 2
        index = floor(distance) + 1
        if not t[index] then
            t[index] = {}
        end
        table.insert(t[index], entity)
    end

    local i = 0
    for _, range in pairs(t) do
        for _, entity in pairs(range) do
            i = i + 1
            entities[i] = entity
        end
    end
end

local STASH_INSERTER_TYPES = {'inserter', 'loader'}

local function get_nearby_chests(player, a, furnace, wagon, ordinary_position)
    local r = player.force.character_reach_distance_bonus + 10
    local r_square = r * r
    local chests = {}
    local size_of_chests = 0
    local area = a or {{player.physical_position.x - r, player.physical_position.y - r}, {player.physical_position.x + r, player.physical_position.y + r}}

    local container_type = {'container', 'logistic-container'}
    local containers = {}
    local i = 0

    if furnace then
        container_type = {'furnace','mining-drill'}
    end
    if wagon then
        container_type = {'cargo-wagon'}
    end

    local surface = player.physical_surface
    local nearby = surface.find_entities_filtered({type = container_type, area = area, force = 'player'})
    local distances, min_x, min_y, max_x, max_y
    if ordinary_position then
        distances = {}
        local first, second
        for _, e in pairs(nearby) do
            local pos = e.position
            local distance = (ordinary_position.x - pos.x) ^ 2 + (ordinary_position.y - pos.y) ^ 2
            if distance <= r_square then
                i = i + 1
                containers[i], distances[i] = e, distance
                if i == 1 then
                    first = pos
                elseif i == 2 then
                    second = pos
                elseif i == 3 then
                    min_x, max_x = math.min(first.x, second.x, pos.x), math.max(first.x, second.x, pos.x)
                    min_y, max_y = math.min(first.y, second.y, pos.y), math.max(first.y, second.y, pos.y)
                else
                    min_x, max_x = math.min(min_x, pos.x), math.max(max_x, pos.x)
                    min_y, max_y = math.min(min_y, pos.y), math.max(max_y, pos.y)
                end
            end
        end
    else
        for _, e in pairs(nearby) do
            if ((player.physical_position.x - e.position.x) ^ 2 + (player.physical_position.y - e.position.y) ^ 2) <= r_square then
                i = i + 1
                containers[i] = e
            end
        end
    end
    if #containers <= 0 then
        if is_mod_loaded('Krastorio2') then
            distances = nil
            for _, e in pairs(player.physical_surface.find_entities_filtered({type = 'assembling-machine', area = area, force = 'player'})) do
                if ((player.physical_position.x - e.position.x) ^ 2 + (player.physical_position.y - e.position.y) ^ 2) <= r_square then
                    i = i + 1
                    containers[i] = e
                end
            end
        end
    end

    sort_entities_by_distance(ordinary_position or player.physical_position, containers, distances)
    for _, entity in pairs(containers) do
        size_of_chests = size_of_chests + 1
        chests[size_of_chests] = entity
    end

    if min_x then
        local pad = 2.5
        return chests, {{min_x - pad, min_y - pad}, {max_x + pad, max_y + pad}}, surface
    end
    return chests
end

local function does_inventory_contain_item_type(inventory, item_subgroup)
    local contents = inventory.get_contents()
    for _, item_data in pairs(contents) do
        local name = item_data.name
        local t = prototypes.item[name]
        if t and t.subgroup.name == item_subgroup then
            return true
        end
    end
    return false
end

local function insert_to_furnace(player_inventory, chests, name, count)
    local try = 0

    local to_insert = floor(count / #chests)
    if to_insert <= 0 then
        if count > 0 then
            to_insert = count
        else
            return
        end
    end

    local variate = count % #chests
    local chests_available = #chests
    local tries = #chests

    ::retry::

    --Attempt to store into furnaces.
    for _, chest in pairs(chests) do
        local chest_inventory
        if chest.type == 'assembling-machine' then
            chest_inventory = chest.get_inventory(defines.inventory.crafter_input)
        elseif chest.type == 'mining-drill' then 
            chest_inventory = chest.get_inventory(defines.inventory.fuel)
         
        else
            chest_inventory = chest.get_inventory(defines.inventory.crafter_input)
        end
        local amount = to_insert
        if variate > 0 then
            amount = amount + 1
            variate = variate - 1
        end
        if amount <= 0 then
            return
        end

        if chest_inventory then
            if (chest.type == 'furnace' or chest.type == 'assembling-machine' or chest.type == 'mining-drill')  then
                if name == 'stone' then
                    local valid_to_insert = (amount % 2 == 0)
                    if valid_to_insert then
                        if chest_inventory.can_insert({name = name, count = amount}) then
                            local inserted_count = chest_inventory.insert({name = name, count = amount})
                            player_inventory.remove({name = name, count = inserted_count})
                            create_floaty_text(chest.surface, chest.position, name, inserted_count)
                            count = count - inserted_count
                            if count <= 0 then
                                return
                            end
                        end
                    else
                        try = try + 1
                        if try <= tries then
                            chests_available = chests_available - 1
                            to_insert = floor(count / chests_available)
                            variate = count % chests_available
                            goto retry
                        end
                    end
                else
                    
                    if chest_inventory.can_insert({name = name, count = amount}) then
                        local inserted_count = chest_inventory.insert({name = name, count = amount})
                        player_inventory.remove({name = name, count = inserted_count})
                        create_floaty_text(chest.surface, chest.position, name, inserted_count)
                        count = count - inserted_count
                        if count <= 0 then
                            return
                        end
                    end
                end
            end
        end
    end

    to_insert = floor(count / #chests)
    variate = count % #chests

    for _, chest in pairs(chests) do -- fuel
        if chest.type == 'furnace' or chest.type == 'assembling-machine' then
            local amount = to_insert
            if variate > 0 then
                amount = amount + 1
                variate = variate - 1
            end
            if amount <= 0 then
                return
            end
            local chest_inventory = chest.get_inventory(defines.inventory.chest)
            if chest_inventory and chest_inventory.can_insert({name = name, count = amount}) then
                local inserted_count = chest_inventory.insert({name = name, count = amount})
                player_inventory.remove({name = name, count = inserted_count})
                create_floaty_text(chest.surface, chest.position, name, inserted_count)
                count = count - inserted_count
                if count <= 0 then
                    return
                end
            end
        end
    end
end

local chest_types = {
    ['container'] = true,
    ['logistic-container'] = true,
    ['linked-chest'] = true
}

local function contains_same_item(inventory, stack)
    return inventory.find_item_stack(stack.name)
end

local function is_empty(inventory)
    return inventory.is_empty()
end

local function contains_same_subgroup(inventory, _, subgroup)
    return does_inventory_contain_item_type(inventory, subgroup)
end

local function stash_pass(stack, chests, name, accepts, rule_data)
    for _, chest in pairs(chests) do
        if chest_types[chest.type] then
            local inventory = chest.get_inventory(defines.inventory.chest)
            -- The final mixed pass has no extra rule and retains its required inventory.
            if (inventory or not accepts) and inventory.can_insert(stack)
                and (not accepts or accepts(inventory, stack, rule_data)) then
                local inserted = inventory.insert(stack)
                stack.count = stack.count - inserted
                create_floaty_text(chest.surface, chest.position, name, inserted)
                if stack.count <= 0 then return true end
            end
        end
    end
end

local function insert_item_into_chest(stack, chests, filtered_chests, name)
    if stash_pass(stack, chests, name, contains_same_item)
        or stash_pass(stack, filtered_chests, name, is_empty) then
        return
    end

    local subgroup = prototypes.item[name].subgroup.name
    if subgroup and stash_pass(stack, filtered_chests, name, contains_same_subgroup, subgroup) then
        return
    end

    stash_pass(stack, filtered_chests, name)
end

local function auto_stash(player, event)
    local button = event.button
    local ctrl = event.control
    local shift = event.shift
    if not player.character then
        player.print('It seems that you are not in the realm of the living.', print_color)
        return
    end
    if not player.character.valid then
        player.print('It seems that you are not in the realm of the living.', print_color)
        return
    end
    local inventory = player.get_main_inventory()
    if inventory.is_empty() then
        player.print('Inventory is empty.', print_color)
        return
    end

    local chests, inserter_area, inserter_surface
    local r = this.small_radius
    if ctrl then
        if button == defines.mouse_button_type.right and this.insert_into_furnace then
            chests = get_nearby_chests(player, nil, true, false)
        end
    elseif shift then
        if button == defines.mouse_button_type.right and this.insert_into_wagon or button == defines.mouse_button_type.left and this.insert_into_wagon then
            local area = {{player.physical_position.x - r, player.physical_position.y - r},
                {player.physical_position.x + r, player.physical_position.y + r}}
            chests = get_nearby_chests(player, area, false, true)
        end
    else
        local pos = player.physical_position
        local area = {{pos.x - r, pos.y - r}, {pos.x + r, pos.y + r}}
        chests, inserter_area, inserter_surface = get_nearby_chests(player, area, false, false, pos)
    end

    if not chests or not chests[1] then
        player.print('No valid nearby containers found.', print_color)
        return
    end

    local furnaceList = {
        ['coal'] = 0,
        ['iron-ore'] = 0,
        ['copper-ore'] = 0,
        ['stone'] = 0,
        ['uranium-ore'] = 0
    }

    local inventory_size = #inventory
    if not ctrl and not shift and inventory_size >= 1024
        and (button == defines.mouse_button_type.left or button == defines.mouse_button_type.right) then
        local has_stash_item = false
        for _, item in pairs(inventory.get_contents()) do
            if furnaceList[item.name] then
                has_stash_item = true
                break
            end
        end
        if not has_stash_item then
            this.floating_text_y_offsets = {}
            return
        end
    end

    local no_inserters = inserter_area and inserter_surface.count_entities_filtered{
        type = STASH_INSERTER_TYPES,
        area = inserter_area,
        limit = 1
    } == 0

    local filtered_chests = {}
    for _, e in pairs(chests) do
        if no_inserters or chest_is_valid(e) then
            filtered_chests[#filtered_chests + 1] = e
        end
    end

    this.floating_text_y_offsets = {}

    for i = inventory_size, 1, -1 do
        if not inventory[i].valid_for_read then
            goto continue
        end
        local name = inventory[i].name
        local is_resource = this.whitelist[name]

        if furnaceList[name] then
            if ctrl and this.insert_into_furnace then
                if button == defines.mouse_button_type.right then
                    if is_resource then
                        furnaceList[name] = (furnaceList[name] or 0) + inventory[i].count
                    end
                end
            elseif shift and this.insert_into_wagon then
                if button == defines.mouse_button_type.right then
                    if is_resource then
                        insert_into_wagon(inventory[i], chests, name)
                    end
                end
                if button == defines.mouse_button_type.left then
                    insert_into_wagon_filtered(inventory[i], chests, name)
                end
            elseif button == defines.mouse_button_type.right then
                if is_resource then
                    insert_item_into_chest(inventory[i], chests, filtered_chests, name)
                end
            elseif button == defines.mouse_button_type.left then
                insert_item_into_chest(inventory[i], chests, filtered_chests, name)
            end
        end
        ::continue::
    end
    for furnaceName, furnaceCount in pairs(furnaceList) do
        insert_to_furnace(inventory, chests, furnaceName, furnaceCount)
    end

    local c = this.floating_text_y_offsets
    for k, _ in pairs(c) do
        this.floating_text_y_offsets[k] = nil
    end
end

local function create_gui_button(player)
    if Gui.get_button_flow(player).auto_stash then
        return
    end
    local tooltip
    if this.insert_into_furnace and this.insert_into_wagon then
        tooltip =
            'Sort your inventory into nearby chests.\nLMB: Everything, excluding quickbar items.\nRMB: Only ores to nearby chests, excluding quickbar items.\nCTRL+RMB: Fill nearby furnaces.\nSHIFT+LMB: Everything onto filtered slots to wagon.\nSHIFT+RMB: Only ores to wagon'
    elseif this.insert_into_furnace then
        tooltip =  {'amap.button_info'}
              elseif this.insert_into_wagon then
        tooltip =
            'Sort your inventory into nearby chests.\nLMB: Everything, excluding quickbar items.\nRMB: Only ores to nearby chests, excluding quickbar items.\nSHIFT+LMB: Everything onto filtered slots to wagon.\nSHIFT+RMB: Only ores to wagon'
    else
        tooltip = 'Sort your inventory into nearby chests.\nLMB: Everything, excluding quickbar items.\nRMB: Only ores to nearby chests, excluding quickbar items.'
    end
    if this.bottom_button then
        local data = BottomFrame.get('bottom_quickbar_button')
        -- save it for later use
        data.tooltip = tooltip
        data.sprite = 'item/wooden-chest'

        if data[player.index] then
            data = data[player.index]
            if data.frame and data.frame.valid then
                data.frame.sprite = 'item/wooden-chest'
                data.frame.tooltip = tooltip
            end
        end
    else
        local b =
            Gui.add_top_element(
            player,
            {
                type = 'sprite-button',
                sprite = 'item/wooden-chest',
                name = 'auto_stash',
                tooltip = tooltip
            }
        )
        b.style.font_color = Ui.good
        b.style.font = 'heading-1'
        b.style.minimal_height = 40
        b.style.maximal_width = 40
        b.style.minimal_width = 38
        b.style.maximal_height = 38
        b.style.padding = 1
        b.style.margin = 0
    end
end

local function do_whitelist()
    local resources = prototypes.entity
    this.whitelist = {}
    for k, _ in pairs(resources) do
        if resources[k] and resources[k].type == 'resource' and resources[k].mineable_properties then
            if resources[k].mineable_properties.products[1] then
                local r = resources[k].mineable_properties.products[1].name
                this.whitelist[r] = true
            elseif resources[k].mineable_properties.products[2] then
                local r = resources[k].mineable_properties.products[2].name
                this.whitelist[r] = true
            end
        end
    end
end

local function on_player_joined_game(event)
    create_gui_button(game.players[event.player_index])
end

local function on_gui_click(event)
    if not event.element then
        return
    end
    if not event.element.valid then
        return
    end
    local player = game.players[event.player_index]
    local name = 'auto_stash'
    if this.bottom_button then
        local data = BottomFrame.get('bottom_quickbar_button')
        if data[player.index] then
            data = data[player.index]
            name = data.name
        end
    end

    if event.element.name == name then
        auto_stash(player, event)
    end
end

function Public.insert_into_furnace(value)
    if value then
        this.insert_into_furnace = value
    else
        this.insert_into_furnace = false
    end
end

function Public.insert_into_wagon(value)
    if value then
        this.insert_into_wagon = value
    else
        this.insert_into_wagon = false
    end
end

function Public.bottom_button(value)
    if value then
        this.bottom_button = value
    else
        this.bottom_button = false
    end
end

Event.on_configuration_changed = function()
    do_whitelist()
    log('[Autostash] on_configuration_changed was called, rebuilding resource whitelist.')
end

Event.on_init(do_whitelist)
Event.add(defines.events.on_player_joined_game, on_player_joined_game)
Event.add(defines.events.on_gui_click, on_gui_click)

return Public
