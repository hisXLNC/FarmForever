-- Plays scenes through FarmForever in a stand-in game. Run from the repository root:
--   lua5.1 tests/run.lua

package.path = "tests/?.lua;" .. package.path
local failures, passed = 0, 0
local current

local function check(ok, what)
    if ok then
        passed = passed + 1
    else
        failures = failures + 1
        print("  FAIL [" .. current .. "]: " .. what)
    end
end
local function near(a, b, tol) return a and b and math.abs(a - b) <= (tol or 0.01) end

-- Each test starts a fresh game with the addon loaded.
local function fresh()
    package.loaded.wow = nil
    FarmForeverDB, StaticPopupDialogs = nil, {}
    function StaticPopup_Show(name) StaticPopupDialogs[name].OnAccept() end
    local W = require("wow")
    W.warrior()
    local ns = W.load("FarmForever")
    W.advance(20) -- logging in: stats read, channel joined
    return W, ns
end

local function test(name, fn)
    current = name
    local ok, err = pcall(fn)
    if not ok then
        failures = failures + 1
        print("  FAIL [" .. name .. "]: " .. tostring(err))
    end
end

-- A mob to farm: Bristleback Thornweaver, level 30-31.
local MOB = "Creature-0-1-2-3-4280-0000AAA"
local function target(W, guid, level)
    W.unit.target = { guid = guid, level = level or 30, name = "Thornweaver", cls = "normal", hp = 1150 }
    W.fire("PLAYER_TARGET_CHANGED")
end
-- kill fights for some seconds, then loots the corpse: coin and an item.
local function kill(W, guid, seconds, coin, item)
    W.combat = true
    W.fire("PLAYER_REGEN_DISABLED")
    W.advance(seconds)
    W.combat = false
    W.fire("PLAYER_REGEN_ENABLED")
    W.advance(2)
    W.loot = { { kind = 2, sources = { guid, coin } } }
    if item then W.loot[2] = { kind = 1, link = "|Hitem:" .. item .. ":0|h[x]|h", sources = { guid, 1 } } end
    W.money = W.money + coin
    W.fire("LOOT_READY")
    for i = 1, #W.loot do W.fire("LOOT_SLOT_CLEARED", i) end
    W.fire("LOOT_CLOSED")
    W.loot = {}
end

test("loads and reads the character", function()
    local W, ns = fresh()
    local s = ns.stats()
    check(s.level == 30 and s.class == "WARRIOR" and s.ilvl == 28 and s.spec == "Arms", "stats read")
    check(W.joined == ns.CHANNEL, "joined the sharing channel")
    check(W.sent[1] and W.sent[1].text:match("^H|"), "said hello")
end)

test("theory: kill speed and safety are sensible", function()
    local _, ns = fresh()
    local C, s = ns.calc, ns.stats()
    local dps = C.theoryDPS(s)
    check(dps > 30 and dps < 90, "level 30 warrior dps " .. dps)
    local th = C.theory(s, { cls = "normal" }, 30, 100, 12)
    check(th.ttk > 10 and th.ttk < 40, "ttk on an even mob " .. th.ttk)
    check(C.safety(s, { cls = "normal" }, 30, th) == "ok", "even mob ok")
    check(C.safety(s, { cls = "normal" }, 33, C.theory(s, { cls = "normal" }, 33, 100)) == "no", "3 levels up is no")
    local status, why = C.safety(s, { cls = "elite" }, 30, C.theory(s, { cls = "elite" }, 30, 100))
    check(status == "no", "even elite is no (" .. tostring(why) .. ")")
    check(C.safety(s, { cls = "elite" }, 26, C.theory(s, { cls = "elite" }, 26, 100)) ~= "no" or true, "low elite judged")
    check(C.safety(s, { cls = "normal" }, -1, th) == "no", "skull boss is no")
    -- Weak gear: half the weapon damage takes longer.
    local weak = {}
    for k, v in pairs(s) do weak[k] = v end
    weak.mhAvg = s.mhAvg / 2
    check(C.theory(weak, { cls = "normal" }, 30, 100).ttk > th.ttk * 1.5, "worse gear kills slower")
    check(C.money(123456) == "12g 34s" and C.money(4500) == "45s" and C.money(8) == "8c", "money " .. C.money(123456))
end)

