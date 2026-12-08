-- Extras: share codes (a copy-and-paste way to swap data, for when the hidden channel doesn't
-- work or for friends on Discord) and the minimap button.

local _, ns = ...
local X = {}
ns.extras = X

X.CODE_HEAD = "FarmForever1"

-- Share codes ---------------------------------------------------------------------------------
-- A code is the same messages the addon sends other players, one after another:
--   FarmForever1:Name-Realm:<message>;<message>;...
-- with "|" written as "^" so chat windows and Discord leave the code alone.

function X.exportCode()
    local lines = ns.share.outgoing(false)
    for i, l in ipairs(lines) do lines[i] = l:gsub("%^", ""):gsub(";", ""):gsub("|", "^") end
    return X.CODE_HEAD .. ":" .. ns.me .. ":" .. table.concat(lines, ";")
end

-- The shared store: a code like the one above, but for sending in to the project (see
-- tools/store.lua), where everyone's is put together and shipped with the addon. It has no
-- character name in it, just a random id made once for this account, and no auction prices.
X.STORE_URL = "https://github.com/hisXLNC/FarmForever/issues/new?template=contribute.yml"
X.STORE_MAX = 60000 -- characters: what the form it's pasted into takes

function X.contributor()
    if not ns.db.contributor then
        local id = ""
        for _ = 1, 12 do id = id .. ("%x"):format(math.random(0, 15)) end
        ns.db.contributor = id
    end
    return ns.db.contributor
end

