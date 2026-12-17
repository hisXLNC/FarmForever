-- Gather: herbs, ore and anything else you loot from the world rather than from a mob.
--
-- Nodes are counted from what you loot, like kills, and gathering time is the time between
-- nodes on the same map. Records are kept per kind of node and spot, shared with other
-- players, and ranked like farm spots. With the game database (Data.lua), every herb and ore
-- spawn on the map is known, so spots get a should-make figure before anyone gathers there:
-- nodes an hour (travel between nodes, capped by how fast they respawn) times what a node
-- holds at your prices. Spots needing more skill than you have are marked.

local _, ns = ...
local C = ns.calc
local G = {}
ns.gather = G

G.SECONDS_PER_NODE = 60  -- riding to the next node and gathering it, where the node count isn't known
G.GATHER = 20            -- seconds at a node: getting off, gathering, looting, mounting, and the odd mob in the way
G.LEFT = 0.5             -- how much of what grows other players leave you: herbs and ore are everyone's
G.DATA_NODES = 20        -- how many gathered nodes the database's loot counts as
G.REACH = 2              -- how many spots away a gathering loop takes in
G.SLACK = 1              -- nodes of spots next to each other run together

-- cellYards is how wide a spot is (a tenth of the map each way), in yards.
function G.cellYards(map)
    local w, h = C.mapYards(map)
    return math.sqrt(w * h) / ns.GRID
end

-- nodeSeconds is how long a node takes, travel included, when count of them are up in a spot
-- side yards wide: nodes scattered over it are about 0.71 x side / sqrt(count) apart along the
-- shortest way round them all. You ride to the ones other players took as well.
function G.nodeSeconds(count, side, speed)
    if not count or count <= 0 then return G.SECONDS_PER_NODE end
    local t = G.GATHER + 0.7124 * side * C.TERRAIN / math.sqrt(count) / speed / G.LEFT
    return math.max(12, math.min(180, t))
end
G.PER_LOOT = 1.5         -- a herb or ore drop is 1-2 (sometimes more) of the item
G.ONE = { [13468] = true } -- Black Lotus: always one
-- perLoot is how many of an item a node that has it gives: the odd gem comes alone.
function G.perLoot(id, chance) return (chance < 50 or G.ONE[id]) and 1 or G.PER_LOOT end

function ns.objectOf(guid)
    guid = ns.known(guid)
    if type(guid) ~= "string" then return end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind ~= "GameObject" then return end
    return tonumber(id)
end

function G.objectName(obj)
    local o = ns.data and ns.data.objects and ns.data.objects[obj]
    return o and o[1] or ("node " .. obj)
end

-- Tracking ---------------------------------------------------------------------------------------

local slots, opened, seen, seenCount, last = {}, {}, {}, 0, nil

local function inDungeon()
    local inside, kind = ns.call(IsInInstance)
    return inside and kind ~= "none"
end

local function record(obj)
    local map, cx, cy = ns.whereAmI()
    if not map then return end
    ns.char.gather = ns.char.gather or {}
    local key = obj .. ":" .. ns.spotKey(map, cx, cy)
    local r = ns.char.gather[key]
    if not r then
        r = { obj = obj, map = map, cx = cx, cy = cy, nodes = 0, farm = 0, items = {} }
        ns.char.gather[key] = r
    end
    r.t, r.plvl = time(), ns.stats().level
    return r
end

-- countNode counts a node the first time it's looted, and returns its record.
function G.countNode(guid, obj)
    if seen[guid] ~= nil then return seen[guid] end
    if seenCount > 5000 then seen, seenCount = {}, 0 end
    seenCount = seenCount + 1
    local r = not inDungeon() and record(obj)
    seen[guid] = r or false
    if not r then return false end
    r.nodes = r.nodes + 1
    local t = GetTime()
    if last and last.map == r.map and t - last.t < 300 then
        r.farm = r.farm + (t - last.t)
    else
        r.farm = r.farm + 30
    end
    last = { t = t, map = r.map }
    ns.note("node")
    return r
end

