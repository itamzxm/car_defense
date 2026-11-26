-- 事件分发内核：同一事件挂多个 handler 的最小实现（script.on_event 原生每事件只收一个 handler）。
-- 加载位置：control.lua 基建第一件（早于 token/global/event）；业务代码一律走 utils.event（带生命周期校验），
--   直 require 本件只有 global.lua 这种"必须早于 event.lua 就绪"的基建。
-- 机制：event_handlers[事件名]={handler,...} 追加池；首个 handler 登记时才真正 script.on_event 挂内核，
--   内核侧永远只挂本文件的聚合分发器，handler 增删不再碰 script.on_event。
-- 危险面：
--   * _LIFECYCLE 状态机在此切换（5=init/6=load/7=config_change/8=runtime，常量见 utils/data_stages.lua），
--     全库"加载期限定"检查（Token.register、Event.add 等）全依赖它。
--   * on_init/on_load 的 handler 池执行一次即清空；utils/event.lua 的 add_handlers 在三个生命周期点重放
--     removable handler，靠的正是这个池子。
--   * _DEBUG 下 handler 直呼不 xpcall（异常直接炸出来）；发布态 xpcall 吃掉异常只写 log——
--     线上 handler 没生效先查 log 的 traceback，别怀疑没挂上。
-- This module exists to break the circular dependency between event.lua and storage.lua.
-- It is not expected that any user code would require this module instead event.lua should be required.

local Public = {}

local init_event_name = -1
local load_event_name = -2
local configuration_changed_name = -3

-- map of event_name to handlers[]
local event_handlers = {}
-- map of nth_tick to handlers[]
local on_nth_tick_event_handlers = {}

--[[ local interface = {
    get_handler = function()
        return event_handlers
    end
}

if not remote.interfaces['interface'] then
    remote.add_interface('interface', interface)
end ]]
local xpcall = xpcall
local trace = debug.traceback
local log = log
local script_on_event = script.on_event
local script_on_nth_tick = script.on_nth_tick
local script_on_configuration_changed = script.on_configuration_changed

local function handler_error(err)
    log('\n\t' .. trace(err))
end

local function call_handlers(handlers, event)
    if _DEBUG then
        for i = 1, #handlers do
            local handler = handlers[i]
            handler(event)
        end
    else
        for i = 1, #handlers do
            local h = handlers[i]
            xpcall(h, handler_error, event)
        end
    end
end

local function on_event(event)
    local handlers = event_handlers[event.name]
    if not handlers then
        handlers = event_handlers[event.input_name]
    end
    call_handlers(handlers, event)
end

local function on_init()
    _LIFECYCLE = 5 -- on_init
    local handlers = event_handlers[init_event_name]
    call_handlers(handlers)

    event_handlers[init_event_name] = nil
    event_handlers[load_event_name] = nil

    _LIFECYCLE = 8 -- Runtime
end

local function on_load()
    _LIFECYCLE = 6 -- on_load
    local handlers = event_handlers[load_event_name]
    call_handlers(handlers)

    event_handlers[init_event_name] = nil
    event_handlers[load_event_name] = nil

    _LIFECYCLE = 8 -- Runtime
end

local function configuration_changed()
    _LIFECYCLE = 7 -- config_change
    local handlers = event_handlers[configuration_changed_name]
    call_handlers(handlers)

    event_handlers[configuration_changed_name] = nil

    _LIFECYCLE = 8 -- Runtime
end

local function on_nth_tick_event(event)
    local handlers = on_nth_tick_event_handlers[event.nth_tick]
    call_handlers(handlers, event)
end

--- Do not use this function, use Event.add instead as it has safety checks.
function Public.add(event_name, handler, filters)
    local handlers = event_handlers[event_name]
    if not handlers then
        event_handlers[event_name] = {handler}
        if filters then
            script_on_event(event_name, on_event, filters)
        else
            script_on_event(event_name, on_event)
        end
    else
        table.insert(handlers, handler)
        if #handlers == 1 then
            if filters then
                script_on_event(event_name, on_event, filters)
            else
                script_on_event(event_name, on_event)
            end
        end
    end
end

--- Do not use this function, use Event.on_init instead as it has safety checks.
function Public.on_init(handler)
    local handlers = event_handlers[init_event_name]
    if not handlers then
        event_handlers[init_event_name] = {handler}
        script.on_init(on_init)
    else
        table.insert(handlers, handler)
        if #handlers == 1 then
            script.on_init(on_init)
        end
    end
end

--- Do not use this function, use Event.on_configuration_changed instead as it has safety checks.
function Public.on_configuration_changed(handler)
    local handlers = event_handlers[configuration_changed_name]
    if not handlers then
        event_handlers[configuration_changed_name] = {handler}
        script_on_configuration_changed(configuration_changed)
    else
        table.insert(handlers, handler)
        if #handlers == 1 then
            script.on_configuration_changed(configuration_changed)
        end
    end
end

--- Do not use this function, use Event.on_load instead as it has safety checks.
function Public.on_load(handler)
    local handlers = event_handlers[load_event_name]
    if not handlers then
        event_handlers[load_event_name] = {handler}
        script.on_load(on_load)
    else
        table.insert(handlers, handler)
        if #handlers == 1 then
            script.on_load(on_load)
        end
    end
end

--- Do not use this function, use Event.on_nth_tick instead as it has safety checks.
function Public.on_nth_tick(tick, handler)
    local handlers = on_nth_tick_event_handlers[tick]
    if not handlers then
        on_nth_tick_event_handlers[tick] = {handler}
        script_on_nth_tick(tick, on_nth_tick_event)
    else
        table.insert(handlers, handler)
        if #handlers == 1 then
            script_on_nth_tick(tick, on_nth_tick_event)
        end
    end
end

function Public.get_event_handlers()
    return event_handlers
end

function Public.get_on_nth_tick_event_handlers()
    return on_nth_tick_event_handlers
end

return Public