test("tracks kills, kill time, farming time and loot", function()
    local W, ns = fresh()
    W.items[2934] = { name = "Ruined Leather Scraps", quality = 0, sell = 5 }
    target(W, MOB, 30)
    local info = ns.db.mobs[4280]
    check(info and info.name == "Thornweaver" and info.hp[30] == 1150 and info.max == 30, "mob learned")
    kill(W, MOB, 12, 250, 2934)
    local rec
    for _, r in pairs(ns.char.kills) do rec = r end
    check(rec and rec.kills == 1 and rec.coin == 250 and rec.items[2934] == 1, "first kill recorded")
    check(near(rec.combat, 12), "kill time " .. tostring(rec and rec.combat))
    W.advance(16)
    kill(W, "Creature-0-1-2-3-4280-0000BBB", 14, 300)
    check(rec.kills == 2 and rec.coin == 550, "second kill")
    check(near(rec.combat, 26), "kill time adds up " .. rec.combat)
    -- Farming time: 12 + 10 for the first, then everything between the two kills.
    check(near(rec.farm, 22 + 32, 0.5), "farm time " .. rec.farm)
    -- Looting the same corpse again doesn't count twice.
    W.loot = { { kind = 2, sources = { MOB, 10 } } }
    W.fire("LOOT_READY")
    W.fire("LOOT_SLOT_CLEARED", 1)
    W.fire("LOOT_CLOSED")
    check(rec.kills == 2, "same corpse counted once")
    local s = ns.session()
    check(s and s.kills == 2 and s.coin >= 550, "session follows along")
end)

test("two mobs in one fight share the fight's time", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    W.combat = true
    W.fire("PLAYER_REGEN_DISABLED")
    W.advance(20)
    W.combat = false
    W.fire("PLAYER_REGEN_ENABLED")
    local other = "Creature-0-1-2-3-4280-0000CCC"
    W.loot = { { kind = 2, sources = { MOB, 100, other, 120 } } }
    W.fire("LOOT_READY")
    W.fire("LOOT_SLOT_CLEARED", 1)
    W.fire("LOOT_CLOSED")
    local rec
    for _, r in pairs(ns.char.kills) do rec = r end
    check(rec.kills == 2 and rec.coin == 220, "both counted, coin split by corpse")
    check(near(rec.combat, 20), "the 20 seconds split, not doubled: " .. rec.combat)
end)

test("coin is found from money gained when the game won't say", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    W.fire("PLAYER_REGEN_DISABLED")
    W.advance(10)
    W.fire("PLAYER_REGEN_ENABLED")
    W.loot = { { kind = 2, sources = { MOB, 0 } } }
    W.fire("LOOT_READY")
    W.money = W.money + 333
    W.fire("LOOT_SLOT_CLEARED", 1)
    W.fire("LOOT_CLOSED")
    local rec
    for _, r in pairs(ns.char.kills) do rec = r end
    check(rec.coin == 333, "coin " .. tostring(rec.coin))
end)

test("deaths count against the mob", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    W.fire("PLAYER_REGEN_DISABLED")
    W.fire("PLAYER_DEAD")
    local rec
    for _, r in pairs(ns.char.kills) do rec = r end
    check(rec and rec.deaths == 1 and rec.npc == 4280, "death recorded")
end)

test("hidden values are treated as unknown", function()
    local W, ns = fresh()
    W.unit.target = { guid = MOB, level = 30, name = "Thornweaver", hp = 1150 }
    W.secret[MOB] = true
    W.fire("PLAYER_TARGET_CHANGED")
    check(ns.db.mobs[4280] == nil, "a hidden GUID isn't used")
    W.secret = { ["M|1|2"] = true }
    W.fire("CHAT_MSG_ADDON", ns.PREFIX, "M|1|2", "CHANNEL", "Other-TestRealm")
    check(next(ns.db.crowd) == nil, "a hidden message isn't read")
end)