-- contributeCode returns the code and how many entries are in it.
function X.contributeCode()
    local head = X.CODE_HEAD .. ":c-" .. X.contributor() .. ":"
    local parts, size = {}, #head
    for _, l in ipairs(ns.share.outgoing(false, true)) do
        l = l:gsub("%^", ""):gsub(";", ""):gsub("|", "^")
        if size + #l + 1 > X.STORE_MAX then break end
        parts[#parts + 1], size = l, size + #l + 1
    end
    return head .. table.concat(parts, ";"), #parts
end

-- importCode reads a code someone gave you. Their data is kept apart from what arrived over the
-- channel ("from a code"), and checked the same way. Returns how many messages were taken in,
-- and who it was from.
function X.importCode(code)
    -- Line breaks from pasting go; spaces stay, since mob and dungeon names have them.
    code = (code or ""):gsub("[\r\n\t]+", ""):gsub("^ +", ""):gsub(" +$", "")
    local who, body = code:match("^" .. X.CODE_HEAD .. ":([^:]+):(.*)$")
    if not who then return nil, "that isn't a FarmForever code" end
    if who == ns.me or who == "c-" .. tostring(ns.db.contributor) then return nil, "that's your own code" end
    local sender = who .. " (code)"
    local n = 0
    for part in body:gmatch("[^;]+") do
        if ns.share.decode(sender, (part:gsub("%^", "|"))) then n = n + 1 end
    end
    if n == 0 then return nil, "nothing in that code could be used" end
    ns.crowdChanged = true
    if ns.refreshSoon then ns.refreshSoon() end
    return n, who
end

local codeWin
function ns.showCode(mode)
    if not codeWin then
        local ok, f = pcall(CreateFrame, "Frame", "FarmForeverCode", UIParent, "BasicFrameTemplateWithInset")
        if not ok then f = CreateFrame("Frame", "FarmForeverCode", UIParent) end
        codeWin = f
        f:SetSize(560, 300)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "FarmForeverCode")
        f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        f.hint:SetPoint("TOPLEFT", 14, -30)
        f.hint:SetWidth(530)
        f.hint:SetJustifyH("LEFT")
        local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 12, -78)
        scroll:SetPoint("BOTTOMRIGHT", -32, 44)
        local box = CreateFrame("EditBox", nil, scroll)
        box:SetMultiLine(true)
        box:SetAutoFocus(true)
        box:SetFontObject("ChatFontNormal")
        box:SetWidth(500)
        box:SetScript("OnEscapePressed", function() f:Hide() end)
        scroll:SetScrollChild(box)
        f.box = box
        -- Where a store code goes: an address to copy into a browser.
        local okUrl, url = pcall(CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
        if not okUrl then url = CreateFrame("EditBox", nil, f) end
        url:SetSize(500, 20)
        url:SetPoint("BOTTOMLEFT", 20, 14)
        url:SetAutoFocus(false)
        url:SetFontObject("ChatFontNormal")
        url:SetScript("OnEscapePressed", function() f:Hide() end)
        url:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
        url:SetScript("OnTextChanged", function(self, user) if user then self:SetText(X.STORE_URL) self:HighlightText() end end)
        f.url = url
        f.go = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        f.go:SetSize(140, 24)
        f.go:SetPoint("BOTTOMRIGHT", -14, 12)
        f.go:SetText("Add their data")
        f.go:SetScript("OnClick", function()
            local n, who = X.importCode(box:GetText())
            if n then
                ns.print(("added %d entries from %s's code."):format(n, who))
                f:Hide()
            else
                f.hint:SetText("|cffff5555" .. who .. ".|r Paste the whole code, starting with " .. X.CODE_HEAD .. ".")
            end
        end)
    end
    local f = codeWin
    if f.TitleText then
        f.TitleText:SetText(mode == "import" and "Add a FarmForever code" or mode == "contribute" and "Send your data to the shared store" or "Your FarmForever code")
    end
    f.url:Hide()
    if mode == "contribute" then
        local code, n = X.contributeCode()
        if n == 0 then
            f.hint:SetText("Nothing to send yet: farm or gather for a while first, then come back.")
            f.box:SetText("")
        else
            f.hint:SetText(("Your farming data for the store every copy of the addon ships with (%d entries, without your character's name). 1: click the text, press Ctrl+A then Ctrl+C. 2: open the address at the bottom in a browser (click it, Ctrl+C), paste the code there and send it. It needs a free GitHub account."):format(n))
            f.box:SetText(code)
            f.box:HighlightText()
            f.url:SetText(X.STORE_URL)
            f.url:Show()
        end
        f.go:Hide()
    elseif mode == "import" then
        f.hint:SetText("Paste a code another player gave you (Ctrl+V), then click Add their data.")
        f.box:SetText("")
        f.go:Show()
    else
        local code = X.exportCode()
        f.hint:SetText(("Your farming data as a code (%d characters). Click the text, press Ctrl+A then Ctrl+C, and send it to friends; they add it with /ff import."):format(#code))
        f.box:SetText(code)
        f.box:HighlightText()
        f.go:Hide()
    end
    f:Show()
end

-- Minimap button --------------------------------------------------------------------------------

local button

local function placeButton()
    local angle = math.rad(ns.db.settings.minimapAngle or 200)
    local r = (Minimap:GetWidth() or 140) / 2 + 6
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

function ns.setMinimapButton(on)
    ns.db.settings.minimapButton = on
    if not Minimap then return end
    if on and not button then
        button = CreateFrame("Button", "FarmForeverMinimapButton", Minimap)
        button:SetSize(31, 31)
        button:SetFrameStrata("MEDIUM")
        button:SetFrameLevel(8)
        button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        button:RegisterForDrag("LeftButton")
        local icon = button:CreateTexture(nil, "BACKGROUND")
        icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
        icon:SetSize(20, 20)
        icon:SetPoint("CENTER", 0, 1)
        local border = button:CreateTexture(nil, "OVERLAY")
        border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
        border:SetSize(53, 53)
        border:SetPoint("TOPLEFT")
        button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
        button:SetScript("OnClick", function(_, which)
            if which == "RightButton" then ns.openSettings() else FarmForever_Toggle() end
        end)
        button:SetScript("OnDragStart", function(self)
            self:SetScript("OnUpdate", function()
                local mx, my = Minimap:GetCenter()
                local cx, cy = GetCursorPosition()
                local scale = Minimap:GetEffectiveScale()
                ns.db.settings.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
                placeButton()
            end)
        end)
        button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
        button:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine("FarmForever")
            GameTooltip:AddLine("Click: open. Right-click: settings. Drag: move around the minimap.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    if button then
        placeButton()
        button:SetShown(on)
    end
end
