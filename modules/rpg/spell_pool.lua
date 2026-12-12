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
    if not next(known) then
        Pool.list(spells, true)
        return
    end

    local kept = {}
    local dropped, malformed = false, false
    for i = 1, #spells do
        local entry = spells[i]
        if entry and entry.entityName and not known[entry.entityName] then
            dropped = true
        else
            if not entry then malformed = true end
            kept[#kept + 1] = entry
        end
    end
    if dropped then state.rpg_spells = kept end
    pruned = true
    -- 旧档中存在空洞或 false 条目时，仍按原完整读取路径暴露损坏记录。
    if malformed then Pool.list(state.rpg_spells, true) end
end

-- Global 会重绑整张表；外部还可就地改条目，故不跨请求保存池引用或启用索引。
function Pool.read(rpg)
    local state = rpg.get()
    if not pruned then prune(state) end
    local spells = state.rpg_spells
    return spells, #spells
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
        local spells = Pool.read(rpg)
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
