local Ui = require 'utils.gui_theme'
-- tianfu.lua —— 天赋系统核心：职业选择＋5 选 1 抽选（choise_zhiye/choise_skill，刷新递增计价）、黑名单、
-- 被动天赋每 tick 轮询生效（on_tick）、护盾（饮血剑/护身符）与天使免死的死亡拦截、胶囊触发、击杀/受击类被动。
-- 加载位置：require 'maps.amap.tianfu'＝amap/main.lua（reset_table 链）、diff.lua（/itam 命令）、gui.lua（面板）。
-- 危险面：本文件零 Token.register / 零 Global.register（状态全挂 tianfu_table 与 amap.table，注册序零影响）；
--   事件注册：on_nth_tick(1) 被动轮询（全库最高频面之一，新增判断先掂量代价）、on_nth_tick(40) 圣光重击、
--   on_nth_tick(600) 每 10 秒习得新天赋；Event.add 约 11 处，其中 on_player_mined_entity / on_entity_damaged
--   带第三参 filters＝存量冻结面（on_entity_damaged 属 3 处受保护注册之一），不许增删过滤器；
--   storage 形态：tianfu_enabled / skill / skill_owners / 天赋专属护盾与无敌期表（TPT 与 WPT 两边都落字段）。
local Event = require 'utils.event'
local Loot = require 'maps.amap.loot'
local rpgtable = require 'modules.rpg.table'
local RPG = require 'modules.rpg.core'
local TPT = require 'maps.amap.tianfu_table'
local tianfu_once_skill = require 'maps.amap.tianfu_once_skill'
local tianfu_time_skill = require 'maps.amap.tianfu_time_skill'
local tianfu_trigger_skill = require 'maps.amap.tianfu_trigger_skill'
local Public = {}
local WPT = require 'maps.amap.table'
local WD = require 'modules.wave_defense.table'
local World = require 'maps.amap.world.framework'
local TianfuQuality = require 'maps.amap.tianfu_quality'
local Schedule = require 'maps.amap.tianfu_schedule'
local Runtime = require 'maps.amap.tianfu_runtime'
local Selection = require 'maps.amap.tianfu_selection'
local Effects = require 'maps.amap.tianfu_effects'

-- ===== 天赋刷新（5选1重抽）=====
-- 首刷 TIANFU_REFRESH_BASE_COST 金币，本次选择期内每刷一次 +TIANFU_REFRESH_COST_STEP，
-- 选完天赋（新一轮 choise_skill）后自动重置回首刷价
local TIANFU_REFRESH_BASE_COST = 10000
local TIANFU_REFRESH_COST_STEP = 5000

-- 触发类必须显式启用。抽选时禁用过的卡也算已学习。
function Public.is_learned(player, skill_id)
    return Runtime.enabled_for(WPT.get(), player.index)[skill_id] == true
end

function Public.has_learned(player, skill_id)
    return Runtime.enabled_for(WPT.get(), player.index)[skill_id] ~= nil
end

local deal_damage_with_floating_text = Effects.direct(WPT, false)
local function is_gui_visible(element)
    if not element or not element.valid then
        return false
    end

    local screen = element.parent or element

    if screen.valid then
        local visible = screen.visible
        return visible
    end

    return false
end

local function random_k(player_index, k)
    if type(k) ~= 'number' or k < 1 then
        return 1
    end
    k = math.floor(k)
    if k <= 1 then
        return 1
    end
    return math.random(1, k)
end


local time_skills = tianfu_time_skill.time_skills
local trigger_skills = tianfu_trigger_skill.trigger_skills
local renew = Schedule.bind(time_skills, rpgtable)

