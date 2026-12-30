-- Calc: the arithmetic behind the advice. Nothing here calls the game, so it can be tested
-- outside it. The tables are rough typical values for mobs and characters of each level;
-- whatever the addon measures itself, or hears from other players, replaces them.

local _, ns = ...
local C = {}
ns.calc = C

-- interp reads a value for x off a table of {x, y} points, continuing the last slope beyond it.
local function interp(t, x)
    if x <= t[1][1] then return t[1][2] end
    for i = 2, #t do
        if x <= t[i][1] then
            local a, b = t[i - 1], t[i]
            return a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1])
        end
    end
    local a, b = t[#t - 1], t[#t]
    return b[2] + (b[2] - a[2]) * (x - b[1]) / (b[1] - a[1])
end
C.interp = interp

-- Health of an ordinary mob at each level.
local MOB_HP = { { 1, 42 }, { 5, 110 }, { 10, 200 }, { 15, 380 }, { 20, 600 }, { 25, 850 }, { 30, 1200 },
    { 35, 1500 }, { 40, 1900 }, { 45, 2300 }, { 50, 2800 }, { 55, 3300 }, { 60, 4000 } }
-- Damage per second an ordinary mob deals before armor.
local MOB_DPS = { { 1, 2 }, { 10, 8 }, { 20, 16 }, { 30, 27 }, { 40, 38 }, { 50, 50 }, { 60, 62 } }
-- Damage per second a spell caster deals with no spell power from gear.
local CASTER_DPS = { { 1, 5 }, { 10, 14 }, { 20, 35 }, { 30, 65 }, { 40, 100 }, { 50, 140 }, { 60, 185 } }

local HP_TIMES = { normal = 1, rare = 1.5, elite = 3, rareelite = 4.5 }
local DPS_TIMES = { normal = 1, rare = 1.3, elite = 2, rareelite = 2.5 }
local CASTERS = { MAGE = true, PRIEST = true, WARLOCK = true, DRUID = true, SHAMAN = true, PALADIN = true }

C.OVERHEAD = 15      -- seconds per kill spent looting and walking to the next mob, as measured over 1,600 kills
C.MAX_TTK = 60       -- slower than this isn't farming
C.PRIOR_KILLS = 5    -- how much the coin guess counts until real loot is known

-- mobHP is a mob's health at a level: as seen when targeting it, else scaled from another
-- level it was seen at, else the typical value.
function C.mobHP(info, level)
    local seen = info and info.hp
    if seen then
        if seen[level] then return seen[level] end
        local best
        for l in pairs(seen) do
            if not best or math.abs(l - level) < math.abs(best - level) then best = l end
        end
        if best then return seen[best] * interp(MOB_HP, level) / interp(MOB_HP, best) end
    end
    return interp(MOB_HP, level) * (HP_TIMES[info and info.cls or "normal"] or 1)
end

-- typicalHP is the health of an ordinary mob of a level, before anything was seen.
function C.typicalHP(level) return interp(MOB_HP, level) end

-- statsAt imagines this character at another level, geared as well for that level as it is
-- now for its own: weapon damage, spell power, health and armor grow (or shrink) like a mob's
-- health does between the two levels, so a mob of each level takes as long to kill.
function C.statsAt(s, level)
    if not s.level or level == s.level then return s end
    local t = {}
    for k, v in pairs(s) do t[k] = v end
    local f = interp(MOB_HP, level) / interp(MOB_HP, s.level)
    for _, k in ipairs({ "mhAvg", "ohAvg", "rAvg", "spellPower", "hp", "armor" }) do
        if t[k] then t[k] = t[k] * f end
    end
    if t.ilvl then t.ilvl = math.max(1, math.floor(t.ilvl * level / s.level + 0.5)) end
    t.level, t.imagined, t.realLevel = level, true, s.level
    return t
end

function C.mobDPS(level, cls) return interp(MOB_DPS, level) * (DPS_TIMES[cls or "normal"] or 1) end

-- coinGuess is the coin an ordinary mob of a level drops on average, in copper: about what the
-- game database's mobs of each level give, and what Forever's own mobs were seen to.
function C.coinGuess(level) return math.floor(0.115 * level * level + 0.5) end

-- theoryDPS is the damage per second a character with these stats should deal while farming,
-- and how (melee, ranged or spells). Stats are read from the character sheet out of combat.
function C.theoryDPS(s)
    local level = s.level or 1
    local melee = 0
    if s.mhAvg and s.mhSpeed and s.mhSpeed > 0 then melee = s.mhAvg / s.mhSpeed end
    if s.ohAvg and s.ohSpeed and s.ohSpeed > 0 then melee = melee + s.ohAvg / s.ohSpeed end
    melee = melee * (1 + (s.crit or 0) / 100) * 1.3 -- abilities on top of plain attacks
    local ranged = 0
    if s.rAvg and s.rSpeed and s.rSpeed > 0 then ranged = s.rAvg / s.rSpeed * (1 + (s.rcrit or 0) / 100) * 1.4 end
    local spell = (interp(CASTER_DPS, level) + 0.35 * (s.spellPower or 0)) * (1 + (s.spellCrit or 0) / 200)
    local dps, how
    if s.class == "HUNTER" then
        dps, how = math.max(ranged, melee) * 1.3, "ranged and pet"
    elseif s.class == "MAGE" or s.class == "PRIEST" then
        dps, how = spell, "spells"
    elseif s.class == "WARLOCK" then
        dps, how = spell * 1.25, "spells and pet"
    elseif CASTERS[s.class] and spell * 0.8 > melee then
        dps, how = spell * 0.8, "spells"
    else
        dps, how = melee, "melee"
    end
    if dps < 1 then dps, how = interp(CASTER_DPS, level), "a typical character" end
    -- Corrected by how fast you and players like you really kill (Learn.lua).
    return dps * (s.speed or 1), how
end

-- levelPenalty: mobs above your level dodge, resist and are missed more often.
function C.levelPenalty(plvl, mlvl)
    local d = mlvl - plvl
    if d <= 0 then return 1 end
    return math.max(0.4, 1 - 0.06 * d)
end

-- theory works out how farming a mob should go for this character:
--   ttk: seconds to kill one; share: part of your health lost per kill; rest: seconds resting
--   per kill; cycle: seconds per kill in all; kph: kills per hour; gph: copper per hour.
function C.theory(s, info, mlvl, valuePerKill, overhead)
    local plvl = s.level or mlvl
    local dps = C.theoryDPS(s) * C.levelPenalty(plvl, mlvl)
    local ttk = C.mobHP(info, mlvl) / dps
    local armor = s.armor or 0
    local mitigation = armor / (armor + 400 + 85 * mlvl)
    -- A dungeon mob's own damage is known (Dungeons.lua); the rest go by their level and kind.
    local taken = (info and info.dps or C.mobDPS(mlvl, info and info.cls)) * (1 - mitigation) * ttk * (1 + 0.08 * math.max(0, mlvl - plvl))
    local hp = s.hp or interp(MOB_HP, plvl)
    local share = taken / hp
    local rest = share > 0.25 and share * 25 or 0 -- eating back up takes about 25 seconds from empty
    if CASTERS[s.class] or s.class == "HUNTER" then rest = rest + ttk * 0.35 end -- drinking
    local cycle = ttk + (overhead or C.OVERHEAD) + rest
    local kph = 3600 / cycle
    return { dps = dps, ttk = ttk, taken = taken, share = share, rest = rest, cycle = cycle, kph = kph,
        gph = kph * (valuePerKill or 0) }
end

local ORDER = { ok = 1, risky = 2, no = 3 }
C.ORDER = ORDER

-- safety says whether this character can farm a mob: "ok", "risky" or "no", and why.
-- deathsPerKill comes from you and players like you who farmed it, when there is enough of it;
-- deaths is how many deaths that is. One or two deaths can be bad luck (a pull gone wrong, a
-- wandering elite), so it takes 2 to make a spot risky and 3 to rule it out.
--
-- Elites are left out altogether unless `elites` is set (the "Include elite mobs" setting).
-- With it, an elite is judged by the same numbers as any mob (it has about 3 times the health
-- and hits twice as hard), and is risky at best until you're 3 levels above it.
C.DEATHS_RISKY, C.DEATHS_NO = 2, 3
C.ELITES_OFF = "elite (elites are off in Settings)"
function C.safety(s, info, mlvl, th, deathsPerKill, deaths, elites)
    if deathsPerKill and (deaths or math.huge) < C.DEATHS_RISKY then deathsPerKill = nil end
    if deathsPerKill and deathsPerKill > 0.05 and (deaths or math.huge) < C.DEATHS_NO then
        deathsPerKill = math.min(deathsPerKill, 0.05) -- enough to be risky, not to rule it out
    end
    local plvl = s.level or mlvl
    local cls = info and info.cls or "normal"
    if cls == "worldboss" or mlvl < 0 then return "no", "a boss" end
    if mlvl - plvl >= 3 then return "no", "too high level" end
    local elite = cls == "elite" or cls == "rareelite"
    if elite and not elites then return "no", C.ELITES_OFF end
    if th.share >= 1 then return "no", "would likely kill you" end
    if th.ttk > C.MAX_TTK then return "no", "takes too long to kill" end
    if deathsPerKill and deathsPerKill > 0.05 then return "no", "players like you die there" end
    if th.share > 0.6 then return "risky", "you'd lose most of your health each kill" end
    if elite and plvl < mlvl + 3 then return "risky", "elite" end
    if mlvl - plvl == 2 then return "risky", "2 levels above you" end
    if deathsPerKill and deathsPerKill > 0.02 then return "risky", "players like you sometimes die there" end
    return "ok"
end

-- similar says whether another player's numbers apply to you: within 3 levels, and with
-- gear of about the same item level when both are known.
function C.similar(me, r)
    if not me.level or not r.plvl or math.abs(r.plvl - me.level) > 3 then return false end
    if me.ilvl and r.ilvl and r.ilvl > 0 then
        return math.abs(r.ilvl - me.ilvl) <= math.max(5, 0.15 * me.ilvl)
    end
    return true
end

-- estimate blends what a spot should make with what people actually made there, by how much
-- farming each figure comes from. The should-make figure counts as half an hour of farming;
-- players like you count for their time there (at most 4 hours); your own time counts double,
-- since it's you. So the estimate starts from your stats and moves towards real results.
C.THEORY_WEIGHT = 1800
function C.estimate(theory, players, playersTime, you, youTime)
    local sum, w = 0, 0
    if theory then sum, w = sum + theory * C.THEORY_WEIGHT, w + C.THEORY_WEIGHT end
    if players and playersTime and playersTime > 0 then
        local pw = math.min(playersTime, 4 * 3600)
        sum, w = sum + players * pw, w + pw
    end
    if you and youTime and youTime > 0 then sum, w = sum + you * youTime * 2, w + youTime * 2 end
    if w == 0 then return nil end
    return sum / w
end

-- loop works out what an hour makes when a spot can't keep you busy on its own, because its
-- mobs or nodes come back too slowly, and you take in the spots around it too.
--
-- Each spot is { key, time, gold }: the seconds of an hour it takes to kill or gather all it
-- gives in that hour, and the gold that makes. The hour goes to the spot itself first, then to
-- the others, best gold a second first, until it's full. It returns the gold, the spots used
-- ({ key, share }), and the seconds of the hour that got filled.
function C.loop(anchor, others)
    local left, gold, used = 3600, 0, {}
    local function take(c)
        if left <= 0 or not c.time or c.time <= 0 or not c.gold or c.gold <= 0 then return end
        local share = math.min(1, left / c.time)
        gold, left = gold + c.gold * share, left - c.time * share
        used[#used + 1] = { key = c.key, share = share, gold = c.gold * share }
    end
    take(anchor)
    table.sort(others, function(a, b)
        local ra, rb = a.gold / a.time, b.gold / b.time
        if ra ~= rb then return ra > rb end
        return tostring(a.key) < tostring(b.key)
    end)
    for _, c in ipairs(others) do
        if left <= 1 then break end
        take(c)
    end
    return gold, used, 3600 - left
end

C.WALK = 7            -- yards a second on foot
C.TERRAIN = 1.4       -- how much longer the way is than a straight line
C.ZONE_YARDS = 4500   -- a zone's width, when the game won't say
C.LOOP_GAIN = 1.05    -- a loop has to beat staying put by this much to be worth showing

-- mapYards is how big a zone is, in yards across and down.
function C.mapYards(map)
    local w, h
    if C_Map and C_Map.GetMapWorldSize then w, h = ns.call(C_Map.GetMapWorldSize, map) end
    if type(w) ~= "number" or w < 500 or w > 30000 then w = C.ZONE_YARDS end
    if type(h) ~= "number" or h < 300 or h > 30000 then h = w * 2 / 3 end
    return w, h
end

-- speed is how fast you get from spot to spot: as fast as you've been seen riding (Track
-- keeps that), or on foot until then.
function C.speed()
    return ns.char and ns.char.rideSpeed or C.WALK
end

-- loops turns spots that can't fill an hour on their own into loops with the spots around
-- them. rows are the spots (each with .cell, .theory, .cap, .up, .status), byKey finds them,
-- and o says how: reach (how many spots away to look), slack (how much of a spot's width
-- between two spots costs nothing, because what's in them runs together), speed, and
-- join(anchor, other), which says whether a spot may join.
--
-- The best spots go first, a loop is listed at the best spot in it, and a spot belongs to
-- one loop only, so two rows never count the same mobs or nodes. A looped row gets .loop (the spots used), .alone (what it makes on its
-- own) and the loop's gold as .theory; the spots it took in get .partOf.
function C.loops(rows, byKey, o)
    local order = {}
    for i, r in ipairs(rows) do order[i] = r end
    table.sort(order, function(a, b)
        if a.theory ~= b.theory then return a.theory > b.theory end
        return a.key < b.key
    end)
    local claimed = {}
    for _, row in ipairs(order) do
        if not claimed[row.key] and row.cap and row.status ~= "no" and row.cell.time < 3600 then
            local w, h = C.mapYards(row.map)
            if o.side then w, h = o.side * ns.GRID, o.side * ns.GRID end
            local side = math.sqrt(w * h) / ns.GRID
            local ax, ay = row.mx or row.x or (row.cx + 0.5) / ns.GRID, row.my or row.y or (row.cy + 0.5) / ns.GRID
            local others = {}
            for dx = -o.reach, o.reach do
                for dy = -o.reach, o.reach do
                    local n = (dx ~= 0 or dy ~= 0) and byKey[ns.spotKey(row.map, row.cx + dx, row.cy + dy)]
                    -- Only spots no better than this one: a loop is listed at its best spot.
                    if n and not claimed[n.key] and n.theory <= row.theory and o.join(row, n) then
                        local bx, by = n.mx or n.x or (n.cx + 0.5) / ns.GRID, n.my or n.y or (n.cy + 0.5) / ns.GRID
                        local yards = math.sqrt(((ax - bx) * w) ^ 2 + ((ay - by) * h) ^ 2)
                        -- Each time round costs the trip there; you go round as often as
                        -- things come back.
                        local laps = (n.cap and n.up and n.up > 0) and n.cap / n.up or 0
                        local hop = math.max(0, yards - side * o.slack) * C.TERRAIN / o.speed
                        others[#others + 1] = { key = n.key, time = n.cell.time + laps * hop, gold = n.cell.gold }
                    end
                end
            end
            local gold, used = C.loop(row.cell, others)
            if #used > 1 and gold > row.theory * C.LOOP_GAIN then
                row.alone, row.theory, row.loop = row.theory, gold, used
                if row.cell.xp then
                    row.xpTheory = 0
                    for _, u in ipairs(used) do row.xpTheory = row.xpTheory + (byKey[u.key].cell.xp or 0) * u.share end
                end
                claimed[row.key] = row.key
                for i = 2, #used do
                    if used[i].share >= 0.5 then claimed[used[i].key] = row.key end
                end
            end
        end
    end
    for key, anchor in pairs(claimed) do
        if key ~= anchor then byKey[key].partOf = anchor end
    end
end

-- Experience --------------------------------------------------------------------------------
-- How far below you a mob can be before it's worth less and less, by your level.
local ZERO_DIFF = { { 7, 5 }, { 9, 6 }, { 11, 7 }, { 15, 8 }, { 19, 9 }, { 29, 11 }, { 39, 12 }, { 44, 13 }, { 49, 14 }, { 54, 15 }, { 59, 16 } }
C.MAX_LEVEL = 60       -- nothing gives experience from here on
C.XP_KILLS = 20        -- kills with their experience seen before the formula is corrected by them

-- greyLevel is the highest mob level that gives nothing at your level.
function C.greyLevel(plvl)
    if plvl <= 5 then return 0 end
    if plvl <= 39 then return plvl - 5 - math.floor(plvl / 10) end
    if plvl <= 59 then return plvl - 1 - math.floor(plvl / 5) end
    return plvl - 9
end

-- mobXP is the experience a mob gives you alone, by the original game's formula and without
-- the rested bonus.
function C.mobXP(plvl, mlvl, cls)
    if not plvl or not mlvl or mlvl < 1 or plvl >= C.MAX_LEVEL or mlvl <= C.greyLevel(plvl) then return 0 end
    local xp = plvl * 5 + 45
    if mlvl >= plvl then
        xp = xp * (1 + 0.05 * math.min(mlvl - plvl, 4))
    else
        local zero = 17
        for i = #ZERO_DIFF, 1, -1 do
            if plvl <= ZERO_DIFF[i][1] then zero = ZERO_DIFF[i][2] end
        end
        xp = xp * math.max(0, 1 - (plvl - mlvl) / zero)
    end
    if cls == "elite" or cls == "rareelite" then xp = xp * 2 end
    return xp
end

-- infoXP is mobXP for a mob whose level varies: the middle of what its levels give.
function C.infoXP(plvl, info)
    local low, high = info and (info.min or info.max), info and (info.max or info.min)
    if not low or not high or low < 1 then return 0 end
    local sum, n = 0, 0
    for l = low, math.min(high, low + 10) do sum, n = sum + C.mobXP(plvl, l, info.cls), n + 1 end
    return n > 0 and sum / n or 0
end

-- xpText writes experience an hour: "54.3k", "980".
function C.xpText(xp)
    if xp >= 1000 then return ("%.1fk"):format(xp / 1000) end
    return ("%d"):format(xp + 0.5)
end

function C.median(list)
    if #list == 0 then return nil end
    table.sort(list)
    local m = math.floor((#list + 1) / 2)
    if #list % 2 == 1 then return list[m] end
    return (list[m] + list[m + 1]) / 2
end

-- money writes copper as gold, silver and copper, shortened: "12g 30s", "45s", "8c".
function C.money(copper)
    copper = math.floor((copper or 0) + 0.5)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g >= 100 then return g .. "g" end
    if g > 0 then return s > 0 and (g .. "g " .. s .. "s") or (g .. "g") end
    if s > 0 then return s .. "s" end
    return c .. "c"
end
