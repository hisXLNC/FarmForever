-- UI: the FarmForever window (/ff), listing farm spots and dungeons best first.

local _, ns = ...
local C = ns.calc

local ROW_H, MAX_ROWS = 22, 40
local W, H = 920, 470            -- starting size; the width follows the columns, the height is yours
local TOP, BOTTOM = 160, 34      -- room above the list and below it
local HEAD_Y, BAR2_Y = -138, -106  -- column headings, and the second row of controls
local MIN_COL = 36
local R_RARE_KILLS = 50 -- kills counted on WoW: Forever before a drop never seen counts as rare
local frame, rows, header, scroll, tabs, unsafeBox, emptyText = nil, {}, {}, 0, {}, nil, nil
local data = {}
local viewLevel           -- the level the window shows farming for; nil is your own
local levelBox, mineButton
local levelWidgets = {}

-- viewStats is your character at the level the window shows: yourself, or imagined at another
-- level geared as well for it as you are now for yours.
function ns.viewStats()
    local s = ns.readStats()
    if viewLevel and s.level and viewLevel ~= s.level then return C.statsAt(s, viewLevel) end
    return s
end

local function maxLevel() return math.max(60, ns.stats().level or 1) end

-- colTitle is a column's heading: the figures worked out from your stats say which level when
-- the window shows another one, since they're for you imagined at it, not as you are.
local function colTitle(col)
    if viewLevel and col.titleAt then return col.titleAt:format(viewLevel) end
    return col.title
end

-- Figures worked out for you imagined at another level are shown in this colour, marked
-- "imagined", so they're never taken for your character as it is.
local IMAGINED = "|cff66bbff"
local function imaginedNote()
    if not viewLevel then return end
    return ("Imagined: you at level %d, geared as well for it as you are now for yours. Not your character as it is."):format(viewLevel)
end

-- setViewLevel shows farming for another level (nil goes back to your own).
-- setElites switches elite mobs in or out of every list.
function ns.setElites(on)
    ns.db.settings.elites = on and true or false
    if ns.overlayRefresh then ns.overlayRefresh() end
    ns.refresh()
end

function ns.setViewLevel(level)
    local mine = ns.stats().level
    if level then level = math.max(1, math.min(maxLevel(), math.floor(level))) end
    if level == mine then level = nil end
    viewLevel, scroll = level, 0
    ns.refresh()
end

local SPOT_COLS = {
    { key = "place", title = "Place", w = 190 },
    { key = "mobs", title = "Mobs", w = 150 },
    { key = "drops", title = "Main drops", w = 230, tip = "The items that make most of the money here, with what each sells for on the auction house now (from your scan, other players' scans, or another price addon you have loaded, whichever is newest). Grey prices are vendor prices: no auction house price is known yet, or the vendor pays more. Hover a row for drop chances and price trends." },
    { key = "worth", title = "Expected", w = 120, sort = true, tip = "The best guess of what you'll make an hour here, and what the list is ranked by.\n\nUntil someone has farmed here it's the same as 'By your stats' (marked 'stats'). Once you or players like you farm here, it moves towards what was actually made: the more time farmed, the more the real results count, and your own time counts double. The trip there is allowed for when Polestar can time it." },
    { key = "trip", title = "Trip", w = 60, tip = "How long it takes to get there from where you are, by Polestar's travel planner (flight paths and boats included). Needs Polestar." },
    { key = "theory", title = "By your stats", titleAt = "By stats at %d", w = 95, sort = true, tip = "Worked out from your character alone: how fast your level, gear and spec should kill these mobs, how much resting that needs, the time to loot and walk to the next one, and what they drop at today's prices. Never changes because of what anyone actually made." },
    { key = "you", title = "You made", w = 80, sort = true, tip = "What you actually made an hour here, at about your current level." },
    { key = "players", title = "Players like you", w = 110, sort = true, tip = "What players of about your level and gear made an hour here (the middle of them)." },
    { key = "status", title = "For you", titleAt = "At level %d", w = 120, tip = "Whether you can farm here, judged against your character (or, when you pick another level, against you imagined at it):\n\n|cff55dd55safe|r: the mobs are at most 1 level above you, not elites, die in under a minute, and cost you less than 60% of your health each.\n|cffffaa33risky|r: 2 levels above you, or each kill costs most of your health, or players like you sometimes die there.\n|cffff5555can't|r: 3+ levels above you, elites (unless 'Include elite mobs' is ticked in Settings; then they're risky until you're 3 levels above them), would likely kill you, take over a minute each, or players like you often die there (hidden unless you tick 'Show places you can't farm').\n\nHealth cost uses your health and armor against the mobs' level. Hover a row for the reason." },
}
local GATHER_COLS = {
    { key = "place", title = "Place", w = 190 },
    { key = "nodes", title = "Nodes", w = 170 },
    { key = "drops", title = "Main drops", w = 230, tip = "What a node there gives, with auction house prices (white) or vendor prices (grey)." },
    { key = "worth", title = "Expected", w = 120, tip = "The best guess of what you'll make an hour gathering here. Until someone gathers here it's worked out from the game database: how many nodes there are, how fast they come back, about 40 seconds riding between nodes, and what a node gives at today's prices." },
    { key = "you", title = "You made", w = 80 },
    { key = "players", title = "Players", w = 100, tip = "What other FarmForever players made an hour gathering here (the middle of them)." },
    { key = "status", title = "For you", w = 130, tip = "Whether your Herbalism or Mining skill is high enough for the nodes there." },
}
local HISTORY_COLS = {
    { key = "when", title = "When", w = 130 },
    { key = "place", title = "Where", w = 260 },
    { key = "time", title = "Time", w = 80 },
    { key = "kills", title = "Kills", w = 60 },
    { key = "gold", title = "Made", w = 100 },
    { key = "gph", title = "Per hour", w = 100 },
    { key = "level", title = "Level", w = 60 },
}
local PLACES_COLS = {
    { key = "day", title = "Day", w = 100 },
    { key = "place", title = "Place", w = 300 },
    { key = "time", title = "Time there", w = 90, tip = "Time you spent there that day. Time away (AFK) isn't counted." },
    { key = "kills", title = "Kills", w = 60 },
    { key = "gold", title = "Gained", w = 110, tip = "The coin you looted there, plus the items at what they sold for when you looted them." },
    { key = "gph", title = "Per hour", w = 100 },
}
local DUNGEON_COLS = {
    { key = "name", title = "Dungeon", w = 230 },
    { key = "levels", title = "Levels seen", w = 90 },
    { key = "you", title = "You made", w = 90 },
    { key = "players", title = "Players like you", w = 120 },
    { key = "time", title = "Run time", w = 90 },
    { key = "solo", title = "", w = 110 },
}