ns.on("LOOT_READY", function()
    slots, opened = {}, {}
    for slot = 1, ns.call(GetNumLootItems) or 0 do
        local link = ns.call(GetLootSlotLink, slot)
        local id = link and tonumber(link:match("item:(%d+)"))
        local src = { ns.call(GetLootSourceInfo, slot) }
        for i = 1, #src, 2 do
            local obj = ns.objectOf(src[i])
            if obj then
                opened[src[i]] = obj
                if id then slots[slot] = { id = id, guid = src[i], obj = obj, qty = math.max(1, tonumber(src[i + 1]) or 1) } end
            end
        end
    end
end)

ns.on("LOOT_SLOT_CLEARED", function(slot)
    local e = slots[slot]
    if not e then return end
    slots[slot] = nil
    local r = G.countNode(e.guid, e.obj)
    if r then r.items[e.id] = (r.items[e.id] or 0) + e.qty end
end)

ns.on("LOOT_CLOSED", function()
    for guid, obj in pairs(opened) do G.countNode(guid, obj) end
    slots, opened = {}, {}
end)

-- Ranking ----------------------------------------------------------------------------------------

local function valueOf(r, price)
    local v = 0
    for id, q in pairs(r.items or {}) do v = v + q * price(id) end
    return v
end

-- Professions as an English game client names them.
local ENGLISH = { Alchemy = true, Blacksmithing = true, Cooking = true, Enchanting = true, Engineering = true,
    ["First Aid"] = true, Fishing = true, Herbalism = true, Inscription = true, Jewelcrafting = true,
    Leatherworking = true, Mining = true, Skinning = true, Tailoring = true }

-- need says whether you have the skill a node needs: nil when you do, else what's missing,
-- whether it's certain or not, and whether it's the whole profession that's missing.
local function need(me, obj)
    local o = ns.data and ns.data.objects and ns.data.objects[obj]
    if not o or not o[2] then return end
    local prof, skill = o[2], o[3] or 0
    local have = me.profs and me.profs[prof]
    if have and have >= skill then return end
    if have then return ("needs %s %d"):format(prof, skill), true end
    -- Not finding the profession at all is certain when your professions read in English, so
    -- it would be there by that name. In another language it may just be named differently,
    -- so then it's only a warning.
    local english = false
    for name in pairs(me.profs or {}) do
        if ENGLISH[name] then english = true break end
    end
    return ("needs %s (you don't have it)"):format(prof), english, true
end

