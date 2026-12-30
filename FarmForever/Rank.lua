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
--
-- With the game database (Data.lua) every spawn in the world is a candidate spot before anyone
-- farms it. There, what a kill is worth comes from the mob's loot table and coin at your
-- auction house prices, how long you walk between kills comes from how many mobs spawn there
-- (mob density), and kills an hour can't beat how fast they respawn. Spots players discover
-- are added as their data arrives, and marked as found by players.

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

-- guideValue is what a kill at a guide spot should be worth before anyone has looted there:
-- the coin a mob of its level drops (beasts drop none) and its known drops at their rough
-- drop rates, valued at your prices.
local NO_COIN = { beast = true, elemental = true }
function R.guideValue(g, mlvl, price)
    local v = NO_COIN[g.kind] and 0 or C.coinGuess(math.max(mlvl, 1))
    for id, per in pairs(g.drops or {}) do v = v + per * price(id) end
    return v
end

-- The game database --------------------------------------------------------------------------

R.DATA_KILLS = 20      -- how many looted kills the loot table counts as, until real loot outweighs it
R.TYPICAL_SPAWNS = 8   -- spawns in a spot (a 10th of the map each way) from which it takes no extra walking
R.MIN_RESPAWN = 60
R.REACH = 1            -- a mob loop takes in the spots right next to it
R.SLACK = 0.5          -- mobs of two spots this much of a spot's width apart run together
R.MIN_SPAWNS = 3       -- fewer mobs than this in a spot isn't a farm: you'd stand waiting for them
R.PROVEN_KILLS = 20    -- kills counted at a spot that show it can be farmed whatever the database says
-- Mobs WoW: Forever added come with every place anyone saw one, not real spawn points, so they
-- count as at most this many in a spot.
R.NEW_MOB_SPAWNS = 4
local RANK_CLS = { [0] = "normal", [1] = "elite", [2] = "rareelite", [3] = "worldboss", [4] = "rare" }