-- 天赋复位：转投 TPT.reset_table() → 从 time/once/trigger 三张技能表重建 all_skill 与冷却基表 → 强关所有玩家的天赋选择框。
function Public.reset_table()
    -- 使用 tianfu_table.lua 中的重置功能
    TPT.reset_table()

    local this = TPT.get()

    -- 重新初始化技能相关数据
    local seen_skill_id = {}
    local function push_skill(skill_id)
        if seen_skill_id[skill_id] then
            return
        end
        seen_skill_id[skill_id] = true
        this.all_skill[#this.all_skill + 1] = skill_id
    end

    for _, v in pairs(time_skills) do
        if v.time then this.tianfu_cooldown[_] = v.time end
        push_skill(_)
    end
    for _ in pairs(tianfu_once_skill.once_skills) do
        push_skill(_)
    end
    for _, v in pairs(trigger_skills) do
        if v.time then this.tianfu_cooldown[_] = v.time end
        push_skill(_)
    end

    for k, player in pairs(game.connected_players) do
        local screen = player.gui.screen
        local frame = screen['选择你的天赋']

        if frame and frame.valid then
            frame.destroy()
        end
    end
end
-- 文件中部 require（相对文件头延后执行）——本文件虽无 Token 注册，移动 require 仍改变模块加载顺序，勿随手挪动。
local TianfuData = require 'maps.amap.tianfu_data'
local tianfu_categories = TianfuData.tianfu_categories
local tianfu_icons = TianfuData.tianfu_icons


-- 天赋图标映射表：天赋ID -> sprite路径
-- 未配置的天赋使用默认图标 item/raw-fish
--
-- ===== sprite 路径写法 =====
-- 内置原型图标：'item/物品名'   如 'item/raw-fish'
--                'entity/实体名'  如 'entity/small-biter'
--                'utility/xxx'    游戏内置UI图标
-- 本地自定义PNG：'file/相对场景根目录的路径'  如 'file/png/tianfu/yl.png'

local function is_valid_sprite(sprite_path)
    if not sprite_path or type(sprite_path) ~= 'string' then
        return false
    end
    return helpers.is_valid_sprite_path(sprite_path)
end

-- 获取天赋对应的图标sprite，未配置或无效的返回默认图标item/raw-fish
local function get_tianfu_icon(skill_id)
    local icon = tianfu_icons[skill_id]
    if icon and is_valid_sprite(icon) then
        return icon
    end
    return 'item/raw-fish'
end


-- 职业选择GUI函数
local function choise_zhiye(player)
    -- 移除可能存在的天赋选择框
    if player.gui.screen['选择你的天赋'] then
        player.gui.screen['选择你的天赋'].destroy()
    end

    -- 移除可能已存在的职业选择框
    if player.gui.screen['choise_zhiye_frame'] then
        player.gui.screen['choise_zhiye_frame'].destroy()
    end

    -- 显示职业选择界面
    local frame = player.gui.screen.add {
        type = 'frame',

        name = 'choise_zhiye_frame',
        direction = 'vertical'
    }
    frame.force_auto_center()

    -- 添加说明文本
    local guide=player.gui.left.comfy_panel
    if guide and player.online_time==0 then
        guide.visible=false
        guide.tags={after_draft=true}
    end
    Ui.strip(frame,{'tianfu.choise_zhiye'})
    Ui.heading(frame,{'tianfu.ui_defend'})
    local roles=frame.add{type='flow',direction='horizontal',name='roles'}
    roles.style.horizontal_spacing=8
    local width=Ui.fit(player,3,252)
    for _,role in ipairs({
        {'战士','zhanshi','heavy-armor'},
        {'法师','fashi','discharge-defense-equipment'},
        {'建造者','builder','construction-robot'}
    }) do
        local key='tianfu.zhiye_'..role[2]
        local card=Ui.card(roles,role[2],width)
        local row=card.add{type='flow',direction='horizontal'}
        row.style.vertical_align='center'
        row.style.horizontal_spacing=12
        local art=row.add{type='sprite',sprite='item/'..role[3],tooltip={key..'_tip'}}
        art.style.size=48
        local title=Ui.heading(row,{key})
        title.style.font='heading-1'
        local details=card.add{type='label',caption={'tianfu.ui_'..role[2]},tooltip={key..'_tip'}}
        details.style.single_line=false
        details.style.width=width-20
        details.style.minimal_height=82
        details.style.font_color=Ui.text
        local choose=Ui.button(card.add{type='button',name='zhiye_'..role[1],tags={role_choice=true},
            tooltip={key..'_tip'},caption={'tianfu.ui_choose',{key}}},Ui.title)
        choose.style.width=width-20
    end
    Ui.button(frame.add{type='button',name='zhiye_随机',caption={'tianfu.random'}}).style.width=126
end

local function choise_skill(player, tier, is_refresh)
    local this = TPT.get()
    -- 获取main_table
    local main_table = WPT.get()
    if not main_table.crafting_exp_multiplier[player.index] then
        main_table.crafting_exp_multiplier[player.index] = 1
    end
    -- 检查玩家是否已选择职业
    if not main_table.zhiye[player.name] then
        -- 玩家未选择职业，显示职业选择界面
        choise_zhiye(player)
        return
    end

    -- 确保表已初始化后再访问
    if this and this.xuanze then
        if this.xuanze[player.index] == 1 then
            return
        end
        this.xuanze[player.index] = 1
    end

    -- ★ 天赋刷新：暂存本次选择的品质档位（商店中级/高级购买传 mid/high，刷新保持同档）；
    -- 除刷新重抽外的所有入口都算新一轮选择，刷新次数清零（递增价回到首刷价）。
    this.tianfu_refresh_tier[player.index] = tier or 'low'
    if not is_refresh then
        this.tianfu_refresh_count[player.index] = 0
    end

    -- 移除可能已存在的天赋选择框
    if player.gui.screen['选择你的天赋'] then
        player.gui.screen['选择你的天赋'].destroy()
    end

    local frame = player.gui.screen.add {
        type = 'frame',

        name = '选择你的天赋',
        direction = 'vertical'
    }
    frame.force_auto_center()

    Ui.strip(frame,{'tianfu.choise_skill'})
    local width = Ui.fit(player,5,214)
    local unique_skills = Selection.choose(player, main_table, this.all_skill, tianfu_categories, random_k)
    -- 使用唯一的技能列表创建卡片式天赋选择界面
    -- 横向5张卡片，每张从上到下：天赋名称、物品图标(点击即选取)、天赋介绍
    local cards_flow = frame.add({
        type = 'flow',
        name = 'tianfu_cards_flow',
        direction = 'horizontal'
    })
    cards_flow.style.horizontal_spacing = 8
    cards_flow.style.vertical_align = 'top'

    for _, skill_name in ipairs(unique_skills) do
        -- ★ 天赋品质：每个候选卡片独立 roll 一次，显示与最终学习共用（基础权重，转运保底不在天赋品质域结算）
        -- tier 决定档位（中级/高级购买传 mid/high，高概率出高品质；默认 low）
        local q_idx = TianfuQuality.roll(tier)
        local q_color = TianfuQuality.color(q_idx) or {r = 200, g = 200, b = 200}
        local q_color_ui = {r = q_color.r / 255, g = q_color.g / 255, b = q_color.b / 255}

        -- vertically_stretchable=true 让卡片等高，配合底部按钮对齐
        local card = Ui.card(cards_flow, 'card_'..skill_name, width)
        local name_flow = card.add({
            type = 'flow',
            direction = 'horizontal'
        })
        name_flow.style.horizontally_stretchable = true
        name_flow.style.horizontal_align = 'center'
        name_flow.style.minimal_height = 36
        name_flow.style.vertical_align = 'center'
        local name_label = name_flow.add({
            type = 'label',
            caption = { 'tianfu.' .. skill_name }
        })
        name_label.style.font = 'heading-1'
        name_label.style.font_color = Ui.text
        name_label.style.single_line = false
        name_label.style.maximal_width = width-20

        -- 2. 天赋品质（标题下方，颜色与品质一致）
        local quality_flow = card.add({
            type = 'flow',
            direction = 'horizontal'
        })
        quality_flow.style.horizontally_stretchable = true
        quality_flow.style.horizontal_align = 'center'
        local quality_label = quality_flow.add({
            type = 'label',
            caption = { 'tianfu.quality_label', TianfuQuality.locale_name(q_idx) }
        })
        quality_label.style.font = 'default-bold'
        quality_label.style.font_color = q_color_ui

        -- 3. 物品图标 + 品质角标（图标本身可点击 = 选取该天赋）
        local icon_flow = card.add({
            type = 'flow',
            direction = 'horizontal'
        })
        icon_flow.style.horizontally_stretchable = true
        icon_flow.style.horizontal_align = 'center'
        icon_flow.style.vertical_align = 'top'
        icon_flow.style.top_padding = 4
        icon_flow.style.bottom_padding = 4
        local icon_btn = icon_flow.add({
            type = 'sprite-button',
            name = skill_name,
            sprite = get_tianfu_icon(skill_name),
            tooltip = { 'tianfu.' .. skill_name .. '_tip', table.unpack(TianfuQuality.tip_args(skill_name, q_idx)) },
            tags = { tianfu_card = true, quality = q_idx },
            mouse_button_filter = { 'left' }
        })
        icon_btn.style.minimal_width = 80
        icon_btn.style.minimal_height = 80
        icon_btn.style.maximal_width = 80
        icon_btn.style.maximal_height = 80

        -- 品质角标（覆盖在图标右上角，若 quality 图标不存在则回退不显示）
        local quality_sprite_path = TianfuQuality.icon(q_idx)
        if is_valid_sprite(quality_sprite_path) then
            local badge = icon_flow.add({
                type = 'sprite',
                sprite = quality_sprite_path,
                tooltip = TianfuQuality.locale_name(q_idx)
            })
            badge.ignored_by_interaction = true
            badge.style.minimal_width = 28
            badge.style.minimal_height = 28
            badge.style.maximal_width = 28
            badge.style.maximal_height = 28
            badge.style.left_margin = -28
        end

        -- 4. 天赋介绍（居中、自动换行、撑开高度让5张卡片等高、按钮自然落底）
        local desc_flow = card.add({
            type = 'flow',
            direction = 'horizontal'
        })
        desc_flow.style.horizontally_stretchable = true
        desc_flow.style.horizontal_align = 'center'
        desc_flow.style.vertically_stretchable = true
        desc_flow.style.top_padding = 4
        local desc_label = desc_flow.add({
            type = 'label',
            caption = { 'tianfu.' .. skill_name .. '_tip', table.unpack(TianfuQuality.tip_args(skill_name, q_idx)) }
        })
        desc_label.style.font = 'default'
        desc_label.style.single_line = false
        desc_label.style.width = width-20
        desc_label.style.horizontal_align = 'left'
        desc_label.style.font_color = Ui.text
        desc_flow.style.minimal_height = 136
        local choose = Ui.button(card.add{type='button',name=skill_name,
            caption={'tianfu.ui_learn',{'tianfu.'..skill_name}},
            tags={tianfu_card=true,quality=q_idx},mouse_button_filter={'left'}},Ui.title)
        choose.style.width = width-20

    end

    -- ★ 天赋刷新按钮：花金币重新随机当前 5 张候选（已学天赋不会重复出现，品质重 roll）
    local refresh_count = this.tianfu_refresh_count[player.index] or 0
    local refresh_cost = TIANFU_REFRESH_BASE_COST + refresh_count * TIANFU_REFRESH_COST_STEP
    local refresh_flow = frame.add({
        type = 'flow',
        name = 'tianfu_refresh_flow',
        direction = 'horizontal'
    })
    refresh_flow.style.horizontally_stretchable = true
    refresh_flow.style.vertical_align = 'center'
    Ui.heading(refresh_flow,{'tianfu.ui_draft'})
    refresh_flow.add{type='empty-widget'}.style.horizontally_stretchable = true
    local coins = player.get_item_count('coin')
    local balance = Ui.heading(refresh_flow,{'tianfu.ui_coins',coins})
    balance.style.font_color = coins < refresh_cost and Ui.muted or Ui.good
    refresh_flow.style.top_padding = 8
    local refresh_btn = refresh_flow.add({
        type = 'button',
        name = 'tianfu_refresh_button',
        caption = { 'amap.tianfu_refresh_btn', refresh_cost },
        tooltip = { 'amap.tianfu_refresh_tip', TIANFU_REFRESH_BASE_COST, TIANFU_REFRESH_COST_STEP },
        tags = { tianfu_refresh = true },
        mouse_button_filter = { 'left' }
    })
    Ui.button(refresh_btn)
    refresh_btn.style.minimal_width = 220
    refresh_btn.style.height = 34

    if not main_table.tianfu_count[player.index] then
        main_table.tianfu_count[player.index] = 0
    end
    main_table.tianfu_count[player.index] = main_table.tianfu_count[player.index] + 1
end

-- tier: 'low'(默认) / 'mid' / 'high'，由商店购买入口传入，透传给 choise_skill 决定 roll 档位
function Public.get_new_tianfu(player, tier)
    choise_skill(player, tier)
end

-- 身份索引不入档。on_load 不能读 game，首刻再从全员名单同步。
local online_players, player_names
local function reset_roster()
    online_players, player_names = nil, nil
end

local function on_player_left_game(event)
    if online_players then online_players[event.player_index] = nil end
end

local function on_player_removed(event)
    if not online_players then return end
    online_players[event.player_index] = nil
    player_names[event.player_index] = nil
end

local function on_player_joined_game(event)
    local this = TPT.get()
    local player = game.players[event.player_index]
    if online_players then
        online_players[event.player_index] = player
        player_names[event.player_index] = player.name
    end
    -- 确保表已初始化后再访问
    if this and this.choise_skill then
        if not this.choise_skill[player.name] then
            choise_skill(player)
        end
        this.choise_skill[player.name] = true
    else
        -- 如果表未初始化，则先初始化再执行操作
        choise_skill(player)
    end
end

function Public.get_tianfu_categories()
    return tianfu_categories
end

local function on_gui_click(event)
    local this = TPT.get()
    if not event then
        return
    end
    if not event.element then
        return
    end
    if not event.element.valid then
        return
    end
    -- 允许普通按钮与 sprite-button（天赋图标）两类点击
    if event.element.type ~= 'button' and event.element.type ~= 'sprite-button' then
        return
    end
    local main_table = WPT.get()
    local player = game.players[event.element.player_index]
    if main_table.tianfu_enabled[player.index] == nil then
        main_table.tianfu_enabled[player.index] = {}
    end
    -- 处理职业选择按钮点击
    local roles = player.gui.screen.choise_zhiye_frame
    if roles and (event.element.parent == roles or event.element.tags.role_choice) then
        local element_name = event.element.name
        -- 提取职业名称（去掉前缀"zhiye_"）
        local zhiye_name = string.sub(element_name, 7) -- 从第7个字符开始，去掉"zhiye_"

        -- 处理随机职业选项
        if zhiye_name == '随机' then
            local zhiye_options = { '战士', '法师', '建造者' }
            zhiye_name = zhiye_options[random_k(player.index, #zhiye_options)]
        end

        -- 获取main_table并保存玩家选择的职业
    
        main_table.zhiye[player.name] = zhiye_name

        -- 向玩家发送职业选择成功的消息（使用本地化消息）
        game.print({ 'tianfu.choise_zhiye_msg', player.name, zhiye_name })

        -- 销毁职业选择界面
        roles.destroy()

        -- 重置选择状态，然后调用天赋选择函数
        this.xuanze[player.index] = 0
        choise_skill(player)

        return
    end

    local elem_tags = event.element.tags

    -- ★ 天赋刷新按钮：花金币重新随机当前 5 张候选（按 tags 识别，先于天赋卡处理）
    if elem_tags and elem_tags.tianfu_refresh then
        local refresh_screen_frame = player.gui.screen['选择你的天赋']
        if not (refresh_screen_frame and refresh_screen_frame.valid) then
            return
        end
        local refresh_count = this.tianfu_refresh_count[player.index] or 0
        local refresh_cost = TIANFU_REFRESH_BASE_COST + refresh_count * TIANFU_REFRESH_COST_STEP
        if player.get_item_count('coin') < refresh_cost then
            player.print({ 'amap.tianfu_refresh_no_coins', refresh_cost }, { r = 255, g = 0, b = 0 })
            return
        end
        player.remove_item({ name = 'coin', count = refresh_cost })
        this.tianfu_refresh_count[player.index] = refresh_count + 1
        -- 重置选择状态后按暂存档位重抽（is_refresh=true：不清刷新计数，价格继续递增）
        this.xuanze[player.index] = 0
        choise_skill(player, this.tianfu_refresh_tier[player.index], true)
        if main_table.tianfu_count[player.index] then
            main_table.tianfu_count[player.index] = main_table.tianfu_count[player.index] - 1
        end
        local next_cost = TIANFU_REFRESH_BASE_COST + this.tianfu_refresh_count[player.index] * TIANFU_REFRESH_COST_STEP
        player.print({ 'amap.tianfu_refresh_done', refresh_cost, next_cost })
        return
    end

    -- 处理天赋卡片按钮点击：通过tags识别
    if not (elem_tags and elem_tags.tianfu_card) then
        return
    end

    local player = game.players[event.element.player_index]
    this.xuanze[player.index] = 2

    local main_table = WPT.get()
    -- 保存天赋名字到玩家元表
    if main_table.skill[player.name] == nil then
        main_table.skill[player.name] = {}
    end
    local skill_name = event.element.name
    local q_idx = event.element.tags.quality or TianfuQuality.roll()

    main_table.skill[player.name][skill_name] = q_idx

    -- 设置天赋默认启用

    main_table.tianfu_enabled[player.index][skill_name] = true

    main_table.skill_canchoise[player.name] = 0


    game.print({ 'tianfu.choise_skill_msg', player.name, { 'tianfu.' .. event.element.name }, TianfuQuality.locale_name(q_idx) })

    -- ★ 学成提示带品质颜色（0-255 系需 /255）
    local q_color = TianfuQuality.color(q_idx) or {r = 200, g = 200, b = 200}
    player.print({ 'tianfu.learn_q', { 'tianfu.' .. skill_name }, TianfuQuality.locale_name(q_idx) },
        { r = q_color.r / 255, g = q_color.g / 255, b = q_color.b / 255 })

    this.choise_skill[player.name] = true

    if tianfu_once_skill.once_skills[event.element.name] then
        tianfu_once_skill.once_skills[event.element.name].name(player, q_idx)
    end

    TPT.grant_execution_indexes(player, skill_name)
    local guide = player.gui.left.comfy_panel
    if guide and guide.tags.after_draft then
        guide.tags = {}
        guide.visible = true
    end
    local tianfu_frame = player.gui.screen['选择你的天赋']
    if tianfu_frame and tianfu_frame.valid then
        tianfu_frame.destroy()
    end
    local this = WPT.get()
    local rpg_t = rpgtable.get('rpg_t')
    -- 天赋间隔经 World 框架配置表按世界查询：默认 35；竞技场等声明 tianfu_jiange=15
    local jiange = World.get_field(this.world_number, 'tianfu_jiange') or 35
    -- 检查必要的变量是否存在
    if rpg_t[player.index] and rpg_t[player.index].level and this.tianfu_count and this.tianfu_count[player.index] and this.skill_canchoise and this.skill_canchoise[player.name] == 0 then
        if math.floor(rpg_t[player.index].level / jiange) > this.tianfu_count[player.index] - 1 then
            this.skill_canchoise[player.name] = 1
      
        end
    end

    if player.gui.left['tianfu_frame'] then
        player.gui.left['tianfu_frame'].destroy()
    end
    
    local main_table = WPT.get()
    local cache_key = player.name
    
    if main_table.tianfu_names_cache then
        main_table.tianfu_names_cache[cache_key] = nil
    end
    if main_table.tianfu_keys_cache then
        main_table.tianfu_keys_cache[cache_key] = nil
    end
end

-- 空桶只查时钟。首次存量修复先修四维，再依据更新后的法力重建到期桶。
local function on_tick(event)
    if not online_players then
        online_players, player_names = {}, {}
        for index, player in pairs(game.players) do
            player_names[index] = player.name
            if player.connected then online_players[index] = player end
        end
    end
    local this = TPT.get()
    -- 旧档按 45 秒调度、60 次充能。按比例转换进度一次，保留原桶及已获得的层数。
    local cooldowns = this.tianfu_cooldown
    if cooldowns and cooldowns.yjjn == 45 * 60 then
        for index, count in pairs(this.yjjn_count or {}) do
            this.yjjn_count[index] = math.floor(count * 45 / 60)
        end
        cooldowns.yjjn = time_skills.yjjn.time
    end
    local current_tick = event.tick

    if not this.fix_tianfu_1_done then
        local rpg_t = rpgtable.get('rpg_t')
        local clamped_players = 0
        for player_index, stats in pairs(rpg_t) do
            local player = game.players[player_index]
            if player and player.valid then
                if stats.strength < 10 or stats.dexterity < 10 or stats.magicka < 10 or stats.vitality < 10 then
                    stats.strength = math.max(10, stats.strength)
                    stats.dexterity = math.max(10, stats.dexterity)
                    stats.magicka = math.max(10, stats.magicka)
                    stats.vitality = math.max(10, stats.vitality)
                    clamped_players = clamped_players + 1
                end
                rpgtable.update_player_stats(player)
            end
        end

        local rebuilt_skills = Schedule.rebuild(this, current_tick, game.players, renew, WPT)
        log('[FIX-TIANFU-1] 存量修复完成: 四维钳制=' .. clamped_players .. ' 人, due_buckets 链重建=' .. rebuilt_skills .. ' 条')
    end

    local bucket = this.due_buckets[current_tick]
    if bucket then
        local pending = Runtime.prepare(this, current_tick, bucket, WPT, renew, tianfu_time_skill, online_players, player_names)
        if pending[1] then Runtime.execute(pending, current_tick, tianfu_time_skill) end
    end
    if current_tick - (this.last_bucket_clean or 0) > 3600 then
        Schedule.clean(this, current_tick)
    end

    if current_tick % 3 ~= 0 then return end

    local cursor = this.batch_player_index
    local selected
    local count = Runtime.completed_count(online_players, this.choise_skill, player_names)
    if not count then
        -- 只按原全员顺序选人，游标越界时保留首位合格玩家。
        count = 0
        for index, player in pairs(game.players) do
            if online_players[index] and player.valid and player.force.name == 'player' then
                count = count + 1
                if count == cursor then
                    selected = player
                    break
                end
                selected = selected or player
            end
        end
    end

    if count == 0 then
        this.batch_player_index = 1
        return
    end
    if cursor > count then cursor = 1 end
    if selected and cursor > 0 and not this.choise_skill[selected.name] then
        -- 回调能重入或抛错，先写游标并置位，正常返回后从最新位置继续。
        this.batch_player_index = cursor
        this.choise_skill[selected.name] = true
        choise_skill(selected)
        cursor = this.batch_player_index
    end
    this.batch_player_index = cursor + 1
end

-- 每 600 tick 以全量名单顺序取快照，共用本轮的世界间隔和只读表引用。
local function on_tick_learn_skill()
    local connected = {}
    for _, player in pairs(game.players) do
        if player.valid and player.connected and player.force.name == 'player' then
            connected[#connected + 1] = player
        end
    end
    if #connected == 0 then return end

    local stats = rpgtable.get('rpg_t')
    local main = WPT.get()
    local interval = World.get_field(main.world_number, 'tianfu_jiange') or 35
    for _, player in ipairs(connected) do
        local index = player.index
        local rpg = stats[index]
        local count = main.tianfu_count and main.tianfu_count[index]
        if rpg and rpg.level and count and math.floor(rpg.level / interval) > count - 1
            and is_gui_visible(player.gui.screen['选择你的天赋']) == false then
            main.skill_canchoise[player.name] = 1
        end
        local enabled = main.tianfu_enabled[index]
        if enabled and enabled.yanshu == true then
            rpg.vitality = 10
            rpg.strength = 10
        end
    end
end

-- 两层盾分摊同一次伤害。即使前一层已吸收全部，也保留已启用层的初始记录。
local function absorb(shields, index, remaining)
    local shield = shields[index] or 0
    local used = remaining > 0 and shield > 0 and math.min(remaining, shield) or 0
    shields[index] = shield - used
    return remaining - used
end

local function apply_shields(entity, player, learned, damage)
    if not player.valid then return end
    local state, index = TPT.get(), player.index
    local remaining = damage
    if learned.yinxuejian == true then
        remaining = absorb(state.yinxuejian_shield, index, remaining)
    end
    if learned.hushenfu == true then
        remaining = absorb(state.hushenfu_shield, index, remaining)
    end
    -- 事件发出后玩家可能切换角色，结算对象始终是原受击实体。
    if remaining < damage then entity.health = entity.health + (damage - remaining) end
end

-- 事件只接受显式启用。空表只读，避免每次击杀或受击创建临时表。
local empty = {}
local function player_skills(main, player)
    return main.tianfu_enabled[player.index] or empty, main.skill[player.name] or empty
end

-- 每种技能独立按原拥有者顺序遍历。回调可更改下一位的开关、品质和实现。
local function notify_owners(owners, enabled, qualities, skill, subject, health)
    local group = owners and owners[skill]
    if not group then return end
    for index in pairs(group) do
        local player = game.players[index]
        if player and player.valid and player.connected and player.force.name == 'player'
            and enabled[index] and enabled[index][skill] == true then
            local quality = (qualities[player.name] or empty)[skill] or 1
            local invoke = tianfu_trigger_skill[skill]
            if skill == 'tianshi' then
                if invoke(player, subject, quality) then return true end
            elseif skill == 'dijiaojiaotu' then
                invoke(player, {player = subject}, quality)
            elseif skill == 'yinglingwange' then
                invoke(player, subject, health, quality)
            elseif subject then
                invoke(player, subject, quality)
            else
                invoke(player, quality)
            end
        end
    end
end

-- 无附近敌人时沿用原友伤惩罚。先按实扣数结算，受害人放不下的余币整叠留在身旁。
local function settle_friendly_fire(player, cause)
    if not cause or not cause.valid or cause.name ~= 'character' then return end
    local attacker = cause.player
    if not attacker or not attacker.valid or attacker.force ~= player.force then return end
    local victim = player.character
    if not victim or not victim.valid then return end
    local surface, position = victim.surface, victim.position
    if surface.count_entities_filtered{position = position, radius = 12, force = 'enemy'} > 0 then return end

    local coins = attacker.get_item_count('coin')
    if coins > 0 then
        local paid = attacker.remove_item{name = 'coin', count = coins}
        if paid > 0 then
            local received = player.insert{name = 'coin', count = paid}
            if received < paid then
                surface.spill_item_stack{
                    position = position, stack = {name = 'coin', count = paid - received},
                    allow_belts = false, drop_full_stack = true
                }
            end
        end
    end
    if attacker.character and attacker.character.valid then attacker.character.die() end
    -- 死亡回调可能更换角色，此处重读当前绑定。
    local character = player.character
    if character and character.valid then character.health = character.max_health end
end

-- 主世界死亡拦截。天使救回后不再执行其他死亡效果。
local function on_pre_player_died(event)
    local this = TPT.get()
    local dying_player = game.players[event.player_index]
    if not dying_player or dying_player.force.name ~= 'player' then return end
    local owners = this.skill_owners
    if owners and owners.tianshi then
        local main = WPT.get()
        if notify_owners(owners, main.tianfu_enabled, main.skill, 'tianshi', dying_player) then return end
    end

    local player = dying_player
    local learned, q_table = player_skills(WPT.get(), player)

    if learned.relife == true then
        tianfu_trigger_skill.relife(player, q_table.relife or 1)
    end

    if learned.willdie == true then
        tianfu_trigger_skill.willdie(player, q_table.willdie or 1)
    end
    if learned.yanshu == true then
        tianfu_trigger_skill.yanshu(player, q_table.yanshu or 1)
    end

    if this.skill_owners and this.skill_owners['yinglingwange'] then
        this.yinglingwange_maxhp = this.yinglingwange_maxhp or {}
        this.yinglingwange_maxhp[event.player_index] = (dying_player.character and dying_player.character.valid)
            and dying_player.character.max_health or 0
    end

    if learned.bujiezhiqu == true then
        tianfu_trigger_skill.bujiezhiqu(player, q_table.bujiezhiqu or 1)
    end

    settle_friendly_fire(player, event.cause)
end

local function remove_guns(player)
    local inventory = player.get_inventory(defines.inventory.character_guns)
    if not inventory then return end
    for _, item in pairs(inventory.get_contents()) do
        player.remove_item{name = item.name, count = item.count, quality = item.quality}
    end
end

local function on_player_mined_entity(event)
    local player, entity = game.players[event.player_index], event.entity
    if not entity.valid or entity.type ~= 'simple-entity' or player.force.name ~= 'player' then return end
    local learned, quality = player_skills(WPT.get(), player)
    if learned.liliangup == true then tianfu_trigger_skill.liliangup(player, quality.liliangup or 1) end
    if learned.hyll == true then tianfu_trigger_skill.hyll(player, quality.hyll or 1) end
    if learned.hd == true then remove_guns(player) end
end

local function use_fish(event, player, state, main, learned, quality)
    if learned.xybg == true then tianfu_trigger_skill.xybg(player, quality.xybg or 1) end
    if learned.mdt == true then tianfu_trigger_skill.mdt(player, quality.mdt or 1) end
    if learned.yl == true then tianfu_trigger_skill.yl(player, event.position, quality.yl or 1) end
    if learned.bei_dong_zhao_huan == true then
        tianfu_trigger_skill.bei_dong_zhao_huan(player, quality.bei_dong_zhao_huan or 1)
    end
    notify_owners(state.skill_owners, main.tianfu_enabled, main.skill, 'yfz', player)
    if learned.jika == true then
        local index = player.index
        state.fish_count[index] = (state.fish_count[index] or 0) + 1
        if state.fish_count[index] >= 1200 then
            tianfu_trigger_skill.jika(player, quality.jika or 1)
            state.fish_count[index] = 0
        end
    end
    if learned.yubaobao == true then tianfu_trigger_skill.yubaobao(player, quality.yubaobao or 1) end
    if learned.weiyang == true then tianfu_trigger_skill.weiyang(event, player, quality.weiyang or 1) end
    if learned.shandianwulianbian == true then
        tianfu_trigger_skill.shandianwulianbian(player, quality.shandianwulianbian or 1)
    end
end

function Public.on_player_used_capsule(event)
    local player = game.players[event.player_index]
    if player.force.name ~= 'player' then return end
    local state, main = TPT.get(), WPT.get()
    local learned, quality = player_skills(main, player)
    local name = event.item.name
    if learned.yhw == true and name ~= 'discharge-defense-remote' then
        tianfu_trigger_skill.yhw(player, event.position, name, quality.yhw or 1)
    end
    local fish = name == 'raw-fish'
    local capsule = name == 'poison-capsule' or name == 'slowdown-capsule'
    if fish then
        use_fish(event, player, state, main, learned, quality)
    elseif learned.hd == true then
        for tier in pairs(prototypes.quality) do
            player.remove_item{name = name, count = 999999999, quality = tier}
        end
    end
    if capsule and learned.chengshuangchengdui == true then
        tianfu_trigger_skill.chengshuangchengdui(player, event.position, name, quality.chengshuangchengdui or 1)
    end
    if (fish or capsule) and learned.lianjinpeidui == true then
        tianfu_trigger_skill.lianjinpeidui(player, event.position, name, quality.lianjinpeidui or 1)
    end
end

local function on_player_died(event)
    local player = game.players[event.player_index]
    if player.force.name ~= 'player' then return end
    local state, main = TPT.get(), WPT.get()
    local owners, enabled, qualities = state.skill_owners, main.tianfu_enabled, main.skill
    if not owners then return end
    notify_owners(owners, enabled, qualities, 'fcz')
    notify_owners(owners, enabled, qualities, 'tjjz')
    notify_owners(owners, enabled, qualities, 'dijiaojiaotu', player)
    if owners.yinglingwange then
        local hp = state.yinglingwange_maxhp[event.player_index] or 0
        state.yinglingwange_maxhp[event.player_index] = nil
        if hp > 0 then notify_owners(owners, enabled, qualities, 'yinglingwange', player, hp) end
    end
    notify_owners(owners, enabled, qualities, 'yichanzhixingren', player)
end

local SPAWNER_DEBUFF_NAMES = {
    ['biter-spawner'] = true,
    ['spitter-spawner'] = true,
    ['small-worm-turret'] = true,
    ['medium-worm-turret'] = true,
    ['big-worm-turret'] = true,
    ['behemoth-worm-turret'] = true
}

local DEATH_CAUSE_TURRET_TYPES = {
    ['ammo-turret'] = true,
    ['electric-turret'] = true,
    ['fluid-turret'] = true
}

local function on_entity_died(event)
    local entity, cause = event.entity, event.cause
    if not entity or not entity.valid or not cause or not cause.valid then return end
    if entity.force ~= game.forces.enemy then return end
    local this = TPT.get()

    -- 千波以后，角色击杀指定巢穴与虫塔时施加减益。
    if WD.get('wave_number') >= 1000 and cause.name == 'character' and SPAWNER_DEBUFF_NAMES[entity.name] then
        local player = cause.player
        local character = player and player.valid and player.character
        if character and character.valid and character.surface == entity.surface then
            local surface = entity.surface
            if surface and surface.valid then
                surface.create_entity{
                    name = 'demolisher-ash-sticker', position = entity.position,
                    source = entity, target = character, force = 'enemy'
                }
            end
        end
    end

    -- 三次几率判定保持原顺序，仅在技能启用时取随机数。
    if event.cause.type == 'combat-robot' and event.cause.force == game.forces.player then
        local player = event.cause.last_user
        if player then
            local main_table = WPT.get()
            local learned, q_table = player_skills(main_table, player)

            if learned.jingzhunzhidao == true then
                -- 5%的概率触发天赋
                if math.random(1, 100) <= 5 then
                    tianfu_trigger_skill.jingzhunzhidao(player, event.cause, q_table.jingzhunzhidao or 1)
                end
            end

            if learned.lianhejuntuan == true then
                -- 2%的概率触发联合军团天赋
                if math.random(1, 100) <= 2 then
                    tianfu_trigger_skill.lianhejuntuan(player, q_table.lianhejuntuan or 1)
                end
            end

            if learned.peishentuanyuan == true then
                -- 0.5%的概率触发陪审团天赋
                if math.random(1, 200) <= 1 then
                    tianfu_trigger_skill.peishentuanyuan(player, event.entity, q_table.peishentuanyuan or 1)
                end
            end
        end
    end

    if DEATH_CAUSE_TURRET_TYPES[event.cause.type] and event.cause.force == game.forces.player then
        local main = WPT.get()
        notify_owners(this.skill_owners, main.tianfu_enabled, main.skill, 'dgjx')
        return
    end

    -- 高频击杀链使用直接判断，避免每次击杀遍历整张配置或分配上下文。
    if event.cause.name ~= 'character' then return end
    local player = event.cause.player
    if not player or not player.valid then return end
    local learned, q_table = player_skills(WPT.get(), player)
    if learned.youxia == true then
        tianfu_trigger_skill.youxia(player, entity, q_table.youxia or 1)
    end

    if event.damage_type then
        if learned.yinxuejian == true and event.damage_type.name == 'physical' then
            tianfu_trigger_skill.yinxuejian(player, q_table.yinxuejian or 1)
        end
        if learned.baot == true and event.damage_type.name == 'physical' then
            tianfu_trigger_skill.baot(player, entity, q_table.baot or 1)
        end
        -- 破阵霸王枪天赋触发：物理伤害击杀
        if learned.pochen_bawangqiang == true and event.damage_type.name == 'physical' then
            tianfu_trigger_skill.pochen_bawangqiang(player, entity, q_table.pochen_bawangqiang or 1)
        end
    end
    if learned.sangjin == true then
        tianfu_trigger_skill.sangjin(player, entity, q_table.sangjin or 1)
    end
    if learned.zg == true then
        tianfu_trigger_skill.zg(player, q_table.zg or 1)
    end
    if learned.xixue == true then
        tianfu_trigger_skill.xixue(player, q_table.xixue or 1)
    end
    if learned.shalujingyan == true then
        tianfu_trigger_skill.shalujingyan(player, entity, q_table.shalujingyan or 1)
    end
    if learned.sgj == true then
        tianfu_trigger_skill.sgj(player, q_table.sgj or 1)
    end
    if learned.sxf == true then
        tianfu_trigger_skill.sxf(player, q_table.sxf or 1)
    end

    if learned.tuks == true then
        tianfu_trigger_skill.tuks(player, entity, q_table.tuks or 1)
    end

    -- 顶级掠食者天赋触发
    if learned.dingjilueshizhe == true then
        tianfu_trigger_skill.dingjilueshizhe(player, entity, q_table.dingjilueshizhe or 1)
    end

    -- 噬魔者天赋触发
    if learned.shimozhe == true then
        tianfu_trigger_skill.shimozhe(player, q_table.shimozhe or 1)
    end

    -- 炎魔天赋触发
    if learned.yanmo == true then
        tianfu_trigger_skill.yanmo(player, entity, q_table.yanmo or 1)
    end

    -- 裁决者天赋触发
    if learned.caijuezhe == true then
        tianfu_trigger_skill.caijuezhe(player, entity, q_table.caijuezhe or 1)
    end

    -- 越杀越多天赋
    if learned.yueshayueduo == true then
        tianfu_trigger_skill.yueshayueduo(player, entity, q_table.yueshayueduo or 1)
    end


    -- 五行诀天赋触发
    if learned.wuxingjue == true then
        tianfu_trigger_skill.wuxingjue(player, {entity = entity}, q_table.wuxingjue or 1)
    end

    -- 封印卷轴天赋触发
    if learned.fengyinjuanzhou == true then
        tianfu_trigger_skill.fengyinjuanzhou(player, {entity = entity}, q_table.fengyinjuanzhou or 1)
    end

    -- 收缴武器天赋
    if learned.shoujiao_wuqi == true then
        -- 1.5%的概率触发收缴武器天赋
        if math.random(1, 200) <= 3 then
            tianfu_trigger_skill.shoujiao_wuqi(player, event.entity, q_table.shoujiao_wuqi or 1)
        end
    end

    if learned.luoduozhexuemai == true then
        tianfu_trigger_skill.luoduozhexuemai(player, q_table.luoduozhexuemai or 1)
    end

    if learned.wangzhezhengmu == true then
        tianfu_trigger_skill.wangzhezhengmu(player, entity, q_table.wangzhezhengmu or 1)
    end

    if learned.shoujijigong == true then
        tianfu_trigger_skill.shoujijigong(player, entity, q_table.shoujijigong or 1)
    end

    if learned.lianzhanlianjie == true then
        tianfu_trigger_skill.lianzhanlianjie(player, q_table.lianzhanlianjie or 1)
    end
end

local nearby_types = {'unit', 'turret', 'unit-spawner', 'spider-leg', 'combat-robot', 'spider-unit'}
local symbiosis_efficiency = {0.5, 0.6, 0.7, 0.8, 0.9}

local function nearby_enemies(surface, position)
    return surface.find_entities_filtered{
        area = {{position.x - 2, position.y - 2}, {position.x + 2, position.y + 2}},
        force = game.forces.enemy, type = nearby_types
    }
end

local function on_tick_shengguangzhongji()
    local owners = TPT.get().skill_owners
    if not owners then return end
    local gongshengti_owners = owners.gongshengti
    local mijingzhang_owners = owners.mijingzhang
    local shengguangzhongji_owners = owners.shengguangzhongji
    local shuangrenjian_owners = owners.shuangrenjian
    if not (gongshengti_owners or mijingzhang_owners or shengguangzhongji_owners or shuangrenjian_owners) then return end

    local main = WPT.get()
    local q_all, enabled_all = main.skill, main.tianfu_enabled
    local rpg_t = rpgtable.get('rpg_t')
    for _, player in pairs(game.connected_players) do
        if not player.valid then goto continue end
        local cause = player.character
        if not cause or not cause.valid or player.force.name ~= 'player' then goto continue end

        local pidx = player.index

        -- ★ 玩家级快速过滤：4 个天赋都没学 → 直接跳过
        local has_gst = gongshengti_owners and gongshengti_owners[pidx]
        local has_mjz = mijingzhang_owners and mijingzhang_owners[pidx]
        local has_sgzj = shengguangzhongji_owners and shengguangzhongji_owners[pidx]
        local has_srj = shuangrenjian_owners and shuangrenjian_owners[pidx]
        if not (has_gst or has_mjz or has_sgzj or has_srj) then
            goto continue
        end

        local q_table = q_all[player.name] or empty
        local learned = enabled_all[pidx] or empty
        -- 再次校验"启用"状态（owners 只表示学过，不区分启用/禁用）
        if has_gst and learned.gongshengti ~= true then has_gst = false end
        if has_mjz and learned.mijingzhang ~= true then has_mjz = false end
        if has_sgzj and learned.shengguangzhongji ~= true then has_sgzj = false end
        if has_srj and learned.shuangrenjian ~= true then has_srj = false end
        if not (has_gst or has_mjz or has_sgzj or has_srj) then
            goto continue
        end

        -- 只有魔晶杖时，没有后续普攻或共生体结算。
        if not (has_gst or has_sgzj or has_srj) then
            tianfu_trigger_skill.mijingzhang(player, q_table.mijingzhang or 1)
            goto continue
        end

        local inv_ammo = cause.get_inventory(defines.inventory.character_ammo)
        local inv_gun = cause.get_inventory(defines.inventory.character_guns)
        local idx, surface, position = cause.selected_gun_index, cause.surface, cause.position
        local enemies
        if has_gst then
            local eff = symbiosis_efficiency[q_table.gongshengti or 1]
            enemies = nearby_enemies(surface, position)

            if #enemies > 0 then
                local random_index = math.random(1, #enemies)
                local target_entity = enemies[random_index]

                if target_entity.valid and target_entity.health then
                    local strength = rpg_t[cause.player.index].strength
                    deal_damage_with_floating_text(target_entity, player, (strength/2) * eff, 'physical')
                end
            end

            cause.health = cause.health + (rpg_t[cause.player.index].vitality - 10) * 0.3 * eff
        end

        if has_mjz then
            tianfu_trigger_skill.mijingzhang(player, q_table.mijingzhang or 1)
        end

        if inv_ammo[idx].valid_for_read and inv_gun[idx].valid_for_read then
            goto continue
        end

        if not enemies then enemies = nearby_enemies(surface, position) end

        if has_sgzj then
            tianfu_trigger_skill.shengguangzhongji(player, q_table.shengguangzhongji or 1)
        end

        if #enemies == 0 then
            goto continue
        end

        if has_srj and #enemies >= 2 then
            if tianfu_trigger_skill.shuangrenjian(player, enemies, q_table.shuangrenjian or 1) then
                goto continue
            end
        end

        cause.health = cause.health + (rpg_t[cause.player.index].vitality - 10) * 0.3

        local random_index = math.random(1, #enemies)
        local target_entity = enemies[random_index]

        if not target_entity.valid or not target_entity.health then
            goto continue
        end

        local strength = rpg_t[cause.player.index].strength
        deal_damage_with_floating_text(target_entity, player, strength/2-10, 'physical')

        ::continue::
    end
end

-- 受击触发面（filter 限定 character / electric-turret，见文件尾注册）：神赐之手无敌期血量回满、
-- 饮血剑/护身符护盾回血、其余受击类天赋判定。
local function on_entity_damaged(event)
    local entity = event.entity
    if not entity or not entity.valid then return end
    -- 神赐之手的阵营保护优先，命中时不消耗个人护盾。
    if entity.force == game.forces.player and TPT.force_protected(game.tick) then
        entity.health = entity.max_health
        return
    end

    if entity.name ~= 'character' then return end
    local player = entity.player
    if not player then return end
    local map = WPT.get()
    local run = map.dungeons and map.dungeons[player.index]
    -- Only the temporary character in this instance inherits the purchased resistance.
    if run and run.active and run.instance_type == 'potato_survival' and run.new_character == entity then
        local stats = run.module_data and run.module_data.stats
        local armor = stats and stats.armor or 0
        if armor > 0 and event.damage_type.name == 'physical' and event.final_damage_amount > 0 then
            entity.health = math.min(entity.max_health, entity.health + event.final_damage_amount * math.min(8, armor) / 10)
        end
        return
    end
    if player.force.name ~= 'player' then return end
    local learned, q_table = player_skills(map, player)
    if learned.yinxuejian == true or learned.hushenfu == true then
        apply_shields(entity, player, learned, event.final_damage_amount)
    end
    if learned.smmf == true then tianfu_trigger_skill.smmf(player, event, q_table.smmf or 1) end
    if learned.shui_hu_fu == true then tianfu_trigger_skill.shui_hu_fu(player, event, q_table.shui_hu_fu or 1) end
    if learned.hkzy == true then tianfu_trigger_skill.hkzy(player, event, q_table.hkzy or 1) end
    if learned.tishenshu == true then tianfu_trigger_skill.tishenshu(player, event, q_table.tishenshu or 1) end
    if learned.xuebao == true then tianfu_trigger_skill.xuebao(player, event, q_table.xuebao or 1) end
    if learned.xuexijinjie == true then tianfu_time_skill.xuexijinjie_hit(player, q_table.xuexijinjie or 1) end
    if learned.huoshuidongyin == true then tianfu_trigger_skill.huoshuidongyin(player, event, q_table.huoshuidongyin or 1) end
    if learned.zhandibilei == true then tianfu_trigger_skill.zhandibilei_check(player, event) end
end

local function on_player_gun_inventory_changed(event)
    local player = game.players[event.player_index]
    if player.force.name ~= 'player' then return end
    local enabled = WPT.get().tianfu_enabled[player.index]
    if enabled and enabled.hd == true then remove_guns(player) end
end

local research_skills = {'xueshu', 'kxj', 'qykj', 'xuefuwuche'}

local function on_research_finished(event)
    if event.research.force.index ~= game.forces.player.index then return end
    local owners = TPT.get().skill_owners
    if not owners then return end
    local main = WPT.get()
    local enabled, qualities = main.tianfu_enabled, main.skill
    for _, skill in ipairs(research_skills) do
        notify_owners(owners, enabled, qualities, skill)
    end
end

Event.on_nth_tick(1, on_tick)
Event.on_nth_tick(40, on_tick_shengguangzhongji)
Event.on_nth_tick(60*10, on_tick_learn_skill)  -- 每10秒（600 tick）执行一次学习新天赋逻辑
Event.on_init(reset_roster)
Event.on_load(reset_roster)
Event.add(defines.events.on_player_joined_game, on_player_joined_game)
Event.add(defines.events.on_player_left_game, on_player_left_game)
Event.add(defines.events.on_player_removed, on_player_removed)
Event.add(defines.events.on_gui_click, on_gui_click)
Event.add(defines.events.on_pre_player_died, on_pre_player_died)
-- 危险面：下方两条带第三参 filters 的注册＝存量冻结面——on_player_mined_entity（14 类）属 mined_entity 存量，
-- on_entity_damaged（character/electric-turret）属全库 3 处受保护注册之一；都不许增删过滤器。
Event.add(defines.events.on_player_mined_entity, on_player_mined_entity,{
    {filter = "type", type = 'simple-entity'},
    {filter = "type", type = 'linked-chest'},
    {filter = "type", type = 'container'},
    {filter = "type", type = 'logistic-container'},
    {filter = "type", type = 'car'},
    
    {filter = "type", type = 'artillery-wagon'},
    {filter = "type", type = 'artillery-turret'},
    {filter = "type", type = 'land-mine'},
    {filter = "type", type = 'spider-vehicle'},
    {filter = "type", type = 'ammo-turret'},
    {filter = "type", type = 'electric-turret'},
    {filter = "type", type = 'fluid-turret'},
	{filter = "type", type = 'tree'}
})
Event.add(defines.events.on_player_used_capsule, Public.on_player_used_capsule)
Event.add(defines.events.on_research_finished, on_research_finished)
Event.add(defines.events.on_player_gun_inventory_changed, on_player_gun_inventory_changed)
Event.add(defines.events.on_player_died, on_player_died)
Event.add(defines.events.on_entity_damaged, on_entity_damaged, {
    {filter = "type", type = 'character'},
    {filter = "type", type = 'electric-turret'}
    })
Event.add(defines.events.on_entity_died, on_entity_died)

local function dispatch_player_event(event, skills)
    local player = game.players[event.player_index]
    if not player or not player.valid or player.force.name ~= 'player' then return end
    local learned, quality = player_skills(WPT.get(), player)
    for _, skill in ipairs(skills) do
        if learned[skill] == true then
            tianfu_trigger_skill[skill](player, event, quality[skill] or 1)
        end
    end
end

local craft_skills = {'shoucuo_de_shen', 'shouyiren'}
local area_skills = {'htms', 'zhaohuan_kongxi', 'shencizhishou', 'juntuanhaoling', 'gongbingcanmou'}

local function on_player_crafted_item(event)
    dispatch_player_event(event, craft_skills)
end

Event.add(defines.events.on_player_crafted_item, on_player_crafted_item)

local function on_player_deconstructed_area(event)
    dispatch_player_event(event, area_skills)
end

Event.add(defines.events.on_player_deconstructed_area, on_player_deconstructed_area)

return Public