local COLOR = { ok = "|cff55dd55", risky = "|cffffaa33", no = "|cffff5555" }
local function gph(v) return v and (C.money(v) .. "/h") or "|cff777777-|r" end
local function trip(sec)
    if not sec then return "|cff777777-|r" end
    if sec < 60 then return "here" end
    return math.floor(sec / 60 + 0.5) .. " min"
end

-- where gives a spot's map coordinates: the guide's exact ones, else the middle of the spot.
local function where(row)
    if row.x then return row.x, row.y end
    if row.guide then return row.guide.x, row.guide.y end
    local g = ns.GRID
    return (row.cx + 0.5) / g, (row.cy + 0.5) / g
end

local function place(row)
    local x, y = where(row)
    local name = ns.mapName(row.map)
    if row.guide and row.guide.area then name = name .. ": " .. row.guide.area end
    return ("%s |cffaaaaaa(%d, %d)|r"):format(name, x * 100 + 0.5, y * 100 + 0.5)
end

local function spotPlace(key)
    local map, cx, cy = (key or ""):match("^(%d+):(%d+):(%d+)$")
    if not map then return "somewhere" end
    return place({ map = tonumber(map), cx = tonumber(cx), cy = tonumber(cy) })
end

local function duration(sec)
    sec = math.floor(sec)
    if sec >= 3600 then return ("%dh %02dm"):format(sec / 3600, (sec % 3600) / 60) end
    return ("%dm"):format(sec / 60)
end

local GUIDE = "|cff66bbff"

-- shortName is an item's name, cut down to fit beside its price.
local function shortName(id, max)
    local name = ns.itemName(id)
    local color, plain = name:match("^(|c%x%x%x%x%x%x%x%x)(.-)|r$")
    plain = plain or name
    if #plain > max then plain = plain:sub(1, max - 1) .. "." end
    return color and (color .. plain .. "|r") or plain
end

-- priceText is an item's price: white when it's an auction house price, grey for vendor.
local function priceText(id)
    local w = ns.prices.worth(id)
    if not w then return "|cff777777?|r" end
    if w.onAH then return "|cffffffff" .. C.money(w.value) .. "|r" end
    return "|cff999999" .. C.money(w.value) .. "|r"
end

