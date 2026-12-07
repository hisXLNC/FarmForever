-- Prices: what an item is worth to you, in copper.
--
-- FarmForever reads the auction house itself: when you open it, it asks the game for the list
-- of every auction (the game allows that about once every 15 minutes). If another addon such
-- as TradeSkillMaster or Auctionator asks first, the game hands the same list to every addon,
-- so FarmForever reads that one instead of asking again. Searches you or other addons make
-- at the auction house update prices too. Other players of the addon on your realm and
-- faction share the prices of things mobs drop, so prices stay current between your visits.
--
-- The newest price wins: your own scan, prices shared by other players, or TradeSkillMaster /
-- Auctionator when installed. Nothing counts for less than a vendor pays for it.

local _, ns = ...
local P = {}
ns.prices = P

local cache, cachedAt = {}, 0
local waiting = {}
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
    local name, _, quality, _, _, _, _, _, _, _, sellPrice, classID, _, bindType = ns.call(get, id)
    if not name then
        if not waiting[id] and C_Item and C_Item.RequestLoadItemDataByID then
            waiting[id] = true
            ns.call(C_Item.RequestLoadItemDataByID, id)
        end
        local known = ns.data and ns.data.items and ns.data.items[id]
        if known then return known[1], known[2], known[3] or 0, known[4] == 1, false end
        return nil
    end
    return name, quality, sellPrice or 0, bindType == 1, classID == 12
end
P.itemInfo = itemInfo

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
    local name, quality, vendor, bop, quest = itemInfo(id)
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
    local ah, _, from = P.auctionPrice(id)
    if not ah then return w end
    local own = P.book().own[id]
    w.ah, w.from, w.supply = ah, from, own and own.n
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

-- auctionPrice is the newest auction house price known for an item, and where it came from.
function P.auctionPrice(id, now)
    now = now or time()
    local book = P.book()
    local best, bestT, from
    local function offer(p, t, source)
        if type(p) == "number" and p > 0 and (not bestT or t > bestT) then best, bestT, from = p, t, source end
    end
    local own = book.own[id]
    if own then offer(own.p, own.t, "your scan") end
    local sp, st = P.sharedPrice(book, id)
    if sp then offer(sp, st, "other players") end
    if TSM_API and TSM_API.GetCustomPriceValue then
        -- TradeSkillMaster's market value averages the last two weeks; count it as a day old.
        offer(ns.call(TSM_API.GetCustomPriceValue, "dbmarket", "i:" .. id), now - DAY, "TradeSkillMaster")
    end
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if api and api.GetAuctionPriceByItemID then
        local age = api.GetAuctionAgeByItemID and ns.call(api.GetAuctionAgeByItemID, "FarmForever", id)
        offer(ns.call(api.GetAuctionPriceByItemID, "FarmForever", id), now - (tonumber(age) or 3) * DAY, "Auctionator")
    end
    return best, bestT, from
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
    if TSM_API then parts[#parts + 1] = "TradeSkillMaster" end
    if Auctionator and Auctionator.API then parts[#parts + 1] = "Auctionator" end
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
-- doesn't stutter, and keeps a price for every item.
local function readScan()
    if reading or not C_AuctionHouse or not C_AuctionHouse.GetNumReplicateItems then return end
    local total = ns.call(C_AuctionHouse.GetNumReplicateItems) or 0
    if total == 0 then return end
    reading = true
    local listings, i = {}, 0
    local ticker
    ticker = C_Timer.NewTicker(0, function()
        local stop = math.min(total, i + 3000)
        for index = i, stop - 1 do
            local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id =
                ns.call(C_AuctionHouse.GetReplicateItemInfo, index)
            if id and buyout and buyout > 0 and count and count > 0 then
                local l = listings[id] or {}
                listings[id] = l
                l[#l + 1] = { buyout / count, count }
            end
        end
        i = stop
        if i >= total then
            ticker:Cancel()
            local now, n = time(), 0
            local watched = P.watched()
            for id, l in pairs(listings) do
                local p = P.marketPrice(l)
                local supply = 0
                for _, e in ipairs(l) do supply = supply + e[2] end
                P.record(id, p, now, supply)
                if watched[id] and p then P.history(id, math.floor(p + 0.5), supply, now) end
                n = n + 1
            end
            local book = P.book()
            book.scanned, book.items = now, n
            ns.note("scanRead", n)
            reading = false
            ns.print(("auction house read: prices for %d items."):format(n))
            if ns.share and ns.share.pricesChanged then ns.share.pricesChanged() end
            if ns.refreshSoon then ns.refreshSoon() end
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

ns.on("REPLICATE_ITEM_LIST_UPDATE", function()
    C_Timer.After(2, readScan) -- the list arrives in parts; read it once it has settled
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
            if not own or now - own.t > DAY or r.minPrice < own.p then P.record(id, r.minPrice, now) end
        end
    end
end

ns.on("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
    if C_AuctionHouse and C_AuctionHouse.GetBrowseResults then fromBrowse(ns.call(C_AuctionHouse.GetBrowseResults)) end
end)
ns.on("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(added) fromBrowse(ns.known(added)) end)

ns.on("GET_ITEM_INFO_RECEIVED", function(id)
    if waiting[id] then
        waiting[id] = nil
        cache[id] = nil
        if ns.refreshSoon then ns.refreshSoon() end
    end
end)
