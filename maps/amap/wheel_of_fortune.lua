local Public = {}
local Event = require 'utils.event'
local WPT = require 'maps.amap.table'
local WD = require 'modules.wave_defense.table'
local RPG = require 'modules.rpg.main'
local Loot = require 'maps.amap.loot'

local function change_xp(player, stats, delta, message, amount)
    stats[player.index].xp = stats[player.index].xp + delta
    player.print({message, amount})
end

local function charge_coins(player, amount, message)
    player.print({message, amount})
    player.remove_item {name = 'coin', count = amount}
end

local function no_point(player, money, xp)
    if player.character.get_item_count('coin') >= money then
        charge_coins(player, money, 'amap.nopoint')
    else
        change_xp(player, RPG.get('rpg_t'), -xp, 'amap.lost_xp', xp)
    end
end

-- Each attribute result shares the same adjustment rule. The message order
-- is deliberately different for some rewards, and the magic loss reports its floor.
local gains = {
    [4] = {'points_left', 'amap.nb2', true},
    [5] = {'vitality', 'amap.nb3', true},
    [6] = {'dexterity', 'amap.nb4', true},
    [7] = {'magicka', 'amap.nb5', true},
    [8] = {'strength', 'amap.nb6'}
}
local losses = {
    [14] = {'strength', 'amap.nb15'},
    [15] = {'vitality', 'amap.nb18'},
    [16] = {'dexterity', 'amap.nb17'},
    [17] = {'magicka', 'amap.nb16', true}
}

local function grant_item(player, name, amount, message, show_amount)
    local notice = {message, show_amount and amount or nil}
    if name == 'coin' then player.print(notice) end
    player.insert {name = name, count = amount}
    if name ~= 'coin' then player.print(notice) end
end

local function wheel(player, many)
    if not player.character or not player.character.valid then return end
    if many >= 500 then many = 500 end

    local stats = RPG.get('rpg_t')
    local q = math.random(1, 18)
    local k = math.floor(many / 100)
    local points = math.min(k * 5 + 5, 25)

    local gain = gains[q]
    local loss = losses[q]
    if gain then
        local field, message, print_first = gain[1], gain[2], gain[3]
        if print_first then player.print({message, points}) end
        stats[player.index][field] = stats[player.index][field] + points
        if not print_first then player.print({message, points}) end
    elseif loss then
        local field, message, show_floor = loss[1], loss[2], loss[3]
        local threshold = points + 10
        if stats[player.index][field] < threshold then
            no_point(player, 1000 + 1000 * k, 100 + k * 50)
        else
            stats[player.index][field] = stats[player.index][field] - points
            player.print({message, show_floor and threshold or points})
        end
    elseif q == 12 or q == 18 then
        local xp = 100 + k * 50
        if q == 12 then
            change_xp(player, stats, xp, 'amap.nb12', xp)
        else
            change_xp(player, stats, -xp, 'amap.lost_xp', xp)
        end
    elseif q == 13 then
        local luck = math.min(50 * k + 50, 400)
        Loot.cool(player.physical_surface, player.physical_surface
            .find_non_colliding_position('steel-chest', player.physical_position, 20, 1, true) or player.physical_position,
            'steel-chest', luck)
        player.print({'amap.nb14', luck})
    elseif q == 11 then
        grant_item(player, 'distractor-capsule', 10 + 10 * k, 'amap.nb11', true)
    elseif q == 10 then
        grant_item(player, 'raw-fish', 100 + 100 * k, 'amap.nb10', true)
    elseif q == 9 then
        grant_item(player, 'raw-fish', 1, 'amap.nb9', false)
    elseif q == 3 then
        grant_item(player, 'coin', 1000 + 1000 * k, 'amap.nbone', true)
    elseif q == 2 then
        charge_coins(player, 1000 + 1000 * k, 'amap.sorry')
    elseif q == 1 then
        player.print({'amap.what'})
    end
end

local ban_player = {
    ['SLIME_Z'] = true,
    ['Winnie_Bin'] = true,
    ['tianyuyu'] = true,
    ['aceshotter'] = true,
    ['Hangover-'] = true,
    ['noneofone'] = true,
    ['L292'] = true,
    ['Junkmin'] = true,
    ['s695922378'] = true,
    ['llw'] = true,
    ['LymBAOBEI'] = true,
    ['jiyang2017'] = true,
    ['MoonFairy-a'] = true,
    ['2351472480'] = true,
    ['fang-fang'] = true,
    ['JiaoLH'] = true,

}

local wheel_destiny = function()
    local this = WPT.get()
    local last = this.last
    local wave_number = WD.get('wave_number')
    
    if last >= wave_number then
        return
    end
    
    if wave_number % 25 ~= 0 then
        return
    end
    
    this.last = wave_number
    game.print({'amap.roll'}, {
        r = 0.22,
        g = 0.88,
        b = 0.22
    })
    
    for _, player in pairs(game.connected_players) do
        if this.jjc == 2 then
            local rpg_t = RPG.get('rpg_t')
            player.insert({
                name = 'coin',
                count = 5000
            })
            rpg_t[player.index].xp = (rpg_t[player.index].xp or 0) + 200
            player.print({'amap.jjc_25_bonus'}, {r=255, g=215, b=0})
        end
        
        if not ban_player[player.name] and player.force.name == 'player' then
            wheel(player, wave_number)
        end
    end
end

Event.on_nth_tick(60, wheel_destiny)

return Public
