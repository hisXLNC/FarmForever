-- Settings: FarmForever's page in the game's Options (Esc > Options > AddOns > FarmForever),
-- also opened with /ff settings, the cog in the window, or right-clicking the overlay.

local _, ns = ...

local panel, category, standalone
local refreshers = {}

local function heading(parent, text, y)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    fs:SetPoint("TOPLEFT", 16, y)
    fs:SetText(text)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 0.82, 0, 0.25)
    line:SetSize(560, 1)
    line:SetPoint("TOPLEFT", 16, y - 22)
    return y - 32
end

local function note(parent, text, x, y, width)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", x, y)
    fs:SetWidth(width or 520)
    fs:SetJustifyH("LEFT")
    fs:SetTextColor(0.75, 0.75, 0.75)
    fs:SetText(text)
    return fs
end

local function checkbox(parent, y, label, help, key, onChange)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(26, 26)
    cb:SetPoint("TOPLEFT", 20, y)
    local text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("LEFT", cb, "RIGHT", 4, 1)
    text:SetText(label)
    note(parent, help, 52, y - 22)
    cb:SetScript("OnClick", function(self)
        local on = self:GetChecked() and true or false
        if onChange then onChange(on) else ns.db.settings[key] = on end
    end)
    refreshers[#refreshers + 1] = function() cb:SetChecked(ns.db.settings[key]) end
    return y - 50
end

local function slider(parent, y, label, help, key, min, max, step, show, onChange)
    local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("TOPLEFT", 24, y)
    local s = CreateFrame("Slider", nil, parent, "BackdropTemplate")
    s:SetOrientation("HORIZONTAL")
    s:SetSize(220, 16)
    s:SetPoint("TOPLEFT", 300, y + 1)
    s:SetMinMaxValues(min, max)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    if s.SetBackdrop then
        s:SetBackdrop({ bgFile = "Interface\\Buttons\\UI-SliderBar-Background", edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
            tile = true, tileSize = 8, edgeSize = 8, insets = { left = 3, right = 3, top = 6, bottom = 6 } })
    end
    local value = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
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
    refreshers[#refreshers + 1] = function()
        s:SetValue(ns.db.settings[key])
        paint(ns.db.settings[key])
    end
    return y - 50
end

local function button(parent, x, y, label, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 170, 24)
    b:SetPoint("TOPLEFT", x, y)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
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

    local title = body:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 16, -12)
    title:SetText("FarmForever |cffaaaaaav" .. ns.VERSION .. "|r")
    panel.titleText = title
    note(body, "Finds where you make the most gold an hour, for your level, gear and spec. Version " .. ns.VERSION .. ".", 16, -42)

    local y = heading(body, "On screen", -72)
    y = checkbox(body, y, "Show the overlay", "A small panel with this session's gold per hour, your kill speed, and a better spot when there is one.",
        "overlay", function(on) ns.setOverlay(on) end)
    y = checkbox(body, y, "Lock the overlay in place", "Stops it moving when you drag it.", "overlayLocked",
        function(on) ns.db.settings.overlayLocked = on ns.overlayLook() end)
    y = checkbox(body, y, "Click through the overlay", "The mouse goes to the game behind it, so it never gets in the way. Hold Alt to click, drag or right-click it.",
        "overlayClickThrough", function(on) ns.setOverlayClickThrough(on) end)
    y = checkbox(body, y, "Show what drops here on the overlay", "The mats you've looted where you're farming and what the spot is known to drop, with what each sells for.",
        "overlayDrops", function(on) ns.db.settings.overlayDrops = on if ns.overlayRefresh then ns.overlayRefresh() end end)
    y = slider(body, y, "Overlay size", "How big the overlay is.", "overlayScale", 0.6, 1.6, 0.05,
        function(v) return math.floor(v * 100 + 0.5) .. "%" end, function() ns.overlayLook() end)
    y = slider(body, y, "Overlay opacity", "How see-through the whole overlay is, text and all.", "overlayOpacity", 0.2, 1, 0.05,
        function(v) return math.floor(v * 100 + 0.5) .. "%" end, function() ns.overlayLook() end)
    y = slider(body, y, "Overlay background", "How dark the panel behind the overlay's text is.", "overlayAlpha", 0, 1, 0.05,
        function(v) return math.floor(v * 100 + 0.5) .. "%" end, function() ns.overlayLook() end)
    button(body, 40, y + 6, "Put the overlay back", 170, function() ns.resetOverlayPosition() end)
    y = y - 30
    y = checkbox(body, y, "Suggest better spots in chat", "When you level up or change gear, say so if somewhere you can farm now pays clearly better.",
        "suggest")
    y = checkbox(body, y, "Tell me about new spots players find", "When other players turn up a spot you can farm that beats your best, say so in chat (at most once an hour).",
        "announce")
    y = checkbox(body, y, "Show the minimap button", "Click it to open FarmForever, right-click for these settings, drag it around the minimap.",
        "minimapButton", function(on) ns.setMinimapButton(on) end)

    y = heading(body, "Prices", y - 6)
    y = checkbox(body, y, "Read the auction house when I open it", "Takes about a minute in the background. If another addon already read it, FarmForever uses that.",
        "autoScan")
    y = checkbox(body, y, "Count vendor prices only", "For when you sell everything to vendors rather than on the auction house.",
        "vendorOnly", function(on) ns.db.settings.vendorOnly = on ns.prices.forget() end)
    y = checkbox(body, y, "Include elite mobs", "Off: spots with elite mobs are never suggested. On: elites are judged like any mob, by whether your level, damage and health can handle them, and stay 'risky' until you're 3 levels above them.",
        "elites", function(on) ns.setElites(on) end)
    y = slider(body, y, "Time per kill for looting and walking", "Added to every kill when working out what you should make. Raise it for spread-out mobs.",
        "overhead", 0, 60, 1, function(v) return v .. " s" end)

    y = heading(body, "Sharing", y - 6)
    y = checkbox(body, y, "Share farming data with other players", "Swaps what mobs drop, how fast players like you kill them, dungeon runs and auction prices with other FarmForever players. Never names, bags or gold.",
        "share", function(on) ns.share.setSharing(on) end)
    local stats = note(body, "", 40, y + 4)
    refreshers[#refreshers + 1] = function()
        local all, recent = ns.share.players()
        stats:SetText(("Data from %d players so far, %d of them in the last day."):format(all, recent))
    end
    y = y - 24
    button(body, 24, y, "Copy my data as a code", 190, function() ns.showCode("export") end)
    button(body, 224, y, "Add someone's code", 170, function() ns.showCode("import") end)
    note(body, "For when the hidden channel doesn't work, or to swap data with friends on Discord.", 24, y - 28)
    y = y - 56

    y = heading(body, "Your data", y - 6)
    local KEEP = { 1, 3, 7, 14, 30, 90, 365, 0 }
    y = slider(body, y, "Keep the places log for", "How long the Places tab keeps the time you spent in each place, and what you killed and looted there.",
        "placesKeepStep", 1, #KEEP, 1, function(v)
            local days = KEEP[v] or 30
            return days == 0 and "forever" or days == 1 and "today" or days == 365 and "a year" or (days .. " days")
        end, function(v)
            ns.db.settings.placesKeep = KEEP[v] or 30
            ns.prunePlaces()
        end)
    y = y - 6
    button(body, 24, y, "Start a new session", 170, function() ns.resetSession() end)
    button(body, 204, y, "Forget other players' data", 190, function()
        confirm("FARMFOREVER_FORGET_CROWD", "Forget everything other players shared with you?", function()
            ns.db.crowd = {}
            ns.print("other players' data forgotten.")
        end)
    end)
    button(body, 404, y, "Forget my farming", 160, function()
        confirm("FARMFOREVER_FORGET_MINE", "Forget all of this character's kills and dungeon runs?", function()
            ns.char.kills, ns.char.runs, ns.char.session = {}, {}, nil
            ns.print("this character's farming data forgotten.")
        end)
    end)
    -- The page scrolls as far as its last row.
    if body ~= panel then body:SetHeight(-y + 60) end

    panel:SetScript("OnShow", function()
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
        local ok, f = pcall(CreateFrame, "Frame", "FarmForeverSettingsWindow", UIParent, "BasicFrameTemplateWithInset")
        if not ok then f = CreateFrame("Frame", "FarmForeverSettingsWindow", UIParent) end
        standalone = f
        f:SetSize(640, 560)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "FarmForeverSettingsWindow")
        if f.TitleText then f.TitleText:SetText("FarmForever settings (v" .. ns.VERSION .. ")") end
        panel:SetParent(f)
        panel:ClearAllPoints()
        panel:SetPoint("TOPLEFT", 6, -26)
        panel:SetPoint("BOTTOMRIGHT", -6, 6)
    end
    standalone:Show()
    panel:Show()
end

-- The page is added to the game's Options as soon as the addon loads.
ns.buildSettings = function() if not panel then build() end end
