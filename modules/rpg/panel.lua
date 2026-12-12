-- Shared by the RPG window and its small casting strip. No event registrations here.
local Panel = {}
local white, gray = {255,255,255}, {185,185,185}
function Panel.label(parent, caption, width, bold, tip, name)
    local e = parent.add{type='label', name=name, caption=caption, tooltip=tip}
    e.style.font = bold and 'default-bold' or 'default'
    e.style.font_color = bold and white or gray
    if width then e.style.width = width end
    e.style.vertical_align = 'center'
    return e
end

function Panel.button(parent, name, caption, width, tip)
    local b = parent.add{type='sprite-button', name=name, caption=caption, tooltip=tip}
    b.style.size = {width, 30}
    b.style.font = 'default-bold'
    b.style.font_color = white
    b.style.padding = 0
    return b
end

-- A solid scene sprite behind native widgets. The negative margin cancels its
-- height in the vertical flow. Only the title strip handles dragging.
function Panel.frame(player, name, width, height, location)
    local f = player.gui.screen.add{type='frame', name=name, style='invisible_frame', direction='vertical'}
    f.style.size = {width,height}
    local plate = f.add{type='sprite', sprite='file/png/rpg-black.png', ignored_by_interaction=true}
    plate.style.size = {width,height}
    plate.style.stretch_image_to_widget_size = true
    plate.style.bottom_margin = -height
    f.location = location
    return f
end

-- Keep user placement when possible. Only move a window when the two overlap.
function Panel.separate(player, main, dock)
    if not main or not dock then return end
    local a,b = main.location,dock.location
    local s,w = player.display_scale,player.display_resolution.width
    local mw,dw = math.ceil(main.style.minimal_width*s),math.ceil(dock.style.minimal_width*s)
    if a.x+mw<=b.x or b.x+dw<=a.x or a.y+main.style.minimal_height*s<=b.y or b.y+dock.style.minimal_height*s<=a.y then return end
    if w>=mw+dw+8 then
        local gap = math.min(14,math.floor((w-mw-dw)/3))
        main.location = {x=math.min(a.x,w-dw-mw-2*gap),y=a.y}
        dock.location = {x=w-dw-gap,y=b.y}
    end
end

function Panel.title(f, caption, width, close)
    local bar = f.add{type='flow', direction='horizontal'}
    bar.style.margin = {8,12,4,12}
    bar.style.vertical_align = 'center'
    local grip = bar.add{type='flow',direction='horizontal'}
    grip.drag_target = f
    grip.style.width = width
    local text = Panel.label(grip,caption,nil,true)
    text.ignored_by_interaction = true
    text.style.font = 'default-large-bold'
    text.style.height = 30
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

function Panel.slot_status(slots, state)
    if not slots then return end
    for _,item in ipairs(slots) do
        local gap = math.ceil(item.cost-state.mana)
        local label = item.label
        local caption = gap>0 and {'rpg_gui.ui_missing',gap} or {'rpg_gui.ui_cost',item.cost}
        if state.level < item.level then caption = {'rpg_gui.ui_level',item.level} end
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
    info.status.caption = {'rpg_gui.'..reason,value}
end
return Panel
