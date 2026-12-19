-- Overlay: a small panel on screen while you farm. Each row has a label on the left:
--   Gained  what this session's loot is worth (coin, and items at today's prices), an hour
--   Today   all you've gained today
--   Pace    your kills and how long each takes, against how long it could
--   Spot    how you're doing against this spot's estimate (what it's made of is in the tooltip)
--   Better  a better spot nearby, when there is one
-- then a table of the mats that drop where you are: how many you got, the chance, the price.
-- Drag it to move it; right-click it for options. Set to click through, the mouse goes to the
-- game behind it, unless you hold Alt.

local _, ns = ...
local C = ns.calc

local o
local rankCache, rankedAt = nil, 0
local GOOD, WARN, BAD, DIM = "|cff55dd55", "|cffffaa33", "|cffff5555", "|cff999999"

-- sessionValue is what a session's loot is worth: the coin, plus the items at today's prices.
local function sessionValue(s)
    local items = 0
    for id, q in pairs(s.items) do items = items + q * ns.price(id) end
    return s.coin + items, s.coin, items
end

-- gainedToday adds up the finished sessions that started today, and the one going on now.
local doneToday = {} -- the finished sessions' part, kept until the day or the history changes
local function gainedToday(s)
    local today, history = date("%Y%m%d", time()), ns.char.history or {}
    if doneToday.day ~= today or doneToday.n ~= #history or doneToday.last ~= history[#history] then
        local total = 0
        for _, h in ipairs(history) do
            if h.start and date("%Y%m%d", h.start) == today then total = total + (h.value or 0) end
        end
        doneToday = { day = today, n = #history, last = history[#history], total = total }
    end
    return doneToday.total + (s and sessionValue(s) or 0)
end

local function duration(sec)
    sec = math.floor(sec)
    if sec >= 3600 then return ("%dh %02dm"):format(sec / 3600, (sec % 3600) / 60) end
    return ("%dm %02ds"):format(sec / 60, sec % 60)
end

-- ranked refreshes the spot list now and then; it's too much work to do every second.
local function ranked()
    if not rankCache or time() - rankedAt > 60 then
        local opts = { overhead = ns.learn.overhead(ns.stats()), showUnsafe = true, trip = ns.route and ns.route.known }
        rankCache, rankedAt = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, opts), time()
    end
    return rankCache
end

-- What you're farming now: the mobs of this session you've killed in the last few minutes, so
-- the mobs you moved on from drop out of the list.
local RECENT = 180
function ns.recentMobs(s)
    local list, total = {}, 0
    for npc, m in pairs(s and s.mobs or {}) do
        if m.last and m.kills > 0 and m.last >= (s.last or 0) - RECENT then
            list[npc] = m
            total = total + m.kills
        end
    end
    return list, total
end

-- mobChances is each item's chance a kill of a mob drops it: as the spot you're in has it
-- (its loot table and everyone's loot), else from the game database.
local function mobChances(npc, here)
    for _, m in ipairs(here and here.mobs or {}) do
        if m.npc == npc and m.items then return m.items end
    end
    local dm = ns.rank.dataMob(npc)
    if dm then
        local _, items = ns.rank.dataValue(dm, ns.price, ns.stats())
        return items
    end
    return {}
end

-- overlayDrops lists what drops where you're farming, best first, with each item's price: what
-- you've looted (how many) and the chance a kill drops it. The chance is the mob's (its loot
-- table and everyone's loot), or for an item it isn't known to drop, how often it dropped for
-- you. It goes by the mobs you're killing now, or before your first kill, by the spot you're
-- in. Grey vendor trash goes on one line of its own.
local MAX_DROPS = 5
function ns.overlayDrops(s, here)
    local byId = {}
    local function entry(id)
        local e = byId[id]
        if not e then e = { id = id } byId[id] = e end
        return e
    end
    local recent, total = ns.recentMobs(s)
    if total > 0 then
        local mix = {}
        for npc, m in pairs(recent) do
            local w = m.kills / total
            local chances = mobChances(npc, here)
            for id, per in pairs(chances) do mix[id] = (mix[id] or 0) + w * per end
            for id, q in pairs(m.items) do
                local e = entry(id)
                e.got = (e.got or 0) + q
                if not chances[id] or chances[id] <= 0 then mix[id] = (mix[id] or 0) + w * q / m.kills end
            end
        end
        -- Of what you haven't looted yet, only the drops worth the most.
        for _, d in ipairs(ns.rank.mainDrops(mix, ns.price)) do entry(d.id) end
        for id, e in pairs(byId) do
            if (mix[id] or 0) > 0 then e.per = mix[id] end
        end
        s = { kills = total }
    else
        for id, q in pairs(s and s.items or {}) do entry(id).got = q end
        for _, d in ipairs(here and here.main or {}) do entry(d.id).per = d.per end
        for id, e in pairs(byId) do
            local per = here and here.items and here.items[id]
            if per and per > 0 then
                e.per = per
            elseif e.got and s and s.kills and s.kills > 0 then
                e.per = e.got / s.kills
            end
        end
    end
    local list, junk = {}, 0
    for id, e in pairs(byId) do
        local name, quality = ns.prices.itemInfo(id)
        e.price = ns.price(id)
        if quality == 0 then
            junk = junk + (e.got or 0) * e.price
        elseif e.price > 0 then
            e.name, e.quality = name, quality
            -- Ranked by what it's made you, or for what you haven't looted yet, by what it should.
            e.rank = e.got and e.got * e.price or (e.per or 0) * e.price * math.max(1, s and s.kills or 1)
            list[#list + 1] = e
        end
    end
    table.sort(list, function(a, b) return a.rank > b.rank or (a.rank == b.rank and a.id < b.id) end)
    for i = #list, MAX_DROPS + 1, -1 do list[i] = nil end
    return list, junk
end

local function shortItem(e, most)
    local name = e.name or ("item " .. e.id)
    most = most or 22
    if #name > most then name = name:sub(1, most - 1) .. "." end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.quality]
    return (color and color.hex or "|cffffffff") .. name .. "|r"
end

local GOLD = "|cffffd100"

-- overlayRows works out what the overlay says, row by row. It's kept apart from drawing so it
-- can be tested. A row has a label on the left, its text, and for drops, columns on the right
-- (got, chance, price); { sep = true } is a thin divider. It also returns the spot you're in
-- and how long the session has gone on, for the title.
function ns.overlayRows()
    local rows = {}
    local function add(label, text, cols, kind)
        rows[#rows + 1] = { label = label, text = text, cols = cols, kind = kind }
    end
    local function sep()
        if #rows > 0 and not rows[#rows].sep then rows[#rows + 1] = { sep = true } end
    end
    local map, cx, cy = ns.whereAmI()
    local here
    if map then
        local key = ns.spotKey(map, cx, cy)
        for _, row in ipairs(ranked()) do
            if row.key == key then here = row break end
        end
    end
    local s = ns.session()
    local st = ns.db.settings
    local rate, clock
    -- What you've gained: coin, and items at what they sell for now, so it's approximate (~).
    if s then
        local value, coin, items = sessionValue(s)
        local elapsed = math.max(60, time() - s.start)
        rate, clock = value / elapsed * 3600, duration(time() - s.start)
        add("Gained", GOLD .. "~" .. C.money(value) .. "|r" .. DIM .. " · " .. C.money(rate) .. " an hour|r", nil, "gained")
        -- Drawn large, each saying what it is: what you've gained on the left, the rate on the right.
        rows[#rows].big = { GOLD .. "~" .. C.money(value) .. "|r" .. DIM .. " gained|r", GOLD .. C.money(rate) .. "|r" .. DIM .. " an hour|r" }
        if st.ovSplit ~= false then add(nil, DIM .. C.money(coin) .. " coin + ~" .. C.money(items) .. " items|r", nil, "split") end
        local today = gainedToday(s)
        if st.ovToday ~= false and today > value + 0.5 then add("Today", GOLD .. "~" .. C.money(today) .. "|r", nil, "today") end
    else
        add(nil, DIM .. "Kill and loot something to start a session.|r", nil, "start")
        local today = gainedToday(nil)
        if st.ovToday ~= false and today > 0 then add("Today", GOLD .. "~" .. C.money(today) .. "|r", nil, "today") end
    end
    -- Your gold goal for the day, when you've set one: how far along, and how long at this rate.
    local goal = (ns.db.settings.goalGold or 0) * 10000
    if goal > 0 then
        local today = gainedToday(s)
        local text = GOLD .. C.money(today) .. "|r" .. DIM .. " of " .. C.money(goal) .. "|r"
        if today >= goal then
            text = text .. GOOD .. " · reached|r"
        elseif rate and rate > 0 then
            text = text .. DIM .. " · " .. duration((goal - today) / rate * 3600) .. " to go|r"
        end
        add("Goal", text, nil, "goal")
        rows[#rows].frac = math.max(0, math.min(1, today / goal))
    end
    sep()
    -- How fast you're killing, against how fast you could.
    if s and st.ovPace ~= false then
        local ttk = s.kills > 0 and s.combat / s.kills
        local should = here and here.mobs[1] and here.mobs[1].th.ttk
        local pace = ("%d kills"):format(s.kills)
        if ttk and ttk > 0 then
            pace = pace .. (" · %ds each"):format(ttk + 0.5)
            if should then
                local color = ttk <= should * 1.15 and GOOD or (ttk <= should * 1.6 and WARN or BAD)
                pace = pace .. (" %s(aim %ds)|r"):format(color, should + 0.5)
            end
        end
        add("Pace", pace, nil, "pace")
    end
    -- This spot: how you're doing against its estimate.
    if here then
        local text = "estimate " .. C.money(here.expected) .. "/h"
        if rate and here.expected and here.expected > 0 then
            local diff = (rate - here.expected) / here.expected * 100
            local color = diff >= -10 and GOOD or (diff >= -35 and WARN or BAD)
            local pct = math.floor(math.abs(diff) + 0.5)
            text = ("%s%d%% %s|r its %s/h"):format(color, pct, diff >= 0 and "above" or "below", C.money(here.expected))
        end
        if st.ovSpot ~= false then add("Spot", text, nil, "spot") end
        if here.status ~= "ok" then
            add("", (here.status == "no" and BAD .. "Farming here is ineffective: " or WARN .. "Careful: ") .. (here.why or "") .. "|r", nil, "warn")
        end
    end
    -- A better place you can farm, if one makes at least a fifth more.
    local mine = here and here.expected or 0
    for _, row in ipairs(st.ovBetter ~= false and ranked() or {}) do
        if row.status ~= "no" and row.key ~= (here and here.key) and not (ns.char.hidden and ns.char.hidden[row.key]) then
            if row.expected > mine * 1.2 and row.expected > 0 then
                local x, y = row.x or (row.cx + 0.5) / ns.GRID, row.y or (row.cy + 0.5) / ns.GRID
                add("Better", ("%s %d, %d · %s%s/h|r"):format(ns.mapName(row.map), x * 100 + 0.5, y * 100 + 0.5,
                    GOOD, C.money(row.expected)), nil, "better")
            end
            break
        end
    end
    -- The mats that drop here: how many you got, the chance a kill drops each, and the price.
    if ns.db.settings.overlayDrops ~= false then
        local list, junk = ns.overlayDrops(s, here)
        if #list > 0 or junk > 0 then
            sep()
            add(nil, GOLD .. "Drops here|r", { DIM .. "got|r", DIM .. "drop|r", DIM .. "each|r" }, "head")
            for _, e in ipairs(list) do
                local chance = ""
                if e.per then chance = e.per >= 1 and ("%.1f/kill"):format(e.per) or ns.chanceText(e.per) end
                local w = ns.prices.worth(e.id)
                local price = (w and w.onAH and "|cffffffff" or DIM) .. C.money(e.price) .. "|r"
                if ns.prices.trend then
                    local dp = ns.prices.trend(e.id)
                    if dp and math.abs(dp) >= 0.05 then
                        price = price .. (dp < 0 and BAD or GOOD) .. (" %+d%%|r"):format(dp * 100 + (dp < 0 and -0.5 or 0.5))
                    end
                end
                local mark = ns.prices.mark and ns.prices.mark(e.id, true) or ""
                add(nil, shortItem(e) .. mark, { e.got and tostring(e.got) or DIM .. "-|r", chance, price }, "drop")
                rows[#rows].item, rows[#rows].mark = e, mark
            end
            if junk > 0 then add(nil, DIM .. "Vendor trash|r", { "", "", DIM .. C.money(junk) .. "|r" }, "junk") end
        end
    end
    if rows[#rows] and rows[#rows].sep then rows[#rows] = nil end
    -- Last: room left in your bags, and how old your auction prices are.
    local free = st.ovBags ~= false and ns.bagsFree and ns.bagsFree()
    local scanned = st.ovPriceAge ~= false and not st.vendorOnly and ns.prices.book().scanned
    if free or scanned then
        sep()
        local left = free and ((free <= 3 and WARN or DIM) .. "Bags " .. free .. " free|r") or ""
        local right = ""
        if scanned then
            local old = time() - scanned > (ns.db.settings.priceStaleDays or 3) * 86400
            right = (old and WARN or DIM) .. "Prices " .. ns.prices.age(scanned) .. " old|r"
        end
        add(nil, left, nil, "foot")
        rows[#rows].right = right
    end
    return rows, here, clock
end

-- overlayCompact is the one line the overlay shrinks to when it's set to compact: what you've
-- gained, the rate, and how long the session has gone on.
function ns.overlayCompact()
    local s = ns.session()
    if not s then
        local today = gainedToday(nil)
        return "FarmForever", today > 0 and (DIM .. "today |r" .. GOLD .. "~" .. C.money(today) .. "|r") or "", ""
    end
    local value = sessionValue(s)
    local rate = value / math.max(60, time() - s.start) * 3600
    return GOLD .. "~" .. C.money(value) .. "|r" .. DIM .. " gained|r", GOLD .. C.money(rate) .. "|r" .. DIM .. "/h|r",
        DIM .. duration(time() - s.start) .. "|r"
end

-- placeTitle names where you are, for the top of the overlay.
local function placeTitle()
    local zone = ns.call(GetRealZoneText) or ns.call(GetZoneText)
    local sub = ns.call(GetSubZoneText) or ""
    if not zone or zone == "" then return "FarmForever" end
    if sub ~= "" and sub ~= zone then return zone .. " · " .. sub end
    return zone
end

-- overlayLines is the same as plain lines of text, for tests and for reading at a glance.
function ns.overlayLines()
    local lines = {}
    for _, r in ipairs((ns.overlayRows())) do
        if not r.sep then
            local parts = {}
            if r.label and r.label ~= "" then parts[#parts + 1] = r.label end
            parts[#parts + 1] = r.text
            for _, c in ipairs(r.cols or {}) do if c ~= "" then parts[#parts + 1] = c end end
            if r.right and r.right ~= "" then parts[#parts + 1] = r.right end
            lines[#lines + 1] = table.concat(parts, "  ")
        end
    end
    return lines
end

local function place()
    local p = ns.db.settings.overlayPos
    o:ClearAllPoints()
    if p then o:SetPoint(p[1], UIParent, p[1], p[2], p[3]) else o:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -240) end
end

-- overlayMouse lets the mouse at the overlay, unless it's set to click through and you aren't
-- holding Alt (or are still dragging it).
local dragging = false
local function overlayMouse()
    if not o then return end
    local through = ns.db.settings.overlayClickThrough and not dragging and not (IsAltKeyDown and IsAltKeyDown())
    o:EnableMouse(not through)
end

function ns.overlayLook()
    if not o then return end
    local st = ns.db.settings
    o:SetScale((st.overlayScale or 1) * ns.skin.textScale())
    o:SetAlpha(st.overlayOpacity or 1)
    if ns.skin.modern() then o.bg:SetColorTexture(0.055, 0.06, 0.075, st.overlayAlpha or 0.55) else o.bg:SetColorTexture(0, 0, 0, st.overlayAlpha or 0.55) end
    o:SetMovable(not st.overlayLocked)
    overlayMouse()
    o:SetShown(st.overlay)
    place()
end

function ns.setOverlayClickThrough(on)
    ns.db.settings.overlayClickThrough = on and true or false
    ns.overlayLook()
end

-- Layout, in pixels: the overlay's width, the label column, and the drop columns from the right.
local WIDTH, PAD, ROW, SEP, BIG = 320, 8, 15, 7, 21
local LABEL = 50
local COLS = { { width = 26 }, { width = 44 }, { width = 68 } } -- got, drop, each: at least this wide
local GAP = 6        -- between the drop columns
local NAME_MIN = 130 -- room an item's name gets at least, before the overlay grows wider
local NAME_LETTERS = 12 -- an item's name keeps at least this many letters next to its mark

-- textWidth is how wide a font string draws some text, or nil where that can't be measured.
local function textWidth(fs, text)
    if not fs.GetStringWidth then return end
    fs:SetText(text or "")
    local w = fs:GetStringWidth()
    return type(w) == "number" and w or nil
end
local MAX_ROWS = 22

local here -- the spot you're in, for the tooltip

-- Compact shows one line until the mouse is over the overlay.
local function compactNow()
    if not ns.db.settings.overlayCompact then return false end
    return not (o.IsMouseOver and o:IsMouseOver() == true)
end

local function update()
    if not o or not o:IsShown() then return end
    o.big[1]:Hide() o.big[2]:Hide() o.goalBack:Hide() o.goalFill:Hide()
    if compactNow() then
        local left, mid, right = ns.overlayCompact()
        o.title:SetText(left)
        o.mid:SetText(mid)
        o.clock:SetText(right)
        for _, r in ipairs(o.rows) do
            r.label:Hide() r.text:Hide() r.line:Hide() r.right:Hide()
            for _, c in ipairs(r.cols) do c:Hide() end
        end
        o:SetHeight(24)
        return
    end
    local rows, at, clock = ns.overlayRows()
    here = at
    -- The drop columns are as wide as what's in them (prices with a trend, or a big text size,
    -- would otherwise wrap onto the next line), and the overlay grows when they leave too little
    -- room for the item names.
    local colW, probe = {}, o.rows[1].cols[3]
    for k = 1, #COLS do colW[k] = COLS[k].width end
    for _, row in ipairs(rows) do
        if row.cols then
            for k = 1, #COLS do
                local w = textWidth(probe, row.cols[k])
                if w and w + 2 > colW[k] then colW[k] = math.ceil(w + 2) end
            end
        end
    end
    local colsW = colW[1] + colW[2] + colW[3] + 2 * GAP
    local scale = tonumber(ns.db.settings.textSize) or 1
    -- Names need room for their first dozen letters, and a mark ("· 1 listed") after them.
    local nameW, nameProbe = NAME_MIN * scale, o.rows[1].text
    for _, row in ipairs(rows) do
        if row.item and row.mark ~= "" then
            local w = textWidth(nameProbe, shortItem(row.item, NAME_LETTERS) .. row.mark)
            if w and w > nameW then nameW = w end
        end
    end
    local width = math.max(WIDTH, math.ceil(2 * PAD + nameW + 4 + colsW))
    o:SetWidth(width)
    o.title:SetWidth(width - 2 * PAD - 62)
    o.title:SetText(placeTitle())
    o.mid:SetText("")
    o.clock:SetText(clock and (DIM .. clock .. "|r") or "")
    local y = -24
    for i, r in ipairs(o.rows) do
        local row = rows[i]
        r.label:Hide() r.text:Hide() r.line:Hide() r.right:Hide()
        for _, c in ipairs(r.cols) do c:Hide() end
        if row and row.sep then
            r.line:ClearAllPoints()
            r.line:SetPoint("TOPLEFT", PAD, y - 3)
            r.line:SetPoint("TOPRIGHT", -PAD, y - 3)
            r.line:Show()
            y = y - SEP
        elseif row and row.big then
            o.big[1]:ClearAllPoints()
            o.big[1]:SetPoint("TOPLEFT", PAD, y)
            o.big[1]:SetText(row.big[1])
            o.big[1]:Show()
            o.big[2]:ClearAllPoints()
            o.big[2]:SetPoint("TOPRIGHT", -PAD, y)
            o.big[2]:SetText(row.big[2])
            o.big[2]:Show()
            y = y - BIG
        elseif row then
            if row.frac then
                -- The goal's bar, above its line.
                o.goalBack:ClearAllPoints()
                o.goalBack:SetPoint("TOPLEFT", PAD, y - 2)
                o.goalBack:SetSize(width - 2 * PAD, 5)
                o.goalBack:Show()
                if row.frac > 0 then
                    o.goalFill:ClearAllPoints()
                    o.goalFill:SetPoint("TOPLEFT", PAD, y - 2)
                    o.goalFill:SetSize(math.max(1, (width - 2 * PAD) * row.frac), 5)
                    o.goalFill:Show()
                end
                y = y - 10
            end
            local left = PAD
            if row.label then
                r.label:ClearAllPoints()
                r.label:SetPoint("TOPLEFT", PAD, y)
                r.label:SetText(row.label)
                r.label:Show()
                left = PAD + LABEL
            end
            local right = width - PAD
            if row.cols then
                local fromRight = 0
                for k = #r.cols, 1, -1 do
                    local c = r.cols[k]
                    c:ClearAllPoints()
                    c:SetWidth(colW[k])
                    c:SetPoint("TOPRIGHT", -PAD - fromRight, y)
                    fromRight = fromRight + colW[k] + GAP
                    c:SetText(row.cols[k] or "")
                    c:Show()
                end
                right = width - PAD - colsW - 4
            end
            if row.right then
                r.right:ClearAllPoints()
                r.right:SetPoint("TOPRIGHT", -PAD, y)
                r.right:SetText(row.right)
                r.right:Show()
                right = width / 2
            end
            r.text:ClearAllPoints()
            r.text:SetPoint("TOPLEFT", left, y)
            r.text:SetWidth(right - left)
            local text = row.text
            -- An item's name gives way to its mark ("· 1 listed"), but only as much as it must.
            if row.item and row.mark ~= "" then
                local most = #(row.item.name or "")
                local w = textWidth(r.text, text)
                while w and w > right - left and most > 6 do
                    most = most - 1
                    text = shortItem(row.item, most) .. row.mark
                    w = textWidth(r.text, text)
                end
            end
            r.text:SetText(text)
            r.text:Show()
            y = y - ROW
        end
    end
    o:SetHeight(-y + 6)
end

local function menu()
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(o, function(_, root)
            root:CreateTitle("FarmForever")
            root:CreateButton("Open FarmForever", FarmForever_Toggle)
            root:CreateButton("Start a new session", function() ns.resetSession() update() end)
            root:CreateCheckbox("Lock in place", function() return ns.db.settings.overlayLocked end, function()
                ns.db.settings.overlayLocked = not ns.db.settings.overlayLocked
                ns.overlayLook()
            end)
            root:CreateCheckbox("Compact (one line until you hover)", function() return ns.db.settings.overlayCompact end, function()
                ns.db.settings.overlayCompact = not ns.db.settings.overlayCompact
                update()
            end)
            root:CreateCheckbox("Click through (hold Alt to use it)", function() return ns.db.settings.overlayClickThrough end, function()
                ns.setOverlayClickThrough(not ns.db.settings.overlayClickThrough)
            end)
            root:CreateButton("Settings", ns.openSettings)
            root:CreateButton("Hide the overlay", function() ns.setOverlay(false) end)
        end)
    else
        ns.openSettings()
    end
end

-- overlayTooltip says what the spot's estimate is made of, and how to use the overlay.
function ns.overlayTooltip(owner)
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip:AddLine("FarmForever")
    if here then
        GameTooltip:AddLine(("This spot's estimate: %s an hour."):format(C.money(here.expected)), 1, 1, 1, true)
        GameTooltip:AddDoubleLine("By your stats", C.money(here.theory) .. "/h", 0.8, 0.8, 0.8, 1, 1, 1)
        if here.players then GameTooltip:AddDoubleLine("Players like you", C.money(here.players) .. "/h", 0.8, 0.8, 0.8, 1, 1, 1) end
        if here.you then GameTooltip:AddDoubleLine("You, before", C.money(here.you) .. "/h", 0.8, 0.8, 0.8, 1, 1, 1) end
        GameTooltip:AddLine(" ")
    end
    GameTooltip:AddLine("Gained counts coin, and items at what they sell for now.", 0.8, 0.8, 0.8, true)
    GameTooltip:AddLine("Click to open the window. Drag to move. Right-click for options.", 0.8, 0.8, 0.8, true)
    if ns.db.settings.overlayClickThrough then
        GameTooltip:AddLine("Clicks go through to the game unless you hold Alt.", 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end

local function build()
    o = CreateFrame("Button", "FarmForeverOverlay", UIParent)
    o:SetSize(WIDTH, 60)
    o:SetFrameStrata("MEDIUM")
    o:SetClampedToScreen(true)
    o:RegisterForDrag("LeftButton")
    o:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    o.bg = o:CreateTexture(nil, "BACKGROUND")
    o.bg:SetAllPoints()
    if ns.skin.modern() then ns.skin.border(o, 1, 1, 1, 0.1) end
    local title = o:CreateFontString(nil, "OVERLAY", ns.skin.font("gold", true))
    title:SetPoint("TOPLEFT", PAD, -6)
    title:SetText("FarmForever")
    title:SetJustifyH("LEFT")
    title:SetWidth(WIDTH - 2 * PAD - 62)
    title:SetWordWrap(false)
    o.title = title
    o.mid = o:CreateFontString(nil, "OVERLAY", ns.skin.font("normal", true))
    o.mid:SetPoint("TOP", 20, -6)
    o.big = { o:CreateFontString(nil, "OVERLAY", ns.skin.font("large", true)), o:CreateFontString(nil, "OVERLAY", ns.skin.font("large", true)) }
    o.goalBack = o:CreateTexture(nil, "ARTWORK")
    o.goalBack:SetColorTexture(1, 1, 1, 0.12)
    o.goalFill = o:CreateTexture(nil, "OVERLAY")
    o.goalFill:SetColorTexture(1, 0.82, 0, 0.9)
    o.clock = o:CreateFontString(nil, "OVERLAY", ns.skin.font("small", true))
    o.clock:SetPoint("TOPRIGHT", -PAD, -8)
    o.rows = {}
    for i = 1, MAX_ROWS do
        local r = { cols = {} }
        r.label = o:CreateFontString(nil, "OVERLAY", ns.skin.font("dim", true))
        r.label:SetJustifyH("LEFT")
        r.text = o:CreateFontString(nil, "OVERLAY", ns.skin.font("small", true))
        r.text:SetJustifyH("LEFT")
        r.text:SetWordWrap(false)
        for k = 1, #COLS do
            local c = o:CreateFontString(nil, "OVERLAY", ns.skin.font("small", true))
            c:SetJustifyH("RIGHT")
            c:SetWordWrap(false)
            c:SetWidth(COLS[k].width)
            r.cols[k] = c
        end
        r.right = o:CreateFontString(nil, "OVERLAY", ns.skin.font("small", true))
        r.right:SetJustifyH("RIGHT")
        r.line = o:CreateTexture(nil, "ARTWORK")
        r.line:SetHeight(1)
        r.line:SetColorTexture(1, 1, 1, 0.12)
        o.rows[i] = r
    end
    o:SetScript("OnDragStart", function(self)
        if not ns.db.settings.overlayLocked then dragging = true self:StartMoving() end
    end)
    o:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        dragging = false
        local point, _, _, x, y = self:GetPoint()
        ns.db.settings.overlayPos = { point, x, y }
        overlayMouse()
    end)
    -- Holding Alt makes a click-through overlay usable.
    o:RegisterEvent("MODIFIER_STATE_CHANGED")
    o:SetScript("OnEvent", overlayMouse)
    o:SetScript("OnClick", function(_, button)
        if button == "RightButton" then menu() else FarmForever_Toggle() end
    end)
    o:SetScript("OnEnter", ns.overlayTooltip)
    o:SetScript("OnLeave", function() GameTooltip:Hide() end)
    o:SetScript("OnShow", update)
    -- Compact: open up as soon as the mouse is over it, and close again when it leaves.
    local waited, over = 0, false
    o:SetScript("OnUpdate", function(self, dt)
        waited = waited + (dt or 0)
        if waited < 0.15 then return end
        waited = 0
        if not ns.db.settings.overlayCompact then return end
        local now = self:IsMouseOver() == true
        if now ~= over then over = now update() end
    end)
    C_Timer.NewTicker(2, update)
end

ns.overlayUpdate = function() update() end

function ns.setOverlay(on)
    ns.db.settings.overlay = on
    if on and not o then build() end
    ns.overlayLook()
    update()
end

function ns.resetOverlayPosition()
    ns.db.settings.overlayPos = nil
    if o then place() end
end

ns.overlayRefresh = function()
    rankedAt = 0
    update()
end
