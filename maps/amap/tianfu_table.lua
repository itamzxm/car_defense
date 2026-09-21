local Global = require 'utils.global'
local Event = require 'utils.event'
local TimeSkillData = require 'maps.amap.tianfu_time_skills_data'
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
    -- 清空所有表，但保持全局存储引用不变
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
    this.yinxuejian_shield = {}
    this.fengyinjuanzhou_extra_mana = {}  -- 存储玩家通过封印卷轴获得的额外最大法力值
    this.fengyinjuanzhou_count = {}       -- 存储玩家封印灵魂的计数
    this.xuebao_damage = {}          -- 存储玩家血爆伤害
    this.tianfu_cooldown = {}        -- 存储有冷却时间的天赋，格式：天赋名=冷却时间（tick）；gui.lua 冷却条读取此字段
    this.skill_cooldowns = {}        -- 优化的冷却时间表，按玩家索引组织
    this.batch_player_index = 1      -- 分批处理时的玩家索引跟踪器
    this.player_time_skills = {}     -- 玩家时间技能索引：this.player_time_skills[player_name] = {skill_name = true}
    -- 注：player_skill_batch 已删除（死字段：定义后从未被读写）
    -- 方案 B：倒排索引 [skill_id][player_index] = true，仅收录 trigger_skill 和 once_skill
    -- 用于替换事件 handler 中的"全玩家扫描 + have_learn"模式
    this.skill_owners = {}
    -- 方案 C：tick 分桶调度表 [due_tick][player_index] = {skill_name1, skill_name2, ...}
    -- on_tick 每 tick 查 due_buckets[game.tick]，桶里只放当前 tick 到期的 time_skill
    -- 学习 time_skill 时登记第一次到期；调用后自动登记下一次到期
    this.due_buckets = {}
    this.last_bucket_clean = 0  -- 上次清理过期桶的 tick（防内存泄漏）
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

-- ===== 天赋执行索引契约（唯一写入点）=====
-- 一张天赋卡在运行时是否会被调用，由四张表共同决定：
--   WPT.skill[玩家名][id]                学习表（含品质）——图鉴/GUI 读取
--   WPT.tianfu_enabled[索引][id]         启用位——事件 handler 判 learned.x == true
--   this.player_time_skills[玩家名][id]  周期天赋在册标记——桶调度续链与调用的前置条件
--   this.skill_owners[id][索引]          事件倒排索引——触发/被动 handler 的遍历入口
-- 后两项统称「执行索引」，必须与「卡在册」一起增、一起减，天赋才会既显示又生效。
-- 历史上各入口自行拼表，漏登记即造成「卡在手上有图标有品质、永远不触发」的静默失灵
-- （TFL-1：天赋转移只改前两张表）。所有入口（抽卡学习 / 删除 / 世界上限强制 / 转移）
-- 一律经本文件这两个函数，不再自行拼表。
function Public.grant_execution_indexes(player, skill_name)
    if TimeSkillData.time_skills[skill_name] then
        if not this.player_time_skills[player.name] then
            this.player_time_skills[player.name] = {}
        end
        this.player_time_skills[player.name][skill_name] = true
        -- 学习/授予后下一 tick 立即首触发，之后由 on_tick 桶调度按冷却续链
        local next_tick = game.tick + 1
        local next_bucket = this.due_buckets[next_tick]
        if not next_bucket then
            next_bucket = {}
            this.due_buckets[next_tick] = next_bucket
        end
        local next_player_skills = next_bucket[player.index]
        if not next_player_skills then
            next_player_skills = {}
            next_bucket[player.index] = next_player_skills
        end
        next_player_skills[#next_player_skills + 1] = skill_name
    end
    if not this.skill_owners[skill_name] then
        this.skill_owners[skill_name] = {}
    end
    this.skill_owners[skill_name][player.index] = true
end

-- 收回执行索引：撤销在册标记与事件倒排索引。
-- 已登记的下一次到期会在到点时因「不在册」自行终止（不续链、不调用），故此处不清桶。
function Public.revoke_execution_indexes(player, skill_name)
    local named_skills = this.player_time_skills[player.name]
    if named_skills then
        named_skills[skill_name] = nil
    end
    local owners = this.skill_owners[skill_name]
    if owners then
        owners[player.index] = nil
    end
end

return Public