-- FarmForever: finds where your character makes the most gold per hour.
-- Core: saved data, events, and helpers shared by the other files.

local ADDON, ns = ...

ns.VERSION = "0.4.1-dev"
-- The version in FarmForever.toc, so a copy installed from the source says what it is too.
do
    local meta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ok, v = pcall(meta or error, ADDON, "Version")
    if ok and type(v) == "string" and v:match("%d") then ns.VERSION = v end
end
ns.PREFIX = "FarmFvr1"           -- addon message prefix (at most 16 characters)
ns.CHANNEL = "FarmForeverNet"    -- hidden channel the addon's users share data over
ns.GRID = 10                     -- each map is split into GRID x GRID farm spots

-- WoW: Forever runs on the Midnight client, which hides some values from addons
-- ("secret values"), mostly in combat. Anything hidden is treated as unknown.
function ns.known(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then
        if ns.note then ns.note("secret") end
        return nil
    end
    return v
end

-- call runs a game function that may be missing or may fail on this client, and returns
-- its results with hidden values turned into nil.
function ns.call(f, ...)
    if type(f) ~= "function" then return end
    local r = { n = 0 }
    local function keep(ok, ...)
        r.ok, r.n = ok, select("#", ...)
        for i = 1, r.n do r[i] = (select(i, ...)) end
    end
    keep(pcall(f, ...))
    if not r.ok then return end
    for i = 1, r.n do r[i] = ns.known(r[i]) end
    return unpack(r, 1, r.n)
end

-- chanceText writes a chance a kill (0.43 is "43%"): whole percents from 1%, and below that
-- enough decimals that a rare drop doesn't show as 0%.
-- profsText lists your professions with their skill, the ones that make money farming first
-- (Skinning, Mining, Herbalism), e.g. "Skinning 141, Mining 43, Cooking 14". nil when none were read.
local FARMING_PROFS = { Skinning = 1, Mining = 2, Herbalism = 3 }
function ns.profsText(s)
    local list = {}
    for name, skill in pairs(s and s.profs or {}) do list[#list + 1] = { name = name, skill = skill } end
    if #list == 0 then return end
    table.sort(list, function(a, b)
        local fa, fb = FARMING_PROFS[a.name] or 9, FARMING_PROFS[b.name] or 9
        if fa ~= fb then return fa < fb end
        return a.name < b.name
    end)
    local parts = {}
    for _, p in ipairs(list) do parts[#parts + 1] = p.name .. " " .. tostring(p.skill) end
    return table.concat(parts, ", ")
end

function ns.chanceText(per)
    local pct = (per or 0) * 100
    if pct >= 1 then return ("%d%%"):format(pct + 0.5) end
    if pct >= 0.095 then return ("%.1f%%"):format(pct) end
    if pct >= 0.01 then return ("%.2f%%"):format(pct) end
    return pct > 0 and "<0.01%" or "0%"
end

function ns.print(text)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffcc33FarmForever|r: " .. text)
end

-- Saved data ---------------------------------------------------------------------------

local function defaults(t, d)
    for k, v in pairs(d) do
        if type(v) == "table" then
            t[k] = defaults(type(t[k]) == "table" and t[k] or {}, v)
        elseif t[k] == nil then
            t[k] = v
        end
    end
    return t
end

-- FarmForeverDB = {
--   mobs  = { [npcID] = { name, min, max, cls, hp = {[level] = maxHP}, at = {[spot] = time} } },
--   crowd = { [player] = { t, class, recs = {[key] = record}, runs = {[key] = run} } },
--   chars = { [name-realm] = { kills = {[key] = record}, runs = {[key] = run}, stats, ... } },
--   settings = { ... },
-- }
-- A record is what one character saw farming one kind of mob at one spot at one level:
--   { npc, plvl, ilvl, map, cx, cy, kills, combat, farm, coin, deaths, items = {[itemID] = count}, t }
function ns.initDB()
    FarmForeverDB = defaults(type(FarmForeverDB) == "table" and FarmForeverDB or {}, {
        schema = 1, mobs = {}, crowd = {}, chars = {},
        settings = { share = true, vendorOnly = false, overhead = 12, showUnsafe = false, tab = "spots",
            autoScan = true, overlay = true, overlayLocked = false, overlayScale = 1, overlayAlpha = 0.55,
            overlayOpacity = 1, overlayClickThrough = false, overlayCompact = false, goalGold = 0,
            priceStaleDays = 3, thinWarn = true, bagWarn = true, recap = false, safeOnly = false, zoneOnly = false,
            starredOnly = false, placesRange = "all", placesKeep = 30, placesKeepStep = 5, elites = false,
            suggest = true, minimapButton = true, minimapAngle = 200, announce = true, overlayDrops = true },
    })
    ns.db = FarmForeverDB
    local name, realm = ns.call(UnitFullName, "player")
    ns.myName = name or ns.call(UnitName, "player") or "?"
    ns.me = ns.myName .. "-" .. (realm or ns.call(GetNormalizedRealmName) or ns.call(GetRealmName) or "?")
    ns.char = defaults(ns.db.chars[ns.me] or {}, { kills = {}, runs = {}, stats = {}, sharedAt = 0 })
    ns.db.chars[ns.me] = ns.char
    -- Your own messages that came back to you aren't another player's.
    for sender in pairs(ns.db.crowd) do
        if ns.isMe(sender) then ns.db.crowd[sender] = nil end
    end
    ns.forgetOldCrowd()
end

-- isMe says whether a message's sender is you. The game can write your name "Name-Realm",
-- "Name Realm" (as WoW: Forever does) or just "Name", so only the letters are compared.
local function squash(s) return (tostring(s or ""):lower():gsub("[%s%-'%.]", "")) end
function ns.isMe(sender)
    local s = squash(sender)
    return s ~= "" and (s == squash(ns.me) or s == squash(ns.myName))
end

-- Data from other players is kept for 45 days, and from at most 2000 players.
function ns.forgetOldCrowd(now)
    now = now or time()
    local list = {}
    for sender, c in pairs(ns.db.crowd) do
        if type(c) ~= "table" or (c.t or 0) < now - 45 * 86400 then
            ns.db.crowd[sender] = nil
        else
            list[#list + 1] = { sender, c.t or 0 }
        end
    end
    if #list > 2000 then
        table.sort(list, function(a, b) return a[2] > b[2] end)
        for i = 2001, #list do ns.db.crowd[list[i][1]] = nil end
    end
end

-- Places ---------------------------------------------------------------------------------

function ns.spotKey(map, cx, cy) return map .. ":" .. cx .. ":" .. cy end

function ns.recKey(npc, plvl, map, cx, cy) return npc .. ":" .. plvl .. ":" .. ns.spotKey(map, cx, cy) end

-- whereAmI says which map and which part of it the player is in (nil inside dungeons).
function ns.whereAmI()
    local map = C_Map and ns.call(C_Map.GetBestMapForUnit, "player")
    local pos = map and ns.call(C_Map.GetPlayerMapPosition, map, "player")
    if not pos then
        if not ns.call(IsInInstance) then ns.note("noPosition") end -- dungeons have no map position
        return
    end
    local x, y = ns.call(pos.GetXY, pos)
    if not x or not y or (x == 0 and y == 0) then return end
    local g = ns.GRID
    return map, math.min(g - 1, math.floor(x * g)), math.min(g - 1, math.floor(y * g))
end

function ns.mapName(map)
    local info = C_Map and ns.call(C_Map.GetMapInfo, map)
    return info and info.name or ("Map " .. map)
end

-- dataMap turns a map in the game database into the game's map ID. Zones WoW: Forever added
-- aren't in any database with their map IDs, so they're named instead, and found by name in
-- the game's own map list (looked through once, the first time one is needed). nil when this
-- client has no zone of that name.
ns.MAP_SCAN = 6000
local mapByName
function ns.dataMap(map)
    if type(map) ~= "string" then return map end
    if not mapByName then
        mapByName = {}
        local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
        for id = 1, ns.MAP_SCAN do
            local info = C_Map and ns.call(C_Map.GetMapInfo, id)
            local name = info and info.name
            -- A zone wins over a city, a dungeon or a floor with the same name.
            if name and (not mapByName[name] or (info.mapType == zone and mapByName[name].type ~= zone)) then
                mapByName[name] = { id = id, type = info.mapType }
            end
        end
    end
    local m = mapByName[map]
    return m and m.id
end

-- npcOf reads the creature ID out of a unit's GUID ("Creature-0-1-2-3-NPCID-spawn").
function ns.npcOf(guid)
    guid = ns.known(guid)
    if type(guid) ~= "string" then return end
    local kind, _, _, _, _, npc = strsplit("-", guid)
    if kind ~= "Creature" then return end
    return tonumber(npc)
end

-- Events ---------------------------------------------------------------------------------

local handlers = {}
local frame = CreateFrame("Frame")
ns.frame = frame

function ns.on(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        pcall(frame.RegisterEvent, frame, event) -- an event this client doesn't have is skipped
    end
    table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
    for _, fn in ipairs(handlers[event]) do
        local ok, err = pcall(fn, ...)
        if not ok then geterrorhandler()(err) end  -- report it, but keep the other handlers going
    end
end)

ns.on("ADDON_LOADED", function(name)
    if name == ADDON then
        ns.initDB()
        if ns.loaded then ns.loaded() end
    end
end)
