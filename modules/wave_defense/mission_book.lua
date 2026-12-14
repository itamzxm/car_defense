
-- Both armies keep their original mission records. Only the next possible expiry is derived.
local Book = {}
local MAX_AGE = 36000

function Book.record(world, army, id, target, tick, retries)
    local missions = world[army]
    missions[id] = {target_pos = target, created_tick = tick, retry_count = retries, active = true}
    local deadlines = world.wave_mission_deadlines
    local hint = deadlines and deadlines[army]
    if hint and hint.missions == missions then
        local expires = tick + MAX_AGE
        if not hint.expires or expires < hint.expires then hint.expires = expires end
    end
end

function Book.clean(world, army, tick)
    local missions = world[army]
    if not missions then return end
    local deadlines = world.wave_mission_deadlines
    if not deadlines then
        deadlines = {}
        world.wave_mission_deadlines = deadlines
    end
    local hint = deadlines[army]
    if hint and hint.missions == missions and (not hint.expires or tick <= hint.expires) then return end

    local first_expiry
    for id, mission in pairs(missions) do
        local created = mission.created_tick
        if created == nil then
            -- The first sweep adopts undated missions, just as old saves expect.
            created = tick
            mission.created_tick = tick
        end
        local expires = created + MAX_AGE
        if tick > expires then
            missions[id] = nil
        elseif not first_expiry or expires < first_expiry then
            first_expiry = expires
        end
    end
    deadlines[army] = {missions = missions, expires = first_expiry}
end

return Book
