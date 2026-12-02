-- tianfu.lua —— 天赋系统核心：职业选择＋5 选 1 抽选（choise_zhiye/choise_skill，刷新递增计价）、黑名单、
-- 被动天赋每 tick 轮询生效（on_tick）、护盾（影血剑/护身符）与天使免死的死亡拦截、胶囊触发、击杀/受击类被动。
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

-- ===== 天赋刷新（5选1重抽）=====
-- 首刷 TIANFU_REFRESH_BASE_COST 金币，本次选择期内每刷一次 +TIANFU_REFRESH_COST_STEP，
-- 选完天赋（新一轮 choise_skill）后自动重置回首刷价
local TIANFU_REFRESH_BASE_COST = 10000
local TIANFU_REFRESH_COST_STEP = 5000

-- ===== 天赋黑名单 =====
-- 黑名单中的天赋：①无法在天赋选择界面被选中；②不会在周期性天赋触发函数（on_tick）中生效。
local tianfu_blacklist = {
    ['tls'] = '通灵术',
    ['hmds'] = '黑魔导师',
    ['zhs'] = '黑暗召唤',
    ['wlfs'] = '亡灵法师',
    ['wanglingdajun'] = '秽土转生',
    ['mdt'] = '魔盗团',
    ['guanjia'] = '管家',
    ['jiantazhe'] = '践踏者',
    ['wuqidashi'] = '电磁专家',
    ['zhiming'] = '会心一击'
}
local function is_tianfu_blacklisted(skill_name)
    -- 只认文件顶部的静态黑名单。
    return tianfu_blacklist[skill_name] ~= nil
end


-- 检查玩家是否学习了特定天赋（用于触发天赋判断）
function Public.is_learned(player, skill_id)
    local main_table = WPT.get()
    if not main_table.tianfu_enabled[player.index] then
        main_table.tianfu_enabled[player.index] = {}
    end
    return main_table.tianfu_enabled[player.index][skill_id] == true
end

-- 检查玩家是否学习过特定天赋（用于天赋选择判断，无论启用还是禁用）
function Public.has_learned(player, skill_id)
    local main_table = WPT.get()
    if not main_table.tianfu_enabled[player.index] then
        main_table.tianfu_enabled[player.index] = {}
    end
    return main_table.tianfu_enabled[player.index][skill_id] ~= nil
end


    local function create_damage_floating_text(target_entity, damage_amount, damage_type, player)
    
    -- 根据伤害类型选择颜色
    local color = {r = 1, g = 0.5, b = 0} -- 橙色

    
    -- 在目标位置上方显示伤害数值
    local text_position = {
        x = target_entity.position.x,
        y = target_entity.position.y - 1.5
    }
    
    -- 创建漂浮文本
    player.create_local_flying_text({
        text = tostring(math.floor(damage_amount)),
        position = text_position,
        color = color,
        time_to_live = 60, -- 1秒
        speed = 1.5
    })
end

local function deal_damage_with_floating_text(target_entity, player, damage_amount, damage_type)
    if type(damage_amount) ~= 'number' or damage_amount <= 0 then
        return false
    end     
    local this=WPT.get()
    local damage_multiplier = this.damage_multiplier or 1
    local final_damage = damage_amount * damage_multiplier
    damage_type = damage_type or 'explosion'
    create_damage_floating_text(target_entity, final_damage, damage_type, player)
    target_entity.damage(final_damage, 'player', damage_type, player.character)
 
    return true
end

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
        caption = { 'tianfu.choise_zhiye' },
        name = 'choise_zhiye_frame',
        direction = 'vertical'
    }
    frame.force_auto_center()

    -- 添加说明文本
    local label = frame.add({
        type = 'label',
        caption = { 'tianfu.choise_zhiye' }
    })
    label.style.font = 'heading-2'
    label.style.font_color = { r = 0.0, g = 0.5, b = 1.0 }
    -- 添加职业选择按钮
    -- 为每个职业选项添加一个键，用于创建按钮名称
    local zhiye_with_keys = { {
        key = '随机',
        name = { 'tianfu.random' },
        tooltip = ''
    }, {
        key = '战士',
        name = { 'tianfu.zhiye_zhanshi' },
        tooltip = { 'tianfu.zhiye_zhanshi_tip' }
    }, {
        key = '法师',
        name = { 'tianfu.zhiye_fashi' },
        tooltip = { 'tianfu.zhiye_fashi_tip' }
    }, {
        key = '建造者',
        name = { 'tianfu.zhiye_builder' },
        tooltip = { 'tianfu.zhiye_builder_tip' }
    } }

    for _, zhiye_data in pairs(zhiye_with_keys) do
        local button = frame.add({
            type = 'button',
            name = 'zhiye_' .. zhiye_data.key,
            tooltip = zhiye_data.tooltip,
            caption = zhiye_data.name
        })
        button.style.font = 'heading-2'
        button.style.minimal_width = 160
    end
end

