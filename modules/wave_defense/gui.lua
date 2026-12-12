local Ui = require 'utils.gui_theme'
local WD = require 'modules.wave_defense.table'
local diff=require 'maps.amap.diff'
local Gui = require 'utils.gui'

-- 波防进度条常驻顶栏（不参与折叠）：直接挂 gui.top（mod_gui_top_frame 右侧），不进 get_button_flow
local function create_gui(player)
    -- 先确保 mod_gui_top_frame 大框存在，波防条排在其右侧
    Gui.get_button_flow(player)
    local top = player.gui.top
    if top.wave_defense then
        return
    end
    local frame = top.add({type = 'frame', name = 'wave_defense'})
    -- 高度 40，与顶栏按钮（mod_gui_button 40 高）对齐
    frame.style.minimal_height = 40
    frame.style.maximal_height = 40

    local label = frame.add({type = 'label', caption = ' ', name = 'label'})
    label.style.font = 'default-bold'
    label.style.font_color = Ui.title

    local wave_number_label = frame.add({type = 'label', caption = ' ', name = 'wave_number'})
    wave_number_label.style.font = 'default-bold'
    wave_number_label.style.right_padding = 4
    wave_number_label.style.font_color = Ui.text

    local progressbar = frame.add({type = 'progressbar', name = 'progressbar', value = 0})
    progressbar.style.minimal_width = 96
    progressbar.style.maximal_width = 96
    progressbar.style.padding = -1
    progressbar.style.top_padding = 1
    progressbar.style.height = 12
    progressbar.style.color = Ui.info
    frame.style.vertical_align = 'center'

    local line = frame.add({type = 'line', direction = 'vertical'})
    line.style.left_padding = 4
    line.style.right_padding = 4

    local threat_label = frame.add({type = 'label', caption = ' ', name = 'threat', tooltip = {'wave_defense.tooltip_1'}})
    threat_label.style.font = 'default-bold'
    threat_label.style.left_padding = 4
    threat_label.style.font_color = Ui.title

    local threat_value_label = frame.add({type = 'label', caption = ' ', name = 'threat_value', tooltip = {'wave_defense.tooltip_1'}})
    threat_value_label.style.font = 'default-bold'
    threat_value_label.style.right_padding = 1
    threat_value_label.style.minimal_width = 10
    threat_value_label.style.font_color = Ui.active

    local threat_gains_label = frame.add({type = 'label', caption = ' ', name = 'threat_gains', tooltip = {'wave_defense.tooltip_2'}})
    threat_gains_label.style.font = 'default'
    threat_gains_label.style.left_padding = 1
    threat_gains_label.style.right_padding = 1
end

--display threat gain/loss per minute during last 15 minutes
local function get_threat_gain()
    local threat_log_index = WD.get('threat_log_index') or 0
    local threat_log = WD.get('threat_log') or {}
    local past_index = threat_log_index - 900
    if past_index < 1 then
        past_index = 1
    end
    -- 确保索引在有效范围内
    local current_threat = threat_log[threat_log_index] or 0
    local past_threat = threat_log[past_index] or 0
    local gain = math.floor((current_threat - past_threat) / 15)
    return gain
end

local function update_gui(player, snapshot)
    if not player.gui.top.wave_defense then
        create_gui(player)
    end
    local gui = player.gui.top.wave_defense
    if not snapshot.sampled then
        snapshot.biter_health_boost = WD.get('biter_health_boost') or 1
        snapshot.wave_number = WD.get('wave_number')
        snapshot.next_wave = WD.get('next_wave')
        snapshot.last_wave = WD.get('last_wave')
        snapshot.max_active_biters = WD.get('max_active_biters')
        snapshot.threat = WD.get('threat') or 0
        snapshot.enable_threat_log = WD.get('enable_threat_log')

        -- 敌方伤害加成（tooltip 展示用）
        local enemy = game.forces.enemy
        snapshot.melee_mod = enemy.get_ammo_damage_modifier('melee')
        snapshot.bullet_mod = enemy.get_ammo_damage_modifier('bullet')
        snapshot.beam_mod = enemy.get_ammo_damage_modifier('beam')
        snapshot.laser_mod = enemy.get_ammo_damage_modifier('laser')
        snapshot.electric_mod = enemy.get_ammo_damage_modifier('electric')
        snapshot.sampled = true
    end

    local wave_number = snapshot.wave_number
    local next_wave = snapshot.next_wave

    -- 确保所有GUI元素都存在且有效
    if not gui.label or not gui.label.valid then return end
    if not gui.wave_number or not gui.wave_number.valid then return end
    if not gui.progressbar or not gui.progressbar.valid then return end
    if not gui.threat or not gui.threat.valid then return end
    if not gui.threat_value or not gui.threat_value.valid then return end

    gui.label.caption = {'wave_defense.gui_2'}
    gui.wave_number.caption = wave_number
    if wave_number == 0 then
        gui.label.caption = {'wave_defense.gui_1'}
        local seconds = math.max(0,math.ceil((next_wave-game.tick)/60))
        gui.wave_number.caption = string.format('%02d:%02d',math.floor(seconds/60),seconds%60)
    end


    local interval = next_wave - snapshot.last_wave
    local value = 0
    if interval > 0 then
        value = 1 - (next_wave - game.tick) / interval
        if value < 0 then
            value = 0
        elseif value > 1 then
            value = 1
        end
    end
    gui.progressbar.value = value
    local remaining = math.max(0,math.ceil((next_wave-game.tick)/60))
    gui.progressbar.style.color = remaining <= 10 and Ui.active or Ui.info
    gui.progressbar.tooltip = {'wave_defense.next_time',math.floor(remaining/60),string.format('%02d',remaining%60)}

    gui.threat.caption = {'wave_defense.gui_3'}
    local threat_tooltip = {
        'wave_defense.tooltip_1',
        snapshot.biter_health_boost * 100,
        snapshot.max_active_biters,
        math.floor(snapshot.melee_mod * 100 + 0.5),
        math.floor(snapshot.bullet_mod * 100 + 0.5),
        math.floor(snapshot.beam_mod * 100 + 0.5),
        math.floor(snapshot.laser_mod * 100 + 0.5),
        math.floor(snapshot.electric_mod * 100 + 0.5),
    }
    gui.threat.tooltip = threat_tooltip
    gui.threat_value.caption = math.floor(snapshot.threat)
    gui.threat_value.tooltip = threat_tooltip

    if wave_number == 0 then
        gui.threat_gains.caption = ''
        return
    end
    if snapshot.enable_threat_log then
        if snapshot.threat_gain == nil then
            snapshot.threat_gain = get_threat_gain()
        end
        local gain = snapshot.threat_gain
        local d = wave_number / 75

        if gain >= 0 then
            gui.threat_gains.caption = ' (+' .. gain .. ')'
            local g = 255 - math.floor(gain / d)
            if g < 0 then
                g = 0
            end
            gui.threat_gains.style.font_color = {255, g, 0}
        else
            gui.threat_gains.caption = ' (' .. gain .. ')'
            local r = 255 - math.floor(math.abs(gain) / d)
            if r < 0 then
                r = 0
            end
            gui.threat_gains.style.font_color = {r, 255, 0}
        end
    end
end

return update_gui
