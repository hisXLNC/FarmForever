-- Track: records what you kill, how long it takes and what it drops, as you play.
--
-- The game no longer lets addons read the combat log, so kills are counted from the corpses
-- you loot, kill time is the time you spend in combat (split between the corpses looted
-- after it), and farming time is the time between kills at one spot. Dungeon runs are
-- recorded as a whole: time inside, and the coin and items looted.

local _, ns = ...

local combatStart, combatTarget
local lastCombat          -- { dur, ended, recs = {records it was shared between} }
local lastKill            -- { t, spot }
local looted = {}         -- corpses already counted this session
local lootedCount = 0
local slots = {}          -- what the open loot window holds: [slot] = { money, id, sources }
local lootMoney, lootCoinSeen = 0, 0
local lootCorpses = {}

local function now() return GetTime() end

local function inDungeon()
    local inside, kind = ns.call(IsInInstance)
    return inside and (kind == "party" or kind == "raid" or kind == "scenario"), kind
end

-- Places --------------------------------------------------------------------------------------
-- The time you spend in each place (zone and subzone), and your kills and loot there, by day:
--   ns.char.places = { ["2026-12-08"] = { ["Zone|Subzone"] = { zone, sub, sec, kills, value } } }
-- Loot is valued at the price when you looted it. Days older than the setting are dropped.

local PLACE_EVERY, PLACE_GAP = 5, 30  -- seconds between ticks; a longer gap (loading, frozen) isn't counted
local placeAt, placeWhere

local function placeHere()
    local zone = ns.call(GetRealZoneText) or ns.call(GetZoneText)
    if not zone or zone == "" then return nil end
    local sub = ns.call(GetSubZoneText) or ""
    if sub == zone then sub = "" end
    return { zone = zone, sub = sub, key = zone .. "|" .. sub }
end

-- prunePlaces drops the days older than the setting (0 keeps them all).
function ns.prunePlaces()
    local keep = ns.db and ns.db.settings.placesKeep or 30
    local places = ns.char and ns.char.places
    if not places or keep <= 0 then return end
    local cutoff = date("%Y-%m-%d", time() - keep * 86400)
    for day in pairs(places) do
        if day <= cutoff then places[day] = nil end
    end
end

local function placeEntry(where)
    if not where or not ns.char then return end
    ns.char.places = ns.char.places or {}
    local day = date("%Y-%m-%d", time())
    local d = ns.char.places[day]
    if not d then
        d = {}
        ns.char.places[day] = d
        ns.prunePlaces()
    end
    local e = d[where.key]
    if not e then
        e = { zone = where.zone, sub = where.sub, sec = 0, kills = 0, value = 0 }
        d[where.key] = e
    end
    return e
end

-- placeAdd adds kills or loot value to the place you're in.
function ns.placeAdd(field, v)
    local e = placeEntry(placeWhere or placeHere())
    if e and v then e[field] = (e[field] or 0) + v end
end

-- placeTick gives the time since the last tick to where you were then. Time away (AFK) and
-- gaps such as loading screens don't count.
function ns.placeTick()
    if not ns.char then return end
    local t = now()
    if placeAt and placeWhere and not ns.call(UnitIsAFK, "player") then
        local dt = t - placeAt
        if dt > 0 and dt <= PLACE_GAP then
            local e = placeEntry(placeWhere)
            if e then e.sec = e.sec + dt end
        end
    end
    placeAt, placeWhere = t, placeHere()
end

function ns.placeNow() return placeWhere or placeHere() end

-- noteSpeed remembers how fast you ride (not flying, not on a flight path), which is how
-- long the way between spots of a loop takes you.
function ns.noteSpeed()
    if not ns.char or not ns.call(IsMounted) then return end
    if ns.call(UnitOnTaxi, "player") or ns.call(IsFlying) then return end
    local v = ns.call(GetUnitSpeed, "player")
    if type(v) == "number" and v > 7.5 and v <= 25 and v > (ns.char.rideSpeed or 0) then ns.char.rideSpeed = v end
end

