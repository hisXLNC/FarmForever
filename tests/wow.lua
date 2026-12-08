-- A small stand-in for the game, enough to load FarmForever and play scenes through it.

local W = {}

W.clock = 1000          -- GetTime()
W.epoch = 1800000000    -- time()
W.sent = {}             -- addon messages sent
W.printed = {}
W.unit = {}             -- [unit] = { guid, level, name, cls, hp, canAttack, ... }
W.loot = {}             -- open loot window: list of { kind = 1|2, link, sources = {guid, qty, ...} }
W.money = 0
W.where = { map = 1429, x = 0.42, y = 0.61 }
W.instance = nil        -- { name, iid }
W.combat = false
W.secret = {}           -- values the game would hide
W.items = {}            -- [id] = { name, quality, sell }
W.replicate = {}        -- auction house list: { id, count, buyout }
W.groupSize = 0

local timers = {}

function issecretvalue(v) return W.secret[v] == true end

function GetTime() return W.clock end
function time() return W.epoch end
function date(f, t) return os.date(f, t) end
function strsplit(sep, s)
    local out, start = {}, 1
    while true do
        local i = s:find(sep, start, true)
        if not i then out[#out + 1] = s:sub(start) break end
        out[#out + 1] = s:sub(start, i - 1)
        start = i + 1
    end
    return unpack(out)
end
W.cursor = 0
function GetCursorPosition() return W.cursor, 0 end
function tinsert(t, v) table.insert(t, v) end
function geterrorhandler() return function(e) error(e, 0) end end

-- Frames: anything not modelled is a no-op.
local frames = {}
local function stub()
    local o = { scripts = {}, shown = false, events = {} }
    return setmetatable(o, { __index = function(_, k)
        if k == "TitleText" then return nil end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return stub() end end
        if k == "Show" then return function(s)
            s.shown = true
            if s.scripts.OnShow then s.scripts.OnShow(s) end
        end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, name, fn) s.scripts[name] = fn end end
        if k == "SetText" then return function(s, t) s.text = t end end
        if k == "SetSize" then return function(s, w, h) s.w, s.h = w, h end end
        if k == "SetWidth" then return function(s, w) s.w = w end end
        if k == "SetHeight" then return function(s, h) s.h = h end end
        if k == "GetWidth" then return function(s) return rawget(s, "w") or 0 end end
        if k == "GetHeight" then return function(s) return rawget(s, "h") or 0 end end
        if k == "GetFrameLevel" then return function() return 1 end end
        if k == "GetEffectiveScale" then return function() return 1 end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetChecked" then return function(s, v) s.checked = v end end
        if k == "GetChecked" then return function(s) return s.checked end end
        if k == "EnableMouse" then return function(s, v) s.mouse = v and true or false end end
        if k == "IsMouseEnabled" then return function(s) return s.mouse ~= false end end
        if k == "SetAlpha" then return function(s, v) s.alpha = v end end
        if k == "GetAlpha" then return function(s) return rawget(s, "alpha") or 1 end end
        if k == "RegisterEvent" then return function(s, e)
            if e:find("^UNKNOWN") then error("Attempt to register unknown event") end
            s.events[e] = true
        end end
        return function() end
    end })
end
function CreateFrame(kind, name)
    local f = stub()
    f.shown = true -- as in the game: a new frame is shown until it's hidden
    frames[#frames + 1] = f
    if name then _G[name] = f end
    return f
end
UIParent, UISpecialFrames = stub(), {}
Minimap = stub()
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) table.insert(W.printed, m) end }
GameTooltip = stub()
GameTooltip.lines = {}
GameTooltip.AddLine = function(_, t) table.insert(GameTooltip.lines, t) end
GameTooltip.AddDoubleLine = function(_, a, b) table.insert(GameTooltip.lines, a .. " | " .. b) end
SlashCmdList = {}
W.alt = false
function IsAltKeyDown() return W.alt end

