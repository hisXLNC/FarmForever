-- Rank: puts everything together into a list of farm spots and dungeons, best first.
--
-- For each spot three gold-per-hour figures are worked out, each in copper per hour:
--   theory:  what you should make, from how fast your stats say you should kill its mobs and
--            what they drop (from everyone's loot, valued at your auction house prices)
--   you:     what you actually made there, at about your current level
--   players: the middle figure of players like you (similar level and gear) who farmed it
-- and the estimate blends them, moving from theory towards real results as farming time adds up.
-- Spots you can't farm (too high, elite, too strong, too slow, people like you die there)
-- are marked, and left out unless asked for.

local _, ns = ...
local C = ns.calc
local R = {}
ns.rank = R

function R.valueOf(r, price)
    local v = r.coin or 0
    for id, q in pairs(r.items or {}) do v = v + q * price(id) end
    return v
end

local function eachRecord(db, char, fn)
    for _, r in pairs(char.kills) do fn(r, nil) end
    for sender, c in pairs(db.crowd) do
        for _, r in pairs(c.recs or {}) do fn(r, sender) end
    end
end

local function worse(a, b) return C.ORDER[a] > C.ORDER[b] end

-- spots ranks farm spots for a character. me is its stats, price values an item in copper.
function R.spots(db, char, me, price, opts)
    opts = opts or {}
    local level = me.level or 1
    local drops, spots = {}, {}

    local function spot(map, cx, cy)
        local key = ns.spotKey(map, cx, cy)
        local s = spots[key]
        if not s then
            s = { key = key, map = map, cx = cx, cy = cy, mobs = {}, you = { value = 0, farm = 0 }, players = {} }
            spots[key] = s
        end
        return s
    end
    local function mobAt(s, npc)
        local m = s.mobs[npc]
        if not m then
            m = { kills = 0, simKills = 0, deaths = 0, ownKills = 0, ownCombat = 0 }
            s.mobs[npc] = m
        end
        return m
    end

    eachRecord(db, char, function(r, sender)
        local value = R.valueOf(r, price)
        local d = drops[r.npc] or { kills = 0, value = 0 }
        drops[r.npc] = d
        d.kills, d.value = d.kills + r.kills, d.value + value
        local s = spot(r.map, r.cx, r.cy)
        local m = mobAt(s, r.npc)
        m.kills = m.kills + r.kills
        if not sender then
            if math.abs(r.plvl - level) <= 2 then
                s.you.value, s.you.farm = s.you.value + value, s.you.farm + r.farm
                m.ownKills, m.ownCombat = m.ownKills + r.kills, m.ownCombat + r.combat
                m.simKills, m.deaths = m.simKills + r.kills, m.deaths + (r.deaths or 0)
            end
        elseif C.similar(me, r) then
            local p = s.players[sender] or { value = 0, farm = 0 }
            s.players[sender] = p
            p.value, p.farm = p.value + value, p.farm + r.farm
            m.simKills, m.deaths = m.simKills + r.kills, m.deaths + (r.deaths or 0)
        end
    end)
    -- Mobs you or others targeted somewhere count too, even before anyone killed them there.
    for npc, info in pairs(db.mobs) do
        for key in pairs(info.at or {}) do
            local map, cx, cy = key:match("^(%d+):(%d+):(%d+)$")
            if map then mobAt(spot(tonumber(map), tonumber(cx), tonumber(cy)), npc) end
        end
    end

    local rows = {}
    for _, s in pairs(spots) do
        local mobs, totalW = {}, 0
        for npc, m in pairs(s.mobs) do
            local info = db.mobs[npc]
            local mlvl = info and info.max
            if mlvl and (mlvl < 0 or (mlvl >= level - 12 and mlvl <= level + 5)) then
                local d = drops[npc] or { kills = 0, value = 0 }
                local valuePerKill = (d.value + C.coinGuess(math.max(mlvl, 1)) * C.PRIOR_KILLS) / (d.kills + C.PRIOR_KILLS)
                local th = C.theory(me, info, math.max(mlvl, 1), valuePerKill, opts.overhead)
                local deathsPerKill = m.simKills >= 20 and m.deaths / m.simKills or nil
                local status, why = C.safety(me, info, mlvl, th, deathsPerKill)
                local w = math.max(m.kills, 1)
                totalW = totalW + w
                mobs[#mobs + 1] = { npc = npc, info = info, name = info.name or ("mob " .. npc), th = th, perKill = valuePerKill,
                    w = w, status = status, why = why, yourTTK = m.ownKills > 0 and m.ownCombat / m.ownKills or nil,
                    drops = d.kills, ownKills = m.ownKills }
            end
        end
        if #mobs > 0 then
            local value, secs, status, why = 0, 0, "ok", nil
            for _, mob in ipairs(mobs) do
                value, secs = value + mob.w * mob.perKill, secs + mob.w * mob.th.cycle
                -- A mob that's only an occasional wanderer there doesn't rule the spot out.
                if mob.w / totalW >= 0.15 and worse(mob.status, status) then status, why = mob.status, mob.why end
            end
            table.sort(mobs, function(a, b) return a.w > b.w end)
            local row = { key = s.key, map = s.map, cx = s.cx, cy = s.cy, mobs = mobs, status = status, why = why,
                theory = value / secs * 3600 }
            if s.you.farm >= 120 then row.you, row.youTime = s.you.value / s.you.farm * 3600, s.you.farm end
            local list, playersTime = {}, 0
            for _, p in pairs(s.players) do
                if p.farm >= 300 then
                    list[#list + 1] = p.value / p.farm * 3600
                    playersTime = playersTime + p.farm
                end
            end
            row.playersN, row.playersTime = #list, playersTime
            row.players = C.median(list)
            row.expected = C.estimate(row.theory, row.players, playersTime, row.you, row.youTime)
            if status ~= "no" or opts.showUnsafe then rows[#rows + 1] = row end
        end
    end
    local by = opts.sort or "expected"
    table.sort(rows, function(a, b)
        if (a[by] ~= nil) ~= (b[by] ~= nil) then return a[by] ~= nil end
        if a[by] and a[by] ~= b[by] then return a[by] > b[by] end
        return a.key < b.key
    end)
    return rows
end

-- dungeons ranks dungeons by gold per hour from your runs and those of players like you.
function R.dungeons(db, char, me, price)
    local list = {}
    local function entry(a)
        local e = list[a.iid]
        if not e then
            e = { iid = a.iid, name = a.name, you = { value = 0, sec = 0, runs = 0 }, players = {}, levels = {} }
            list[a.iid] = e
        end
        if a.name and a.name ~= "" then e.name = a.name end
        return e
    end
    local level = me.level or 1
    for _, a in pairs(char.runs) do
        local e = entry(a)
        e.levels[#e.levels + 1] = a.plvl
        if math.abs(a.plvl - level) <= 3 then
            e.you.value, e.you.sec, e.you.runs = e.you.value + R.valueOf(a, price), e.you.sec + a.sec, e.you.runs + a.runs
        end
    end
    for sender, c in pairs(db.crowd) do
        for _, a in pairs(c.runs or {}) do
            local e = entry(a)
            e.levels[#e.levels + 1] = a.plvl
            if C.similar(me, a) then
                local p = e.players[sender] or { value = 0, sec = 0, runs = 0, solo = 0 }
                e.players[sender] = p
                p.value, p.sec, p.runs = p.value + R.valueOf(a, price), p.sec + a.sec, p.runs + a.runs
                if a.size == 1 then p.solo = p.solo + a.runs end
            end
        end
    end
    local rows = {}
    for _, e in pairs(list) do
        local row = { iid = e.iid, name = e.name or ("Dungeon " .. e.iid), runs = e.you.runs }
        if e.you.sec > 0 then
            row.you, row.minutes = e.you.value / e.you.sec * 3600, e.you.sec / e.you.runs / 60
        end
        local gph, mins, solo = {}, {}, 0
        for _, p in pairs(e.players) do
            gph[#gph + 1] = p.value / p.sec * 3600
            mins[#mins + 1] = p.sec / p.runs / 60
            solo = solo + p.solo
        end
        row.playersN, row.players, row.playerMinutes, row.solo = #gph, C.median(gph), C.median(mins), solo
        row.expected = row.you or row.players
        table.sort(e.levels)
        row.minLevel, row.maxLevel = e.levels[1], e.levels[#e.levels]
        if row.expected then rows[#rows + 1] = row end
    end
    table.sort(rows, function(a, b)
        if a.expected ~= b.expected then return a.expected > b.expected end
        return a.iid < b.iid
    end)
    return rows
end