-- worthNote says where an item's value comes from, for tooltips.
local function worthNote(id)
    local w = ns.prices.worth(id)
    if not w then return "" end
    if w.onAH then
        local bits = { w.from or "auction house", "listed " .. C.money(w.ah), "5% cut off" }
        if w.keep and w.keep < 1 then bits[#bits + 1] = ("only %d for sale, counted at %d%%"):format(w.supply or 0, w.keep * 100 + 0.5) end
        return table.concat(bits, ", ")
    end
    return "vendor" .. (w.why and (": " .. w.why) or "")
end
ns.worthNote = worthNote

-- dropsText lists a spot's main drops with their prices, as many as fit.
local function dropsText(row)
    if not row.main or #row.main == 0 then return "|cff777777coin only|r" end
    local parts = {}
    for i = 1, math.min(2, #row.main) do
        local d = row.main[i]
        parts[#parts + 1] = shortName(d.id, #row.main == 1 and 22 or 12) .. " " .. priceText(d.id)
    end
    return table.concat(parts, ", ")
end

-- farmText names what a guide spot is farmed for.
local function farmText(g)
    local names = {}
    for _, item in ipairs(g.farm or {}) do names[#names + 1] = item end
    return table.concat(names, ", ")
end

local function mobsText(row)
    if row.guideOnly then
        local g = row.guide
        local lv = g.min == g.max and tostring(g.max) or (g.min .. "-" .. g.max)
        return GUIDE .. "Guide:|r " .. g.mobs .. " |cffaaaaaa" .. lv .. "|r" .. (g.farm and (" for " .. farmText(g)) or "")
    end
    local names = {}
    for i = 1, math.min(2, #row.mobs) do
        local m = row.mobs[i]
        local info = m.info
        local lv = info.min == info.max and tostring(info.max) or (info.min .. "-" .. info.max)
        names[#names + 1] = m.name .. " |cffaaaaaa" .. lv .. "|r"
    end
    if #row.mobs > 2 then names[#names + 1] = "+" .. (#row.mobs - 2) end
    return table.concat(names, ", ")
end

-- Tooltips -------------------------------------------------------------------------------------

local function topDrops(npc, n)
    local items, kills = {}, 0
    local function add(r)
        if r.npc ~= npc then return end
        kills = kills + r.kills
        for id, q in pairs(r.items or {}) do items[id] = (items[id] or 0) + q end
    end
    for _, r in pairs(ns.char.kills) do add(r) end
    for _, c in pairs(ns.db.crowd) do for _, r in pairs(c.recs or {}) do add(r) end end
    local list = {}
    for id, q in pairs(items) do list[#list + 1] = { id = id, per = q / math.max(kills, 1), value = q * ns.price(id) } end
    table.sort(list, function(a, b) return a.value > b.value end)
    for i = #list, n + 1, -1 do list[i] = nil end
    return list, kills
end

local function spotTooltip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(place(row))
    local at = imaginedNote()
    if at then GameTooltip:AddLine(at, 0.4, 0.73, 1, true) end
    if row.status ~= "ok" then
        GameTooltip:AddLine((row.status == "no" and "Farming here is ineffective: " or "Careful: ") .. (row.why or ""), 1, 0.4, 0.3, true)
    elseif row.mobs[1] then
        local m = row.mobs[1]
        local above = (m.info.max or 0) - (ns.viewStats().level or 0)
        GameTooltip:AddLine(((viewLevel and "Safe for imagined you at level " .. viewLevel or "Safe for you") .. ": %s, about %ds a kill, costing about %d%% of your health."):format(
            above > 0 and (above .. " level above you") or above == 0 and "your level" or (-above .. " levels below you"),
            m.th.ttk + 0.5, math.min(m.th.share, 9.99) * 100), 0.33, 0.87, 0.33, true)
    end
    local g = row.guide
    if g then
        if g.farm then GameTooltip:AddLine("Farm it for: " .. farmText(g), 0.4, 0.73, 1, true) end
        if g.note then GameTooltip:AddLine(g.note, 0.8, 0.8, 0.8, true) end
        if g.says then GameTooltip:AddLine("Guides say: " .. g.says, 0.8, 0.8, 0.8, true) end
        if g.approx then GameTooltip:AddLine("The place on the map is rough: somewhere around there.", 0.6, 0.6, 0.6, true) end
        if g.needs then GameTooltip:AddLine("Needs " .. g.needs .. ".", 1, 0.82, 0) end
        if row.guideOnly then
            GameTooltip:AddLine("A popular spot from farming guides. Nobody using FarmForever has been there yet, so this is worked out from the guide's mobs and drops at your prices.", 0.6, 0.6, 0.6, true)
        end
    end
    -- What the spot's money comes from, at your prices, and how those prices are moving.
    if row.main and #row.main > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Main drops at your prices:", 1, 0.82, 0)
        for _, d in ipairs(row.main) do
            local move = ""
            if d.dp then move = (" %s%+d%%|r"):format(d.dp < -0.05 and "|cffff5555" or d.dp > 0.05 and "|cff55dd55" or "|cffaaaaaa", d.dp * 100) end
            if d.dn and d.dn >= 0.25 then move = move .. (" |cffffaa33%d%% more for sale|r"):format(d.dn * 100) end
            local chance = d.per and (" |cffaaaaaa%s a kill|r"):format(d.per >= 1 and ("%.1f"):format(d.per) or (math.floor(d.per * 100 + 0.5) .. "%")) or ""
            GameTooltip:AddDoubleLine("  " .. ns.itemName(d.id) .. chance, priceText(d.id) .. move, 1, 1, 1, 0.8, 0.8, 0.8)
            GameTooltip:AddLine("      " .. worthNote(d.id), 0.55, 0.55, 0.55)
        end
        GameTooltip:AddLine("Price changes are against the week before, from your auction house scans.", 0.6, 0.6, 0.6, true)
    end
    if row.over then
        GameTooltip:AddLine(("Over-farmed: %s is %s on the auction house this week, so it's worth less here than it was."):format(
            ns.itemName(row.over.id), (row.over.dp and row.over.dp <= -0.15) and ("down " .. math.floor(-row.over.dp * 100 + 0.5) .. "%")
            or ("up " .. math.floor(row.over.dn * 100 + 0.5) .. "% in supply")), 1, 0.67, 0.2, true)
    end
    if row.found then
        GameTooltip:AddLine(("Found by players: %d FarmForever player%s like you farmed here and made about %s an hour."):format(
            row.playersN, row.playersN == 1 and "" or "s", C.money(row.players)), 0.4, 0.8, 1, true)
    end
    if row.spawns then
        local respawn, n = 0, 0
        for _, m in ipairs(row.mobs) do
            if m.spawns then respawn, n = respawn + m.respawn * m.spawns, n + m.spawns end
        end
        GameTooltip:AddLine(("%d mobs spawn here, back about %s after a kill, so at most %d kills an hour; with about %ds walking and looting between kills you'd make %d%s."):format(
            row.spawns, n > 0 and duration(respawn / n) or "?", row.cap or 0, row.walk + 0.5, row.kph + 0.5,
            row.capped and " (you'd kill them faster than they come back)" or ""), 0.8, 0.8, 0.8, true)
    end
    if row.busy and row.busy > 0 then
        GameTooltip:AddLine(("Busy: %d other player%s farmed here in the last %d hours, so expect fewer mobs (the estimate allows for it)."):format(
            row.busy, row.busy == 1 and "" or "s", ns.rank.BUSY_HOURS), 1, 0.67, 0.2, true)
    end
    for i = 1, math.min(4, #row.mobs) do
        local m = row.mobs[i]
        local info = m.info
        local lv = info.min == info.max and tostring(info.max) or (info.min .. "-" .. info.max)
        local kind = (info.cls and info.cls ~= "normal") and (" " .. info.cls) or ""
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine(m.name .. " (level " .. lv .. kind .. ")", COLOR[m.status] .. (m.why or "fine") .. "|r", 1, 0.82, 0)
        local speed = ((viewLevel and "Imagined at level " .. viewLevel .. ", you'd kill one in %ds" or "You should kill one in %ds")):format(m.th.ttk + 0.5)
        if m.yourTTK then speed = speed .. (" (you took %ds)"):format(m.yourTTK + 0.5) end
        GameTooltip:AddLine(speed .. (", about %d an hour."):format(m.th.kph), 1, 1, 1)
        if m.th.share > 0.25 then
            GameTooltip:AddLine(("Costs about %d%% of your health a kill."):format(math.min(m.th.share, 9.99) * 100), 1, 0.7, 0.4)
        end
        local drops, kills = topDrops(m.npc, 3)
        local dm = m.fromData and ns.rank.dataMob(m.npc)
        if dm then
            local _, chances = ns.rank.dataValue(dm, ns.price, ns.viewStats())
            drops = {}
            for id, per in pairs(chances) do drops[#drops + 1] = { id = id, per = per, value = per * ns.price(id) } end
            table.sort(drops, function(a, b) return a.value > b.value end)
            for i = #drops, 4, -1 do drops[i] = nil end
        end
        if row.guideOnly then
            drops = {}
            for id, per in pairs(g.drops or {}) do drops[#drops + 1] = { id = id, per = per, value = per * ns.price(id) } end
            table.sort(drops, function(a, b) return a.value > b.value end)
        end
        local tableText = dm and dm.counted and ("its loot table and " .. dm.counted .. " kills counted on WoW: Forever")
            or "its loot table"
        GameTooltip:AddLine(("Worth %s a kill%s."):format(C.money(m.perKill),
            row.guideOnly and " (a guess from what the guide says they drop)"
            or m.fromData and (kills > 0 and (" (from " .. tableText .. ", and " .. kills .. " kills seen by players of the addon)")
                or (" (from " .. tableText .. ", at your prices)"))
            or kills > 0 and (" (from " .. kills .. " kills seen)") or " (a guess: nobody has looted one yet)"), 0.8, 0.8, 0.8)
        for _, d in ipairs(drops) do
            GameTooltip:AddDoubleLine("  " .. ns.itemName(d.id), ("%s of kills, %s each"):format(ns.chanceText(math.min(d.per, 1)), C.money(ns.price(d.id))), 1, 1, 1, 0.8, 0.8, 0.8)
        end
        -- Drops WoW: Forever added, whose chance nobody has counted yet.
        local extra = m.fromData and dm and dm.extra
        if m.rough then
            GameTooltip:AddLine("  WoW: Forever added this mob, so how many there are, how fast they come back and what they drop are rough until players farm it.", 0.6, 0.8, 1, true)
        end
        if extra and #extra > 0 then
            local list = {}
            for _, id in ipairs(extra) do list[#list + 1] = { id = id, p = ns.price(id) } end
            table.sort(list, function(a, b) return a.p > b.p or (a.p == b.p and a.id < b.id) end)
            local names = {}
            for i = 1, math.min(4, #list) do names[#names + 1] = ns.itemName(list[i].id) .. " " .. C.money(list[i].p) end
            -- Once players have counted enough kills, one that never dropped is rare.
            local how = dm.counted and dm.counted >= R_RARE_KILLS and ("rare: none in the " .. dm.counted .. " kills counted")
                or "chance not known yet"
            GameTooltip:AddLine("  Also drops in WoW: Forever (" .. how .. "): " .. table.concat(names, ", ")
                .. (#extra > 4 and (" and " .. (#extra - 4) .. " more") or ""), 0.6, 0.8, 1, true)
        end
    end
    GameTooltip:AddLine(" ")
    if row.trip then GameTooltip:AddLine(("About %d minutes to get there, by Polestar's travel planner."):format(math.floor(row.trip / 60 + 0.5)), 0.8, 0.8, 0.8, true) end
    GameTooltip:AddLine("Click to route there: Polestar's arrow if you have it, else TomTom's, and a pin on your map.", 0.5, 0.8, 1, true)
    GameTooltip:Show()
end

local function historyTooltip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(date("%A %d %B, %H:%M", row.start) .. " at " .. spotPlace(row.spot))
    GameTooltip:AddLine(("%d kills in %s: %s, %s an hour."):format(row.kills, duration(row.sec), C.money(row.value), C.money(row.value / row.sec * 3600)), 1, 1, 1)
    GameTooltip:AddLine("Coin: " .. C.money(row.coin or 0), 0.8, 0.8, 0.8)
    local list = {}
    for id, q in pairs(row.items or {}) do list[#list + 1] = { id = id, q = q, v = q * ns.price(id) } end
    table.sort(list, function(a, b) return a.v > b.v end)
    for i = 1, math.min(6, #list) do
        GameTooltip:AddDoubleLine(("  %dx %s"):format(list[i].q, ns.itemName(list[i].id)), C.money(list[i].v) .. " now", 1, 1, 1, 0.8, 0.8, 0.8)
    end
    GameTooltip:Show()
end

local function dungeonTooltip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(row.name)
    if row.runs > 0 then GameTooltip:AddLine(("You: %d runs at about your level, %s."):format(row.runs, gph(row.you)), 1, 1, 1) end
    if row.playersN > 0 then
        GameTooltip:AddLine(("%d players like you: %s, about %d minutes a run."):format(row.playersN, gph(row.players), row.playerMinutes or 0), 1, 1, 1)
    end
    GameTooltip:AddLine("Gold per hour counts coin and items looted inside, at auction house prices.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end

-- Filling the window ----------------------------------------------------------------------------

local COLS = { spots = SPOT_COLS, gather = GATHER_COLS, dungeons = DUNGEON_COLS, history = HISTORY_COLS, places = PLACES_COLS }
local function tab() return COLS[ns.db.settings.tab] and ns.db.settings.tab or "spots" end
local function cols() return COLS[tab()] end

-- historyRows lists your finished sessions, newest first, with today's total on top.
local function historyRows()
    local list = {}
    local h = ns.char.history or {}
    for i = #h, 1, -1 do list[#list + 1] = h[i] end
    return list
end

-- placesRows is the places log: each day, newest first, and each place that day, longest first.
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local function dayName(day)
    if day == date("%Y-%m-%d", time()) then return "Today" end
    if day == date("%Y-%m-%d", time() - 86400) then return "Yesterday" end
    local y, m, d = day:match("^(%d+)-(%d+)-(%d+)$")
    return m and (tonumber(d) .. " " .. MONTHS[tonumber(m)]) or day
end

local function placesRows()
    local list, days = {}, {}
    for day in pairs(ns.char.places or {}) do days[#days + 1] = day end
    table.sort(days, function(a, b) return a > b end)
    for _, day in ipairs(days) do
        local here = {}
        for _, e in pairs(ns.char.places[day]) do
            if e.sec >= 30 or (e.kills or 0) > 0 or (e.value or 0) > 0 then
                here[#here + 1] = { day = day, zone = e.zone, sub = e.sub, sec = e.sec, kills = e.kills or 0, value = e.value or 0 }
            end
        end
        table.sort(here, function(a, b) return a.sec > b.sec end)
        for _, row in ipairs(here) do list[#list + 1] = row end
    end
    return list
end

local function placeName(row)
    return (row.sub and row.sub ~= "") and (row.zone .. ": " .. row.sub) or row.zone
end

local function placeTime(sec)
    return sec < 60 and "<1m" or duration(sec)
end

-- A place's gold an hour, once you've been there long enough for it to mean something.
local function placeRate(row)
    return (row.sec >= 300 and row.value > 0) and (row.value / row.sec * 3600) or nil
end

local function placesTooltip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(placeName(row))
    GameTooltip:AddLine(dayName(row.day) .. ": " .. placeTime(row.sec) .. " there.", 1, 1, 1)
    if row.kills > 0 then GameTooltip:AddLine(("%d kills."):format(row.kills), 1, 1, 1) end
    if row.value > 0 then
        local rate = placeRate(row)
        GameTooltip:AddLine("Gained about " .. C.money(row.value) .. (rate and (", " .. C.money(rate) .. " an hour.") or "."), 1, 1, 1)
    end
    GameTooltip:AddLine("Coin, and items at what they sold for when you looted them. Time away (AFK) isn't counted.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end

local function setRow(r, row)
    r.row = row
    local texts
    if tab() == "places" then
        texts = { dayName(row.day), placeName(row), placeTime(row.sec), row.kills > 0 and tostring(row.kills) or "",
            row.value > 0 and ("|cffffd100" .. C.money(row.value) .. "|r") or "|cff777777-|r", gph(placeRate(row)) }
    elseif tab() == "history" then
        texts = { date("%a %d %b %H:%M", row.start), spotPlace(row.spot), duration(row.sec), tostring(row.kills),
            "|cffffd100" .. C.money(row.value) .. "|r", gph(row.value / row.sec * 3600), tostring(row.level or "") }
    elseif tab() == "gather" then
        local names = table.concat(row.names or {}, ", ")
        texts = { place(row), names, dropsText(row), "|cffffd100" .. gph(row.expected) .. "|r" .. ((row.you or row.players) and "" or " |cff888888stats|r"),
            gph(row.you), row.players and (gph(row.players) .. " |cffaaaaaa(" .. row.playersN .. ")|r") or gph(nil),
            COLOR[row.status] .. (row.status == "ok" and "skill OK" or (row.why or "")) .. "|r" }
    elseif tab() == "dungeons" then
        texts = { row.name, row.minLevel and (row.minLevel == row.maxLevel and tostring(row.minLevel) or (row.minLevel .. "-" .. row.maxLevel)) or "",
            gph(row.you), row.players and (gph(row.players) .. " |cffaaaaaa(" .. row.playersN .. ")|r") or gph(nil),
            (row.minutes or row.playerMinutes) and (math.floor((row.minutes or row.playerMinutes) + 0.5) .. " min") or "",
            row.solo > 0 and "|cff55dd55done solo|r" or "" }
    else
        local tag = (row.you or row.players) and "" or (viewLevel and (" " .. IMAGINED .. "imagined|r") or " |cff888888stats|r")
        texts = { place(row), mobsText(row), dropsText(row), "|cffffd100" .. gph(row.expected) .. "|r" .. tag, trip(row.trip),
            viewLevel and (IMAGINED .. gph(row.theory) .. "|r") or gph(row.theory), gph(row.you),
            row.players and (gph(row.players) .. " |cffaaaaaa(" .. row.playersN .. ")|r") or gph(nil),
            COLOR[row.status] .. (row.status == "ok" and "safe" or row.status == "risky" and "risky" or "can't") .. "|r"
                .. (row.over and " |cffffaa33over-farmed|r" or (row.busy or 0) > 0 and " |cffffaa33busy|r" or "")
                .. (row.found and " |cff66ccfffound|r" or "") }
    end
    for i, c in ipairs(r.cells) do c:SetText(texts[i] or "") end
    r:Show()
end

function ns.colWidth(col)
    local saved = ns.db.settings.colW and ns.db.settings.colW[ns.db.settings.tab .. ":" .. col.key]
    return math.max(MIN_COL, saved or col.w)
end

local function visibleRows()
    return math.max(3, math.min(MAX_ROWS, math.floor((frame:GetHeight() - TOP - BOTTOM) / ROW_H)))
end

-- fit sizes the window to its columns, and the rows and text to the window.
local function fit()
    local total = 0
    for _, col in ipairs(cols()) do total = total + ns.colWidth(col) end
    local screen = UIParent.GetWidth and UIParent:GetWidth() or 0
    local width = math.max(900, total + 24)
    if screen and screen > 0 then width = math.min(width, screen) end
    frame:SetWidth(width)
    for _, fs in ipairs({ frame.line1, frame.line2, frame.footer }) do fs:SetWidth(width - 28) end
    emptyText:SetWidth(width - 120)
    for i = 1, MAX_ROWS do
        if rows[i] then rows[i]:SetWidth(width - 24) end
    end
end

local function layoutColumns()
    fit()
    local x = 12
    for i, col in ipairs(cols()) do
        local w = ns.colWidth(col)
        header[i]:ClearAllPoints()
        header[i]:SetPoint("TOPLEFT", frame, "TOPLEFT", x, HEAD_Y)
        header[i]:SetSize(w, 18)
        header[i].text:SetText(colTitle(col) .. (((ns.db.settings.sort or "worth") == col.key and col.sort) and " v" or ""))
        header[i].col = col
        header[i]:Show()
        for _, r in ipairs(rows) do
            r.cells[i]:ClearAllPoints()
            r.cells[i]:SetPoint("LEFT", r, "LEFT", x - 12 + 4, 0)
            r.cells[i]:SetWidth(w - 8)
        end
        x = x + w
    end
    for i = #cols() + 1, #header do header[i]:Hide() end
end

local function headline()
    local s = ns.viewStats()
    local dps, how = C.theoryDPS(s)
    local class = s.class and (s.class:sub(1, 1) .. s.class:sub(2):lower()) or ""
    if s.imagined then
        -- Not your stats as they are: your damage, health and armor scaled by how much tougher
        -- that level's mobs are than yours, so a mob of that level dies as fast as one of yours.
        local real = ns.readStats()
        local nowDps = C.theoryDPS(real)
        local times = (real.hp and s.hp and real.hp > 0) and s.hp / real.hp or (dps / math.max(nowDps, 1))
        local line = ("|cff66bbffShowing level %d|r (you're %d). These figures aren't your stats as they are: they imagine your %s%s geared as well for level %d as you are now for %d, with your damage, health and armor x%.1f (as much as that level's mobs have more health). That's about %d damage a second (%s) instead of your %d. Your own results are from when you were about that level.")
            :format(s.level, s.realLevel, s.spec and (s.spec .. " ") or "", class, s.level, s.realLevel, times, dps, how, nowDps)
        local all, recent = ns.share.players()
        return line, "Prices: " .. ns.priceSource() .. ". " .. ("Data from %d other players (%d in the last day)."):format(all, recent)
    end
    local who = ("Level %d %s%s"):format(s.level or 0, (s.spec and s.spec ~= "") and (s.spec .. " ") or "", class)
    local profs = ns.profsText(s)
    local line = ("%s, item level %d%s. You should deal about %d damage a second (%s)."):format(who, s.ilvl or 0,
        profs and (", " .. profs) or "", dps, how)
    if s.speedFrom and s.speed and math.abs(s.speed - 1) >= 0.02 then
        line = line .. (" |cffaaaaaa(%d%% of the stats formula, learned from %s)|r"):format(s.speed * 100 + 0.5, s.speedFrom)
    end
    -- How your real kill speed compares, from fights at about your level.
    local should, took = 0, 0
    for _, row in ipairs(data) do
        for _, m in ipairs(row.mobs or {}) do
            if m.yourTTK and m.ownKills >= 5 then
                should, took = should + m.th.ttk * m.ownKills, took + m.yourTTK * m.ownKills
            end
        end
    end
    if took > 0 then line = line .. (" You've been killing at %d%% of that speed."):format(should / took * 100) end
    local all, recent = ns.share.players()
    local sharing = ns.db.settings.share and ("Data from %d other players (%d in the last day)."):format(all, recent)
        or "|cffff7777Sharing is off|r (/ff share on)."
    return line, "Prices: " .. ns.priceSource() .. ". " .. sharing
end

-- paintRows fills the rows on screen from the list as it is, without ranking it again.
local function paintRows()
    local shown = visibleRows()
    scroll = math.max(0, math.min(scroll, #data - shown))
    for i, r in ipairs(rows) do
        local row = i <= shown and data[i + scroll]
        if row then setRow(r, row) else r:Hide() end
    end
end

function ns.refresh()
    if not frame or not frame:IsShown() then return end
    ns.refreshedAt = GetTime()
    local s = ns.viewStats()
    if levelBox and not levelBox:HasFocus() then levelBox:SetText(tostring(s.level or "")) end
    if mineButton then mineButton:SetShown(s.imagined and true or false) end
    local opts = { overhead = ns.db.settings.overhead, showUnsafe = ns.db.settings.showUnsafe, sort = ns.db.settings.sort }
    if tab() == "dungeons" then
        data = ns.rank.dungeons(ns.db, ns.char, s, ns.price)
    elseif tab() == "gather" then
        data = ns.gather.spots(ns.db, ns.char, ns.readStats(), ns.price, opts)
    elseif tab() == "history" then
        data = historyRows()
    elseif tab() == "places" then
        data = placesRows()
    else
        data = ns.rank.spots(ns.db, ns.char, s, ns.price, opts)
    end
    local a, b = headline()
    frame.line1:SetText(a)
    frame.line2:SetText(b)
    for _, t in ipairs(tabs) do
        if t.key == tab() then t:LockHighlight() else t:UnlockHighlight() end
    end
    unsafeBox:SetShown(tab() == "spots" or tab() == "gather")
    for _, w in ipairs(levelWidgets) do w:SetShown(tab() == "spots" or tab() == "dungeons") end
    if mineButton and not (tab() == "spots" or tab() == "dungeons") then mineButton:Hide() end
    unsafeBox:SetChecked(ns.db.settings.showUnsafe)
    layoutColumns()
    paintRows()
    if #data == 0 then
        emptyText:SetText(({
            dungeons = "No dungeon runs at about your level yet. Runs you do, and runs other players share, show up here.",
            gather = "No gathering spots yet. Herb and ore nodes you or other players gather show up here.",
            history = "No finished sessions yet. A session ends 5 minutes after your last kill, or when you start a new one.",
            places = "No places yet. The time you spend in each place, and what you kill and loot there, is logged here as you play.",
        })[tab()] or "Nothing here yet. Target or kill some mobs out in the world, and spots fill in as you and other players play.\nSpots you can't farm are hidden; tick the box above to see them.")
        emptyText:Show()
    else
        emptyText:Hide()
    end
    local footer = ""
    if #data > 0 and tab() == "history" then
        local today, week, todaySec = 0, 0, 0
        local day = date("%Y%m%d", time())
        for _, h in ipairs(data) do
            if date("%Y%m%d", h.start) == day then today, todaySec = today + h.value, todaySec + h.sec end
            if h.start >= time() - 7 * 86400 then week = week + h.value end
        end
        footer = ("Today: %s in %s. Last 7 days: %s. Values at the prices when each session ended."):format(C.money(today), duration(todaySec), C.money(week))
    elseif tab() == "places" then
        local sec, value, n = 0, 0, 0
        local today = date("%Y-%m-%d", time())
        for _, row in ipairs(data) do
            if row.day == today then sec, value, n = sec + row.sec, value + row.value, n + 1 end
        end
        local keep = ns.db.settings.placesKeep or 30
        footer = ("Today: %s in %d %s, %s gained. Time away (AFK) isn't counted. Kept %s; change it in Settings.")
            :format(placeTime(sec), n, n == 1 and "place" or "places", C.money(value),
                keep <= 0 and "forever" or keep == 1 and "for today only" or ("for " .. keep .. " days"))
    elseif #data > 0 then
        footer = ("%d %s, best first. Expected = by your stats until you or players like you farm there. Hover a row for details; drag column edges to resize.")
            :format(#data, ({ dungeons = "dungeons", gather = "gathering spots" })[tab()] or "spots")
    end
    if viewLevel and (tab() == "spots" or tab() == "dungeons") then
        footer = IMAGINED .. ("IMAGINED at level %d: blue figures are for you geared as well for that level as you are now, not your character as it is. Mine goes back to you.|r  "):format(viewLevel) .. footer
    end
    frame.footer:SetText(footer)
end

-- setColWidth changes a column's width (nil puts it back) and lays the window out again.
function ns.setColWidth(col, w)
    ns.db.settings.colW = ns.db.settings.colW or {}
    local key = ns.db.settings.tab .. ":" .. col.key
    ns.db.settings.colW[key] = w and math.floor(math.max(MIN_COL, math.min(600, w)) + 0.5) or nil
    if frame and frame:IsShown() then layoutColumns() end
end

-- refreshSoon refreshes the list a moment after something changed, at most once every few
-- seconds: ranking every spot is a lot of work for one frame.
local pending = false
local REFRESH_GAP = 3
function ns.refreshSoon()
    if pending or not frame or not frame:IsShown() then return end
    pending = true
    C_Timer.After(math.max(1, REFRESH_GAP - (GetTime() - (ns.refreshedAt or 0))), function()
        pending = false
        ns.refresh()
    end)
end

ns._ui = { dropsText = dropsText, spotTooltip = spotTooltip, placesRows = placesRows } -- for tests

-- Building the window ---------------------------------------------------------------------------

-- pin routes you to a spot: Polestar's arrow when it's installed, else TomTom's, and a pin on
-- your map (Route.lua).
local function pin(row)
    local x, y = where(row)
    local title = row.title or (row.guide and row.guide.area) or (row.mobs[1] and row.mobs[1].name)
    local by, pinned = ns.route.go(row.map, x, y, title, row.key)
    local routed = by and (pinned and (by .. " and your map") or by) or (pinned and "your map")
    if routed then
        local t = row.trip and (" About %d minutes away."):format(math.floor(row.trip / 60 + 0.5)) or ""
        ns.print("route to " .. place(row) .. " set on " .. routed .. "." .. t)
    end
    return routed
end
ns.routeTo = pin

-- goBest routes you to the best place you can farm now.
function ns.goBest()
    local rows = ns.rank.spots(ns.db, ns.char, ns.readStats(), ns.price, { overhead = ns.db.settings.overhead })
    if not rows[1] then
        ns.print("no farm spots for your level yet. Ride around and they'll turn up.")
        return
    end
    ns.print(("best for you: %s, about %s an hour."):format(place(rows[1]), C.money(rows[1].expected)))
    pin(rows[1])
    return rows[1]
end

local function build()
    local ok, f = pcall(CreateFrame, "Frame", "FarmForeverFrame", UIParent, "BasicFrameTemplateWithInset")
    if not ok then f = CreateFrame("Frame", "FarmForeverFrame", UIParent, "BackdropTemplate") end
    frame = f
    f:SetSize(W, ns.db.settings.winH or H)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    tinsert(UISpecialFrames, "FarmForeverFrame") -- Escape closes it
    local titleText = "FarmForever |cffaaaaaav" .. ns.VERSION .. "|r"
    if f.TitleText then
        f.TitleText:SetText(titleText)
    else
        local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        t:SetPoint("TOP", 0, -12)
        t:SetText(titleText)
        f.titleText = t
    end
    if f.SetBackdrop and not f.TitleText then
        f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32, insets = { left = 8, right = 8, top = 8, bottom = 8 } })
    end

    f.line1 = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.line1:SetPoint("TOPLEFT", 14, -32)
    f.line1:SetWidth(W - 28)
    f.line1:SetJustifyH("LEFT")
    f.line2 = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.line2:SetPoint("TOPLEFT", f.line1, "BOTTOMLEFT", 0, -4)
    f.line2:SetWidth(W - 28)
    f.line2:SetJustifyH("LEFT")

    for i, t in ipairs({ { "spots", "Farm spots" }, { "gather", "Gathering" }, { "dungeons", "Dungeons" }, { "history", "History" }, { "places", "Places" } }) do
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(104, 22)
        b:SetPoint("TOPLEFT", 12 + (i - 1) * 108, -78)
        b:SetText(t[2])
        b.key = t[1]
        b:SetScript("OnClick", function()
            ns.db.settings.tab, scroll = t[1], 0
            ns.refresh()
        end)
        tabs[i] = b
    end
    local settingsButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    settingsButton:SetSize(90, 22)
    settingsButton:SetPoint("TOPRIGHT", -14, -78)
    settingsButton:SetText("Settings")
    settingsButton:SetScript("OnClick", function() ns.openSettings() end)
    local overlayButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    overlayButton:SetSize(110, 22)
    overlayButton:SetPoint("RIGHT", settingsButton, "LEFT", -6, 0)
    overlayButton:SetText("Overlay on/off")
    overlayButton:SetScript("OnClick", function() ns.setOverlay(not ns.db.settings.overlay) end)

    unsafeBox = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    unsafeBox:SetSize(24, 24)
    unsafeBox:SetPoint("TOPLEFT", 12, BAR2_Y + 1)
    local label = unsafeBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", unsafeBox, "RIGHT", 2, 0)
    label:SetText("Show places you can't farm")
    unsafeBox:SetScript("OnClick", function(self)
        ns.db.settings.showUnsafe = self:GetChecked() and true or false
        ns.refresh()
    end)

    -- Level picker: see where to farm at another level. Type a level, use the arrows, or
    -- scroll the mouse wheel over it; "Mine" goes back to your own.
    local levelLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    levelLabel:SetPoint("TOPLEFT", 240, BAR2_Y - 5)
    levelLabel:SetText("For level")
    local down = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    down:SetSize(22, 22)
    down:SetPoint("TOPLEFT", 298, BAR2_Y)
    down:SetText("<")
    levelBox = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    levelBox:SetSize(30, 20)
    levelBox:SetPoint("LEFT", down, "RIGHT", 8, 0)
    levelBox:SetAutoFocus(false)
    levelBox:SetNumeric(true)
    levelBox:SetMaxLetters(2)
    levelBox:SetJustifyH("CENTER")
    local up = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    up:SetSize(22, 22)
    up:SetPoint("LEFT", levelBox, "RIGHT", 4, 0)
    up:SetText(">")
    mineButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    mineButton:SetSize(54, 22)
    mineButton:SetPoint("LEFT", up, "RIGHT", 4, 0)
    mineButton:SetText("Mine")
    mineButton:Hide()
    local function shown() return ns.viewStats().level or 1 end
    down:SetScript("OnClick", function() ns.setViewLevel(shown() - 1) end)
    up:SetScript("OnClick", function() ns.setViewLevel(shown() + 1) end)
    mineButton:SetScript("OnClick", function() ns.setViewLevel(nil) end)
    levelBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        ns.setViewLevel(tonumber(self:GetText()))
    end)
    levelBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        ns.refresh()
    end)
    levelBox:EnableMouseWheel(true)
    levelBox:SetScript("OnMouseWheel", function(_, delta) ns.setViewLevel(shown() + delta) end)
    levelWidgets = { levelLabel, down, levelBox, up }
    for _, w in ipairs({ down, up, levelBox, mineButton }) do
        w:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Farm spots for another level")
            GameTooltip:AddLine("Shows where to farm at the level you pick, imagining you geared as well for it as you are now. Type a level and press Enter, use the arrows, or scroll the mouse wheel here. Mine goes back to your own level.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        w:HookScript("OnLeave", function() GameTooltip:Hide() end)
    end

    for i = 1, #SPOT_COLS do
        local h = CreateFrame("Button", nil, f)
        h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        h.text:SetPoint("LEFT", 4, 0)
        h:SetScript("OnClick", function(self)
            if self.col.sort then
                ns.db.settings.sort = ns.db.settings.sort ~= self.col.key and self.col.key or nil
                ns.refresh()
            end
        end)
        h:SetScript("OnEnter", function(self)
            if self.col.tip then
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:AddLine(colTitle(self.col))
                GameTooltip:AddLine(self.col.tip, 1, 1, 1, true)
                if viewLevel and self.col.titleAt then
                    GameTooltip:AddLine(("Showing level %d: this is for you imagined at that level, geared as well for it as you are now for yours, not for your character as it is."):format(viewLevel), 0.4, 0.73, 1, true)
                end
                GameTooltip:AddLine("Click to sort by this.", 0.5, 0.8, 1)
                GameTooltip:Show()
            end
        end)
        h:SetScript("OnLeave", function() GameTooltip:Hide() end)
        -- A grip on the right edge of each heading: drag it to resize the column, double-click
        -- it to put the column back to its normal width.
        local grip = CreateFrame("Button", nil, h)
        grip:SetSize(10, 20)
        grip:SetPoint("RIGHT", h, "RIGHT", 5, 0)
        grip:SetFrameLevel(h:GetFrameLevel() + 2)
        local line = grip:CreateTexture(nil, "ARTWORK")
        line:SetColorTexture(1, 1, 1, 0.15)
        line:SetSize(1, 14)
        line:SetPoint("CENTER")
        local glow = grip:CreateTexture(nil, "HIGHLIGHT")
        glow:SetColorTexture(1, 0.82, 0, 0.5)
        glow:SetSize(3, 18)
        glow:SetPoint("CENTER")
        grip:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("Drag to resize this column. Double-click to reset it.", 1, 1, 1)
            GameTooltip:Show()
        end)
        grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
        grip:SetScript("OnMouseDown", function(self)
            local col = h.col
            local startX = GetCursorPosition() / UIParent:GetEffectiveScale()
            local startW = ns.colWidth(col)
            self:SetScript("OnUpdate", function()
                local x = GetCursorPosition() / UIParent:GetEffectiveScale()
                ns.setColWidth(col, startW + (x - startX))
            end)
        end)
        grip:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
        grip:SetScript("OnDoubleClick", function() ns.setColWidth(h.col, nil) end)
        h.grip = grip
        header[i] = h
    end

    for i = 1, MAX_ROWS do
        local r = CreateFrame("Button", nil, f)
        r:SetSize(W - 24, ROW_H)
        r:SetPoint("TOPLEFT", 12, -TOP - (i - 1) * ROW_H)
        r:Hide()
        local bg = r:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)
        local hl = r:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 0.82, 0, 0.12)
        r.cells = {}
        for c = 1, #SPOT_COLS do
            local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            r.cells[c] = fs
        end
        r:SetScript("OnEnter", function(self)
            if tab() == "dungeons" then dungeonTooltip(self, self.row)
            elseif tab() == "history" then historyTooltip(self, self.row)
            elseif tab() == "places" then placesTooltip(self, self.row)
            else spotTooltip(self, self.row) end
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetScript("OnClick", function(self)
            if tab() == "spots" or tab() == "gather" then pin(self.row) end
        end)
        rows[i] = r
    end
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta)
        scroll = scroll - delta * 3
        paintRows() -- only what's on screen: ranking every spot at each notch made scrolling stutter
    end)

    emptyText = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("TOP", 0, -180)
    emptyText:SetWidth(W - 120)

    f.footer = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.footer:SetPoint("BOTTOMLEFT", 14, 12)
    f.footer:SetWidth(W - 28)
    f.footer:SetJustifyH("LEFT")

    -- Drag the corner to make the list taller or shorter.
    if f.SetResizable then
        f:SetResizable(true)
        if f.SetResizeBounds then f:SetResizeBounds(600, TOP + BOTTOM + 3 * ROW_H, 4000, TOP + BOTTOM + MAX_ROWS * ROW_H) end
        local corner = CreateFrame("Button", nil, f)
        corner:SetSize(16, 16)
        corner:SetPoint("BOTTOMRIGHT", -4, 4)
        corner:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
        corner:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
        corner:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
        corner:SetScript("OnMouseDown", function() f:StartSizing("BOTTOM") end)
        corner:SetScript("OnMouseUp", function()
            f:StopMovingOrSizing()
            ns.db.settings.winH = math.floor(f:GetHeight() + 0.5)
            ns.refresh()
        end)
        f:SetScript("OnSizeChanged", function() ns.refreshSoon() end)
    end

    f:SetScript("OnShow", function() ns.refresh() end)
    -- New loot, shares and trip times refresh it as they come (refreshSoon); this catches the rest.
    C_Timer.NewTicker(30, function() ns.refresh() end)
end

function FarmForever_Toggle()
    if not frame then build() end
    if frame:IsShown() then frame:Hide() else frame:Show() end
end

-- Slash commands ------------------------------------------------------------------------------------

SLASH_FARMFOREVER1 = "/ff"
SLASH_FARMFOREVER2 = "/farmforever"
SlashCmdList.FARMFOREVER = function(msg)
    local cmd, arg = (msg or ""):lower():match("^(%S*)%s*(.-)$")
    if cmd == "share" and (arg == "on" or arg == "off") then
        ns.share.setSharing(arg == "on")
        ns.print("sharing with other players is " .. arg .. ".")
    elseif cmd == "vendor" then
        ns.db.settings.vendorOnly = not ns.db.settings.vendorOnly
        ns.prices.forget()
        ns.print(ns.db.settings.vendorOnly and "counting vendor prices only." or "counting auction house prices.")
    elseif cmd == "overhead" and tonumber(arg) then
        ns.db.settings.overhead = math.max(0, math.min(60, tonumber(arg)))
        ns.print(("counting %d seconds per kill for looting and walking to the next mob."):format(ns.db.settings.overhead))
    elseif cmd == "settings" or cmd == "options" or cmd == "config" then
        ns.openSettings()
    elseif cmd == "overlay" then
        ns.setOverlay(not ns.db.settings.overlay)
    elseif cmd == "elites" or cmd == "elite" then
        ns.setElites(not ns.db.settings.elites)
        ns.print(ns.db.settings.elites and "elite mobs are included when you can handle them." or "elite mobs are left out.")
    elseif cmd == "clickthrough" or cmd == "click" then
        ns.setOverlayClickThrough(not ns.db.settings.overlayClickThrough)
        ns.print(ns.db.settings.overlayClickThrough and "the overlay now lets clicks through to the game; hold Alt to use it."
            or "the overlay takes clicks again.")
    elseif cmd == "new" then
        ns.resetSession()
        ns.print("new session started.")
    elseif cmd == "export" or cmd == "code" then
        ns.showCode("export")
    elseif cmd == "import" then
        ns.showCode("import")
    elseif cmd == "minimap" then
        ns.setMinimapButton(not ns.db.settings.minimapButton)
    elseif cmd == "check" then
        ns.showCheck()
    elseif cmd == "go" or cmd == "best" then
        ns.goBest()
    elseif cmd == "help" then
        ns.print("/ff opens the window. /ff check: what works on this game client. /ff export and /ff import: swap data as a code. /ff minimap: show or hide the minimap button. /ff go: route to your best farm spot (with TomTom's arrow when installed). /ff settings: all the options. /ff elites: include elite mobs or leave them out. /ff overlay: show or hide the overlay. /ff clickthrough: let clicks go through the overlay (hold Alt to use it). /ff new: start a new session. /ff share on|off: share data with other players. /ff vendor: switch between auction house and vendor prices. /ff overhead <seconds>: time per kill spent looting and walking (now " .. ns.db.settings.overhead .. ").")
    else
        FarmForever_Toggle()
    end
end

-- suggest mentions in chat when somewhere you can farm now pays clearly better than where you
-- farmed last, after a level up or a gear change.
local lastSuggested = 0
function ns.suggest()
    if not ns.db.settings.suggest or time() - lastSuggested < 600 then return end
    local s = ns.readStats()
    local rows = ns.rank.spots(ns.db, ns.char, s, ns.price, { overhead = ns.db.settings.overhead })
    local best = rows[1]
    if not best then return end
    local session = ns.char.session or ns.char.lastSession
    local now = 0
    if session then
        local value = session.coin
        for id, q in pairs(session.items) do value = value + q * ns.price(id) end
        now = value / math.max(60, session.last - session.start) * 3600
    end
    if best.expected > now * 1.25 then
        lastSuggested = time()
        ns.print(("at level %d you could make about %s an hour at %s. /ff for more."):format(s.level or 0,
            C.money(best.expected), place(best)))
    end
end

-- announceFound says in chat when other players have discovered a spot you can farm that
-- beats the best of the rest, at most once an hour and once a week for each spot.
function ns.announceFound(rows)
    local st = ns.db.settings
    if not st.announce then return end
    local now = time()
    if now - (ns.db.announcedAt or 0) < 3600 then return end
    rows = rows or ns.rank.spots(ns.db, ns.char, ns.readStats(), ns.price, { overhead = st.overhead })
    local best = 0
    for _, r in ipairs(rows) do
        if not r.found and r.status == "ok" and r.worth then best = math.max(best, r.worth) end
    end
    ns.db.announced = ns.db.announced or {}
    for _, r in ipairs(rows) do
        if r.found and r.status == "ok" and r.worth and r.worth > best * 1.1 and now - (ns.db.announced[r.key] or 0) > 7 * 86400 then
            ns.db.announced[r.key], ns.db.announcedAt = now, now
            ns.print(("players found a spot you can farm: %s, about %s an hour (%d player%s like you made %s). /ff to see it."):format(
                place(r), C.money(r.worth), r.playersN, r.playersN == 1 and "" or "s", C.money(r.players)))
            return r
        end
    end
end

function ns.loaded()
    ns.share.start()
    ns.buildSettings()
    C_Timer.After(3, function()
        ns.readStats()
        if ns.db.settings.overlay then ns.setOverlay(true) end
        if ns.db.settings.minimapButton then ns.setMinimapButton(true) end
    end)
    -- Looked at only when other players' data has come in since, so it costs nothing otherwise.
    C_Timer.NewTicker(120, function()
        if ns.crowdChanged and ns.db.settings.announce and not ns.call(InCombatLockdown)
            and time() - (ns.db.announcedAt or 0) >= 3600 then
            ns.crowdChanged = false
            ns.announceFound()
        end
    end)
end

ns.on("PLAYER_LEVEL_UP", function() C_Timer.After(5, ns.suggest) end)