-- blend puts what players counted on WoW: Forever (Drops.lua, from Drop Tables) together with
-- the original game's loot table, both as { itemID, chance%, ... }: the table counts as
-- DATA_KILLS kills and the counts as the kills they are, so a mob counted often goes by what
-- drops on Forever. A mob with no table (one Forever added) goes by the counts alone. extra lists
-- the drops Forever added that have no chance in the table; the ones that were counted get one
-- and leave it. Returns the loot, what's left of extra, and each item's chance at the least it's
-- likely to be: 4 drops counted may well be luck, so they count as 2 there, and 100 as 90.
function R.blend(base, counted, kills, extra)
    local w = (base and #base > 0) and R.DATA_KILLS or 0
    local sum, order, sure = {}, {}, {}
    local function add(list, weight, counts)
        for i = 1, #(list or {}), 2 do
            local id = list[i]
            if not sum[id] then sum[id] = 0 order[#order + 1] = id end
            local s = (list[i + 1] or 0) * weight
            sum[id] = sum[id] + s
            -- s is in hundredths of a drop.
            sure[id] = (sure[id] or 0) + (counts and math.max(0, s - 10 * math.sqrt(s)) or s)
        end
    end
    add(base, w)
    add(counted, kills, true)
    local loot = {}
    local keep = {}
    for _, id in ipairs(order) do
        local c = sum[id] / (w + kills)
        if c >= 0.01 then keep[#keep + 1] = { id, c } end
    end
    table.sort(keep, function(a, b) return a[2] > b[2] or (a[2] == b[2] and a[1] < b[1]) end)
    for _, p in ipairs(keep) do loot[#loot + 1] = p[1] loot[#loot + 1] = p[2] end
    local left
    for _, id in ipairs(extra or {}) do
        if not sum[id] then left = left or {} left[#left + 1] = id end
    end
    for id, s in pairs(sure) do sure[id] = s / (w + kills) end
    return loot, left, sure
end

local mobCache, insideCache, cacheFor, dropsFor = {}, {}, nil, nil
-- dataMob reads a mob from the game database: name, levels, class, health, coin and loot, its
-- loot as counted on WoW: Forever blended in (counted: how many kills that was). With inside, it
-- reads a dungeon's mob (Dungeons.lua) instead of one out in the world.
function R.dataMob(npc, inside)
    local all = ns.data and ns.data.mobs
    local drops = ns.drops and ns.drops.mobs
    if cacheFor ~= all or dropsFor ~= drops then mobCache, insideCache, cacheFor, dropsFor = {}, {}, all, drops end
    local d
    if inside then d = ns.dungeonData and ns.dungeonData.mobs[npc] else d = all and all[npc] end
    if not d then return end
    local cache = inside and insideCache or mobCache
    local m = cache[npc]
    if m then return m end
    m = { name = d.name or d[1], min = d.min or d[2], max = d.max or d[3], rank = d.rank or d[4] or 0,
        health = d.health or d[5], minCoin = d.minCoin or d[6], maxCoin = d.maxCoin or d[7],
        coinless = d.minCoin == nil and d[6] == nil and (d.skinning or d[10]) and true or nil,
        world = d.worldDropValue or d[8] or 0, loot = d.loot or d[9] or {}, skin = d.skinning or d[10],
        extra = d.extraDrops or d[11], dps = d[12], hp = {} }
    m.min, m.max = m.min or m.max, m.max or m.min
    if not m.max then return end
    m.cls = RANK_CLS[m.rank] or "normal"
    m.new = m.minCoin == nil -- added by WoW: Forever, so not in the original game's database
    if m.health and m.health > 0 then m.hp[m.max] = m.health end
    local f = drops and drops[npc]
    if f then
        if (f[1] or 0) > 0 then
            m.counted = f[1]
            local table = #m.loot > 0 and R.DATA_KILLS or 0
            local all, sure = m.loot, nil
            m.loot, m.extra, sure = R.blend(all, f[2], f[1], m.extra)
            m.sure = {}
            for i = 1, #m.loot, 2 do m.sure[m.loot[i]] = sure[m.loot[i]] / m.loot[i + 1] end
            -- Odd world drops are in the counts too, so the table's own figure for them only
            -- counts for the table's share, or they'd be in there twice.
            m.world = m.world * table / (table + f[1])
        end
        if (f[3] or 0) > 0 then
            m.skinCounted = f[3]
            m.skin = R.blend(m.skin, f[4], f[3])
            if #m.skin == 0 then m.skin = nil elseif m.new then m.coinless = true end
        end
    end
    cache[npc] = m
    return m
end

-- skinSkill is the Skinning it takes to skin a mob of a level: 1 up to level 10, ten a level
-- to 20, then five times its level.
function R.skinSkill(level)
    level = level or 1
    if level <= 10 then return 1 end
    if level <= 20 then return (level - 10) * 10 end
    return level * 5
end

R.SKIN_SECONDS = 3 -- skinning a corpse and taking what it gives, on top of looting it

-- skins says whether you can skin a mob: you know Skinning, with the skill its level takes.
local function skins(me, m)
    for name, skill in pairs(me.profs or {}) do
        if name:find("Skinning") then
            return type(skill) ~= "number" or not m or skill >= R.skinSkill(m.max)
        end
    end
    return false
end
R.skins = skins

-- dataValue is what a kill should be worth from the database: its coin, its loot table (each
-- item's chance) and the odd world drop, plus its skins when you have the Skinning for it; at
-- your prices.
-- Also returns each item's chance a kill. A mob with no coin figure (one WoW: Forever added)
-- gets the usual coin for its level, or none when it can be skinned, as beasts carry none. Drops Forever added (m.extra) that nobody has counted yet
-- have no known chance, so they count for nothing until players loot them.
function R.dataValue(m, price, me)
    local items = {}
    local function add(list, times)
        for i = 1, #list, 2 do
            local id, chance = list[i], list[i + 1]
            if id and chance and chance > 0 then items[id] = (items[id] or 0) + chance / 100 * times end
        end
    end
    add(m.loot, 1)
    if m.skin and skins(me, m) then add(m.skin, 1) end
    local v = m.minCoin and ((m.minCoin + (m.maxCoin or m.minCoin)) / 2) or (m.coinless and 0 or C.coinGuess(m.max))
    v = v + (m.world or 0)
    for id, per in pairs(items) do v = v + per * price(id) end
    return v, items
end

-- mobInfo puts what players' addons saw of a mob together with the database, which fills in
-- what wasn't seen (its name, levels, class and health).
local function mobInfo(db, npc)
    local seen, dm = db.mobs[npc], R.dataMob(npc)
    if not dm then return seen, nil end
    if not seen or not seen.max then return dm, dm end
    return setmetatable({}, { __index = function(_, k)
        local v = seen[k]
        if v == nil or (k == "hp" and next(v) == nil) then return dm[k] end
        return v
    end }), dm
end

-- steady splits what a kill (or node) gives into what an hour really shows and what's luck.
-- One recipe worth 250g that drops once in three hours isn't 80g an hour: most hours see none.
-- So a drop you'd see less than once an hour counts for less the rarer it is, and a drop that was
-- only counted a few times counts by the least it's likely to be (sure, see blend). Each still
-- adds up to 3% of what the rest makes, as the many small ones (greens) do add up, and none
-- counts for more than all the rest together.
-- items is each drop's chance, value what a kill is worth in all, rate the kills an hour.
-- It returns the steady value, the steady chances, and the best of the luck, { id, hours } (how
-- many hours it takes to see one).
R.SEEN, R.SMALL, R.SURE = 1, 0.03, 0.75
function R.steady(items, value, rate, price, sure)
    local base, doubt, out, luck = value, {}, {}, nil
    for id, per in pairs(items) do
        out[id] = per
        local s = per > 0 and sure and sure[id] and sure[id] / per or 1
        if per > 0 and (per * rate < R.SEEN or s < R.SURE) then
            local v = per * price(id)
            if v > 0 then doubt[id], base = { v, s }, base - v end
        end
    end
    base = math.max(0, base)
    local total = base
    for id, d in pairs(doubt) do
        local v, s = d[1], d[2]
        local often = items[id] * s * rate
        local keep = math.max(math.min(v * s * math.min(1, often / R.SEEN), base), math.min(v, base * R.SMALL))
        total, out[id] = total + keep, items[id] * keep / v
        if v - keep > base * R.SMALL and (not luck or v - keep > luck.left) then
            luck = { id = id, hours = 1 / (items[id] * rate), left = v - keep }
        end
    end
    return math.min(total, value), out, luck
end

-- walkFactor: the fewer mobs spawn in a spot, the further you walk between kills. Where there
-- are plenty it's no quicker: looting and picking the next one take what they take.
function R.walkFactor(spawns)
    if not spawns or spawns <= 0 then return 1 end
    return math.max(1, math.min(2.5, math.sqrt(R.TYPICAL_SPAWNS / spawns)))
end

R.BUSY_HOURS = 3
R.SESSION = 3600 -- the list assumes you farm an hour once you get there
R.TRIP_ROWS = 20 -- the top of the list that trip times are looked up for
-- busyFactor: other players farming the same spot leave fewer mobs for you. Each one recently
-- there takes a share off what you should make: a fifth with one, half with four or more.
function R.busyFactor(n) return 1 / (1 + 0.25 * math.min(n or 0, 4)) end

-- mainDrops picks the items that make up most of a spot's value, with their price trends, and
-- says when the auction house shows the spot is over-farmed: its main drop's price falling by
-- 15% or more, or its supply up by half, in a week.
function R.mainDrops(items, price, trend)
    local list, total = {}, 0
    for id, per in pairs(items) do
        local v = per * price(id)
        if v > 0 then
            list[#list + 1] = { id = id, per = per, value = v }
            total = total + v
        end
    end
    table.sort(list, function(a, b) return a.value > b.value end)
    for i = #list, 4, -1 do list[i] = nil end
    local over
    for _, d in ipairs(list) do
        d.share = d.value / total
        if trend then d.dp, d.dn = trend(d.id) end
        if d.share >= 0.3 and ((d.dp and d.dp <= -0.15) or (d.dn and d.dn >= 0.5)) then over = over or d end
    end
    return list, over
end

-- guideSpots indexes the guide by spot, as the addon splits maps.
function R.guideSpots(guide)
    local at = {}
    for _, g in ipairs(guide or {}) do
        local g2 = ns.GRID
        local key = ns.spotKey(g.map, math.min(g2 - 1, math.floor(g.x * g2)), math.min(g2 - 1, math.floor(g.y * g2)))
        at[key] = g
    end
    return at
end

-- xpFactor corrects the original game's experience formula by what your own kills really gave
-- (without the rested bonus), once there are enough of them. 1 until then.
function R.xpFactor(db, char)
    local seen, should, kills = 0, 0, 0
    for _, r in pairs(char.kills or {}) do
        if (r.xpKills or 0) > 0 then
            local each = C.infoXP(r.plvl, (mobInfo(db, r.npc)))
            if each > 0 then
                seen, should, kills = seen + (r.xp or 0), should + each * r.xpKills, kills + r.xpKills
            end
        end
    end
    if kills < C.XP_KILLS then return 1, kills end
    return math.max(0.3, math.min(3, seen / should)), kills
end

-- Mobs whose kills cost you standing with a faction. What the game says after a kill (Track)
-- counts for any mob; these are known from the original game before you've killed one.
R.REP_LOSS = {}
for _, npc in ipairs({ 6184, 6185, 6186, 6187, 6188, 6189, 11516, 11553 }) do R.REP_LOSS[npc] = "Timbermaw Hold" end

-- repLoss says which faction a mob's death costs you standing with, and how much when seen.
function R.repLoss(db, npc)
    local seen = db.mobs[npc] and db.mobs[npc].rep
    if seen then
        for faction, n in pairs(seen) do return faction, n end
    end
    return R.REP_LOSS[npc]
end

-- spots ranks farm spots for a character. me is its stats, price values an item in copper.
function R.spots(db, char, me, price, opts)
    opts = opts or {}
    local level = me.level or 1
    -- Elites count only with the "Include elite mobs" setting (or when the caller says).
    local elites = opts.elites
    if elites == nil then elites = ns.db and ns.db.settings and ns.db.settings.elites or false end
    local drops, spots = {}, {}
    local guideAt = R.guideSpots(opts.guide or ns.GUIDE)
    local xpFactor = level < C.MAX_LEVEL and R.xpFactor(db, char) or 0

    local function spot(map, cx, cy)
        local key = ns.spotKey(map, cx, cy)
        local s = spots[key]
        if not s then
            s = { key = key, map = map, cx = cx, cy = cy, mobs = {}, you = { value = 0, farm = 0, xp = 0, xpFarm = 0 }, players = {} }
            spots[key] = s
        end
        return s
    end
    local function mobAt(s, npc)
        local m = s.mobs[npc]
        if not m then
            m = { kills = 0, simKills = 0, deaths = 0, ownKills = 0, ownCombat = 0, ownDeaths = 0 }
            s.mobs[npc] = m
        end
        return m
    end

    local now = opts.now or time()
    local trend = opts.trend or (ns.prices and ns.prices.trend)
    -- Prices don't change during one ranking, so what each item and each mob is worth is
    -- worked out once, not at every spot.
    local rawPrice, prices, dataValues = price, {}, {}
    price = function(id)
        local p = prices[id]
        if not p then p = rawPrice(id) prices[id] = p end
        return p
    end
    local function dataValue(npc, dm)
        local v = dataValues[npc]
        if not v then v = { R.dataValue(dm, price, me) } dataValues[npc] = v end
        return v[1], v[2]
    end
    eachRecord(db, char, function(r, sender)
        local value = R.valueOf(r, price)
        local d = drops[r.npc] or { kills = 0, value = 0, items = {} }
        drops[r.npc] = d
        d.kills, d.value = d.kills + r.kills, d.value + value
        for id, q in pairs(r.items or {}) do d.items[id] = (d.items[id] or 0) + q end
        local s = spot(r.map, r.cx, r.cy)
        if sender and r.active and r.active >= now - R.BUSY_HOURS * 3600 then
            s.busy = s.busy or {}
            s.busy[sender] = true
        end
        local m = mobAt(s, r.npc)
        m.kills = m.kills + r.kills
        if not sender then
            if math.abs(r.plvl - level) <= 2 then
                s.you.value, s.you.farm = s.you.value + value, s.you.farm + r.farm
                if (r.xpKills or 0) > 0 then
                    -- Records from before experience was counted have it for some of their kills.
                    s.you.xp = s.you.xp + r.xp / r.xpKills * r.kills
                    s.you.xpFarm = s.you.xpFarm + r.farm
                end
                m.ownKills, m.ownCombat = m.ownKills + r.kills, m.ownCombat + r.combat
                m.simKills, m.deaths = m.simKills + r.kills, m.deaths + (r.deaths or 0)
                m.ownDeaths = m.ownDeaths + (r.deaths or 0)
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
    -- Every spawn in the world, from the game database: mobs about your level, how many of them
    -- and how fast they come back.
    for _, n in ipairs(ns.data and ns.data.spots or {}) do
        local list, s = n[6] or {}, nil
        for i = 1, #list, 3 do
            local npc, count, respawn = list[i], list[i + 1] or 1, list[i + 2] or 300
            local dm = R.dataMob(npc)
            if dm and dm.new then count = math.min(count, R.NEW_MOB_SPAWNS) end
            if db.notMobs and db.notMobs[npc] then dm = nil end -- seen in the game: friendly, or a critter
            if dm and dm.max >= level - 12 and dm.max <= level + 5 and dm.cls ~= "worldboss" then
                local map = ns.dataMap(n[1])
                if not map then break end
                s = s or spot(map, n[2], n[3])
                s.mx, s.my = n[4], n[5]
                s.spawns = s.spawns or {}
                local sp = s.spawns[npc] or { count = 0, respawn = 0 }
                sp.respawn = (sp.respawn * sp.count + respawn * count) / (sp.count + count)
                sp.count = sp.count + count
                s.spawns[npc] = sp
                mobAt(s, npc)
            end
        end
    end

    local rows, listed = {}, {}
    local made, byKey = {}, {} -- every spot worked out, before loops and before any are left out
    for _, s in pairs(spots) do
        local mobs, totalW, items, sure = {}, 0, {}, {}
        -- How many mobs spawn there sets how far you walk between kills.
        local spawned = 0
        for _, sp in pairs(s.spawns or {}) do spawned = spawned + sp.count end
        local overhead = (opts.overhead or C.OVERHEAD) * (s.spawns and R.walkFactor(spawned) or 1)
        for npc, m in pairs(s.mobs) do
            local info, dm = mobInfo(db, npc)
            local mlvl = info and info.max
            if mlvl and (mlvl < 0 or (mlvl >= level - 12 and mlvl <= level + 5)) then
                local d = drops[npc] or { kills = 0, value = 0, items = {} }
                -- Until there's enough loot, a kill is worth what the game database says the mob
                -- drops, else what the guide says this spot's mobs drop, else the coin a mob of its
                -- level drops.
                local g = guideAt[s.key]
                local prior, priorItems, priorKills = C.coinGuess(math.max(mlvl, 1)), nil, C.PRIOR_KILLS
                if dm then
                    prior, priorItems = dataValue(npc, dm)
                    -- Kills players counted on WoW: Forever are as good as loot seen here.
                    priorKills = R.DATA_KILLS + (dm.counted or 0)
                elseif g and mlvl >= g.min - 2 and mlvl <= g.max + 2 then
                    prior, priorItems = R.guideValue(g, mlvl, price), g.drops
                end
                local valuePerKill = (d.value + prior * priorKills) / (d.kills + priorKills)
                -- Skinning the corpse takes a moment more than looting it.
                local skinning = dm and dm.skin and skins(me, dm) and R.SKIN_SECONDS or 0
                local th = C.theory(me, info, math.max(mlvl, 1), valuePerKill, overhead + skinning)
                local deathsPerKill = m.simKills >= 20 and m.deaths / m.simKills or nil
                local status, why = C.safety(me, info, mlvl, th, deathsPerKill, m.deaths, elites)
                -- What you've really done outweighs the guesswork: mobs you keep killing at
                -- about your level without dying are ones you can farm, elite or not.
                if status ~= "ok" and why ~= "a boss" and why ~= C.ELITES_OFF and m.ownKills >= 5 and m.ownDeaths == 0 then
                    if m.ownKills >= 20 then
                        status, why = "ok", nil
                    else
                        status, why = "risky", (why or "") .. ", but you've killed " .. m.ownKills
                    end
                end
                -- How much of the spot a mob is: its spawns there when they're known (an odd
                -- wanderer counts for little), else how often it was killed there.
                local sp = s.spawns and s.spawns[npc]
                local w = s.spawns and (sp and sp.count or 0.5) or math.max(m.kills, 1)
                totalW = totalW + w
                -- Each item's chance a kill of this mob, then added to the spot's by its share.
                local per = {}
                for id, q in pairs(d.items) do per[id] = q end
                local outOf = math.max(d.kills, 1)
                if priorItems and (dm or d.kills == 0) then
                    for id, chance in pairs(priorItems) do per[id] = (per[id] or 0) + chance * priorKills end
                    outOf = d.kills + priorKills
                end
                for id, q in pairs(per) do
                    per[id] = q / outOf
                    items[id] = (items[id] or 0) + w * per[id]
                    sure[id] = (sure[id] or 0) + w * per[id] * (dm and dm.sure and dm.sure[id] or 1)
                end
                mobs[#mobs + 1] = { npc = npc, info = info, name = info.name or ("mob " .. npc), th = th, perKill = valuePerKill,
                    xp = C.infoXP(level, info) * xpFactor, rep = R.repLoss(db, npc),
                    w = w, items = per, status = status, why = why, yourTTK = m.ownKills > 0 and m.ownCombat / m.ownKills or nil,
                    drops = d.kills, ownKills = m.ownKills, spawns = sp and sp.count, respawn = sp and sp.respawn,
                    fromData = dm and d.kills < R.DATA_KILLS or nil, rough = dm and dm.new and d.kills + (dm.counted or 0) < R.DATA_KILLS or nil }
            end
        end
        if #mobs > 0 then
            local value, secs, xp, status, why, cap = 0, 0, 0, "ok", nil, nil
            local safety, rep
            for _, mob in ipairs(mobs) do
                value, secs, xp = value + mob.w * mob.perKill, secs + mob.w * mob.th.cycle, xp + mob.w * mob.xp
                if mob.rep and mob.w / totalW >= 0.15 then rep = rep or mob.rep end
                -- A mob that's only an occasional wanderer there doesn't rule the spot out.
                if mob.w / totalW >= 0.15 and worse(mob.status, status) then status, why = mob.status, mob.why end
                -- You can't kill them faster than they come back.
                if mob.spawns then cap = (cap or 0) + mob.spawns * 3600 / math.max(R.MIN_RESPAWN, mob.respawn) end
            end
            -- Is there enough here to farm? A mob or two that happen to stand there isn't a farm,
            -- unless players have really farmed it. Where the database doesn't know the spot
            -- and nobody has killed anything there, it's only been seen in passing.
            safety = status -- how dangerous it is, before asking whether there's enough to farm
            local farmed = 0
            for _, m in pairs(s.mobs) do farmed = farmed + (m.kills or 0) end
            if farmed < R.PROVEN_KILLS then
                if s.spawns and spawned < R.MIN_SPAWNS then
                    local n = math.max(1, math.floor(spawned + 0.5))
                    status, why = "no", (n == 1 and "only one mob spawns here" or ("only %d mobs spawn here"):format(n)) .. ", not enough to farm"
                elseif not s.spawns and farmed == 0 and status == "ok" then
                    status, why = "risky", "only seen in passing: nobody has farmed here yet"
                end
            end
            table.sort(mobs, function(a, b) return a.w > b.w end)
            local busy = 0
            for _ in pairs(s.busy or {}) do busy = busy + 1 end
            for id, q in pairs(items) do items[id], sure[id] = q / totalW, sure[id] / totalW end
            local cycle = secs / totalW
            local kph = 3600 / cycle
            local capped = cap and kph > cap
            if capped then kph = cap end
            local worth, steady, luck = R.steady(items, value / totalW, kph, price, sure)
            local main, over = R.mainDrops(steady, price, trend)
            local perKill = worth * R.busyFactor(busy)
            local xpKill = xp / totalW * R.busyFactor(busy)
            local row = { key = s.key, map = s.map, cx = s.cx, cy = s.cy, mobs = mobs, status = status, why = why, safety = safety,
                theory = kph * perKill, busy = busy, main = main, over = over, items = items, luck = luck,
                -- For loops: the seconds of an hour it takes to kill all that spawns here in
                -- that hour, and what that makes. A spot nobody has counted fills the hour.
                cell = { key = s.key, time = cap and cap * cycle or 3600, gold = (cap or kph) * perKill,
                    xp = (cap or kph) * xpKill },
                xpTheory = kph * xpKill, rep = rep,
                up = s.spawns and spawned or nil,
                guide = guideAt[s.key], kph = kph, cap = cap, capped = capped, spawns = s.spawns and spawned or nil,
                walk = overhead, mx = s.mx, my = s.my }
            if s.you.farm >= 120 then row.you, row.youTime = s.you.value / s.you.farm * 3600, s.you.farm end
            if s.you.xpFarm >= 120 then row.youXp, row.youXpTime = s.you.xp / s.you.xpFarm * 3600, s.you.xpFarm end
            local list, playersTime = {}, 0
            for _, p in pairs(s.players) do
                if p.farm >= 300 then
                    list[#list + 1] = p.value / p.farm * 3600
                    playersTime = playersTime + p.farm
                end
            end
            row.playersN, row.playersTime = #list, playersTime
            row.players = C.median(list)
            -- A spot players discovered: farmed by other FarmForever players, not from a guide.
            row.found = #list > 0 and not row.guide or nil
            made[#made + 1], byKey[s.key] = row, row
            listed[s.key] = true
        end
    end
    -- Loops: where the mobs come back too slowly to keep you busy, you'd move on to the spots
    -- around it, so the hour is filled with the best of those too (see Calc's loop). A spot
    -- joins only when it's no more dangerous for you than the one you started in.
    C.loops(made, byKey, { reach = R.REACH, slack = R.SLACK, speed = opts.speed or C.speed(), side = opts.side,
        join = function(a, n) return n.safety ~= "no" and C.ORDER[n.safety] <= C.ORDER[a.safety] end })
    for _, row in ipairs(made) do
        row.expected = C.estimate(row.theory, row.players, row.playersTime, row.you, row.youTime)
        if level < C.MAX_LEVEL then row.xp = C.estimate(row.xpTheory, nil, nil, row.youXp, row.youXpTime) end
        if row.status ~= "no" or opts.showUnsafe then rows[#rows + 1] = row end
    end
    -- Popular spots from guides that nobody using the addon has seen yet: worked out the same way,
    -- from the guide's mobs and drops.
    for key, g in pairs(guideAt) do
        if not listed[key] and g.max >= level - 12 and g.min <= level + 5 then
            local mlvl = math.max(1, math.min(g.max, math.max(g.min, level)))
            local info = { name = g.mobs, min = g.min, max = g.max, cls = g.cls or "normal", hp = {} }
            local perKill = R.guideValue(g, mlvl, price)
            local th = C.theory(me, info, mlvl, perKill, opts.overhead)
            local status, why = C.safety(me, info, mlvl, th, nil, nil, elites)
            -- A skinning farm is no farm without Skinning (when the game said what you know).
            if g.needs and me.profs and not me.profs[g.needs] and status ~= "no" then status, why = "no", "needs " .. g.needs end
            local map, cx, cy = key:match("^(%d+):(%d+):(%d+)$")
            local worth, steady, luck = R.steady(g.drops or {}, perKill, th.kph, price)
            local main, over = R.mainDrops(steady, price, trend)
            local row = { key = key, map = tonumber(map), cx = tonumber(cx), cy = tonumber(cy), status = status, why = why,
                theory = th.kph * worth, luck = luck, guide = g, guideOnly = true, playersN = 0, playersTime = 0, busy = 0, main = main, over = over,
                mobs = { { npc = 0, info = info, name = g.mobs, th = th, perKill = perKill, w = 1, status = status, why = why,
                    drops = 0, ownKills = 0 } } }
            row.expected = C.estimate(row.theory)
            if level < C.MAX_LEVEL then row.xp = th.kph * C.infoXP(level, info) * xpFactor end
            if status ~= "no" or opts.showUnsafe then rows[#rows + 1] = row end
        end
    end
    -- Gold and experience together: how close a spot comes to the best gold and to the best
    -- experience of the places you can farm, half each, out of 100.
    if level < C.MAX_LEVEL then
        local gold, xp = 0, 0
        for _, row in ipairs(rows) do
            if row.status ~= "no" then gold, xp = math.max(gold, row.expected or 0), math.max(xp, row.xp or 0) end
        end
        for _, row in ipairs(rows) do
            row.both = (gold > 0 and math.min(1, (row.expected or 0) / gold) or 0) * 50
                + (xp > 0 and math.min(1, (row.xp or 0) / xp) or 0) * 50
        end
    end
    -- The trip there, by Polestar's travel planner when it's installed, takes its share of an
    -- hour's farming: that's what the list is ranked by unless you pick a column.
    -- A trip only ever lowers a spot, so trips are looked up best estimate first, and only until
    -- TRIP_ROWS spots are worth more than the next one's estimate: nothing further down can
    -- reach the top of the list then.
    local trip = opts.trip or (ns.route and ns.route.trip)
    for _, row in ipairs(rows) do
        local x, y = (row.cx + 0.5) / ns.GRID, (row.cy + 0.5) / ns.GRID
        if row.guide then x, y = row.guide.x, row.guide.y elseif row.mx then x, y = row.mx, row.my end
        row.x, row.y = x, y
        row.worth = row.expected
    end
    if trip then
        local byEstimate = {}
        for i, row in ipairs(rows) do byEstimate[i] = row end
        table.sort(byEstimate, function(a, b) return (a.expected or 0) > (b.expected or 0) end)
        local top = {} -- the best worths so far, best first, at most TRIP_ROWS
        for i, row in ipairs(byEstimate) do
            if i > R.TRIP_ROWS * 3 or (#top >= R.TRIP_ROWS and top[R.TRIP_ROWS] >= (row.expected or 0)) then break end
            row.trip = trip(row.map, row.x, row.y)
            row.worth = row.expected and (row.trip and row.expected * R.SESSION / (R.SESSION + row.trip) or row.expected)
            top[#top + 1] = row.worth or 0
            table.sort(top, function(a, b) return a > b end)
            top[R.TRIP_ROWS + 1] = nil
        end
    end
    local by = opts.sort or "worth"
    table.sort(rows, function(a, b)
        if (a[by] ~= nil) ~= (b[by] ~= nil) then return a[by] ~= nil end
        if a[by] and a[by] ~= b[by] then return a[by] > b[by] end
        return a.key < b.key
    end)
    return rows
end

-- Dungeons -------------------------------------------------------------------------------------

R.RUN_LOOT = 8          -- seconds to loot a dungeon mob and get to the next: they stand close together
R.RUN_RESET = 90        -- seconds a run takes on top: walking out, resetting the dungeon, walking in
R.RUNS_PER_HOUR = 5     -- the game lets you into this many new dungeons an hour
R.BOSS_TTK = 4          -- a boss may take this many times as long to kill as a farmed mob may
R.WHOLE_RUN = 0.97      -- being able to kill this much of a dungeon is as good as all of it
-- Dungeons inside one side's capital, which the other side can't farm.
R.CITY_DUNGEON = { [34] = { "Alliance", "Stormwind" }, [389] = { "Horde", "Orgrimmar" } }
R.ADD_LEVELS = 20      -- mobs this far below the level to get in are summoned adds
R.HALF_RUN = 0.5        -- and with less than this, what you can't kill is in the way

-- soloMob judges one of a dungeon's mobs for you alone. They come several at a time (pull), and
-- you kill them one after the other while the rest go on hitting you.
local function soloMob(me, dm, pull, count, value, skinning)
    local info = dm
    if dm.cls == "worldboss" then info = setmetatable({ cls = "rareelite" }, { __index = dm }) end
    local th = C.theory(me, info, dm.max, value, 0)
    local alone = th.share > 0.25 and th.share * 25 or 0 -- the rest theory allows for after one mob
    local share = th.share * pull * (pull + 1) / 2
    local secs = th.ttk + R.RUN_LOOT + skinning + (th.rest - alone) + (share > 0.25 and share * 25 / pull or 0)
    local judged = { share = share, ttk = count < 1.5 and dm.cls ~= "normal" and th.ttk / R.BOSS_TTK or th.ttk }
    local status, why = C.safety(me, info, dm.max, judged, nil, nil, true)
    if why == "you'd lose most of your health each kill" then why = "you'd lose most of your health each pull" end
    return status, why, secs, share, th.ttk
end

-- soloFarm works out a dungeon (one of Dungeons.lua's) as a farm for you alone: what a run of
-- all you can kill in it makes and takes, and whether you can.
function R.soloFarm(d, me, price, trend)
    local iid, name, wing, enter, list = d[1], d[2], d[3], d[4], d[5]
    local row = { key = iid .. ":" .. wing, iid = iid, name = wing ~= "" and (name .. ": " .. wing) or name, wing = wing,
        enter = enter, farm = true, mobs = {}, runs = 0, playersN = 0, solo = 0 }
    local total, able, risky, value, secs = 0, 0, 0, 0, R.RUN_RESET
    local items, sure, cant, warn = {}, {}, {}, {}
    for i = 1, #list, 3 do
        local npc, n, pull = list[i], list[i + 1], list[i + 2]
        local dm = R.dataMob(npc, true)
        if dm then
            local v, per = R.dataValue(dm, price, me)
            local skinning = dm.skin and R.skins(me, dm) and R.SKIN_SECONDS or 0
            local status, why, each, share, ttk = soloMob(me, dm, pull, n, v, skinning)
            total = total + n
            -- Adds far below the dungeon (Scholomance's level 1 Frail Skeletons, raised by its
            -- necromancers) don't set its level.
            if dm.max >= (enter or 0) - R.ADD_LEVELS then
                row.minLevel, row.maxLevel = math.min(row.minLevel or 99, dm.min), math.max(row.maxLevel or 0, dm.max)
            end
            if status == "no" then
                cant[why] = (cant[why] or 0) + n
            else
                able, value, secs = able + n, value + n * v, secs + n * each
                if status == "risky" then risky = risky + n warn[why] = (warn[why] or 0) + n end
                for id, q in pairs(per) do
                    items[id] = (items[id] or 0) + n * q
                    sure[id] = (sure[id] or 0) + n * q * (dm.sure and dm.sure[id] or 1)
                end
            end
            row.mobs[#row.mobs + 1] = { npc = npc, name = dm.name, info = dm, count = n, pull = pull, status = status, why = why,
                perKill = v, share = share, ttk = ttk }
        end
    end
    if total == 0 then return end
    local function most(t)
        local best
        for why, n in pairs(t) do
            if not best or n > t[best] or (n == t[best] and why < best) then best = why end
        end
        return best
    end
    row.total, row.able = total, able
    row.status = "ok"
    local city, side = R.CITY_DUNGEON[iid], ns.call(UnitFactionGroup, "player")
    if city and side and side ~= "Neutral" and side ~= city[1] then
        row.status, row.why = "no", "it's inside " .. city[2]
    elseif (me.level or 1) < enter then
        row.status, row.why = "no", ("level %d to get in"):format(enter)
    elseif able / total < R.HALF_RUN then
        row.status, row.why = "no", most(cant)
    elseif able / total < R.WHOLE_RUN then
        row.status, row.why = "risky", ("%d of its %d mobs are too much for you: %s"):format(total - able + 0.5, total + 0.5, most(cant))
    elseif risky / total > 0.2 then
        row.status, row.why = "risky", most(warn)
    end
    if able > 0 then
        row.capped = 3600 / secs > R.RUNS_PER_HOUR or nil
        local runs = math.min(3600 / secs, R.RUNS_PER_HOUR)
        value, items, row.luck = R.steady(items, value, runs, price, sure)
        row.perRun, row.minutes = value, secs / 60
        row.theory = value * runs
        row.expected = row.theory
        row.main = R.mainDrops(items, price, trend)
    end
    return row
end

-- dungeons ranks dungeons by gold an hour. Every dungeon is judged as a farm for you alone
-- (solo, from Dungeons.lua), and moves from what it should make to what you and players like you
-- made there alone. Runs in a group are listed apart, as what they make says nothing about
-- farming alone. Dungeons you can't do alone are left out unless asked for (opts.showUnsafe).
function R.dungeons(db, char, me, price, opts)
    opts = opts or {}
    local rawPrice, prices = price, {}
    price = function(id)
        local p = prices[id]
        if not p then p = rawPrice(id) prices[id] = p end
        return p
    end
    local trend = opts.trend or (ns.prices and ns.prices.trend)
    local level = me.level or 1
    local farms, wings = {}, {}
    for _, d in ipairs(ns.dungeonData and ns.dungeonData.dungeons or {}) do
        local row = R.soloFarm(d, me, price, trend)
        if row then
            farms[#farms + 1] = row
            wings[row.iid] = (wings[row.iid] or 0) + 1
            -- A run says which dungeon it was, not which wing, so the wings go without.
            if wings[row.iid] == 1 and row.wing == "" then farms[row.iid .. "solo"] = row end
        end
    end
    local list = {}
    local function entry(a)
        local solo = a.size == 1
        local key = a.iid .. (solo and "solo" or "group")
        local e = list[key]
        if not e then
            e = { key = key, iid = a.iid, name = a.name, solo = solo, you = { value = 0, sec = 0, runs = 0 }, players = {}, levels = {} }
            list[key] = e
        end
        if a.name and a.name ~= "" then e.name = a.name end
        return e
    end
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
                local p = e.players[sender] or { value = 0, sec = 0, runs = 0 }
                e.players[sender] = p
                p.value, p.sec, p.runs = p.value + R.valueOf(a, price), p.sec + a.sec, p.runs + a.runs
            end
        end
    end
    local rows = {}
    for _, e in pairs(list) do
        local farm = farms[e.key]
        local row = farm or { key = e.key, iid = e.iid, name = e.name or ("Dungeon " .. e.iid), group = not e.solo or nil }
        row.runs = e.you.runs
        if e.you.sec > 0 then row.you = e.you.value / e.you.sec * 3600 end
        local gph, mins, perRun, playersTime, theirs = {}, {}, {}, 0, 0
        for _, p in pairs(e.players) do
            gph[#gph + 1] = p.value / p.sec * 3600
            perRun[#perRun + 1] = p.value / p.runs
            mins[#mins + 1] = p.sec / p.runs / 60
            playersTime, theirs = playersTime + p.sec, theirs + p.runs
        end
        row.playersN, row.players, row.playerMinutes = #gph, C.median(gph), C.median(mins)
        row.solo = e.solo and e.you.runs + theirs or 0
        -- What one run makes and takes: yours, else the middle of players like you, else as worked out.
        if e.you.runs > 0 then
            row.perRun, row.minutes = e.you.value / e.you.runs, e.you.sec / e.you.runs / 60
        elseif #gph > 0 then
            row.perRun, row.minutes = C.median(perRun), row.playerMinutes
        end
        if farm then
            row.expected = C.estimate(row.theory, row.players, playersTime, row.you, e.you.sec)
            -- Done alone by you, or a few times by players like you: it can be done.
            if row.status ~= "ok" and (e.you.runs >= 2 or theirs >= 5) then row.status, row.why = "ok", nil
            elseif row.status == "no" and row.solo > 0 then
                row.status, row.why = "risky", (row.why or "") .. ", but it's been done alone"
            end
        else
            row.expected = row.you or row.players
            table.sort(e.levels)
            row.ranLow, row.ranHigh = e.levels[1], e.levels[#e.levels]
            if row.expected then rows[#rows + 1] = row end
        end
    end
    for _, row in ipairs(farms) do
        if row.status ~= "no" or opts.showUnsafe then rows[#rows + 1] = row end
    end
    table.sort(rows, function(a, b)
        local x, y = a.expected or 0, b.expected or 0
        if x ~= y then return x > y end
        return a.key < b.key
    end)
    return rows
end
