-- Route: gets you to a farm spot, and says how long the trip takes.
--
-- With Polestar installed, its arrow routes you there around the terrain, by flight path and
-- boat when that's quicker, and its travel planner says how long that takes from where you
-- are (Polestar.Nav.API, version 1). Otherwise TomTom's arrow points the way. Either way the
-- spot gets a pin on your map.

local _, ns = ...
local RT = {}
ns.route = RT

RT.OWNER = "FarmForever"
RT.TRIP_TTL = 300     -- seconds before a trip time is asked again

-- polestar is Polestar's navigation API when a version this code knows is installed.
function RT.polestar()
    local api = Polestar and Polestar.Nav and Polestar.Nav.API
    if type(api) == "table" and api.version == 1 and type(api.Navigate) == "function" then return api end
end

local tomtomWaypoint
local active  -- { map, x, y, key }: where you're being routed, to stop when you get there

-- go routes you to a place: x and y are 0 to 1 on the map. It returns what routes you
-- ("Polestar", "TomTom"), and whether the map pin was set.
function RT.go(map, x, y, title, key)
    title = "FarmForever: " .. (title or "farm spot")
    local by
    local api = RT.polestar()
    if api then
        local ok, went = pcall(api.Navigate, RT.OWNER, map, x, y, title)
        if ok and went then by = "Polestar" end
    end
    if not by and TomTom and TomTom.AddWaypoint then
        if tomtomWaypoint and TomTom.RemoveWaypoint then pcall(TomTom.RemoveWaypoint, TomTom, tomtomWaypoint) end
        local ok, uid = pcall(TomTom.AddWaypoint, TomTom, map, x, y,
            { title = title, persistent = false, minimap = true, world = true, crazy = true, from = "FarmForever" })
        if ok and uid then tomtomWaypoint, by = uid, "TomTom" end
    end
    local pinned
    if C_Map and C_Map.SetUserWaypoint and UiMapPoint then
        local point = ns.call(UiMapPoint.CreateFromCoordinates, map, x, y)
        if point then
            ns.call(C_Map.SetUserWaypoint, point)
            -- The game's own tracking only when no arrow addon is guiding you: two arrows confuse.
            if not by and C_SuperTrack then ns.call(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
            pinned = true
        end
    end
    if by or pinned then active = { map = map, x = x, y = y, key = key } end
    return by, pinned
end

-- arrived lets go of Polestar's arrow once you're at the spot you were routed to.
function RT.arrived()
    if not active or not active.key then return end
    local map, cx, cy = ns.whereAmI()
    if map and ns.spotKey(map, cx, cy) == active.key then
        local api = RT.polestar()
        if api and api.Cancel then pcall(api.Cancel, RT.OWNER) end
        active = nil
        ns.print("you're there. Happy farming.")
    end
end

-- Trip times ----------------------------------------------------------------------------------

-- Each trip Polestar works out is a whole route plan, up to 40 ms of a frame. So trips are
-- never asked for while the list is being ranked: ranking only reads what's known and queues
-- what isn't, and the queue is worked through in the background, one plan every half second.
-- The list is refreshed once the queue is done. A trip stays known while you move about, and
-- is asked again (keeping the old time meanwhile) after a while or once you've moved on.
RT.PLAN_EVERY = 0.5   -- seconds between trip plans
local trips = {}      -- key -> { sec (false: no way there), at, from }
local queue, queued = {}, {}
local answered = false

local function here()
    local pm, pcx, pcy = ns.whereAmI()
    return pm and ns.spotKey(pm, pcx, pcy) or "?"
end

-- trip says how many seconds it takes to get from where you are to a place, by Polestar's
-- travel planner: nil without Polestar, or until it has been worked out.
function RT.trip(map, x, y)
    local api = RT.polestar()
    if not api or type(api.Estimate) ~= "function" then return end
    local key = map .. ":" .. math.floor(x * 1000) .. ":" .. math.floor(y * 1000)
    local t = trips[key]
    if (not t or t.from ~= here() or GetTime() - t.at >= RT.TRIP_TTL) and not queued[key] then
        queued[key] = true
        queue[#queue + 1] = { key = key, map = map, x = x, y = y }
    end
    return t and t.sec or nil
end

-- known is a trip time already worked out, without asking for one: for the overlay, which
-- ranks every minute and shouldn't keep Polestar planning while you farm.
function RT.known(map, x, y)
    local t = trips[map .. ":" .. math.floor(x * 1000) .. ":" .. math.floor(y * 1000)]
    return t and t.sec or nil
end

-- planNext asks Polestar for the next trip in the queue.
function RT.planNext()
    local job = queue[1]
    if not job then return end
    local api = RT.polestar()
    if not api or type(api.Estimate) ~= "function" then queue, queued = {}, {} return end
    local ok, sec, why = pcall(api.Estimate, nil, nil, nil, job.map, job.x, job.y)
    if ok and why == "busy" then return end -- Polestar's planning for this frame is spent: next time
    table.remove(queue, 1)
    queued[job.key] = nil
    trips[job.key] = { sec = ok and type(sec) == "number" and sec >= 0 and sec or false, at = GetTime(), from = here() }
    answered = true
    if #queue == 0 and answered then
        answered = false
        if ns.refreshSoon then ns.refreshSoon() end
    end
end

-- forgetTrips drops what's known and queued (for tests).
function RT.forgetTrips() trips, queue, queued = {}, {}, {} end

if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(RT.PLAN_EVERY, RT.planNext) end

ns.on("ZONE_CHANGED", RT.arrived)
ns.on("ZONE_CHANGED_INDOORS", RT.arrived)
ns.on("ZONE_CHANGED_NEW_AREA", RT.arrived)
if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(5, RT.arrived) end
