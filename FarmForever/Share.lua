-- Share: swaps farming numbers with other players of the addon over a hidden chat channel
-- (and your guild). Only your own records are sent: no names of who you were with, nothing
-- about your bags or money beyond what each mob dropped. Messages only go out of combat and
-- outside dungeons, because the game blocks addon messages there.
--
-- Messages (each one line, at most 255 characters):
--   H|version                         hello: someone logged in, send them what you have
--   M|npc|plvl|ilvl|class|map|cx|cy|kills|combat|farm|coin|deaths|min|max|cls|hp|name
--   I|npc|plvl|map|cx|cy|id:count,id:count,...    items dropped (follows its M)
--   S|npc|map|cx|cy|min|max|cls|hp|name           a mob you saw there, without killing it
--   D|iid|plvl|ilvl|size|runs|sec|coin|kills|name  dungeon runs
--   J|iid|plvl|size|id:count,...                  items from those runs (follows its D)
--   P|realm-faction|time|id:copper,...            your auction house prices for things mobs drop

local _, ns = ...
local S = {}
ns.share = S

local MAX = 255
local CLASSES = { WARRIOR = 1, PALADIN = 1, HUNTER = 1, ROGUE = 1, PRIEST = 1, SHAMAN = 1, MAGE = 1, WARLOCK = 1,
    DRUID = 1, DEATHKNIGHT = 1, MONK = 1, DEMONHUNTER = 1, EVOKER = 1 }
local CLS = { normal = 1, elite = 1, rare = 1, rareelite = 1, worldboss = 1, trivial = 1, minus = 1 }

local function int(v) return math.floor((tonumber(v) or 0) + 0.5) end

