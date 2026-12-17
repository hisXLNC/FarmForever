-- Settings: FarmForever's page in the game's Options (Esc > Options > AddOns > FarmForever),
-- also opened with /ff settings, the cog in the window, or right-clicking the overlay.

local _, ns = ...

local panel, category, standalone
local refreshers = {}

-- What the search looks through: every setting's name and help line, and the section it's in.
local index, building = {}, nil
local function listed(label, help, y)
    if building and type(label) == "string" and #label >= 3 then
        index[#index + 1] = { section = building, label = label, help = help or "", y = y or 0 }
    end
end

local function heading(parent, text, y)
    local fs = parent:CreateFontString(nil, "OVERLAY", ns.skin.font("large"))
    fs:SetPoint("TOPLEFT", 16, y)
    fs:SetText(text)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 0.82, 0, 0.25)
    line:SetSize(450, 1)
    line:SetPoint("TOPLEFT", 16, y - 22)
    listed(text, nil, y)
    return y - 32
end

local function note(parent, text, x, y, width)
    local fs = parent:CreateFontString(nil, "OVERLAY", ns.skin.font("small"))
    fs:SetPoint("TOPLEFT", x, y)
    fs:SetWidth(width or 420)
    fs:SetJustifyH("LEFT")
    fs:SetTextColor(0.75, 0.75, 0.75)
    fs:SetText(text)
    return fs
end

