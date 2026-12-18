-- Prices: what an item is worth to you, in copper.
--
-- FarmForever reads the auction house itself: when you open it, it asks the game for the list
-- of every auction (the game allows that about once every 15 minutes). If another addon such
-- as TradeSkillMaster or Auctionator asks first, the game hands the same list to every addon,
-- so FarmForever reads that one instead of asking again. Searches you or other addons make
-- at the auction house update prices too. Other players of the addon on your realm and
-- faction share the prices of things mobs drop, so prices stay current between your visits.
--
-- The newest price wins: your own scan, prices shared by other players, or another addon's
-- prices when one is loaded: TradeSkillMaster, Auctionator, NaowhForever, Mastercraft,
-- CheapUpgrades or OneForAll. Other addons' prices are read as they are, never kept or shared.
-- Nothing counts for less than a vendor pays for it.

local _, ns = ...
local P = {}
ns.prices = P

local cache, cachedAt = {}, 0
local waiting = {}

-- Item details (name, vendor price) the game hasn't loaded yet are asked for a few at a time,
-- and never while a quest or gossip window is open: other addons (Polestar picking a quest
-- reward) need the game's answers for that window's items quickly, and a queue of thousands
-- of FarmForever's would hold theirs up. An item is asked about once a session.
local ASK_EVERY, ASK_AT_ONCE, ASK_AFTER_WINDOW = 0.5, 10, 2
local askQueue, askNext, askLast = {}, 1, 0 -- the queue runs from askNext to askLast
local npcWindowAt, quietUntil = nil, 0 -- when a quest or gossip window opened; when the pause ends
local WINDOW_MAX = 60 -- a window the game never said closed stops pausing after this

local function isCached(id)
    if not (C_Item and C_Item.IsItemDataCachedByID) then return true end -- can't tell: just read it
    return ns.call(C_Item.IsItemDataCachedByID, id) and true or false
end

local function askLater(id)
    if waiting[id] then return end
    waiting[id] = true
    askLast = askLast + 1
    askQueue[askLast] = id
end

-- askSome sends the next few requests, unless a quest or gossip window is open (or just closed).
function P.askSome()
    local now = GetTime()
    if (npcWindowAt and now - npcWindowAt < WINDOW_MAX) or now < quietUntil then return end
    local sent = 0
    while sent < ASK_AT_ONCE and askNext <= askLast do
        local id = askQueue[askNext]
        askQueue[askNext] = nil
        askNext = askNext + 1
        local exists = not (C_Item and C_Item.DoesItemExistByID) or ns.call(C_Item.DoesItemExistByID, id)
        if exists ~= false and C_Item and C_Item.RequestLoadItemDataByID then
            ns.call(C_Item.RequestLoadItemDataByID, id)
            sent = sent + 1
        end
    end
    if askNext > askLast then askQueue, askNext, askLast = {}, 1, 0 end
end
C_Timer.NewTicker(ASK_EVERY, P.askSome)

function P.askQueued() return askLast - askNext + 1 end

