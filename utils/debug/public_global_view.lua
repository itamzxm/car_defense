local Gui = require 'utils.gui'
local Global = require 'utils.global'
local Token = require 'utils.token'
local Color = require 'utils.color_presets'
local Model = require 'utils.debug.model'

local dump = Model.dump
local dump_text = Model.dump_text
local concat = table.concat

local Public = {}

local header_name = Gui.uid_name()
local left_panel_name = Gui.uid_name()
local right_panel_name = Gui.uid_name()
local input_text_box_name = Gui.uid_name()
local refresh_name = Gui.uid_name()

Public.name = 'Global'

local function fill_headers(left_panel)
    local names = Global.names or {}
    for token_id, token_name in pairs(names) do
        local header = left_panel.add({type = 'flow'}).add {type = 'label', name = header_name, caption = token_name}
        Gui.set_data(header, token_id)
    end
end

local function selection_path(token_id)
    return concat {'storage.tokens[', token_id, ']'}
end

local function selection_dump(token_id)
    local id = Token.get_global(token_id)
    local content = dump(id) or 'Could not load data.'
    if content:find('function_handlers') then
        content = '{}' -- desync handler
    end
    return content
end

Model.attach_index_view(Public, {
    header = header_name,
    left = left_panel_name,
    right = right_panel_name,
    input = input_text_box_name,
    refresh = refresh_name
}, Color, fill_headers, selection_path, selection_dump, dump_text)

return Public