C_Timer.NewTicker(PLACE_EVERY, function() ns.placeTick() ns.noteSpeed() end)
for _, event in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }) do
    ns.on(event, function() ns.placeTick() end)
end
ns.on("PLAYER_ENTERING_WORLD", function()
    placeAt, placeWhere = nil, nil
    ns.prunePlaces()
    ns.placeTick()
end)

-- record finds (or starts) this character's record for a mob at the current spot and level.
local function record(npc)
    local map, cx, cy = ns.whereAmI()
    if not map then return end
    local s = ns.stats()
    local plvl = s.level or 0
    local key = ns.recKey(npc, plvl, map, cx, cy)
    local r = ns.char.kills[key]
    if not r then
        r = { npc = npc, plvl = plvl, ilvl = s.ilvl, map = map, cx = cx, cy = cy, kills = 0, combat = 0, farm = 0,
            coin = 0, deaths = 0, items = {} }
        ns.char.kills[key] = r
    end
    r.ilvl = s.ilvl or r.ilvl
    r.t = time()
    return r, ns.spotKey(map, cx, cy)
end

-- Learning about mobs from seeing them --------------------------------------------------------
--
-- A mob is learned (its level, health, kind and where it lives) as soon as you see its
-- nameplate, hover over it or target it, so spots are worked out without killing or
-- looting anything. Where you saw it yourself is kept apart, in seen, to share it.

function ns.learnMob(unit)
    if ns.call(InCombatLockdown) or inDungeon() then return end
    if not ns.call(UnitExists, unit) or ns.call(UnitPlayerControlled, unit) then return end
    local npc = ns.npcOf(ns.call(UnitGUID, unit))
    if not npc then return end
    -- Friendly NPCs and critters aren't farm mobs. The game database can't always tell (for mobs
    -- WoW: Forever added), so what you see in the game decides, and they're left out from then on.
    if not ns.call(UnitCanAttack, "player", unit) or ns.call(UnitClassification, unit) == "minus" then
        ns.db.notMobs = ns.db.notMobs or {}
        ns.db.notMobs[npc] = true
        return
    end
    if ns.db.notMobs then ns.db.notMobs[npc] = nil end
    local level = ns.call(UnitLevel, unit)
    if not level then return end
    local info = ns.db.mobs[npc] or { hp = {}, at = {} }
    ns.db.mobs[npc] = info
    ns.note("mobSeen")
    if unit:find("^nameplate") then ns.note("mobNameplate") end
    info.heard = nil -- seen with your own eyes now; other players' reports no longer change it
    info.name = ns.call(UnitName, unit) or info.name
    info.cls = ns.call(UnitClassification, unit) or info.cls
    info.min = math.min(info.min or level, level)
    info.max = math.max(info.max or level, level)
    local hp = ns.call(UnitHealthMax, unit)
    if hp and hp > 0 and level > 0 and (hp ~= 100 or level <= 5) then -- 100 can mean "100%"
        info.hp[level] = math.max(info.hp[level] or 0, hp)
        ns.note("mobHealth")
    end
    local map, cx, cy = ns.whereAmI()
    if map then
        local key = ns.spotKey(map, cx, cy)
        info.at[key] = time()
        info.seen = info.seen or {}
        info.seen[key] = time()
    end
    info.t = time()
end

-- Combat -----------------------------------------------------------------------------------

ns.on("PLAYER_REGEN_DISABLED", function()
    combatStart = now()
    combatTarget = ns.npcOf(ns.call(UnitGUID, "target"))
end)

ns.on("PLAYER_REGEN_ENABLED", function()
    if combatStart then
        lastCombat = { dur = now() - combatStart, ended = now(), recs = {} }
        combatStart = nil
    end
    C_Timer.After(1, function() ns.readStats() end)
end)

ns.on("PLAYER_DEAD", function()
    if inDungeon() then return end
    local npc = combatTarget or ns.npcOf(ns.call(UnitGUID, "target"))
    local r = npc and record(npc)
    if r then r.deaths = r.deaths + 1 end
end)

