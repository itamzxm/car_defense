-- Global 机制本体：模块 state 表的登记/持久化/取回管道（全库 Global.register / register_init 唯一入口）。
-- 加载位置：control.lua 第三层基建；全库 42 文件 require 'utils.global'；内部依赖 event_core + token。
-- Global.register(tbl, cb) 三步走：
--   1) 加载期 Token.register_global 给 tbl 发号（下方 :134 是全库唯一转发点，号序＝加载顺序）；
--   2) on_init：Token.init_globals 把各表初值批量落进 storage.tokens，然后 cb(取回的表)；
--   3) on_load：从 storage.tokens 取表回填。全程不写 storage——Factorio 2.0 禁止 on_load 写，写即 CRC 失败。
-- 危险面：
--   * token 序敏感：存档按号取表，删/移任何一发 Global.register＝其后号码全体移位，各模块 this 互相串门。
--   * 错位自愈只覆盖"注册时非空表"：find_correct_data 用顶层 key 签名在 storage.tokens 里重找正确数据；
--     注册时空表（local this = {}）无签名可比，只能信任编号——新模块用空表注册时要有这个预期。
local Event = require 'utils.event_core'
local Token = require 'utils.token'

local Global = {}
local concat = table.concat

-- 记录每个 token 的 filepath
local token_filepaths = {}

-- 记录每个 token 期望的数据 keys（从注册时的 tbl 提取）
-- 注意：仅记录"注册时非空"的 tbl。注册时空表（local this = {}）的模块
-- 无签名可比对，on_load 时直接信任编号，避免空签名匹配到存档中的空表造成错配
local token_expected_keys = {}

-- 辅助函数：安全获取 Global.names（存档持久化）
local function get_names()
    if not Global.names then
        Global.names = {}
    end
    return Global.names
end

--- 提取表的顶层 keys（用于错位检测时比较数据结构）
local function get_keys(tbl)
    local keys = {}
    for k in pairs(tbl) do
        keys[#keys + 1] = k
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

--- 比较两个 key 列表是否相同
local function keys_match(keys1, keys2)
    if #keys1 ~= #keys2 then
        return false
    end
    for i = 1, #keys1 do
        if keys1[i] ~= keys2[i] then
            return false
        end
    end
    return true
end

--- on_load 时为错位 token 查找正确的数据
-- 不修改 storage 表（Factorio 2.0 禁止 on_load 修改 storage），
-- 而是返回一个 "token -> 正确数据" 的查找表，供各 callback 使用
local function find_correct_data(token)
    local expected_keys = token_expected_keys[token]
    if not expected_keys then
        -- 注册时空表：无签名可比对，信任编号
        return Token.get_global(token)
    end

    local stored = Token.get_global(token)
    if stored == nil then
        return nil
    end

    -- 检查当前 token 的数据是否匹配
    if type(stored) == 'table' then
        local stored_keys = get_keys(stored)
        if keys_match(expected_keys, stored_keys) then
            return stored
        end
    end

    -- 错位：在 storage.tokens 中搜索匹配的数据
    if not storage.tokens then
        return nil
    end

    local expected_sig = concat(expected_keys, ',')
    for _, data in pairs(storage.tokens) do
        if type(data) == 'table' then
            local data_keys = get_keys(data)
            -- 跳过空表：空表（如从不写入的 bad_name_players）不参与签名匹配，
            -- 避免"空签名"与"空表"互相匹配导致模块 this 指向错误数据
            if #data_keys == 0 then
                goto continue
            end
            local sig = concat(data_keys, ',')
            if sig == expected_sig then
                return data
            end
            ::continue::
        end
    end

    -- 没找到匹配的，返回原始数据（让错误自然暴露）
    return stored
end

-- 标记 on_init 是否已注册过 Token.init_globals
local init_globals_registered = false

--- 注册 Token.init_globals 到 on_init（仅注册一次）
-- 所有 Global.register / Global.register_init 共享同一个 on_init 回调，
-- 确保 storage.tokens 在新游戏时被正确初始化
local function ensure_init_globals()
    if init_globals_registered then
        return
    end
    init_globals_registered = true
    Event.on_init(
        function()
            Token.init_globals()
        end
    )
end

function Global.register(tbl, callback)
    if _LIFECYCLE and _LIFECYCLE ~= _STAGE.control then
        error('can only be called during the control stage', 2)
    end

    if not _LIFECYCLE then
        Event.on_load(
            function()
                Global.register(tbl, callback)
            end
        )
        return
    end

    local source = debug.getinfo(2, 'S').source
    local filepath = source:match('^.+/currently%-playing/(.+)$') or source:match('^.+scenarios/坦克保卫战/(.+)$')
    if filepath then
        filepath = filepath:sub(1, -5)
    else
        filepath = source
    end
    -- 全库唯一 Token.register_global 转发点：所有 Global.register 的表从这里进持久化号池
    local token = Token.register_global(tbl)

    -- 记录 token -> filepath 映射
    token_filepaths[token] = filepath

    -- 记录 token 期望的数据 keys（用于 on_load 错位检测）
    -- 仅记录非空表：注册时空表的模块（local this = {}）无签名可比对，
    -- on_load 时直接信任编号（find_correct_data 中 expected_keys == nil 分支）
    if type(tbl) == 'table' and next(tbl) then
        token_expected_keys[token] = get_keys(tbl)
    end

    local names = get_names()
    names[token] = concat {token, ' - ', filepath}

    -- on_init：初始化 storage.tokens + 执行 callback
    ensure_init_globals()
    Event.on_init(
        function()
            callback(Token.get_global(token))
        end
    )

    -- on_load：检测错位，找到正确数据传给 callback
    -- 不修改 storage 表，避免触发 Factorio 2.0 的 CRC 校验
    Event.on_load(
        function()
            local correct_data = find_correct_data(token)
            callback(correct_data)
        end
    )

    return token
end

function Global.register_init(tbl, init_handler, callback)
    if _LIFECYCLE and _LIFECYCLE ~= _STAGE.control then
        error('can only be called during the control stage', 2)
    end

    if not _LIFECYCLE then
        Event.on_load(
            function()
                Global.register_init(tbl, init_handler, callback)
            end
        )
        return
    end

    local source = debug.getinfo(2, 'S').source
    local filepath = source:match('^.+/currently%-playing/(.+)$') or source:match('^.+scenarios/坦克保卫战/(.+)$')
    if filepath then
        filepath = filepath:sub(1, -5)
    else
        filepath = source
    end
    local token = Token.register_global(tbl)

    token_filepaths[token] = filepath

    if type(tbl) == 'table' and next(tbl) then
        token_expected_keys[token] = get_keys(tbl)
    end

    local names = get_names()
    names[token] = concat {token, ' - ', filepath}

    -- on_init：初始化 storage.tokens + init_handler + callback
    ensure_init_globals()
    Event.on_init(
        function()
            init_handler(tbl)
            callback(tbl)
        end
    )

    -- on_load：检测错位，找到正确数据传给 callback
    Event.on_load(
        function()
            local correct_data = find_correct_data(token)
            callback(correct_data)
        end
    )

    return token
end

return Global