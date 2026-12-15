local Gui = require 'utils.gui'
local table = require 'utils.table'

local gui_names = Gui.names
local type = type
local concat = table.concat
local inspect = table.inspect
local pcall = pcall
local loadstring = loadstring
local rawset = rawset

local Public = {}

local luaObject = {'{', nil, ", name = '", nil, "'}"}
local luaPlayer = {"{LuaPlayer, name = '", nil, "', index = ", nil, '}'}
local luaEntity = {"{LuaEntity, name = '", nil, "', unit_number = ", nil, '}'}
local luaGuiElement = {"{LuaGuiElement, name = '", nil, "'}"}

local function get(obj, prop)
    return obj[prop]
end

local function get_name_safe(obj)
    local s, r = pcall(get, obj, 'name')
    if not s then
        return 'nil'
    else
        return r or 'nil'
    end
end

local function get_lua_object_type_safe(obj)
    local s, r = pcall(get, obj, 'help')

    if not s then
        return
    end

    return r():match('Lua%a+')
end

local function inspect_process(item)
    if type(item) ~= 'table' or type(item.__self) ~= 'userdata' then
        return item
    end

    local suc, valid = pcall(get, item, 'valid')
    if not suc then
        -- no 'valid' property
        return get_lua_object_type_safe(item) or '{NoHelp LuaObject}'
    end

    if not valid then
        return '{Invalid LuaObject}'
    end

    local obj_type = get_lua_object_type_safe(item)
    if not obj_type then
        return '{NoHelp LuaObject}'
    end

    if obj_type == 'LuaPlayer' then
        luaPlayer[2] = item.name or 'nil'
        luaPlayer[4] = item.index or 'nil'

        return concat(luaPlayer)
    elseif obj_type == 'LuaEntity' then
        luaEntity[2] = item.name or 'nil'
        luaEntity[4] = item.unit_number or 'nil'

        return concat(luaEntity)
    elseif obj_type == 'LuaGuiElement' then
        local name = item.name
        luaGuiElement[2] = gui_names and gui_names[name] or name or 'nil'

        return concat(luaGuiElement)
    else
        luaObject[2] = obj_type
        luaObject[4] = get_name_safe(item)

        return concat(luaObject)
    end
end

local inspect_options = {process = inspect_process}
function Public.dump(data)
    return inspect(data, inspect_options)
end
local dump = Public.dump

function Public.dump_ignore_builder(ignore)
    local function process(item)
        if ignore[item] then
            return nil
        end

        return inspect_process(item)
    end

    local options = {process = process}
    return function(data)
        return inspect(data, options)
    end
end

function Public.dump_function(func)
    local res = {'upvalues:\n'}

    local i = 1
    while true do
        local n, v = debug.getupvalue(func, i)

        if n == nil then
            break
        elseif n ~= '_ENV' then
            res[#res + 1] = n
            res[#res + 1] = ' = '
            res[#res + 1] = dump(v)
            res[#res + 1] = '\n'
        end

        i = i + 1
    end

    return concat(res)
end

function Public.dump_text(text, player)
    local func = loadstring('return ' .. text)
    if not func then
        return false
    end

    rawset(game, 'player', player)

    local suc, var = pcall(func)

    rawset(game, 'player', nil)

    if not suc then
        return false
    end

    local dvar = dump(var)
    if dvar:find('function_handlers') then
        dvar = '{}' -- desync handler
    end

    return true, dvar
end

-- Shared presentation for the two indexes. The original pages still own
-- their UID calls, data sources, selection paths and filters.
function Public.attach_index_view(page, names, Color, fill_headers, selection_path, selection_dump, dump_text)
    function page.show(container)
        local main_flow = container.add {type = 'flow', direction = 'horizontal'}
        local left_panel = main_flow.add {type = 'scroll-pane', name = names.left}
        local left_panel_style = left_panel.style
        left_panel_style.width = 300
        fill_headers(left_panel)

        local right_flow = main_flow.add {type = 'flow', direction = 'vertical'}
        local right_top_flow = right_flow.add {type = 'flow', direction = 'horizontal'}
        local input_text_box = right_top_flow.add {type = 'text-box', name = names.input}
        local input_text_box_style = input_text_box.style
        input_text_box_style.horizontally_stretchable = true
        input_text_box_style.height = 32
        input_text_box_style.maximal_width = 1000

        local refresh_button = right_top_flow.add {
            type = 'sprite-button',
            name = names.refresh,
            sprite = 'utility/reset',
            tooltip = {'amap.debug_refresh'}
        }
        local refresh_button_style = refresh_button.style
        refresh_button_style.width = 32
        refresh_button_style.height = 32

        local right_panel = right_flow.add {type = 'text-box', name = names.right}
        right_panel.read_only = true
        right_panel.selectable = true
        local right_panel_style = right_panel.style
        right_panel_style.vertically_stretchable = true
        right_panel_style.horizontally_stretchable = true
        right_panel_style.maximal_width = 1000
        right_panel_style.maximal_height = 1000

        local data = {
            right_panel = right_panel,
            input_text_box = input_text_box,
            selected_header = nil
        }
        Gui.set_data(input_text_box, data)
        Gui.set_data(left_panel, data)
        Gui.set_data(refresh_button, data)
    end

    Gui.on_click(names.header, function(event)
        local element = event.element
        local key = Gui.get_data(element)
        local left_panel = element.parent.parent
        local data = Gui.get_data(left_panel)
        if not data then return end

        local right_panel = data.right_panel
        local selected_header = data.selected_header
        local input_text_box = data.input_text_box
        if selected_header then selected_header.style.font_color = Color.white end
        element.style.font_color = Color.orange
        data.selected_header = element
        input_text_box.text = selection_path(key)
        input_text_box.style.font_color = Color.black
        right_panel.text = selection_dump(key)
    end)

    local function update_dump(text_input, data, player)
        local suc, output = dump_text(text_input.text, player)
        if not suc then
            text_input.style.font_color = Color.red
        else
            text_input.style.font_color = Color.black
            data.right_panel.text = output
        end
    end

    Gui.on_text_changed(names.input, function(event)
        local element = event.element
        local data = Gui.get_data(element)
        update_dump(element, data, event.player)
    end)

    Gui.on_click(names.refresh, function(event)
        local element = event.element
        local data = Gui.get_data(element)
        if not data then return end
        update_dump(data.input_text_box, data, event.player)
    end)
end

return Public
