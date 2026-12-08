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

C.OVERHEAD = 12      -- seconds per kill spent looting and walking to the next mob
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

-- coinGuess is the coin an ordinary mob of a level drops on average, in copper.
function C.coinGuess(level) return math.floor(0.15 * level * level + 2 * level) end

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
    local taken = C.mobDPS(mlvl, info and info.cls) * (1 - mitigation) * ttk * (1 + 0.08 * math.max(0, mlvl - plvl))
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