function W.fire(event, ...)
    for _, f in ipairs(frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

-- Timers
C_Timer = {
    After = function(d, fn) timers[#timers + 1] = { due = W.clock + d, fn = fn } end,
    NewTicker = function(d, fn)
        local t = { due = W.clock + d, fn = fn, every = math.max(d, 0.01) }
        t.Cancel = function() t.cancelled = true end
        timers[#timers + 1] = t
        return t
    end,
}
function W.advance(seconds)
    local stop = W.clock + seconds
    while true do
        local next
        for _, t in ipairs(timers) do
            if not t.cancelled and t.due <= stop and (not next or t.due < next.due) then next = t end
        end
        if not next then break end
        W.clock = math.max(W.clock, next.due)
        if next.every then next.due = W.clock + next.every else next.cancelled = true end
        next.fn()
    end
    W.clock = stop
    W.epoch = W.epoch + seconds
end

-- Units and the player
function UnitFullName(u) if u == "player" then return "Farmer", "TestRealm" end end
function UnitName(u) return W.unit[u] and W.unit[u].name or (u == "player" and "Farmer") end
function GetNormalizedRealmName() return "TestRealm" end
function GetRealmName() return "Test Realm" end
function UnitFactionGroup() return "Horde" end
function UnitGUID(u) return W.unit[u] and W.unit[u].guid end
function UnitExists(u) return W.unit[u] ~= nil end
function UnitLevel(u) return u == "player" and W.level or (W.unit[u] and W.unit[u].level) end
function UnitClass() return "Warrior", W.class end
function UnitClassification(u) return W.unit[u] and W.unit[u].cls or "normal" end
function UnitHealthMax(u) return u == "player" and W.hp or (W.unit[u] and W.unit[u].hp) end
function UnitCanAttack(_, u) return W.unit[u] ~= nil end
function UnitPlayerControlled() return false end
function UnitDamage() return W.mhMin, W.mhMax, 0, 0 end
function UnitAttackSpeed() return W.mhSpeed end
function UnitRangedDamage() return 0, 0, 0 end
function GetCritChance() return W.crit end
function GetRangedCritChance() return 0 end
function GetSpellBonusDamage() return 0 end
function GetSpellCritChance() return 0 end
function UnitArmor() return W.armor, W.armor end
function GetAverageItemLevel() return W.ilvl, W.ilvl end
function GetSpecialization() return 1 end
function GetSpecializationInfo() return 71, "Arms" end
function InCombatLockdown() return W.combat end
function GetMoney() return W.money end
W.zone, W.subzone, W.afk = "Stranglethorn Vale", "Venture Co. Base Camp", false
function GetRealZoneText() return W.zone end
function GetSubZoneText() return W.subzone end
function UnitIsAFK() return W.afk end
function IsInGuild() return false end
function GetNumGroupMembers() return W.groupSize end

function IsInInstance()
    if W.instance then return true, "party" end
    return false, "none"
end
function GetInstanceInfo()
    if W.instance then return W.instance.name, "party", 1, "Normal", 5, 0, false, W.instance.iid end
    return "Kalimdor", "none", 0, "", 0, 0, false, 1
end

C_Map = {
    GetBestMapForUnit = function() return (not W.instance) and W.where.map or nil end,
    GetPlayerMapPosition = function()
        if W.instance then return nil end
        return { GetXY = function() return W.where.x, W.where.y end }
    end,
    GetMapInfo = function(m) return { name = "Zone" .. m } end,
}

-- Loot
function GetNumLootItems() return #W.loot end
function GetLootSlotType(i) return W.loot[i].kind end
function GetLootSlotLink(i) return W.loot[i].link end
function GetLootSourceInfo(i) return unpack(W.loot[i].sources) end

-- Items
C_Item = {
    GetItemInfo = function(id)
        local it = W.items[id]
        if it then return it.name, nil, it.quality, 1, 1, "", "", 1, "", 0, it.sell, it.class or 7, 0, it.bind or 0 end
    end,
    RequestLoadItemDataByID = function(id) W.itemAsks = (W.itemAsks or 0) + 1 end,
    IsItemDataCachedByID = function(id) return not (W.uncached and W.uncached[id]) end,
    DoesItemExistByID = function(id) return not (W.missing and W.missing[id]) end,
}

-- Addon messages and channels
C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, text, kind, target)
        assert(#text <= 255, "message too long: " .. #text)
        table.insert(W.sent, { prefix = prefix, text = text, kind = kind, target = target })
    end,
}
function GetChannelName(name) return W.joined == name and 5 or 0 end
function JoinTemporaryChannel(name) W.joined = name end
function LeaveChannelByName() W.joined = nil end

-- Auction house
C_AuctionHouse = {
    ReplicateItems = function() W.replicateAsked = (W.replicateAsked or 0) + 1 end,
    GetNumReplicateItems = function() return #W.replicate end,
    GetReplicateItemInfo = function(i)
        local e = W.replicate[i + 1]
        return "x", 0, e.count, 1, true, 1, 0, 0, 0, e.buyout, 0, false, nil, e.owner, nil, 0, e.id, true
    end,
}

-- A character: level 30 warrior in level-appropriate gear.
function W.warrior()
    W.level, W.class, W.hp, W.armor, W.ilvl = 30, "WARRIOR", 1500, 1400, 28
    W.mhMin, W.mhMax, W.mhSpeed, W.crit = 60, 95, 3.2, 8
end

-- load runs the addon's files the way the game does, all sharing one namespace.
function W.load(dir)
    local ns = {}
    local toc = io.open(dir .. "/FarmForever.toc"):read("*a")
    for file in toc:gmatch("\n([%w_]+%.lua)") do
        local chunk = assert(loadfile(dir .. "/" .. file))
        chunk("FarmForever", ns)
    end
    W.fire("ADDON_LOADED", "FarmForever")
    return ns
end

return W