-- tier: 品质档位 'low'(默认) / 'mid' / 'high'，仅透传给候选卡片 roll，不落 global。
-- 只有商店"中级/高级购买天赋"会传 mid/high；其余调用(进游戏/选职业/重开)不传→默认 low。
-- is_refresh: 天赋刷新按钮的重抽标记；true 时不重置刷新计数（递增价继续），并在暂存表读档位
-- 天赋抽选核心：必须先选职业（未选则弹职业界面）；品质档位（low/mid/high）贯穿刷新（重抽保持同档）；
-- 非刷新入口一律清零刷新次数＝递增价回到首刷价（this.xuanze 闸防重复弹窗）。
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

    local selected = {}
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
        caption = { 'tianfu.choise_skill' },
        name = '选择你的天赋',
        direction = 'vertical'
    }
    frame.force_auto_center()

    -- 获取玩家职业
    local zhiye = main_table.zhiye[player.name]

    -- 准备天赋选项列表
    local skill_options = {}

    -- 判断是否为第一次选择天赋
    local is_first_selection = false
    if not main_table.tianfu_count[player.index] or main_table.tianfu_count[player.index] == 0 then
        is_first_selection = true
    end

    -- 定义第一次选择时的固定天赋
    local fixed_skill = nil
    if is_first_selection then
        if zhiye == '建造者' and not is_tianfu_blacklisted('fuzhushou') then
            fixed_skill = 'fuzhushou'  -- 辅助手（该天赋被禁用时，则不再作为固定天赋）
        elseif zhiye == '战士' then
            fixed_skill = 'genben'  -- 小跟班
        elseif zhiye == '法师' then
            fixed_skill = 'mijingzhang'  -- 魔晶杖
        end
    end

    -- 根据职业确定天赋选择逻辑
    if zhiye == '随机' then
        -- 随机职业：从所有天赋中选择5个未学习的天赋
        local all_unlearned = {}
        for _, skill_name in ipairs(this.all_skill) do
            if not is_tianfu_blacklisted(skill_name) and not Public.has_learned(player, skill_name) then
                all_unlearned[#all_unlearned + 1] = skill_name
            end
        end

        -- 从所有未学习的天赋中随机选择5个
        local temp_unlearned = {}
        for _, skill_name in ipairs(all_unlearned) do
            temp_unlearned[#temp_unlearned + 1] = skill_name
        end
        for i = 1, math.min(5, #temp_unlearned), 1 do
            local num = random_k(player.index, #temp_unlearned)
            skill_options[#skill_options + 1] = temp_unlearned[num]
            table.remove(temp_unlearned, num)
        end
    else
        -- 特定职业：根据职业获取对应分类
        local zhiye_key = ''
        if zhiye == '法师' then
            zhiye_key = 'mage'
        elseif zhiye == '战士' then
            zhiye_key = 'fighter'
        elseif zhiye == '建造者' then
            zhiye_key = 'builder'
        end

        -- 获取对应职业分类的天赋（3个）
        if zhiye_key ~= '' and tianfu_categories[zhiye_key] then
            -- 筛选该分类中未学习的天赋
            local class_unlearned = {}
            for _, skill_name in ipairs(tianfu_categories[zhiye_key]) do
                if not is_tianfu_blacklisted(skill_name) and not Public.has_learned(player, skill_name) then
                    if fixed_skill and skill_name == fixed_skill then
                    else
                        class_unlearned[#class_unlearned + 1] = skill_name
                    end
                end
            end

            -- 随机选择3个职业天赋
            local temp_class = {}
            for _, skill_name in ipairs(class_unlearned) do
                temp_class[#temp_class + 1] = skill_name
            end
            for i = 1, math.min(3, #temp_class), 1 do
                local num = random_k(player.index, #temp_class)
                skill_options[#skill_options + 1] = temp_class[num]
                table.remove(temp_class, num)
            end
        end

        -- 获取其他分类的天赋（2个）
        local other_unlearned = {}
        local other_seen = {}
        for category_key, category_skills in pairs(tianfu_categories) do
            -- 跳过当前职业的分类
            if category_key ~= zhiye_key then
                for _, skill_name in ipairs(category_skills) do
                    -- 确保天赋未被学习且不在已选择的列表中
                    if not is_tianfu_blacklisted(skill_name) and not Public.has_learned(player, skill_name)
                        and not other_seen[skill_name] then
                        local already_selected = false
                        for _, selected_skill in ipairs(skill_options) do
                            if selected_skill == skill_name then
                                already_selected = true
                                break
                            end
                        end
                        if not already_selected then
                            -- 如果有固定天赋，则跳过它
                            if fixed_skill and skill_name == fixed_skill then
                            else
                                other_seen[skill_name] = true
                                other_unlearned[#other_unlearned + 1] = skill_name
                            end
                        end
                    end
                end
            end
        end

        -- 如果有固定天赋，则选择1个其他天赋；否则选择2个其他天赋
        local other_count = fixed_skill and 1 or 2
        local temp_other = {}
        for _, skill_name in ipairs(other_unlearned) do
            temp_other[#temp_other + 1] = skill_name
        end
        for i = 1, math.min(other_count, #temp_other), 1 do
            local num = random_k(player.index, #temp_other)
            skill_options[#skill_options + 1] = temp_other[num]
            table.remove(temp_other, num)
        end

        if fixed_skill and not is_tianfu_blacklisted(fixed_skill) then
            local already_has_fixed = false
            for _, selected_skill in ipairs(skill_options) do
                if selected_skill == fixed_skill then
                    already_has_fixed = true
                    break
                end
            end
            if not already_has_fixed then
                table.insert(skill_options, math.min(4, #skill_options + 1), fixed_skill)
            end
        end
    end

    -- 如果通过上述方式没有足够的天赋，从所有未学习的天赋中补充
    if #skill_options < 5 then
        local all_unlearned = {}
        for _, skill_name in ipairs(this.all_skill) do
            if not is_tianfu_blacklisted(skill_name) and not Public.has_learned(player, skill_name) then
                -- 检查是否已在选项列表中
                local already_in_list = false
                for _, selected_skill in ipairs(skill_options) do
                    if selected_skill == skill_name then
                        already_in_list = true
                        break
                    end
                end
                if not already_in_list then
                    all_unlearned[#all_unlearned + 1] = skill_name
                end
            end
        end

        -- 随机选择补充的天赋
        local temp_unlearned2 = {}
        for _, skill_name in ipairs(all_unlearned) do
            temp_unlearned2[#temp_unlearned2 + 1] = skill_name
        end
        for i = 1, math.min(5 - #skill_options, #temp_unlearned2), 1 do
            local num = random_k(player.index, #temp_unlearned2)
            skill_options[#skill_options + 1] = temp_unlearned2[num]
            table.remove(temp_unlearned2, num)
        end
    end

    -- 创建天赋选择按钮（确保没有重复的技能）
    local unique_skills = {}
    local seen_skills = {}

    -- 过滤出唯一的技能
    for _, skill_name in ipairs(skill_options) do
        if not seen_skills[skill_name] then
            seen_skills[skill_name] = true
            unique_skills[#unique_skills + 1] = skill_name
        end
    end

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
        local card = cards_flow.add({
            type = 'frame',
            name = 'card_' .. skill_name,
            direction = 'vertical'
        })
        card.style.minimal_width = 160
        card.style.maximal_width = 160
        card.style.padding = 8
        card.style.vertically_stretchable = true

        -- 1. 天赋名称（居中、字号、颜色按品质变化）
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
        name_label.style.font_color = q_color_ui
        name_label.style.single_line = false
        name_label.style.maximal_width = 140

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
        desc_label.style.maximal_width = 140
        desc_label.style.horizontal_align = 'center'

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
    refresh_flow.style.horizontal_align = 'right'
    refresh_flow.style.top_padding = 8
    local refresh_btn = refresh_flow.add({
        type = 'button',
        name = 'tianfu_refresh_button',
        caption = { 'amap.tianfu_refresh_btn', refresh_cost },
        tooltip = { 'amap.tianfu_refresh_tip', TIANFU_REFRESH_BASE_COST, TIANFU_REFRESH_COST_STEP },
        tags = { tianfu_refresh = true },
        mouse_button_filter = { 'left' }
    })
    refresh_btn.style.font = 'heading-2'
    refresh_btn.style.minimal_width = 220
    refresh_btn.style.minimal_height = 40

    if not main_table.tianfu_count[player.index] then
        main_table.tianfu_count[player.index] = 0
    end
    main_table.tianfu_count[player.index] = main_table.tianfu_count[player.index] + 1
end

-- tier: 'low'(默认) / 'mid' / 'high'，由商店购买入口传入，透传给 choise_skill 决定 roll 档位
function Public.get_new_tianfu(player, tier)
    choise_skill(player, tier)
end

local function on_player_joined_game(event)
    local this = TPT.get()
    local player = game.players[event.player_index]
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
    if event.element.parent.name == 'choise_zhiye_frame' then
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
        event.element.parent.destroy()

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

-- 扳机类代码
local function have_learn(player, skill)
    return Public.is_learned(player, skill)
end

local function get_chaopin_cooldown(player_index, player_name, base_cooldown)
    local owners = (TPT.get().skill_owners or {})['chaopindianwang']
    if not owners or not owners[player_index] then
        return base_cooldown
    end
    local main_table = WPT.get()
    if not ((main_table.tianfu_enabled[player_index] or {}).chaopindianwang == true) then
        return base_cooldown
    end
    local rpg_t = rpgtable.get('rpg_t')
    local mana_max = rpg_t[player_index] and rpg_t[player_index].mana_max or 0
    if mana_max < 100 then
        return base_cooldown
    end
    local q = ((main_table.skill[player_name] or {}).chaopindianwang) or 1
    local cap = 0.3 * ({1, 1.2, 1.4, 1.6, 1.8})[q]
    local reduction = math.min(cap, math.floor(mana_max / 100) * 0.01)
    return math.max(1, math.floor(base_cooldown * (1 - reduction)))
end

-- 被动天赋主轮询（每 tick，全库最高频事件之一）：遍历在线玩家已启用天赋的持续效果；
-- 另含一次性 RPG 四维下限修复（fix_tianfu_1_done 闸，只跑一次）。性能敏感：新增被动判断先掂量每 tick 代价。
local function on_tick()
    local this = TPT.get()
    local current_tick = game.tick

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

        -- 先在局部表里建完整桶链，成功后再原子替换 this.due_buckets：
        -- 中途抛错（event_core 用 xpcall 吞异常）时旧桶原样保留，不会出现「桶已清空、重建没做完」的半截态。
        local rebuilt_buckets = {}
        local rebuilt_skills = 0
        for player_name, skills in pairs(this.player_time_skills) do
            local player_index = nil
            for idx, p in pairs(game.players) do
                if p.name == player_name then
                    player_index = idx
                    break
                end
            end
            if player_index then
                for skill_name, _ in pairs(skills) do
                    local cooldown = (time_skills[skill_name] or {}).time or 60
                    if cooldown <= 0 then cooldown = 1 end
                    cooldown = get_chaopin_cooldown(player_index, player_name, cooldown)
                    local next_tick = current_tick + cooldown
                    local next_bucket = rebuilt_buckets[next_tick]
                    if not next_bucket then
                        next_bucket = {}
                        rebuilt_buckets[next_tick] = next_bucket
                    end
                    local next_player_skills = next_bucket[player_index]
                    if not next_player_skills then
                        next_player_skills = {}
                        next_bucket[player_index] = next_player_skills
                    end
                    next_player_skills[#next_player_skills + 1] = skill_name
                    rebuilt_skills = rebuilt_skills + 1
                end
            end
        end

        this.due_buckets = rebuilt_buckets   -- 原子替换：旧桶只在完整重建后才会被替换
        this.fix_tianfu_1_done = true        -- 重建成功即置位（不再等日志之后）
        log('[FIX-TIANFU-1] 存量修复完成: 四维钳制=' .. clamped_players .. ' 人, due_buckets 链重建=' .. rebuilt_skills .. ' 条')
    end

    -- 查当前 tick 的到期桶，桶里只放当前 tick 到期的 time_skill
    local bucket = this.due_buckets[current_tick]
    if bucket then
        -- 先摘桶再处理：之后即使调用抛错（event_core 用 xpcall 吞异常），也不会留下“半截桶”或跳过清理。
        this.due_buckets[current_tick] = nil
        local main_table = WPT.get()
        local enabled_all = main_table.tianfu_enabled
        local q_all = main_table.skill
        local player_time_skills = this.player_time_skills
        local time_skill_funcs = tianfu_time_skill
        -- time_skills 已是顶部 local（tianfu_time_skill.time_skills 的引用）

        -- 第一遍：只做登记（纯表操作），把要调用的技能收进 pending_calls；登记与调用解耦
        local pending_calls = {}
        for player_index, skills in pairs(bucket) do
            local player = game.players[player_index]
            if not player or not player.valid then
                goto next_player
            end
            -- can_call 控制是否真正调用天赋：断线/副本内/AFK/死亡等待重生时仍登记下一次到期，保持桶调度链不断
            local can_call = player.connected
                             and player.force.name == 'player'
                             and player.afk_time <= 36000
                             and player.character and player.character.valid
            local enabled = enabled_all[player_index] or {}
            local q_table = q_all[player.name] or {}
            local p_time_skills = player_time_skills[player.name]
            -- GUI 冷却条读取 skill_cooldowns[player_index][skill] 计算 last_used
            local cooldowns_all = this.skill_cooldowns
            local player_cooldowns = cooldowns_all[player_index]
            if not player_cooldowns then
                player_cooldowns = {}
                cooldowns_all[player_index] = player_cooldowns
            end

            for _, skill_name in ipairs(skills) do
                -- ★ 无条件优先登记下一次到期（只要技能未删除），与是否调用/触发成功完全解耦
                local skill_still_learned = p_time_skills and p_time_skills[skill_name]
                if skill_still_learned then
                    local cooldown = (time_skills[skill_name] or {}).time or 60
                    if cooldown <= 0 then cooldown = 1 end
                    cooldown = get_chaopin_cooldown(player_index, player.name, cooldown)
                    local next_tick = current_tick + cooldown
                    local next_bucket = this.due_buckets[next_tick]
                    if not next_bucket then
                        next_bucket = {}
                        this.due_buckets[next_tick] = next_bucket
                    end
                    local next_player_skills = next_bucket[player_index]
                    if not next_player_skills then
                        next_player_skills = {}
                        next_bucket[player_index] = next_player_skills
                    end
                    next_player_skills[#next_player_skills + 1] = skill_name
                end

                -- 可调用条件与函数解析都放到第一遍，真正调用留给第二遍
                if can_call and skill_still_learned
                   and not is_tianfu_blacklisted(skill_name)
                   and enabled[skill_name] ~= false then
                    if time_skill_funcs[skill_name] then
                        -- 每项四个连续槽：玩家、技能名、品质、原冷却子表。
                        local i = #pending_calls
                        pending_calls[i + 1] = player
                        pending_calls[i + 2] = skill_name
                        pending_calls[i + 3] = q_table[skill_name] or 1
                        pending_calls[i + 4] = player_cooldowns
                    end
                end
            end
            ::next_player::
        end

        -- 第二遍：真正调用；触发时刻与调用同点，异常只会中断本次调用，不影响第一遍的登记与上面的摘桶
        for i = 1, #pending_calls, 4 do
            local skill_name = pending_calls[i + 1]
            pending_calls[i + 3][skill_name] = current_tick
            time_skill_funcs[skill_name](pending_calls[i], pending_calls[i + 2])
        end
    end

    -- 每 3600 tick（约 1 分钟）清理一次
    if current_tick - (this.last_bucket_clean or 0) > 3600 then
        for tick, _ in pairs(this.due_buckets) do
            if tick < current_tick then
                this.due_buckets[tick] = nil
            end
        end
        this.last_bucket_clean = current_tick
    end

    if current_tick % 3 ~= 0 then
        return
    end

    -- 按原玩家顺序轮转。只找这一批要处理的人，索引越界时仍回到当前第一人。
    local first_player, current_player
    local eligible_count = 0
    for _, player in pairs(game.players) do
        if player.valid and player.connected and player.force.name == 'player' then
            eligible_count = eligible_count + 1
            first_player = first_player or player
            if eligible_count == this.batch_player_index then
                current_player = player
                break
            end
        end
    end

    if eligible_count == 0 then
        this.batch_player_index = 1
        return
    elseif this.batch_player_index > eligible_count then
        this.batch_player_index = 1
        current_player = first_player
    end

    if current_player and current_player.valid and current_player.connected then
        if not this.choise_skill[current_player.name] then
            -- 先置位再调用：调用抛错时不会退化成每 3 tick 重建一次天赋面板
            this.choise_skill[current_player.name] = true
            choise_skill(current_player)
        end
    end

    -- 移动到下一个玩家
    this.batch_player_index = this.batch_player_index + 1
end

-- 独立的学习新天赋时钟事件（每10秒执行一次：600 tick）
local function on_tick_learn_skill()
    -- 获取当前连接的玩家列表（过滤副本玩家）
    local connected_players = {}
    for _, player in pairs(game.players) do
        if player.valid and player.connected and player.force.name == 'player' then
            table.insert(connected_players, player)
        end
    end

    -- 如果没有玩家，直接返回
    if #connected_players == 0 then
        return
    end

    -- 学习新天赋逻辑
    for _, player in pairs(connected_players) do
        local rpg_t = rpgtable.get('rpg_t')
        local main_table = WPT.get()

        local frame = player.gui.screen['选择你的天赋']
        -- 天赋间隔经 World 框架配置表按世界查询：默认 35；竞技场等声明 tianfu_jiange=15
        local jiange = World.get_field(main_table.world_number, 'tianfu_jiange') or 35
        -- 检查必要的变量是否存在
        if rpg_t[player.index] and rpg_t[player.index].level and main_table.tianfu_count and main_table.tianfu_count[player.index] then
            if math.floor(rpg_t[player.index].level / jiange) > main_table.tianfu_count[player.index] - 1 and
                is_gui_visible(frame) == false then
                main_table.skill_canchoise[player.name] = 1
            end
        end
        local learned = main_table.tianfu_enabled[player.index] or {}
        if learned.yanshu == true then
            rpg_t[player.index].vitality = 10
            rpg_t[player.index].strength = 10
        end
    end
end







local function yinxuejian_shield(event)
    local this = TPT.get()
    -- 检查实体是否有效且是玩家角色
    local entity = event.entity
    if not entity or not entity.valid or entity.name ~= 'character' then
        return
    end

    -- 获取玩家对象
    local player = entity.player
    if not player or not player.valid then
        return
    end

    -- 获取伤害值
    local damage = event.final_damage_amount
    if not this.yinxuejian_shield[player.index] then 
        this.yinxuejian_shield[player.index] = 0
    end
    -- 如果玩家受到了伤害且护盾量>0，直接给玩家加血。
    if damage > 0 and this.yinxuejian_shield[player.index] > 0 then
        if this.yinxuejian_shield[player.index] > damage then
            this.yinxuejian_shield[player.index] = this.yinxuejian_shield[player.index] - damage
        else
            player.character.health = player.character.health + this.yinxuejian_shield[player.index]
            this.yinxuejian_shield[player.index] = 0
        end
    end
end

local function hushenfu_shield(event)
    local this = TPT.get()
    -- 检查实体是否有效且是玩家角色
    local entity = event.entity
    if not entity or not entity.valid or entity.name ~= 'character' then
        return
    end

    -- 获取玩家对象
    local player = entity.player
    if not player or not player.valid then
        return
    end

    -- 获取伤害值
    local damage = event.final_damage_amount
    if not this.hushenfu_shield[player.index] then
        this.hushenfu_shield[player.index] = 0
    end

    -- 如果玩家受到了伤害且护盾量>0，用护盾把这次伤害治回来。
    -- 护盾按实际伤害扣减（不再用 +1 抵消），回血量＝min(本次伤害, 剩余护盾)：既不超治，也不会越挨打越硬。
    if damage > 0 and this.hushenfu_shield[player.index] > 0 then
        local shield = this.hushenfu_shield[player.index]
        local heal = damage
        if heal > shield then
            heal = shield
        end
        this.hushenfu_shield[player.index] = shield - heal
        player.character.health = player.character.health + heal
    end
end

-- 死亡拦截链入口：先判副本隔离（副本死亡不吃主世界天赋、主世界天使不救副本），再走天使（tianshi）复活判定；
-- 护盾类（影血剑/护身符）不在死亡时处理，而在 on_entity_damaged 里回血。
local function on_pre_player_died(event)
    local this = TPT.get()
    local dying_player = game.players[event.player_index]
    if not dying_player then return end

    -- 副本隔离：副本玩家死亡不触发主世界天赋（天使、relife、willdie、yanshu 等）
    -- 同时主世界的天使也不会救副本里的玩家
    if dying_player.force.name ~= 'player' then return end

    local owners = this.skill_owners and this.skill_owners['tianshi']
    if owners then
        local main_table = WPT.get()
        local q_all = main_table.skill
        local enabled_all = main_table.tianfu_enabled
        for player_index, _ in pairs(owners) do
            local player1 = game.players[player_index]
            if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                local learned = enabled_all[player_index] or {}
                if learned.tianshi == true then
                    local q = (q_all[player1.name] or {}).tianshi or 1
                    if tianfu_trigger_skill.tianshi(player1, dying_player, q) then
                        goto abc
                    end
                end
            end
        end
    end

    local player = dying_player

    local main_table = WPT.get()
    local learned = main_table.tianfu_enabled[player.index] or {}
    local q_table = main_table.skill[player.name] or {}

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

    if event.cause and event.cause.valid and event.cause.name == 'character' then
        local attacker = event.cause.player
        if attacker and attacker.valid and attacker.force == player.force then
            if player.character and player.character.valid then
                local surface = player.character.surface
                local enemies = surface.count_entities_filtered({
                    position = player.character.position,
                    radius = 12,
                    force = 'enemy'
                })
                if enemies == 0 then
                    local coin_count = attacker.get_item_count('coin')
                    if coin_count > 0 then
                        attacker.remove_item({name = 'coin', count = coin_count})
                        player.insert({name = 'coin', count = coin_count})
                    end
                    if attacker.character and attacker.character.valid then
                        attacker.character.die()
                    end
                    if player.character and player.character.valid then
                        player.character.health = player.character.max_health
                    end
                end
            end
        end
    end

    ::abc::
end

local function on_player_mined_entity(event)
    local player = game.players[event.player_index]

    local entity = event.entity

    if not entity.valid then
        return
    end

    if entity.type ~= "simple-entity" then
        return
    end

    -- 副本隔离：副本玩家挖矿不触发主世界天赋
    if player.force.name ~= 'player' then return end

    local main_table = WPT.get()
    local learned = main_table.tianfu_enabled[player.index] or {}
    local q_table = main_table.skill[player.name] or {}

    if learned.liliangup == true then
        tianfu_trigger_skill.liliangup(player, q_table.liliangup or 1)
    end
    if learned.hyll == true then
        tianfu_trigger_skill.hyll(player, q_table.hyll or 1)
    end

    -- 检查是否学习了皇帝天赋，如果是，清除武器库存
    if learned.hd == true then
        local gun_inventory = player.get_inventory(defines.inventory.character_guns)
        if gun_inventory then
            for _, item_data in pairs(gun_inventory.get_contents()) do
                player.remove_item {
                    name = item_data.name,
                    count = item_data.count,
                    quality = item_data.quality
                }
            end
        end
    end
end

function Public.on_player_used_capsule(event)
    local this = TPT.get()
    local player = game.players[event.player_index]
    local item = event.item

    -- 副本隔离：副本玩家用胶囊不触发主世界天赋
    if player.force.name ~= 'player' then return end

    local main_table = WPT.get()
    local learned = main_table.tianfu_enabled[player.index] or {}
    local q_table = main_table.skill[player.name] or {}

    if learned.yhw == true and item.name ~= 'discharge-defense-remote' then
        local position = event.position
        tianfu_trigger_skill.yhw(player, position, item.name, q_table.yhw or 1)
    end

    if learned.hd == true and item.name ~= 'raw-fish' then
        for quality_name, _ in pairs(prototypes.quality) do
            player.remove_item {
                name = item.name,
                count = 999999999,
                quality = quality_name
            }
        end
    end
    if learned.xybg == true and item.name == 'raw-fish' then
        tianfu_trigger_skill.xybg(player, q_table.xybg or 1)
    end
    if learned.mdt == true and item.name == 'raw-fish' then
        tianfu_trigger_skill.mdt(player, q_table.mdt or 1)
    end
    if learned.yl == true and item.name == 'raw-fish' then
        tianfu_trigger_skill.yl(player, event.position, q_table.yl or 1)
    end
    if learned.bei_dong_zhao_huan == true and item.name == 'raw-fish' then
        tianfu_trigger_skill.bei_dong_zhao_huan(player, q_table.bei_dong_zhao_huan or 1)
    end

    if item.name == 'raw-fish' then
        local owners = this.skill_owners and this.skill_owners['yfz']
        if owners then
            local q_all = main_table.skill
            local enabled_all = main_table.tianfu_enabled
            for player_index, _ in pairs(owners) do
                local player1 = game.players[player_index]
                if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                    local learned1 = enabled_all[player_index] or {}
                    if learned1.yfz == true then
                        local q = (q_all[player1.name] or {}).yfz or 1
                        tianfu_trigger_skill.yfz(player1, player, q)
                    end
                end
            end
        end
    end

    -- 处理集卡天赋的鱼计数
    if item.name == 'raw-fish' and learned.jika == true then
        -- 初始化玩家的鱼计数
        if not this.fish_count[player.index] then
            this.fish_count[player.index] = 0
        end
        -- 增加鱼使用计数
        this.fish_count[player.index] = this.fish_count[player.index] + 1

        -- 检查是否达到抽奖条件（每1200条鱼）
        if this.fish_count[player.index] >= 1200 then
                -- 执行抽奖
                tianfu_trigger_skill.jika(player, q_table.jika or 1)
                -- 重置计数
                this.fish_count[player.index] = 0
            end
    end

    -- 检查是否学习了鱼宝宝天赋
    if item.name == 'raw-fish' and learned.yubaobao == true then
        tianfu_trigger_skill.yubaobao(player, q_table.yubaobao or 1)
    end

    -- 检查是否学习了喂养天赋
    if item.name == 'raw-fish' and learned.weiyang == true then
        tianfu_trigger_skill.weiyang(event,player, q_table.weiyang or 1)
    end

    -- 检查是否学习了闪电五连鞭天赋
    if item.name == 'raw-fish' and learned.shandianwulianbian == true then
        tianfu_trigger_skill.shandianwulianbian(player, q_table.shandianwulianbian or 1)
    end

    -- 检查是否学习了成双成对天赋
    if learned.chengshuangchengdui == true then
        -- 检查是否是剧毒胶囊或减速胶囊
        if item.name == 'poison-capsule' or item.name == 'slowdown-capsule' then
            tianfu_trigger_skill.chengshuangchengdui(player, event.position, item.name, q_table.chengshuangchengdui or 1)
        end
    end

    if learned.lianjinpeidui == true and (item.name == 'poison-capsule' or item.name == 'slowdown-capsule' or item.name == 'raw-fish') then
        tianfu_trigger_skill.lianjinpeidui(player, event.position, item.name, q_table.lianjinpeidui or 1)
    end
end

local function on_player_died(event)
    local player = game.players[event.player_index]
    local cause = event.cause
    if cause then
        if cause.valid then

        end
    end

    -- 副本隔离：副本玩家死亡不触发其他玩家的复仇类天赋（fcz/tjjz/dijiaojiaotu）
    -- 仅主世界玩家才会响应主世界玩家的死亡事件
    if player.force.name ~= 'player' then return end

    local this = TPT.get()
    local main_table = WPT.get()
    local q_all = main_table.skill
    local enabled_all = main_table.tianfu_enabled
    local owners_all = this.skill_owners or {}

    -- fcz
    local owners_fcz = owners_all.fcz
    if owners_fcz then
        for player_index, _ in pairs(owners_fcz) do
            local player1 = game.players[player_index]
            if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                local learned1 = enabled_all[player_index] or {}
                if learned1.fcz == true then
                    local q = (q_all[player1.name] or {}).fcz or 1
                    tianfu_trigger_skill.fcz(player1, q)
                end
            end
        end
    end

    -- tjjz
    local owners_tjjz = owners_all.tjjz
    if owners_tjjz then
        for player_index, _ in pairs(owners_tjjz) do
            local player1 = game.players[player_index]
            if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                local learned1 = enabled_all[player_index] or {}
                if learned1.tjjz == true then
                    local q = (q_all[player1.name] or {}).tjjz or 1
                    tianfu_trigger_skill.tjjz(player1, q)
                end
            end
        end
    end

    -- dijiaojiaotu
    local owners_djjt = owners_all.dijiaojiaotu
    if owners_djjt then
        for player_index, _ in pairs(owners_djjt) do
            local player1 = game.players[player_index]
            if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                local learned1 = enabled_all[player_index] or {}
                if learned1.dijiaojiaotu == true then
                    local q = (q_all[player1.name] or {}).dijiaojiaotu or 1
                    tianfu_trigger_skill.dijiaojiaotu(player1, { player = player }, q)
                end
            end
        end
    end

    local owners_ylw = owners_all.yinglingwange
    if owners_ylw then
        local dead_max_health = (this.yinglingwange_maxhp or {})[event.player_index] or 0
        this.yinglingwange_maxhp[event.player_index] = nil
        if dead_max_health > 0 then
            for player_index, _ in pairs(owners_ylw) do
                local player1 = game.players[player_index]
                if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                    local learned1 = enabled_all[player_index] or {}
                    if learned1.yinglingwange == true then
                        local q = (q_all[player1.name] or {}).yinglingwange or 1
                        tianfu_trigger_skill.yinglingwange(player1, player, dead_max_health, q)
                    end
                end
            end
        end
    end

    local owners_yczx = owners_all.yichanzhixingren
    if owners_yczx then
        for player_index, _ in pairs(owners_yczx) do
            local player1 = game.players[player_index]
            if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                local learned1 = enabled_all[player_index] or {}
                if learned1.yichanzhixingren == true then
                    local q = (q_all[player1.name] or {}).yichanzhixingren or 1
                    tianfu_trigger_skill.yichanzhixingren(player1, player, q)
                end
            end
        end
    end
end

local function on_entity_died(event)
    local this = TPT.get()
    if not event.entity then
        return
    end
    if not event.entity.valid then
        return
    end
    if event.entity.name == 'gun-turret' and event.entity.force == game.forces.player then
        return
    end

    if not event.cause then
        return
    end
    if not event.cause.valid then
        return
    end

    if not event.entity.valid then
        return
    end
    if event.entity.force ~= game.forces.enemy then
        return
    end

    -- 1000波以后特殊的DEBUFF处理
    local wave_number = WD.get('wave_number')
    if wave_number >= 1000 and event.cause.name == 'character' then
        local player = event.cause.player
        if player and player.valid then
            -- 检查是否击杀了虫巢或沙虫
            local spawner_names = {
                ['biter-spawner'] = true,
                ['spitter-spawner'] = true,
                ['small-worm-turret'] = true,
                ['medium-worm-turret'] = true,
                ['big-worm-turret'] = true,
                ['behemoth-worm-turret'] = true
            }

            if spawner_names[event.entity.name] then
                local spawner = event.entity
                if player.character and player.character.valid and player.character.surface == spawner.surface then
                    local surface = spawner.surface
                    if surface and surface.valid then
                        surface.create_entity({
                            name = 'demolisher-ash-sticker',
                            position = spawner.position,
                            source = spawner,
                            target = player.character,
                            force = 'enemy',
                        })
                    end
                end
            end


        end
    end

    -- 检查是否是战斗无人机杀死的敌人
    if event.cause.type == 'combat-robot' and event.cause.force == game.forces.player then
        local player = event.cause.last_user
        if player then
            local main_table = WPT.get()
            local learned = main_table.tianfu_enabled[player.index] or {}
            local q_table = main_table.skill[player.name] or {}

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

    local turret_types = {
        ['ammo-turret'] = true,
        ['electric-turret'] = true,
        ['fluid-turret'] = true
    }

    if turret_types[event.cause.type] and event.cause.force == game.forces.player then
        local main_table = WPT.get()
        local q_all = main_table.skill
        local enabled_all = main_table.tianfu_enabled
        local owners = this.skill_owners and this.skill_owners['dgjx']
        if owners then
            for player_index, _ in pairs(owners) do
                local player1 = game.players[player_index]
                if player1 and player1.valid and player1.connected and player1.force.name == 'player' then
                    local learned1 = enabled_all[player_index] or {}
                    if learned1.dgjx == true then
                        local q = (q_all[player1.name] or {}).dgjx or 1
                        tianfu_trigger_skill.dgjx(player1, q)
                    end
                end
            end
        end

        return
    end

    --如果是玩家杀死的敌人
    if event.cause.name == 'character' then
        local player = event.cause.player
        local entity = event.entity

        if player and player.valid then
            local main_table = WPT.get()
            local learned = main_table.tianfu_enabled[player.index] or {}
            local q_table = main_table.skill[player.name] or {}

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

        return
    end
end


local function on_tick_shengguangzhongji()
    local rpg_t = rpgtable.get('rpg_t')
    local this = TPT.get()
    local main_table = WPT.get()
    local owners = this.skill_owners or {}

    local gongshengti_owners = owners.gongshengti
    local mijingzhang_owners = owners.mijingzhang
    local shengguangzhongji_owners = owners.shengguangzhongji
    local shuangrenjian_owners = owners.shuangrenjian

    if not gongshengti_owners and not mijingzhang_owners
       and not shengguangzhongji_owners and not shuangrenjian_owners then
        return
    end

    local q_all = main_table.skill
    local enabled_all = main_table.tianfu_enabled

    for _, player in pairs(game.connected_players) do
        if not player.valid or not player.character or not player.character.valid
           or player.force.name ~= 'player' then
            goto continue
        end

        local pidx = player.index

        -- ★ 玩家级快速过滤：4 个天赋都没学 → 直接跳过
        local has_gst = gongshengti_owners and gongshengti_owners[pidx]
        local has_mjz = mijingzhang_owners and mijingzhang_owners[pidx]
        local has_sgzj = shengguangzhongji_owners and shengguangzhongji_owners[pidx]
        local has_srj = shuangrenjian_owners and shuangrenjian_owners[pidx]
        if not (has_gst or has_mjz or has_sgzj or has_srj) then
            goto continue
        end

        local q_table = q_all[player.name] or {}
        local learned = enabled_all[pidx] or {}
        -- 再次校验"启用"状态（owners 只表示学过，不区分启用/禁用）
        if has_gst and learned.gongshengti ~= true then has_gst = false end
        if has_mjz and learned.mijingzhang ~= true then has_mjz = false end
        if has_sgzj and learned.shengguangzhongji ~= true then has_sgzj = false end
        if has_srj and learned.shuangrenjian ~= true then has_srj = false end
        if not (has_gst or has_mjz or has_sgzj or has_srj) then
            goto continue
        end

        local cause = player.character
        local inv_ammo = cause.get_inventory(defines.inventory.character_ammo)
        local inv_gun = cause.get_inventory(defines.inventory.character_guns)
        local idx = cause.selected_gun_index
        local surface = cause.surface
        local position = cause.position
        local goal = {'unit', 'turret', 'unit-spawner', 'spider-leg', 'combat-robot', 'spider-unit'}

        local enemies
        local sousuo = false

        -- 共生体分支（只在玩家学过时才搜敌军）
        if has_gst then
            local gq = q_table.gongshengti or 1
            local eff = ({0.5, 0.6, 0.7, 0.8, 0.9})[gq]  -- 品质5=90%效率
            enemies = surface.find_entities_filtered({
                area = { { position.x - 2, position.y - 2 }, { position.x + 2, position.y + 2 } },
                force = game.forces.enemy,
                type = goal
            })
            sousuo = true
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

        if not sousuo and (has_sgzj or has_srj) then
            enemies = surface.find_entities_filtered({
                area = { { position.x - 2, position.y - 2 }, { position.x + 2, position.y + 2 } },
                force = game.forces.enemy,
                type = goal
            })
        end

        if has_sgzj then
            tianfu_trigger_skill.shengguangzhongji(player, q_table.shengguangzhongji or 1)
        end

        if not enemies or #enemies == 0 then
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

        if target_entity.valid then
            local strength = rpg_t[cause.player.index].strength
            deal_damage_with_floating_text(target_entity, player, strength/2-10, 'physical')
        end

        ::continue::
    end
end

-- 受击触发面（filter 限定 character / electric-turret，见文件尾注册）：神赐之手无敌期血量回满、
-- 影血剑/护身符护盾回血、其余受击类天赋判定。
local function on_entity_damaged(event)

    local entity = event.entity
    if not entity or not entity.valid then return end
    local cause = event.cause
    local entity_force = entity.force
    local player_force = game.forces.player

    
    
    -- 2. 处理阵营保护逻辑 (神赐之手)
    if entity_force == player_force then
        local this = TPT.get()
        local active_skills = this.shencizhishou_active
        if active_skills then
            local current_tick = game.tick
            for _, data in pairs(active_skills) do
                if data and data.end_tick and current_tick < data.end_tick then
                    entity.health = entity.max_health
                    return -- 如果已经无敌，直接返回，不再计算后续受伤逻辑
                end
            end
        end
    end



    -- 3. 受伤者逻辑 (玩家受击)
    local entity_name = entity.name
    if entity_name ~= 'character' then
return
     end
        local player = entity.player
        if player then
            -- 副本隔离：副本玩家受伤不触发主世界防御类天赋
            if player.force.name ~= 'player' then return end
            local main_table = WPT.get()
            local learned = main_table.tianfu_enabled[player.index] or {}
            local q_table = main_table.skill[player.name] or {}

            if learned.yinxuejian == true then yinxuejian_shield(event) end
            if learned.hushenfu == true then hushenfu_shield(event) end
            if learned.smmf == true then tianfu_trigger_skill.smmf(player, event, q_table.smmf or 1) end
            if learned.shui_hu_fu == true then tianfu_trigger_skill.shui_hu_fu(player, nil, q_table.shui_hu_fu or 1) end
            if learned.hkzy == true then tianfu_trigger_skill.hkzy(player, event, q_table.hkzy or 1) end
            if learned.tishenshu == true then tianfu_trigger_skill.tishenshu(player, event, q_table.tishenshu or 1) end
            if learned.xuebao == true then tianfu_trigger_skill.xuebao(player, event, q_table.xuebao or 1) end
            if learned.xuexijinjie == true then tianfu_time_skill.xuexijinjie_hit(player, q_table.xuexijinjie or 1) end
            if learned.huoshuidongyin == true then tianfu_trigger_skill.huoshuidongyin(player, event, q_table.huoshuidongyin or 1) end
            if learned.zhandibilei == true then tianfu_trigger_skill.zhandibilei_check(player, event) end
        end

end



local function on_player_gun_inventory_changed(event)
    local player = game.players[event.player_index]
    -- 副本隔离：副本玩家枪栏变化不触发皇帝天赋
    if player.force.name ~= 'player' then return end
    local main_table = WPT.get()
    local learned = main_table.tianfu_enabled[player.index] or {}
    if learned.hd == true then
        local something = player.get_inventory(defines.inventory.character_guns)
        -- 检查inventory是否存在且有效
        if not something then
            return
        end
        for _, item_data in pairs(something.get_contents()) do
            player.remove_item {
                name = item_data.name,
                count = item_data.count,
                quality = item_data.quality
            }
        end
    end
end

local function on_research_finished(event)
    if event.research.force.index ~= game.forces.player.index then
        return
    end
    local this = TPT.get()
    local main_table = WPT.get()
    local q_all = main_table.skill
    local enabled_all = main_table.tianfu_enabled
    local owners_all = this.skill_owners or {}

    -- xueshu
    local owners_xueshu = owners_all.xueshu
    if owners_xueshu then
        for player_index, _ in pairs(owners_xueshu) do
            local player = game.players[player_index]
            if player and player.valid and player.connected and player.force.name == 'player' then
                local learned = enabled_all[player_index] or {}
                if learned.xueshu == true then
                    local q = (q_all[player.name] or {}).xueshu or 1
                    tianfu_trigger_skill.xueshu(player, q)
                end
            end
        end
    end

    -- kxj
    local owners_kxj = owners_all.kxj
    if owners_kxj then
        for player_index, _ in pairs(owners_kxj) do
            local player = game.players[player_index]
            if player and player.valid and player.connected and player.force.name == 'player' then
                local learned = enabled_all[player_index] or {}
                if learned.kxj == true then
                    local q = (q_all[player.name] or {}).kxj or 1
                    tianfu_trigger_skill.kxj(player, q)
                end
            end
        end
    end

    -- qykj
    local owners_qykj = owners_all.qykj
    if owners_qykj then
        for player_index, _ in pairs(owners_qykj) do
            local player = game.players[player_index]
            if player and player.valid and player.connected and player.force.name == 'player' then
                local learned = enabled_all[player_index] or {}
                if learned.qykj == true then
                    local q = (q_all[player.name] or {}).qykj or 1
                    tianfu_trigger_skill.qykj(player, q)
                end
            end
        end
    end

    local owners_xfwc = owners_all.xuefuwuche
    if owners_xfwc then
        for player_index, _ in pairs(owners_xfwc) do
            local player = game.players[player_index]
            if player and player.valid and player.connected and player.force.name == 'player' then
                local learned = enabled_all[player_index] or {}
                if learned.xuefuwuche == true then
                    local q = (q_all[player.name] or {}).xuefuwuche or 1
                    tianfu_trigger_skill.xuefuwuche(player, q)
                end
            end
        end
    end
end

Event.on_nth_tick(1, on_tick)
Event.on_nth_tick(40, on_tick_shengguangzhongji)
Event.on_nth_tick(60*10, on_tick_learn_skill)  -- 每10秒（600 tick）执行一次学习新天赋逻辑
Event.add(defines.events.on_player_joined_game, on_player_joined_game)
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



local function on_player_crafted_item(event)
    local player = game.players[event.player_index]
    if not player or not player.valid then
        return
    end

    -- 副本隔离：副本玩家手搓物品不触发主世界天赋
    if player.force.name ~= 'player' then return end

    local main_table = WPT.get()
    local learned = main_table.tianfu_enabled[player.index] or {}
    local q_table = main_table.skill[player.name] or {}

    -- 检查是否学习了手搓的神天赋
    if learned.shoucuo_de_shen == true then
        tianfu_trigger_skill.shoucuo_de_shen(player, event, q_table.shoucuo_de_shen or 1)
    end

    -- 检查是否学习了手艺人天赋
    if learned.shouyiren == true then
        tianfu_trigger_skill.shouyiren(player, event, q_table.shouyiren or 1)
    end


end


Event.add(defines.events.on_player_crafted_item, on_player_crafted_item)

local function on_player_deconstructed_area(event)
    local player = game.players[event.player_index]
    if not player or not player.valid then
        return
    end

    -- 副本隔离：副本玩家红图操作不触发主世界天赋
    if player.force.name ~= 'player' then return end

    local main_table = WPT.get()
    local learned = main_table.tianfu_enabled[player.index] or {}
    local q_table = main_table.skill[player.name] or {}

    -- 检查是否学习了红图抹杀天赋
    if learned.htms == true then
        tianfu_trigger_skill.htms(player,event, q_table.htms or 1)

    end

    -- 检查是否学习了召唤空袭天赋
    if learned.zhaohuan_kongxi == true then
        tianfu_trigger_skill.zhaohuan_kongxi(player,event, q_table.zhaohuan_kongxi or 1)

    end

    -- 检查是否学习了神赐之手天赋
    if learned.shencizhishou == true then
        tianfu_trigger_skill.shencizhishou(player, event, q_table.shencizhishou or 1)
    end

    if learned.juntuanhaoling == true then
        tianfu_trigger_skill.juntuanhaoling(player, event, q_table.juntuanhaoling or 1)
    end

    if learned.gongbingcanmou == true then
        tianfu_trigger_skill.gongbingcanmou(player, event, q_table.gongbingcanmou or 1)
    end

end

Event.add(defines.events.on_player_deconstructed_area, on_player_deconstructed_area)

return Public
