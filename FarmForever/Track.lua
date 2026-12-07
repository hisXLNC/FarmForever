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

-- countKill counts a corpse the first time it is looted and returns where its loot goes.
local function countKill(guid, npc)
    if looted[guid] ~= nil then return looted[guid] end
    if lootedCount > 5000 then looted, lootedCount = {}, 0 end
    lootedCount = lootedCount + 1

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
    sessionKill(npc)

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
    if lastKill and lastKill.spot == spot and t - lastKill.t < 180 then
        r.farm = r.farm + (t - lastKill.t)
    else
        r.farm = r.farm + (lastCombat and lastCombat.dur or 10) + 10
    end
    lastKill = { t = t, spot = spot }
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
    end
end

ns.on("PLAYER_ENTERING_WORLD", function() C_Timer.After(2, checkInstance) end)
ns.on("ZONE_CHANGED_NEW_AREA", checkInstance)
ns.on("GROUP_ROSTER_UPDATE", function() if ns.run then checkInstance() end end)

ns.on("PLAYER_TARGET_CHANGED", function() ns.learnMob("target") end)
ns.on("UPDATE_MOUSEOVER_UNIT", function() ns.learnMob("mouseover") end)
ns.on("NAME_PLATE_UNIT_ADDED", function(unit) if unit then ns.learnMob(unit) end end)
ns.on("PLAYER_LEVEL_UP", function() C_Timer.After(2, function() ns.readStats() end) end)
ns.on("PLAYER_EQUIPMENT_CHANGED", function() C_Timer.After(1, function() ns.readStats() end) end)

-- for tests
ns._track = { countKill = countKill, record = record, checkInstance = checkInstance, endRun = endRun,
    setCombat = function(c) lastCombat = c end }
