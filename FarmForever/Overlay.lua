-- Overlay: a small panel on screen while you farm. It shows what this session's loot is worth
-- (coin and items, and today's total) and its gold per hour,
-- how fast you're killing compared with how fast you should, how this spot compares, a better
-- spot nearby when there is one, and the mats that drop where you are with their prices. Drag it to move it; right-click it for options.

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
local function gainedToday(s)
    local today, total = date("%Y%m%d", time()), s and sessionValue(s) or 0
    for _, h in ipairs(ns.char.history or {}) do
        if h.start and date("%Y%m%d", h.start) == today then total = total + (h.value or 0) end
    end
    return total
end

local function duration(sec)
    sec = math.floor(sec)
    if sec >= 3600 then return ("%dh %02dm"):format(sec / 3600, (sec % 3600) / 60) end
    return ("%dm %02ds"):format(sec / 60, sec % 60)
end

-- ranked refreshes the spot list now and then; it's too much work to do every second.
local function ranked()
    if not rankCache or time() - rankedAt > 60 then
        local opts = { overhead = ns.db.settings.overhead, showUnsafe = true }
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

local function shortItem(e)
    local name = e.name or ("item " .. e.id)
    if #name > 22 then name = name:sub(1, 21) .. "." end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[e.quality]
    return (color and color.hex or "|cffffffff") .. name .. "|r"
end

-- lines works out what the overlay says. It's kept apart from drawing so it can be tested.
function ns.overlayLines()
    local lines = {}
    local map, cx, cy = ns.whereAmI()
    local here
    if map then
        local key = ns.spotKey(map, cx, cy)
        for _, row in ipairs(ranked()) do
            if row.key == key then here = row break end
        end
    end
    local s = ns.session()
    local rate
    if s then
        local value, coin, items = sessionValue(s)
        local elapsed = math.max(60, time() - s.start)
        rate = value / elapsed * 3600
        -- Items are worth what they'd sell for now, so the total is approximate (~).
        lines[#lines + 1] = ("Gained %s~%s|r in %s, %s%s/h|r"):format(GOOD, C.money(value), duration(elapsed), GOOD, C.money(rate))
        local parts = DIM .. "coin " .. C.money(coin) .. " + items ~" .. C.money(items)
        local today = gainedToday(s)
        if today > value + 0.5 then parts = parts .. ", today ~" .. C.money(today) end
        lines[#lines + 1] = parts .. "|r"
        local ttk = s.kills > 0 and s.combat / s.kills
        local should = here and here.mobs[1] and here.mobs[1].th.ttk
        local speed = ("%d kills"):format(s.kills)
        if ttk and ttk > 0 then
            speed = speed .. (", %ds each"):format(ttk + 0.5)
            if should then
                local color = ttk <= should * 1.15 and GOOD or (ttk <= should * 1.6 and WARN or BAD)
                speed = speed .. (" %s(should be %ds)|r"):format(color, should + 0.5)
            end
        end
        lines[#lines + 1] = speed
    else
        lines[#lines + 1] = DIM .. "Kill and loot something to start a session.|r"
        local today = gainedToday(nil)
        if today > 0 then lines[#lines + 1] = ("Gained today %s~%s|r"):format(GOOD, C.money(today)) end
    end
    if here then
        -- Your actual against the estimate for this spot.
        local line = "Here: estimate " .. C.money(here.expected) .. "/h"
        if rate and here.expected and here.expected > 0 then
            local diff = (rate - here.expected) / here.expected * 100
            local color = diff >= -10 and GOOD or (diff >= -35 and WARN or BAD)
            line = line .. (", you %s%+d%%|r"):format(color, diff >= 0 and math.floor(diff + 0.5) or -math.floor(-diff + 0.5))
        end
        lines[#lines + 1] = line
        local parts = { "should " .. C.money(here.theory) }
        if here.players then parts[#parts + 1] = "players " .. C.money(here.players) end
        if here.you then parts[#parts + 1] = "you before " .. C.money(here.you) end
        lines[#lines + 1] = DIM .. table.concat(parts, ", ") .. " (per hour)|r"
        if here.status ~= "ok" then
            lines[#lines + 1] = (here.status == "no" and BAD .. "Farming here is ineffective: " or WARN .. "Careful: ") .. (here.why or "") .. "|r"
        end
    end
    -- A better place you can farm, if one makes at least a fifth more.
    local mine = here and here.expected or 0
    for _, row in ipairs(ranked()) do
        if row.status ~= "no" and row.key ~= (here and here.key) then
            if row.expected > mine * 1.2 and row.expected > 0 then
                local x, y = row.x or (row.cx + 0.5) / ns.GRID, row.y or (row.cy + 0.5) / ns.GRID
                lines[#lines + 1] = ("Better: %s (%d, %d) %s%s/h|r"):format(ns.mapName(row.map), x * 100 + 0.5, y * 100 + 0.5,
                    GOOD, C.money(row.expected))
            end
            break
        end
    end
    -- The mats that drop here and what they sell for.
    if ns.db.settings.overlayDrops ~= false then
        local list, junk = ns.overlayDrops(s, here)
        if #list > 0 or junk > 0 then
            lines[#lines + 1] = "|cffffd100Drops here|r " .. DIM .. "(price each)|r"
            for _, e in ipairs(list) do
                -- How many you've looted, then the chance a kill (more than one a kill: how many).
                local count = e.got and ("|cffffffff x" .. e.got .. "|r") or ""
                if e.per then
                    count = count .. DIM .. " " .. (e.per >= 1 and ("%.1f a kill"):format(e.per) or ns.chanceText(e.per)) .. "|r"
                end
                local w = ns.prices.worth(e.id)
                local price = (w and w.onAH and "|cffffffff" or DIM) .. C.money(e.price) .. "|r"
                if ns.prices.trend then
                    local dp = ns.prices.trend(e.id)
                    if dp and math.abs(dp) >= 0.05 then
                        price = price .. (dp < 0 and BAD or GOOD) .. (" %+d%%|r"):format(dp * 100 + (dp < 0 and -0.5 or 0.5))
                    end
                end
                lines[#lines + 1] = { "  " .. shortItem(e) .. count, price }
            end
            if junk > 0 then lines[#lines + 1] = { DIM .. "  Vendor trash|r", DIM .. C.money(junk) .. "|r" } end
        end
    end
    return lines, here
end

local function place()
    local p = ns.db.settings.overlayPos
    o:ClearAllPoints()
    if p then o:SetPoint(p[1], UIParent, p[1], p[2], p[3]) else o:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -240) end
end

function ns.overlayLook()
    if not o then return end
    local st = ns.db.settings
    o:SetScale(st.overlayScale or 1)
    o.bg:SetColorTexture(0, 0, 0, st.overlayAlpha or 0.55)
    o:SetMovable(not st.overlayLocked)
    o:EnableMouse(true)
    o:SetShown(st.overlay)
    place()
end

local function update()
    if not o or not o:IsShown() then return end
    local lines = ns.overlayLines()
    for i, fs in ipairs(o.lines) do
        local l, right = lines[i], o.rights[i]
        if type(l) == "table" then l, right.text = l[1], l[2] else right.text = nil end
        if l then
            fs:SetText(l)
            fs:SetWidth(right.text and 200 or 264)
            fs:Show()
        else
            fs:Hide()
        end
        right:SetText(right.text or "")
        right:SetShown(right.text ~= nil)
    end
    o:SetHeight(24 + math.min(#lines, #o.lines) * 15)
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
            root:CreateButton("Settings", ns.openSettings)
            root:CreateButton("Hide the overlay", function() ns.setOverlay(false) end)
        end)
    else
        ns.openSettings()
    end
end

local function build()
    o = CreateFrame("Button", "FarmForeverOverlay", UIParent)
    o:SetSize(280, 60)
    o:SetFrameStrata("MEDIUM")
    o:SetClampedToScreen(true)
    o:RegisterForDrag("LeftButton")
    o:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    o.bg = o:CreateTexture(nil, "BACKGROUND")
    o.bg:SetAllPoints()
    local title = o:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("TOPLEFT", 8, -6)
    title:SetText("FarmForever")
    o.title = title
    o.lines, o.rights = {}, {}
    for i = 1, 15 do
        local fs = o:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 8, -8 - i * 15)
        fs:SetWidth(264)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        o.lines[i] = fs
        local right = o:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        right:SetPoint("TOPRIGHT", -8, -8 - i * 15)
        right:SetJustifyH("RIGHT")
        o.rights[i] = right
    end
    o:SetScript("OnDragStart", function(self) if not ns.db.settings.overlayLocked then self:StartMoving() end end)
    o:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, _, x, y = self:GetPoint()
        ns.db.settings.overlayPos = { point, x, y }
    end)
    o:SetScript("OnClick", function(_, button)
        if button == "RightButton" then menu() else FarmForever_Toggle() end
    end)
    o:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("FarmForever")
        GameTooltip:AddLine("Click to open the window. Drag to move. Right-click for options.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    o:SetScript("OnLeave", function() GameTooltip:Hide() end)
    o:SetScript("OnShow", update)
    C_Timer.NewTicker(2, update)
end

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
