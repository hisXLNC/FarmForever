-- UI: the FarmForever window (/ff), listing farm spots and dungeons best first.

local _, ns = ...
local C = ns.calc

local ROW_H, MAX_ROWS = 22, 40
local W, H = 920, 520            -- starting size; the width follows the columns, the height is yours
local TOP, BOTTOM = 206, 34      -- room above the list and below it
local HEAD_Y, BAR2_Y = -184, -154  -- column headings, and the row of search and filters
local CARD_Y, CARD_H = -104, 42    -- the summary cards under the tabs
local MIN_COL = 36
local R_RARE_KILLS = 50 -- kills counted on WoW: Forever before a drop never seen counts as rare
local frame, rows, header, scroll, tabs, unsafeBox, emptyText = nil, {}, {}, 0, {}, nil, nil
local data = {}
local ranked = {}         -- the list before a click on a heading sorted it: best first
local raw = {}            -- the list as ranked, before search and filters
local search = ""         -- what's typed in the search box, lower case
local cards, filterWidgets, rangeButtons, searchBox = {}, {}, {}, nil
local classButtons = {}
local frameW = W
local barX, barW, barMax  -- where the bar column is, and what a full bar stands for
local finish
local viewLevel           -- the level the window shows farming for; nil is your own
local levelBox, mineButton, levelLabel
local viewSkill           -- the gathering skill the Gathering tab shows spots for; nil is your own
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

-- Gathering skill: your own Mining or Herbalism (the higher), or the one you picked to see what
-- opens up at it.
local function ownSkill()
    local p = ns.readStats().profs or {}
    return math.max(p.Mining or 0, p.Herbalism or 0, 1)
end

