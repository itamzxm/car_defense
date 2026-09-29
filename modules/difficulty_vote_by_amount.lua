local Global = require 'utils.global'

-- ── 难度常量提供器 ──────────────────────────────────────────────────────
-- 2026-09-30 取消难度投票（制作人批准）：难度恒为简单档，数值＝取消前现网实况值。
-- 投票弹窗 / 顶栏按钮 / 入服自动投票广播 / 离服记账已全部移除，本模块只提供钉死的难度常量。
-- 模块外消费方仅两处（字段名是契约，勿改）：
--   maps/amap/balance.lua   Difficulty.get().difficulty_vote_value  乘敌方弹药伤害系数
--   maps/amap/diff.lua      Difficulty.get().difficulty_vote_index  → max_threat 系数
local EASY_DIFFICULTY = {
    name = "I'm too young to die",
    index = 1,
    value = 0.75,
    strength_modifier = 1.00,
    boss_modifier = 6.00
}

-- 顶层键集与投票版注册签名保持一致：Global.register 的 on_load 错位检测按注册时顶层键集比对，
-- 键集不变则旧档数据走正常匹配路径载入，多出的投票记账数据按死数据消化（不写旧存档兼容层）。
local this = {
    -- 三档常量表收缩为钉死的简单档一档；2/3 档随投票一起移除，旧档遗留数据按死数据消化
    difficulties = {
        [1] = {
            name = EASY_DIFFICULTY.name,
            index = EASY_DIFFICULTY.index,
            value = EASY_DIFFICULTY.value,
            strength_modifier = EASY_DIFFICULTY.strength_modifier,
            boss_modifier = EASY_DIFFICULTY.boss_modifier
        }
    },
    tooltip = {
        [1] = '',
        [2] = '',
        [3] = ''
    },
    difficulty_vote_value = EASY_DIFFICULTY.value,
    difficulty_vote_index = EASY_DIFFICULTY.index,
    fair_vote = false,
    difficulty_poll_closing_timeout = 54000,
    difficulty_player_votes = {},
    gui_width = 108,
    name = EASY_DIFFICULTY.name,
    strength_modifier = EASY_DIFFICULTY.strength_modifier
}

local Public = {}

-- 钉死：关键键强制覆写为简单档常量（覆写目标恒取模块常量，不读存档数据）。
-- 经 Global.register 回调在 on_init / on_load 执行，服务器与客户端两端同步跑同一份覆写
-- （旧档可能存过投票产生的其他档位值）。这是钉死本身，不是旧存档兼容层。
local function pin_easy_difficulty()
    this.difficulty_vote_index = EASY_DIFFICULTY.index
    this.difficulty_vote_value = EASY_DIFFICULTY.value
    this.strength_modifier = EASY_DIFFICULTY.strength_modifier
    this.boss_modifier = EASY_DIFFICULTY.boss_modifier
    this.name = EASY_DIFFICULTY.name
end

Global.register(
    this,
    function(t)
        this = t
        pin_easy_difficulty()
    end
)

-- 纯钉死语义（maps/amap/main.lua reset_map 调用）：不开投票窗、不记账，只把难度覆写回简单档
function Public.reset_difficulty_poll()
    pin_easy_difficulty()
end

function Public.get(key)
    if key then
        return this[key]
    else
        return this
    end
end

return Public
