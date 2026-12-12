-- 原始存档索引供写接口使用。玩家槽位则只数启用项，不能用前者直接寻址。
local Spells = require 'modules.rpg.spells'
local Pool = {}

-- 沿用每次加载后首次有效读取时的孤儿修剪。空目录、空池延后判定，缺 entityName 的旧项保留。
local pruned = false
local function prune(state)
    local spells = state.rpg_spells
    if type(spells) ~= 'table' or #spells == 0 then return end

    local known = {}
    for _, def in ipairs(Spells.conjure_items()) do
        if def.entityName then known[def.entityName] = true end
    end
    if not next(known) then return end

    local kept = {}
    local dropped = false
    for i = 1, #spells do
        local entry = spells[i]
        if entry and entry.entityName and not known[entry.entityName] then
            dropped = true
        else
            kept[#kept + 1] = entry
        end
    end
    if dropped then state.rpg_spells = kept end
    pruned = true
end

-- pruned 只表示按目录修剪过孤儿。Global 能重绑整张表，公开接口也会返回可原地改写的数组。
local function current(rpg)
    local state = rpg.get()
    if not pruned then prune(state) end
    return state.rpg_spells
end

function Pool.read(rpg)
    local spells = current(rpg)
    local count = #spells
    -- 即使只取首槽，也要在回血、扣鱼或改界面之前按原顺序读完整池。
    -- 不生成列表，不缓存校验结果，保证空洞或非法记录在热端和新入端同样报错。
    for i = 1, count do
        local _ = spells[i].enabled
    end
    return spells, count
end

function Pool.at(spells, count, slot)
    local index = 0
    for i = 1, count do
        local entry = spells[i]
        if entry.enabled then
            index = index + 1
            if index == slot then return entry end
        end
    end
end

function Pool.list(spells, with_names, last_slot)
    local active = {}
    local names = with_names and {} or nil
    for i = 1, #spells do
        local entry = spells[i]
        if entry.enabled then
            active[#active + 1] = entry
            if names then names[#names + 1] = entry.name end
            if last_slot and #(names or active) >= last_slot then break end
        end
    end
    return active, names
end

-- 保留旧接口按顺序检查真值的约定，包括 target 和 damage 为 false 时的报错。
local required = {
    {'name', 'A spell requires a name. <string>'},
    {'entityName', 'A spell requires an object to create. <string>'},
    {'target', 'A spell requires position. <boolean>'},
    {'amount', 'A spell requires an amount of creation. <integer>'},
    {'range', 'A spell requires a range. <integer>'},
    {'damage', 'A spell requires damage. <damage-area=true/false>'},
    {'force', 'A spell requires a force. <string>'},
    {'level', 'A spell requires a level. <integer>'},
    {'type', 'A spell requires a type. <item/entity/special>'},
    {'mana_cost', 'A spell requires mana_cost. <integer>'},
    {'tick', 'A spell requires tick. <integer>'},
    {'enabled', 'A spell requires enabled. <boolean>'},
}

function Pool.attach(rpg)
    function rpg.get_spells(key)
        local spells = rpg.get('rpg_spells')
        return spells[key] or spells
    end

    function rpg.disable_spell(key)
        local spells = rpg.get('rpg_spells')
        if type(key) == 'table' then
            for _, k in pairs(key) do spells[k].enabled = false end
        elseif spells[key] then
            spells[key].enabled = false
        end
    end

    function rpg.clear_spell_table()
        rpg.get().rpg_spells = {}
    end

    function rpg.set_new_spell(entry)
        if not entry then return end
        for _, field in ipairs(required) do
            if not entry[field[1]] then error(field[2], 2) end
        end
        local spells = rpg.get('rpg_spells')
        spells[#spells + 1] = entry
    end

    function rpg.rebuild_spells(rebuild)
        local spells = current(rpg)
        local active, names = Pool.list(spells, true)
        if rebuild then rpg.get().rpg_spells = active end
        return active, names
    end

    -- 地图初始化只过滤和清冷却。此处不能提前消费首读修剪。
    function rpg.disable_cooldowns_on_spells()
        local state = rpg.get()
        local active = {}
        local spells = state.rpg_spells
        for i = 1, #spells do
            local entry = spells[i]
            if entry.enabled then
                entry.tick = 0
                active[#active + 1] = entry
            end
        end
        state.rpg_spells = active
        return active
    end
end

return Pool
