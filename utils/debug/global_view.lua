local Gui = require 'utils.gui'
local Model = require 'utils.debug.model'
local Color = require 'utils.color_presets'

local dump = Model.dump
local dump_text = Model.dump_text
local concat = table.concat

local Public = {}

local ignore = {tokens = true}

local header_name = Gui.uid_name()
local left_panel_name = Gui.uid_name()
local right_panel_name = Gui.uid_name()
local input_text_box_name = Gui.uid_name()
local refresh_name = Gui.uid_name()

Public.name = 'global'

local function fill_headers(left_panel)
    for key, _ in pairs(storage) do
        if not ignore[key] then
            local header = left_panel.add({type = 'flow'}).add {type = 'label', name = header_name, caption = tostring(key)}
            Gui.set_data(header, key)
        end
    end
end

local function selection_path(key)
    return concat {"storage['", key, "']"}
end

local function selection_dump(key)
    return dump(storage[key]) or 'nil'
end

Model.attach_index_view(Public, {
    header = header_name,
    left = left_panel_name,
    right = right_panel_name,
    input = input_text_box_name,
    refresh = refresh_name
}, Color, fill_headers, selection_path, selection_dump, dump_text)

return Public