-- spots ranks gathering spots: rows like farm spots, with node names instead of mobs.
function G.spots(db, char, me, price, opts)
    opts = opts or {}
    -- hideOthers leaves out the nodes of a gathering profession you don't have, so a miner's
    -- list is of ore: a spot with herbs too is judged on its ore, and one with only herbs
    -- isn't listed. With no gathering profession there's nothing to go by, so all are kept.
    local mine
    if opts.hideOthers then
        for _, prof in ipairs({ "Mining", "Herbalism" }) do
            if me.profs and me.profs[prof] then
                mine = mine or {}
                mine[prof] = true
            end
        end
    end
    local function other(obj)
        if not mine then return false end
        local o = ns.data and ns.data.objects and ns.data.objects[obj]
        return (o and o[2] and not mine[o[2]]) and true or false
    end
    local spots = {}
    local function spot(map, cx, cy)
        local key = ns.spotKey(map, cx, cy)
        local s = spots[key]
        if not s then
            s = { key = key, map = map, cx = cx, cy = cy, objs = {}, items = {}, you = { value = 0, farm = 0 }, players = {}, nodes = 0 }
            spots[key] = s
        end
        return s
    end
    local function add(r, sender)
        if other(r.obj) then return end
        local s = spot(r.map, r.cx, r.cy)
        s.objs[r.obj] = (s.objs[r.obj] or 0) + r.nodes
        s.nodes = s.nodes + r.nodes
        for id, q in pairs(r.items or {}) do s.items[id] = (s.items[id] or 0) + q end
        local v = valueOf(r, price)
        if sender then
            local p = s.players[sender] or { value = 0, farm = 0 }
            s.players[sender] = p
            p.value, p.farm = p.value + v, p.farm + r.farm
        else
            s.you.value, s.you.farm = s.you.value + v, s.you.farm + r.farm
        end
    end
    for _, r in pairs(char.gather or {}) do add(r) end
    for sender, c in pairs(db.crowd) do
        for _, r in pairs(c.gather or {}) do add(r, sender) end
    end
    -- Every node on the map, from the game database.
    local data = ns.data
    for _, n in ipairs(data and data.nodes or {}) do
        local map = ns.dataMap(n[1])
        if map then
            local list, spawns = n[6], {}
            for i = 1, #list, 3 do
                if not other(list[i]) then
                    spawns[#spawns + 1] = { obj = list[i], count = list[i + 1], respawn = list[i + 2] }
                end
            end
            if #spawns > 0 then
                local s = spot(map, n[2], n[3])
                s.mx, s.my = n[4], n[5]
                s.spawns = spawns
                for _, sp in ipairs(spawns) do s.objs[sp.obj] = s.objs[sp.obj] or 0 end
            end
        end
    end

    local rows = {}
    local made, byKey = {}, {}
    local speed = opts.speed or C.speed()
    for _, s in pairs(spots) do
        -- What a node there is worth: from what was gathered, else from the database's loot.
        -- Each kind of node counts by how many of it come up in an hour: a Black Lotus now and
        -- then among a hundred Icecaps is one node in a hundred, not one in two.
        local perNode, weights, total = {}, {}, 0
        if s.spawns then
            for _, sp in ipairs(s.spawns) do
                weights[sp.obj] = (weights[sp.obj] or 0) + sp.count / math.max(60, sp.respawn)
            end
        else
            for obj, n in pairs(s.objs) do weights[obj] = math.max(n, 1) end
        end
        for _, w in pairs(weights) do total = total + w end
        local known = false
        for obj, w in pairs(weights) do
            local o = data and data.objects and data.objects[obj]
            local loot = o and o[4] or {}
            for i = 1, #loot, 2 do
                known = true
                perNode[loot[i]] = (perNode[loot[i]] or 0) + loot[i + 1] / 100 * G.perLoot(loot[i], loot[i + 1]) * w / total
            end
        end
        if s.nodes > 0 then -- what was really gathered there takes over as nodes add up
            local w = known and G.DATA_NODES or 0
            for id, per in pairs(perNode) do perNode[id] = per * w / (w + s.nodes) end
            for id, q in pairs(s.items) do perNode[id] = (perNode[id] or 0) + q / (w + s.nodes) end
        end
        local value = 0
        for id, per in pairs(perNode) do value = value + per * price(id) end
        local row = { key = s.key, map = s.map, cx = s.cx, cy = s.cy, x = s.mx, y = s.my, gather = true, mobs = {} }
        -- Should make: nodes an hour times a node's worth.
        -- How long a node takes depends on how close together they are; how many you get in
        -- an hour can't beat how fast they come back.
        local secs, cap, up = G.SECONDS_PER_NODE, nil, 0
        if s.spawns then
            cap = 0
            for _, sp in ipairs(s.spawns) do
                cap, up = cap + G.LEFT * sp.count * 3600 / math.max(60, sp.respawn), up + G.LEFT * sp.count
            end
            secs = G.nodeSeconds(up / G.LEFT, opts.side or G.cellYards(s.map), speed)
        end
        local perHour = 3600 / secs
        if cap then perHour = math.min(perHour, cap) end
        local steady
        value, steady, row.luck = ns.rank.steady(perNode, value, perHour, price)
        row.theory = value * perHour
        row.up, row.cap, row.secs, row.perHour = s.spawns and up or nil, cap, secs, perHour
        row.cell = { key = s.key, time = cap and cap * secs or 3600, gold = (cap or perHour) * value }
        if s.you.farm >= 120 then row.you, row.youTime = s.you.value / s.you.farm * 3600, s.you.farm end
        local list, playersTime = {}, 0
        for _, p in pairs(s.players) do
            if p.farm >= 300 then
                list[#list + 1] = p.value / p.farm * 3600
                playersTime = playersTime + p.farm
            end
        end
        row.players, row.playersN = C.median(list), #list
        row.expected = C.estimate(row.theory, row.players, playersTime, row.you, row.youTime)
        local names, objs = {}, {}
        for obj in pairs(s.objs) do objs[#objs + 1] = obj end
        table.sort(objs, function(a, b) return (s.objs[a] or 0) > (s.objs[b] or 0) or ((s.objs[a] or 0) == (s.objs[b] or 0) and a < b) end)
        row.status = "ok"
        local short -- a node here needs more skill in a profession you do have
        for _, obj in ipairs(objs) do
            names[#names + 1] = G.objectName(obj)
            local why, certain, missing = need(me, obj)
            if why then
                local st = certain and "no" or "risky"
                if C.ORDER[st] > C.ORDER[row.status] then row.status, row.why = st, why end
                if certain and not missing then short = true end
            end
        end
        -- other: you can't gather here only because it's a profession you don't have.
        row.other = row.status == "no" and not short
        -- The most skill any node here needs, by profession.
        row.needs = {}
        for _, obj in ipairs(objs) do
            local o = data and data.objects and data.objects[obj]
            if o and o[2] then row.needs[o[2]] = math.max(row.needs[o[2]] or 0, o[3] or 0) end
        end
        row.names, row.title = names, names[1]
        row.main = ns.rank.mainDrops(steady, price, ns.prices.trend)
        row.playersTime = playersTime
        made[#made + 1], byKey[s.key] = row, row
    end
    -- Loops: a spot's nodes rarely keep you busy for an hour, so the hour is filled with the
    -- best of the spots around it that you have the skill for (see Calc's loop). A spot two
    -- away costs the ride across the one between, each time round.
    C.loops(made, byKey, { reach = G.REACH, slack = G.SLACK, speed = speed, side = opts.side,
        join = function(a, n) return n.status ~= "no" and C.ORDER[n.status] <= C.ORDER[a.status] end })
    for _, row in ipairs(made) do
        row.expected = C.estimate(row.theory, row.players, row.playersTime, row.you, row.youTime)
        -- Asking for other professions lists their spots too, without having to ask for
        -- everything you can't farm as well.
        local listed = row.status ~= "no" or opts.showUnsafe or (opts.showOthers and row.other)
        if row.expected and row.expected > 0 and listed then rows[#rows + 1] = row end
    end
    table.sort(rows, function(a, b)
        if a.expected ~= b.expected then return a.expected > b.expected end
        return a.key < b.key
    end)
    return rows
end

-- Sharing: G|obj|map|cx|cy|nodes|farm|id:count,...  (as many items as fit)
function G.encode(r)
    local head = table.concat({ "G", r.obj, r.map, r.cx, r.cy, r.nodes, math.floor(r.farm + 0.5), "" }, "|")
    local ids = {}
    for id in pairs(r.items or {}) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return r.items[a] > r.items[b] end)
    local parts = {}
    for _, id in ipairs(ids) do
        local part = id .. ":" .. math.floor(r.items[id] + 0.5)
        if #head + #table.concat(parts, ",") + #part + 1 > 255 then break end
        parts[#parts + 1] = part
    end
    return head .. table.concat(parts, ",")
end

function G.decode(c, f, now)
    local r = { obj = tonumber(f[2]), map = tonumber(f[3]), cx = tonumber(f[4]), cy = tonumber(f[5]),
        nodes = tonumber(f[6]), farm = tonumber(f[7]), items = {}, t = now or time() }
    if not (r.obj and r.map and r.cx and r.cy and r.nodes and r.farm) then return false end
    if r.obj < 1 or r.obj > 1e7 or r.map < 1 or r.map > 1e5 or r.cx < 0 or r.cx >= ns.GRID or r.cy < 0 or r.cy >= ns.GRID then return false end
    if r.nodes < 1 or r.nodes > 1e5 or r.farm < r.nodes * 3 or r.farm > 1e7 then return false end
    for id, q in (f[8] or ""):gmatch("(%d+):(%d+)") do
        id, q = tonumber(id), tonumber(q)
        if q > r.nodes * 20 then return false end
        r.items[id] = q
    end
    c.gather = c.gather or {}
    local key = r.obj .. ":" .. ns.spotKey(r.map, r.cx, r.cy)
    if not c.gather[key] then ns.share.room(c.gather, 200) end
    c.gather[key] = r
    return true
end

function G.outgoing(since)
    local list = {}
    for _, r in pairs(ns.char.gather or {}) do
        if r.nodes > 0 and (r.t or 0) > since and (r.t or 0) > time() - 30 * 86400 then list[#list + 1] = r end
    end
    table.sort(list, function(a, b) return a.nodes > b.nodes end)
    local lines = {}
    for i = 1, math.min(#list, 30) do lines[#lines + 1] = G.encode(list[i]) end
    return lines
end
