-- Check: /ff check says which parts of FarmForever work on this game client. WoW: Forever's
-- rules for addons aren't fully documented, so FarmForever counts what actually happens as you
-- play (mobs seen, kills counted, coin read, auction house read, messages sent and received)
-- and reports it, in a window you can copy the text from.

local _, ns = ...

-- note counts something that happened, with when and an optional detail.
function ns.note(key, detail)
    local db = ns.db
    if not db then return end
    db.diag = db.diag or {}
    local d = db.diag[key]
    if not d then
        d = { n = 0 }
        db.diag[key] = d
    end
    d.n, d.t = d.n + 1, time()
    if detail ~= nil then d.last = detail end
end

local function count(key) return ns.db.diag and ns.db.diag[key] and ns.db.diag[key].n or 0 end
local function last(key) return ns.db.diag and ns.db.diag[key] and ns.db.diag[key].last end

local OK, MAYBE, BAD = "|cff55dd55OK|r", "|cffffaa33not seen yet|r", "|cffff5555problem|r"

-- report lists each part, whether it works, and what was seen.
function ns.checkReport()
    local lines = {}
    local function add(state, what, detail)
        lines[#lines + 1] = { state = state, what = what, detail = detail }
    end
    local s = ns.readStats()

    local missing = {}
    for _, k in ipairs({ "level", "class", "ilvl", "hp", "armor", "crit" }) do
        if s[k] == nil then missing[#missing + 1] = k end
    end
    if s.class ~= "MAGE" and s.class ~= "PRIEST" and s.class ~= "WARLOCK" and not s.mhAvg then missing[#missing + 1] = "weapon damage" end
    add(#missing == 0 and OK or BAD, "Your character",
        ("level %s %s, item level %s, spec %s, professions: %s%s"):format(tostring(s.level), tostring(s.class), tostring(s.ilvl),
            (s.spec and s.spec ~= "") and s.spec or "unknown", ns.profsText(s) or "none read",
            #missing > 0 and (", can't read: " .. table.concat(missing, ", ")) or ""))

    local map = ns.whereAmI()
    add(map and OK or (count("noPosition") > 0 and BAD or MAYBE), "Your place on the map",
        map and ("map " .. map .. " (" .. ns.mapName(map) .. ")") or "couldn't read it here (normal inside dungeons)")

    local seen, plates, hp = count("mobSeen"), count("mobNameplate"), count("mobHealth")
    add(seen > 0 and OK or MAYBE, "Seeing mobs", ("%d seen (%d from nameplates), health read %d times"):format(seen, plates, hp))

    local kills, bySource, byMoney = count("kill"), count("coinBySource"), count("coinByMoney")
    add(kills > 0 and OK or MAYBE, "Counting kills from loot", ("%d kills counted"):format(kills))
    if bySource + byMoney > 0 then
        add(OK, "Reading coin per corpse", bySource > 0 and ("from the loot window %d times"):format(bySource)
            or ("worked out from your money %d times (the loot window doesn't say)"):format(byMoney))
    else
        add(MAYBE, "Reading coin per corpse", "loot a mob that drops coin")
    end

    local secret = count("secret")
    add(OK, "Hidden (\"secret\") values", secret > 0 and ("the game hid %d values; FarmForever skipped them"):format(secret) or "none met so far")

    local asked, read = count("scanAsked"), count("scanRead")
    if read > 0 then
        add(OK, "Reading the auction house", ("read %d times, last time %s items"):format(read, tostring(last("scanRead"))))
    elseif asked > 0 then
        add(BAD, "Reading the auction house", "asked the game for the auction list, but it never arrived")
    else
        add(MAYBE, "Reading the auction house", "open the auction house once")
    end
    add(count("browse") > 0 and OK or MAYBE, "Prices from searches", ("%d searches seen"):format(count("browse")))
    local others = ns.prices.addons()
    add(OK, "Other price addons", #others > 0 and table.concat(others, ", ") or "none (not needed)")

    if not ns.db.settings.share then
        add(MAYBE, "Sharing with other players", "switched off in settings")
    else
        local id = ns.call(GetChannelName, ns.CHANNEL)
        local joined = type(id) == "number" and id > 0
        local sent, received, failed = count("sent"), count("received"), count("sendFailed")
        local players = ns.share and select(1, ns.share.players()) or 0
        add(joined and OK or BAD, "Sharing channel", joined and ("joined (channel " .. id .. ")") or "couldn't join it: sharing only works through your guild")
        add(failed > 0 and sent == 0 and BAD or (sent > 0 and OK or MAYBE), "Sending", ("%d messages sent, %d refused by the game"):format(sent, failed))
        add(received > 0 and OK or MAYBE, "Receiving", ("%d messages from %d players"):format(received, players))
    end

    local routes = {}
    if Polestar then routes[#routes + 1] = "Polestar" end
    if TomTom then routes[#routes + 1] = "TomTom" end
    add(OK, "Route arrows", #routes > 0 and table.concat(routes, ", ") or "none (the map pin still works)")
    add(ns.data and OK or MAYBE, "Game database", ns.data and ("%s, built %s"):format(ns.data.sources or "?", ns.data.built or "?") or "not included")
    local dr = ns.drops
    add(dr and OK or MAYBE, "Forever drop chances", dr and ("%d kills counted (%s), built %s"):format(dr.kills or 0, dr.source or "?", dr.built or "?")
        or "not included: drops go by the original game's loot tables")
    return lines
end

function ns.checkText(plain)
    local out = { ("FarmForever %s check, %s"):format(ns.VERSION, date("%Y-%m-%d %H:%M")) }
    for _, l in ipairs(ns.checkReport()) do
        local state = plain and l.state:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") or l.state
        out[#out + 1] = ("%s: %s - %s"):format(l.what, state, l.detail)
    end
    return table.concat(out, "\n")
end

-- The window: the report as text you can select and copy (Ctrl+A, then Ctrl+C).
local win
function ns.showCheck()
    if not win then
        local ok, f = pcall(CreateFrame, "Frame", "FarmForeverCheck", UIParent, "BasicFrameTemplateWithInset")
        if not ok then f = CreateFrame("Frame", "FarmForeverCheck", UIParent) end
        win = f
        f:SetSize(620, 400)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "FarmForeverCheck")
        if f.TitleText then f.TitleText:SetText("FarmForever check") end
        local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", 14, -30)
        hint:SetText("What works on this client. To send it on: click the text, press Ctrl+A, then Ctrl+C.")
        local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 12, -50)
        scroll:SetPoint("BOTTOMRIGHT", -32, 12)
        local box = CreateFrame("EditBox", nil, scroll)
        box:SetMultiLine(true)
        box:SetAutoFocus(false)
        box:SetFontObject("ChatFontNormal")
        box:SetWidth(560)
        box:SetScript("OnEscapePressed", function() f:Hide() end)
        scroll:SetScrollChild(box)
        f.box = box
    end
    win.box:SetText(ns.checkText(true))
    win:Show()
    for _, line in ipairs(ns.checkReport()) do
        ns.print(line.what .. ": " .. line.state .. " - " .. line.detail)
    end
end
