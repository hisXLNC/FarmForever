-- Overlay: a small panel on screen while you farm. It shows this session's gold per hour,
-- how fast you're killing compared with how fast you should, how this spot compares, and a
-- better spot nearby when there is one. Drag it to move it; right-click it for options.

local _, ns = ...
local C = ns.calc

local o
local rankCache, rankedAt = nil, 0
local GOOD, WARN, BAD, DIM = "|cff55dd55", "|cffffaa33", "|cffff5555", "|cff999999"

local function sessionValue(s)
    local v = s.coin
    for id, q in pairs(s.items) do v = v + q * ns.price(id) end
    return v
end

local function duration(sec)
    sec = math.floor(sec)
    if sec >= 3600 then return ("%dh %02dm"):format(sec / 3600, (sec % 3600) / 60) end
    return ("%dm %02ds"):format(sec / 60, sec % 60)
end

-- ranked refreshes the spot list now and then; it's too much work to do every second.
local function ranked()
    if not rankCache or time() - rankedAt > 20 then
        local opts = { overhead = ns.db.settings.overhead, showUnsafe = true }
        rankCache, rankedAt = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, opts), time()
    end
    return rankCache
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
        local value = sessionValue(s)
        local elapsed = math.max(60, time() - s.start)
        rate = value / elapsed * 3600
        lines[#lines + 1] = ("%s%s/h|r  %s in %s"):format(GOOD, C.money(rate), C.money(value), duration(elapsed))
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
            lines[#lines + 1] = (here.status == "no" and BAD .. "Can't farm here: " or WARN .. "Careful: ") .. (here.why or "") .. "|r"
        end
    end
    -- A better place you can farm, if one makes at least a fifth more.
    local mine = here and here.expected or 0
    for _, row in ipairs(ranked()) do
        if row.status ~= "no" and row.key ~= (here and here.key) then
            if row.expected > mine * 1.2 and row.expected > 0 then
                local x, y = (row.cx + 0.5) / ns.GRID, (row.cy + 0.5) / ns.GRID
                if row.guide then x, y = row.guide.x, row.guide.y end
                lines[#lines + 1] = ("Better: %s (%d, %d) %s%s/h|r"):format(ns.mapName(row.map), x * 100 + 0.5, y * 100 + 0.5,
                    GOOD, C.money(row.expected))
            end
            break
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
        if lines[i] then
            fs:SetText(lines[i])
            fs:Show()
        else
            fs:Hide()
        end
    end
    o:SetHeight(24 + #lines * 15)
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
    o:SetSize(270, 60)
    o:SetFrameStrata("MEDIUM")
    o:SetClampedToScreen(true)
    o:RegisterForDrag("LeftButton")
    o:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    o.bg = o:CreateTexture(nil, "BACKGROUND")
    o.bg:SetAllPoints()
    local title = o:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("TOPLEFT", 8, -6)
    title:SetText("FarmForever")
    o.lines = {}
    for i = 1, 7 do
        local fs = o:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 8, -8 - i * 15)
        fs:SetWidth(254)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        o.lines[i] = fs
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