-- viewProfs is what the skill you picked stands for: the gathering professions you have. Only
-- with neither Mining nor Herbalism is it both, to see what either would open up.
local function viewProfs()
    local p, list = ns.readStats().profs or {}, {}
    for _, prof in ipairs({ "Mining", "Herbalism" }) do
        if p[prof] then list[#list + 1] = prof end
    end
    return #list > 0 and list or { "Mining", "Herbalism" }
end

-- gatherStats is your character for the Gathering tab: as you are, or imagined with your
-- gathering professions at the skill you picked.
local function gatherStats()
    local s = ns.readStats()
    if not viewSkill then return s end
    local g = {}
    for k, v in pairs(s) do g[k] = v end
    g.profs = {}
    for k, v in pairs(s.profs or {}) do g.profs[k] = v end
    for _, prof in ipairs(viewProfs()) do g.profs[prof] = viewSkill end
    return g
end

-- maxSkill is as far as the skill picker goes: the most skill any node in the game database
-- needs (to the 25 above it), as nothing more opens up past that.
local function maxSkill()
    local profs, top = {}, 0
    for _, prof in ipairs(viewProfs()) do profs[prof] = true end
    for _, o in pairs(ns.data and ns.data.objects or {}) do
        if o[2] and profs[o[2]] and (o[3] or 0) > top then top = o[3] end
    end
    if top == 0 then top = 300 end
    return math.max(math.ceil(top / 25) * 25, ownSkill())
end
ns.maxViewSkill = maxSkill

function ns.setViewSkill(skill)
    if skill then skill = math.max(1, math.min(maxSkill(), math.floor(skill))) end
    viewSkill, scroll = skill, 0
    ns.refresh()
end

-- needsText is the skill a gathering spot needs: green when you have it, red when you don't.
local function needsText(row)
    local profs = gatherStats().profs or {}
    local names = {}
    for prof in pairs(row.needs or {}) do names[#names + 1] = prof end
    table.sort(names)
    local parts = {}
    for _, prof in ipairs(names) do
        local need = row.needs[prof]
        parts[#parts + 1] = ((profs[prof] or 0) >= need and "|cff55dd55" or "|cffff5555") .. prof .. " " .. need .. "|r"
    end
    return #parts > 0 and table.concat(parts, ", ") or "|cff777777-|r"
end

function ns.setViewLevel(level)
    local mine = ns.stats().level
    if level then level = math.max(1, math.min(maxLevel(), math.floor(level))) end
    if level == mine then level = nil end
    viewLevel, scroll = level, 0
    ns.refresh()
end

local STAR_COL = { key = "star", title = "", w = 24, tip = "Click a row's star to keep that spot at the top of the list. Right-click a row to star it, hide it or route there." }
local SPOT_COLS = {
    STAR_COL,
    { key = "place", title = "Place", w = 190 },
    { key = "mobs", title = "Mobs", w = 150 },
    { key = "drops", title = "Main drops", w = 270, tip = "The items that make most of the money here, with what each sells for on the auction house now (from your scan, other players' scans, or another price addon you have loaded, whichever is newest). Grey prices are vendor prices: no auction house price is known yet, or the vendor pays more.\n\n|cffffaa333 listed|r: few are for sale, so it may sell slowly or for less.\n|cff8888886d old|r: the price hasn't been seen for that long (set how old counts in Settings).\n\nHover a row for drop chances and price trends." },
    { key = "worth", title = "Expected", w = 120, tip = "The best guess of what you'll make an hour here, and what the list is ranked by.\n\nUntil someone has farmed here it's the same as 'By your stats' (marked 'stats'). Once you or players like you farm here, it moves towards what was actually made: the more time farmed, the more the real results count, and your own time counts double. The trip there is allowed for when Polestar can time it." },
    { key = "xp", title = "XP/h", w = 75, xpOnly = true, tip = "The experience you should get an hour here, without the rested bonus (which is on top). Click to list the spots by it.\n\nIt comes from the same kills an hour as the gold, and what a mob of its level gives at yours. That starts from the original game's formula, and is corrected by what your own kills give once 20 of them were counted. Once you farm here, it moves towards what you really got. Kills in a group don't count." },
    { key = "both", title = "Gold+XP", w = 75, xpOnly = true, tip = "Gold and experience together, out of 100: how close this spot comes to the best gold and to the best experience of the places you can farm, half each. Click to list the spots by it: best while levelling when you want both." },
    { key = "trip", title = "Trip", w = 60, tip = "How long it takes to get there from where you are, by Polestar's travel planner (flight paths and boats included). Needs Polestar." },
    { key = "theory", title = "By your stats", titleAt = "By stats at %d", w = 95, tip = "Worked out from your character alone: how fast your level, gear and spec should kill these mobs, how much resting that needs, the time to loot and walk to the next one, and what they drop at today's prices. Never changes because of what anyone actually made.\n\nWhere the mobs come back too slowly to keep you busy for an hour, it's worked out as a |cff66ccffloop|r with the spots next to it that are no more dangerous for you: you clear this one, then the best of those, and come back. Hover the row to see what the loop takes in." },
    { key = "you", title = "You made", w = 80, tip = "What you actually made an hour here, at about your current level." },
    { key = "players", title = "Players like you", w = 110, tip = "What players of about your level and gear made an hour here (the middle of them)." },
    { key = "status", title = "For you", titleAt = "At level %d", w = 120, tip = "Whether you can farm here, judged against your character (or, when you pick another level, against you imagined at it):\n\n|cff55dd55safe|r: the mobs are at most 1 level above you, not elites, die in under a minute, and cost you less than 60% of your health each.\n|cffffaa33risky|r: 2 levels above you, or each kill costs most of your health, or players like you sometimes die there.\n|cffff5555can't|r: 3+ levels above you, elites (unless 'Include elite mobs' is ticked in Settings; then they're risky until you're 3 levels above them), would likely kill you, take over a minute each, or players like you often die there (hidden unless you tick 'Show places you can't farm').\n\nHealth cost uses your health and armor against the mobs' level. Hover a row for the reason." },
}
local GATHER_COLS = {
    STAR_COL,
    { key = "place", title = "Place", w = 190 },
    { key = "nodes", title = "Nodes", w = 170 },
    { key = "drops", title = "Main drops", w = 230, tip = "What a node there gives, with auction house prices (white) or vendor prices (grey)." },
    { key = "worth", title = "Expected", w = 120, tip = "The best guess of what you'll make an hour gathering here. Until someone gathers here it's worked out from the game database: how many nodes are up at a time and so how far apart they are, how fast you ride between them (as fast as the addon has seen you ride; on foot until then), how fast they come back, and what a node gives at today's prices.\n\nA spot's nodes rarely keep you busy for an hour, so it's worked out as a |cff66ccffloop|r with the spots up to two away that you have the skill for. Hover the row to see what the loop takes in." },
    { key = "you", title = "You made", w = 80 },
    { key = "players", title = "Players", w = 100, tip = "What other FarmForever players made an hour gathering here (the middle of them)." },
    { key = "needs", title = "Skill needed", w = 120, tip = "The most skill a node there needs. Green when you have it, red when you don't. Set 'If skill were' above to see what opens up at another skill, and tick 'Show can't farm' to list the spots beyond yours." },
    { key = "status", title = "For you", w = 130, tip = "Whether your Herbalism or Mining skill is high enough for the nodes there." },
}
local HISTORY_COLS = {
    { key = "when", title = "When", w = 130 },
    { key = "place", title = "Where", w = 260 },
    { key = "time", title = "Time", w = 80 },
    { key = "kills", title = "Kills", w = 60 },
    { key = "gold", title = "Made", w = 100 },
    { key = "gph", title = "Per hour", w = 100 },
    { key = "bar", title = "", w = 120 },
    { key = "level", title = "Level", w = 60 },
}
local PLACES_COLS = {
    { key = "day", title = "Day", w = 100 },
    { key = "place", title = "Place", w = 300 },
    { key = "time", title = "Time there", w = 90, tip = "Time you spent there that day. Time away (AFK) isn't counted." },
    { key = "bar", title = "", w = 130 },
    { key = "kills", title = "Kills", w = 60 },
    { key = "gold", title = "Gained", w = 110, tip = "The coin you looted there, plus the items at what they sold for when you looted them." },
    { key = "gph", title = "Per hour", w = 100 },
}
local DUNGEON_COLS = {
    { key = "name", title = "Dungeon", w = 210, tip = "Every dungeon, judged as a farm for you alone. Runs you or others did in a group are listed apart, marked 'group'." },
    { key = "levels", title = "Mobs", w = 60, tip = "The levels of the mobs inside. For a group's runs, the levels of the players who did them." },
    { key = "drops", title = "Main drops", w = 250, tip = "The items that make most of the money in a run, with auction house prices (white) or vendor prices (grey)." },
    { key = "worth", title = "Expected", w = 120, tip = "What you should make an hour running it alone, over and over. Until someone has it's worked out (marked 'stats'): every mob in there you can kill, with its health, damage and loot from the game database, how many come at you at once, resting, and the way out and back in. Bosses' soulbound gear counts at vendor price. The game lets you into 5 new dungeons an hour, so a short one can't make more than 5 runs' worth.\n\nOnce you or players like you run it alone, it moves towards what was really made." },
    { key = "run", title = "Per run", w = 80, tip = "What one run makes: yours, or the middle of players like you, or as worked out." },
    { key = "time", title = "Run time", w = 70, tip = "How long one run takes: yours, or the middle of players like you, or as worked out." },
    { key = "you", title = "You made", w = 80, tip = "What you made an hour there, at about your current level." },
    { key = "players", title = "Players like you", w = 110, tip = "What players of about your level and gear made an hour there (the middle of them)." },
    { key = "status", title = "Alone", titleAt = "Alone at %d", w = 110, tip = "Whether you can do it alone:\n\n|cff55dd55safe|r: you should manage all of it.\n|cffffaa33risky|r: some of it is too much for you, or will hurt. Hover the row to see what.\n|cffff5555can't|r: most of it is too much for you (tick 'Show can't farm' to list these).\n\nIt goes by your health, armor and damage against its mobs as they come, several at a time. It doesn't know about doors that need a key, or tricks of your class." },
}
-- Class farms: what players of each class have found to farm alone, from their own guides.
local CHEESE_COLS = {
    { key = "name", title = "Dungeon", w = 180 },
    { key = "class", title = "Class", w = 80, tip = "The class it takes. Pick another above the list." },
    { key = "title", title = "How", w = 250, tip = "The trick, in a few words. Hover the row for the steps; click it for the link to the player's own guide." },
    { key = "most", title = "Expect", w = 80, tip = "What most players should make an hour: Forever Stacks' estimate, from the drop chances, mid-December prices and how fast players really do it. It isn't worked out for you. '-' means nobody has checked it." },
    { key = "gold", title = "Best claimed", w = 110, tip = "The most the guide's own player says it makes: a good hour, usually near the best gear and with world buffs. Don't count on it." },
    { key = "time", title = "Run time", w = 70, tip = "How long they say one run takes. The game lets you into 5 new dungeons an hour, so runs under 12 minutes gain nothing." },
    { key = "by", title = "From", w = 170, tip = "Whose guide it's from, and when they posted it. Older ones may have changed since." },
    { key = "status", title = "Your level", w = 100, tip = "Whether you have the level it's done from. Most also need gear or a spec: hover the row." },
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
        local bits = { w.from or "auction house", (w.from == ns.prices.USUAL and "" or "listed ") .. C.money(w.ah), "5% cut off" }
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
        parts[#parts + 1] = shortName(d.id, #row.main == 1 and 22 or 12) .. " " .. priceText(d.id) .. ns.prices.mark(d.id)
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

-- luckText names the best rare drop that's mostly left out of the gold an hour.
local function luckText(luck)
    local h = luck.hours
    return ("With luck: %s (%s), about 1 in %s hours. Mostly left out of the gold an hour, as most hours see none."):format(
        ns.itemName(luck.id), C.money(ns.price(luck.id)), h < 10 and ("%.0f"):format(math.max(2, h)) or math.floor(h / 5 + 0.5) * 5)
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
    if row.luck then
        GameTooltip:AddLine(luckText(row.luck), 0.6, 0.8, 0.6, true)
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
    if row.gather and row.up and row.up > 0 then
        GameTooltip:AddLine(("About %d node%s up here for you at a time (other players get to half), about %ds each with the way between them, and they come back fast enough for %d an hour."):format(
            row.up + 0.5, row.up < 1.5 and " is" or "s are", row.secs + 0.5, row.cap + 0.5), 0.8, 0.8, 0.8, true)
    end
    if row.loop then
        local names, seen = {}, { [place(row)] = true }
        for i = 2, #row.loop do
            local name = spotPlace(row.loop[i].key)
            if not seen[name] then seen[name], names[#names + 1] = true, name end
        end
        local n = #row.loop - 1
        GameTooltip:AddLine(("Loop: what's here keeps you busy about %d minutes of an hour, so it's worked out with %s around it%s. The loop should make about %s an hour, against %s staying in this spot."):format(
            row.cell.time / 60 + 0.5, n == 1 and "the spot" or ("the " .. n .. " spots"),
            #names > 0 and (" (" .. table.concat(names, "; ", 1, math.min(3, #names)) .. (#names > 3 and "; ..." or "") .. ")") or "",
            C.money(row.theory), C.money(row.alone)), 0.4, 0.8, 1, true)
    elseif row.partOf then
        GameTooltip:AddLine(("Part of the loop around %s. This is what it makes on its own."):format(spotPlace(row.partOf)), 0.4, 0.8, 1, true)
    end
    if row.xp then
        local best = row.mobs[1]
        GameTooltip:AddLine(("Experience: about %s an hour%s%s. The rested bonus is on top."):format(C.xpText(row.xp),
            best and best.xp and best.xp > 0 and (", " .. math.floor(best.xp + 0.5) .. " a kill") or "",
            row.youXp and (" (you got " .. C.xpText(row.youXp) .. ")") or ""), 0.75, 0.6, 1, true)
    end
    if row.rep then
        GameTooltip:AddLine(("Killing these costs you standing with %s."):format(row.rep), 1, 0.67, 0.2, true)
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
    GameTooltip:AddLine(row.name .. (row.group and " (in a group)" or ""))
    if row.farm then
        if imaginedNote() then GameTooltip:AddLine(imaginedNote(), 0.4, 0.73, 1, true) end
        if row.status ~= "ok" then
            GameTooltip:AddLine((row.status == "no" and "You can't do it alone: " or "Careful: ") .. (row.why or "") .. ".", 1, row.status == "no" and 0.33 or 0.67, 0.2, true)
        end
        if row.theory then
            GameTooltip:AddLine(("By your stats: %s, killing %d of its %d mobs%s."):format(gph(row.theory), row.able + 0.5, row.total + 0.5,
                row.capped and ", at 5 runs an hour (the most the game allows)" or ""), 1, 1, 1, true)
        end
        -- The mobs there are most of, and the ones you can't kill.
        local list = {}
        for _, m in ipairs(row.mobs) do list[#list + 1] = m end
        table.sort(list, function(a, b) return a.count > b.count or (a.count == b.count and a.npc < b.npc) end)
        local shown, left = 0, 0
        for _, m in ipairs(list) do
            if shown < 6 or (m.status == "no" and shown < 12) then
                shown = shown + 1
                GameTooltip:AddDoubleLine(("  %s%s|r x%d"):format(COLOR[m.status], m.name, m.count + 0.5),
                    ("%ds, %d%% of your health a pull, %s"):format(m.ttk + 0.5, m.share * 100 + 0.5, C.money(m.perKill)), 1, 1, 1, 0.8, 0.8, 0.8)
            else
                left = left + 1
            end
        end
        if left > 0 then GameTooltip:AddLine(("  and %d more kinds"):format(left), 0.6, 0.6, 0.6) end
        if row.main and #row.main > 0 then
            GameTooltip:AddLine("A run drops about:", 1, 0.82, 0)
            for _, d in ipairs(row.main) do
                GameTooltip:AddDoubleLine(("  %.1fx %s"):format(d.per, ns.itemName(d.id)), C.money(d.value), 1, 1, 1, 0.8, 0.8, 0.8)
            end
        end
        if row.luck then GameTooltip:AddLine(luckText(row.luck), 0.6, 0.8, 0.6, true) end
    end
    if row.runs > 0 then GameTooltip:AddLine(("You: %d runs at about your level, %s."):format(row.runs, gph(row.you)), 1, 1, 1) end
    if row.playersN > 0 then
        GameTooltip:AddLine(("%d players like you: %s, about %d minutes a run."):format(row.playersN, gph(row.players), row.playerMinutes or 0), 1, 1, 1)
    end
    local class = ns.readStats().class
    if not row.group and class then
        for _, c in ipairs(ns.cheese.of(row.iid, row.wing, class)) do
            GameTooltip:AddLine(("%ss farm this from level %d: %s%s. See Class farms."):format(ns.cheese.className(class, true), c.level,
                c.part and (c.part .. ", ") or "", c.title), 0.5, 0.8, 1, true)
        end
    end
    GameTooltip:AddLine("Gold per hour counts coin and items looted inside, at auction house prices.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end

local function cheeseTooltip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(ns.cheese.place(row.farm) .. ": " .. row.farm.title)
    for _, l in ipairs(ns.cheese.text(row.farm)) do GameTooltip:AddLine(l[1], l[2], l[3], l[4], true) end
    GameTooltip:AddLine("Click for this in a window, with the link to the whole guide.", 0.5, 0.8, 1, true)
    GameTooltip:Show()
end

-- cheeseClass is the class whose farms are listed: the one picked, else yours.
local function cheeseClass() return ns.db.settings.cheeseClass or ns.readStats().class or "ALL" end
local function cheeseRows()
    local side = ns.call(UnitFactionGroup, "player")
    return ns.cheese.rows(cheeseClass(), ns.readStats().level or 1, side ~= "Neutral" and side or nil)
end

-- Filling the window ----------------------------------------------------------------------------

local COLS = { spots = SPOT_COLS, gather = GATHER_COLS, dungeons = DUNGEON_COLS, cheese = CHEESE_COLS, history = HISTORY_COLS, places = PLACES_COLS }
local function tab() return COLS[ns.db.settings.tab] and ns.db.settings.tab or "spots" end
-- Experience columns show only while there's experience to get.
local SPOT_COLS_CAPPED = {}
for _, col in ipairs(SPOT_COLS) do
    if not col.xpOnly then SPOT_COLS_CAPPED[#SPOT_COLS_CAPPED + 1] = col end
end
local function givesXP() return (viewLevel or ns.stats().level or 1) < C.MAX_LEVEL end
local function cols()
    local list = COLS[tab()]
    if list == SPOT_COLS and not givesXP() then return SPOT_COLS_CAPPED end
    return list
end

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

-- Each day starts with a row of its totals. With a range ("today", "week"), only those days.
local function placesRows(range)
    local list, days = {}, {}
    local from = range == "today" and date("%Y-%m-%d", time()) or range == "week" and date("%Y-%m-%d", time() - 6 * 86400) or ""
    for day in pairs(ns.char.places or {}) do
        if day >= from then days[#days + 1] = day end
    end
    table.sort(days, function(a, b) return a > b end)
    for _, day in ipairs(days) do
        local here = {}
        local total = { day = day, total = true, n = 0, sec = 0, kills = 0, value = 0 }
        for _, e in pairs(ns.char.places[day]) do
            if e.sec >= 30 or (e.kills or 0) > 0 or (e.value or 0) > 0 then
                here[#here + 1] = { day = day, zone = e.zone, sub = e.sub, sec = e.sec, kills = e.kills or 0, value = e.value or 0 }
                total.n, total.sec = total.n + 1, total.sec + e.sec
                total.kills, total.value = total.kills + (e.kills or 0), total.value + (e.value or 0)
            end
        end
        table.sort(here, function(a, b) return a.sec > b.sec end)
        if #here > 0 then list[#list + 1] = total end
        for _, row in ipairs(here) do list[#list + 1] = row end
    end
    return list
end

local function placeName(row)
    if row.total then return dayName(row.day) end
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
    GameTooltip:AddLine(row.total and (("%d %s, %s in all."):format(row.n, row.n == 1 and "place" or "places", placeTime(row.sec)))
        or (dayName(row.day) .. ": " .. placeTime(row.sec) .. " there."), 1, 1, 1)
    if row.kills > 0 then GameTooltip:AddLine(("%d kills."):format(row.kills), 1, 1, 1) end
    if row.value > 0 then
        local rate = placeRate(row)
        GameTooltip:AddLine("Gained about " .. C.money(row.value) .. (rate and (", " .. C.money(rate) .. " an hour.") or "."), 1, 1, 1)
    end
    GameTooltip:AddLine("Coin, and items at what they sold for when you looted them. Time away (AFK) isn't counted.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end

-- Stars and hidden spots ---------------------------------------------------------------------

local STAR = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1"
local function marks()
    ns.char.stars = ns.char.stars or {}
    ns.char.hidden = ns.char.hidden or {}
    return ns.char.stars, ns.char.hidden
end

-- starText is the star at the start of a row: gold when the spot is starred, faint when not.
function ns.starText() return "" end -- the star is a picture on the row, drawn in setRow

local function paintStar(r, row)
    if not r.star then return end
    if (tab() == "spots" or tab() == "gather") and row.key then
        local on = marks()[row.key] and true or false
        r.star:SetDesaturated(not on)
        r.star:SetAlpha(on and 1 or 0.28)
        r.star:Show()
    else
        r.star:Hide()
    end
end

function ns.toggleStar(key)
    local stars = marks()
    stars[key] = (not stars[key]) or nil
    if finish then finish() end
end

function ns.hideSpot(key)
    local stars, hidden = marks()
    hidden[key], stars[key] = true, nil
    if finish then finish() end
end

-- A spot that's too crowded is hidden for a while: hidden[key] is then the time it comes back.
ns.CROWDED_HOURS = 2
function ns.crowdedSpot(key)
    local _, hidden = marks()
    hidden[key] = time() + ns.CROWDED_HOURS * 3600
    if finish then finish() end
    if ns.overlayRefresh then ns.overlayRefresh() end
end

-- isHidden says whether a spot is hidden now, and forgets the ones whose time is up.
function ns.isHidden(key)
    local _, hidden = marks()
    local v = hidden[key]
    if type(v) == "number" and v <= time() then hidden[key], v = nil, nil end
    return v and true or false
end

function ns.unhideAll()
    local n = ns.hiddenCount()
    ns.char.hidden = {}
    if finish then finish() end
    if ns.overlayRefresh then ns.overlayRefresh() end
    return n
end

function ns.hiddenCount()
    local n, keys = 0, {}
    for key in pairs(select(2, marks())) do keys[#keys + 1] = key end
    for _, key in ipairs(keys) do
        if ns.isHidden(key) then n = n + 1 end
    end
    return n
end

local function plain(text)
    return ((text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")):lower()
end

-- matches says whether a spot has what's typed in the search box: in its place, its mobs or
-- nodes, or what they drop.
local function matches(row, q)
    if plain(place(row)):find(q, 1, true) then return true end
    for _, m in ipairs(row.mobs or {}) do
        if m.name and m.name:lower():find(q, 1, true) then return true end
    end
    for _, n in ipairs(row.names or {}) do
        if n:lower():find(q, 1, true) then return true end
    end
    for _, d in ipairs(row.main or {}) do
        if plain(ns.itemName(d.id)):find(q, 1, true) then return true end
    end
    if row.guide and plain((row.guide.mobs or "") .. " " .. (row.guide.area or "")):find(q, 1, true) then return true end
    return false
end

-- filtered is the ranked list as the search box and the filters leave it: hidden spots out,
-- starred ones first, the rest in the order they were ranked.
local function filtered(list)
    local st = ns.db.settings
    local stars = marks()
    local map = st.zoneOnly and ns.whereAmI() or nil
    local top, rest = {}, {}
    for _, row in ipairs(list) do
        local key = row.key
        if not ns.isHidden(key)
            and not (st.safeOnly and row.status ~= "ok")
            and not (map and row.map ~= map)
            and not (st.starredOnly and not stars[key])
            and (search == "" or matches(row, search)) then
            if stars[key] then top[#top + 1] = row else rest[#rest + 1] = row end
        end
    end
    for _, row in ipairs(rest) do top[#top + 1] = row end
    return top
end
ns.filterSpots = filtered

-- Sorting by a column -------------------------------------------------------------------------
-- What each column sorts by: a number or a piece of text for a row. Any column listed here
-- can be clicked: once for its natural order (numbers biggest first, text A to Z), again for
-- the other way round, and a third time to go back to the ranking.
local STATUS_ORDER = { ok = 3, risky = 2, no = 1 }
local function topNeed(row)
    local most
    for _, need in pairs(row.needs or {}) do most = math.max(most or 0, need) end
    return most
end
local function byPlace(row) return plain(place(row)) end
local function byDrops(row) return row.main and row.main[1] and plain(ns.itemName(row.main[1].id)) or nil end
local function byStatus(row) return STATUS_ORDER[row.status] end
local function rate(row) return (row.sec or 0) > 0 and row.value / row.sec * 3600 or nil end
local SORTS = {
    spots = {
        place = byPlace, mobs = function(row) return plain(mobsText(row)) end, drops = byDrops,
        worth = function(row) return row.worth or row.expected end,
        xp = function(row) return givesXP() and row.xp or nil end, both = function(row) return givesXP() and row.both or nil end, trip = function(row) return row.trip end,
        theory = function(row) return row.theory end, you = function(row) return row.you end,
        players = function(row) return row.players end, status = byStatus,
    },
    gather = {
        place = byPlace, nodes = function(row) return plain(table.concat(row.names or {}, ", ")) end, drops = byDrops,
        worth = function(row) return row.expected end, you = function(row) return row.you end,
        players = function(row) return row.players end, needs = topNeed, status = byStatus,
    },
    dungeons = {
        name = function(row) return plain(row.name) end, levels = function(row) return row.minLevel or row.ranLow end,
        drops = byDrops, worth = function(row) return row.expected end, status = byStatus,
        you = function(row) return row.you end, players = function(row) return row.players end,
        run = function(row) return row.perRun end, time = function(row) return row.minutes end,
    },
    cheese = {
        name = function(row) return ns.cheese.place(row.farm) end, class = function(row) return row.farm.class end,
        title = function(row) return row.farm.title end, gold = function(row) return ns.cheese.mid(row.farm) end,
        most = function(row) return row.farm.most end, time = function(row) return row.farm.run end,
        by = function(row) return row.farm.day end, status = function(row) return row.farm.level end,
    },
    history = {
        when = function(row) return row.start end, place = function(row) return plain(spotPlace(row.spot)) end,
        time = function(row) return row.sec end, kills = function(row) return row.kills end,
        gold = function(row) return row.value end, gph = rate, bar = rate, level = function(row) return row.level end,
    },
    -- Places stay grouped by day: Day orders the days, the others order the places in each.
    places = {
        day = function(row) return row.day end, place = function(row) return plain(placeName(row)) end,
        time = function(row) return row.sec end, bar = function(row) return row.sec end,
        kills = function(row) return row.kills end, gold = function(row) return row.value end, gph = placeRate,
    },
}
-- These read best smallest first: the nearest spot, the lowest level, the least skill.
local SMALL_FIRST = { trip = true, levels = true, needs = true }

local function sortState()
    local all = ns.db.settings.sortBy
    local st = type(all) == "table" and all[tab()] or nil
    if st and SORTS[tab()][st.key] then return st end
end

-- sortBy is a click on a column's heading.
function ns.sortBy(key)
    if not SORTS[tab()][key] then return end
    if type(ns.db.settings.sortBy) ~= "table" then ns.db.settings.sortBy = {} end
    local st = sortState()
    if not st or st.key ~= key then
        ns.db.settings.sortBy[tab()] = { key = key }
    elseif not st.flip then
        st.flip = true
    else
        ns.db.settings.sortBy[tab()] = nil
    end
    scroll = 0
    if finish then finish() end
end

-- sorts says whether the tab that's showing can be sorted by a column.
function ns.sorts(key) return SORTS[tab()][key] ~= nil end

-- sortMark is what a heading shows when the list is sorted by it.
local function sortMark(col)
    local st = sortState()
    if not st then
        return col.key == "worth" and " v" or ""
    end
    if st.key ~= col.key then return "" end
    return st.up and " ^" or " v"
end

-- sorted puts a list in the order of the column picked, keeping the order it came in where
-- two rows are the same. Rows with nothing in that column go last either way; starred spots
-- stay on top, and each day of the places log stays together under its totals.
local function sorted(list)
    local st = sortState()
    if not st then return list end
    local value = SORTS[tab()][st.key]
    local t = tab()
    local stars = (t == "spots" or t == "gather") and marks() or nil
    local at, vals, group, out = {}, {}, {}, {}
    local up -- smallest first?
    for i, row in ipairs(list) do
        at[row], out[i] = i, row
        local v = value(row)
        if v == "" then v = nil end
        vals[row] = v
        if up == nil and v ~= nil then
            up = type(v) == "string" or SMALL_FIRST[st.key] or false
            if st.flip then up = not up end
        end
    end
    st.up = up or false
    if t == "places" then
        -- Each day is a group: its number is where the day comes, its totals row is first in it.
        local days, order = {}, {}
        for _, row in ipairs(list) do
            if not days[row.day] then days[row.day] = true order[#order + 1] = row.day end
        end
        if st.key == "day" then table.sort(order, function(a, b) if up then return a < b end return a > b end) end
        for i, day in ipairs(order) do days[day] = i end
        for _, row in ipairs(list) do group[row] = days[row.day] * 2 - (row.total and 1 or 0) end
        if st.key == "day" then vals = {} end
    elseif stars then
        for _, row in ipairs(list) do group[row] = stars[row.key] and 1 or 2 end
    end
    table.sort(out, function(a, b)
        local ga, gb = group[a] or 0, group[b] or 0
        if ga ~= gb then return ga < gb end
        local va, vb = vals[a], vals[b]
        if (va ~= nil) ~= (vb ~= nil) then return va ~= nil end
        if va ~= nil and va ~= vb then
            if type(va) ~= type(vb) then va, vb = tostring(va), tostring(vb) end
            if up then return va < vb end
            return va > vb
        end
        return at[a] < at[b]
    end)
    return out
end
ns.sortRows = sorted

function ns.setSearch(text)
    search = (text or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    scroll = 0
    if finish then finish() end
end

local function setRow(r, row)
    r.row = row
    local texts
    local frac
    if tab() == "places" then
        texts = { row.total and ("|cffffd100" .. dayName(row.day) .. "|r") or "",
            row.total and ("|cffaaaaaa" .. row.n .. (row.n == 1 and " place" or " places") .. "|r") or placeName(row),
            placeTime(row.sec), "", row.kills > 0 and tostring(row.kills) or "",
            row.value > 0 and ("|cffffd100" .. C.money(row.value) .. "|r") or "|cff777777-|r", gph(placeRate(row)) }
        if not row.total and barMax and barMax > 0 then frac = row.sec / barMax end
    elseif tab() == "history" then
        local rate = row.value / row.sec * 3600
        texts = { date("%a %d %b %H:%M", row.start), spotPlace(row.spot), duration(row.sec), tostring(row.kills),
            "|cffffd100" .. C.money(row.value) .. "|r", gph(rate), "", tostring(row.level or "") }
        if barMax and barMax > 0 then frac = rate / barMax end
    elseif tab() == "gather" then
        local names = table.concat(row.names or {}, ", ")
        texts = { ns.starText(row.key), place(row), names, dropsText(row), "|cffffd100" .. gph(row.expected) .. "|r" .. ((row.you or row.players) and "" or " |cff888888stats|r"),
            gph(row.you), row.players and (gph(row.players) .. " |cffaaaaaa(" .. row.playersN .. ")|r") or gph(nil), needsText(row),
            COLOR[row.status] .. (row.status == "ok" and "skill OK" or (row.why or "")) .. "|r" .. (row.loop and " |cff66ccffloop|r" or "") }
    elseif tab() == "cheese" then
        local f, none = row.farm, "|cff777777-|r"
        texts = { ns.cheese.place(f), ns.cheese.className(f.class), f.title,
            f.most and ("|cffffd100" .. ns.cheese.mostText(f) .. "|r") or none, f.high and ("|cff999999" .. ns.cheese.goldText(f) .. "|r") or none, f.run and (f.run .. " min") or none,
            f.by .. " |cff888888" .. ns.cheese.dayText(f.day) .. "|r", COLOR[row.status] .. row.why .. "|r" }
    elseif tab() == "dungeons" then
        local low, high = row.minLevel or row.ranLow, row.maxLevel or row.ranHigh
        local tag = (row.you or row.players) and "" or (viewLevel and (" " .. IMAGINED .. "imagined|r") or " |cff888888stats|r")
        texts = { row.name, low and (low == high and tostring(low) or (low .. "-" .. high)) or "",
            row.farm and dropsText(row) or "", "|cffffd100" .. gph(row.expected) .. "|r" .. tag,
            row.perRun and C.money(row.perRun) or "|cff777777-|r", row.minutes and (math.floor(row.minutes + 0.5) .. " min") or "",
            gph(row.you), row.players and (gph(row.players) .. " |cffaaaaaa(" .. row.playersN .. ")|r") or gph(nil),
            row.farm and (COLOR[row.status] .. (row.status == "ok" and "safe" or row.status == "risky" and "risky" or "can't") .. "|r"
                .. (row.solo > 0 and " |cff55dd55done|r" or "")) or (row.group and "|cffaaaaaagroup|r" or "|cff55dd55done|r") }
    else
        local tag = (row.you or row.players) and "" or (viewLevel and (" " .. IMAGINED .. "imagined|r") or " |cff888888stats|r")
        texts = { ns.starText(row.key), place(row), mobsText(row), dropsText(row), "|cffffd100" .. gph(row.expected) .. "|r" .. tag, trip(row.trip),
            viewLevel and (IMAGINED .. gph(row.theory) .. "|r") or gph(row.theory), gph(row.you),
            row.players and (gph(row.players) .. " |cffaaaaaa(" .. row.playersN .. ")|r") or gph(nil),
            COLOR[row.status] .. (row.status == "ok" and "safe" or row.status == "risky" and "risky" or "can't") .. "|r"
                .. (row.over and " |cffffaa33over-farmed|r" or (row.busy or 0) > 0 and " |cffffaa33busy|r" or "")
                .. (row.found and " |cff66ccfffound|r" or "") .. (row.loop and " |cff66ccffloop|r" or "")
                .. (row.rep and " |cffffaa33loses rep|r" or "") }
        if givesXP() then
            table.insert(texts, 6, row.xp and (C.xpText(row.xp) .. (row.youXp and "" or " |cff888888stats|r")) or "|cff777777-|r")
            table.insert(texts, 7, row.both and ("%d"):format(row.both + 0.5) or "|cff777777-|r")
        end
    end
    for i, c in ipairs(r.cells) do c:SetText(texts[i] or "") end
    if r.bar then
        if frac and barX then
            r.bar:ClearAllPoints()
            r.bar:SetPoint("LEFT", r, "LEFT", barX, 0)
            r.bar:SetSize(math.max(2, math.min(1, frac) * (barW - 16)), 6)
            r.bar:SetColorTexture(1, 0.82, 0, (row.value or 0) > 0 and 0.85 or 0.3)
            r.bar:Show()
        else
            r.bar:Hide()
        end
    end
    paintStar(r, row)
    r.total:SetShown(row.total and true or false)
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
    frameW = width
    for _, fs in ipairs({ frame.line1, frame.line2, frame.footer }) do fs:SetWidth(width - 28) end
    emptyText:SetWidth(width - 120)
    for i = 1, MAX_ROWS do
        if rows[i] then rows[i]:SetWidth(width - 24) end
    end
end

local function layoutColumns()
    fit()
    barX, barW = nil, nil
    local x = 12
    for i, col in ipairs(cols()) do
        local w = ns.colWidth(col)
        header[i]:ClearAllPoints()
        header[i]:SetPoint("TOPLEFT", frame, "TOPLEFT", x, HEAD_Y)
        header[i]:SetSize(w, 18)
        local mark = sortMark(col)
        header[i].text:SetText(mark ~= "" and ("|cffffd100" .. colTitle(col) .. mark .. "|r") or colTitle(col))
        header[i].col = col
        header[i]:Show()
        if col.key == "bar" then barX, barW = x - 12 + 4, w end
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

-- cardList is what the summary cards under the tabs say, for the tab that's showing.
local GOLD, DIMC = "|cffffd100", "|cff999999"
local function cardList()
    local t = tab()
    if t == "history" then
        local today, todaySec, week, weekSec, all, allSec, best = 0, 0, 0, 0, 0, 0, nil
        local day = date("%Y%m%d", time())
        for _, h in ipairs(data) do
            if date("%Y%m%d", h.start) == day then today, todaySec = today + h.value, todaySec + h.sec end
            if h.start >= time() - 7 * 86400 then week, weekSec = week + h.value, weekSec + h.sec end
            all, allSec = all + h.value, allSec + h.sec
            if h.sec >= 600 and (not best or h.value / h.sec > best.value / best.sec) then best = h end
        end
        return {
            { "Today", GOLD .. C.money(today) .. "|r" .. (todaySec > 0 and (" in " .. duration(todaySec)) or "") },
            { "Last 7 days", GOLD .. C.money(week) .. "|r" .. (weekSec > 0 and (" in " .. duration(weekSec)) or "") },
            { "Best session", best and (GOLD .. gph(best.value / best.sec * 3600) .. "|r " .. spotPlace(best.spot)) or DIMC .. "-|r" },
            { "Average", allSec > 0 and (GOLD .. gph(all / allSec * 3600) .. "|r") or DIMC .. "-|r" },
        }
    elseif t == "places" then
        local today = date("%Y-%m-%d", time())
        local sec, value, top = 0, 0, nil
        for _, row in ipairs(placesRows("today")) do
            if row.total then sec, value = row.sec, row.value elseif not top then top = row end
        end
        return {
            { "Today", sec > 0 and placeTime(sec) or DIMC .. "-|r" },
            { "Gained today", value > 0 and (GOLD .. C.money(value) .. "|r") or DIMC .. "-|r" },
            { "Most time today", top and (placeName(top) .. DIMC .. " · " .. placeTime(top.sec) .. "|r") or DIMC .. "-|r" },
        }
    elseif t == "cheese" then
        local now, best, later = 0, nil, nil
        for _, row in ipairs(ranked) do
            if row.status == "ok" then
                now = now + 1
                if row.farm.most and (not best or row.farm.most > best.most) then best = row.farm end
            elseif not (row.why or ""):find("only", 1, true) and (not later or row.farm.level < later.level) then
                later = row.farm
            end
        end
        return {
            { "You have the level for", ("%d of %d"):format(now, #ranked) },
            { "Best at your level", best and (ns.cheese.place(best) .. " · " .. GOLD .. "about " .. ns.cheese.mostText(best) .. "|r") or DIMC .. "-|r" },
            { "Opens next", later and (ns.cheese.place(later) .. DIMC .. " · from level " .. later.level .. "|r") or DIMC .. "-|r" },
        }
    elseif t == "dungeons" then
        local runs = 0
        for _, row in ipairs(data) do runs = runs + (row.runs or 0) end
        local best
        for _, row in ipairs(ranked) do
            if row.farm and row.status ~= "no" then best = row break end
        end
        return {
            { viewLevel and ("Best alone at level " .. viewLevel) or "Best for you alone", best and (best.name .. " · " .. GOLD .. gph(best.expected) .. "|r") or DIMC .. "-|r" },
            { "Your runs at about your level", tostring(runs) },
        }
    end
    local best
    for _, row in ipairs(ranked) do
        if row.status ~= "no" then best = row break end
    end
    local here
    local map, cx, cy = ns.whereAmI()
    if map then
        local key = ns.spotKey(map, cx, cy)
        for _, row in ipairs(raw) do
            if row.key == key then here = row break end
        end
    end
    local list = {
        { viewLevel and ("Best at level " .. viewLevel) or "Best for you now", best and (place(best) .. " · " .. GOLD .. gph(best.expected) .. "|r") or DIMC .. "nothing yet|r" },
        { "Where you are", here and (GOLD .. gph(here.expected) .. "|r " .. COLOR[here.status] .. (here.status == "ok" and "safe" or here.status == "risky" and "risky" or "can't") .. "|r")
            or DIMC .. "not a known spot|r" },
    }
    if t == "gather" then
        local profs, parts = ns.readStats().profs or {}, {}
        for _, prof in ipairs({ "Mining", "Herbalism", "Skinning" }) do
            if profs[prof] then parts[#parts + 1] = prof .. " " .. profs[prof] end
        end
        local mine = #parts > 0 and table.concat(parts, ", ") or DIMC .. "no gathering skill|r"
        list[3] = viewSkill and { "Showing skill " .. viewSkill, IMAGINED .. table.concat(viewProfs(), " and ") .. " at " .. viewSkill .. "|r" .. DIMC .. " · yours: |r" .. mine }
            or { "Your skills", mine }
        if viewSkill then list[1][1] = "Best at skill " .. viewSkill end
    else
        local should, took = 0, 0
        for _, row in ipairs(raw) do
            for _, m in ipairs(row.mobs or {}) do
                if m.yourTTK and m.ownKills >= 5 then
                    should, took = should + m.th.ttk * m.ownKills, took + m.yourTTK * m.ownKills
                end
            end
        end
        local pct = took > 0 and should / took * 100
        list[3] = { "Your kill speed", pct and ((pct >= 90 and COLOR.ok or pct >= 65 and COLOR.risky or COLOR.no) .. ("%d%%|r of expected"):format(pct))
            or DIMC .. "not enough fights yet|r" }
    end
    return list
end
ns.cardList = function() return cardList() end

local function paintCards()
    local list = cardList()
    local n, width = #list, frameW - 24
    local w = (width - (n - 1) * 8) / math.max(n, 1)
    for i, c in ipairs(cards) do
        local d = list[i]
        if d then
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", frame, "TOPLEFT", 12 + (i - 1) * (w + 8), CARD_Y)
            c:SetSize(w, CARD_H)
            c.label:SetText(d[1])
            c.value:SetWidth(w - 16)
            c.value:SetText(d[2])
            c:Show()
        else
            c:Hide()
        end
    end
end

-- finish shows the ranked list: the search box and filters applied, then the cards, the rows
-- and the footer. Typing in the search box only needs this, not a new ranking.
finish = function()
    if not frame or not frame:IsShown() then return end
    local spots = tab() == "spots" or tab() == "gather"
    if spots then data = filtered(raw) elseif tab() == "places" then data = placesRows(ns.db.settings.placesRange) else data = raw end
    ranked = data
    data = sorted(data)
    barMax = nil
    if tab() == "history" then
        for _, h in ipairs(data) do barMax = math.max(barMax or 0, h.value / h.sec * 3600) end
    elseif tab() == "places" then
        for _, row in ipairs(data) do
            if not row.total then barMax = math.max(barMax or 0, row.sec) end
        end
    end
    for _, t in ipairs(tabs) do
        ns.skin.active(t, t.key == tab())
    end
    unsafeBox:SetShown(spots or tab() == "dungeons")
    for _, w in ipairs(filterWidgets) do w:SetShown(spots) end
    for _, w in ipairs(filterWidgets) do
        if w.key then w:SetChecked(ns.db.settings[w.key] and true or false) end
    end
    for _, b in ipairs(rangeButtons) do
        b:SetShown(tab() == "places")
        ns.skin.active(b, b.range == (ns.db.settings.placesRange or "all"))
    end
    for _, b in ipairs(classButtons) do
        b:SetShown(tab() == "cheese")
        ns.skin.active(b, b.class == cheeseClass())
    end
    for _, w in ipairs(levelWidgets) do w:SetShown(tab() == "spots" or tab() == "dungeons" or tab() == "gather") end
    local others = rawget(frame, "othersBox")
    if others then
        others:SetShown(tab() == "gather")
        others:SetChecked(ns.db.settings.gatherOthers and true or false)
    end
    if levelLabel then levelLabel:SetText(tab() == "gather" and "If skill were" or "For level") end
    if mineButton and not (tab() == "spots" or tab() == "dungeons" or tab() == "gather") then mineButton:Hide() end
    unsafeBox:SetChecked(ns.db.settings.showUnsafe)
    layoutColumns()
    paintCards()
    paintRows()
    if #data == 0 then
        local none = ({
            dungeons = "No dungeon you can do alone yet. Tick Show can't farm above to see them all. Runs you do, and runs other players share, show up here too.",
            gather = "No gathering spots yet. Herb and ore nodes you or other players gather show up here.",
            history = "No finished sessions yet. A session ends 5 minutes after your last kill, or when you start a new one.",
            places = "No places yet. The time you spend in each place, and what you kill and loot there, is logged here as you play.",
        })[tab()] or "Nothing here yet. Target or kill some mobs out in the world, and spots fill in as you and other players play.\nSpots you can't farm are hidden; tick the box above to see them."
        if spots and #raw > 0 then
            none = search ~= "" and ("Nothing matches \"" .. search .. "\". It looks in places, mobs and what they drop.")
                or "No spots pass the filters above. Untick one to see more."
        elseif tab() == "places" and next(ns.char.places or {}) then
            none = "Nothing logged in that time. Pick a longer one above."
        end
        emptyText:SetText(none)
        emptyText:Show()
    else
        emptyText:Hide()
    end
    local footer = ""
    if #data > 0 and tab() == "history" then
        footer = (sortState() and "" or "Newest first. ") .. "The bar compares each session's gold an hour. Hover a session for what you looted. Values at the prices when each session ended."
    elseif tab() == "places" then
        local keep = ns.db.settings.placesKeep or 30
        local sec, value, n = 0, 0, 0
        local today = date("%Y-%m-%d", time())
        for _, row in ipairs(data) do
            if row.day == today and not row.total then sec, value, n = sec + row.sec, value + row.value, n + 1 end
        end
        footer = ("Today: %s in %d %s, %s gained. Time away (AFK) isn't counted. Kept %s; change it in Settings.")
            :format(placeTime(sec), n, n == 1 and "place" or "places", C.money(value),
                keep <= 0 and "forever" or keep == 1 and "for today only" or ("for " .. keep .. " days"))
    elseif #data > 0 or spots then
        local hidden = spots and ns.hiddenCount() or 0
        local by = sortState()
        footer = ("%d %s, starred first, then " .. (by and "by the column you clicked" or "best first") .. ". Expected = by your stats until you or players like you farm there. Click a star to keep a spot on top; right-click a row to hide it (for good, or 2 hours when it's crowded) or route there.%s")
            :format(#data, ({ dungeons = "dungeons", gather = "gathering spots" })[tab()] or "spots",
                hidden > 0 and (" |cffffaa33%d hidden|r (/ff unhide brings them back)."):format(hidden) or "")
        if tab() == "dungeons" then footer = ("%d dungeons, " .. (by and "by the column you clicked" or "best first") .. ". Alone, except where marked group. Hover a row for what's inside and what you can't kill."):format(#data) end
    end
    if tab() == "cheese" then
        footer = "From players' own guides, read on " .. ns.cheese.CHECKED .. ": Expect is an estimate for most players, Best claimed is a good hour in top gear. Neither is worked out for you, and a hotfix can end any of them. Hover a row for the steps, click it for the link."
    end
    if viewLevel and (tab() == "spots" or tab() == "dungeons") then
        footer = IMAGINED .. ("IMAGINED at level %d: blue figures are for you geared as well for that level as you are now, not your character as it is. Mine goes back to you.|r  "):format(viewLevel) .. footer
    end
    frame.footer:SetText(footer)
end

function ns.refresh()
    if not frame or not frame:IsShown() then return end
    ns.refreshedAt = GetTime()
    local s = ns.viewStats()
    local gathering = tab() == "gather"
    if levelBox and not levelBox:HasFocus() then levelBox:SetText(tostring(gathering and (viewSkill or ownSkill()) or s.level or "")) end
    if mineButton then mineButton:SetShown(((gathering and viewSkill) or (not gathering and s.imagined)) and true or false) end
    local opts = { overhead = ns.learn.overhead(ns.stats()), showUnsafe = ns.db.settings.showUnsafe }
    if tab() == "dungeons" then
        raw = ns.rank.dungeons(ns.db, ns.char, s, ns.price, opts)
    elseif tab() == "cheese" then
        raw = cheeseRows()
    elseif tab() == "gather" then
        opts.hideOthers = not ns.db.settings.gatherOthers
        opts.showOthers = ns.db.settings.gatherOthers and true or false
        raw = ns.gather.spots(ns.db, ns.char, gatherStats(), ns.price, opts)
    elseif tab() == "history" then
        raw = historyRows()
    elseif tab() == "places" then
        raw = placesRows(ns.db.settings.placesRange)
    else
        raw = ns.rank.spots(ns.db, ns.char, s, ns.price, opts)
    end
    data = raw
    local a, b = headline()
    frame.line1:SetText(a)
    frame.line2:SetText(b)
    finish()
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

ns._ui = { dungeonTooltip = dungeonTooltip, cheeseTooltip = cheeseTooltip, dropsText = dropsText, spotTooltip = spotTooltip, placesRows = placesRows, rows = function() return data end } -- for tests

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
    local rows = ns.rank.spots(ns.db, ns.char, ns.readStats(), ns.price, { overhead = ns.learn.overhead(ns.stats()) })
    local best
    for _, row in ipairs(rows) do
        if not ns.isHidden(row.key) then best = row break end
    end
    if not best then
        ns.print("no farm spots for your level yet. Ride around and they'll turn up.")
        return
    end
    ns.print(("best for you: %s, about %s an hour."):format(place(best), C.money(best.expected)))
    pin(best)
    return best
end

local function build()
    local f = ns.skin.window("FarmForeverFrame", "FarmForever |cffaaaaaav" .. ns.VERSION .. "|r")
    frame = f
    f:SetScale(ns.skin.textScale())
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
    f.line1 = f:CreateFontString(nil, "OVERLAY", ns.skin.font("normal"))
    f.line1:SetPoint("TOPLEFT", 14, -32)
    f.line1:SetWidth(W - 28)
    f.line1:SetJustifyH("LEFT")
    f.line2 = f:CreateFontString(nil, "OVERLAY", ns.skin.font("goldSmall"))
    f.line2:SetPoint("TOPLEFT", f.line1, "BOTTOMLEFT", 0, -4)
    f.line2:SetWidth(W - 28)
    f.line2:SetJustifyH("LEFT")
    -- One line each, so a long one never runs into the tabs; hover for all of it.
    f.line1:SetWordWrap(false)
    f.line2:SetWordWrap(false)
    local more = CreateFrame("Frame", nil, f)
    more:SetPoint("TOPLEFT", 12, -30)
    more:SetPoint("TOPRIGHT", -12, -30)
    more:SetHeight(36)
    more:EnableMouse(true)
    more:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("FarmForever")
        GameTooltip:AddLine(f.line1:GetText() or "", 1, 1, 1, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(f.line2:GetText() or "", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    more:SetScript("OnLeave", function() GameTooltip:Hide() end)

    for i, t in ipairs({ { "spots", "Farm spots" }, { "gather", "Gathering" }, { "dungeons", "Dungeons" }, { "cheese", "Class farms" }, { "history", "History" }, { "places", "Places" } }) do
        local b = ns.skin.button(f)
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
    local settingsButton = ns.skin.button(f)
    settingsButton:SetSize(90, 22)
    settingsButton:SetPoint("TOPRIGHT", -14, -78)
    settingsButton:SetText("Settings")
    settingsButton:SetScript("OnClick", function() ns.openSettings() end)
    local overlayButton = ns.skin.button(f)
    overlayButton:SetSize(110, 22)
    overlayButton:SetPoint("RIGHT", settingsButton, "LEFT", -6, 0)
    overlayButton:SetText("Overlay on/off")
    overlayButton:SetScript("OnClick", function() ns.setOverlay(not ns.db.settings.overlay) end)

    -- Summary cards under the tabs.
    for i = 1, 4 do
        local c = CreateFrame("Frame", nil, f)
        c:SetSize(200, CARD_H)
        local bg = c:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(1, 1, 1, 0.06)
        c.label = c:CreateFontString(nil, "OVERLAY", ns.skin.font("dim"))
        c.label:SetPoint("TOPLEFT", 8, -5)
        c.value = c:CreateFontString(nil, "OVERLAY", ns.skin.font("normal"))
        c.value:SetPoint("TOPLEFT", 8, -20)
        c.value:SetJustifyH("LEFT")
        c.value:SetWordWrap(false)
        c:Hide()
        cards[i] = c
    end

    -- Search, and the filters beside it.
    searchBox = ns.skin.edit(f)
    searchBox:SetSize(150, 20)
    searchBox:SetPoint("TOPLEFT", 20, BAR2_Y - 1)
    searchBox:SetAutoFocus(false)
    searchBox:SetMaxLetters(40)
    local hint = searchBox:CreateFontString(nil, "OVERLAY", ns.skin.font("dim"))
    hint:SetPoint("LEFT", 2, 0)
    hint:SetText("Search place, mob or item")
    searchBox:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        hint:SetShown(text == "")
        ns.setSearch(text)
    end)
    searchBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    searchBox:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
    filterWidgets[1] = searchBox
    local function filterBox(x, text, key, tip)
        local b = ns.skin.check(f)
        b:SetSize(24, 24)
        b:SetPoint("TOPLEFT", x, BAR2_Y + 1)
        local l = b:CreateFontString(nil, "OVERLAY", ns.skin.font("small"))
        l:SetPoint("LEFT", b, "RIGHT", 0, 0)
        l:SetText(text)
        b.key = key
        b:SetScript("OnClick", function(self)
            ns.db.settings[key] = self:GetChecked() and true or false
            scroll = 0
            finish()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(tip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        filterWidgets[#filterWidgets + 1] = b
    end
    filterBox(180, "Safe only", "safeOnly", "Only spots that are safe for you: no risky ones.")
    filterBox(262, "This zone", "zoneOnly", "Only spots in the zone you're in.")
    filterBox(346, "Starred", "starredOnly", "Only the spots you've starred.")

    -- Places: how far back to show.
    for i, r in ipairs({ { "today", "Today" }, { "week", "7 days" }, { "all", "All" } }) do
        local b = ns.skin.button(f)
        b:SetSize(70, 22)
        b:SetPoint("TOPLEFT", 12 + (i - 1) * 74, BAR2_Y)
        b:SetText(r[2])
        b.range = r[1]
        b:SetScript("OnClick", function()
            ns.db.settings.placesRange, scroll = r[1], 0
            finish()
        end)
        b:Hide()
        rangeButtons[i] = b
    end

    -- Class farms: whose to show.
    for i, class in ipairs({ "ALL", unpack(ns.cheese.CLASSES) }) do
        local b = ns.skin.button(f)
        b:SetSize(82, 22)
        b:SetPoint("TOPLEFT", 12 + (i - 1) * 86, BAR2_Y)
        b:SetText(class == "ALL" and "All" or ns.cheese.className(class))
        b.class = class
        b:SetScript("OnClick", function()
            ns.db.settings.cheeseClass = class ~= ns.readStats().class and class or nil -- yours stays yours on another character
            scroll = 0
            ns.refresh()
        end)
        b:Hide()
        classButtons[i] = b
    end

    unsafeBox = ns.skin.check(f)
    unsafeBox:SetSize(24, 24)
    unsafeBox:SetPoint("TOPLEFT", 420, BAR2_Y + 1)
    local label = unsafeBox:CreateFontString(nil, "OVERLAY", ns.skin.font("small"))
    label:SetPoint("LEFT", unsafeBox, "RIGHT", 0, 0)
    label:SetText("Show can't farm")
    unsafeBox:SetScript("OnClick", function(self)
        ns.db.settings.showUnsafe = self:GetChecked() and true or false
        ns.refresh()
    end)

    -- Level picker: see where to farm at another level. Type a level, use the arrows, or
    -- scroll the mouse wheel over it; "Mine" goes back to your own.
    local down = ns.skin.button(f)
    down:SetSize(22, 22)
    down:SetPoint("TOPLEFT", 644, BAR2_Y)
    down:SetText("<")
    levelLabel = f:CreateFontString(nil, "OVERLAY", ns.skin.font("goldSmall"))
    levelLabel:SetPoint("TOPRIGHT", down, "TOPLEFT", -6, -5)
    levelLabel:SetJustifyH("RIGHT")
    levelLabel:SetText("For level")
    levelBox = ns.skin.edit(f)
    levelBox:SetSize(40, 20) -- room for a skill of three figures
    levelBox:SetPoint("LEFT", down, "RIGHT", 8, 0)
    levelBox:SetAutoFocus(false)
    levelBox:SetNumeric(true)
    levelBox:SetMaxLetters(3)
    levelBox:SetJustifyH("CENTER")
    local up = ns.skin.button(f)
    up:SetSize(22, 22)
    up:SetPoint("LEFT", levelBox, "RIGHT", 4, 0)
    up:SetText(">")
    mineButton = ns.skin.button(f)
    mineButton:SetSize(54, 22)
    mineButton:SetPoint("LEFT", up, "RIGHT", 4, 0)
    mineButton:SetText("Mine")
    mineButton:Hide()
    -- On the Gathering tab the same picker sets a skill, in steps of 25.
    local function shown() return ns.viewStats().level or 1 end
    local function step(by)
        if tab() == "gather" then
            local now = viewSkill or ownSkill()
            ns.setViewSkill(by > 0 and (math.floor(now / 25) + 1) * 25 or math.max(1, (math.ceil(now / 25) - 1) * 25))
        else
            ns.setViewLevel(shown() + by)
        end
    end
    down:SetScript("OnClick", function() step(-1) end)
    up:SetScript("OnClick", function() step(1) end)
    mineButton:SetScript("OnClick", function()
        if tab() == "gather" then ns.setViewSkill(nil) else ns.setViewLevel(nil) end
    end)
    levelBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        if tab() == "gather" then ns.setViewSkill(tonumber(self:GetText())) else ns.setViewLevel(tonumber(self:GetText())) end
    end)
    levelBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        ns.refresh()
    end)
    levelBox:EnableMouseWheel(true)
    levelBox:SetScript("OnMouseWheel", function(_, delta) step(delta) end)
    levelWidgets = { levelLabel, down, levelBox, up }

    -- Gathering: nodes of a profession you don't have are left out unless this is ticked.
    local others = ns.skin.check(f)
    others:SetSize(24, 24)
    others:SetPoint("TOPLEFT", 812, BAR2_Y + 1)
    local othersLabel = others:CreateFontString(nil, "OVERLAY", ns.skin.font("small"))
    othersLabel:SetPoint("LEFT", others, "RIGHT", 0, 0)
    othersLabel:SetText("Other professions")
    others:SetScript("OnClick", function(self)
        ns.db.settings.gatherOthers = self:GetChecked() and true or false
        scroll = 0
        ns.refresh()
    end)
    others:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Off: only the nodes of the gathering professions you have, so a miner sees ore and no herbs. A spot with both is judged on what you can gather there.", 1, 1, 1, true)
        GameTooltip:AddLine("On: every profession's nodes and spots, with the ones you can't gather marked. 'Show can't farm' is for the spots that need more skill than you have.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    others:SetScript("OnLeave", function() GameTooltip:Hide() end)
    others:Hide()
    f.othersBox = others
    for _, w in ipairs({ down, up, levelBox, mineButton }) do
        w:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            if tab() == "gather" then
                local profs = table.concat(viewProfs(), " and ")
                GameTooltip:AddLine("Gathering spots at another skill")
                GameTooltip:AddLine(("Shows what you could gather if your %s skill were the number here, to see what opens up as it goes up. Type a skill and press Enter, use the arrows (25 at a time), or scroll the mouse wheel here. It goes up to %d, the most any node needs. Mine goes back to your own skill."):format(profs, maxSkill()), 1, 1, 1, true)
                GameTooltip:AddLine("It only counts the gathering professions you have; with neither Mining nor Herbalism it shows both.", 0.7, 0.7, 0.7, true)
                GameTooltip:Show()
                return
            end
            GameTooltip:AddLine("Farm spots for another level")
            GameTooltip:AddLine("Shows where to farm at the level you pick, imagining you geared as well for it as you are now. Type a level and press Enter, use the arrows, or scroll the mouse wheel here. Mine goes back to your own level.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        w:HookScript("OnLeave", function() GameTooltip:Hide() end)
    end

    for i = 1, #SPOT_COLS do
        local h = CreateFrame("Button", nil, f)
        h.text = h:CreateFontString(nil, "OVERLAY", ns.skin.font("goldSmall"))
        h.text:SetPoint("LEFT", 4, 0)
        h:SetScript("OnClick", function(self)
            ns.sortBy(self.col.key)
        end)
        h:SetScript("OnEnter", function(self)
            local sorts = ns.sorts(self.col.key)
            if self.col.tip or sorts then
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                if colTitle(self.col) ~= "" then GameTooltip:AddLine(colTitle(self.col)) end
                if self.col.tip then GameTooltip:AddLine(self.col.tip, 1, 1, 1, true) end
                if viewLevel and self.col.titleAt then
                    GameTooltip:AddLine(("Showing level %d: this is for you imagined at that level, geared as well for it as you are now for yours, not for your character as it is."):format(viewLevel), 0.4, 0.73, 1, true)
                end
                if sorts then GameTooltip:AddLine("Click to sort by this. Click again to turn it round, and once more for the usual order.", 0.5, 0.8, 1, true) end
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
        r.total = r:CreateTexture(nil, "BORDER") -- behind a day's total row on the Places tab
        r.total:SetAllPoints()
        r.total:SetColorTexture(1, 0.82, 0, 0.08)
        r.total:Hide()
        r.bar = r:CreateTexture(nil, "ARTWORK")
        r.bar:Hide()
        r.star = r:CreateTexture(nil, "ARTWORK")
        r.star:SetSize(13, 13)
        r.star:SetPoint("LEFT", 6, 0)
        r.star:SetTexture(STAR)
        r.star:Hide()
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r.cells = {}
        for c = 1, #SPOT_COLS do
            local fs = r:CreateFontString(nil, "OVERLAY", ns.skin.font("small"))
            fs:SetJustifyH("LEFT")
            fs:SetWordWrap(false)
            r.cells[c] = fs
        end
        r:SetScript("OnEnter", function(self)
            if tab() == "dungeons" then dungeonTooltip(self, self.row)
            elseif tab() == "cheese" then cheeseTooltip(self, self.row)
            elseif tab() == "history" then historyTooltip(self, self.row)
            elseif tab() == "places" then placesTooltip(self, self.row)
            else spotTooltip(self, self.row) end
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetScript("OnClick", function(self, button)
            if tab() == "cheese" and self.row then
                GameTooltip:Hide()
                ns.cheese.show(self.row.farm)
                return
            end
            if not (tab() == "spots" or tab() == "gather") or not self.row then return end
            local row = self.row
            if button == "RightButton" then
                if MenuUtil and MenuUtil.CreateContextMenu then
                    MenuUtil.CreateContextMenu(self, function(_, root)
                        root:CreateTitle(plain(place(row)))
                        root:CreateButton(ns.char.stars and ns.char.stars[row.key] and "Remove the star" or "Star: keep it on top",
                            function() ns.toggleStar(row.key) end)
                        root:CreateButton("Hide this spot", function()
                            ns.hideSpot(row.key)
                            ns.print("spot hidden. /ff unhide brings hidden spots back.")
                        end)
                        root:CreateButton(("Too crowded: hide it for %d hours"):format(ns.CROWDED_HOURS), function()
                            ns.crowdedSpot(row.key)
                            ns.print(("spot hidden for %d hours. The next best is on top of the list."):format(ns.CROWDED_HOURS))
                        end)
                        root:CreateButton("Route there", function() pin(row) end)
                    end)
                else
                    ns.toggleStar(row.key)
                end
                return
            end
            -- A click on the star at the start of the row stars it; anywhere else routes there.
            local ok, x = pcall(function() return GetCursorPosition() / UIParent:GetEffectiveScale() - self:GetLeft() end)
            if ok and type(x) == "number" and x >= 0 and x < ns.colWidth(STAR_COL) then
                ns.toggleStar(row.key)
            else
                pin(row)
            end
        end)
        rows[i] = r
    end
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(_, delta)
        scroll = scroll - delta * 3
        paintRows() -- only what's on screen: ranking every spot at each notch made scrolling stutter
    end)

    emptyText = f:CreateFontString(nil, "OVERLAY", ns.skin.font("disable"))
    emptyText:SetPoint("TOP", 0, -TOP - 30)
    emptyText:SetWidth(W - 120)

    f.footer = f:CreateFontString(nil, "OVERLAY", ns.skin.font("dim"))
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
    -- A new frame starts out shown. Hidden here, the first click opens it (and fills it in)
    -- rather than closing a window nobody has seen yet.
    f:Hide()
end

-- windowLook draws the window at the text size that's picked.
function ns.windowLook()
    if frame then frame:SetScale(ns.skin.textScale()) end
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
    elseif cmd == "theme" and (arg == "modern" or arg == "classic") then
        ns.setTheme(arg)
    elseif cmd == "unhide" then
        ns.print(("%d hidden spots are back in the list."):format(ns.unhideAll()))
    elseif cmd == "crowded" then
        local map, cx, cy = ns.whereAmI()
        if map then
            ns.crowdedSpot(ns.spotKey(map, cx, cy))
            ns.print(("this spot is hidden for %d hours. /ff go routes you to the best one left."):format(ns.CROWDED_HOURS))
        else
            ns.print("can't tell where you are.")
        end
    elseif cmd == "compact" then
        ns.db.settings.overlayCompact = not ns.db.settings.overlayCompact
        if ns.overlayUpdate then ns.overlayUpdate() end
        ns.print(ns.db.settings.overlayCompact and "overlay is compact: one line until the mouse is over it." or "overlay shows everything.")
    elseif cmd == "goal" and tonumber(arg) then
        ns.db.settings.goalGold = math.max(0, math.min(100000, math.floor(tonumber(arg))))
        if ns.overlayUpdate then ns.overlayUpdate() end
        ns.print(ns.db.settings.goalGold > 0 and ("gold goal for the day: %dg. The overlay shows how far along you are."):format(ns.db.settings.goalGold) or "gold goal off.")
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
    elseif cmd == "contribute" or cmd == "store" then
        ns.showCode("contribute")
    elseif cmd == "minimap" then
        ns.setMinimapButton(not ns.db.settings.minimapButton)
    elseif cmd == "check" then
        ns.showCheck()
    elseif cmd == "go" or cmd == "best" then
        ns.goBest()
    elseif cmd == "help" then
        ns.print("/ff opens the window. /ff check: what works on this game client. /ff export and /ff import: swap data as a code. /ff minimap: show or hide the minimap button. /ff go: route to your best farm spot (with TomTom's arrow when installed). /ff settings: all the options. /ff elites: include elite mobs or leave them out. /ff goal <gold>: a gold goal for the day on the overlay (0 for none). /ff compact: shrink the overlay to one line. /ff crowded: hide the spot you're at for 2 hours. /ff unhide: bring back the spots you hid. /ff theme modern|classic: how the windows look. /ff overlay: show or hide the overlay. /ff clickthrough: let clicks go through the overlay (hold Alt to use it). /ff new: start a new session. /ff share on|off: share data with other players. /ff vendor: switch between auction house and vendor prices. /ff overhead <seconds>: time per kill spent looting and walking (now " .. ns.db.settings.overhead .. ").")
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
    local rows = ns.rank.spots(ns.db, ns.char, s, ns.price, { overhead = ns.learn.overhead(ns.stats()) })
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
    rows = rows or ns.rank.spots(ns.db, ns.char, ns.readStats(), ns.price, { overhead = ns.learn.overhead(ns.stats()) })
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

-- setTheme switches between the modern and the classic look. Windows are drawn once, so the
-- interface reloads to draw them again.
function ns.setTheme(theme)
    if theme ~= "modern" and theme ~= "classic" then return end
    if ns.db.settings.theme == theme then return end
    ns.db.settings.theme = theme
    ns.print(theme .. " look chosen: reloading the interface to draw it.")
    if ReloadUI then ReloadUI() end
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
