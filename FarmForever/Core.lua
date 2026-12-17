-- FarmForever: finds where your character makes the most gold per hour.
-- Core: saved data, events, and helpers shared by the other files.

local ADDON, ns = ...

ns.VERSION = "0.4.1-dev"
-- The version in FarmForever.toc, so a copy installed from the source says what it is too.
do
    local meta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local ok, v = pcall(meta or error, ADDON, "Version")
    if ok and type(v) == "string" and v:match("%d") then ns.VERSION = v end
end
ns.PREFIX = "FarmFvr1"           -- addon message prefix (at most 16 characters)
ns.CHANNEL = "FarmForeverNet"    -- hidden channel the addon's users share data over
ns.GRID = 10                     -- each map is split into GRID x GRID farm spots

-- WoW: Forever runs on the Midnight client, which hides some values from addons
-- ("secret values"), mostly in combat. Anything hidden is treated as unknown.
function ns.known(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then
        if ns.note then ns.note("secret") end
        return nil
    end
    return v
end

-- call runs a game function that may be missing or may fail on this client, and returns
-- its results with hidden values turned into nil.
function ns.call(f, ...)
    if type(f) ~= "function" then return end
    local r = { n = 0 }
    local function keep(ok, ...)
        r.ok, r.n = ok, select("#", ...)
        for i = 1, r.n do r[i] = (select(i, ...)) end
    end
    keep(pcall(f, ...))
    if not r.ok then return end
    for i = 1, r.n do r[i] = ns.known(r[i]) end
    return unpack(r, 1, r.n)
end

-- chanceText writes a chance a kill (0.43 is "43%"): whole percents from 1%, and below that
-- enough decimals that a rare drop doesn't show as 0%.
-- profsText lists your professions with their skill, the ones that make money farming first
-- (Skinning, Mining, Herbalism), e.g. "Skinning 141, Mining 43, Cooking 14". nil when none were read.
local FARMING_PROFS = { Skinning = 1, Mining = 2, Herbalism = 3 }
function ns.profsText(s)
    local list = {}
    for name, skill in pairs(s and s.profs or {}) do list[#list + 1] = { name = name, skill = skill } end
    if #list == 0 then return end
    table.sort(list, function(a, b)
        local fa, fb = FARMING_PROFS[a.name] or 9, FARMING_PROFS[b.name] or 9
        if fa ~= fb then return fa < fb end
        return a.name < b.name
    end)
    local parts = {}
    for _, p in ipairs(list) do parts[#parts + 1] = p.name .. " " .. tostring(p.skill) end
    return table.concat(parts, ", ")
end

function ns.chanceText(per)
    local pct = (per or 0) * 100
    if pct >= 1 then return ("%d%%"):format(pct + 0.5) end
    if pct >= 0.095 then return ("%.1f%%"):format(pct) end
    if pct >= 0.01 then return ("%.2f%%"):format(pct) end
    return pct > 0 and "<0.01%" or "0%"
end

function ns.print(text)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffcc33FarmForever|r: " .. text)
end

-- Saved data ---------------------------------------------------------------------------

local function defaults(t, d)
    for k, v in pairs(d) do
        if type(v) == "table" then
            t[k] = defaults(type(t[k]) == "table" and t[k] or {}, v)
        elseif t[k] == nil then
            t[k] = v
        end
    end
    return t
end

-- FarmForeverDB = {
--   mobs  = { [npcID] = { name, min, max, cls, hp = {[level] = maxHP}, at = {[spot] = time} } },
--   crowd = { [player] = { t, class, recs = {[key] = record}, runs = {[key] = run} } },
--   chars = { [name-realm] = { kills = {[key] = record}, runs = {[key] = run}, stats, ... } },
--   settings = { ... },
-- }
-- A record is what one character saw farming one kind of mob at one spot at one level:
--   { npc, plvl, ilvl, map, cx, cy, kills, combat, farm, coin, deaths, items = {[itemID] = count}, t }
function ns.initDB()
    FarmForeverDB = defaults(type(FarmForeverDB) == "table" and FarmForeverDB or {}, {
        schema = 1, mobs = {}, crowd = {}, chars = {},
        settings = { share = true, vendorOnly = false, overhead = ns.calc.OVERHEAD, showUnsafe = false, tab = "spots",
            autoScan = true, overlay = true, overlayLocked = false, overlayScale = 1, overlayAlpha = 0.55,
            overlayOpacity = 1, overlayClickThrough = false, overlayCompact = false, goalGold = 0,
            priceStaleDays = 3, thinWarn = true, bagWarn = true, recap = false, safeOnly = false, zoneOnly = false,
            starredOnly = false, placesRange = "all", theme = "modern",
            ovToday = true, ovSplit = true, ovPace = true, ovSpot = true, ovBetter = true, ovBags = true, ovPriceAge = true, placesKeep = 30, placesKeepStep = 5, elites = false,
            suggest = true, minimapButton = true, minimapAngle = 200, announce = true, overlayDrops = true,
            font = "default", textSize = 1, gatherOthers = false },
    })
    ns.db = FarmForeverDB
    -- The time between kills used to start at 12 seconds, which was too quick. A time you set
    -- yourself is kept.
    if not ns.db.overheadMeasured then
        if ns.db.settings.overhead == 12 then ns.db.settings.overhead = ns.calc.OVERHEAD end
        ns.db.overheadMeasured = true
    end
    local name, realm = ns.call(UnitFullName, "player")
    ns.myName = name or ns.call(UnitName, "player") or "?"
    ns.me = ns.myName .. "-" .. (realm or ns.call(GetNormalizedRealmName) or ns.call(GetRealmName) or "?")
    ns.char = defaults(ns.db.chars[ns.me] or {}, { kills = {}, runs = {}, stats = {}, sharedAt = 0 })
    ns.db.chars[ns.me] = ns.char
    -- Your own messages that came back to you aren't another player's.
    for sender in pairs(ns.db.crowd) do
        if ns.isMe(sender) then ns.db.crowd[sender] = nil end
    end
    ns.forgetOldCrowd()
end

-- isMe says whether a message's sender is you. The game can write your name "Name-Realm",
-- "Name Realm" (as WoW: Forever does) or just "Name", so only the letters are compared.
local function squash(s) return (tostring(s or ""):lower():gsub("[%s%-'%.]", "")) end
function ns.isMe(sender)
    local s = squash(sender)
    return s ~= "" and (s == squash(ns.me) or s == squash(ns.myName))
end

-- Data from other players is kept for 45 days (180 for what came with the addon's shared
-- store), and from at most 2000 players.
function ns.forgetOldCrowd(now)
    now = now or time()
    local list = {}
    for sender, c in pairs(ns.db.crowd) do
        if type(c) ~= "table" or (c.t or 0) < now - (c.store and 180 or 45) * 86400 then
            ns.db.crowd[sender] = nil
        else
            list[#list + 1] = { sender, c.t or 0 }
        end
    end
    if #list > 2000 then
        table.sort(list, function(a, b) return a[2] > b[2] end)
        for i = 2001, #list do ns.db.crowd[list[i][1]] = nil end
    end
end

-- Places ---------------------------------------------------------------------------------

function ns.spotKey(map, cx, cy) return map .. ":" .. cx .. ":" .. cy end

function ns.recKey(npc, plvl, map, cx, cy) return npc .. ":" .. plvl .. ":" .. ns.spotKey(map, cx, cy) end

-- whereAmI says which map and which part of it the player is in (nil inside dungeons).
function ns.whereAmI()
    local map = C_Map and ns.call(C_Map.GetBestMapForUnit, "player")
    local pos = map and ns.call(C_Map.GetPlayerMapPosition, map, "player")
    if not pos then
        if not ns.call(IsInInstance) then ns.note("noPosition") end -- dungeons have no map position
        return
    end
    local x, y = ns.call(pos.GetXY, pos)
    if not x or not y or (x == 0 and y == 0) then return end
    local g = ns.GRID
    return map, math.min(g - 1, math.floor(x * g)), math.min(g - 1, math.floor(y * g))
end

function ns.mapName(map)
    local info = C_Map and ns.call(C_Map.GetMapInfo, map)
    return info and info.name or ("Map " .. map)
end

-- dataMap turns a map in the game database into the game's map ID. Zones WoW: Forever added
-- aren't in any database with their map IDs, so they're named instead, and found by name in
-- the game's own map list (looked through once, the first time one is needed). nil when this
-- client has no zone of that name.
ns.MAP_SCAN = 6000
local mapByName
function ns.dataMap(map)
    if type(map) ~= "string" then return map end
    if not mapByName then
        mapByName = {}
        local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
        for id = 1, ns.MAP_SCAN do
            local info = C_Map and ns.call(C_Map.GetMapInfo, id)
            local name = info and info.name
            -- A zone wins over a city, a dungeon or a floor with the same name.
            if name and (not mapByName[name] or (info.mapType == zone and mapByName[name].type ~= zone)) then
                mapByName[name] = { id = id, type = info.mapType }
            end
        end
    end
    local m = mapByName[map]
    return m and m.id
end

-- npcOf reads the creature ID out of a unit's GUID ("Creature-0-1-2-3-NPCID-spawn").
function ns.npcOf(guid)
    guid = ns.known(guid)
    if type(guid) ~= "string" then return end
    local kind, _, _, _, _, npc = strsplit("-", guid)
    if kind ~= "Creature" then return end
    return tonumber(npc)
end

-- Events ---------------------------------------------------------------------------------

local handlers = {}
local frame = CreateFrame("Frame")
ns.frame = frame

function ns.on(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        pcall(frame.RegisterEvent, frame, event) -- an event this client doesn't have is skipped
    end
    table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
    for _, fn in ipairs(handlers[event]) do
        local ok, err = pcall(fn, ...)
        if not ok then geterrorhandler()(err) end  -- report it, but keep the other handlers going
    end
end)

-- Skin: how the window, the settings and the overlay are drawn. "modern" is flat and dark,
-- drawn from plain textures; "classic" uses the game's own frames, buttons and fonts. It's
-- picked in Settings, and read when a window is first built, so changing it reloads the UI.
local SK = {}
ns.skin = SK

function SK.modern() return not (ns.db and ns.db.settings.theme == "classic") end

-- Each kind of text: the game font it is in classic, and its size and colour in modern.
local FONTS = {
    normal = { "GameFontHighlight", 12.5, 0.92, 0.92, 0.9 }, small = { "GameFontHighlightSmall", 11.5, 0.92, 0.92, 0.9 },
    dim = { "GameFontDisableSmall", 11.5, 0.6, 0.6, 0.62 }, disable = { "GameFontDisable", 12.5, 0.6, 0.6, 0.62 },
    gold = { "GameFontNormal", 12.5, 1, 0.82, 0 }, goldSmall = { "GameFontNormalSmall", 11.5, 0.72, 0.72, 0.74 },
    large = { "GameFontNormalLarge", 16, 1, 0.82, 0 }, huge = { "GameFontNormalHuge", 19, 1, 1, 1 },
}
-- The typefaces to pick from in Settings. "default" is the game's own, in both looks: Arial
-- Narrow, the modern window's first default, read as squashed together, so it's now a choice.
local NARROW = "Fonts\\ARIALN.TTF"
local FACES = {
    { "default", "Default" }, { "game", "The game's own" }, { "narrow", "Arial Narrow", NARROW },
    { "friz", "Friz Quadrata", "Fonts\\FRIZQT__.TTF" }, { "morpheus", "Morpheus", "Fonts\\MORPHEUS.TTF" },
    { "skurri", "Skurri", "Fonts\\SKURRI.TTF" },
}

-- media is the font library other addons share, when one of them brought it along.
local function media()
    local ok, lib = pcall(function() return LibStub and LibStub("LibSharedMedia-3.0", true) end)
    return ok and type(lib) == "table" and lib or nil
end

-- faces lists the typefaces there are: the game's, and any the shared font library has.
function SK.faces()
    local list = {}
    for _, f in ipairs(FACES) do list[#list + 1] = { key = f[1], name = f[2] } end
    local lib = media()
    if lib and lib.List then
        local ok, names = pcall(lib.List, lib, "font")
        for _, name in ipairs(ok and type(names) == "table" and names or {}) do
            list[#list + 1] = { key = "lsm:" .. name, name = name }
        end
    end
    return list
end

-- face is the font file text is drawn in; nil leaves the game's font for it as it is.
function SK.face(overlay)
    local key = ns.db and ns.db.settings.font or "default"
    if key == "default" then
        if not SK.modern() then return nil end
        key = "game"
    end
    for _, f in ipairs(FACES) do
        if f[1] == key and f[3] then return f[3] end
    end
    local name = tostring(key):match("^lsm:(.+)$")
    local lib = name and media()
    if lib and lib.Fetch then
        local ok, file = pcall(lib.Fetch, lib, "font", name, true)
        if ok and type(file) == "string" then return file end
    end
    return GameFontHighlight and (GameFontHighlight:GetFont()) or nil
end

-- paint sets one of FarmForever's fonts up: the game's font for that kind of text, in the
-- typeface that's picked, and in the modern look at its own size and colour.
local made, fonts = {}, {}
local function paint(name, d, overlay)
    local f, from = _G[name], _G[d[1]]
    f:CopyFontObject(from)
    local file, size, flags = from:GetFont()
    local face = SK.face(overlay)
    if SK.modern() then
        -- The modern sizes were drawn for Arial Narrow; other faces run wider, so a point smaller.
        size, flags = d[2], ""
        if face and face:upper() ~= NARROW:upper() then size = size - 1 end
    end
    if face then
        f:SetFont(face, size, flags or "")
        if not f:GetFont() then -- a client without that font file
            f:CopyFontObject(from)
            if SK.modern() and file then f:SetFont(file, size, "") end
        end
    end
    if SK.modern() then
        f:SetTextColor(d[3], d[4], d[5])
        f:SetShadowOffset(1, -1)
        f:SetShadowColor(0, 0, 0, 0.9)
    end
end

-- font gives the font for a kind of text; overlay says it's for the overlay, whose default
-- typeface is the game's own.
function SK.font(kind, overlay)
    local d = FONTS[kind] or FONTS.normal
    if not CreateFont or not _G[d[1]] then return d[1] end
    local name = "FarmForeverFont_" .. kind .. (overlay and "Overlay" or "")
    if made[name] == nil then
        made[name] = pcall(function()
            CreateFont(name)
            paint(name, d, overlay)
        end) and _G[name] ~= nil
        if made[name] then fonts[#fonts + 1] = { name, d, overlay } end
    end
    return made[name] and name or d[1]
end

-- fontsChanged draws everything again in the typeface that's now picked: text follows its font.
function SK.fontsChanged()
    for _, m in ipairs(fonts) do pcall(paint, m[1], m[2], m[3]) end
end

-- textScale is how big FarmForever's text is drawn (1 is as designed). The window and the
-- overlay are scaled by it whole, so what's in them still fits.
function SK.textScale()
    local v = ns.db and tonumber(ns.db.settings.textSize) or 1
    return math.max(0.7, math.min(1.5, v))
end

-- setFont picks the typeface, there and then.
function ns.setFont(key)
    ns.db.settings.font = key
    SK.fontsChanged()
    if ns.overlayUpdate then ns.overlayUpdate() end
    if ns.refreshSoon then ns.refreshSoon() end
end

-- setTextSize picks how big the text is.
function ns.setTextSize(v)
    ns.db.settings.textSize = v
    if ns.overlayLook then ns.overlayLook() end
    if ns.windowLook then ns.windowLook() end
end

-- border draws a one-pixel edge around a frame.
function SK.border(f, r, g, b, a)
    for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
        local t = f:CreateTexture(nil, "BORDER")
        t:SetColorTexture(r or 1, g or 1, b or 1, a or 0.14)
        t:SetPoint(e[1])
        t:SetPoint(e[2])
        if e[3] then t:SetHeight(1) else t:SetWidth(1) end
    end
end

-- window makes a top-level window with a title and a way to close it.
function SK.window(name, title)
    local f
    if SK.modern() then
        f = CreateFrame("Frame", name, UIParent)
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.055, 0.06, 0.075, 0.97)
        SK.border(f)
        local bar = f:CreateTexture(nil, "BORDER")
        bar:SetPoint("TOPLEFT", 1, -1)
        bar:SetPoint("TOPRIGHT", -1, -1)
        bar:SetHeight(25)
        bar:SetColorTexture(1, 1, 1, 0.05)
        local t = f:CreateFontString(nil, "OVERLAY", SK.font("gold"))
        t:SetPoint("TOPLEFT", 12, -7)
        t:SetText(title)
        f.titleText = t
        local x = SK.button(f)
        x:SetSize(24, 20)
        x:SetPoint("TOPRIGHT", -4, -4)
        x:SetText("x")
        x:SetScript("OnClick", function() f:Hide() end)
        return f
    end
    local ok
    ok, f = pcall(CreateFrame, "Frame", name, UIParent, "BasicFrameTemplateWithInset")
    if not ok then f = CreateFrame("Frame", name, UIParent, "BackdropTemplate") end
    if f.TitleText then
        f.TitleText:SetText(title)
    else
        local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        t:SetPoint("TOP", 0, -12)
        t:SetText(title)
        f.titleText = t
        if f.SetBackdrop then
            f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true, tileSize = 32, edgeSize = 32, insets = { left = 8, right = 8, top = 8, bottom = 8 } })
        end
    end
    return f
end

-- button: flat with a gold underline when it's the active one (a tab), or the game's own.
function SK.button(parent)
    if not SK.modern() then return CreateFrame("Button", nil, parent, "UIPanelButtonTemplate") end
    local b = CreateFrame("Button", nil, parent)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.bg:SetColorTexture(1, 1, 1, 0.07)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.1)
    b.line = b:CreateTexture(nil, "ARTWORK")
    b.line:SetPoint("BOTTOMLEFT")
    b.line:SetPoint("BOTTOMRIGHT")
    b.line:SetHeight(2)
    b.line:SetColorTexture(1, 0.82, 0, 1)
    b.line:Hide()
    local fs = b:CreateFontString(nil, "OVERLAY", SK.font("small"))
    fs:SetPoint("CENTER")
    b:SetFontString(fs)
    return b
end

-- active marks a button as the one that's chosen.
function SK.active(b, on)
    if rawget(b, "line") then
        b.line:SetShown(on and true or false)
        b.bg:SetColorTexture(1, 1, 1, on and 0.15 or 0.07)
    elseif on then
        b:LockHighlight()
    else
        b:UnlockHighlight()
    end
end

function SK.check(parent)
    if not SK.modern() then return CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate") end
    local c = CreateFrame("CheckButton", nil, parent)
    local box = c:CreateTexture(nil, "BACKGROUND")
    box:SetPoint("CENTER")
    box:SetSize(14, 14)
    box:SetColorTexture(1, 1, 1, 0.12)
    local hl = c:CreateTexture(nil, "HIGHLIGHT")
    hl:SetPoint("CENTER")
    hl:SetSize(14, 14)
    hl:SetColorTexture(1, 1, 1, 0.12)
    local tick = c:CreateTexture(nil, "ARTWORK")
    tick:SetPoint("CENTER")
    tick:SetSize(8, 8)
    tick:SetColorTexture(1, 0.82, 0, 1)
    c:SetCheckedTexture(tick)
    return c
end

function SK.edit(parent)
    if not SK.modern() then return CreateFrame("EditBox", nil, parent, "InputBoxTemplate") end
    local e = CreateFrame("EditBox", nil, parent)
    local bg = e:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("TOPLEFT", -5, 2)
    bg:SetPoint("BOTTOMRIGHT", 3, -2)
    bg:SetColorTexture(1, 1, 1, 0.09)
    e:SetFontObject(SK.font("small"))
    return e
end

ns.on("ADDON_LOADED", function(name)
    if name == ADDON then
        ns.initDB()
        if ns.loaded then ns.loaded() end
    end
end)
