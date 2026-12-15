local Ui = require 'utils.gui_theme'
-- Shared by the RPG window and its small casting strip. No event registrations here.
local Panel = {}
local white, gray = Ui.text, {200,201,200}
Panel.heading = Ui.title
Panel.active = Ui.active
Panel.health = Ui.good
Panel.mana = Ui.info
Panel.neutral = {190,192,194}
function Panel.label(parent, caption, width, bold, tip, name)
    local e = parent.add{type='label', name=name, caption=caption, tooltip=tip}
    e.style.font = bold and 'default-bold' or 'default'
    e.style.font_color = bold and white or gray
    if width then e.style.width = width end
    e.style.vertical_align = 'center'
    return e
end

function Panel.button(parent, name, caption, width, tip)
    local b = parent.add{type='sprite-button', name=name, style='frame_button', caption=caption, tooltip=tip}
    b.style.size = {width, 30}
    b.style.font = 'default-bold'
    b.style.font_color = white
    b.style.padding = 0
    return b
end

function Panel.frame(player, name, width, height, location)
    local f = player.gui.screen.add{type='frame', name=name, direction='vertical'}
    f.style.size = {width,height}
    f.style.padding = {6,8,8,8}
    f.location = location
    return f
end

-- Let the engine draw seams, shadows and focus states at the player's UI scale.
function Panel.section(parent, width, height, deep)
    local box = parent.add{type='frame', direction='vertical',
        style=deep and 'deep_frame_in_shallow_frame' or 'inside_shallow_frame'}
    box.style.size = {width,height}
    box.style.padding = {8,10}
    local content = box.add{type='flow', direction='vertical'}
    content.style.vertical_spacing = 4
    return content
end

function Panel.shield(data, grid)
    local equipped = not not grid
    if data.shield_separator and data.shield_equipped ~= equipped then
        data.shield_equipped = equipped
        data.shield_separator.caption = equipped and '/' or ''
        data.shield_label.tooltip = {equipped and 'rpg_gui.shield_tooltip' or 'rpg_gui.shield_no_shield'}
        data.shield.tooltip = {equipped and 'rpg_gui.shield_current' or 'rpg_gui.shield_no_armor'}
        data.shield_max.tooltip = {equipped and 'rpg_gui.shield_max' or 'rpg_gui.shield_no_armor'}
        data.shield_meter.tooltip = data.shield_label.tooltip
    end
    data.shield.caption = grid and math.floor(grid.shield) or '—'
    data.shield_max.caption = grid and math.floor(grid.max_shield) or '—'
    Panel.fill(data.shield_meter,grid and grid.shield or 0,grid and grid.max_shield or 0)
end

function Panel.fill(bar, current, maximum)
    if bar then
        bar.value = maximum > 0 and math.min(1,math.max(0,current/maximum)) or 0
    end
end

-- Keep user placement when possible. Only move a window when the two overlap.
function Panel.separate(player, main, dock)
    if not main or not dock then return end
    local a,b = main.location,dock.location
    local s,w = player.display_scale,player.display_resolution.width
    local aw,ah = main.style.minimal_width,main.style.minimal_height
    local bw,bh = dock.style.minimal_width,dock.style.minimal_height
    -- Older saved frames may not have explicit minimum dimensions. Keep their placement.
    if not (aw and ah and bw and bh) then return end
    local mw,dw = math.ceil(aw*s),math.ceil(bw*s)
    if a.x+mw<=b.x or b.x+dw<=a.x or a.y+ah*s<=b.y or b.y+bh*s<=a.y then return end
    if w>=mw+dw+8 then
        local gap = math.min(14,math.floor((w-mw-dw)/3))
        main.location = {x=math.min(a.x,w-dw-mw-2*gap),y=a.y}
        dock.location = {x=w-dw-gap,y=b.y}
    end
end

function Panel.title(f, caption, width, close)
    local bar = f.add{type='flow', direction='horizontal'}
    bar.style.vertical_align = 'center'
    bar.style.horizontal_spacing = 6
    local grip = bar.add{type='flow',direction='horizontal'}
    grip.drag_target = f
    grip.style.width = width
    grip.style.vertical_align = 'center'
    grip.style.horizontal_spacing = 10
    local text = grip.add{type='label',style='frame_title',caption=caption,ignored_by_interaction=true}
    text.style.left_margin = 4
    local handle = grip.add{type='empty-widget',style='draggable_space',ignored_by_interaction=true}
    handle.style.height = 22
    handle.style.horizontally_stretchable = true
    if close then Panel.button(bar,close,'×',30) end
    return bar
end

function Panel.resource_line(parent, spell)
    local info = parent.add{type='flow',direction='horizontal',name='resources'}
    info.style.vertical_align = 'center'
    Panel.label(info,'',nil,true,nil,'fish')
    Panel.label(info,'',nil,false,nil,'status')
    Panel.set_cost(info, spell)
    return info
end

function Panel.set_cost(info, spell)
    info.tags = spell and {cost=spell.mana_cost, level=spell.level} or {}
end

-- The active spell is an ID, not a slot. Only mark a slot when the match is unique.
function Panel.active_slot(state)
    local found
    for n=1,3 do
        if state['dropdown_select_index'..n] == state.dropdown_select_index then
            if found then return nil end
            found = n
        end
    end
    return found
end

function Panel.slot_status(slots, state)
    if not slots then return end
    for _,item in ipairs(slots) do
        local gap = math.ceil(item.cost-state.mana)
        local label = item.label
        local caption = gap>0 and {'rpg_gui.ui_missing',gap} or {'rpg_gui.ui_cost',item.cost}
        if state.level < item.level then caption = {'rpg_gui.ui_level',item.level} end
        label.style.font_color = item.selected and Panel.active or
            ((gap>0 or state.level<item.level) and Panel.heading or gray)
        label.caption = item.selected and {'',{'rpg_gui.ui_current'},'  ',caption} or caption
    end
end

function Panel.resources(info, state, fish)
    if not info then return end
    local spec = info.tags
    local reason, value
    if not spec.cost then reason = 'spell_zone_unset'
    elseif not state.enable_entity_spawn then reason = 'ui_disabled'
    elseif state.level < spec.level then reason,value = 'ui_level',spec.level
    elseif fish < 1 then reason = 'ui_no_fish'
    elseif state.mana < spec.cost then reason,value = 'ui_missing',math.ceil(spec.cost-state.mana)
    elseif state.last_spawned >= game.tick then reason = 'ui_cooling'
    else reason = 'ui_ready' end
    info.fish.caption = {'rpg_gui.ui_fish',fish}
    info.status.style.font_color = reason=='ui_ready' and Panel.health or Panel.heading
    info.status.caption = {'rpg_gui.'..reason,value}
end
return Panel
