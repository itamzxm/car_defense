-- D1 (ghost-knife, approved 2026-10-09 by maker: "1小时吧，也就是 60*60*60")
-- Ageing sweeper for construction ghosts. Maker's design intent: the rebuild
-- mechanism stays untouched and complete; a ghost that has NOT been rebuilt
-- within THRESHOLD_TICKS is an expired blueprint and gets cleared. One-size
-- sweep by AGE only: no force/type filter (picking types would be a stealth
-- gameplay change).
--
-- Age basis = FIRST-SEEN tick kept in a module-local cache. Verified fact
-- (probes ghost_probe2/4/5b, engine 2.1.21, incident save): entity-ghost
-- exposes NO engine-side age/expire channel: game.map_settings.ghost_time_to_live
-- -> "LuaMapSettings: unknown path"; LuaForce.ghost_time_to_live -> "doesn't
-- contain key"; g.time_to_live -> "Entity is not combat-robot..."; g.last_modified
-- and g.creation_time -> "LuaEntity doesn't contain key" on ALL 2216 ghosts.
-- (The API surface once existed: changelog 0.11.0 added LuaEntity time_to_live
-- "ticks until the ghost dies"; 2.0.7 changelog: "Changed LuaForce::ghost_time_to_live
-- to LuaForce::create_ghost_on_entity_death bool" -- the TTL channel was removed.)
--
-- Cache lives OUTSIDE storage on purpose: it is an observation cache, not a
-- holder of truth (the engine owns the ghosts). Save/load resets it -> every
-- surviving ghost gets a fresh first-seen stamp = one sweep-delay of at most one
-- threshold per reload, and zero Global.register tokens位次 touched (no token
-- reshuffle risk, per 9f49abb lesson).
local Event = require 'utils.event'

local THRESHOLD_TICKS = 60 * 60 * 60      -- maker's value, same unit as the old commented main.lua:130
local SCAN_EVERY = 30                     -- 0.5s: full nauvis ghost census + prune
local DESTROY_BUDGET = 200                -- per scan, anti spike (2k+ stale ghosts at first run)
local LOG_EVERY_SCANS = 20                -- heartbeat line every ~10s; clears always logged at once

local ages = {}                           -- unit_number -> first_seen_tick (cache, non-storage)
local scans = 0
local cleared_total = 0

local Public = {}

local function table_size(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function sweep(surface, tick)
    local seen = {}
    local cleared = 0
    local total, aged = 0, 0
    for _, g in pairs(surface.find_entities_filtered({type = 'entity-ghost'})) do
        total = total + 1
        local un = g.unit_number
        if un then
            local t0 = ages[un]
            if not t0 then
                t0 = tick
                ages[un] = t0
            end
            seen[un] = true
            local age = tick - t0
            if age > THRESHOLD_TICKS then
                aged = aged + 1
                if cleared < DESTROY_BUDGET and g.valid then
                    g.destroy()          -- expired blueprint: cancel it, as designed
                    ages[un] = nil
                    cleared = cleared + 1
                end
            end
        end
    end
    -- prune: ghosts that vanished legitimately (rebuilt / destroyed / cleaned elsewhere)
    local pruned = 0
    for un in pairs(ages) do
        if not seen[un] then
            ages[un] = nil
            pruned = pruned + 1
        end
    end
    cleared_total = cleared_total + cleared
    if cleared > 0 then
        log('[GHOSTSWEEP] cleared=' .. cleared .. ' budget_left=' .. (DESTROY_BUDGET - cleared)
            .. ' aged=' .. aged .. ' total=' .. total .. ' pruned=' .. pruned .. ' tick=' .. tick)
    elseif scans % LOG_EVERY_SCANS == 0 then
        log('[GHOSTSWEEP] heartbeat total=' .. total .. ' aged=' .. aged .. ' table='
            .. table_size(ages) .. ' cleared_total=' .. cleared_total .. ' tick=' .. tick)
    end
end

-- exposed for smoke assertions (read-only)
function Public.stats()
    return {table = table_size(ages), scans = scans, cleared_total = cleared_total,
            threshold = THRESHOLD_TICKS, scan_every = SCAN_EVERY}
end

-- SMOKE HOOK 1: backdate one ghost's first-seen so an age-kill can be asserted
-- inside a short window without waiting a real hour. unit_number must be a live ghost.
function Public.debug_age(unit_number, ticks_back)
    local t0 = game.tick - ticks_back
    ages[unit_number] = t0
    return t0
end

-- SMOKE HOOK 2: read one ghost's stored first-seen (for prune assertion).
function Public.debug_get(unit_number)
    return ages[unit_number]
end

-- manual single scan for smoke determinism (same path as the timed one)
function Public.force_sweep()
    local surface = game.surfaces['nauvis']
    if not (surface and surface.valid) then return 0 end
    local before = cleared_total
    scans = scans + 1
    sweep(surface, game.tick)
    return cleared_total - before
end

Event.on_nth_tick(SCAN_EVERY, function()
    if not game then return end
    local surface = game.surfaces['nauvis']
    if not (surface and surface.valid) then return end
    scans = scans + 1
    sweep(surface, game.tick)
end)

return Public