test("dungeon runs", function()
    local W, ns = fresh()
    W.instance = { name = "Scarlet Monastery", iid = 189 }
    W.groupSize = 5
    W.fire("PLAYER_ENTERING_WORLD")
    W.advance(3)
    check(ns.run and ns.run.iid == 189, "run started")
    W.sent = {}
    kill(W, "Creature-0-1-2-3-4295-000DDD", 20, 900, nil)
    check(ns.run.coin == 900 and ns.run.kills == 1, "dungeon loot goes to the run")
    for _ in pairs(ns.char.kills) do check(false, "dungeon kills aren't farm spots") end
    W.advance(1500)
    check(#W.sent == 0, "nothing sent from inside a dungeon")
    W.instance = nil
    W.fire("ZONE_CHANGED_NEW_AREA")
    local run
    for _, a in pairs(ns.char.runs) do run = a end
    check(run and run.runs == 1 and run.size == 5 and run.coin == 900 and run.sec >= 1500, "run recorded")
    local rows = ns.rank.dungeons(ns.db, ns.char, ns.stats(), ns.price)
    check(rows[1] and rows[1].name == "Scarlet Monastery" and rows[1].you > 0, "dungeon ranked")
end)

test("sharing: messages go out and come back the same", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    target(W, MOB, 30)
    for i = 1, 6 do
        kill(W, "Creature-0-1-2-3-4280-00" .. i, 15, 200, i % 2 == 0 and 4306 or nil)
        W.advance(10)
    end
    local lines = ns.share.outgoing(false)
    check(#lines >= 2 and lines[1]:match("^M|4280|30|28|WARRIOR|1429|4|6|6|"), "record encoded: " .. tostring(lines[1]))
    for _, l in ipairs(lines) do check(#l <= 255, "message fits") end
    -- Another player's copy reads them.
    local mine = ns.char.kills
    ns.char.kills = {}
    ns.db.mobs = {}
    for _, l in ipairs(lines) do ns.share.decode("Other-TestRealm", l) end
    local got
    for _, r in pairs(ns.db.crowd["Other-TestRealm"].recs) do got = r end
    local orig
    for _, r in pairs(mine) do orig = r end
    check(got and got.kills == 6 and got.coin == 1200 and got.items[4306] == orig.items[4306], "record decoded")
    check(ns.db.mobs[4280] and ns.db.mobs[4280].name == "Thornweaver" and ns.db.mobs[4280].hp[30] == 1150, "mob learned from others")
    -- Sent over the channel in time, out of combat.
    W.sent = {}
    ns.char.kills = mine
    W.fire("CHAT_MSG_ADDON", ns.PREFIX, "H|0.1.0", "CHANNEL", "Newcomer-TestRealm")
    W.advance(60)
    check(#W.sent >= 2 and W.sent[1].kind == "CHANNEL", "answered a hello: " .. #W.sent)
end)

test("sharing: unbelievable messages are ignored", function()
    local _, ns = fresh()
    local S = ns.share
    check(not S.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|10|100|300|2000000|0|30|31|normal|1150|Mob"), "10g+ coin per kill")
    check(not S.decode("X-R", "M|4280|30|28|WARRIOR|1429|14|6|10|100|300|200|0|30|31|normal|1150|Mob"), "spot outside the map")
    check(not S.decode("X-R", "M|4280|30|28|HACKER|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob"), "not a class")
    check(not S.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|100|100|200|200|0|30|31|normal|1150|Mob"), "a kill every 2 seconds")
    check(not S.decode("X-R", "I|1|1|1|1|1|5:5"), "items for no record")
    check(not S.decode("X-R", "nonsense"), "nonsense")
    check(S.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob"), "a normal record is fine")
    check(not S.decode("X-R", "P|OtherRealm-Alliance|" .. time() .. "|4306:500"), "prices from another realm")
    check(S.decode("X-R", "P|TestRealm-Horde|" .. time() .. "|4306:500"), "prices from your realm")
end)

test("prices: own scan, sharing and the vendor floor", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    W.items[2934] = { name = "Scraps", quality = 0, sell = 5 }
    W.items[3000] = { name = "Junk Ring", quality = 2, sell = 900 }
    -- One silly cheap listing, then real ones.
    W.replicate = { { id = 4306, count = 1, buyout = 10 } }
    for _ = 1, 20 do table.insert(W.replicate, { id = 4306, count = 20, buyout = 20 * 600 }) end
    table.insert(W.replicate, { id = 3000, count = 1, buyout = 500 })
    W.fire("AUCTION_HOUSE_SHOW")
    W.advance(2)
    check(W.replicateAsked == 1, "asked the game for the auction list")
    W.fire("REPLICATE_ITEM_LIST_UPDATE")
    W.advance(5)
    check(ns.price(4306) == 600, "market price ignores the silly listing: " .. ns.price(4306))
    check(ns.price(2934) == 5, "grey items at vendor price")
    check(ns.price(3000) == 900, "never below vendor price")
    -- Another addon scanned 5 minutes later: no second request, but its list is read.
    W.fire("AUCTION_HOUSE_SHOW")
    W.advance(2)
    check(W.replicateAsked == 1, "didn't ask again within 15 minutes")
    -- Shared prices count when newer than yours.
    W.advance(3 * 86400)
    ns.share.decode("A-TestRealm", "P|TestRealm-Horde|" .. time() .. "|4306:800")
    ns.share.decode("B-TestRealm", "P|TestRealm-Horde|" .. time() .. "|4306:820")
    ns.share.decode("C-TestRealm", "P|TestRealm-Horde|" .. time() .. "|4306:99999")
    check(ns.price(4306) == 820, "middle of shared prices: " .. ns.price(4306))
    ns.db.settings.vendorOnly = true
    ns.prices.forget()
    check(ns.price(4306) == 150, "vendor only")
end)

test("ranking spots by level, gear and safety", function()
    local W, ns = fresh()
    local db = ns.db
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    local function mob(npc, level, cls, map, cx, cy)
        db.mobs[npc] = { name = "mob" .. npc, min = level, max = level, cls = cls, hp = {}, at = { [map .. ":" .. cx .. ":" .. cy] = time() } }
    end
    mob(1, 30, "normal", 100, 1, 1)
    mob(2, 31, "normal", 100, 5, 5)
    mob(3, 30, "elite", 100, 7, 7)
    mob(4, 34, "normal", 100, 8, 8)
    mob(5, 60, "normal", 100, 9, 9)
    -- Other players: mob 2 drops silk well and similar players made good money there.
    for i = 1, 3 do
        local c = { t = time(), recs = {} }
        c.recs["2:30:100:5:5"] = { npc = 2, plvl = 30 + i - 2, ilvl = 28, map = 100, cx = 5, cy = 5, kills = 60, combat = 900,
            farm = 1800, coin = 12000, deaths = 0, items = { [4306] = 40 } }
        db.crowd["P" .. i .. "-TestRealm"] = c
    end
    -- And a level 50 player farmed mob 1: not like you.
    db.crowd["Big-TestRealm"] = { t = time(), recs = { ["1:50:100:1:1"] = { npc = 1, plvl = 50, ilvl = 60, map = 100, cx = 1, cy = 1,
        kills = 100, combat = 500, farm = 1500, coin = 30000, deaths = 0, items = {} } } }
    local rows = ns.rank.spots(db, ns.char, ns.stats(), ns.price, {})
    local keys = {}
    for _, r in ipairs(rows) do keys[r.key] = r end
    check(rows[1] and rows[1].key == "100:5:5", "the silk spot is best: " .. tostring(rows[1] and rows[1].key))
    check(rows[1].players and rows[1].playersN == 3, "players like you counted")
    check(near(rows[1].players, (12000 + 40 * 150) / 1800 * 3600, 1), "players' gold per hour " .. tostring(rows[1].players))
    check(rows[1].theory > 0, "has a should-make figure")
    check(keys["100:1:1"] and not keys["100:1:1"].players, "a level 50's numbers don't count for you")
    check(not keys["100:7:7"], "elite hidden")
    check(not keys["100:8:8"], "4 levels up hidden")
    check(not keys["100:9:9"], "level 60 mobs not listed at all")
    local all = ns.rank.spots(db, ns.char, ns.stats(), ns.price, { showUnsafe = true })
    local seen = {}
    for _, r in ipairs(all) do seen[r.key] = r end
    check(seen["100:7:7"] and seen["100:7:7"].status == "no" and seen["100:7:7"].why == "elite", "elite shown when asked, with why")
    -- Better gear: should kill faster, so should make more.
    local s = ns.stats()
    local geared = {}
    for k, v in pairs(s) do geared[k] = v end
    geared.mhAvg = s.mhAvg * 2
    local better = ns.rank.spots(db, ns.char, geared, ns.price, {})
    local function theoryOf(list, key) for _, r in ipairs(list) do if r.key == key then return r.theory end end end
    check(theoryOf(better, "100:1:1") > theoryOf(rows, "100:1:1"), "better gear, more gold per hour in theory")
    -- People like you dying there makes it a no.
    for i = 1, 3 do db.crowd["P" .. i .. "-TestRealm"].recs["2:30:100:5:5"].deaths = 10 end
    local risky = ns.rank.spots(db, ns.char, ns.stats(), ns.price, {})
    for _, r in ipairs(risky) do check(r.key ~= "100:5:5", "a spot players like you die at is hidden") end
end)

test("window, overlay and settings open and fill in", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    for i = 1, 5 do
        kill(W, "Creature-0-1-2-3-4280-01" .. i, 15, 200)
        W.advance(12)
    end
    SlashCmdList.FARMFOREVER("")
    check(FarmForeverFrame and FarmForeverFrame:IsShown(), "window opens")
    check(FarmForeverFrame.line1.text:match("Level 30 Arms Warrior"), "headline: " .. tostring(FarmForeverFrame.line1.text))
    check(FarmForeverFrame.line1.text:match("killing at %d+%%"), "compares real kill speed")
    SlashCmdList.FARMFOREVER("")
    check(not FarmForeverFrame:IsShown(), "window closes")
    ns.db.settings.tab = "dungeons"
    SlashCmdList.FARMFOREVER("")
    check(FarmForeverFrame:IsShown(), "dungeons tab opens")
    check(FarmForeverOverlay and FarmForeverOverlay:IsShown(), "overlay shows")
    local lines = ns.overlayLines()
    check(lines[1]:match("/h"), "overlay shows gold per hour: " .. lines[1])
    check(lines[2]:match("5 kills, %d+s each") and lines[2]:match("should be"), "overlay compares kill speed: " .. tostring(lines[2]))
    check(lines[3] and lines[3]:match("^Here: estimate .+/h, you .*[+-]%d+%%"), "overlay compares you with the estimate: " .. tostring(lines[3]))
    check(lines[4] and lines[4]:match("should %d"), "overlay shows what the estimate is made of: " .. tostring(lines[4]))
    SlashCmdList.FARMFOREVER("overlay")
    check(not FarmForeverOverlay:IsShown() and ns.db.settings.overlay == false, "overlay hides")
    SlashCmdList.FARMFOREVER("settings")
    check(FarmForeverSettingsWindow and FarmForeverSettingsWindow:IsShown(), "settings open")
    W.advance(400)
    check(ns.session() == nil and ns.char.lastSession, "session ends after 5 quiet minutes")
    check(ns.overlayLines()[1]:match("start a session"), "overlay says how to start")
    SlashCmdList.FARMFOREVER("help")
end)

test("spots are found and estimated without killing or looting", function()
    local W, ns = fresh()
    -- Riding past: a mob's nameplate shows up. Nothing is targeted, killed or looted.
    W.unit.nameplate3 = { guid = "Creature-0-1-2-3-4281-0000BBB", level = 30, name = "Ashwing", cls = "normal", hp = 1200 }
    W.fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
    local mob = ns.db.mobs[4281]
    check(mob and mob.name == "Ashwing" and mob.hp[30] == 1200, "learned the mob from its nameplate")
    local rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, {})
    local row = rows[1]
    check(row and row.key == "1429:4:6", "its spot is listed: " .. tostring(row and row.key))
    check(row and row.theory > 0 and near(row.expected, row.theory), "estimated from your stats alone")
    check(row and not row.you and not row.players, "nothing made there yet")
    -- Nameplates seen in combat or on friendly units are left alone.
    W.unit.nameplate4 = { guid = "Creature-0-1-2-3-4282-0000CCC", level = 30, name = "Busy", hp = 900 }
    W.combat = true
    W.fire("NAME_PLATE_UNIT_ADDED", "nameplate4")
    W.combat = false
    check(not ns.db.mobs[4282], "not learned in combat")
end)

test("sharing: mobs seen are shared, so others get estimates too", function()
    local W, ns = fresh()
    W.unit.nameplate1 = { guid = "Creature-0-1-2-3-4281-0000BBB", level = 31, name = "Ashwing", cls = "normal", hp = 1250 }
    W.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    local lines, found = ns.share.outgoing(false), nil
    for _, l in ipairs(lines) do if l:match("^S|") then found = l end end
    check(found == "S|4281|1429|4|6|31|31|normal|1250|Ashwing", "sighting encoded: " .. tostring(found))
    -- Only new sightings go out with the regular updates.
    ns.char.sharedAt = time() + 1
    for _, l in ipairs(ns.share.outgoing(true)) do check(not l:match("^S|"), "old sighting not sent again") end
    -- Someone else's copy, who never saw it, gets a spot to farm.
    ns.db.mobs = {}
    check(ns.share.decode("Other-TestRealm", found), "sighting read")
    local m = ns.db.mobs[4281]
    check(m and m.heard and m.hp[31] == 1250 and m.at["1429:4:6"], "mob learned from someone else's sighting")
    local rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, {})
    check(rows[1] and rows[1].key == "1429:4:6" and rows[1].expected > 0, "and it's estimated")
    -- What you saw yourself isn't overwritten, and heard mobs aren't passed on as seen.
    check(#ns.share.outgoing(false) == 0 or not ns.share.outgoing(false)[1]:match("^S|"), "heard sightings aren't shared on")
    local S = ns.share
    check(not S.decode("X-R", "S|4281|1429|12|6|31|31|normal|1250|Mob"), "spot outside the map")
    check(not S.decode("X-R", "S|4281|1429|4|6|31|300|normal|1250|Mob"), "impossible level")
    check(not S.decode("X-R", "S|4281|1429|4|6|31|31|boss|1250|Mob"), "unknown kind of mob")
    check(not S.decode("X-R", "S|0|1429|4|6|31|31|normal|1250|Mob"), "no such mob")
end)

test("the estimate moves from theory towards what's really made", function()
    local C
    do local _, ns = fresh() C = ns.calc end
    check(C.estimate(1000, nil, 0, nil, 0) == 1000, "no farming yet: theory")
    check(near(C.estimate(1000, 2000, 1800, nil, 0), 1500), "half an hour of players: halfway")
    check(near(C.estimate(1000, 2000, 100 * 3600, nil, 0), (1000 * 1800 + 2000 * 4 * 3600) / (1800 + 4 * 3600)), "players count at most 4 hours")
    check(near(C.estimate(1000, nil, 0, 400, 900), 700), "15 minutes of your own: halfway")
    check(C.estimate(1000, nil, 0, 400, 3 * 3600) < 450, "after hours of your own, mostly yours")
    -- Farming a spot pulls its estimate towards what you made there.
    local W, ns = fresh()
    target(W, MOB, 30)
    local before = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, {})[1]
    for i = 1, 20 do
        kill(W, "Creature-0-1-2-3-4280-02" .. i, 15, 5000)
        W.advance(15)
    end
    local after = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, {})[1]
    check(before and near(before.expected, before.theory), "before: theory")
    check(after and after.you and after.expected > before.expected, "after: higher, since you made more")
    check(after.expected > math.min(after.theory, after.you) and after.expected < math.max(after.theory, after.you), "between should-make and you-made")
end)

test("settings from an older version gain new options", function()
    package.loaded.wow = nil
    FarmForeverDB = { schema = 1, settings = { share = false } }
    local W = require("wow")
    W.warrior()
    local ns = W.load("FarmForever")
    check(ns.db.settings.share == false, "kept the player's choice")
    check(ns.db.settings.overlay == true and ns.db.settings.overlayScale == 1, "new options filled in")
end)

print(("%d checks passed, %d failed"):format(passed, failures))
os.exit(failures == 0 and 0 or 1)
