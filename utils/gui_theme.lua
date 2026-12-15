-- Player-facing Factorio GUI styles. Pure helpers: no events, state or counters.
local Ui = {
    title = {245,220,172}, active = {255,188,96}, text = {245,244,238},
    muted = {195,197,198}, dim = {164,168,170}, good = {155,204,122},
    info = {122,183,219}, danger = {249,141,116},
    inset = 'deep_frame_in_shallow_frame', surface = 'inside_shallow_frame'
}

function Ui.button(button, accent)
    button.style = 'frame_button'
    button.style.font = 'default-bold'
    button.style.font_color = accent or Ui.text
    button.style.height = 32
    button.style.horizontal_align = 'center'
    return button
end

function Ui.heading(parent, caption)
    local e = parent.add{type='label',caption=caption}
    e.style.font = 'default-bold'
    e.style.font_color = Ui.title
    return e
end

function Ui.strip(parent, caption)
    local row = parent.add{type='flow',direction='horizontal'}
    row.style.vertical_align = 'center'
    row.style.horizontal_spacing = 10
    row.style.horizontally_stretchable = true
    local title = row.add{type='label',style='frame_title',caption=caption,ignored_by_interaction=true}
    title.style.height = 28
    local fill = row.add{type='empty-widget',style='draggable_space',ignored_by_interaction=true}
    fill.style.horizontally_stretchable = true
    fill.style.height = 20
    row.drag_target = parent
    return row
end

function Ui.card(parent, name, width)
    local card = parent.add{type='frame',style=Ui.inset,name=name,direction='vertical'}
    card.style.padding = 10
    card.style.width = width
    card.style.vertically_stretchable = true
    return card
end

function Ui.fit(player, count, maximum)
    local available = math.floor(player.display_resolution.width/player.display_scale)-48
    return math.min(maximum,math.max(116,math.floor((available-(count-1)*8)/count)))
end

-- Screen positions are pixels; the top bar scales with the interface.
function Ui.top_left(player)
    return {x = 0, y = math.ceil(62 * player.display_scale)}
end

return Ui