local function checkbox(parent, y, label, help, key, onChange)
    local cb = ns.skin.check(parent)
    cb:SetSize(26, 26)
    cb:SetPoint("TOPLEFT", 20, y)
    local text = cb:CreateFontString(nil, "OVERLAY", ns.skin.font("normal"))
    text:SetPoint("LEFT", cb, "RIGHT", 4, 1)
    text:SetText(label)
    note(parent, help, 52, y - 22)
    listed(label, help, y)
    cb:SetScript("OnClick", function(self)
        local on = self:GetChecked() and true or false
        if onChange then onChange(on) else ns.db.settings[key] = on end
    end)
    refreshers[#refreshers + 1] = function() cb:SetChecked(ns.db.settings[key]) end
    return y - 50
end

local function slider(parent, y, label, help, key, min, max, step, show, onChange)
    local text = parent:CreateFontString(nil, "OVERLAY", ns.skin.font("normal"))
    text:SetPoint("TOPLEFT", 24, y)
    local s = CreateFrame("Slider", nil, parent, "BackdropTemplate")
    s:SetOrientation("HORIZONTAL")
    s:SetSize(140, 16)
    s:SetPoint("TOPLEFT", 270, y + 1)
    s:SetMinMaxValues(min, max)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    if ns.skin.modern() then
        local track = s:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT")
        track:SetPoint("RIGHT")
        track:SetHeight(4)
        track:SetColorTexture(1, 1, 1, 0.14)
        local thumb = s:CreateTexture(nil, "OVERLAY")
        thumb:SetSize(8, 16)
        thumb:SetColorTexture(1, 0.82, 0, 1)
        s:SetThumbTexture(thumb)
    else
        s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    end
    if s.SetBackdrop and not ns.skin.modern() then
        s:SetBackdrop({ bgFile = "Interface\\Buttons\\UI-SliderBar-Background", edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
            tile = true, tileSize = 8, edgeSize = 8, insets = { left = 3, right = 3, top = 6, bottom = 6 } })
    end
    local value = parent:CreateFontString(nil, "OVERLAY", ns.skin.font("gold"))
    value:SetPoint("LEFT", s, "RIGHT", 10, 0)
    local function paint(v)
        text:SetText(label)
        value:SetText(show(v))
    end
    s:SetScript("OnValueChanged", function(_, v)
        v = math.floor(v / step + 0.5) * step
        if ns.db.settings[key] ~= v then
            ns.db.settings[key] = v
            if onChange then onChange(v) end
        end
        paint(v)
    end)
    note(parent, help, 40, y - 20)
    listed(label, help, y)
    refreshers[#refreshers + 1] = function()
        s:SetValue(ns.db.settings[key])
        paint(ns.db.settings[key])
    end
    return y - 50
end

local function button(parent, x, y, label, width, onClick)
    local b = ns.skin.button(parent)
    b:SetSize(width or 170, 24)
    b:SetPoint("TOPLEFT", x, y)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    listed(label, nil, y)
    return b
end

local function confirm(name, text, onAccept)
    StaticPopupDialogs[name] = { text = text, button1 = YES or "Yes", button2 = NO or "No", OnAccept = onAccept,
        timeout = 0, whileDead = true, hideOnEscape = true }
    StaticPopup_Show(name)
end

local function build()
    panel = CreateFrame("Frame", "FarmForeverSettings", UIParent)
    panel.name = "FarmForever"
    panel:Hide()
    local scroll = CreateFrame("ScrollFrame", nil, panel, "ScrollFrameTemplate")
    local ok = scroll and scroll.SetScrollChild
    local body
    if ok then
        scroll:SetPoint("TOPLEFT", 0, -4)
        scroll:SetPoint("BOTTOMRIGHT", -26, 4)
        body = CreateFrame("Frame", nil, scroll)
        body:SetSize(600, 1000)
        scroll:SetScrollChild(body)
    else
        body = panel
    end

    local title = body:CreateFontString(nil, "OVERLAY", ns.skin.font("huge"))
    title:SetPoint("TOPLEFT", 16, -12)
    title:SetText("FarmForever |cffaaaaaav" .. ns.VERSION .. "|r")
    panel.titleText = title
    note(body, "Finds where you make the most gold an hour, for your level, gear and spec. Version " .. ns.VERSION .. ".", 16, -42, 560)

    -- Sections down the left; one shows at a time.
    local sections, nav = {}, {}
    local results
    local function show(name)
        if not sections[name] then name = "Look" end
        ns.db.settings.settingsTab = name
        for n, f in pairs(sections) do f:SetShown(n == name) end
        if results then results:Hide() end
        for _, b in ipairs(nav) do
            ns.skin.active(b, b.name == name)
        end
        if body ~= panel then body:SetHeight(math.max(300, sections[name].tall + 90)) end
    end
    ns.showSettingsSection = show
    local function section(name)
        local f = CreateFrame("Frame", nil, body)
        f:SetPoint("TOPLEFT", 124, -66)
        f:SetSize(480, 620)
        f:Hide()
        sections[name] = f
        building = name
        local b = ns.skin.button(body)
        b:SetSize(108, 24)
        b:SetPoint("TOPLEFT", 12, -70 - #nav * 28)
        b:SetText(name)
        b.name = name
        b:SetScript("OnClick", function() show(name) end)
        nav[#nav + 1] = b
        return f
    end
    local function pct(v) return math.floor(v * 100 + 0.5) .. "%" end
    local function redraw() if ns.overlayRefresh then ns.overlayRefresh() end if ns.overlayUpdate then ns.overlayUpdate() end end

    -- tick is a small checkbox with no help line, for lists of them.
    local function tick(parent, x, y, label, key, onChange)
        local cb = ns.skin.check(parent)
        cb:SetSize(24, 24)
        cb:SetPoint("TOPLEFT", x, y)
        local text = cb:CreateFontString(nil, "OVERLAY", ns.skin.font("small"))
        text:SetPoint("LEFT", cb, "RIGHT", 2, 0)
        text:SetText(label)
        listed(label, "Overlay rows", y)
        cb:SetScript("OnClick", function(self)
            ns.db.settings[key] = self:GetChecked() and true or false
            if onChange then onChange() end
        end)
        refreshers[#refreshers + 1] = function() cb:SetChecked(ns.db.settings[key] ~= false) end
    end

    -- Look
    local f = section("Look")
    local y = heading(f, "Theme", -2)
    note(f, "Modern is flat and dark. Classic uses the game's own windows and buttons, as FarmForever looked before. Changing it reloads the interface.", 24, y)
    y = y - 40
    local themes = {}
    for i, t in ipairs({ { "modern", "Modern" }, { "classic", "Classic" } }) do
        local b = button(f, 24 + (i - 1) * 130, y, t[2], 120, function() ns.setTheme(t[1]) end)
        b.theme = t[1]
        themes[i] = b
    end
    refreshers[#refreshers + 1] = function()
        for _, b in ipairs(themes) do ns.skin.active(b, (ns.db.settings.theme or "modern") == b.theme) end
    end
    y = heading(f, "Text", y - 44)
    -- The typeface: step through the ones there are with the arrows.
    local faceLabel = f:CreateFontString(nil, "OVERLAY", ns.skin.font("normal"))
    faceLabel:SetPoint("TOPLEFT", 24, y)
    faceLabel:SetText("Font")
    listed("Font", "The typeface FarmForever's text is in.", y)
    local faceName = f:CreateFontString(nil, "OVERLAY", ns.skin.font("gold"))
    faceName:SetPoint("TOPLEFT", 268, y)
    faceName:SetWidth(144)
    faceName:SetJustifyH("CENTER")
    faceName:SetWordWrap(false)
    local function faceNow()
        local faces, now = ns.skin.faces(), ns.db.settings.font or "default"
        for i, c in ipairs(faces) do
            if c.key == now then return faces, i end
        end
        return faces, 1
    end
    local function stepFace(by)
        local faces, i = faceNow()
        i = (i - 1 + by) % #faces + 1
        ns.setFont(faces[i].key)
        faceName:SetText(faces[i].name)
    end
    button(f, 240, y + 5, "<", 24, function() stepFace(-1) end)
    button(f, 416, y + 5, ">", 24, function() stepFace(1) end)
    note(f, "The typeface FarmForever's text is in. Default is the game's own; Arial Narrow fits more in a column. Fonts other addons share (LibSharedMedia) are listed too.", 40, y - 20)
    refreshers[#refreshers + 1] = function()
        local faces, i = faceNow()
        faceName:SetText(faces[i].name)
    end
    y = y - 62
    y = slider(f, y, "Text size", "How big FarmForever's text is. The window and the overlay grow with it, so everything still fits; these settings do the next time they open.",
        "textSize", 0.8, 1.4, 0.05, pct, function(v) ns.setTextSize(v) end)
    f.tall = -y + 20

    -- Overlay
    f = section("Overlay")
    y = heading(f, "Show", -2)
    y = checkbox(f, y, "Show the overlay", "A small panel with what you've gained, your gold per hour, your kill speed, and a better spot when there is one.",
        "overlay", function(on) ns.setOverlay(on) end)
    y = checkbox(f, y, "Compact: one line until the mouse is over it", "Just what you've gained, the rate and the time. Move the mouse over it for the rest.",
        "overlayCompact", function(on) ns.db.settings.overlayCompact = on redraw() end)
    y = heading(f, "Rows", y - 4)
    note(f, "Pick what the overlay shows. What you've gained and your gold an hour are always there.", 24, y)
    y = y - 22
    local ROWS = { { "ovSplit", "Coin and items apart" }, { "ovToday", "Today's total" }, { "ovPace", "Kill pace" }, { "ovSpot", "How this spot is doing" },
        { "ovBetter", "A better spot" }, { "overlayDrops", "What drops here" }, { "ovBags", "Bag space" }, { "ovPriceAge", "How old prices are" } }
    for i, r in ipairs(ROWS) do
        tick(f, 20 + ((i - 1) % 2) * 220, y - math.floor((i - 1) / 2) * 24, r[2], r[1], redraw)
    end
    y = y - math.ceil(#ROWS / 2) * 24 - 10
    y = slider(f, y, "Gold goal for the day", "A bar on the overlay shows how far along you are, and how long it'll take at your rate.",
        "goalGold", 0, 2000, 25, function(v) return v > 0 and (v .. "g") or "off" end, redraw)
    y = heading(f, "Behaviour", y - 4)
    y = checkbox(f, y, "Lock in place", "Stops it moving when you drag it.", "overlayLocked",
        function(on) ns.db.settings.overlayLocked = on ns.overlayLook() end)
    y = checkbox(f, y, "Click through", "The mouse goes to the game behind it, so it never gets in the way. Hold Alt to click, drag or right-click it.",
        "overlayClickThrough", function(on) ns.setOverlayClickThrough(on) end)
    y = heading(f, "Look", y - 4)
    y = slider(f, y, "Size", "How big the overlay is.", "overlayScale", 0.6, 1.6, 0.05, pct, function() ns.overlayLook() end)
    y = slider(f, y, "Opacity", "How see-through the whole overlay is, text and all.", "overlayOpacity", 0.2, 1, 0.05, pct, function() ns.overlayLook() end)
    y = slider(f, y, "Background", "How dark the panel behind the overlay's text is.", "overlayAlpha", 0, 1, 0.05, pct, function() ns.overlayLook() end)
    button(f, 24, y + 4, "Put the overlay back", 170, function() ns.resetOverlayPosition() end)
    f.tall = -y + 30

    -- Farming
    f = section("Farming")
    y = heading(f, "What counts as a farm", -2)
    y = checkbox(f, y, "Include elite mobs", "Off: spots with elite mobs are never suggested. On: elites are judged like any mob, by whether your level, damage and health can handle them, and stay 'risky' until you're 3 levels above them.",
        "elites", function(on) ns.setElites(on) end)
    y = y - 14
    y = checkbox(f, y, "Show places I can't farm", "Lists the spots that are too dangerous or too slow for you too, marked in red.",
        "showUnsafe", function(on) ns.db.settings.showUnsafe = on ns.refresh() end)
    y = slider(f, y, "Time per kill for looting and walking", "Added to every kill when working out what you should make. At 15 s, the time you really take is used instead, once you've made 100 kills.",
        "overhead", 0, 60, 1, function(v) return v .. " s" end)
    y = heading(f, "Hidden spots", y - 4)
    local hiddenNote = note(f, "", 24, y)
    refreshers[#refreshers + 1] = function()
        local n = ns.hiddenCount and ns.hiddenCount() or 0
        hiddenNote:SetText(n == 0 and "None hidden. Right-click a spot in the list to hide it." or (n .. (n == 1 and " spot is" or " spots are") .. " hidden from the list and the overlay."))
    end
    y = y - 22
    button(f, 24, y, "Show them again", 150, function()
        ns.unhideAll()
        for _, r in ipairs(refreshers) do r() end
    end)
    f.tall = -y + 30

    -- Prices
    f = section("Prices")
    y = heading(f, "Where prices come from", -2)
    y = checkbox(f, y, "Read the auction house when I open it", "Takes about a minute in the background. If another addon already read it, FarmForever uses that.",
        "autoScan")
    y = checkbox(f, y, "Count vendor prices only", "For when you sell everything to vendors rather than on the auction house.",
        "vendorOnly", function(on) ns.db.settings.vendorOnly = on ns.prices.forget() ns.refresh() end)
    local source = note(f, "", 24, y)
    refreshers[#refreshers + 1] = function() source:SetText("Now: " .. ns.priceSource() .. ".") end
    y = y - 40
    y = heading(f, "How far to trust them", y - 4)
    y = slider(f, y, "Mark prices older than", "A grey note such as '6d old' goes next to a price that hasn't been seen for this long.",
        "priceStaleDays", 1, 14, 1, function(v) return v == 1 and "1 day" or (v .. " days") end, function() ns.refresh() redraw() end)
    y = checkbox(f, y, "Warn when few are listed", "An orange note such as '3 listed' goes next to an item with 5 or fewer for sale: it may sell slowly, or for less.",
        "thinWarn", function(on) ns.db.settings.thinWarn = on ns.refresh() redraw() end)
    f.tall = -y + 10

    -- Alerts
    f = section("Alerts")
    y = heading(f, "In chat", -2)
    y = checkbox(f, y, "Suggest better spots", "When you level up or change gear, say so if somewhere you can farm now pays clearly better.",
        "suggest")
    y = checkbox(f, y, "Tell me about new spots players find", "When other players turn up a spot you can farm that beats your best (at most once an hour).",
        "announce")
    y = checkbox(f, y, "Warn when my bags are nearly full", "Says so once when 3 slots or fewer are left while you're farming.",
        "bagWarn")
    y = checkbox(f, y, "Sum up each session when it ends", "What you made, how fast, and your best loot, 5 minutes after your last kill.",
        "recap")
    y = heading(f, "On the minimap", y - 4)
    y = checkbox(f, y, "Show the minimap button", "Click it to open FarmForever, right-click for these settings, drag it around the minimap.",
        "minimapButton", function(on) ns.setMinimapButton(on) end)
    f.tall = -y + 10

    -- Sharing
    f = section("Sharing")
    y = heading(f, "With other players", -2)
    y = checkbox(f, y, "Share farming data with other players", "Swaps what mobs drop, how fast players like you kill them, dungeon runs and auction prices with other FarmForever players. Never names, bags or gold.",
        "share", function(on) ns.share.setSharing(on) end)
    y = y - 14
    local stats = note(f, "", 24, y + 4)
    refreshers[#refreshers + 1] = function()
        local all, recent = ns.share.players()
        stats:SetText(("Data from %d players so far, %d of them in the last day."):format(all, recent))
    end
    y = y - 24
    y = heading(f, "As a code", y - 4)
    button(f, 24, y, "Copy my data as a code", 190, function() ns.showCode("export") end)
    button(f, 224, y, "Add someone's code", 170, function() ns.showCode("import") end)
    note(f, "For when the hidden channel doesn't work, or to swap data with friends on Discord.", 24, y - 30)
    y = heading(f, "The shared store", y - 62)
    button(f, 24, y, "Send my data to the store", 210, function() ns.showCode("contribute") end)
    local stored = note(f, "", 24, y - 30)
    refreshers[#refreshers + 1] = function()
        local n = ns.share.storePlayers()
        stored:SetText(("Everyone's farming data put together, shipped with the addon so new players start with it. Yours goes in without your character's name. %s"):format(
            n == 0 and "Nobody's data came with this version yet." or ("Data from %d player%s came with this version."):format(n, n == 1 and "" or "s")))
    end
    f.tall = -y + 80

    -- Your data
    f = section("Your data")
    y = heading(f, "Kept on this computer", -2)
    local KEEP = { 1, 3, 7, 14, 30, 90, 365, 0 }
    y = slider(f, y, "Keep the places log for", "How long the Places tab keeps the time you spent in each place, and what you killed and looted there.",
        "placesKeepStep", 1, #KEEP, 1, function(v)
            local days = KEEP[v] or 30
            return days == 0 and "forever" or days == 1 and "today" or days == 365 and "a year" or (days .. " days")
        end, function(v)
            ns.db.settings.placesKeep = KEEP[v] or 30
            ns.prunePlaces()
        end)
    local saved = note(f, "", 24, y)
    refreshers[#refreshers + 1] = function()
        local kills, sessions, places = 0, #(ns.char.history or {}), 0
        for _ in pairs(ns.char.kills or {}) do kills = kills + 1 end
        for _, day in pairs(ns.char.places or {}) do for _ in pairs(day) do places = places + 1 end end
        saved:SetText(("Saved for this character: %d farming records, %d sessions, %d places logged."):format(kills, sessions, places))
    end
    y = y - 26
    button(f, 24, y, "Start a new session", 170, function() ns.resetSession() end)
    y = y - 40
    y = heading(f, "Forget", y)
    button(f, 24, y, "Other players' data", 170, function()
        confirm("FARMFOREVER_FORGET_CROWD", "Forget everything other players shared with you?", function()
            ns.db.crowd = {}
            ns.print("other players' data forgotten.")
        end)
    end)
    button(f, 204, y, "My farming", 130, function()
        confirm("FARMFOREVER_FORGET_MINE", "Forget all of this character's kills and dungeon runs?", function()
            ns.char.kills, ns.char.runs, ns.char.session = {}, {}, nil
            ns.print("this character's farming data forgotten.")
        end)
    end)
    note(f, "Each asks you to confirm first.", 24, y - 30)
    f.tall = -y + 60

    building = nil

    -- Search: type part of a setting's name or of what it does; the settings that match are
    -- listed with their section, and a click goes there.
    local MAX = 12
    results = CreateFrame("Frame", nil, body)
    results:SetPoint("TOPLEFT", 124, -66)
    results:SetSize(480, 620)
    results:Hide()
    results.title = results:CreateFontString(nil, "OVERLAY", ns.skin.font("large"))
    results.title:SetPoint("TOPLEFT", 16, -2)
    results.rows = {}
    local box
    for i = 1, MAX do
        local r = CreateFrame("Button", nil, results)
        r:SetSize(452, 38)
        r:SetPoint("TOPLEFT", 12, -34 - (i - 1) * 40)
        local hl = r:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        r.name = r:CreateFontString(nil, "OVERLAY", ns.skin.font("normal"))
        r.name:SetPoint("TOPLEFT", 6, -4)
        r.name:SetWidth(440)
        r.name:SetJustifyH("LEFT")
        r.name:SetWordWrap(false)
        r.help = r:CreateFontString(nil, "OVERLAY", ns.skin.font("dim"))
        r.help:SetPoint("TOPLEFT", 6, -20)
        r.help:SetWidth(440)
        r.help:SetJustifyH("LEFT")
        r.help:SetWordWrap(false)
        r:SetScript("OnClick", function(self)
            if box then
                box:SetText("")
                box:ClearFocus()
            end
            ns.showSetting(self.entry)
        end)
        r:Hide()
        results.rows[i] = r
    end

    -- showSetting opens a setting's section, scrolls down to the setting and marks it for a
    -- moment, so it's found at a glance.
    local marked = 0
    function ns.showSetting(e)
        if type(e) ~= "table" or not sections[e.section] then return end
        show(e.section)
        local f = sections[e.section]
        local mark = rawget(f, "mark")
        if not mark then
            mark = f:CreateTexture(nil, "BACKGROUND")
            mark:SetColorTexture(1, 0.82, 0, 0.16)
            f.mark = mark
        end
        mark:ClearAllPoints()
        mark:SetPoint("TOPLEFT", 8, e.y + 8)
        mark:SetSize(464, 48)
        mark:Show()
        marked = marked + 1
        local mine = marked
        C_Timer.After(3, function()
            if marked == mine then mark:Hide() end
        end)
        -- Down to it, once the page has its new height.
        local to = math.max(0, 66 - e.y - 60)
        ns.settingsScrolledTo = to
        if ok then
            C_Timer.After(0, function()
                local most = scroll.GetVerticalScrollRange and tonumber(scroll:GetVerticalScrollRange()) or to
                pcall(scroll.SetVerticalScroll, scroll, math.min(to, math.max(0, most)))
            end)
        end
    end

    -- findSettings lists what matches: every word typed has to be in the name, the help or
    -- the section. Names that match come before ones that only match in the help.
    local function findSettings(text)
        local words = {}
        for w in tostring(text or ""):lower():gmatch("%S+") do words[#words + 1] = w end
        local found = {}
        if #words == 0 then return found end
        for i, e in ipairs(index) do
            local name, all = e.label:lower(), (e.label .. " " .. e.help .. " " .. e.section):lower()
            local hit, inName = true, true
            for _, w in ipairs(words) do
                if not all:find(w, 1, true) then hit = false break end
                if not name:find(w, 1, true) then inName = false end
            end
            if hit then found[#found + 1] = { e = e, rank = inName and 0 or 1, i = i } end
        end
        table.sort(found, function(a, b)
            if a.rank ~= b.rank then return a.rank < b.rank end
            return a.i < b.i
        end)
        local list = {}
        for i, f in ipairs(found) do list[i] = f.e end
        return list
    end
    function ns.searchSettings(text)
        local list = findSettings(text)
        if not tostring(text or ""):find("%S") then
            show(ns.db.settings.settingsTab or "Look")
            return list
        end
        for _, f in pairs(sections) do f:Hide() end
        for _, b in ipairs(nav) do ns.skin.active(b, false) end
        results.title:SetText(#list == 0 and "No setting matches" or (#list == 1 and "1 setting" or (#list .. " settings")))
        for i, r in ipairs(results.rows) do
            local e = list[i]
            if e then
                r.section, r.entry = e.section, e
                r.name:SetText("|cffffd100" .. e.section .. "|r  " .. e.label)
                r.help:SetText(e.help)
                r:Show()
            else
                r:Hide()
            end
        end
        results:Show()
        if body ~= panel then body:SetHeight(math.max(300, 110 + math.min(#list, MAX) * 40 + 90)) end
        return list
    end
    box = ns.skin.edit(body)
    box:SetSize(150, 20)
    box:SetPoint("TOPLEFT", 440, -16)
    box:SetAutoFocus(false)
    box:SetMaxLetters(40)
    local hint = box:CreateFontString(nil, "OVERLAY", ns.skin.font("dim"))
    hint:SetPoint("LEFT", 2, 0)
    hint:SetText("Search settings")
    box:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        hint:SetShown(text == "")
        ns.searchSettings(text)
    end)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    panel.searchBox = box

    panel:SetScript("OnShow", function()
        if box:GetText() ~= "" then box:SetText("") end
        show(ns.db.settings.settingsTab or "Look")
        for _, r in ipairs(refreshers) do r() end
    end)

    if Settings and Settings.RegisterCanvasLayoutCategory then
        category = Settings.RegisterCanvasLayoutCategory(panel, "FarmForever")
        Settings.RegisterAddOnCategory(category)
    end
end

-- openSettings shows the settings: in the game's Options when it has room for addons, else
-- in a window of its own.
function ns.openSettings()
    if not panel then build() end
    if category and Settings.OpenToCategory then
        local ok = pcall(Settings.OpenToCategory, category:GetID())
        if ok then return end
    end
    if not standalone then
        local f = ns.skin.window("FarmForeverSettingsWindow", "FarmForever settings (v" .. ns.VERSION .. ")")
        standalone = f
        f:SetSize(640, 640)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "FarmForeverSettingsWindow")
        panel:SetParent(f)
        panel:ClearAllPoints()
        panel:SetPoint("TOPLEFT", 6, -26)
        panel:SetPoint("BOTTOMRIGHT", -6, 6)
    end
    standalone:SetScale(ns.skin.textScale()) -- the text size, as it was when this opened
    standalone:Show()
    panel:Show()
end

-- The page is added to the game's Options as soon as the addon loads.
ns.buildSettings = function() if not panel then build() end end
