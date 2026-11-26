--luacheck: ignore
-- 生命周期常量与加载环境探针：定义全局 _STAGE（control=4…runtime=8），control.lua 拿它置 _LIFECYCLE。
-- 加载位置：control.lua 第一件 require——必须早于一切做 _LIFECYCLE/_STAGE 判断的模块。
-- 注意：_STAGE、get_game_version、is_loaded、is_game_modded、is_mod_loaded 全是全局定义
--   （文件头 --luacheck: ignore），全库共享这一份；_LIFECYCLE 变量本身由 utils/event_core.lua 的聚合回调切换。
local branch_version = '1.1' -- define what game version we're using
local sub = string.sub

-- Non-applicable stages are commented out.
_STAGE = {
    --settings = 1,
    --data = 2,
    --migration = 3,
    control = 4,
    init = 5,
    load = 6,
    config_change = 7,
    runtime = 8
}

function get_game_version()
    local get_active_branch = sub(script.active_mods.base, 3, 4)
    local is_branch_experimental = sub(branch_version, 3, 4)
    if get_active_branch >= is_branch_experimental then
        return true
    else
        return false
    end
end

function is_loaded(module)
    local res = package.loaded[module]
    if res then
        return res
    else
        return false
    end
end

function is_game_modded()
    local i = 0
    for k, _ in pairs(script.active_mods) do
        i = i + 1
        if i > 1 then
            return true
        end
    end
    return false
end

function is_mod_loaded(module)
    if not module then
        return false
    end

    local res = script.active_mods[module]
    if res then
        return true
    else
        return false
    end
end