-- The farming session the overlay shows: from the first kill until 5 minutes pass without one.
--   { start, last, kills, combat, coin, items = {[itemID] = count},
--     mobs = {[npcID] = { kills, last, items = {[itemID] = count} }} }
function ns.session(now)
    local s = ns.char.session
    now = now or time()
    if s and now - s.last > 300 then
        ns.char.lastSession = s
        ns.char.session = nil
        ns.keepSession(s)
        s = nil
    end
    return s
end

-- keepSession adds a finished session to the history (the last 200), valued at today's prices.
function ns.keepSession(s)
    if s.kills < 3 then return end
    local value = s.coin
    for id, q in pairs(s.items) do value = value + q * ns.price(id) end
    local where, most = nil, 0
    for key, n in pairs(s.spots or {}) do
        if n > most then where, most = key, n end
    end
    ns.char.history = ns.char.history or {}
    local h = ns.char.history
    h[#h + 1] = { start = s.start, sec = math.max(60, s.last - s.start), kills = s.kills, value = math.floor(value + 0.5),
        spot = where, level = ns.stats().level, items = s.items, coin = s.coin }
    while #h > 200 do table.remove(h, 1) end
    if ns.db.settings.recap then ns.print(ns.recapText(h[#h])) end
end

-- recapText sums a finished session up in a line: what it made, how fast, and its best loot.
function ns.recapText(h)
    local C = ns.calc
    local list = {}
    for id, q in pairs(h.items or {}) do list[#list + 1] = { id = id, q = q, v = q * ns.price(id) } end
    table.sort(list, function(a, b) return a.v > b.v or (a.v == b.v and a.id < b.id) end)
    local top = {}
    for i = 1, math.min(3, #list) do top[#top + 1] = ns.itemName(list[i].id) .. " x" .. list[i].q end
    return ("session over: %s in %d minutes (%s an hour), %d kills.%s"):format(C.money(h.value), math.floor(h.sec / 60 + 0.5),
        C.money(h.value / h.sec * 3600), h.kills, #top > 0 and (" Best loot: " .. table.concat(top, ", ") .. ".") or "")
end

-- Bags nearly full: said once while you farm, and again only after you've made room.
local bagsWarned = false
function ns.checkBags()
    local free = ns.bagsFree and ns.bagsFree()
    if not free then return end
    if free > 5 then bagsWarned = false end
    if free <= 3 and not bagsWarned and ns.db.settings.bagWarn ~= false and ns.char.session then
        bagsWarned = true
        ns.print(free == 0 and "your bags are full." or ("your bags are nearly full: %d %s left."):format(free, free == 1 and "slot" or "slots"))
        return true
    end
end

-- bagsFree counts the empty slots in your bags (nil on a client that won't say).
function ns.bagsFree()
    local get = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    if not get then return nil end
    local n = 0
    for bag = 0, 4 do
        local free = ns.call(get, bag)
        if type(free) == "number" then n = n + free end
    end
    return n
end

function ns.resetSession()
    if ns.char.session then ns.keepSession(ns.char.session) end
    ns.char.session = nil
end

local function sessionKill(npc)
    local now = time()
    local s = ns.session(now)
    if not s then
        s = { start = now - (lastCombat and lastCombat.dur or 0), last = now, kills = 0, combat = 0, coin = 0, items = {} }
        ns.char.session = s
    end
    s.kills, s.last = s.kills + 1, now
    -- Each mob's kills and loot, so the overlay can tell what you're killing now.
    s.mobs = s.mobs or {}
    local m = s.mobs[npc] or { kills = 0, items = {} }
    s.mobs[npc] = m
    m.kills, m.last = m.kills + 1, now
    local map, cx, cy = ns.whereAmI()
    if map then
        s.spots = s.spots or {}
        local key = ns.spotKey(map, cx, cy)
        s.spots[key] = (s.spots[key] or 0) + 1
    end
    if lastCombat and not lastCombat.counted then
        lastCombat.counted = true
        s.combat = s.combat + lastCombat.dur
    end
    return s
end

-- Experience and standing ----------------------------------------------------------------------
--
-- The game says in chat what a kill gave, when the mob dies; which mob it was is known when you
-- loot it. So what was said waits here, by the mob's name, until its corpse is looted.
-- Kills made in a group are left out: the group shares them.

local XP_WAIT = 180
local xpHeard = {}        -- { name, xp, t, rep = { [faction] = standing lost } }
local repHeard            -- { faction, n, t }: standing lost just before the kill was said

-- pattern turns one of the game's own texts ("%s dies, you gain %d experience.") into something
-- to look for, so it works in every language.
local function pattern(text, fallback)
    text = type(text) == "string" and text or fallback
    text = text:gsub("%%%d*%$?s", "\1"):gsub("%%%d*%$?d", "\2")
    text = text:gsub("[%(%)%.%+%-%*%?%[%]%^%$%%]", "%%%0")
    return (text:gsub("\1", "(.+)"):gsub("\2", "([%%d%%.,]+)"))
end
local function number(s) return tonumber((tostring(s or ""):gsub("%D", ""))) end

-- parseXP reads a kill's message: the mob's name and what it gave without the rested bonus.
function ns.parseXP(text)
    local name, xp = text:match(pattern(COMBATLOG_XPGAIN_FIRSTPERSON, "%s dies, you gain %d experience."))
    xp = number(xp)
    if not name or not xp or xp <= 0 then return end
    local sign, bonus = text:match("%(%s*([%+%-]?)([%d%.,]+)")
    bonus = number(bonus)
    if bonus and sign ~= "-" and bonus < xp then xp = xp - bonus end
    return name, xp
end

local function alone() return (ns.call(GetNumGroupMembers) or 0) == 0 end

ns.on("CHAT_MSG_COMBAT_XP_GAIN", function(text)
    text = ns.known(text)
    if type(text) ~= "string" or inDungeon() or not alone() then return end
    local name, xp = ns.parseXP(text)
    if not name then return end
    ns.note("xpSeen")
    local e = { name = name, xp = xp, t = now() }
    if repHeard and e.t - repHeard.t <= 1 then e.rep, repHeard = { [repHeard.faction] = repHeard.n }, nil end
    xpHeard[#xpHeard + 1] = e
    if #xpHeard > 50 then table.remove(xpHeard, 1) end
end)

ns.on("CHAT_MSG_COMBAT_FACTION_CHANGE", function(text)
    text = ns.known(text)
    if type(text) ~= "string" or inDungeon() or not alone() then return end
    local faction, n = text:match(pattern(FACTION_STANDING_DECREASED, "Reputation with %s decreased by %d."))
    n = number(n)
    if not faction or not n then return end
    local last = xpHeard[#xpHeard]
    if last and now() - last.t <= 1 then
        last.rep = last.rep or {}
        last.rep[faction] = n
    else
        repHeard = { faction = faction, n = n, t = now() }
    end
end)

-- takeXP finds what the game said about a mob you've just looted, oldest kill first.
local function takeXP(npc)
    local name = ns.db.mobs[npc] and ns.db.mobs[npc].name
    if not name then
        local dm = ns.rank and ns.rank.dataMob(npc)
        name = dm and dm.name
    end
    local t = now()
    for i = #xpHeard, 1, -1 do
        if t - xpHeard[i].t > XP_WAIT then table.remove(xpHeard, i) end
    end
    for i, e in ipairs(xpHeard) do
        if e.name == name then return table.remove(xpHeard, i) end
    end
end

-- countKill counts a corpse the first time it is looted and returns where its loot goes.
local function countKill(guid, npc)
    if looted[guid] ~= nil then return looted[guid] end
    if lootedCount > 5000 then looted, lootedCount = {}, 0 end
    lootedCount = lootedCount + 1
    ns.placeAdd("kills", 1)

    if ns.run then
        ns.run.kills = (ns.run.kills or 0) + 1
        looted[guid] = ns.run
        return ns.run
    end
    local r, spot = record(npc)
    if not r then
        looted[guid] = false
        return false
    end
    looted[guid] = r
    r.kills = r.kills + 1
    ns.note("kill")
    local session = sessionKill(npc)
    local gave = takeXP(npc)
    if gave then
        r.xp, r.xpKills = (r.xp or 0) + gave.xp, (r.xpKills or 0) + 1
        session.xp = (session.xp or 0) + gave.xp
        if gave.rep then
            local info = ns.db.mobs[npc] or { hp = {}, at = {}, name = gave.name }
            ns.db.mobs[npc] = info
            info.rep = info.rep or {}
            for faction, n in pairs(gave.rep) do info.rep[faction] = n end
        end
    end

    -- Kill time: the last fight, shared evenly between the corpses looted after it.
    local t = now()
    if lastCombat and t - lastCombat.ended < 120 then
        local n = #lastCombat.recs
        for _, other in ipairs(lastCombat.recs) do other.combat = other.combat - lastCombat.dur / n end
        table.insert(lastCombat.recs, r)
        for _, other in ipairs(lastCombat.recs) do other.combat = other.combat + lastCombat.dur / (n + 1) end
    end
    -- Farming time: time since the last kill at this spot, or this fight and a little more
    -- for the first kill after a break.
    -- Corpses looted in one go (area loot) share that time evenly, like the fight.
    if lastKill and lastKill.spot == spot and t - lastKill.t < 1 and lastKill.recs then
        local n = #lastKill.recs
        for _, other in ipairs(lastKill.recs) do other.farm = other.farm - lastKill.gap / n end
        table.insert(lastKill.recs, r)
        for _, other in ipairs(lastKill.recs) do other.farm = other.farm + lastKill.gap / (n + 1) end
    else
        local gap
        if lastKill and lastKill.spot == spot and t - lastKill.t < 180 then
            gap = t - lastKill.t
        else
            gap = (lastCombat and lastCombat.dur or 10) + 10
        end
        r.farm = r.farm + gap
        lastKill = { t = t, spot = spot, gap = gap, recs = { r } }
    end
    return r
end

-- Loot ---------------------------------------------------------------------------------------

local function readLoot()
    slots, lootCorpses = {}, {}
    lootMoney, lootCoinSeen = ns.call(GetMoney) or 0, 0
    local n = ns.call(GetNumLootItems) or 0
    for slot = 1, n do
        local kind = ns.call(GetLootSlotType, slot)
        local link = ns.call(GetLootSlotLink, slot)
        local entry = { money = (kind == 2), id = link and tonumber(link:match("item:(%d+)")), sources = {} }
        local src = { ns.call(GetLootSourceInfo, slot) }
        for i = 1, #src, 2 do
            local npc = ns.npcOf(src[i])
            if npc then
                table.insert(entry.sources, { guid = src[i], npc = npc, qty = tonumber(src[i + 1]) or 0 })
                lootCorpses[src[i]] = npc
            end
        end
        slots[slot] = entry
    end
end

ns.on("LOOT_READY", readLoot)

ns.on("LOOT_SLOT_CLEARED", function(slot)
    local entry = slots[slot]
    if not entry then return end
    slots[slot] = nil
    for _, src in ipairs(entry.sources) do
        local into = countKill(src.guid, src.npc)
        if entry.money then
            ns.placeAdd("value", src.qty)
        elseif entry.id then
            ns.placeAdd("value", math.max(1, src.qty) * ns.price(entry.id))
        end
        if into then
            local session = into ~= ns.run and ns.session() or nil
            if entry.money then
                into.coin = (into.coin or 0) + src.qty
                if src.qty > 0 then ns.note("coinBySource") end
                lootCoinSeen = lootCoinSeen + src.qty
                if session then session.coin = session.coin + src.qty end
            elseif entry.id then
                local q = math.max(1, src.qty)
                into.items = into.items or {}
                into.items[entry.id] = (into.items[entry.id] or 0) + q
                if session then
                    session.items[entry.id] = (session.items[entry.id] or 0) + q
                    local m = session.mobs and session.mobs[src.npc]
                    if m then m.items[entry.id] = (m.items[entry.id] or 0) + q end
                end
            end
        end
    end
end)

ns.on("LOOT_CLOSED", function()
    -- Corpses that held nothing you took still count as kills.
    for guid, npc in pairs(lootCorpses) do countKill(guid, npc) end
    -- If the game didn't say how much coin each corpse held, use how much richer you got.
    local gained = (ns.call(GetMoney) or 0) - lootMoney - lootCoinSeen
    if gained > 0 and lootCoinSeen == 0 then
        ns.note("coinByMoney")
        if next(lootCorpses) then ns.placeAdd("value", gained) end
        local corpses = {}
        for guid in pairs(lootCorpses) do
            if looted[guid] then corpses[#corpses + 1] = looted[guid] end
        end
        for _, into in ipairs(corpses) do into.coin = (into.coin or 0) + gained / #corpses end
        local session = #corpses > 0 and corpses[1] ~= ns.run and ns.session()
        if session then session.coin = session.coin + gained end
    end
    slots, lootCorpses = {}, {}
    if ns.refreshSoon then ns.refreshSoon() end
end)

-- Dungeon runs ---------------------------------------------------------------------------------

local function endRun()
    local run = ns.run
    ns.run, ns.char.activeRun = nil, nil
    if not run then return end
    local sec = time() - run.start
    if sec < 180 or sec > 4 * 3600 then return end
    local s = ns.stats()
    local size = run.size <= 1 and 1 or (run.size <= 5 and 5 or 10)
    local key = run.iid .. ":" .. (s.level or 0) .. ":" .. size
    local agg = ns.char.runs[key] or { iid = run.iid, name = run.name, plvl = s.level or 0, size = size, runs = 0,
        sec = 0, coin = 0, kills = 0, items = {} }
    agg.runs, agg.sec, agg.coin = agg.runs + 1, agg.sec + sec, agg.coin + (run.coin or 0)
    agg.kills = agg.kills + (run.kills or 0)
    agg.ilvl, agg.t = s.ilvl, time()
    for id, q in pairs(run.items or {}) do agg.items[id] = (agg.items[id] or 0) + q end
    ns.char.runs[key] = agg
    ns.print(("%s run recorded: %d minutes."):format(run.name, math.floor(sec / 60)))
end

local function checkInstance()
    local inside = inDungeon()
    local _, _, _, _, _, _, _, iid = ns.call(GetInstanceInfo)
    local name = ns.call(GetInstanceInfo)
    if inside and iid then
        if ns.run and ns.run.iid ~= iid then endRun() end
        if not ns.run then
            local saved = ns.char.activeRun
            if saved and saved.iid == iid and time() - saved.start < 4 * 3600 then
                ns.run = saved -- back after a reload or a disconnect
            else
                ns.run = { iid = iid, name = name or ("Dungeon " .. iid), start = time(), coin = 0, kills = 0, items = {}, size = 1 }
            end
            ns.char.activeRun = ns.run
        end
        ns.run.size = math.max(ns.run.size or 1, ns.call(GetNumGroupMembers) or 1)
    elseif ns.run then
        endRun()
    else
        ns.char.activeRun = nil -- a run you were cut off from, and came back outside of
    end
end

ns.on("PLAYER_ENTERING_WORLD", function() C_Timer.After(2, checkInstance) end)
ns.on("ZONE_CHANGED_NEW_AREA", checkInstance)
ns.on("GROUP_ROSTER_UPDATE", function() if ns.run then checkInstance() end end)

ns.on("BAG_UPDATE_DELAYED", function() ns.checkBags() end)
ns.on("PLAYER_TARGET_CHANGED", function() ns.learnMob("target") end)
ns.on("UPDATE_MOUSEOVER_UNIT", function() ns.learnMob("mouseover") end)
ns.on("NAME_PLATE_UNIT_ADDED", function(unit) if unit then ns.learnMob(unit) end end)
ns.on("PLAYER_LEVEL_UP", function() C_Timer.After(2, function() ns.readStats() end) end)
ns.on("PLAYER_EQUIPMENT_CHANGED", function() C_Timer.After(1, function() ns.readStats() end) end)

-- for tests
ns._track = { countKill = countKill, record = record, checkInstance = checkInstance, endRun = endRun,
    setCombat = function(c) lastCombat = c end }
