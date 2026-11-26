-- Token 机制本体：加载期给"不能进 storage 的东西"（闭包等）发持久稳定的小整数号，运行期凭号取回。
-- 加载位置：control.lua 第二层基建（event_core 之后、global 之前）；全库 47 文件 require 'utils.token'。
-- 两套号池：
--   * register（counter 从 200 起）：值留在内存 tokens 表，号本身可写进 storage（task 的 func_token 等）。
--   * register_global（global_counter 从 0 起）：表数据持久化池，号→值在 on_init 批量落 storage.tokens；
--     utils/global.lua 是唯一上层转发点，全库 Global.register 都从那走。
-- 危险面：两个 register 都只许加载期调用（_LIFECYCLE==8 即 error，防 desync），且是全局序列发号：
--   号序＝模块加载顺序，存档里存的是号码本身。删/移/插队任何一发＝其后所有 token 号移位，
--   旧存档取回错对象。只许尾部追加，不许重排。
local Token = {}

local tokens = {}

local counter = 200

--- Assigns a unquie id for the given var.
-- This function cannot be called after on_init() or on_load() has run as that is a desync risk.
-- Typically this is used to register functions, so the id can be stored in the global table
-- instead of the function. This is becasue closures cannot be safely stored in the global table.
-- @param  var<any>
-- @return number the unique token for the variable.
function Token.register(var)
    if _LIFECYCLE == 8 then
        error('Calling Token.register after on_init() or on_load() has run is a desync risk.', 2)
    end

    counter = counter + 1

    tokens[counter] = var

    return counter
end

function Token.get(token_id)
    return tokens[token_id]
end

-- 独立计数器：token 分配不再依赖 storage.tokens 内容，
-- 避免 control stage 写入 storage 违反 Factorio 2.0 生命周期规范
local global_counter = 0

-- 注册表：记录每个 global token 的初始值，供 on_init 时批量写入 storage.tokens
local global_registry = {}

function Token.register_global(var)
    global_counter = global_counter + 1
    local c = global_counter

    global_registry[c] = var

    return c
end

--- on_init 时调用：将 global_registry 中的初始值写入 storage.tokens
-- Factorio 2.0 官方文档要求 storage 初始化在 on_init 中完成，
-- 不应在 control stage（模块加载期）写入 storage
function Token.init_globals()
    if not storage.tokens then
        storage.tokens = {}
    end
    for k, v in pairs(global_registry) do
        if storage.tokens[k] == nil then
            storage.tokens[k] = v
        end
    end
end

function Token.get_global(token_id)
    return storage.tokens[token_id]
end

function Token.set_global(token_id, var)
    storage.tokens[token_id] = var
end

-- 第三号段（100 起）：运行期临时 id（gui 元素命名等用）。模块级计数器，每次地图加载重置，不得持久化。
local uid_counter = 100

function Token.uid()
    uid_counter = uid_counter + 1

    return uid_counter
end

return Token
