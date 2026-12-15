local Global = require 'utils.global'
local Event = require 'utils.event'
local TimeSkillData = require 'maps.amap.tianfu_time_skills_data'
local Schedule = require 'maps.amap.tianfu_schedule'
local this = {}

local Public = {}

Global.register(
    this,
    function(tbl)
        this = tbl
    end
)


-- 初始化所有天赋相关的表

-- 重置所有表
function Public.reset_table()
    for k in pairs(this) do
        this[k] = nil
    end
    
    -- 重新初始化所有字段
    this.all_skill = {}
    this.wanglingdajun_souls = {}
    this.wanglingdajun_stored_biters = {}
    this.dingjilueshizhe_kills = {}
    this.tick_skill = {}
    this.choise_skill = {}
    this.shencizhishou_active={}
    this.bpz_count = {}
    this.qiankuang = {}
    this.mine_count = {}
    this.xixue_count = {}
    this.xybg_count = {}
    this.qns_true = false
    this.sgj_count = {}
    this.whea_count = {}
    this.sxf_count = {}
    this.yl_count = {}
    this.xuanze = {}
    this.yjjn_count = {}
    this.yjjn_cn = {}
    this.leitingwanjun_charges = {}  -- 雷霆万钧充能数
    this.leitingwanjun_magic_bonus = {}  -- 雷霆万钧魔法加成
    this.tesla_battery_charges = {}  -- 特斯拉蓄电池充能数
    this.tesla_battery_charge_counter = {}  -- 特斯拉蓄电池充能计数器
    this.fish_count = {}
    this.boom_player_count = {}
    this.boom_player_charges = {}
    this.yanfa_count = {}
    this.biter_kill = {}
    this.fumo_biters = {}  -- 附魔虫子表，存储玩家ID和对应的附魔虫子列表
    this.fumo_biter_to_player = {}  -- 附魔虫子到玩家的映射表，使用unit_number作为键
    this.hushenfu_shield = {}
    this.yinglingwange_maxhp = {}
    this.yinxuejian_shield = {}
    this.fengyinjuanzhou_extra_mana = {}  -- 存储玩家通过封印卷轴获得的额外最大法力值
    this.fengyinjuanzhou_count = {}       -- 存储玩家封印灵魂的计数
    this.xuebao_damage = {}          -- 存储玩家血爆伤害
    this.tianfu_cooldown = {}        -- 存储有冷却时间的天赋，格式：天赋名=冷却时间（tick）；gui.lua 冷却条读取此字段
    this.skill_cooldowns = {}
    this.batch_player_index = 1      -- 分批处理时的玩家索引跟踪器
    this.player_time_skills = {}     -- 玩家时间技能索引：this.player_time_skills[player_name] = {skill_name = true}
    this.skill_owners = {}
    -- on_tick 每 tick 查 due_buckets[game.tick]，桶里只放当前 tick 到期的 time_skill
    -- 学习 time_skill 时登记第一次到期；调用后自动登记下一次到期
    this.due_buckets = {}
    this.last_bucket_clean = 0
    this.pochen_bawangqiang_damage_bonus = {}  -- 破阵霸王枪伤害加成
    this.chaoshikongshangdian_items = {}  -- 超时空商店物品列表：this.chaoshikongshangdian_items[player_index] = {item_name, price}
    this.chaoshikongshangdian_last_refresh = {}  -- 超时空商店上次刷新时间：this.chaoshikongshangdian_last_refresh[player_index] = tick
    this.chaoshikongshangdian_spent = {}  -- 超时空商店已花费金币：this.chaoshikongshangdian_spent[player_index] = amount
    this.tianfu_refresh_count = {}  -- 天赋选择刷新：本次选择期内已刷新次数（新一轮选择重置，递增价回首刷）
    this.tianfu_refresh_tier = {}   -- 天赋选择刷新：暂存本次选择的品质档位（low/mid/high），刷新时保持同档
end

-- 在模块加载时注册初始化函数
local on_init = function()
    Public.reset_table()
end

Event.on_init(on_init)
-- 获取表数据
function Public.get()
    return this
end

-- The active roster is authoritative. nil means its maximum must be rebuilt;
-- false represents an empty roster. Old saves can rebuild without a migration.
function Public.force_protected(tick)
    local latest = this.shencizhishou_latest
    if latest == nil then
        latest = false
        for _, record in pairs(this.shencizhishou_active or {}) do
            local deadline = record and record.end_tick
            if deadline and (not latest or deadline > latest) then latest = deadline end
        end
        this.shencizhishou_latest = latest
    end
    return latest and tick < latest
end

function Public.set_force_protection(index, record)
    local active = this.shencizhishou_active
    if not active then
        if not record then return false end
        active = {}
        this.shencizhishou_active = active
    end
    local prior = active[index]
    active[index] = record
    local latest = this.shencizhishou_latest
    local deadline = record and record.end_tick
    if latest ~= nil then
        if deadline and (not latest or deadline >= latest) then
            this.shencizhishou_latest = deadline
        elseif latest and prior and prior.end_tick == latest then
            this.shencizhishou_latest = nil
        end
    end
    return prior
end

-- ===== 天赋执行索引契约（唯一写入点）=====
-- 一张天赋卡在运行时是否会被调用，由四张表共同决定：
--   WPT.skill[玩家名][id]                学习表（含品质）——图鉴/GUI 读取
--   WPT.tianfu_enabled[索引][id]         启用位——事件 handler 判 learned.x == true
--   this.player_time_skills[玩家名][id]  周期天赋在册标记——桶调度续链与调用的前置条件
--   this.skill_owners[id][索引]          事件倒排索引——触发/被动 handler 的遍历入口
function Public.grant_execution_indexes(player, skill_name)
    Schedule.grant(this, player, skill_name, TimeSkillData.time_skills)
end

-- 收回执行索引：撤销在册标记与事件倒排索引。
function Public.revoke_execution_indexes(player, skill_name)
    Schedule.revoke(this, player, skill_name)
end

-- Free claims write quality at the caller's original phase, then enable the
-- card and register its execution indexes. World grants re-read live rows;
-- transfers keep a captured row unless they need to create one.
function Public.finish_card_claim(main, player, skill, enabled, reread_live)
    local target_enabled = main.tianfu_enabled[player.index]
    if not target_enabled then
        main.tianfu_enabled[player.index] = {}
        if not reread_live then target_enabled = main.tianfu_enabled[player.index] end
    end
    if reread_live then
        main.tianfu_enabled[player.index][skill] = enabled
    else
        target_enabled[skill] = enabled
    end
    Public.grant_execution_indexes(player, skill)
end

-- Free withdrawals remove the card and enable bit before the execution
-- indexes. Science resolves the row after removal; transfers already own
-- the donor row because they must preserve its previous enable value.
function Public.withdraw_owned_card(player, skill, learned, captured_enabled, live_main)
    learned[skill] = nil
    if live_main then
        if live_main.tianfu_enabled and live_main.tianfu_enabled[player.index] then
            live_main.tianfu_enabled[player.index][skill] = nil
        end
    elseif captured_enabled then
        captured_enabled[skill] = nil
    end
    Public.revoke_execution_indexes(player, skill)
end

return Public