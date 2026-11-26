-- 全局 print 覆写：把 print() 的输出改走 log(locale_string 表)而非 stdout。
-- 加载位置：control.lua 直 require（无他人依赖）；模块本身无事件、无 storage。
-- 危险面：模块加载即覆写全局 print（副作用型模块）；raw_print 保留原实现供需要真 print 的调用点使用。

local Public = {}
local locale_string = {'', nil, nil}
local raw_print = print

function print(str, tag)
    if tag then
        locale_string[2] = tag
    else
        locale_string[2] = '[PRINT]'
    end

    locale_string[3] = str
    log(locale_string)
end

Public.raw_print = raw_print

return Public
