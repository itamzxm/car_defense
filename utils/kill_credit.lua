-- Resolve participants only; validation, force/probability gates and awards stay in consumers.
local Credit = {}
local train_types = {locomotive = true, ['cargo-wagon'] = true, ['artillery-wagon'] = true, ['fluid-wagon'] = true}

function Credit.append_train(cause, players)
    local passengers = cause.train.passengers
    if not passengers then return false end
    for _, player in pairs(passengers) do players[#players + 1] = player end
    return true
end

function Credit.append_vehicle(cause, players, both_seats_first)
    local driver = cause.get_driver()
    local passenger
    if both_seats_first then passenger = cause.get_passenger() end
    if driver and driver.player then players[#players + 1] = driver.player end
    if not both_seats_first then passenger = cause.get_passenger() end
    if passenger and passenger.player then players[#players + 1] = passenger.player end
end

function Credit.resolve(cause, kind, spiders)
    if kind == 'character' then
        local player = cause.player
        if player then return {player} end
    elseif kind == 'combat-robot' then
        local user = cause.last_user
        local player = user and game.players[user.index]
        if player then return {player} end
    elseif kind == 'car' or (spiders and kind == 'spider-vehicle') then
        local players = {}
        Credit.append_vehicle(cause, players)
        return players
    elseif train_types[kind] then
        local players = {}
        Credit.append_train(cause, players)
        return players
    end
end

return Credit
