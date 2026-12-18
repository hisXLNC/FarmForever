-- Learn: corrects how fast FarmForever thinks you kill, from real fights.
--
-- The kill speed worked out from your stats is a rough formula. Every fight you have measures
-- how far off it is for you: theory says a mob should take 14 seconds, you take 17, so you kill
-- at 82% of the formula's speed. Players share that figure (with class, spec and level), so
-- the formula gets corrected for everyone of the same class, spec and level: by your own fights
-- once you've had plenty, else by the middle figure of players like you, else not at all.

local _, ns = ...
local C = ns.calc
local L = {}
ns.learn = L

L.OWN_ENOUGH = 30      -- kills of your own before your figure is used alone
L.MIN_OWN = 10         -- kills before your figure counts at all
L.MIN_PLAYERS = 3      -- players like you before theirs is used

local function base(s)
    local t = {}
    for k, v in pairs(s) do t[k] = v end
    t.speed, t.speedFrom = nil, nil
    return t
end

-- ownSpeed is how fast you really kill compared with the formula, from your fights at about
-- your level: above 1 is faster, below is slower. Also returns how many kills it's from.
function L.ownSpeed(s, char, mobs)
    char, mobs = char or ns.char, mobs or ns.db.mobs
    local b = base(s)
    local should, took, kills = 0, 0, 0
    for _, r in pairs(char.kills or {}) do
        local info = mobs[r.npc]
        if info and info.max and info.max > 0 and r.kills >= 3 and r.combat > 0 and math.abs(r.plvl - (s.level or 0)) <= 2 then
            local ttk = C.theory(b, info, info.max, 0, 0).ttk
            should, took, kills = should + ttk * r.kills, took + r.combat, kills + r.kills
        end
    end
    if kills < L.MIN_OWN or took <= 0 then return nil, kills end
    return should / took, kills
end

-- crowdSpeed is the middle figure of players of your class (and spec, when both are known)
-- within 5 levels of you, and how many players it's from.
function L.crowdSpeed(s, crowd)
    local list = {}
    for _, c in pairs(crowd or ns.db.crowd) do
        local k = c.speed
        if k and k.class == s.class and math.abs(k.plvl - (s.level or 0)) <= 5
            and (not s.spec or not k.spec or k.spec == "" or k.spec == s.spec) then
            list[#list + 1] = k.r
        end
    end
    if #list < L.MIN_PLAYERS then return nil, #list end
    return C.median(list), #list
end

local function clamp(r) return math.max(0.4, math.min(2.5, r)) end

-- speedFactor is what the formula's damage is multiplied by for you, and where it came from.
function L.speedFactor(s)
    local own, ownKills = L.ownSpeed(s)
    if own and ownKills >= L.OWN_ENOUGH then return clamp(own), "your own fights" end
    local crowd, n = L.crowdSpeed(s)
    if own and crowd then
        -- A few fights of your own, and players like you: lean on yours as they add up.
        local w = ownKills / L.OWN_ENOUGH
        return clamp(own * w + crowd * (1 - w)), ("your fights and %d players like you"):format(n)
    end
    if crowd then return clamp(crowd), ("%d players like you"):format(n) end
    if own then
        local w = ownKills / L.OWN_ENOUGH
        return clamp(own * w + (1 - w)), "your first fights"
    end
    return 1, nil
end

-- between is how long you really take between fights, a kill: looting, walking, and whatever
-- else you stop for. It's from your kills within 5 levels of you, once there are enough, less the
-- rest the formula already allows for. Also returns how many kills it's from.
L.PACE_ENOUGH = 100
function L.between(s, char, mobs)
    char, mobs = char or ns.char, mobs or ns.db.mobs
    local secs, kills = 0, 0
    for _, r in pairs(char.kills or {}) do
        if (r.farm or 0) > (r.combat or 0) and (r.kills or 0) > 0 and math.abs((r.plvl or -99) - (s.level or 0)) <= 5 then
            local info = mobs[r.npc]
            local rest = info and info.max and info.max > 0 and C.theory(s, info, info.max, 0, 0).rest or 0
            secs, kills = secs + math.max(0, r.farm - r.combat - rest * r.kills), kills + r.kills
        end
    end
    if kills < L.PACE_ENOUGH then return nil, kills end
    return math.max(6, math.min(40, secs / kills)), kills
end

-- overhead is the time between kills to count with: yours when you set it in Settings, else
-- what you've been seen to take, else the usual.
function L.overhead(s)
    local set = ns.db.settings.overhead
    if set and set ~= C.OVERHEAD then return set end
    return (L.between(s)) or C.OVERHEAD
end

-- Sharing: K|class|spec|level|speed x1000|kills
function L.encode(s)
    local own, kills = L.ownSpeed(s)
    if not own or not s.class then return end
    return table.concat({ "K", s.class, (s.spec or ""):gsub("|", ""), s.level or 0, math.floor(own * 1000 + 0.5), kills }, "|")
end

function L.decode(c, f, now)
    local r, kills, plvl = tonumber(f[5]), tonumber(f[6]), tonumber(f[4])
    if not r or not kills or not plvl or r < 200 or r > 5000 or kills < L.MIN_OWN or plvl < 1 or plvl > 100 then return false end
    c.speed = { class = f[2], spec = f[3], plvl = plvl, r = r / 1000, k = kills, t = now or time() }
    return true
end