for _, event in ipairs({ "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "QUEST_GREETING", "GOSSIP_SHOW" }) do
    ns.on(event, function() npcWindowAt = GetTime() end)
end
for _, event in ipairs({ "QUEST_FINISHED", "GOSSIP_CLOSED" }) do
    ns.on(event, function()
        npcWindowAt, quietUntil = nil, GetTime() + ASK_AFTER_WINDOW
    end)
end
local DAY = 86400

function P.realm()
    local realm = ns.call(GetNormalizedRealmName) or ns.call(GetRealmName) or "?"
    return realm .. "-" .. (ns.call(UnitFactionGroup, "player") or "?")
end

-- book is this realm and faction's price list:
--   own = { [itemID] = { p, t } }            your own scans
--   shared = { [itemID] = { [player] = { p, t } } }   other players' scans (5 newest kept)
--   scanned, items                           when you last scanned, and how many items it priced
--   hist = { [itemID] = { {d, p, n}, ... } }  a price and how many were for sale, per day, for the
--                                            last 14 days, for things mobs drop
function P.book()
    local key = P.realm()
    ns.db.prices = ns.db.prices or {}
    local b = ns.db.prices[key]
    if not b then
        b = { own = {}, shared = {} }
        ns.db.prices[key] = b
    end
    return b
end

-- itemInfo is an item's name, quality, vendor price, whether it binds when picked up, and
-- whether it's a quest item. Items the game hasn't loaded yet come from FarmForever's own
-- item list (Data.lua) meanwhile.
local function itemInfo(id)
    local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    -- Reading an item the game hasn't loaded makes it ask the server there and then, so those
    -- wait their turn in the queue instead.
    local name, quality, sellPrice, classID, bindType
    if isCached(id) then
        name, _, quality, _, _, _, _, _, _, _, sellPrice, classID, _, bindType = ns.call(get, id)
    end
    if not name then
        askLater(id)
        local known = ns.data and ns.data.items and ns.data.items[id] or ns.dungeonData and ns.dungeonData.items[id]
        if known then return known[1], known[2], known[3] or 0, known[4] == 1, false, P.isRecipe(known[1]) end
        return nil
    end
    return name, quality, sellPrice or 0, bindType == 1, classID == 12, classID == 9 or P.isRecipe(name)
end
P.itemInfo = itemInfo

-- isRecipe says from its name whether an item teaches a craft, for items the game hasn't loaded.
local RECIPE_WORDS = { "Recipe:", "Pattern:", "Plans:", "Formula:", "Schematic:", "Manual:", "Design:" }
function P.isRecipe(name)
    if type(name) ~= "string" then return false end
    for _, w in ipairs(RECIPE_WORDS) do
        if name:sub(1, #w) == w then return true end
    end
    return false
end

-- wild says whether an auction price is one nobody pays: only a few listed of a common thing, at hundreds of times what a vendor pays. One Small Spider Leg at
-- 252g, when a vendor gives 3 copper, made spider spots look worth thousands an hour. It needs
-- no days of prices to compare with, so it also catches prices from other addons for things
-- you never looked up yourself. Rare and better things, and recipes, can be worth that much.
P.WILD_VENDOR = 200
function P.wild(ah, supply, vendor, quality, recipe)
    if recipe or not quality or quality > 1 or not vendor or vendor <= 0 then return false end
    if not supply or supply > P.THIN then return false end
    return ah > vendor * P.WILD_VENDOR
end

P.AH_CUT = 0.05 -- the auction house keeps 5% of every sale

-- sellable says how much of an item's auction price you can count on: all of it when plenty
-- are for sale (it clearly sells), down to 70% when only one is listed, since rare things sell
-- slowly and the listed price is often wishful.
function P.sellable(n)
    if not n then return 0.9 end
    if n >= 20 then return 1 end
    return 0.7 + 0.3 * (math.max(1, n) - 1) / 19
end

-- worth breaks an item's value down: what a vendor pays, the auction price, what you'd keep of
-- it after the cut and allowing for slow sales, and why an auction price doesn't count.
function P.worth(id)
    local name, quality, vendor, bop, quest, recipe = itemInfo(id)
    if not name then return nil end
    local w = { vendor = vendor, value = vendor }
    if quest then
        w.value, w.why = 0, "quest item"
        return w
    end
    if bop then
        w.why = "binds when picked up: vendor only"
        return w
    end
    if ns.db.settings.vendorOnly or not quality or quality == 0 then return w end
    local ah, at, from, supply = P.auctionPrice(id)
    if not ah then
        w.why = "no auction house price yet"
        return w
    end
    w.ah, w.from, w.supply, w.t = ah, from, supply, at
    if P.wild(ah, supply, vendor, quality, recipe) then
        w.why = "only a few for sale, at hundreds of times what a vendor pays"
        return w
    end
    w.keep = P.sellable(w.supply)
    w.net = ah * (1 - P.AH_CUT) * w.keep
    if w.net > vendor then
        w.value, w.onAH = w.net, true
    else
        w.why = "a vendor pays more"
    end
    return w
end

-- sharedPrice is the middle of the prices other players reported for an item, and when the
-- newest of them was seen.
function P.sharedPrice(book, id)
    local list, newest = {}, 0
    for _, e in pairs(book.shared[id] or {}) do
        list[#list + 1] = e.p
        newest = math.max(newest, e.t)
    end
    local p = ns.calc.median(list)
    if p then return p, newest end
end

-- Other addons' prices ------------------------------------------------------------------------
--
-- Each reader gives an item's price, when it was seen and how many were for sale (when known),
-- or nothing when the addon isn't loaded or has no price. They're read through each addon's own
-- functions where it has them, and only read: FarmForever never changes another addon's data.

local function realmName()
    local r = ns.call(GetNormalizedRealmName)
    if not r or r == "" then r = ns.call(GetRealmName) end
    if r ~= "" then return r end
end

-- forFaction picks this realm and faction's entry from a table kept per "Realm-Faction": the
-- one named for this realm, or else the only one for this faction (WoW: Forever often gives no
-- realm name). With several and none named for this realm, it can't tell, so it gives nothing.
local function forFaction(books)
    local faction = ns.call(UnitFactionGroup, "player")
    if type(books) ~= "table" or not faction then return end
    local realm = realmName()
    if realm and type(books[realm .. "-" .. faction]) == "table" then return books[realm .. "-" .. faction] end
    local found
    for key, b in pairs(books) do
        if type(key) == "string" and type(b) == "table" and key:sub(-#faction - 1) == "-" .. faction then
            if found then return end
            found = b
        end
    end
    return found
end

local readers = {
    -- TradeSkillMaster's market value averages the last two weeks; count it as a day old.
    { name = "TradeSkillMaster", read = function(id, now)
        if not (TSM_API and TSM_API.GetCustomPriceValue) then return end
        return ns.call(TSM_API.GetCustomPriceValue, "dbmarket", "i:" .. id), now - DAY
    end },
    { name = "Auctionator", read = function(id, now)
        local api = Auctionator and Auctionator.API and Auctionator.API.v1
        if not (api and api.GetAuctionPriceByItemID) then return end
        local age = api.GetAuctionAgeByItemID and ns.call(api.GetAuctionAgeByItemID, "FarmForever", id)
        return ns.call(api.GetAuctionPriceByItemID, "FarmForever", id), now - (tonumber(age) or 3) * DAY
    end },
    -- NaowhForever's Auction Prices: the lowest buyout from its own scans, or from the prices of
    -- every auction house it ships with. Its list leaves out TradeSkillMaster's and
    -- Auctionator's, which are read above.
    { name = "NaowhForever", read = function(id)
        local N = NaowhForever
        if type(N) ~= "table" or type(N.AuctionPriceList) ~= "function" then return end
        local list, t = ns.call(N.AuctionPriceList)
        if type(list) ~= "table" or type(t) ~= "number" then return end
        local listed = type(N.AuctionListed) == "function" and ns.call(N.AuctionListed, id)
        return list[id], t, tonumber(listed)
    end },
    -- Mastercraft has no functions for other addons, so its saved price book is read: per item
    -- the lowest price, when it was seen, how many were listed and often every listing, from
    -- which FarmForever takes its own fair price, as for its own scans.
    { name = "Mastercraft", read = function(id)
        local book = type(MastercraftDB) == "table" and forFaction(MastercraftDB.prices)
        local e = book and type(book.items) == "table" and book.items[id]
        if type(e) ~= "table" or e.gone or type(e.p) ~= "number" or type(e.t) ~= "number" then return end
        local p, n = e.p, tonumber(e.n)
        if type(e.tiers) == "table" and e.tiers[1] then
            local listings, total = {}, 0
            for _, tier in ipairs(e.tiers) do
                if type(tier) == "table" and tonumber(tier[1]) and tonumber(tier[2]) then
                    listings[#listings + 1] = { tier[1], tier[2] }
                    total = total + tier[2]
                end
            end
            p = P.marketPrice(listings) or p
            n = n or (total > 0 and total or nil)
        end
        return p, e.t, n
    end },
    -- CheapUpgrades keeps the lowest price of the last day it saw each item, for every item in
    -- a scan; count it as midday that day.
    { name = "CheapUpgrades", read = function(id, now)
        local H = type(CheapUpgrades) == "table" and CheapUpgrades.History
        if type(H) ~= "table" or type(H.Stats) ~= "function" then return end
        local s = ns.call(H.Stats, H, "item:" .. id)
        if type(s) ~= "table" or type(s.day) ~= "number" then return end
        return s.current, math.min(now, s.day * DAY + DAY / 2)
    end },
    -- OneForAll's scan keeps the cheapest of each piece of gear that binds when equipped.
    { name = "OneForAll", read = function(id, now)
        local S = type(OneForAll) == "table" and OneForAll.AHScan
        if type(S) ~= "table" or type(S.Price) ~= "function" then return end
        local age = type(S.Age) == "function" and tonumber((ns.call(S.Age)))
        return ns.call(S.Price, id), now - (age or 7 * DAY)
    end },
}
P.readers = readers

-- addons lists the price addons that are loaded, for the window and /ff check.
function P.addons()
    local names = {}
    local present = {
        TradeSkillMaster = TSM_API ~= nil,
        Auctionator = type(Auctionator) == "table" and Auctionator.API ~= nil,
        NaowhForever = type(NaowhForever) == "table" and type(NaowhForever.AuctionPriceList) == "function",
        Mastercraft = type(MastercraftDB) == "table" and type(MastercraftDB.prices) == "table",
        CheapUpgrades = type(CheapUpgrades) == "table" and type(CheapUpgrades.History) == "table",
        OneForAll = type(OneForAll) == "table" and type(OneForAll.AHScan) == "table",
    }
    for _, r in ipairs(readers) do
        if present[r.name] then names[#names + 1] = r.name end
    end
    return names
end

-- usual gives an item's usual price when the one given can't be believed: few are for sale
-- (5, or a tenth of what there usually is), and they ask many times what it went for on the
-- days before (one Coal at 538g, when it's 5s all week; 80 Wool Cloth at 25g, when there are
-- thousands). Nothing when the price is believable or there are too few days to say.
P.WILD, P.WILD_DAYS, P.WILD_SUPPLY = 5, 2, 0.1
P.USUAL = "its usual price, as the few for sale ask far more"
function P.usual(id, p, n)
    if not p or not n then return end
    local list = P.book().hist and P.book().hist[id]
    if not list or #list <= P.WILD_DAYS then return end
    local before, supply = {}, {}
    for i = 1, #list - 1 do -- the last day may be this very price
        before[i] = list[i].p
        supply[#supply + 1] = list[i].n
    end
    if n > math.max(P.THIN, (ns.calc.median(supply) or 0) * P.WILD_SUPPLY) then return end
    local mid = ns.calc.median(before)
    if mid and mid > 0 and p > mid * P.WILD then return mid end
end

-- auctionPrice is the newest auction house price known for an item, when it was seen, where it
-- came from, and how many were for sale (when known).
--
-- Your own scan is a fair price (one silly cheap listing doesn't set it) and knows how many
-- were for sale. Other addons mostly keep the cheapest listing, and often read the very same
-- scan a moment after FarmForever does. So another addon's price only replaces your own
-- scan's when it's clearly newer, and not when it's many times dearer or cheaper than what your
-- scan saw plenty of: one addon's lowest price of Tiger Meat at 1.16g, when your scan found
-- 2,000 at 14s, is a listing nobody buys.
P.OWN_EDGE = 3600
function P.farFrom(own, p)
    if not own or not own.n or own.n <= P.THIN or not own.p or own.p <= 0 then return false end
    return p > own.p * P.WILD or p < own.p / P.WILD
end
function P.auctionPrice(id, now)
    now = now or time()
    local book = P.book()
    local best, bestT, from, supply
    local function offer(p, t, source, n)
        if type(p) == "number" and p > 0 and type(t) == "number" and (not bestT or t > bestT) then
            best, bestT, from, supply = p, t, source, n
        end
    end
    local own = book.own[id]
    if own then offer(own.p, own.t, "your scan", own.n) end
    local sp, st = P.sharedPrice(book, id)
    if sp then offer(sp, st, "other players") end
    for _, r in ipairs(readers) do
        local ok, p, t, n = pcall(r.read, id, now)
        if ok and (not own or (type(t) == "number" and t > own.t + P.OWN_EDGE))
            and not (type(p) == "number" and P.farFrom(own, p)) then
            offer(p, t, r.name, n)
        end
    end
    -- When the newest price doesn't say how many were for sale, your own scan's count stands in.
    supply = supply or (own and own.n)
    local usual = P.usual(id, best, supply)
    if usual then best, from = usual, P.USUAL end
    return best, bestT, from, supply
end

-- price is an item's worth to you in copper: what you'd actually keep from selling it.
function ns.price(id)
    if time() - cachedAt > 300 then cache, cachedAt = {}, time() end
    if cache[id] then return cache[id] end
    local w = P.worth(id)
    if not w then return 0 end
    cache[id] = w.value
    return w.value
end

function P.forget() cache = {} end
-- forgetItems drops what was worked out for the items in a shared price line ("id:price,...").
function P.forgetItems(list)
    for id in list:gmatch("(%d+):") do cache[tonumber(id)] = nil end
end

function ns.itemName(id)
    local name, quality = itemInfo(id)
    if not name then return "item " .. id end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    return color and (color.hex .. name .. "|r") or name
end

local function ago(t)
    local s = time() - t
    if s < 3600 then return math.max(1, math.floor(s / 60)) .. " min ago" end
    if s < 2 * DAY then return math.floor(s / 3600) .. " h ago" end
    return math.floor(s / DAY) .. " days ago"
end

-- age says how old something is, in a word: "40m", "5h", "6d".
function P.age(t)
    local s = math.max(0, time() - t)
    if s < 3600 then return math.max(1, math.floor(s / 60)) .. "m" end
    if s < 2 * DAY then return math.floor(s / 3600) .. "h" end
    return math.floor(s / DAY) .. "d"
end

-- mark is the warning that goes after an item's auction price: that the price is old (past
-- the days set in Settings), or that few are for sale, so it may not sell at that. With
-- thinOnly, just the second. Nothing for an item valued at its vendor price.
P.THIN = 5
function P.mark(id, thinOnly)
    local w = P.worth(id)
    if not w or not w.onAH then return "" end
    local st = ns.db.settings
    if st.thinWarn ~= false and w.supply and w.supply <= P.THIN then
        return ("|cffffaa33 · %d listed|r"):format(w.supply)
    end
    if not thinOnly and w.t and time() - w.t > (st.priceStaleDays or 3) * DAY then
        return "|cff888888 · " .. P.age(w.t) .. " old|r"
    end
    return ""
end

-- priceSource says where prices come from, for the window.
function ns.priceSource()
    if ns.db.settings.vendorOnly then return "vendor prices only (your choice)" end
    local book = P.book()
    local parts = {}
    if book.scanned then
        parts[#parts + 1] = ("your auction house scan %s (%d items)"):format(ago(book.scanned), book.items or 0)
    else
        parts[#parts + 1] = "no scan yet (open the auction house once)"
    end
    local shared = 0
    for _ in pairs(book.shared) do shared = shared + 1 end
    if shared > 0 then parts[#parts + 1] = shared .. " items priced by other players" end
    for _, name in ipairs(P.addons()) do parts[#parts + 1] = name end
    return table.concat(parts, ", ")
end

-- Reading the auction house ------------------------------------------------------------------

-- marketPrice picks a fair price from an item's listings: the price at which the cheapest 15%
-- of what's for sale would be bought, so one silly cheap listing doesn't set it.
function P.marketPrice(listings)
    table.sort(listings, function(a, b) return a[1] < b[1] end)
    local total = 0
    for _, l in ipairs(listings) do total = total + l[2] end
    local want, got = math.max(1, total * 0.15), 0
    for _, l in ipairs(listings) do
        got = got + l[2]
        if got >= want then return l[1] end
    end
end

-- history keeps one price and supply (how many were for sale) per day for an item.
function P.history(id, p, n, t)
    local book = P.book()
    book.hist = book.hist or {}
    local list = book.hist[id] or {}
    book.hist[id] = list
    local d = math.floor((t or time()) / DAY)
    if list[#list] and list[#list].d == d then
        list[#list].p, list[#list].n = p, n
    else
        list[#list + 1] = { d = d, p = p, n = n }
    end
    while #list > 14 or (list[1] and list[1].d < d - 14) do table.remove(list, 1) end
end

-- trend compares an item's latest price and supply with the week before: the change in each,
-- as a fraction (-0.2 is 20% down), or nil when there's no earlier day to compare with.
-- A falling price with a growing supply is the sign of a farm too many people are on.
function P.trend(id)
    local list = P.book().hist and P.book().hist[id]
    if not list or #list < 2 then return end
    local last = list[#list]
    if P.usual(id, last.p, last.n) then return end -- a silly listing isn't a trend
    local ps, ns_ = {}, {}
    for i = 1, #list - 1 do
        if list[i].d >= last.d - 8 then
            ps[#ps + 1] = list[i].p
            if list[i].n then ns_[#ns_ + 1] = list[i].n end
        end
    end
    local bp, bn = ns.calc.median(ps), ns.calc.median(ns_)
    if not bp or bp <= 0 then return end
    return last.p / bp - 1, (bn and bn > 0 and last.n) and (last.n / bn - 1) or nil
end

-- watched is every item worth keeping a history of: what mobs drop (seen, and in the game
-- database), and the guide's drops.
function P.watched()
    local set = {}
    if ns.share and ns.share.dropIDs then
        for _, id in ipairs(ns.share.dropIDs(400)) do set[id] = true end
    end
    for _, g in ipairs(ns.GUIDE or {}) do
        for id in pairs(g.drops or {}) do set[id] = true end
    end
    -- Everything the game database says mobs drop.
    for id in pairs(ns.data and ns.data.items or {}) do set[id] = true end
    for id in pairs(ns.dungeonData and ns.dungeonData.items or {}) do set[id] = true end
    return set
end

-- record keeps a price from your own reading of the auction house.
function P.record(id, p, t, n)
    if not id or not p or p <= 0 then return end
    local book = P.book()
    local old = book.own[id]
    book.own[id] = { p = math.floor(p + 0.5), t = t or time(), n = n or (old and old.n) }
    cache[id] = nil
end

local reading = false

-- readScan goes through the game's list of every auction, a few thousand a frame so the game
-- doesn't stutter, and keeps a price for every item. If anything goes wrong it stops there,
-- once, rather than failing again every frame.
local lastReadCount, lastReadAt = nil, 0
-- Sometimes the game hands over only part of the list. A list with prices for far fewer items
-- than the last one isn't used, unless the next one, a scan later, is as short: then the
-- auction house really is that small.
P.SHORT = 0.3
local function readScan()
    if reading or not C_AuctionHouse or not C_AuctionHouse.GetNumReplicateItems then return end
    local total = ns.call(C_AuctionHouse.GetNumReplicateItems) or 0
    if total == 0 then return end
    reading = true
    local listings, i = {}, 0
    local info = C_AuctionHouse.GetReplicateItemInfo
    local me = ns.call(UnitName, "player") -- your own auctions don't say what things sell for
    local ticker
    local function finish()
        local now, n = time(), 0
        local book = P.book()
        for _ in pairs(listings) do n = n + 1 end
        if n < (book.items or 0) * P.SHORT and not (book.short and now - book.short >= 15 * 60) then
            book.short = book.short or now
            lastReadCount, lastReadAt = total, now
            ns.note("scanShort", n)
            ns.print(("the auction house list was incomplete (%d items, %d last time), so your earlier prices are kept. Open the auction house again in 15 minutes for a new one."):format(n, book.items))
            return
        end
        book.short = nil
        local watched = P.watched()
        for id, l in pairs(listings) do
            local p = P.marketPrice(l)
            local supply = 0
            for _, e in ipairs(l) do supply = supply + e[2] end
            P.record(id, p, now, supply)
            if watched[id] and p then P.history(id, math.floor(p + 0.5), supply, now) end
        end
        book.scanned, book.items = now, n
        lastReadCount, lastReadAt = total, now
        ns.note("scanRead", n)
        ns.print(("auction house read: prices for %d items."):format(n))
        if ns.share and ns.share.pricesChanged then ns.share.pricesChanged() end
        if ns.refreshSoon then ns.refreshSoon() end
    end
    local function step()
        local stop = math.min(total, i + 3000)
        for index = i, stop - 1 do
            local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, id = info(index)
            if id and buyout and buyout > 0 and count and count > 0 and (not me or owner ~= me) then
                local l = listings[id] or {}
                listings[id] = l
                l[#l + 1] = { buyout / count, count }
            end
        end
        i = stop
        if i >= total then
            ticker:Cancel()
            reading = false
            finish()
        end
    end
    ticker = C_Timer.NewTicker(0, function()
        local ok, err = pcall(step)
        if not ok then
            ticker:Cancel()
            reading = false
            ns.note("scanFailed", tostring(err))
            ns.print("couldn't read the auction house list: " .. tostring(err))
        end
    end)
end

ns.on("AUCTION_HOUSE_SHOW", function()
    local book = P.book()
    -- The game allows a full scan about every 15 minutes, for all addons together. Ask for one
    -- when our prices are older than that; if the game says no (another addon just asked), its
    -- list still arrives here.
    if ns.db.settings.autoScan and (not book.scanned or time() - book.scanned > 15 * 60) then
        C_Timer.After(1, function()
            if C_AuctionHouse and C_AuctionHouse.ReplicateItems then
                ns.note("scanAsked")
                ns.call(C_AuctionHouse.ReplicateItems)
            end
        end)
    end
end)

-- The game says the list changed many times over: as it arrives in parts, and then once for
-- every row whose item details it loads, hundreds of times a second for minutes after any
-- addon's scan. So each of those costs next to nothing: one check runs at a time, every few
-- seconds, and reads the list once its size has stopped changing. A list already read isn't
-- read again until a new one could exist (the game gives one at most every 15 minutes).
local SETTLE, READ_AGAIN = 3, 15 * 60
local checking = false
local function check(seenCount)
    local n = ns.call(C_AuctionHouse.GetNumReplicateItems) or 0
    if n == 0 or reading or (n == lastReadCount and time() - lastReadAt < READ_AGAIN) then
        checking = false
        return
    end
    if n ~= seenCount then
        -- still arriving: look again in a moment
        C_Timer.After(SETTLE, function() check(n) end)
        return
    end
    checking = false
    readScan()
end
ns.on("REPLICATE_ITEM_LIST_UPDATE", function()
    if checking or reading then return end
    checking = true
    C_Timer.After(SETTLE, function() check(-1) end)
end)

-- Searches at the auction house (yours, or another addon's) give the cheapest price of each
-- item shown. Those only ever lower the price if your scan is from today.
local function fromBrowse(results)
    if results and #results > 0 then ns.note("browse") end
    local now = time()
    for _, r in ipairs(results or {}) do
        local id = r.itemKey and r.itemKey.itemID
        if id and type(r.minPrice) == "number" and r.minPrice > 0 then
            local own = P.book().own[id]
            if not own or now - own.t > DAY or r.minPrice < own.p then
                P.record(id, r.minPrice, now, type(r.totalQuantity) == "number" and r.totalQuantity > 0 and r.totalQuantity or nil)
            end
        end
    end
end

ns.on("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
    if C_AuctionHouse and C_AuctionHouse.GetBrowseResults then fromBrowse(ns.call(C_AuctionHouse.GetBrowseResults)) end
end)
ns.on("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(added) fromBrowse(ns.known(added)) end)

-- An item FarmForever asked about has loaded: price it again. It stays marked as asked, so one
-- the game can't load isn't asked about again this session.
ns.on("GET_ITEM_INFO_RECEIVED", function(id, ok)
    if waiting[id] and cache[id] ~= nil then cache[id] = nil end
    if waiting[id] and ok ~= false and ns.refreshSoon then ns.refreshSoon() end
end)