-- itemLines packs items into as few messages as fit after a header.
local function itemLines(head, items)
    local ids = {}
    for id, q in pairs(items or {}) do
        if q >= 1 then ids[#ids + 1] = id end
    end
    table.sort(ids)
    local lines, cur = {}, nil
    for _, id in ipairs(ids) do
        local part = id .. ":" .. int(items[id])
        if cur and #cur + 1 + #part <= MAX then
            cur = cur .. "," .. part
        else
            if cur then lines[#lines + 1] = cur end
            cur = head .. part
        end
    end
    if cur then lines[#lines + 1] = cur end
    return lines
end

function S.encodeRecord(r, class, mob)
    mob = mob or {}
    local hp = 0
    if mob.hp and mob.max and mob.hp[mob.max] then hp = mob.hp[mob.max] end
    local name = (mob.name or ""):gsub("|", "")
    local line = table.concat({ "M", r.npc, r.plvl, int(r.ilvl), class or "", r.map, r.cx, r.cy, r.kills, int(r.combat),
        int(r.farm), int(r.coin), r.deaths or 0, mob.min or 0, mob.max or 0, mob.cls or "", int(hp), name }, "|")
    line = line:sub(1, MAX)
    local out = { line }
    for _, l in ipairs(itemLines(table.concat({ "I", r.npc, r.plvl, r.map, r.cx, r.cy, "" }, "|"), r.items)) do
        out[#out + 1] = l
    end
    return out
end

function S.encodeSighting(npc, mob, key)
    local map, cx, cy = key:match("^(%d+):(%d+):(%d+)$")
    if not map then return end
    local hp = 0
    if mob.hp and mob.max and mob.hp[mob.max] then hp = mob.hp[mob.max] end
    local name = (mob.name or ""):gsub("|", "")
    return table.concat({ "S", npc, map, cx, cy, mob.min or 0, mob.max or 0, mob.cls or "", int(hp), name }, "|"):sub(1, MAX)
end

function S.encodeRun(a, class)
    local name = (a.name or ""):gsub("|", "")
    local line = table.concat({ "D", a.iid, a.plvl, int(a.ilvl), a.size, a.runs, int(a.sec), int(a.coin), a.kills or 0,
        name }, "|"):sub(1, MAX)
    local out = { line }
    for _, l in ipairs(itemLines(table.concat({ "J", a.iid, a.plvl, a.size, "" }, "|"), a.items)) do
        out[#out + 1] = l
    end
    return out
end

-- room makes space for one more entry in a player's list once it holds cap of them, by
-- dropping the oldest, so someone who has shared a lot is still heard.
local function room(list, cap)
    local n, oldest, oldestT = 0, nil, nil
    for k, v in pairs(list) do
        n = n + 1
        local t = type(v) == "table" and (v.t or 0) or v
        if not oldestT or t < oldestT then oldest, oldestT = k, t end
    end
    if n >= cap and oldest ~= nil then list[oldest] = nil end
end
S.room = room

-- sane says whether every number in a message is a real one: "nan" and "inf" read as numbers
-- too, pass every range check, and would break the list for good once stored.
local function sane(f)
    for i = 2, #f do
        local n = tonumber(f[i])
        if n and (n ~= n or n == math.huge or n == -math.huge) then return false end
    end
    return true
end

local function crowdOf(sender, now)
    local c = ns.db.crowd[sender]
    if not c then
        c = { recs = {}, runs = {}, n = 0 }
        ns.db.crowd[sender] = c
    end
    c.t = now or time()
    return c
end

-- heardMob learns about a mob from another player, without overriding what you saw yourself.
local function heardMob(npc, map, cx, cy, mmin, mmax, cls, hp, name, now)
    if mmax == 0 or not (CLS[cls] or cls == "") then return end
    local info = ns.db.mobs[npc]
    if not info then
        info = { hp = {}, at = {}, name = name ~= "" and name or nil, min = mmin, max = mmax, cls = cls ~= "" and cls or nil, heard = true }
        ns.db.mobs[npc] = info
    end
    if info.heard then
        if hp > 0 and hp < 1e7 and mmax > 0 and not info.hp[mmax] then info.hp[mmax] = hp end
        info.min, info.max = math.min(info.min or mmin, mmin), math.max(info.max or mmax, mmax)
    end
    info.at = info.at or {}
    local key = ns.spotKey(map, cx, cy)
    info.at[key] = info.at[key] or (now or time())
end

-- decode takes in one message from another player. It returns true when the message was
-- understood and believable; anything else is ignored.
function S.decode(sender, text, now)
    if type(text) ~= "string" or type(sender) ~= "string" then return false end
    local f = { strsplit("|", text) }
    local kind = f[1]
    if not sane(f) then return false end
    if kind == "M" and #f >= 18 then
        local r = { npc = int(f[2]), plvl = int(f[3]), ilvl = int(f[4]), map = int(f[6]), cx = int(f[7]),
            cy = int(f[8]), kills = int(f[9]), combat = int(f[10]), farm = int(f[11]), coin = int(f[12]),
            deaths = int(f[13]), items = {} }
        local class, mmin, mmax, cls, hp = f[5], int(f[14]), int(f[15]), f[16], int(f[17])
        local name = table.concat({ unpack(f, 18) }, "")
        if r.npc < 1 or r.npc > 1e7 or r.plvl < 1 or r.plvl > 100 or r.map < 1 or r.map > 1e5 then return false end
        if r.cx < 0 or r.cx >= ns.GRID or r.cy < 0 or r.cy >= ns.GRID then return false end
        if r.kills < 1 or r.kills > 1e5 or r.farm < 0 or r.farm > 1e7 or r.combat < 0 or r.combat > r.farm + 60 then return false end
        if r.deaths < 0 or r.deaths > r.kills + 50 then return false end
        if r.coin < 0 or r.coin / r.kills > 100000 then return false end -- no ordinary mob drops 10 gold of coin
        if r.farm / r.kills < 3 then return false end                    -- nobody kills a mob every 3 seconds
        if class ~= "" and not CLASSES[class] then return false end
        local c = crowdOf(sender, now)
        c.class = class ~= "" and class or c.class
        local key = ns.recKey(r.npc, r.plvl, r.map, r.cx, r.cy)
        local prev = c.recs[key]
        if not prev then room(c.recs, 300) end
        r.t = now or time()
        -- When they were last seen farming there: their kills went up since we last heard.
        if prev and r.kills > prev.kills then r.active = r.t else r.active = prev and prev.active end
        if prev and r.items and next(r.items) == nil then r.items = prev.items end
        c.recs[key] = r
        heardMob(r.npc, r.map, r.cx, r.cy, mmin, mmax, cls, hp, name, now)
        return true
    elseif kind == "S" and #f >= 10 then
        local npc, map, cx, cy = int(f[2]), int(f[3]), int(f[4]), int(f[5])
        local mmin, mmax, cls, hp = int(f[6]), int(f[7]), f[8], int(f[9])
        local name = table.concat({ unpack(f, 10) }, "")
        if npc < 1 or npc > 1e7 or map < 1 or map > 1e5 then return false end
        if cx < 0 or cx >= ns.GRID or cy < 0 or cy >= ns.GRID then return false end
        if mmin < -1 or mmax < -1 or mmin > 100 or mmax > 100 or mmax == 0 or mmin > mmax then return false end
        if not (CLS[cls] or cls == "") or hp < 0 or hp >= 1e7 then return false end
        local c = crowdOf(sender, now)
        c.seen = c.seen or {}
        local key = npc .. ":" .. ns.spotKey(map, cx, cy)
        if not c.seen[key] then room(c.seen, 300) end
        c.seen[key] = now or time()
        heardMob(npc, map, cx, cy, mmin, mmax, cls, hp, name, now)
        return true
    elseif kind == "I" and #f >= 7 then
        local c = ns.db.crowd[sender]
        local key = ns.recKey(int(f[2]), int(f[3]), int(f[4]), int(f[5]), int(f[6]))
        local r = c and c.recs[key]
        if not r then return false end
        for id, q in f[7]:gmatch("(%d+):(%d+)") do
            id, q = tonumber(id), tonumber(q)
            if q <= math.max(r.kills, 1) * 20 then r.items[id] = q end
        end
        return true
    elseif kind == "D" and #f >= 10 then
        local a = { iid = int(f[2]), plvl = int(f[3]), ilvl = int(f[4]), size = int(f[5]), runs = int(f[6]),
            sec = int(f[7]), coin = int(f[8]), kills = int(f[9]), name = table.concat({ unpack(f, 10) }, ""), items = {} }
        if a.iid < 1 or a.plvl < 1 or a.plvl > 100 or a.runs < 1 or a.runs > 5000 then return false end
        if a.sec < a.runs * 180 or a.sec > a.runs * 4 * 3600 then return false end
        if a.size ~= 1 and a.size ~= 5 and a.size ~= 10 then return false end
        if a.coin < 0 or a.coin / a.runs > 5000000 or a.kills < 0 then return false end
        local c = crowdOf(sender, now)
        a.t = now or time()
        c.runs[a.iid .. ":" .. a.plvl .. ":" .. a.size] = a
        return true
    elseif kind == "J" and #f >= 5 then
        local c = ns.db.crowd[sender]
        local a = c and c.runs[int(f[2]) .. ":" .. int(f[3]) .. ":" .. int(f[4])]
        if not a then return false end
        for id, q in f[5]:gmatch("(%d+):(%d+)") do
            id, q = tonumber(id), tonumber(q)
            if q <= a.runs * 200 then a.items[id] = q end
        end
        return true
    elseif kind == "P" and #f >= 4 then
        -- Prices only count for the same realm and faction, since each has its own auction house.
        local P = ns.prices
        local t = int(f[3])
        now = now or time()
        if f[2] ~= P.realm() or t > now + 300 or t < now - 7 * 86400 then return false end
        local book = P.book()
        for id, p in f[4]:gmatch("(%d+):(%d+)") do
            id, p = tonumber(id), tonumber(p)
            if p > 0 and p <= 1e8 then
                local list = book.shared[id] or {}
                book.shared[id] = list
                list[sender] = { p = p, t = t }
                -- Keep the 5 newest reports of each item.
                local n, oldest, oldestT = 0, nil, nil
                for who, e in pairs(list) do
                    n = n + 1
                    if not oldestT or e.t < oldestT then oldest, oldestT = who, e.t end
                end
                if n > 5 then list[oldest] = nil end
            end
        end
        if P.forgetItems then P.forgetItems(f[4]) else P.forget() end
        return true
    elseif kind == "G" and #f >= 7 then
        return ns.gather.decode(crowdOf(sender, now), f, now)
    elseif kind == "K" and #f >= 6 then
        if f[2] ~= "" and not CLASSES[f[2]] then return false end
        return ns.learn.decode(crowdOf(sender, now), f, now)
    elseif kind == "H" then
        return true
    end
    return false
end

-- encodePrices shares your own auction house prices, from the last day, for items mobs drop.
function S.encodePrices(ids, book, realm)
    local t, parts = 0, {}
    for _, id in ipairs(ids) do
        local own = book.own[id]
        -- A price too silly to believe isn't passed on.
        if own and own.t > time() - 86400 and not ns.prices.usual(id, own.p, own.n) then
            parts[id] = own.p
            t = math.max(t, own.t)
        end
    end
    local lines, cur = {}, nil
    local head = "P|" .. realm .. "|" .. t .. "|"
    local sorted = {}
    for id in pairs(parts) do sorted[#sorted + 1] = id end
    table.sort(sorted)
    for _, id in ipairs(sorted) do
        local part = id .. ":" .. parts[id]
        if cur and #cur + 1 + #part <= MAX then
            cur = cur .. "," .. part
        else
            if cur then lines[#lines + 1] = cur end
            cur = head .. part
        end
    end
    if cur then lines[#lines + 1] = cur end
    return lines
end

-- dropIDs lists the items mobs and dungeons drop, as far as anyone has seen, most common first.
function S.dropIDs(limit)
    local count = {}
    local function add(items)
        for id, q in pairs(items or {}) do count[id] = (count[id] or 0) + q end
    end
    for _, r in pairs(ns.char.kills) do add(r.items) end
    for _, a in pairs(ns.char.runs) do add(a.items) end
    for _, c in pairs(ns.db.crowd) do
        for _, r in pairs(c.recs or {}) do add(r.items) end
        for _, a in pairs(c.runs or {}) do add(a.items) end
    end
    local ids = {}
    for id in pairs(count) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return count[a] > count[b] end)
    for i = #ids, (limit or 400) + 1, -1 do ids[i] = nil end
    return ids
end

-- Sending --------------------------------------------------------------------------------------

local queue = {}
local lastFull = 0

local function channelId()
    local id = ns.call(GetChannelName, ns.CHANNEL)
    return (type(id) == "number" and id > 0) and id or nil
end

local function canSend()
    if ns.call(InCombatLockdown) then return false end
    local inside, kind = ns.call(IsInInstance)
    return not (inside and kind ~= "none")
end

local function send(line)
    local api = C_ChatInfo and C_ChatInfo.SendAddonMessage
    local id = channelId()
    local function tell(kind, target)
        local ok, result = pcall(api, ns.PREFIX, line, kind, target)
        -- The game answers true or 0 when a message went out.
        if ok and (result == nil or result == true or result == 0) then
            ns.note("sent")
            return true
        end
        ns.note("sendFailed", tostring(ok and result or "error"))
        return false
    end
    -- Returns whether it went out everywhere it was sent, and how many messages that took.
    local fine, n = true, 0
    if id then fine, n = tell("CHANNEL", id) and fine, n + 1 end
    if ns.call(IsInGuild) then fine, n = tell("GUILD") and fine, n + 1 end
    return fine, n
end

-- sendNext sends the next line waiting. A line the game refused (it limits how fast addons
-- talk) is tried twice more before it's given up on, and a line that went to both the channel
-- and the guild takes two turns, to stay under that limit.
local tries, rest = 0, false
function S.sendNext()
    if rest then rest = false return end
    if #queue == 0 or not canSend() then return end
    local fine, n = send(queue[1])
    if fine or tries >= 2 then
        table.remove(queue, 1)
        tries = 0
    else
        tries = tries + 1
    end
    rest = n > 1
end
function S.queued() return #queue end

-- What to send: your most farmed records from the last 30 days, and your dungeon runs.
-- With onlyNew, just what changed since you last shared. With forStore (a code for the shared
-- store), more of it, and no auction prices: those would be stale by the time they shipped.
function S.outgoing(onlyNew, forStore)
    local since = onlyNew and (ns.char.sharedAt or 0) or 0
    local s = ns.char.stats or {}
    local recs = {}
    for _, r in pairs(ns.char.kills) do
        if r.kills > 0 and (r.t or 0) > since and (r.t or 0) > time() - 30 * 86400 then recs[#recs + 1] = r end
    end
    table.sort(recs, function(a, b) return a.kills > b.kills end)
    local lines = {}
    for i = 1, math.min(#recs, forStore and 200 or 40) do
        for _, l in ipairs(S.encodeRecord(recs[i], s.class, ns.db.mobs[recs[i].npc])) do lines[#lines + 1] = l end
    end
    -- Mobs you saw (on your own, not heard from others), newest first, at most 60.
    local seen = {}
    for npc, info in pairs(ns.db.mobs) do
        if not info.heard and info.max and info.max ~= 0 then
            for key, t in pairs(info.seen or {}) do
                if t > since and t > time() - 30 * 86400 then seen[#seen + 1] = { npc = npc, info = info, key = key, t = t } end
            end
        end
    end
    table.sort(seen, function(a, b) return a.t > b.t end)
    for i = 1, math.min(#seen, forStore and 200 or 60) do
        local l = S.encodeSighting(seen[i].npc, seen[i].info, seen[i].key)
        if l then lines[#lines + 1] = l end
    end
    for _, a in pairs(ns.char.runs) do
        if (a.t or 0) > since then
            for _, l in ipairs(S.encodeRun(a, s.class)) do lines[#lines + 1] = l end
        end
    end
    for _, l in ipairs(ns.gather.outgoing(since)) do lines[#lines + 1] = l end
    local speed = ns.learn.encode(s)
    if speed then lines[#lines + 1] = speed end
    local book = ns.prices.book()
    if not forStore and (book.scanned or 0) > since then
        for _, l in ipairs(S.encodePrices(S.dropIDs(400), book, ns.prices.realm())) do lines[#lines + 1] = l end
    end
    return lines
end

local function shareNow(onlyNew)
    if not ns.db.settings.share then return end
    local lines = S.outgoing(onlyNew)
    for _, l in ipairs(lines) do queue[#queue + 1] = l end
    ns.char.sharedAt = time()
    if not onlyNew then lastFull = time() end
end

-- After you read the auction house, share its prices soon (at most every 30 minutes).
local lastPrices = 0
function S.pricesChanged()
    if not ns.db.settings.share or time() - lastPrices < 1800 then return end
    lastPrices = time()
    for _, l in ipairs(S.encodePrices(S.dropIDs(400), ns.prices.book(), ns.prices.realm())) do queue[#queue + 1] = l end
end

local function hideChannel()
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local f = _G["ChatFrame" .. i]
        if f then
            if ChatFrame_RemoveChannel then ns.call(ChatFrame_RemoveChannel, f, ns.CHANNEL) end
            if f.RemoveChannel then ns.call(f.RemoveChannel, f, ns.CHANNEL) end
        end
    end
end

-- The shared store ---------------------------------------------------------------------------
-- Farming data players sent in to the project (with /ff contribute) ships with the addon as
-- Store.lua, so a new player starts with it. It's read once for each version of the store, by
-- the same checks as messages from other players, and kept as players called "store:<id>".
S.STORE_DAYS = 180 -- how long what a player sent in counts

function S.loadStore()
    local st = ns.store
    if type(st) ~= "table" or type(st.players) ~= "table" or ns.db.storeVersion == st.version then return 0 end
    for sender, c in pairs(ns.db.crowd) do
        if type(c) == "table" and c.store then ns.db.crowd[sender] = nil end
    end
    local n, oldest = 0, time() - S.STORE_DAYS * 86400
    for _, p in ipairs(st.players) do
        local id, t, lines = p[1], p[2], p[3]
        -- Not what you sent in yourself: that would count you as another player like you.
        if type(id) == "string" and id ~= ns.db.contributor and type(t) == "number" and t > oldest and type(lines) == "table" then
            local sender = "store:" .. id
            t = math.min(t, time())
            for _, line in ipairs(lines) do
                if type(line) == "string" and line:sub(1, 2) ~= "P|" and S.decode(sender, line, t) then n = n + 1 end
            end
            local c = ns.db.crowd[sender]
            if c then c.store = true end
        end
    end
    ns.db.storeVersion = st.version
    return n
end

-- storePlayers counts the players whose data came with this version of the addon.
function S.storePlayers()
    return type(ns.store) == "table" and type(ns.store.players) == "table" and #ns.store.players or 0
end

function S.start()
    ns.call(C_ChatInfo.RegisterAddonMessagePrefix, ns.PREFIX)
    C_Timer.After(3, function()
        if S.loadStore() > 0 and ns.refreshSoon then ns.refreshSoon() end
    end)
    -- Joined after the game's own channels (General, Trade), so their numbers stay the same:
    -- on a slow login those can take a while, so wait for them, a minute at most.
    local function join(attempt)
        if not ns.db.settings.share then return end
        if attempt < 4 and GetChannelList and ns.call(GetChannelList) == nil then
            C_Timer.After(15, function() join(attempt + 1) end)
            return
        end
        ns.call(JoinTemporaryChannel, ns.CHANNEL)
        hideChannel()
        queue[#queue + 1] = "H|" .. ns.VERSION
    end
    C_Timer.After(15, function() join(1) end)
    C_Timer.NewTicker(1.2, S.sendNext)
    C_Timer.NewTicker(300, function() shareNow(true) end)
end

function S.setSharing(on)
    ns.db.settings.share = on
    if on then
        ns.call(JoinTemporaryChannel, ns.CHANNEL)
        hideChannel()
        shareNow(false)
    else
        ns.call(LeaveChannelByName, ns.CHANNEL)
        queue = {}
    end
end

ns.on("CHAT_MSG_ADDON", function(prefix, text, _, sender)
    if ns.known(prefix) ~= ns.PREFIX or not ns.db.settings.share then return end
    text, sender = ns.known(text), ns.known(sender)
    if not text or not sender then return end
    if ns.isMe(sender) then return end
    if not sender:find("-", 1, true) then sender = sender .. "-" .. (ns.call(GetNormalizedRealmName) or "") end
    if ns.isMe(sender) then return end
    if text:sub(1, 2) == "H|" then
        -- Someone new: send them what you have, after a short random wait so not everyone answers at once.
        if time() - lastFull > 600 then
            lastFull = time()
            C_Timer.After(5 + math.random() * 25, function() shareNow(false) end)
        end
        return
    end
    if S.decode(sender, text) then
        ns.note("received")
        ns.crowdChanged = true
        if ns.refreshSoon then ns.refreshSoon() end
    end
end)

-- players counts how many players have shared data, and how many in the last day.
function S.players()
    local all, recent = 0, 0
    for _, c in pairs(ns.db.crowd) do
        all = all + 1
        if (c.t or 0) > time() - 86400 then recent = recent + 1 end
    end
    return all, recent
end
