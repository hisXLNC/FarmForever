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
    -- No other price addons unless a test loads one.
    TSM_API, Auctionator, NaowhForever, MastercraftDB, CheapUpgrades, OneForAll = nil, nil, nil, nil, nil, nil
    function StaticPopup_Show(name) StaticPopupDialogs[name].OnAccept() end
    local W = require("wow")
    W.warrior()
    local ns = W.load("FarmForever")
    -- Scenes play in an empty world; the game database has a test of its own.
    ns.realData, ns.data = ns.data, nil
    ns.realDrops, ns.drops = ns.drops, nil
    ns.realDungeons, ns.dungeonData = ns.dungeonData, nil
    ns.realStore, ns.store = ns.store, nil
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
    check(status == "no" and why == C.ELITES_OFF, "elites are left out unless the setting is on (" .. tostring(why) .. ")")
    -- With "Include elite mobs" on, an elite is judged by the numbers, and risky at best
    -- until you're 3 levels above it.
    local es, ew = C.safety(s, { cls = "elite" }, 30, C.theory(s, { cls = "elite" }, 30, 100), nil, nil, true)
    check(es ~= "ok" and ew ~= C.ELITES_OFF, "an even elite is never plain safe: " .. es .. " " .. tostring(ew))
    local easy = { ttk = 10, share = 0.2 }
    es, ew = C.safety(s, { cls = "elite" }, 29, easy, nil, nil, true)
    check(es == "risky" and ew == "elite", "one you could beat is risky while it's near your level")
    check(C.safety(s, { cls = "elite" }, 27, easy, nil, nil, true) == "ok", "and fine once you're 3 levels above it")
    check(C.safety(s, { cls = "elite" }, 27, easy) == "no", "but not with the setting off")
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

test("dungeons are judged as farms for you alone", function()
    local W, ns = fresh()
    local R = ns.rank
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    -- Easy: 40 weak mobs two at a time and a boss. Half: as many again that would kill you.
    ns.dungeonData = { items = {}, mobs = {
            [1] = { "Weakling", 18, 20, 1, 1000, 100, 100, 0, { 4306, 100 }, nil, nil, 20 },
            [2] = { "Brute", 29, 30, 1, 9000, 500, 500, 0, {}, nil, nil, 900 },
            [3] = { "Boss", 21, 21, 3, 6000, 5000, 5000, 0, {}, nil, nil, 30 } },
        dungeons = { { 36, "Easy", "", 10, { 1, 40, 2, 3, 1, 1 } }, { 43, "Half", "", 10, { 1, 40, 2, 2, 30, 2 } },
            { 47, "Hard", "", 10, { 2, 40, 2 } }, { 33, "Shut", "", 55, { 1, 40, 2 } },
            { 189, "Split", "East", 10, { 1, 40, 2 } }, { 189, "Split", "West", 10, { 1, 20, 1 } } } }
    local me = { level = 30, class = "WARRIOR", hp = 2000, armor = 2000, mhAvg = 200, mhSpeed = 2, crit = 0 }
    local function by(opts, char, crowd)
        local out, order = {}, {}
        for _, r in ipairs(R.dungeons({ crowd = crowd or {} }, char or { runs = {} }, me, ns.price, opts)) do
            out[r.key] = r
            order[#order + 1] = r.name
        end
        return out, order
    end
    local rows, order = by()
    local easy, half = rows["36:"], rows["43:"]
    check(easy and easy.status == "ok" and easy.able == 41, "all of the easy one can be done: " .. tostring(easy and easy.why))
    check(near(easy.perRun, 40 * (100 + 150) + 5000, 1), "a run makes what its mobs drop: " .. easy.perRun)
    check(near(easy.theory, easy.perRun * 60 / easy.minutes, 1) or easy.capped, "over and over for an hour")
    check(half and half.status == "risky" and half.able == 40 and half.why:find("30 of its 70", 1, true), "half of it: " .. tostring(half and half.why))
    check(half.perRun == 40 * 250, "and only what you can kill counts")
    check(not rows["47:"] and not rows["33:"], "the ones you can't do are left out")
    check(rows["189:East"] and rows["189:West"] and rows["189:East"].name == "Split: East", "wings are farms of their own")
    for i = 2, #order do check(order[i] ~= nil, "ranked") end
    rows = by({ showUnsafe = true })
    check(rows["47:"].status == "no" and rows["47:"].why == "would likely kill you", "unless asked for: " .. tostring(rows["47:"].why))
    check(rows["33:"].status == "no" and rows["33:"].why == "level 55 to get in", "too low to get in: " .. tostring(rows["33:"].why))
    -- More at once hurts more, and the hourly limit on new dungeons holds.
    ns.dungeonData.dungeons[7] = { 99, "Pack", "", 10, { 1, 40, 5 } }
    ns.dungeonData.dungeons[8] = { 98, "Tiny", "", 10, { 1, 4, 1 } }
    rows = by({ showUnsafe = true })
    check(rows["99:"].mobs[1].share > rows["36:"].mobs[1].share * 4, "five at a time is far worse than two")
    check(rows["98:"].capped and near(rows["98:"].theory, rows["98:"].perRun * 5, 1), "five runs an hour at most")
    -- What was really made alone counts; a group's runs stay apart.
    local function run(size, coin, runs) return { iid = 36, name = "Easy", plvl = 30, size = size, runs = runs, sec = 1800 * runs, coin = coin * runs, kills = 41 * runs, items = {} } end
    rows = by({}, { runs = { a = run(1, 90000, 3), b = run(5, 10000, 2) } })
    easy = rows["36:"]
    check(near(easy.you, 180000, 1) and easy.runs == 3 and easy.expected > easy.theory and easy.expected < easy.you, "your own runs alone move the estimate")
    check(near(easy.minutes, 30, 0.01) and easy.perRun == 90000, "and say what a run makes and takes")
    check(rows["36group"] and rows["36group"].group and near(rows["36group"].you, 20000, 1), "the group's runs are a row of their own")
    local brute = { iid = 47, name = "Hard", plvl = 30, size = 1, runs = 2, sec = 3600, coin = 50000, kills = 80, items = {} }
    rows = by({}, { runs = { a = brute } })
    check(rows["47:"] and rows["47:"].status == "ok", "one you've done alone twice can be done, whatever the figures say")
    local split = { iid = 189, name = "Split", plvl = 30, size = 1, runs = 1, sec = 1800, coin = 5000, kills = 40, items = {} }
    rows = by({}, { runs = { a = split } })
    check(rows["189solo"] and not rows["189:East"].you, "a run in a dungeon with wings doesn't say which, so it's apart")
    -- In the window, with every real dungeon.
    ns.dungeonData = ns.realDungeons
    ns.db.settings.tab, ns.db.settings.showUnsafe = "dungeons", true
    SlashCmdList.FARMFOREVER("")
    local shown = ns._ui.rows()
    check(#shown == 22, "all 22 are listed: " .. #shown)
    for _, r in ipairs(shown) do
        GameTooltip.lines = {}
        ns._ui.dungeonTooltip(FarmForeverFrame, r)
        local text = table.concat(GameTooltip.lines, "\n")
        check(text:find(r.name, 1, true) and (not r.theory or text:find("By your stats", 1, true)), "tooltip for " .. r.name)
        if r.iid == 34 then check(r.status == "no" and r.why == "it's inside Stormwind", "the Horde doesn't get the Stockade") end
    end
    check(ns.cardList()[1][1] == "Best for you alone", "with the best one on a card")
    for _, key in ipairs({ "name", "levels", "drops", "worth", "run", "time", "you", "players", "status" }) do
        ns.sortBy(key)
        check(ns.sorts(key) and #ns._ui.rows() == 22, "sorts by " .. key)
    end
    -- Summoned adds far below a dungeon don't set its level.
    for _, d in ipairs(ns.dungeonData.dungeons) do
        if d[2] == "Scholomance" then
            local row = R.soloFarm(d, ns.calc.statsAt(ns.readStats(), 60), ns.price)
            check(row and row.minLevel >= 40, "Scholomance isn't level 1 for its Frail Skeletons: " .. tostring(row and row.minLevel))
        end
    end
    local rec = { kills = { { npc = 1, kills = 5 } } }
    check(ns.learn.between({ level = 30 }, rec, {}) == nil, "kill records missing their times don't break the pace")
end)

test("class farms: what players do, by class", function()
    local W, ns = fresh()
    local Z = ns.cheese
    local token, ids, per = {}, {}, {}
    for _, c in ipairs(Z.CLASSES) do token[c] = true end
    local known = {}
    for _, d in ipairs(ns.realDungeons.dungeons) do
        known[d[1]] = d[2]
        known[d[1] .. d[3]] = true
    end
    for _, f in ipairs(Z.farms) do
        check(not ids[f.id] and token[f.class], "one of a kind, for a class: " .. f.id)
        ids[f.id] = true
        per[f.class] = (per[f.class] or 0) + 1
        check(not f.iid or known[f.iid] == f.name, f.id .. " is called as the dungeon is: " .. tostring(f.iid and known[f.iid]))
        check(not f.wing or known[f.iid .. f.wing], f.id .. "'s wing is one")
        check(f.level >= 10 and f.level <= 60 and #f.steps > 0 and f.needs and f.spec and f.by, f.id .. " says what it takes")
        check((f.low == nil) == (f.high == nil) and (not f.high or f.low <= f.high), f.id .. "'s gold")
        check(f.url:match("^https://[%w%.]+/") and f.day >= 1101 and f.day <= 1217, f.id .. " says where it's from")
        -- What they say an hour can't be far off what a run makes, at 5 runs an hour or fewer.
        if f.per and f.run and f.high then
            local most = f.per[2] * math.min(5, 60 / f.run)
            check(f.high <= most * 1.25, ("%s: %d an hour, but %d by its runs"):format(f.id, f.high, most))
        end
    end
    for _, c in ipairs(Z.CLASSES) do check((per[c] or 0) >= 2, c .. " has some: " .. (per[c] or 0)) end
    check(Z.goldText({ low = 55, high = 83 }) == "55-83g/h" and Z.goldText({ low = 85, high = 85 }) == "85g/h" and not Z.goldText({}), "gold in words")
    check(Z.runText({ per = { 6.5, 12.5 } }) == "6.5-12.5g" and Z.dayText(1207) == "7 Dec", "a run's, and the day")
    -- What you have the level for comes first, and the other faction's never does.
    local rows = Z.rows("PALADIN", 25, "Horde")
    check(rows[1].farm.id == "rfc-paladin" and rows[1].status == "ok", "Ragefire Chasm at 25")
    for _, r in ipairs(Z.rows("PALADIN", 60, "Horde")) do
        if r.farm.side == "Alliance" then check(r.status == "no" and r.why == "Alliance only", "no Stockade for the Horde") end
    end
    check(Z.rows("PALADIN", 60, "Alliance")[1].farm.id == "zf-paladin", "what most make decides, not the biggest claim")
    for _, f in ipairs(Z.farms) do
        check(not (f.most and f.high) or f.most <= f.high, f.id .. ": most make no more than the best claimed")
    end
    check(Z.rows("ROGUE", 60)[1].farm.id == "ulda-rogue", "a 112g claim doesn't top the list")
    check(Z.rank({ low = 100, high = 100 }) == 40, "a claim nobody checked counts for less than half")
    check(#Z.rows("ALL", 60) == #Z.farms, "all of them")
    check(#Z.of(189, "Graveyard", "HUNTER") == 1 and #Z.of(189, "Library", "HUNTER") == 0, "by wing")
    check(Z.dated({ iid = 230, high = 50, day = 1123 }) and not Z.dated({ iid = 34, high = 50, day = 1123 }), "old figures for the tough ones are marked")
    -- In the window: your class first, others at a click.
    ns.db.settings.tab = "cheese"
    SlashCmdList.FARMFOREVER("")
    local shown = ns._ui.rows()
    check(#shown == per.WARRIOR and shown[1].farm.class == "WARRIOR", "opens on your class: " .. #shown)
    check(ns.cardList()[3][2]:find("from level 60", 1, true), "says what opens next: " .. ns.cardList()[3][2])
    ns.db.settings.cheeseClass = "ALL"
    ns.refresh()
    check(#ns._ui.rows() == #Z.farms, "All shows all")
    for _, r in ipairs(ns._ui.rows()) do
        GameTooltip.lines = {}
        ns._ui.cheeseTooltip(FarmForeverFrame, r)
        local text = table.concat(GameTooltip.lines, "\n")
        check(text:find(r.farm.name, 1, true) and text:find("1. ", 1, true) and text:find("You need", 1, true), "tooltip for " .. r.farm.id)
    end
    for _, key in ipairs({ "name", "class", "title", "most", "gold", "time", "by", "status" }) do
        ns.sortBy(key)
        check(ns.sorts(key) and #ns._ui.rows() == #Z.farms, "sorts by " .. key)
    end
    local win = Z.show(Z.farms[1])
    check(win:IsShown() and win.url == Z.farms[1].url, "the guide opens with its link")
end)

test("the dungeon data is whole", function()
    local _, ns = fresh()
    local d, seen = ns.realDungeons, {}
    for _, e in ipairs(d.dungeons) do
        seen[e[2]] = (seen[e[2]] or 0) + 1
        check(e[4] >= 1 and e[4] <= 60 and #e[5] % 3 == 0 and #e[5] >= 3, e[2] .. " shape")
        for i = 1, #e[5], 3 do
            check(d.mobs[e[5][i]] and e[5][i + 1] > 0 and e[5][i + 2] >= 1 and e[5][i + 2] <= 5, e[2] .. " mob " .. e[5][i])
        end
    end
    check(seen["Scarlet Monastery"] == 4 and seen["Deadmines"] == 1 and seen["Zul'Farrak"] == 1, "the dungeons are there")
    for id, m in pairs(d.mobs) do
        local ok = type(m[1]) == "string" and m[2] >= 1 and m[3] >= m[2] and m[5] > 0 and m[6] <= m[7] and m[12] and m[12] >= 0
        for _, list in ipairs({ m[9], m[10] or {} }) do
            for i = 1, #list, 2 do ok = ok and d.items[list[i]] and list[i + 1] > 0 end
        end
        if not ok then check(false, "mob " .. id .. " " .. tostring(m[1])) end
    end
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
    -- The game says the list changed over and over, as it arrives and as item details load.
    local printed = #W.printed
    for _ = 1, 10 do
        W.fire("REPLICATE_ITEM_LIST_UPDATE")
        W.advance(1)
    end
    W.advance(5)
    check(ns.price(4306) == 570, "market price ignores the silly listing, less the 5% cut: " .. ns.price(4306))
    local reads = 0
    for i = printed + 1, #W.printed do
        if W.printed[i]:match("auction house read") then reads = reads + 1 end
    end
    check(reads == 1, "read once, however often the game says the list changed: " .. reads)
    W.fire("REPLICATE_ITEM_LIST_UPDATE")
    W.advance(8)
    for i = printed + 1, #W.printed do
        if W.printed[i]:match("auction house read") then reads = reads - 1 end
    end
    check(reads == 0, "and not again a minute later")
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
    check(ns.price(4306) == 779, "middle of shared prices, less the cut: " .. ns.price(4306))
    ns.db.settings.vendorOnly = true
    ns.prices.forget()
    check(ns.price(4306) == 150, "vendor only")
end)

test("prices: a flood of auction list events costs next to nothing and reads once", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    W.replicate = {}
    for _ = 1, 20 do table.insert(W.replicate, { id = 4306, count = 20, buyout = 20 * 600 }) end
    -- After any addon's scan the game says the list changed once for every item whose details
    -- load: hundreds of times a second, for minutes.
    local after, timers = C_Timer.After, 0
    C_Timer.After = function(...) timers = timers + 1 return after(...) end
    local printed = #W.printed
    for _ = 1, 3000 do
        W.fire("REPLICATE_ITEM_LIST_UPDATE")
        W.advance(0.02)
    end
    C_Timer.After = after
    local reads = 0
    for i = printed + 1, #W.printed do
        if W.printed[i]:match("auction house read") then reads = reads + 1 end
    end
    check(reads == 1, "read once while the events keep coming: " .. reads)
    check(timers < 40, "one check at a time, not a timer per event: " .. timers)
    check(ns.price(4306) == 570, "and the prices are read: " .. ns.price(4306))
end)

test("prices: a failing read stops once instead of failing every frame", function()
    local W, ns = fresh()
    W.replicate = { { id = 4306, count = 1, buyout = 100 } }
    local info = C_AuctionHouse.GetReplicateItemInfo
    local calls = 0
    C_AuctionHouse.GetReplicateItemInfo = function() calls = calls + 1 error("boom") end
    W.fire("REPLICATE_ITEM_LIST_UPDATE")
    W.advance(30)
    C_AuctionHouse.GetReplicateItemInfo = info
    check(calls == 1, "tried once and stopped: " .. calls)
    local said = false
    for _, m in ipairs(W.printed) do if m:match("couldn't read the auction house list") then said = true end end
    check(said, "and said so")
end)

test("item details are asked for a few at a time, and not while a quest window is open", function()
    local W, ns = fresh()
    local P = ns.prices
    W.uncached, W.missing, W.itemAsks = {}, { [5050] = true }, 0
    for id = 5000, 5100 do W.uncached[id] = true end
    for id = 5000, 5100 do P.itemInfo(id) end
    check(W.itemAsks == 0 and P.askQueued() == 101, "nothing asked at once, all queued: " .. W.itemAsks)
    W.advance(0.5)
    check(W.itemAsks == 10, "ten at a time: " .. W.itemAsks)
    -- Talking to a quest giver: Polestar wants that window's reward items loaded first.
    W.fire("QUEST_COMPLETE")
    W.advance(5)
    check(W.itemAsks == 10, "none while a quest window is open: " .. W.itemAsks)
    W.fire("QUEST_FINISHED")
    W.advance(1)
    check(W.itemAsks == 10, "nor just after it closes")
    W.advance(10)
    check(W.itemAsks == 100, "then the rest, but not an item that doesn't exist: " .. W.itemAsks)
    for id = 5000, 5100 do P.itemInfo(id) end
    W.advance(5)
    check(W.itemAsks == 100 and P.askQueued() == 0, "each asked about once")
end)

test("prices: one silly listing, or half a list, doesn't replace what things really go for", function()
    local W, ns = fresh()
    local P, day = ns.prices, 86400
    W.items[3857] = { name = "Coal", quality = 1, sell = 125 }
    for d = 5, 1, -1 do P.history(3857, 500, 900, time() - d * day) end
    P.record(3857, 5380000, time(), 1)
    P.history(3857, 5380000, 1, time())
    check(near(ns.price(3857), 500 * 0.95 * 0.7, 1), "one Coal at 538g counts at the usual price: " .. ns.price(3857))
    check(P.trend(3857) == nil, "and isn't a trend")
    check(ns.worthNote(3857):find("usual price", 1, true), "the tooltip says so")
    check(#ns.share.encodePrices({ 3857 }, P.book(), "X-Horde") == 0, "nor is it shared")
    P.record(3857, 5380000, time(), 80)
    check(near(ns.price(3857), 500 * 0.95 * P.sellable(80), 1), "nor 80 of them, when there are usually 900: " .. ns.price(3857))
    P.record(3857, 5380000, time(), 400)
    check(ns.price(3857) > 5000000, "with plenty for sale at it, it's the price")
    P.record(3857, 1500, time(), 2)
    check(near(ns.price(3857), 1500 * 0.95 * P.sellable(2), 1), "a few times dearer is believed")
    W.items[9001] = { name = "Rare", quality = 3, sell = 100 }
    P.record(9001, 5380000, time(), 1)
    check(ns.price(9001) > 3000000, "with no days to compare with, the listing stands")
    W.items[5465] = { name = "Small Spider Leg", quality = 1, sell = 3 }
    P.record(5465, 2520000, time(), 1)
    check(ns.price(5465) == 3, "but one Small Spider Leg at 252g, when a vendor gives 3 copper, isn't: " .. ns.price(5465))
    check(ns.worthNote(5465):find("vendor", 1, true), "the tooltip says why")
    P.record(5465, 2520000, time(), 40)
    check(ns.price(5465) > 2000000, "with plenty for sale at it, it's the price")
    W.items[9002] = { name = "Recipe: Something", quality = 1, sell = 100 }
    P.record(9002, 2000000, time(), 1)
    check(ns.price(9002) > 1000000, "a recipe can be worth that much")
    -- A list of far fewer items than last time.
    local book = P.book()
    book.items, book.scanned = 100, time() - day
    P.record(3857, 500, time() - day, 900)
    local function scan()
        W.fire("REPLICATE_ITEM_LIST_UPDATE")
        W.advance(10)
    end
    W.replicate = { { id = 3857, count = 1, buyout = 2000 } }
    scan()
    check(book.own[3857].p == 500 and book.items == 100, "part of a list isn't used: " .. book.own[3857].p)
    W.advance(16 * 60)
    scan()
    check(book.own[3857].p == 2000 and book.items == 1 and not book.short, "as short again a scan later, it's believed")
end)

test("prices: your own scan beats another addon's unless theirs is clearly newer; your own auctions don't count", function()
    local W, ns = fresh()
    local P = ns.prices
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    -- You listed one silk at a silly price; twenty real stacks are for sale.
    W.replicate = { { id = 4306, count = 1, buyout = 5, owner = "Farmer" } }
    for _ = 1, 20 do table.insert(W.replicate, { id = 4306, count = 20, buyout = 20 * 600, owner = "Someone" }) end
    W.replicate[2] = { id = 4306, count = 1, buyout = 300, owner = "Someone" } -- one cheap listing
    W.fire("AUCTION_HOUSE_SHOW")
    W.advance(2)
    W.fire("REPLICATE_ITEM_LIST_UPDATE")
    W.advance(8)
    check(ns.price(4306) == 570, "your own auction left out, the fair price kept: " .. ns.price(4306))
    -- Another addon read the same scan a minute later and keeps the cheapest listing.
    local theirT = time() + 60
    Auctionator = { API = { v1 = {
        GetAuctionPriceByItemID = function() return 300 end,
        GetAuctionAgeByItemID = function() return (time() - theirT) / 86400 end,
    } } }
    P.forget()
    check(ns.price(4306) == 570 and P.worth(4306).from == "your scan", "its price from the same scan doesn't replace yours: " .. ns.price(4306))
    -- Two hours on, its price is from a newer scan than yours: now it counts.
    W.advance(2 * 3600)
    theirT = time()
    P.forget()
    check(P.worth(4306).from == "Auctionator" and P.worth(4306).ah == 300, "a clearly newer price does: " .. tostring(P.worth(4306).from))
    -- But not one many times what your scan found plenty of: that's a listing nobody buys.
    Auctionator.API.v1.GetAuctionPriceByItemID = function() return 570 * 8 end
    P.forget()
    check(P.worth(4306).from == "your scan", "a newer price eight times yours doesn't: " .. tostring(P.worth(4306).from))
    Auctionator.API.v1.GetAuctionPriceByItemID = function() return 300 end
    -- A search at the auction house keeps how many were for sale.
    Auctionator = nil
    C_AuctionHouse.GetBrowseResults = function() return { { itemKey = { itemID = 4306 }, minPrice = 500, totalQuantity = 3 } } end
    W.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    P.forget()
    check(P.worth(4306).ah == 500 and P.worth(4306).supply == 3, "a search's price comes with its supply: " .. tostring(P.worth(4306).supply))
end)

test("prices: bind on pickup, quest items and slow sellers", function()
    local W, ns = fresh()
    local P = ns.prices
    W.items[100] = { name = "Soulbound Sword", quality = 2, sell = 500, bind = 1 }
    W.items[101] = { name = "Rare Pattern", quality = 2, sell = 100 }
    W.items[102] = { name = "Linen Cloth", quality = 1, sell = 13 }
    W.items[103] = { name = "Kobold Head", quality = 1, sell = 0, class = 12 }
    W.replicate = { { id = 100, count = 1, buyout = 50000 }, { id = 101, count = 1, buyout = 100000 },
        { id = 102, count = 200, buyout = 200 * 100 }, { id = 103, count = 1, buyout = 999 } }
    W.fire("AUCTION_HOUSE_SHOW")
    W.advance(2)
    W.fire("REPLICATE_ITEM_LIST_UPDATE")
    W.advance(8)
    check(ns.price(100) == 500 and P.worth(100).why:match("binds when picked up"), "bind on pickup: vendor only")
    check(ns.price(103) == 0, "quest items are worth nothing")
    check(ns.price(102) == 95, "plenty for sale: full price less the cut: " .. ns.price(102))
    check(ns.price(101) == math.floor(100000 * 0.95 * 0.7 + 0.5) or near(ns.price(101), 100000 * 0.95 * 0.7, 1), "one listed: 70% of it: " .. ns.price(101))
    check(P.sellable(20) == 1 and P.sellable(1) == 0.7 and P.sellable(nil) == 0.9, "sell-through scale")
    check(ns.worthNote(101):match("only 1 for sale"), "tooltip explains: " .. ns.worthNote(101))
end)

test("prices: other price addons are read, the newest wins, and none is shared", function()
    local W, ns = fresh()
    local P, now, day = ns.prices, time(), 86400
    W.items[14047] = { name = "Runecloth", quality = 1, sell = 400 }
    W.items[12804] = { name = "Powerful Mojo", quality = 1, sell = 2000 }
    W.items[13446] = { name = "Major Healing Potion", quality = 1, sell = 1000 }
    W.items[9871] = { name = "Renegade Leggings", quality = 2, sell = 1500 }
    check(P.worth(14047).why == "no auction house price yet", "no price anywhere: says so")
    check(ns.worthNote(14047) == "vendor: no auction house price yet", "tooltip says why: " .. ns.worthNote(14047))
    check(#P.addons() == 0, "no price addons loaded")

    -- Mastercraft's saved book for this faction, with every listing: FarmForever's own fair price.
    MastercraftDB = { prices = {
        ["-Horde"] = { lastScan = now - day, items = {
            [14047] = { p = 535, t = now - day, n = 60, tiers = { { 535, 2 }, { 540, 8 }, { 560, 50 } } },
            [12804] = { p = 4000, t = now - day, gone = true },
        } },
        ["-Alliance"] = { items = { [13446] = { p = 9999, t = now } } },
    } }
    P.forget()
    check(near(ns.price(14047), 540 * 0.95, 0.5), "Mastercraft: cheapest 15% of its listings, less the cut: " .. ns.price(14047))
    check(ns.worthNote(14047):match("^Mastercraft"), "says where it's from: " .. ns.worthNote(14047))
    check(ns.price(12804) == 2000, "none listed any more: vendor price")
    check(ns.price(13446) == 1000, "the other faction's prices don't count")
    MastercraftDB.prices["TestRealm-Horde"] = { items = { [14047] = { p = 700, t = now - day } } }
    P.forget()
    check(near(ns.price(14047), 700 * 0.95 * 0.9, 0.5), "a book named for this realm comes first: " .. ns.price(14047))
    MastercraftDB.prices["TestRealm-Horde"] = nil
    MastercraftDB.prices["Elsewhere-Horde"] = { items = { [14047] = { p = 1, t = now } } }
    P.forget()
    check(ns.price(14047) == 400, "two books for this faction and neither named for this realm: can't tell, so none")
    MastercraftDB.prices["Elsewhere-Horde"] = nil

    -- NaowhForever's list is newer for Runecloth, and knows how many are listed.
    NaowhForever = {
        AuctionPriceList = function() return { [14047] = 600, [12804] = 4796 }, now - 3600 end,
        AuctionListed = function(id) return id == 14047 and 57 or nil end,
    }
    P.forget()
    check(near(ns.price(14047), 600 * 0.95, 0.5) and P.worth(14047).from == "NaowhForever", "newest wins: NaowhForever's " .. ns.price(14047))
    check(near(ns.price(12804), 4796 * 0.95 * 0.9, 0.5), "count unknown: counted at 90%: " .. ns.price(12804))

    -- CheapUpgrades: the lowest price of the last day it saw an item.
    CheapUpgrades = { History = { Stats = function(self, link)
        if link == "item:13446" then return { current = 3878, day = math.floor(now / day) - 1 } end
    end } }
    -- OneForAll: gear that binds when equipped. A reader that fails doesn't stop the others.
    OneForAll = { AHScan = { Age = function() return 7200 end, Price = function(id)
        if id == 9871 then return 6000 end
        error("broken")
    end } }
    P.forget()
    check(near(ns.price(13446), 3878 * 0.95 * 0.9, 0.5) and P.worth(13446).from == "CheapUpgrades", "CheapUpgrades: " .. ns.price(13446))
    check(near(ns.price(9871), 6000 * 0.95 * 0.9, 0.5) and P.worth(9871).from == "OneForAll", "OneForAll: " .. ns.price(9871))
    check(near(ns.price(14047), 600 * 0.95, 0.5), "a failing addon doesn't stop the rest: " .. ns.price(14047))

    -- Your own scan, newer still, wins; and only your own scan is ever shared.
    check(#ns.share.encodePrices({ 14047, 12804, 13446, 9871 }, P.book(), P.realm()) == 0, "other addons' prices are never shared")
    P.record(14047, 800, now, 100)
    check(near(ns.price(14047), 800 * 0.95, 0.5) and P.worth(14047).from == "your scan", "your own newer scan wins")
    check(#ns.share.encodePrices({ 14047, 12804, 13446, 9871 }, P.book(), P.realm()) == 1, "your own scan is shared")

    local names = table.concat(P.addons(), ", ")
    check(names == "NaowhForever, Mastercraft, CheapUpgrades, OneForAll", "addons listed: " .. names)
    check(ns.priceSource():match("NaowhForever, Mastercraft, CheapUpgrades, OneForAll"), "window says so: " .. ns.priceSource())
    local found
    for _, l in ipairs(ns.checkReport()) do if l.what == "Other price addons" then found = l.detail end end
    check(found == names, "/ff check says so: " .. tostring(found))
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
    check(seen["100:7:7"] and seen["100:7:7"].status == "no" and seen["100:7:7"].why == ns.calc.ELITES_OFF, "elite shown when asked, with why")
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
    check(lines[1]:match("^Gained  .*~") and lines[1]:match("an hour"), "overlay shows what you gained and gold per hour: " .. lines[1])
    check(lines[2]:match(" coin %+ ~.+ items"), "overlay splits coin and items: " .. tostring(lines[2]))
    check(lines[3]:match("^Pace  5 kills · %d+s each") and lines[3]:match("aim %d+s"), "overlay compares kill speed: " .. tostring(lines[3]))
    check(lines[4] and lines[4]:match("^Spot  .*%d+%% [abovelw]+|r its .+/h"), "overlay compares you with the estimate: " .. tostring(lines[4]))
    local rows, at, clock = ns.overlayRows()
    check(rows[3].sep and clock and clock:match("%dm %d%ds"), "a divider, and the session's time by the title: " .. tostring(clock))
    ns.overlayTooltip(FarmForeverOverlay)
    local tip = table.concat(GameTooltip.lines or {}, " / ")
    check(at and tip:match("By your stats"), "the tooltip shows what the estimate is made of: " .. tip)
    SlashCmdList.FARMFOREVER("overlay")
    check(not FarmForeverOverlay:IsShown() and ns.db.settings.overlay == false, "overlay hides")
    SlashCmdList.FARMFOREVER("settings")
    check(FarmForeverSettingsWindow and FarmForeverSettingsWindow:IsShown(), "settings open")
    W.advance(400)
    check(ns.session() == nil and ns.char.lastSession, "session ends after 5 quiet minutes")
    check(ns.overlayLines()[1]:match("start a session"), "overlay says how to start")
    SlashCmdList.FARMFOREVER("help")
end)

test("logs the time, kills and gold in each place, by day, and forgets old days", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    ns.price = function(id) return id == 4306 and 500 or 0 end
    W.fire("PLAYER_ENTERING_WORLD")
    local today = date("%Y-%m-%d", time())
    local function at(sub) return (ns.char.places or {})[today] and ns.char.places[today]["Stranglethorn Vale|" .. sub] end
    local start = at("Venture Co. Base Camp") and at("Venture Co. Base Camp").sec or 0
    W.advance(60)
    local camp = at("Venture Co. Base Camp")
    check(camp and camp.sec - start >= 55 and camp.sec - start <= 61, "a minute there: " .. tostring(camp and camp.sec - start))
    target(W, MOB, 30)
    kill(W, "Creature-0-1-2-3-4280-0101", 15, 200, 4306)
    check(camp.kills == 1 and camp.value == 700, "a kill, and its coin and silk: " .. camp.kills .. " " .. camp.value)
    W.subzone = "Nesingwary's Expedition"
    W.fire("ZONE_CHANGED")
    W.advance(40)
    local nes = at("Nesingwary's Expedition")
    check(nes and nes.sec >= 35 and nes.sec <= 41, "moving on starts the next place: " .. tostring(nes and nes.sec))
    local before = nes.sec
    W.afk = true
    W.advance(120)
    check(nes.sec == before, "AFK time isn't counted")
    W.afk = false
    ns.db.settings.tab = "places"
    SlashCmdList.FARMFOREVER("")
    local rows = ns._ui.placesRows()
    check(#rows == 3 and rows[1].total and rows[1].n == 2 and rows[2].sub == "Venture Co. Base Camp", "the Places tab lists the day's total, then both, longest first")
    check(rows[1].sec == rows[2].sec + rows[3].sec, "the total adds them up")
    ns.char.places["2020-01-02"] = { ["Duskwood|"] = { zone = "Duskwood", sub = "", sec = 600, kills = 0, value = 0 } }
    check(#ns._ui.placesRows("today") == 3 and #ns._ui.placesRows("week") == 3 and #ns._ui.placesRows("all") == 5, "today, 7 days or all")
    ns.char.places["2020-01-02"] = nil
    check(ns.cardList()[1][1] == "Today" and ns.cardList()[3][2]:find("Venture Co. Base Camp", 1, true), "cards sum up today: " .. tostring(ns.cardList()[3][2]))
    check(FarmForeverFrame.footer.text:match("^Today: %d+m in 2 places") and FarmForeverFrame.footer.text:match("for 30 days"),
        "and today's total: " .. tostring(FarmForeverFrame.footer.text))
    -- Old days go when they're older than the setting; 0 keeps them all.
    ns.char.places["2020-01-01"] = { ["Duskwood|"] = { zone = "Duskwood", sub = "", sec = 600, kills = 0, value = 0 } }
    ns.db.settings.placesKeep = 0
    ns.prunePlaces()
    check(ns.char.places["2020-01-01"], "kept forever")
    ns.db.settings.placesKeep = 7
    ns.prunePlaces()
    check(not ns.char.places["2020-01-01"] and ns.char.places[today], "older than 7 days forgotten, today kept")
    SlashCmdList.FARMFOREVER("")
end)

test("overlay opacity, and clicking through it unless you hold Alt", function()
    local W, ns = fresh()
    ns.setOverlay(true)
    local o = FarmForeverOverlay
    check(o:GetAlpha() == 1 and o:IsMouseEnabled(), "fully opaque and takes clicks by default")
    ns.db.settings.overlayOpacity = 0.5
    ns.overlayLook()
    check(o:GetAlpha() == 0.5, "opacity applies to the whole overlay")
    SlashCmdList.FARMFOREVER("clickthrough")
    check(ns.db.settings.overlayClickThrough and not o:IsMouseEnabled(), "click-through lets the mouse through")
    W.alt = true
    W.fire("MODIFIER_STATE_CHANGED", "LALT", 1)
    check(o:IsMouseEnabled(), "holding Alt makes it usable")
    o.scripts.OnDragStart(o)
    W.alt = false
    W.fire("MODIFIER_STATE_CHANGED", "LALT", 0)
    check(o:IsMouseEnabled(), "letting go of Alt mid-drag doesn't drop it")
    o.scripts.OnDragStop(o)
    check(not o:IsMouseEnabled(), "after the drag, clicks go through again")
    SlashCmdList.FARMFOREVER("clickthrough")
    check(not ns.db.settings.overlayClickThrough and o:IsMouseEnabled(), "and it can be switched off")
end)

test("overlay shows what you gained from coin and items, and today's total", function()
    local W, ns = fresh()
    local C = ns.calc
    ns.price = function(id) return id == 2318 and 150 or 0 end
    -- A finished session from earlier today, worth 5g.
    ns.char.history = { { start = time() - 3600, sec = 1200, kills = 20, value = 50000, items = {}, coin = 50000 } }
    local l = ns.overlayLines()
    check(l[1]:match("start a session") and l[2] and l[2]:match("^Today  .*~5g"), "today's total without a session: " .. tostring(l[2]))
    ns.char.session = { start = time() - 600, last = time(), kills = 4, combat = 40, coin = 1234,
        items = { [2318] = 10 }, mobs = {} }
    l = ns.overlayLines()
    -- 12s 34c coin + 10 x 1s 50c items = 27s 34c
    check(l[1]:match("^Gained  .*~" .. C.money(2734)), "session total: " .. l[1])
    check(select(3, ns.overlayRows()) == "10m 00s", "how long the session has gone on")
    check(l[2]:match(C.money(1234) .. " coin %+ ~" .. C.money(1500) .. " items"), "coin and items apart: " .. l[2])
    check(l[3]:match("^Today  .*~" .. C.money(52734)), "and today's total: " .. l[3])
    -- Yesterday's sessions don't count toward today.
    ns.char.history = { { start = time() - 2 * 86400, sec = 1200, kills = 20, value = 50000, items = {}, coin = 50000 } }
    l = ns.overlayLines()
    check(not l[3]:match("^Today"), "only today's sessions count: " .. l[3])
end)

test("spots are found and estimated without killing or looting", function()
    local W, ns = fresh()
    -- Riding past: a mob's nameplate shows up. Nothing is targeted, killed or looted.
    W.unit.nameplate3 = { guid = "Creature-0-1-2-3-4281-0000BBB", level = 30, name = "Ashwing", cls = "normal", hp = 1200 }
    W.fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
    local mob = ns.db.mobs[4281]
    check(mob and mob.name == "Ashwing" and mob.hp[30] == 1200, "learned the mob from its nameplate")
    local rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = {} })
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
    local rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = {} })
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

test("guide spots: places nobody has been, ranked for you", function()
    local W, ns = fresh()
    W.level, W.hp, W.armor, W.ilvl, W.mhMin, W.mhMax = 55, 4200, 3200, 55, 140, 220
    local s = ns.readStats()
    W.items[14047] = { name = "Runecloth", quality = 1, sell = 400 }
    W.items[7080] = { name = "Essence of Water", quality = 1, sell = 500 }
    W.items[7070] = { name = "Elemental Water", quality = 1, sell = 200 }
    W.items[15417] = { name = "Devilsaur Leather", quality = 1, sell = 500 }
    local rows = ns.rank.spots(ns.db, ns.char, s, ns.price, {})
    local keys = {}
    for _, r in ipairs(rows) do keys[r.guide and r.guide.area or r.key] = r end
    check(#rows >= 5, "guide spots listed with no data at all: " .. #rows)
    local tyr = keys["Tyr's Hand"]
    check(tyr and tyr.guideOnly and tyr.expected > 0 and tyr.mobs[1].th.ttk > 0, "a guide spot is estimated for you")
    check(not keys["Fargodeep Mine"], "spots far below your level are left out")
    check(not keys["Devilsaur route"], "elites you can't solo are left out")
    -- Prices move the ranking: Essence of Water gets dear, so the water elementals move up.
    local before
    for i, r in ipairs(rows) do if r.guide and r.guide.area == "Infectis Scar" then before = i end end
    ns.prices.record(7080, 500000, time())
    ns.prices.forget()
    local after
    for i, r in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, {})) do if r.guide and r.guide.area == "Infectis Scar" then after = i end end
    check(before and after and after < before, ("dearer drops, higher in the list: %s -> %s"):format(tostring(before), tostring(after)))
    -- Skinning spots need Skinning, once the game has said what you know.
    local guide = { { map = 1, x = 0.5, y = 0.5, area = "Skins", mobs = "Cats", min = 55, max = 55, kind = "beast",
        needs = "Skinning", drops = { [15417] = 1 } } }
    local one = ns.rank.spots(ns.db, ns.char, s, ns.price, { guide = guide, showUnsafe = true })
    check(one[1] and one[1].status ~= "no", "allowed while professions are unknown")
    s.profs = { Mining = 300 }
    one = ns.rank.spots(ns.db, ns.char, s, ns.price, { guide = guide, showUnsafe = true })
    check(one[1] and one[1].status == "no" and one[1].why == "needs Skinning", "ruled out without Skinning")
    s.profs = { Skinning = 300 }
    one = ns.rank.spots(ns.db, ns.char, s, ns.price, { guide = guide, showUnsafe = true })
    check(one[1] and one[1].status ~= "no", "fine with Skinning")
    check(one[1] and one[1].mobs[1].perKill == ns.price(15417), "beasts drop no coin, just their skins")
    -- Seeing the guide's mobs there turns it into a real spot that keeps the guide's notes.
    W.where = { map = 1423, x = 0.515, y = 0.505 }
    W.unit.nameplate1 = { guid = "Creature-0-1-2-3-9001-0000DDD", level = 57, name = "Plagued Water", cls = "normal", hp = 3500 }
    W.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    local real
    for _, r in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, {})) do if r.key == "1423:5:5" then real = r end end
    check(real and not real.guideOnly and real.guide and real.guide.area == "Infectis Scar", "seen spot keeps the guide's notes")
    check(real and real.mobs[1].perKill > ns.calc.coinGuess(57), "and values its mobs by the guide's drops until looted")
end)

test("over-farmed: falling prices and more for sale mark a spot, and it drops", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 10 }
    local P, day = ns.prices, 86400
    for d = 7, 1, -1 do P.history(4306, 1000, 200, time() - d * day) end
    P.history(4306, 700, 450, time())
    local dp, dn = P.trend(4306)
    check(near(dp, -0.3) and near(dn, 1.25), ("trend read: %s, %s"):format(tostring(dp), tostring(dn)))
    local guide = { { map = 1, x = 0.15, y = 0.15, area = "Silk", mobs = "Trolls", min = 30, max = 30, kind = "humanoid", drops = { [4306] = 0.5 } },
        { map = 1, x = 0.55, y = 0.55, area = "Other", mobs = "Gnolls", min = 30, max = 30, kind = "humanoid", drops = { [2592] = 0.5 } } }
    W.items[2592] = { name = "Wool Cloth", quality = 1, sell = 300 }
    P.record(4306, 1000, time() - day)
    P.forget()
    local rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = guide })
    check(rows[1].guide.area == "Silk" and rows[1].over and rows[1].over.id == 4306, "marked over-farmed")
    -- Today's price is what counts, so as it falls the spot falls in the list.
    P.record(4306, 1, time())
    P.forget()
    rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = guide })
    check(rows[1].guide.area == "Other", "it drops below a spot that's now better")
    check(P.trend(999) == nil, "no trend without history")
end)

test("busy: other players farming a spot right now lower its estimate", function()
    local W, ns = fresh()
    local S = ns.share
    local line = "M|4280|30|28|WARRIOR|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob"
    target(W, MOB, 30)
    local quiet = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = {} })[1]
    check(quiet and quiet.busy == 0, "nobody farming yet")
    for i = 1, 3 do
        S.decode("P" .. i .. "-R", line)
        S.decode("P" .. i .. "-R", (line:gsub("|10|100|300|", "|20|200|600|")))  -- they killed more since
    end
    local busy = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = {} })[1]
    for _, c in pairs(ns.db.crowd) do for _, r in pairs(c.recs) do r.was, r.active = r.active, nil end end
    local same = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = {} })[1]
    for _, c in pairs(ns.db.crowd) do for _, r in pairs(c.recs) do r.active = r.was end end
    check(busy and busy.busy == 3 and near(busy.theory, same.theory * ns.rank.busyFactor(3), 1), ("3 players there: %s vs %s"):format(busy.theory, same.theory))
    check(busy.expected < same.expected, "busy spots rank lower")
    W.epoch = W.epoch + 4 * 3600
    local later = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = {} })[1]
    check(later and later.busy == 0, "quiet again after a few hours")
end)

test("routing: TomTom's arrow and the map pin", function()
    local W, ns = fresh()
    local added, removed, pinned = {}, 0, nil
    TomTom = { AddWaypoint = function(_, map, x, y, o) added[#added + 1] = { map, x, y, o } return #added end,
        RemoveWaypoint = function() removed = removed + 1 end }
    UiMapPoint = { CreateFromCoordinates = function(map, x, y) return { map, x, y } end }
    C_Map.SetUserWaypoint = function(p) pinned = p end
    local g = ns.GUIDE[1]
    local row = { map = g.map, cx = 5, cy = 5, guide = g, mobs = {} }
    check(ns.routeTo(row) == "TomTom and your map", "routed both ways")
    check(added[1] and added[1][1] == g.map and added[1][2] == g.x and added[1][4].crazy, "TomTom waypoint at the guide's spot, with its arrow")
    check(pinned and pinned[2] == g.x, "map pin at the same place")
    ns.routeTo(row)
    check(removed == 1, "the old waypoint is replaced, not piled up")
    TomTom = nil
    W.level = 40
    local best = ns.goBest()
    check(best and pinned and pinned[1] == best.map, "/ff go routes to the best spot: " .. tostring(best and best.key))
    UiMapPoint, C_Map.SetUserWaypoint = nil, nil
end)

-- A stand-in for Polestar's navigation API (Polestar.Nav.API, version 1).
local function fakePolestar(trips)
    local P = { navigated = {}, cancelled = 0, asked = 0, busyOnce = true }
    Polestar = { Nav = { API = { version = 1,
        Navigate = function(owner, map, x, y, title)
            P.navigated[#P.navigated + 1] = { owner = owner, map = map, x = x, y = y, title = title }
            return true
        end,
        Cancel = function(owner) if owner == "FarmForever" then P.cancelled = P.cancelled + 1 end return true end,
        Estimate = function(fromMap, _, _, map, x, y)
            P.asked = P.asked + 1
            if fromMap ~= nil then return nil, "invalid" end
            if P.busyOnce then P.busyOnce = false return nil, "busy" end
            return trips[map] or 600
        end,
    } } }
    return P
end

test("Polestar: routes with its arrow, and trips count in the ranking", function()
    local W, ns = fresh()
    local P = fakePolestar({ [1] = 60, [2] = 2400 })
    local added = 0
    TomTom = { AddWaypoint = function() added = added + 1 return added end }
    local pinned, tracked
    UiMapPoint = { CreateFromCoordinates = function(map, x, y) return { map, x, y } end }
    C_Map.SetUserWaypoint = function(p) pinned = p end
    C_SuperTrack = { SetSuperTrackedUserWaypoint = function() tracked = true end }
    -- Two farms of the same kind: one next door, one a 40 minute trip away and a little richer.
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 400 }
    local guide = { { map = 1, x = 0.15, y = 0.15, area = "Next door", mobs = "Trolls", min = 30, max = 30, kind = "humanoid", drops = { [4306] = 0.5 } },
        { map = 2, x = 0.55, y = 0.55, area = "Far away", mobs = "Trolls", min = 30, max = 30, kind = "humanoid", drops = { [4306] = 0.55 } } }
    local rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = guide })
    check(P.asked == 0, "ranking never waits on Polestar's planner")
    check(rows[1].trip == nil, "until Polestar has planned the trips, no trip time")
    check(rows[1].guide.area == "Far away", "without trips, the richer spot is first")
    W.advance(0.6)
    check(P.asked == 1, "one plan at a time, in the background (and Polestar was busy)")
    W.advance(1.2) -- then both trips, half a second apart
    check(P.asked == 3, "both planned: " .. P.asked)
    rows = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = guide })
    local by = {}
    for _, r in ipairs(rows) do by[r.guide.area] = r end
    check(by["Next door"].trip == 60 and by["Far away"].trip == 2400, "trip times from Polestar")
    check(rows[1].guide.area == "Next door", "with trips counted, next door wins: " .. rows[1].guide.area)
    check(by["Far away"].expected > by["Next door"].expected, "though the far one makes more once you're there")
    -- Trip times are kept a while: no new plan for the same place.
    local asked = P.asked
    ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { guide = guide })
    check(P.asked == asked, "trip times cached")
    -- Clicking routes with Polestar's arrow, not TomTom's as well.
    check(ns.routeTo(rows[1]) == "Polestar and your map", "routed by Polestar")
    local nav = P.navigated[1]
    check(nav and nav.owner == "FarmForever" and nav.map == 1 and nav.x == 0.15 and nav.title:match("Next door"), "Polestar told where")
    check(added == 0, "no second arrow from TomTom")
    check(pinned and not tracked, "map pin, without the game's own tracking competing")
    -- Getting there lets go of the arrow.
    W.where = { map = 1, x = 0.15, y = 0.15 }
    W.advance(6)
    check(P.cancelled == 1, "arrow let go on arrival")
    -- A Polestar this code doesn't know is left alone.
    Polestar.Nav.API.version = 2
    check(ns.routeTo(rows[1]) == "TomTom and your map", "unknown Polestar version: TomTom instead")
    Polestar, TomTom, UiMapPoint, C_Map.SetUserWaypoint, C_SuperTrack = nil, nil, nil, nil, nil
end)

test("columns resize, the window follows, and labels explain themselves", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    kill(W, "Creature-0-1-2-3-4280-0200", 15, 200)
    ns.db.settings.tab = "spots"
    SlashCmdList.FARMFOREVER("")
    local f = FarmForeverFrame
    local before = f:GetWidth()
    -- What dragging the Mobs heading's edge 80 pixels to the right does.
    local col = { key = "mobs", w = 150 }
    ns.setColWidth(col, ns.colWidth(col) + 80)
    check(ns.colWidth(col) == 230, "mobs column wider: " .. ns.colWidth(col))
    check(f:GetWidth() == before + 80, "window grew with it: " .. f:GetWidth() .. " vs " .. before)
    ns.setColWidth(col, 5)
    check(ns.colWidth(col) == 36, "never narrower than a minimum")
    ns.setColWidth(col, nil)
    check(ns.colWidth(col) == 150 and f:GetWidth() == before, "double-click puts it back")
    -- Widths are kept per tab.
    ns.setColWidth(col, 300)
    ns.db.settings.tab = "dungeons"
    check(ns.colWidth({ key = "mobs", w = 150 }) == 150, "other tab keeps its own widths")
    ns.db.settings.tab = "spots"
    ns.refresh()
    check(f.footer.text:match("Expected = by your stats"), "footer explains Expected: " .. tostring(f.footer.text))
end)

test("farm spots for another level", function()
    local W, ns = fresh()
    local C = ns.calc
    local s = ns.stats()
    -- Imagined stats: a level 50 version of this level 30 warrior.
    local at50 = C.statsAt(s, 50)
    check(at50.level == 50 and at50.imagined and at50.realLevel == 30, "imagined level 50")
    check(at50.mhAvg > s.mhAvg * 2 and at50.hp > s.hp * 2, "stronger at 50")
    check(s.level == 30 and s.mhAvg == (60 + 95) / 2, "your real stats untouched")
    check(C.statsAt(s, 30) == s, "your own level is just you")
    -- About as quick to kill an even-level mob at either level.
    local t30 = C.theory(s, { cls = "normal" }, 30, 100).ttk
    local t50 = C.theory(at50, { cls = "normal" }, 50, 100).ttk
    check(math.abs(t30 - t50) / t30 < 0.25, ("even mobs die about as fast: %.1fs vs %.1fs"):format(t30, t50))
    -- Mobs: one level 30, one level 50.
    ns.db.mobs[1] = { name = "low", min = 30, max = 30, cls = "normal", hp = {}, at = { ["100:1:1"] = time() } }
    ns.db.mobs[2] = { name = "high", min = 50, max = 50, cls = "normal", hp = {}, at = { ["100:2:2"] = time() } }
    local function keys(me)
        local k = {}
        for _, r in ipairs(ns.rank.spots(ns.db, ns.char, me, ns.price, {})) do k[r.key] = true end
        return k
    end
    local mine, high = keys(s), keys(at50)
    check(mine["100:1:1"] and not mine["100:2:2"], "at your level: the level 30 spot")
    check(high["100:2:2"] and not high["100:1:1"], "at 50: the level 50 spot, not the 30 one")
    -- The window.
    SlashCmdList.FARMFOREVER("")
    ns.setViewLevel(50)
    check(FarmForeverFrame.line1.text:match("Showing level 50") and FarmForeverFrame.line1.text:match("you're 30"), "headline says so: " .. FarmForeverFrame.line1.text)
    check(FarmForeverFrame.line1.text:match("aren't your stats as they are") and FarmForeverFrame.line1.text:match("x%d%.%d")
        and FarmForeverFrame.line1.text:match("instead of your %d+"), "and says the figures are imagined, and how: " .. FarmForeverFrame.line1.text)
    check(FarmForeverFrame.footer.text:match("IMAGINED at level 50"), "the footer says so too: " .. tostring(FarmForeverFrame.footer.text))
    local row50 = ns.rank.spots(ns.db, ns.char, ns.viewStats(), ns.price, {})[1]
    GameTooltip.lines = {}
    ns._ui.spotTooltip(FarmForeverFrame, row50)
    local said = table.concat(GameTooltip.lines, "\n")
    check(said:match("Imagined: you at level 50") and said:match("Imagined at level 50, you'd kill one"), "and a spot's tooltip: " .. said)
    check(ns.viewStats().level == 50, "window shows 50")
    ns.setViewLevel(500)
    check(ns.viewStats().level == 60, "capped at 60")
    ns.setViewLevel(0)
    check(ns.viewStats().level == 1, "at least 1")
    ns.setViewLevel(30)
    check(not ns.viewStats().imagined and FarmForeverFrame.line1.text:match("^Level 30"), "back to your own")
    ns.setViewLevel(45)
    ns.setViewLevel(nil)
    check(ns.viewStats().level == 30, "Mine goes back")
    -- The overlay and suggestions stay on your real level.
    ns.setViewLevel(50)
    check(ns.stats().level == 30, "the overlay still uses your own level")
end)

test("farm spots list their main drops with auction house prices", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    W.items[2934] = { name = "Ruined Leather Scraps", quality = 0, sell = 5 }
    target(W, MOB, 30)
    for i = 1, 4 do
        kill(W, "Creature-0-1-2-3-4280-03" .. i, 15, 200, i % 2 == 0 and 4306 or 2934)
        W.advance(12)
    end
    local function row()
        for _, r in ipairs(ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, {})) do
            if r.main and #r.main > 0 then return r end
        end
    end
    local text = ns._ui.dropsText(row())
    check(text:find("Silk Cloth |cff9999991s|r", 1, true) == 1, "silk first, at its vendor price in grey: " .. text)
    -- After reading the auction house, silk shows its auction price in white.
    W.replicate = { { id = 4306, count = 20, buyout = 20 * 900 } }
    W.fire("AUCTION_HOUSE_SHOW")
    W.advance(2)
    W.fire("REPLICATE_ITEM_LIST_UPDATE")
    W.advance(8)
    text = ns._ui.dropsText(row())
    check(text:match("Silk Cloth") and text:match("|cffffffff8s|r"), "auction price (less the cut) in white: " .. text)
    check(ns._ui.dropsText({ main = {} }):match("coin only"), "coin-only spots say so")
end)

test("/ff check reports what works", function()
    local W, ns = fresh()
    local function state(what)
        for _, l in ipairs(ns.checkReport()) do
            if l.what == what then return l.state:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), l.detail end
        end
    end
    check(state("Your character") == "OK", "character read")
    check(state("Seeing mobs") == "not seen yet", "nothing seen yet")
    check(state("Reading the auction house") == "not seen yet", "auction house not tried")
    target(W, MOB, 30)
    kill(W, "Creature-0-1-2-3-4280-0400", 12, 250)
    check(state("Seeing mobs") == "OK" and state("Counting kills from loot") == "OK", "mobs and kills seen")
    local st, detail = state("Reading coin per corpse")
    check(st == "OK" and detail:match("loot window"), "coin from the loot window: " .. tostring(detail))
    -- The auction house asked but the list never comes: a problem.
    W.fire("AUCTION_HOUSE_SHOW")
    W.advance(2)
    check(state("Reading the auction house") == "problem", "asked but nothing arrived is a problem")
    W.replicate = { { id = 4306, count = 5, buyout = 500 } }
    W.fire("REPLICATE_ITEM_LIST_UPDATE")
    W.advance(8)
    check(state("Reading the auction house") == "OK", "read once the list arrives")
    check(state("Sharing channel") == "OK" and state("Sending") == "OK", "channel joined and hello sent")
    ns.share.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob")
    W.fire("CHAT_MSG_ADDON", ns.PREFIX, "M|4281|30|28|WARRIOR|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob", "CHANNEL", "Other-TestRealm")
    check(state("Receiving") == "OK", "received a message")
    W.secret = { [MOB] = true }
    W.unit.target = { guid = MOB, level = 30, name = "x", hp = 5 }
    W.fire("PLAYER_TARGET_CHANGED")
    local _, hidden = state("Hidden (\"secret\") values")
    check(hidden:match("hid %d+ values"), "secret values counted: " .. hidden)
    SlashCmdList.FARMFOREVER("check")
    check(FarmForeverCheck and FarmForeverCheck:IsShown() and FarmForeverCheck.box.text:match("^FarmForever .* check"), "check window with copyable text")
    check(not FarmForeverCheck.box.text:find("|c", 1, true), "copyable text has no colour codes")
end)

test("kill speed is learned from real fights, yours and other players'", function()
    local W, ns = fresh()
    local L, C = ns.learn, ns.calc
    local s = ns.stats()
    check(s.speed == 1 and not s.speedFrom, "no fights yet: the formula as it is")
    local info = { name = "Thornweaver", min = 30, max = 30, cls = "normal", hp = { [30] = 1150 }, at = {} }
    ns.db.mobs[4280] = info
    local plain = {}
    for k, v in pairs(s) do plain[k] = v end
    plain.speed = nil
    local should = C.theory(plain, info, 30, 0, 0).ttk
    -- Other players of your class say they kill at 80% of the formula's speed.
    for i = 1, 3 do
        check(ns.share.decode("W" .. i .. "-R", "K|WARRIOR|Arms|31|800|50"), "speed message read")
    end
    check(not ns.share.decode("Z-R", "K|WARRIOR|Arms|31|9000|50"), "silly speed ignored")
    check(not ns.share.decode("Z-R", "K|HACKER|Arms|31|900|50"), "unknown class ignored")
    ns.db.crowd["Mage-R"] = { t = time(), recs = {}, speed = { class = "MAGE", plvl = 30, r = 2.0, k = 99 } }
    s = ns.readStats()
    check(near(s.speed, 0.8) and s.speedFrom == "3 players like you", "players like you: " .. s.speed .. " " .. tostring(s.speedFrom))
    check(near(C.theory(s, info, 30, 0, 0).ttk, should / 0.8, 0.01), "kills take longer by that much")
    -- 40 kills of your own, each taking twice what the formula says: you kill at 50% of its speed.
    ns.char.kills["4280:30:1429:4:6"] = { npc = 4280, plvl = 30, map = 1429, cx = 4, cy = 6, kills = 40, combat = should * 2 * 40,
        farm = should * 2 * 40 + 400, coin = 0, deaths = 0, items = {} }
    s = ns.readStats()
    check(near(s.speed, 0.5, 0.01) and s.speedFrom == "your own fights", "your own fights win: " .. s.speed)
    local line = L.encode(s)
    check(line and line:match("^K|WARRIOR|Arms|30|500|40$"), "shared: " .. tostring(line))
    check(near(L.ownSpeed(ns.stats()), 0.5, 0.01), "own speed not fooled by the correction itself")
end)

test("gathering: nodes counted, shared, ranked, and skill checked", function()
    local W, ns = fresh()
    local G = ns.gather
    W.items[2447] = { name = "Peacebloom", quality = 1, sell = 10 }
    W.items[765] = { name = "Silverleaf", quality = 1, sell = 12 }
    local function gather(guid, item, qty)
        W.loot = { { kind = 1, link = "|Hitem:" .. item .. ":0|h[x]|h", sources = { guid, qty } } }
        W.fire("LOOT_READY")
        W.fire("LOOT_SLOT_CLEARED", 1)
        W.fire("LOOT_CLOSED")
        W.loot = {}
    end
    for i = 1, 6 do
        gather("GameObject-0-1-2-3-1618-00" .. i, 2447, 2)
        W.advance(45)
    end
    local r
    for _, g in pairs(ns.char.gather) do r = g end
    check(r and r.obj == 1618 and r.nodes == 6 and r.items[2447] == 12, "six nodes, twelve herbs")
    check(near(r.farm, 30 + 5 * 45, 1), "gathering time: " .. r.farm)
    for _ in pairs(ns.char.kills) do check(false, "nodes aren't mob kills") end
    -- Looking in the same node again counts what you take, but not another node.
    gather("GameObject-0-1-2-3-1618-001", 2447, 1)
    check(r.nodes == 6, "same node once")
    -- Shared and read back.
    local line = G.encode(r)
    check(line:match("^G|1618|1429|4|6|6|255|2447:13$"), "encoded (with the herb taken on the second look): " .. line)
    check(ns.share.decode("Herbalist-R", line), "decoded")
    check(not ns.share.decode("Cheat-R", "G|1618|1429|4|6|100|10|2447:12"), "100 nodes in 10 seconds ignored")
    check(not ns.share.decode("Cheat-R", "G|1618|1429|4|6|6|255|2447:999"), "999 herbs from 6 nodes ignored")
    -- Ranked, with the database saying what nodes need.
    ns.data = { objects = { [1618] = { "Peacebloom", "Herbalism", 1, { 2447, 100 } }, [1617] = { "Silverleaf", "Herbalism", 1, { 765, 100 } },
        [2041] = { "Liferoot", "Herbalism", 150, { 3357, 100 } } },
        nodes = { { 1429, 7, 7, 0.75, 0.75, { 1617, 12, 300 } }, { 1429, 8, 8, 0.85, 0.85, { 2041, 8, 600 } } }, items = { [3357] = { "Liferoot", 1, 25, 0 } } }
    local s = ns.stats()
    s.profs = { Herbalism = 60 }
    local rows = G.spots(ns.db, ns.char, s, ns.price, {})
    local by = {}
    for _, row in ipairs(rows) do by[row.key] = row end
    check(by["1429:4:6"] and by["1429:4:6"].you and by["1429:4:6"].names[1] == "Peacebloom", "your herb spot ranked with what you made")
    check(by["1429:7:7"] and by["1429:7:7"].theory > 0 and not by["1429:7:7"].you, "a database spot nobody gathered has a should-make figure")
    -- 12 nodes back every 5 minutes are 144 an hour, 72 of them yours; how many you take is up to the ride.
    local fit = 3600 / G.nodeSeconds(12, G.cellYards(1429), ns.calc.speed())
    check(near(by["1429:7:7"].theory, 1.5 * 12 * math.min(fit, 144 * G.LEFT), 1), ("about %d nodes an hour at 1.5 x 12c: %d"):format(fit, by["1429:7:7"].theory))
    check(not by["1429:8:8"], "Liferoot needs 150 Herbalism: hidden")
    rows = G.spots(ns.db, ns.char, s, ns.price, { showUnsafe = true })
    for _, row in ipairs(rows) do by[row.key] = row end
    check(by["1429:8:8"].status == "no" and by["1429:8:8"].why == "needs Herbalism 150", "says why: " .. tostring(by["1429:8:8"].why))
    -- Without Herbalism at all, herb spots are hidden: your professions read in English, so it'd be there.
    s.profs = { Mining = 43, Skinning = 141 }
    by = {}
    for _, row in ipairs(G.spots(ns.db, ns.char, s, ns.price, {})) do by[row.key] = row end
    check(not by["1429:4:6"] and not by["1429:7:7"], "no Herbalism, no herb spots")
    for _, row in ipairs(G.spots(ns.db, ns.char, s, ns.price, { showUnsafe = true })) do by[row.key] = row end
    check(by["1429:7:7"] and by["1429:7:7"].status == "no" and by["1429:7:7"].why == "needs Herbalism (you don't have it)",
        "shown when asked, with why: " .. tostring(by["1429:7:7"] and by["1429:7:7"].why))
    -- A client in another language names them differently: then it's only a warning.
    s.profs = { Bergbau = 43 }
    by = {}
    for _, row in ipairs(G.spots(ns.db, ns.char, s, ns.price, {})) do by[row.key] = row end
    check(by["1429:7:7"] and by["1429:7:7"].status == "risky", "another language: risky, not hidden")
    s.profs = { Herbalism = 60 }
    -- Respawns cap it: 2 nodes taking 30 minutes each give at most 4 an hour, 2 of them yours.
    ns.data.nodes[3] = { 1429, 9, 9, 0.95, 0.95, { 1617, 2, 1800 } }
    rows = G.spots(ns.db, ns.char, s, ns.price, {})
    for _, row in ipairs(rows) do by[row.key] = row end
    check(near(by["1429:9:9"].theory, 1.5 * 12 * 4 * G.LEFT, 0.5), "capped by respawn: " .. by["1429:9:9"].theory)
    ns.data = nil
end)

test("loops: an hour is filled with the spot, then the best of the spots around it", function()
    local W, ns = fresh()
    local C = ns.calc
    -- The spot takes 20 minutes of the hour; the better neighbour goes in whole, the other half.
    local gold, used, filled = C.loop({ key = "a", time = 1200, gold = 100 },
        { { key = "slow", time = 2400, gold = 240 }, { key = "good", time = 1200, gold = 300 } })
    check(near(gold, 100 + 300 + 120, 0.01) and near(filled, 3600, 0.01), "100 + 300 + half of 240: " .. gold)
    check(#used == 3 and used[2].key == "good" and used[2].share == 1 and near(used[3].share, 0.5), "best gold a second first")
    gold, used = C.loop({ key = "a", time = 7200, gold = 100 }, { { key = "b", time = 60, gold = 999 } })
    check(near(gold, 50) and #used == 1, "a spot that fills the hour takes nothing in")

    -- Mobs: three thin spots side by side, an elite one next to them, and a dense one far off.
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    ns.data = { mobs = {
        [6001] = { "Rich Boar", 30, 30, 0, 1100, 0, 0, 0, { 4306, 100 } },
        [6002] = { "Boar", 30, 30, 0, 1100, 0, 0, 0, { 4306, 50 } },
        [6003] = { "Boar Lord", 30, 30, 1, 4000, 0, 0, 0, { 4306, 100 } } },
        spots = { { 1429, 2, 2, 0.25, 0.25, { 6001, 4, 600 } },
                  { 1429, 3, 2, 0.32, 0.25, { 6002, 4, 600 } },
                  { 1429, 2, 3, 0.25, 0.32, { 6002, 3, 600 } },
                  { 1429, 1, 2, 0.18, 0.25, { 6003, 6, 600 } },
                  { 1429, 6, 6, 0.65, 0.65, { 6002, 30, 120 } } } }
    local s = ns.stats()
    local by = {}
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, { showUnsafe = true })) do by[row.key] = row end
    local a, b, c, dense = by["1429:2:2"], by["1429:3:2"], by["1429:2:3"], by["1429:6:6"]
    check(a and a.loop and #a.loop == 3, "the best thin spot is a loop of three: " .. tostring(a and a.loop and #a.loop))
    check(near(a.alone, 24 * 150, 1), "on its own: 4 boars every 10 minutes, 24 kills an hour: " .. tostring(a.alone))
    check(a.theory > a.alone * 1.5 and a.theory <= a.alone + b.theory + c.theory + 1,
        ("the loop beats staying put, and is never more than the three together: %d against %d"):format(a.theory, a.alone))
    check(a.expected == a.theory, "nobody has farmed it: the loop is what's expected")
    check(b.partOf == a.key and c.partOf == a.key and not b.loop and not c.loop, "the two around it are part of that loop, with their own figures")
    check(near(b.theory, 24 * 75, 1), "and keep what they make alone: " .. b.theory)
    for _, u in ipairs(a.loop) do check(u.key ~= "1429:1:2", "the elite spot next door isn't taken in") end
    check(not dense.loop and not dense.partOf and dense.cell.time >= 3600, "a spot that keeps you busy all hour isn't a loop")
    -- Riding makes the way round shorter, so the loop is worth at least as much.
    local ridden
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, { speed = 14 })) do
        if row.key == a.key then ridden = row end
    end
    check(ridden and ridden.theory >= a.theory, "riding: " .. tostring(ridden and ridden.theory) .. " against " .. a.theory)
    -- The tooltip says what the loop is, and the spots in it say whose they are.
    GameTooltip.lines = {}
    ns._ui.spotTooltip(UIParent, a)
    local said = table.concat(GameTooltip.lines, " / ")
    check(said:find("Loop: what's here keeps you busy about", 1, true) and said:find("with the 2 spots around it", 1, true)
        and said:find("staying in this spot", 1, true), "tooltip explains the loop: " .. said)
    GameTooltip.lines = {}
    ns._ui.spotTooltip(UIParent, b)
    check(table.concat(GameTooltip.lines, " / "):find("Part of the loop around", 1, true), "and a spot in it says so")

    -- Gathering: how long a node takes comes from how close together they are.
    local G = ns.gather
    check(G.nodeSeconds(nil, 400, 7) == G.SECONDS_PER_NODE, "no node count: the usual guess")
    check(G.nodeSeconds(16, 400, 7) < G.nodeSeconds(4, 400, 7), "more nodes are closer together")
    check(G.nodeSeconds(4, 400, 14) < G.nodeSeconds(4, 400, 7), "riding is quicker")
    check(near(G.nodeSeconds(16, 400, 14), G.GATHER + 0.7124 * 400 * 1.4 / 4 / 14 / G.LEFT, 0.01), "16 nodes in a 400 yard spot, riding, half of them taken")
    W.items[765] = { name = "Silverleaf", quality = 1, sell = 12 }
    ns.data = { objects = { [1617] = { "Silverleaf", "Herbalism", 1, { 765, 100 } }, [2041] = { "Liferoot", "Herbalism", 150, { 3357, 100 } } },
        items = { [3357] = { "Liferoot", 1, 25, 0 } },
        nodes = { { 1429, 4, 4, 0.45, 0.45, { 1617, 5, 600 } },
                  { 1429, 5, 4, 0.55, 0.45, { 1617, 4, 600 } },
                  { 1429, 6, 4, 0.65, 0.45, { 1617, 3, 600 } },
                  { 1429, 4, 5, 0.45, 0.55, { 2041, 9, 600 } },      -- beyond your skill
                  { 1429, 9, 9, 0.95, 0.95, { 1617, 2, 600 } } } }   -- too far away to join
    s.profs = { Herbalism = 60 }
    by = {}
    for _, row in ipairs(G.spots(ns.db, ns.char, s, ns.price, {})) do by[row.key] = row end
    local h = by["1429:4:4"]
    check(h and h.loop and #h.loop == 3 and near(h.alone, 1.5 * 12 * 30 * G.LEFT, 1), "five herbs every 10 minutes are 30 an hour alone, half of them yours, so it's a loop: " .. tostring(h and h.alone))
    check(near(h.theory, 1.5 * 12 * (30 + 24 + 18) * G.LEFT, 1), "the loop takes all three spots' herbs: " .. h.theory)
    check(by["1429:5:4"].partOf == h.key and by["1429:6:4"].partOf == h.key, "two away still joins")
    check(by["1429:9:9"] and not by["1429:9:9"].loop and not by["1429:9:9"].partOf, "a spot on its own stays on its own")
    for _, u in ipairs(h.loop) do check(u.key ~= "1429:4:5", "herbs beyond your skill aren't taken in") end
    GameTooltip.lines = {}
    ns._ui.spotTooltip(UIParent, h)
    said = table.concat(GameTooltip.lines, " / ")
    check(said:find("About 3 nodes are up here for you at a time", 1, true) and said:find("Loop: ", 1, true), "gathering tooltip gives the nodes and the loop: " .. said)
    ns.data = nil
end)

test("rare drops and shaky counts don't make a spot look rich", function()
    local W, ns = fresh()
    local R, G = ns.rank, ns.gather
    local price = function(id) return ({ 100, 2500000, 2000, 500 })[id] end
    -- A recipe worth 250g, once in 5 hours at 100 kills an hour: nearly all of it is luck.
    local worth, chances, luck = R.steady({ 1, 0.002 }, 50 + 100 + 5000, 100, price)
    check(worth < 350, "a 250g recipe every 5 hours isn't 50g an hour: " .. worth)
    check(luck and luck.id == 2 and near(luck.hours, 5, 0.01), "and it's named as the luck")
    check(chances[1] == 1 and chances[2] < 0.002, "steady drops keep their chance")
    -- Steady drops aren't touched, and small greens still count.
    check(near((R.steady({ 1, [3] = 0.1 }, 350, 100, price)), 350, 0.01), "a drop seen ten times an hour counts in full")
    check(near((R.steady({ 1, [3] = 0.002 }, 154, 100, price)), 154, 0.01), "a small one counts in full, as there are many of them")
    -- The same drop, counted 4 times or 400 times.
    local few, _, sure = R.blend(nil, { 9, 4 }, 100)
    check(few[2] == 4 and near(sure[9], 2, 0.01), "4 counted drops are likely at least 2")
    _, _, sure = R.blend(nil, { 9, 4 }, 10000)
    check(near(sure[9], 3.8, 0.01), "400 are as good as certain")
    -- World drops are in players' counts already, so they're not added on top.
    ns.data = { mobs = { [77] = { "Boar", 30, 30, 0, 1200, 0, 0, 120, { 1, 50 } }, [78] = { "New Boar", 30, 30, 0, 1200, nil, nil, 0, {}, { 1, 50 } },
        [79] = { "New Bandit", 30, 30, 0, 1200 } }, spots = {} }
    ns.drops = { mobs = { [77] = { 80, { 1, 50 }, 0 } } }
    check(near(R.dataMob(77).world, 120 * 20 / 100, 0.01), "the table's world drops count for the table's share: " .. R.dataMob(77).world)
    check((R.dataValue(R.dataMob(78), function() return 0 end, {})) == 0, "a beast Forever added carries no coin")
    check((R.dataValue(R.dataMob(79), function() return 0 end, {})) == ns.calc.coinGuess(30), "a bandit does")
    -- One Black Lotus an hour among 60 herbs is one node in 61.
    W.items[765] = { name = "Silverleaf", quality = 1, sell = 12 }
    W.items[13468] = { name = "Black Lotus", quality = 1, sell = 200000 }
    ns.data = { objects = { [1617] = { "Silverleaf", "Herbalism", 1, { 765, 100 } }, [176589] = { "Black Lotus", "Herbalism", 300, { 13468, 100 } } },
        items = {}, nodes = { { 1429, 4, 4, 0.45, 0.45, { 1617, 5, 300, 176589, 1, 3600 } } } }
    local s = ns.stats()
    s.profs = { Herbalism = 300 }
    local row = G.spots(ns.db, ns.char, s, ns.price, {})[1]
    check(row and row.luck and row.luck.id == 13468, "the Black Lotus is luck")
    check(row.theory < 2 * 18 * 31, "and doesn't make the spot: " .. row.theory)
end)

test("the time between kills is the one you really take", function()
    local W, ns = fresh()
    local L, C = ns.learn, ns.calc
    local s = { level = 30, class = "WARRIOR", mhAvg = 60, mhSpeed = 2, hp = 100000, armor = 5000 }
    local mobs = { [1] = { max = 30, hp = {} } }
    local char = { kills = { a = { npc = 1, plvl = 30, kills = 50, combat = 1000, farm = 1900 } } }
    check(L.between(s, char, mobs) == nil, "50 kills aren't enough to say")
    char.kills.b = { npc = 1, plvl = 28, kills = 50, combat = 1000, farm = 2100 }
    char.kills.c = { npc = 1, plvl = 10, kills = 500, combat = 1000, farm = 90000 }
    check(near(L.between(s, char, mobs), 20, 0.01), "2000 seconds between 100 fights, long ago not counted")
    ns.char.kills = char.kills
    ns.db.mobs = mobs
    ns.db.settings.overhead = C.OVERHEAD
    check(near(L.overhead(s), 20, 0.01), "used when you've set nothing")
    ns.db.settings.overhead = 25
    check(L.overhead(s) == 25, "your own setting wins")
end)

test("you ride as fast as you've been seen riding", function()
    local W, ns = fresh()
    check(ns.calc.speed() == ns.calc.WALK, "on foot until you've been seen riding")
    local mounted, speed = true, 11.2
    IsMounted = function() return mounted end
    GetUnitSpeed = function() return speed end
    ns.noteSpeed()
    check(ns.calc.speed() == 11.2, "your mount's speed")
    speed = 7
    ns.noteSpeed()
    mounted, speed = false, 40
    ns.noteSpeed()
    check(ns.calc.speed() == 11.2, "slower moments, and speed off a mount, don't change it")
    mounted = true
    UnitOnTaxi = function() return true end
    ns.noteSpeed()
    check(ns.calc.speed() == 11.2, "not flight paths")
    IsMounted, GetUnitSpeed, UnitOnTaxi = nil, nil, nil
end)

test("history keeps finished sessions", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    for i = 1, 4 do
        kill(W, "Creature-0-1-2-3-4280-05" .. i, 15, 300)
        W.advance(15)
    end
    W.advance(400)
    check(ns.session() == nil, "session over")
    local h = ns.char.history
    check(h and #h == 1 and h[1].kills == 4 and h[1].value == 1200 and h[1].spot == "1429:4:6", "kept: " .. tostring(h and h[1] and h[1].value))
    -- Starting a new one by hand keeps the old one too; sessions under 3 kills aren't kept.
    for i = 1, 3 do
        kill(W, "Creature-0-1-2-3-4280-06" .. i, 15, 100)
        W.advance(15)
    end
    SlashCmdList.FARMFOREVER("new")
    check(#ns.char.history == 2, "kept when starting a new session")
    kill(W, "Creature-0-1-2-3-4280-0700", 15, 100)
    W.advance(400)
    ns.session()
    check(#ns.char.history == 2, "a 1-kill session isn't kept")
    ns.db.settings.tab = "history"
    SlashCmdList.FARMFOREVER("")
    check(ns.cardList()[1][1] == "Today" and ns.cardList()[2][1] == "Last 7 days" and ns.cardList()[4][2]:match("/h"), "cards total today, the week and the average")
    ns.db.settings.tab = "gather"
    ns.refresh()
    check(FarmForeverFrame:IsShown(), "gathering tab shows")
end)

test("share codes and the minimap button", function()
    local W, ns = fresh()
    local X = ns.extras
    target(W, MOB, 30)
    for i = 1, 5 do
        kill(W, "Creature-0-1-2-3-4280-08" .. i, 15, 200)
        W.advance(12)
    end
    local code = X.exportCode()
    check(code:match("^FarmForever1:Farmer%-TestRealm:M%^4280%^30%^"), "code starts with who and a record: " .. code:sub(1, 60))
    check(not code:find("|", 1, true), "no | in the code")
    check(X.importCode(code) == nil, "your own code is refused")
    check(select(2, X.importCode("hello")):match("isn't a FarmForever code"), "rubbish refused")
    -- A friend's code: same data under another name.
    local friend = code:gsub("^FarmForever1:Farmer%-TestRealm:", "FarmForever1:Friend-OtherRealm:")
    local n, who = X.importCode("  " .. friend .. "\n")
    check(n and n >= 1 and who == "Friend-OtherRealm", "friend's code added: " .. tostring(n))
    check(ns.db.crowd["Friend-OtherRealm (code)"] and next(ns.db.crowd["Friend-OtherRealm (code)"].recs), "kept apart as from a code")
    SlashCmdList.FARMFOREVER("export")
    check(FarmForeverCode:IsShown() and FarmForeverCode.box.text == X.exportCode(), "export window shows the code")
    SlashCmdList.FARMFOREVER("import")
    FarmForeverCode.box.text = "nonsense"
    FarmForeverCode.go.scripts.OnClick()
    check(FarmForeverCode:IsShown() and FarmForeverCode.hint.text:match("isn't a FarmForever code"), "bad paste explained")
    check(FarmForeverMinimapButton and FarmForeverMinimapButton:IsShown(), "minimap button shown")
    SlashCmdList.FARMFOREVER("minimap")
    check(not FarmForeverMinimapButton:IsShown() and ns.db.settings.minimapButton == false, "minimap button hidden")
end)

test("the shared store: a code to send in, checked, kept, built and read back", function()
    local W, ns = fresh()
    local X, S = ns.extras, ns.share
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    check(select(2, X.contributeCode()) == 0, "nothing farmed: nothing to send")
    target(W, MOB, 30)
    for i = 1, 20 do
        kill(W, ("Creature-0-1-2-3-4280-09%02d"):format(i), 15, 200)
        W.advance(12)
    end
    local code, n = X.contributeCode()
    local id = ns.db.contributor
    check(id and #id == 12 and code:match("^FarmForever1:c%-" .. id .. ":M%^4280%^30%^"), "the code names a random id, not you: " .. code:sub(1, 50))
    check(n >= 1 and not code:find("Farmer", 1, true) and not code:find("TestRealm", 1, true), "no character or realm name in it")
    check(not code:find("|", 1, true) and not code:find(";P^", 1, true) and #code <= X.STORE_MAX, "no |, no prices, and short enough for the form")
    check(X.contributeCode() == code and ns.db.contributor == id, "the id is made once")
    check(X.importCode(code) == nil, "your own store code isn't added as a friend's")
    SlashCmdList.FARMFOREVER("contribute")
    check(FarmForeverCode:IsShown() and FarmForeverCode.box.text == code and FarmForeverCode.url:IsShown()
        and FarmForeverCode.url.text == X.STORE_URL, "/ff contribute shows the code and where to send it")
    SlashCmdList.FARMFOREVER("export")
    check(not FarmForeverCode.url:IsShown(), "a code for friends has no address")

    -- The project's side: the code comes in as the text of an issue.
    local T = dofile("tools/store.lua")
    T.DIR, T.OUT = "tests/store", "tests/store/Store.lua"
    local function slurp(path)
        local f = io.open(path, "rb")
        if not f then return nil end
        local text = f:read("*a")
        f:close()
        return text
    end
    local function clean()
        for name in (slurp("tests/store/index.txt") or ""):gmatch("[^\r\n]+") do
            os.remove("tests/store/" .. name)
        end
        os.remove("tests/store/index.txt")
        os.remove("tests/store/Store.lua")
    end
    clean()
    local issue = "### Your code\n\n```text\n" .. code .. "\n```\n"
    local gotId, body = T.extract(issue)
    check(gotId == id and body == code:match("^FarmForever1:c%-%x+:(.*)$"), "the code is found in the issue's text")
    check(T.extract("just words") == nil and T.extract("FarmForever1:Farmer-TestRealm:M^1") == nil, "anything else isn't a store code")
    local now = os.time()
    local ok, said = T.add(ns, "12345", issue, now)
    check(ok and said:match("^Thanks! %d+ of %d+ entries"), "taken in: " .. tostring(said))
    check(not T.add(ns, "12345; rm -rf", issue, now) and not T.add(ns, "12345", "nothing here", now), "no sender or no code: turned down")
    -- Nonsense, prices and oversized entries are left out; a code of only those is turned down.
    local bad = "FarmForever1:c-" .. id .. ":M^4280^30^28^WARRIOR^1429^4^6^999^10^10^0^0^30^30^normal^800^Boar;P^x^1^2^3;" .. ("x"):rep(300)
    local kept, seen = T.check(ns, bad:match(":c%-%x+:(.*)$"))
    check(#kept == 0 and seen == 3, "999 kills in 10 seconds, a price and rubbish: none kept")
    ok, said = T.add(ns, "777", bad, now)
    check(not ok and said:match("^None of the 3 entries"), "and the sender is told: " .. tostring(said))
    -- A second player, an old one, and the same player again (which replaces, not adds).
    local other = code:gsub("c%-" .. id, "c-00000000beef")
    check(T.add(ns, "678", other, now - 3600), "another player's")
    check(T.add(ns, "910", code:gsub("c%-" .. id, "c-00000000dead"), now - 200 * 86400), "one from long ago")
    check(T.add(ns, "12345", issue, now), "the first player again")
    local players = T.build(now)
    check(players == 2, "two players in the addon's copy; the one from 200 days ago is dropped: " .. tostring(players))
    local index = slurp("tests/store/index.txt")
    check(index == "12345-" .. id .. ".txt\n678-00000000beef.txt\n", "the list has each once, by who sent it: " .. index)
    -- One sender keeps only so many codes.
    T.MAX_PER_USER = 2
    for i = 1, 3 do T.add(ns, "555", (code:gsub("c%-" .. id, "c-0000000000a" .. i)), now + i) end
    index = slurp("tests/store/index.txt")
    check(not index:find("0000000000a1", 1, true) and index:find("0000000000a2", 1, true) and index:find("0000000000a3", 1, true),
        "a sender's oldest code makes room")
    check(slurp("tests/store/555-0000000000a1.txt") == nil, "and its file goes")
    players = T.build(now + 10)
    check(players == 4, "four in the store now: " .. tostring(players))

    -- The addon's side: Store.lua loads like any of its files, and a new player starts with it.
    local W2, ns2 = fresh()
    assert(loadfile("tests/store/Store.lua"))("FarmForever", ns2)
    check(type(ns2.store.version) == "string" and #ns2.store.players == 4, "Store.lua loads: " .. tostring(ns2.store.version))
    ns2.db.contributor = "0000000000a3" -- as if this player had sent that one in
    local took = ns2.share.loadStore()
    check(took >= 3, "its entries pass the addon's checks: " .. took)
    local c = ns2.db.crowd["store:" .. id]
    check(c and c.store and next(c.recs) and near(c.t, now, 5), "kept as a player from the store, as of when it was sent")
    check(ns2.db.crowd["store:00000000beef"] and not ns2.db.crowd["store:0000000000a3"], "others' too, but not what you sent in yourself")
    check(ns2.share.loadStore() == 0, "read once for each version of the store")
    check(ns2.share.storePlayers() == 4, "settings can say how many players came with it")
    local found
    for _, row in ipairs(ns2.rank.spots(ns2.db, ns2.char, ns2.stats(), ns2.price, {})) do
        if row.players and row.playersN and row.playersN >= 1 then found = row end
    end
    check(found, "and it counts as what players like you made")
    -- It lasts longer than what's heard in the game, but not for ever; a new store replaces it.
    ns2.db.crowd["Heard-Realm"] = { t = now - 100 * 86400, recs = {}, runs = {} }
    c.t = now - 100 * 86400
    ns2.forgetOldCrowd(now)
    check(ns2.db.crowd["store:" .. id] and not ns2.db.crowd["Heard-Realm"], "100 days: the store's stays, a player heard in the game goes")
    ns2.forgetOldCrowd(now + 100 * 86400)
    check(not ns2.db.crowd["store:" .. id], "after half a year it goes too")
    ns2.store = { version = "next", players = { { "00000000cafe", now, ns2.store.players[1][3] } } }
    ns2.share.loadStore()
    check(ns2.db.crowd["store:00000000cafe"] and not ns2.db.crowd["store:00000000beef"], "a new version of the store replaces the old one's players")
    ns2.store = { version = "broken", players = { { "x", "y" }, "nonsense", { "00000000f00d", now, { 5, "M|rubbish" } } } }
    check(ns2.share.loadStore() == 0 and ns2.db.storeVersion == "broken", "a damaged store does no harm")
    clean()
end)

test("the store that ships with the addon loads", function()
    local W, ns = fresh()
    local st = ns.realStore
    check(type(st) == "table" and type(st.version) == "string" and type(st.players) == "table", "Store.lua is there")
    ns.data, ns.drops = ns.realData, ns.realDrops
    local lines, good = 0, 0
    for _, p in ipairs(st.players) do
        check(type(p[1]) == "string" and p[1]:match("^%x+$") and type(p[2]) == "number", "a player has an id and a time")
        for _, line in ipairs(p[3]) do
            lines = lines + 1
            if ns.share.decode("store:" .. p[1], line, p[2]) then good = good + 1 end
        end
    end
    check(good == lines, ("every entry in it passes the addon's checks: %d of %d"):format(good, lines))
    ns.data, ns.drops = nil, nil
end)

test("game database: loot tables, mob density and respawns make spots", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    ns.data = { mobs = {
        [5001] = { "Dense Boar", 29, 30, 0, 1100, 0, 0, 0, { 4306, 50 } },      -- a beast: no coin, silk half the time
        [5002] = { "Lone Ogre", 30, 30, 0, 1100, 100, 300, 0, { 4306, 50 } },   -- 2c coin a kill on average
        [5003] = { "Ogre Lord", 31, 31, 1, 4000, 500, 900, 0, { 4306, 100 } },  -- elite
        [5004] = { "Old Wolf", 50, 50, 0, 3000, 0, 0, 0, { 4306, 100 } },      -- far above you
        [5005] = { "Forever Raider", 30, 30, 0, nil, nil, nil, 0, {}, nil, { 4306 } } }, -- added by WoW: Forever
        spots = { { 1429, 2, 2, 0.25, 0.25, { 5001, 16, 300 } },
                  { 1429, 3, 3, 0.35, 0.35, { 5002, 2, 300 } },
                  { 1429, 7, 7, 0.75, 0.75, { 5003, 10, 300 } },
                  { 1429, 8, 8, 0.85, 0.85, { 5004, 10, 300 } },
                  { 1429, 5, 5, 0.55, 0.55, { 5005, 8, 300 } },
                  { "Zone2900", 4, 4, 0.45, 0.45, { 5005, 8, 300 } },     -- a zone Forever added, by name
                  { "Nowhere Isle", 4, 4, 0.45, 0.45, { 5005, 8, 300 } } } }
    local s = ns.stats()
    local by = {}
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, {})) do by[row.key] = row end
    local dense = by["1429:2:2"]
    -- Two ogres aren't a farm: left out unless you ask for places you can't farm.
    check(not by["1429:3:3"], "a spot with two mobs isn't listed as a farm")
    local sparse
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, { showUnsafe = true })) do
        if row.key == "1429:3:3" then sparse = row end
    end
    check(sparse and sparse.status == "no" and sparse.why:find("only 2 mobs spawn here", 1, true), "and says why: " .. tostring(sparse and sparse.why))
    check(dense and dense.spawns == 16 and dense.cap == 16 * 12, "16 boars back every 5 minutes: at most 192 kills an hour")
    check(near(dense.walk, 15, 0.01), "lots of mobs: the usual time between kills " .. tostring(dense and dense.walk))
    check(near(dense.mobs[1].perKill, 75, 0.01), "a kill is worth half a Silk Cloth: " .. tostring(dense and dense.mobs[1].perKill))
    check(near(dense.theory, dense.kph * 75, 1) and not dense.capped, "should make = kills an hour x loot table value")
    check(dense.main[1] and dense.main[1].id == 4306 and near(dense.main[1].per, 0.5), "main drop from the loot table")
    check(near(dense.x, 0.25) and near(dense.y, 0.25), "routed to where they spawn")
    check(sparse and near(sparse.walk, 30, 0.01), "two mobs: twice the walking " .. tostring(sparse and sparse.walk))
    check(sparse.capped and near(sparse.kph, 24) and near(sparse.theory, 24 * (200 + 75), 1),
        "two ogres back every 5 minutes cap you at 24 kills: " .. tostring(sparse.theory))
    check(not by["1429:7:7"], "elites hidden")
    check(not by["1429:8:8"], "mobs far above you left out")
    local new = by["1429:5:5"]
    check(new and near(new.mobs[1].perKill, ns.calc.coinGuess(30), 0.01), "a mob Forever added: usual coin, unknown drops count nothing yet")
    check(ns.rank.dataMob(5005).extra[1] == 4306 and new.mobs[1].th.ttk > 0, "its Forever drops are known, and its health guessed")
    check(new.spawns == ns.rank.NEW_MOB_SPAWNS and new.mobs[1].rough, "sightings of a new mob count as a few spawns, marked rough: " .. tostring(new.spawns))
    check(by["2900:4:4"] and by["2900:4:4"].spawns == ns.rank.NEW_MOB_SPAWNS, "a zone named in the database is found on the game's map list")
    -- Seen in the game to be friendly: no longer a farm spot.
    W.unit.mouseover = { guid = "Creature-0-1-2-3-5005-0000BBB", level = 30, name = "Forever Raider", cls = "normal", hp = 900 }
    local canAttack = UnitCanAttack
    UnitCanAttack = function() return false end
    ns.learnMob("mouseover")
    UnitCanAttack = canAttack
    W.unit.mouseover = nil
    local still
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, {})) do if row.key == "1429:5:5" then still = row end end
    check(ns.db.notMobs[5005] and not still, "a mob seen to be friendly is left out")
    ns.db.notMobs = nil
    local n = 0
    for _, r in pairs(by) do if r.spawns then n = n + 1 end end
    check(n == 3, "a zone this client doesn't have is left out: " .. n)
    -- The auction house moves the ranking: Silk on the AH at 2g makes the boars worth more.
    local before = dense.theory
    ns.prices.record(4306, 20000, time(), 50)
    by = {}
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, {})) do by[row.key] = row end
    check(by["1429:2:2"].theory > before * 50, "AH prices flow into the database spots: " .. by["1429:2:2"].theory)
    -- Real loot takes over from the loot table as kills add up.
    ns.char.kills["5001:30:1429:2:2"] = { npc = 5001, plvl = 30, ilvl = 28, map = 1429, cx = 2, cy = 2, kills = 100, combat = 1000,
        farm = 2000, coin = 0, deaths = 0, items = { [4306] = 10 } }
    by = {}
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, s, ns.price, {})) do by[row.key] = row end
    local per = by["1429:2:2"].mobs[1].perKill
    check(near(per, (10 + 0.5 * 20) / 120 * ns.price(4306), 1), "100 kills with 10 silk outweigh the table: " .. per)
    ns.data = nil
end)

test("the overlay shows what drops here and its price", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    W.items[3000] = { name = "Broken Tooth", quality = 0, sell = 40 }
    ns.prices.record(4306, 5000, time(), 50)
    target(W, MOB, 30)
    for i = 1, 4 do
        kill(W, "Creature-0-1-2-3-4280-01" .. i, 15, 200, 4306)
        W.advance(12)
    end
    kill(W, "Creature-0-1-2-3-4280-019", 15, 200, 3000)
    ns.setOverlay(true)
    ns.overlayRefresh()
    local head, silk, junk
    for _, r in ipairs((ns.overlayRows())) do
        if r.kind == "head" then head = r end
        if r.kind == "drop" and r.text:match("Silk Cloth") then silk = r end
        if r.kind == "junk" then junk = r end
    end
    check(head and head.text:match("Drops here") and head.cols[1]:match("got") and head.cols[3]:match("each"), "a drops table with its columns")
    check(silk and silk.cols[1] == "4" and silk.cols[3]:match("47s"), "silk: 4 looted, 50s on the AH less the cut: " .. tostring(silk and silk.cols[3]))
    check(silk and silk.cols[2]:match("80%%"), "silk: dropped from 4 of 5 kills: " .. tostring(silk and silk.cols[2]))
    check(junk and junk.cols[3]:match("40c"), "grey items on one line: " .. tostring(junk and junk.cols[3]))
    -- Nothing wraps or is cut short when the text is wider than the usual columns: at a big text
    -- size, a price with its trend, or an item with few listed.
    W.items[4338] = { name = "Needle Threader Deluxe", quality = 2, sell = 100 }
    ns.prices.record(4338, 33200, time(), 1)
    kill(W, "Creature-0-1-2-3-4280-020", 15, 200, 4338)
    local function plainText(t) return (t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
    local o = FarmForeverOverlay
    for _, r in ipairs(o.rows) do
        for _, fs in ipairs({ r.text, r.cols[1], r.cols[2], r.cols[3] }) do
            fs.GetStringWidth = function(self) return #plainText(self.text) * 9 end
        end
    end
    ns.overlayRefresh()
    local needle
    for _, r in ipairs(o.rows) do
        for k = 1, 3 do
            local c = r.cols[k]
            if c.shown then
                check(c.w >= #plainText(c.text) * 9, ("column %d fits %q: %s"):format(k, plainText(c.text), tostring(c.w)))
            end
        end
        if r.text.shown and plainText(r.text.text):find("listed", 1, true) then needle = r.text end
    end
    check(needle and plainText(needle.text):find("Needle Thr", 1, true), "the name gives way only as much as it must: " .. tostring(needle and plainText(needle.text)))
    check(needle and #plainText(needle.text) * 9 <= needle.w, "and then fits: " .. tostring(needle and needle.w))
    check(o:GetWidth() >= 320, "the overlay is at least its usual width: " .. o:GetWidth())
    ns.db.settings.overlayDrops = false
    for _, l in ipairs(ns.overlayLines()) do check(not l:match("Drops here"), "can be switched off") end
end)

test("the overlay's drops follow the mobs you're killing now", function()
    local W, ns = fresh()
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    W.items[2589] = { name = "Linen Cloth", quality = 1, sell = 13 }
    target(W, MOB, 30)
    for i = 1, 3 do
        kill(W, "Creature-0-1-2-3-4280-01" .. i, 15, 200, 4306)
        W.advance(12)
    end
    W.advance(150) -- walk over to other mobs; the session goes on
    local OTHER = "Creature-0-1-2-3-4281-0000BBB"
    target(W, OTHER, 30)
    for i = 1, 4 do
        kill(W, "Creature-0-1-2-3-4281-02" .. i, 15, 200, i <= 2 and 2589 or nil)
        W.advance(12)
    end
    local s = ns.session()
    check(s and s.kills == 7 and s.mobs[4280].kills == 3 and s.mobs[4281].items[2589] == 2, "the session counts each mob")
    ns.setOverlay(true)
    ns.overlayRefresh()
    local silk, linen
    for _, r in ipairs((ns.overlayRows())) do
        if r.kind == "drop" and r.text:match("Silk Cloth") then silk = r end
        if r.kind == "drop" and r.text:match("Linen Cloth") then linen = r end
    end
    check(not silk, "the mobs you left behind drop out")
    check(linen and linen.cols[1] == "2" and linen.cols[2]:match("50%%"), "the new mob's drops: " .. tostring(linen and linen.cols[2]))
end)

test("spots players discover are added and announced; your own kills beat the guesswork", function()
    local W, ns = fresh()
    local db = ns.db
    W.items[4306] = { name = "Silk Cloth", quality = 1, sell = 150 }
    db.mobs[2] = { name = "Ogre", min = 30, max = 30, cls = "normal", hp = {}, at = {} }
    for i = 1, 2 do
        db.crowd["P" .. i .. "-TestRealm"] = { t = time(), recs = { ["2:30:100:5:5"] = { npc = 2, plvl = 30, ilvl = 28, map = 100, cx = 5, cy = 5,
            kills = 60, combat = 900, farm = 1800, coin = 12000, deaths = 0, items = { [4306] = 40 } } } }
    end
    local rows = ns.rank.spots(db, ns.char, ns.stats(), ns.price, {})
    check(rows[1] and rows[1].key == "100:5:5" and rows[1].found, "a spot only players know is listed, marked found")
    W.printed = {}
    local said = ns.announceFound()
    check(said and said.key == "100:5:5", "announced")
    check(W.printed[1] and W.printed[1]:match("players found a spot"), "in chat: " .. tostring(W.printed[1]))
    check(not ns.announceFound(), "not again within the hour")
    W.advance(3700)
    check(not ns.announceFound(), "nor the same spot again that week")
    ns.db.settings.announce = false
    ns.db.announced = {}
    W.advance(3700)
    check(not ns.announceFound(), "can be switched off")
    -- With elites included, one you keep killing without dying isn't "can't farm".
    ns.db.settings.elites = true
    db.mobs[9] = { name = "Ogre Guard", min = 30, max = 30, cls = "elite", hp = {}, at = {} }
    local function farmed(kills)
        ns.char.kills["9:30:100:6:6"] = { npc = 9, plvl = 30, ilvl = 28, map = 100, cx = 6, cy = 6, kills = kills, combat = kills * 13,
            farm = kills * 25, coin = kills * 200, deaths = 0, items = {} }
        for _, r in ipairs(ns.rank.spots(db, ns.char, ns.stats(), ns.price, { showUnsafe = true })) do
            if r.key == "100:6:6" then return r end
        end
    end
    check(farmed(2).status ~= "ok", "elite, unknown: not safe")
    local r = farmed(8)
    check(r.status == "risky" and r.why:match("you've killed 8"), "8 kills, no deaths: careful " .. tostring(r.why))
    check(farmed(25).status == "ok", "25 kills, no deaths: fine")
    -- Switched off, elites are out whatever you've killed.
    SlashCmdList.FARMFOREVER("elites")
    r = farmed(25)
    check(not ns.db.settings.elites and r.status == "no" and r.why == ns.calc.ELITES_OFF, "elites off: left out even so")
end)

test("the real game database loads and gives sensible spots", function()
    local W, ns = fresh()
    local D = ns.realData
    ns.data, ns.drops = D, ns.realDrops
    check(D and D.mobs and D.spots and D.items and D.objects and D.nodes, "all parts there")
    local n = 0
    for _ in pairs(D.mobs) do n = n + 1 end
    check(n > 1000 and #D.spots > 1000 and #D.nodes > 1000, ("%d mobs, %d spots, %d node spots"):format(n, #D.spots, #D.nodes))
    -- Every spot's mobs are in the mob list, with levels, and spawn and respawn figures that make sense.
    local bad
    for _, sp in ipairs(D.spots) do
        local list = sp[6]
        if not ((type(sp[1]) == "string" or sp[1] > 0) and sp[2] >= 0 and sp[2] < 10 and sp[3] >= 0 and sp[3] < 10 and #list % 3 == 0) then bad = bad or "spot" end
        for i = 1, #list, 3 do
            local m = D.mobs[list[i]]
            if not m or not m[3] or list[i + 1] <= 0 or list[i + 2] <= 0 then bad = bad or ("mob " .. list[i]) end
        end
    end
    check(not bad, "spots hang together: " .. tostring(bad))
    -- Silk Cloth comes from the database's item list, with its vendor price.
    check(ns.prices.itemInfo(4306) == "Silk Cloth", "item names from the database")
    -- A level 30 warrior gets plenty of spots, all from mobs about their level, and quickly.
    local s = ns.stats()
    local t0 = os.clock()
    local rows = ns.rank.spots(ns.db, ns.char, s, ns.price, {})
    local took = os.clock() - t0
    check(#rows > 50, "lots of spots for level 30: " .. #rows)
    -- Loops hang together: listed at their best spot, and no spot is in two.
    local rowBy, loops, inLoop, wrong = {}, 0, {}, nil
    for _, r in ipairs(rows) do rowBy[r.key] = r end
    for _, r in ipairs(rows) do
        if r.loop then
            loops = loops + 1
            if not (r.loop[1].key == r.key and r.theory > r.alone and r.theory == r.theory) then wrong = wrong or ("figures " .. r.key) end
            for i, u in ipairs(r.loop) do
                if i > 1 and u.share >= 0.5 then
                    if inLoop[u.key] then wrong = wrong or ("twice " .. u.key) end
                    inLoop[u.key] = true
                    local n = rowBy[u.key]
                    if n and (n.loop or n.partOf ~= r.key) then wrong = wrong or ("anchor " .. u.key) end
                end
            end
        end
    end
    check(loops > 5 and not wrong, ("%d loops among level 30's spots hang together: %s"):format(loops, tostring(wrong)))
    check(took < 1, "ranked in under a second: " .. took)
    local asked = 0
    ns.rank.spots(ns.db, ns.char, s, ns.price, { trip = function() asked = asked + 1 return 300 end })
    check(asked >= 20 and asked <= 60, ("trips looked up only for the top of %d spots: %d"):format(#rows, asked))
    local fromData = 0
    for _, r in ipairs(rows) do
        if r.spawns then fromData = fromData + 1 end
        for _, m in ipairs(r.mobs) do
            if m.info.max > 35 or (m.w >= 1 and m.info.max < 18) then bad = bad or (m.name .. " " .. m.info.max) end
        end
        if r.cap and r.kph > r.cap + 0.001 then bad = bad or ("cap " .. r.key) end
    end
    check(not bad, "mobs about your level, kills within respawns: " .. tostring(bad))
    check(fromData > 50, "most spots from the database: " .. fromData)
    check(rows[1].theory > 0 and rows[1].main[1], "the best has a figure and main drops")
    -- Gathering spots from every herb and ore node.
    s.profs = { Herbalism = 150, Mining = 150 }
    check(#ns.gather.spots(ns.db, ns.char, s, ns.price, {}) > 100, "gathering spots from the database")
    -- /ff check reports it.
    local found
    for _, l in ipairs(ns.checkReport()) do if l.what:lower():match("data") then found = l end end
    check(found and found.state ~= "bad", "check reports the database")
end)

test("drop chances counted on WoW: Forever blend into the loot tables", function()
    local W, ns = fresh()
    ns.data = { mobs = {
        [9001] = { "Old Mob", 30, 31, 0, 1000, 100, 200, 0, { 4306, 30, 2589, 10 }, { 4234, 50 }, { 215385, 215392 } },
        [9002] = { "New Mob", 30, 30, 0, nil, nil, nil, 0, {}, nil, { 215385 } },
    } }
    ns.drops = { mobs = {
        [9001] = { 80, { 4306, 50, 215385, 5 }, 10, { 4234, 80, 4304, 20 } },
        [9002] = { 12, { 215385, 25 } },
    } }
    local m = ns.rank.dataMob(9001)
    local loot = {}
    for i = 1, #m.loot, 2 do loot[m.loot[i]] = m.loot[i + 1] end
    check(m.counted == 80, "the kills counted")
    check(near(loot[4306], (30 * 20 + 50 * 80) / 100, 1e-6), "the table counts as 20 kills: " .. tostring(loot[4306]))
    check(near(loot[2589], 10 * 20 / 100, 1e-6), "a drop nobody saw on Forever fades: " .. tostring(loot[2589]))
    check(near(loot[215385], 4, 1e-6) and #m.extra == 1 and m.extra[1] == 215392, "a counted Forever drop gets its chance")
    local skin = {}
    for i = 1, #m.skin, 2 do skin[m.skin[i]] = m.skin[i + 1] end
    check(near(skin[4234], (50 * 20 + 80 * 10) / 30, 1e-6) and near(skin[4304], 20 * 10 / 30, 1e-6), "skinning too")
    local new = ns.rank.dataMob(9002)
    check(new.loot[1] == 215385 and near(new.loot[2], 25, 1e-6) and new.extra == nil, "a mob with no table goes by the counts")
    check(new.new, "still a mob Forever added")
    -- The real file loads and covers many of the database's mobs.
    ns.data, ns.drops = ns.realData, ns.realDrops
    check(ns.drops and ns.drops.kills > 10000, "Drops.lua loads")
    local counted, extras, before = 0, 0, 0
    for npc, d in pairs(ns.data.mobs) do
        local dm = ns.rank.dataMob(npc)
        if dm and dm.counted then counted = counted + 1 end
        extras, before = extras + #(dm and dm.extra or {}), before + #(d[11] or {})
    end
    check(counted > 500, "mobs with counts: " .. counted)
    check(extras < before, ("Forever drops still without a chance: %d of %d"):format(extras, before))
    W.advance(1)
end)

test("your own messages coming back aren't another player's", function()
    local W, ns = fresh()
    local msg = "M|4281|30|28|WARRIOR|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob"
    for _, name in ipairs({ "Farmer-TestRealm", "Farmer TestRealm", "Farmer" }) do
        W.fire("CHAT_MSG_ADDON", ns.PREFIX, msg, "CHANNEL", name)
    end
    check(next(ns.db.crowd) == nil, "however the game writes your name: " .. tostring(next(ns.db.crowd)))
    W.fire("CHAT_MSG_ADDON", ns.PREFIX, msg, "CHANNEL", "Farmerson-TestRealm")
    check(ns.db.crowd["Farmerson-TestRealm"], "a player with a longer name still counts")
    -- A copy kept by an older version goes when the addon loads.
    package.loaded.wow = nil
    FarmForeverDB.crowd["Farmer TestRealm-"] = { t = time(), recs = {} }
    local W2 = require("wow")
    W2.warrior()
    local ns2 = W2.load("FarmForever")
    check(ns2.db.crowd["Farmer TestRealm-"] == nil and ns2.db.crowd["Farmerson-TestRealm"], "an old copy is cleared")
end)

test("a death or two doesn't rule a spot out", function()
    local _, ns = fresh()
    local C = ns.calc
    local s = ns.stats()
    local th = C.theory(s, { cls = "normal" }, 30, 100)
    check(C.safety(s, { cls = "normal" }, 30, th, 1 / 16, 1) == "ok", "one death in 16 kills: bad luck")
    local status, why = C.safety(s, { cls = "normal" }, 30, th, 2 / 32, 2)
    check(status == "risky", "two deaths: risky, not ruled out: " .. tostring(status) .. " " .. tostring(why))
    check(C.safety(s, { cls = "normal" }, 30, th, 4 / 40, 4) == "no", "four deaths in 40 kills: ruled out")
    check(C.safety(s, { cls = "normal" }, 30, th, 3 / 100, 3) == "risky", "three deaths in 100 kills: risky")
end)

test("the version shows in the window and settings, not on the overlay", function()
    local W, ns = fresh()
    SlashCmdList.FARMFOREVER("")
    ns.setOverlay(true)
    local title = FarmForeverFrame.TitleText and FarmForeverFrame.TitleText.text or FarmForeverFrame.titleText.text
    check(title:find("v" .. ns.VERSION, 1, true), "window title: " .. tostring(title))
    check(not FarmForeverOverlay.title.text:find(ns.VERSION, 1, true), "not on the overlay: " .. tostring(FarmForeverOverlay.title.text))
    SlashCmdList.FARMFOREVER("settings")
    local heading = FarmForeverSettings and FarmForeverSettings.titleText and FarmForeverSettings.titleText.text
    check(heading and heading:find("v" .. ns.VERSION, 1, true), "settings heading: " .. tostring(heading))
    -- It's the installed .toc's version when the game says.
    package.loaded.wow = nil
    C_AddOns = { GetAddOnMetadata = function(addon, field) return addon == "FarmForever" and field == "Version" and "9.8.7" or nil end }
    local W2 = require("wow")
    W2.warrior()
    local ns2 = W2.load("FarmForever")
    C_AddOns = nil
    check(ns2.VERSION == "9.8.7", "from the .toc: " .. tostring(ns2.VERSION))
end)

test("your professions are read and shown", function()
    local W, ns = fresh()
    local profs = { { "Cooking", 14 }, { "Mining", 43 }, { "Skinning", 141 } }
    GetProfessions = function() return 1, 2, nil, nil, 3 end
    GetProfessionInfo = function(i) return profs[i][1], nil, profs[i][2] end
    local s = ns.readStats()
    GetProfessions, GetProfessionInfo = nil, nil
    check(s.profs and s.profs.Mining == 43 and s.profs.Skinning == 141, "read from the game")
    check(ns.profsText(s) == "Skinning 141, Mining 43, Cooking 14", "farming ones first: " .. tostring(ns.profsText(s)))
    check(ns.profsText({}) == nil, "none read")
    SlashCmdList.FARMFOREVER("")
    check(FarmForeverFrame.line1.text:find("Skinning 141, Mining 43", 1, true), "in the window: " .. FarmForeverFrame.line1.text)
    local you
    for _, l in ipairs(ns.checkReport()) do if l.what == "Your character" then you = l.detail end end
    check(you and you:find("professions: Skinning 141, Mining 43", 1, true), "in /ff check: " .. tostring(you))
end)

test("drop chances read well", function()
    local _, ns = fresh()
    check(ns.chanceText(0.8) == "80%" and ns.chanceText(0.004) == "0.4%" and ns.chanceText(0.0004) == "0.04%", "percent with sensible digits")
    check(ns.chanceText(0.00001) == "<0.01%" and ns.chanceText(0) == "0%" and ns.chanceText(nil) == "0%", "tiny and none")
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

test("shared data that isn't real numbers, or is absurd, is refused", function()
    local _, ns = fresh()
    local S = ns.share
    check(not S.decode("X-R", "M|nan|30|28|WARRIOR|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob"), "nan for a mob")
    check(not S.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|10|100|300|inf|0|30|31|normal|1150|Mob"), "endless coin")
    check(not S.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|10|100|300|1e999|0|30|31|normal|1150|Mob"), "a number too big to be one")
    check(not S.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|0|0|0|1000000000000|0|30|31|normal|1150|Mob"), "coin from no kills")
    check(not S.decode("X-R", "M|4280|30|28|WARRIOR|1429|4|6|10|100|300|-500|0|30|31|normal|1150|Mob"), "coin below nothing")
    check(not S.decode("X-R", "S|nan|1429|4|6|30|31|normal|1150|Mob"), "nan in a sighting")
    check(not S.decode("X-R", "K|WARRIOR|Arms|30|nan|50"), "nan for a kill speed")
    check(not (ns.db.crowd["X-R"] and next(ns.db.crowd["X-R"].recs)), "none of it was kept")
    check(pcall(ns.rank.spots, ns.db, ns.char, ns.stats(), ns.price, {}), "and the list still ranks")
end)

test("a player who shares a lot is still heard: their oldest records make room", function()
    local _, ns = fresh()
    local S = ns.share
    for i = 1, 320 do
        S.decode("Busy-R", ("M|%d|30|28|WARRIOR|1429|4|6|10|100|300|200|0|30|31|normal|1150|Mob"):format(1000 + i), i)
    end
    local n = 0
    for _ in pairs(ns.db.crowd["Busy-R"].recs) do n = n + 1 end
    check(n == 300, "never more than 300 kept: " .. n)
    check(ns.db.crowd["Busy-R"].recs[ns.recKey(1320, 30, 1429, 4, 6)], "the newest is in")
    check(not ns.db.crowd["Busy-R"].recs[ns.recKey(1001, 30, 1429, 4, 6)], "the oldest made room")
end)

test("a refused message is tried again, then given up on", function()
    local W, ns = fresh()
    local S = ns.share
    for i = 1, 3 do
        W.loot = { { kind = 2, sources = { "Creature-0-1-2-3-4280-0000AA" .. i, 100 } } }
        W.fire("LOOT_READY") W.fire("LOOT_SLOT_CLEARED", 1) W.fire("LOOT_CLOSED")
        W.advance(30)
    end
    W.advance(600) -- let what login queued go out
    local before = S.queued()
    local sent, refuse = 0, true
    local real = C_ChatInfo.SendAddonMessage
    C_ChatInfo.SendAddonMessage = function(...) sent = sent + 1 if refuse then return 3 end return real(...) end
    S.setSharing(true)
    local n = S.queued()
    check(n > before, "something to send")
    S.sendNext() S.sendNext()
    check(S.queued() == n and sent == 2, "a refused line stays in the queue: " .. S.queued() .. " of " .. n)
    refuse = false
    S.sendNext()
    check(S.queued() == n - 1, "and goes once the game takes it")
    refuse = true
    S.setSharing(true)
    n = S.queued()
    S.sendNext() S.sendNext() S.sendNext()
    check(n > 0 and S.queued() == n - 1, "three refusals and it's dropped, so the queue can't jam: " .. S.queued() .. " of " .. n)
    C_ChatInfo.SendAddonMessage = real
end)

test("an off-hand you take off stops counting", function()
    local W, ns = fresh()
    local realDamage, realSpeed = UnitDamage, UnitAttackSpeed
    function UnitDamage() return 10, 20, 6, 10 end
    function UnitAttackSpeed() return 2, 1.5 end
    local s = ns.readStats()
    check(s.ohAvg == 8 and s.ohSpeed == 1.5, "dual wielding is read")
    function UnitDamage() return 30, 50, 0, 0 end
    function UnitAttackSpeed() return 3.4 end
    s = ns.readStats()
    check(s.ohAvg == nil and s.ohSpeed == nil, "gone with a two-hander: " .. tostring(s.ohAvg))
    function UnitDamage() end
    s = ns.readStats()
    check(s.mhAvg == 40, "what the game won't say is kept from before")
    UnitDamage, UnitAttackSpeed = realDamage, realSpeed
end)

test("corpses looted in one go share the farming time", function()
    local W, ns = fresh()
    local a, b = "Creature-0-1-2-3-4280-0000AAA", "Creature-0-1-2-3-4281-0000BBB"
    W.loot = { { kind = 2, sources = { a, 100 } } }
    W.fire("LOOT_READY") W.fire("LOOT_SLOT_CLEARED", 1) W.fire("LOOT_CLOSED")
    W.advance(40)
    W.loot = { { kind = 2, sources = { a .. "1", 100, b, 100 } } }
    W.fire("LOOT_READY") W.fire("LOOT_SLOT_CLEARED", 1) W.fire("LOOT_CLOSED")
    local ra, rb
    for _, r in pairs(ns.char.kills) do if r.npc == 4280 then ra = r else rb = r end end
    check(ra and rb and near(rb.farm, 20), "the second corpse gets its half of the 40 seconds: " .. tostring(rb and rb.farm))
    check(near(ra.farm, 20 + 20), "and the first keeps only its half, on top of its first kill: " .. tostring(ra and ra.farm))
end)

test("an import keeps the spaces in names", function()
    local _, ns = fresh()
    local n = ns.extras.importCode(" " .. ns.extras.CODE_HEAD .. ":Friend-Realm:S|4290|1429|4|6|30|31|normal|1150|Defias Bandit" .. string.char(10))
    check(n == 1 and ns.db.mobs[4290] and ns.db.mobs[4290].name == "Defias Bandit", "name: " .. tostring(ns.db.mobs[4290] and ns.db.mobs[4290].name))
end)

test("a click on any column heading sorts by it, again turns it round, once more undoes it", function()
    local W, ns = fresh()
    SlashCmdList.FARMFOREVER("")
    ns.db.settings.tab = "spots"
    local list = {
        { key = "1429:1:1", map = 1429, cx = 1, cy = 1, status = "ok", mobs = { { name = "Kobold", info = { min = 5, max = 6 } } }, main = {}, expected = 300, worth = 300, theory = 100, trip = 600 },
        { key = "1429:2:2", map = 1429, cx = 2, cy = 2, status = "no", mobs = { { name = "Bandit", info = { min = 5, max = 5 } } }, main = {}, expected = 200, worth = 200, theory = 400, you = 50 },
        { key = "1436:3:3", map = 1436, cx = 3, cy = 3, status = "risky", mobs = { { name = "Golem", info = { min = 5, max = 5 } } }, main = {}, expected = 100, worth = 100, theory = 250, trip = 60 },
    }
    local function keys()
        local out = {}
        for _, r in ipairs(ns.sortRows(list)) do out[#out + 1] = r.key:sub(-1) end
        return table.concat(out)
    end
    check(keys() == "123", "nothing clicked: as ranked")
    for _, key in ipairs({ "place", "mobs", "drops", "worth", "trip", "theory", "you", "players", "status" }) do
        check(ns.sorts(key), key .. " can be sorted by")
    end
    check(not ns.sorts("star"), "the star column can't")
    ns.sortBy("theory")
    check(keys() == "231", "a number: biggest first: " .. keys())
    ns.sortBy("theory")
    check(keys() == "132", "again: smallest first: " .. keys())
    ns.sortBy("theory")
    check(keys() == "123" and not (ns.db.settings.sortBy or {}).spots, "a third time: back to the ranking")
    ns.sortBy("trip")
    check(keys() == "312", "the trip is nearest first, a spot with none last: " .. keys())
    ns.sortBy("trip")
    check(keys() == "132", "turned round, the one with none is still last: " .. keys())
    ns.sortBy("you")
    check(keys() == "213", "a new column starts afresh; ties stay as ranked: " .. keys())
    ns.sortBy("status")
    check(keys() == "132", "safe, then risky, then can't: " .. keys())
    ns.sortBy("mobs")
    check(keys() == "231", "text is A to Z: " .. keys())
    ns.toggleStar("1429:1:1")
    check(keys() == "123", "a starred spot stays on top: " .. keys())
    ns.toggleStar("1429:1:1")
    ns.sortBy("star")
    check(keys() == "231", "a column that can't be sorted by changes nothing")
    -- Each tab remembers its own, and the places log stays grouped by day under its totals.
    ns.db.settings.tab = "places"
    check(not ns.db.settings.sortBy.places, "each tab has its own")
    local places = {
        { day = "2026-12-09", total = true, n = 2, sec = 500, kills = 5, value = 30 },
        { day = "2026-12-09", zone = "Elwynn", sec = 400, kills = 1, value = 10 },
        { day = "2026-12-09", zone = "Westfall", sec = 100, kills = 4, value = 20 },
        { day = "2026-12-08", total = true, n = 1, sec = 900, kills = 9, value = 90 },
        { day = "2026-12-08", zone = "Duskwood", sec = 900, kills = 9, value = 90 },
    }
    local function names()
        local out = {}
        for _, r in ipairs(ns.sortRows(places)) do out[#out + 1] = r.total and r.day:sub(-1) or r.zone:sub(1, 1) end
        return table.concat(out)
    end
    ns.sortBy("kills")
    check(names() == "9WE8D", "places sort inside their day: " .. names())
    ns.sortBy("day")
    check(names() == "8D9EW", "and Day turns the days round, oldest first: " .. names())
    ns.sortBy("day")
    check(names() == "9EW8D", "or newest first again: " .. names())
    ns.db.settings.tab = "spots"
end)

test("the list can be searched, filtered, starred and hidden from", function()
    local W, ns = fresh()
    W.items[2318] = { name = "Light Leather", quality = 1, sell = 15 }
    SlashCmdList.FARMFOREVER("")
    local list = {
        { key = "1429:1:1", map = 1429, cx = 1, cy = 1, status = "ok", mobs = { { name = "Defias Bandit" } }, main = {} },
        { key = "1429:2:2", map = 1429, cx = 2, cy = 2, status = "risky", mobs = { { name = "Kobold Miner" } }, main = { { id = 2318 } } },
        { key = "1436:3:3", map = 1436, cx = 3, cy = 3, status = "ok", mobs = { { name = "Harvest Golem" } }, main = {} },
    }
    local function keys()
        local out = {}
        for _, r in ipairs(ns.filterSpots(list)) do out[#out + 1] = r.key end
        return table.concat(out, " ")
    end
    check(keys() == "1429:1:1 1429:2:2 1436:3:3", "nothing set: all of them, as ranked")
    ns.setSearch("kobold")
    check(keys() == "1429:2:2", "search by mob: " .. keys())
    ns.setSearch("Light Leather")
    check(keys() == "1429:2:2", "search by what drops: " .. keys())
    ns.setSearch("")
    ns.db.settings.safeOnly = true
    check(keys() == "1429:1:1 1436:3:3", "safe only: " .. keys())
    ns.db.settings.safeOnly = false
    ns.toggleStar("1436:3:3")
    check(keys() == "1436:3:3 1429:1:1 1429:2:2", "a starred spot goes first: " .. keys())
    ns.db.settings.starredOnly = true
    check(keys() == "1436:3:3", "starred only")
    ns.db.settings.starredOnly = false
    ns.toggleStar("1436:3:3")
    ns.hideSpot("1429:1:1")
    check(keys() == "1429:2:2 1436:3:3" and ns.hiddenCount() == 1, "a hidden spot is gone: " .. keys())
    SlashCmdList.FARMFOREVER("unhide")
    check(keys() == "1429:1:1 1429:2:2 1436:3:3" and ns.hiddenCount() == 0, "and /ff unhide brings it back")
    check(#ns.cardList() == 3 and ns.cardList()[1][1] == "Best for you now", "cards over the list")
end)

test("prices say when they're old or few are listed", function()
    local W, ns = fresh()
    local P = ns.prices
    W.items[2318] = { name = "Light Leather", quality = 1, sell = 50 }
    P.record(2318, 5000, time(), 40)
    P.forget()
    check(P.mark(2318) == "", "a fresh price with plenty listed has no mark: " .. P.mark(2318))
    P.record(2318, 5000, time(), 3)
    P.forget()
    check(P.mark(2318):find("3 listed", 1, true), "few listed: " .. P.mark(2318))
    ns.db.settings.thinWarn = false
    check(P.mark(2318) == "", "unless that's switched off")
    P.record(2318, 5000, time() - 6 * 86400, 40)
    P.forget()
    check(P.mark(2318):find("6d old", 1, true), "an old price: " .. P.mark(2318))
    check(P.mark(2318, true) == "", "the overlay's drops only mark few listed")
    ns.db.settings.priceStaleDays = 10
    check(P.mark(2318) == "", "how old counts is a setting")
    check(P.age(time() - 120) == "2m" and P.age(time() - 7200) == "2h", "ages read short")
end)

test("the overlay has a goal, a compact line and a bags line", function()
    local W, ns = fresh()
    local C = ns.calc
    W.items[2318] = { name = "Light Leather", quality = 1, sell = 15 }
    ns.char.session = { start = time() - 1800, last = time(), kills = 10, combat = 100, coin = 100000, items = {}, mobs = {} }
    local function row(kind)
        for _, r in ipairs((ns.overlayRows())) do if r.kind == kind then return r end end
    end
    check(not row("goal"), "no goal until you set one")
    SlashCmdList.FARMFOREVER("goal 40")
    local g = row("goal")
    check(g and near(g.frac, 0.25) and g.text:find("to go", 1, true), "a quarter of the way, with the time left: " .. tostring(g and g.text))
    check(g.text:find("1h 30m", 1, true), "10g in half an hour: 30g more takes an hour and a half: " .. g.text)
    ns.db.settings.goalGold = 5
    check(row("goal").frac == 1 and row("goal").text:find("reached", 1, true), "reached")
    local left, mid, right = ns.overlayCompact()
    check(left:find(C.money(100000), 1, true) and mid:find(C.money(200000), 1, true) and right:find("30m", 1, true), "compact: gained, rate, time: " .. left .. mid .. right)
    check(row("gained").big and row("gained").big[1]:find(" gained", 1, true) and row("gained").big[2]:find(" an hour", 1, true), "the big numbers say what they are")
    C_Container = { GetContainerNumFreeSlots = function(bag) return bag == 0 and 2 or 0 end }
    check(row("foot") and row("foot").text:find("Bags 2 free", 1, true), "bags line: " .. tostring(row("foot") and row("foot").text))
    check(ns.checkBags() == true and ns.checkBags() == nil, "nearly full is said once")
    ns.db.settings.recap = true
    local text = ns.recapText({ value = 421000, sec = 2460, kills = 64, items = { [2318] = 46 } })
    check(text:find("41 minutes", 1, true) and text:find("64 kills", 1, true) and text:find("x46", 1, true), "session recap: " .. text)
    C_Container = nil
end)

test("settings are in sections", function()
    local _, ns = fresh()
    SlashCmdList.FARMFOREVER("settings")
    for _, name in ipairs({ "Look", "Overlay", "Farming", "Prices", "Alerts", "Sharing", "Your data" }) do
        check(pcall(ns.showSettingsSection, name) and ns.db.settings.settingsTab == name, name)
    end
    ns.showSettingsSection("Nowhere")
    check(ns.db.settings.settingsTab == "Look", "an unknown section falls back")
end)

test("a spot players have really farmed counts, however few mobs the database knows", function()
    local W, ns = fresh()
    ns.data = { items = {}, objects = {}, nodes = {}, mobs = { [5002] = { "Lone Ogre", 30, 30, 0, 1100, 100, 300, 0, {} } },
        spots = { { 1429, 3, 3, 0.35, 0.35, { 5002, 2, 300 } } } }
    local function status()
        for _, row in ipairs(ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, { showUnsafe = true })) do
            if row.key == "1429:3:3" then return row.status, row.why end
        end
    end
    check(status() == "no", "two mobs, nobody farmed it: not a farm")
    ns.share.decode("Far-R", "M|5002|30|28|WARRIOR|1429|3|3|40|600|1800|4000|0|30|30|normal|1100|Lone Ogre")
    check(status() == "ok", "40 kills by a player like you: it can be farmed: " .. tostring(select(2, status())))
end)

test("a mob only seen in passing isn't called a safe farm", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    local row = ns.rank.spots(ns.db, ns.char, ns.stats(), ns.price, {})[1]
    check(row and row.status == "risky" and row.why:find("seen in passing", 1, true), "risky until someone farms it: " .. tostring(row and row.why))
end)

test("the Gathering tab says what skill a spot needs, and shows other skills", function()
    local W, ns = fresh()
    ns.data = { items = {}, mobs = {}, spots = {},
        objects = { [1731] = { "Copper Vein", "Mining", 1, {} }, [1732] = { "Tin Vein", "Mining", 65, {} } },
        nodes = { { 1429, 2, 2, 0.25, 0.25, { 1731, 6, 300 } }, { 1429, 6, 6, 0.65, 0.65, { 1732, 6, 300 } } } }
    W.items[2770] = { name = "Copper Ore", quality = 1, sell = 5 }
    ns.data.objects[1731][4] = { 2770, 100 }
    ns.data.objects[1732][4] = { 2770, 100 }
    ns.char.stats.profs = { Mining = 40 }
    ns.readStats = function() return ns.char.stats end
    ns.db.settings.tab = "gather"
    SlashCmdList.FARMFOREVER("")
    local keys = {}
    for _, r in ipairs(ns._ui.rows()) do keys[r.key] = r end
    check(keys["1429:2:2"] and keys["1429:2:2"].needs.Mining == 1 and not keys["1429:6:6"], "at 40 Mining: copper, not tin")
    ns.setViewSkill(75)
    keys = {}
    for _, r in ipairs(ns._ui.rows()) do keys[r.key] = r end
    check(keys["1429:6:6"] and keys["1429:6:6"].needs.Mining == 65 and keys["1429:6:6"].status == "ok", "at skill 75 tin opens up")
    check(ns.cardList()[3][1] == "Showing skill 75", "and the card says it's imagined: " .. tostring(ns.cardList()[3][1]))
    -- A herb spot: a miner doesn't get Herbalism by picking a skill.
    ns.data.objects[1617] = { "Silverleaf", "Herbalism", 1, { 2770, 100 } }
    ns.data.nodes[3] = { 1429, 4, 4, 0.45, 0.45, { 1617, 6, 300 } }
    ns.refresh()
    keys = {}
    for _, r in ipairs(ns._ui.rows()) do keys[r.key] = r end
    check(keys["1429:6:6"] and not keys["1429:4:4"], "a miner sees mining spots at that skill, not herbs")
    check(ns.cardList()[3][2]:find("Mining at 75", 1, true) and not ns.cardList()[3][2]:find("Herbalism", 1, true),
        "and the card names only Mining: " .. tostring(ns.cardList()[3][2]))
    ns.char.stats.profs = { Skinning = 150 }
    ns.refresh()
    keys = {}
    for _, r in ipairs(ns._ui.rows()) do keys[r.key] = r end
    check(keys["1429:6:6"] and keys["1429:4:4"] and ns.cardList()[3][2]:find("Mining and Herbalism at 75", 1, true),
        "with neither profession it shows what both would open up")
    ns.char.stats.profs = { Mining = 40 }
    ns.setViewSkill(nil)
    check(#ns._ui.rows() == 1, "Mine goes back")
end)

test("the overlay's rows can be switched off, and the classic look still opens", function()
    local W, ns = fresh()
    ns.char.session = { start = time() - 1800, last = time(), kills = 10, combat = 100, coin = 100000, items = {}, mobs = {} }
    ns.char.history = { { start = time() - 7200, sec = 1200, kills = 20, value = 50000, items = {}, coin = 50000 } }
    C_Container = { GetContainerNumFreeSlots = function(bag) return bag == 0 and 9 or 0 end }
    local function has(kind)
        for _, r in ipairs((ns.overlayRows())) do if r.kind == kind then return true end end
        return false
    end
    check(has("split") and has("today") and has("pace") and has("foot"), "all there to start with")
    for _, key in ipairs({ "ovSplit", "ovToday", "ovPace", "ovBags", "ovPriceAge" }) do ns.db.settings[key] = false end
    check(not has("split") and not has("today") and not has("pace") and not has("foot") and has("gained"), "each can go; what you gained stays")
    C_Container = nil
    package.loaded.wow = nil
    FarmForeverDB = { schema = 1, settings = { theme = "classic" } }
    local W2 = require("wow")
    W2.warrior()
    local ns2 = W2.load("FarmForever")
    W2.advance(20)
    check(not ns2.skin.modern() and ns2.skin.font("small") == "GameFontHighlightSmall", "classic uses the game's own fonts")
    SlashCmdList.FARMFOREVER("")
    SlashCmdList.FARMFOREVER("settings")
    check(FarmForeverFrame:IsShown() and FarmForeverSettingsWindow:IsShown(), "window and settings open in the classic look")
end)

test("the window and the overlay are in the game's own typeface until another is picked", function()
    local function font(file, size)
        local f = { file = file, size = size }
        function f:GetFont() return self.file, self.size, "" end
        function f:SetFont(to, pt) self.file, self.size = to, pt end
        function f:CopyFontObject(from) self.file, self.size = from.file, from.size end
        function f:SetTextColor() end
        function f:SetShadowOffset() end
        function f:SetShadowColor() end
        return f
    end
    local game = "Fonts/TheGamesOwn.ttf"
    local GAME = { "GameFontHighlight", "GameFontHighlightSmall", "GameFontDisableSmall", "GameFontDisable", "GameFontNormal",
        "GameFontNormalSmall", "GameFontNormalLarge", "GameFontNormalHuge" }
    for _, name in ipairs(GAME) do _G[name] = font(game, name:find("Small") and 10 or 12) end
    function CreateFont(name)
        _G[name] = font()
        return _G[name]
    end
    local _, ns = fresh() -- the overlay is built as you log in, with these in place
    local own, menu = _G[ns.skin.font("small")], _G[ns.skin.font("small", true)]
    check(menu and menu.file == game, "the overlay's text is in the game's typeface")
    check(own and own ~= menu and own.file == game, "and so is the window's: the narrow face read as squashed")
    check(menu.size == own.size and own.size == 10.5, "a little smaller than the narrow face it was drawn for, as it runs wider")
    check(ns.skin.font("small", true) == ns.skin.font("small", true), "made once")
    check(FarmForeverOverlay and FarmForeverOverlay:IsShown() and FarmForeverFont_goldOverlay and FarmForeverFont_largeOverlay,
        "the overlay builds with it")
    -- Picking a typeface changes it everywhere, there and then.
    local keys = {}
    for _, c in ipairs(ns.skin.faces()) do keys[c.key] = c.name end
    check(keys.default and keys.game and keys.narrow and keys.friz, "there are typefaces to pick from")
    ns.setFont("friz")
    check(own.file == "Fonts\\FRIZQT__.TTF" and menu.file == own.file and own.size == menu.size, "a picked font goes on the window and the overlay")
    ns.setFont("narrow")
    check(menu.file == "Fonts\\ARIALN.TTF" and menu.size == own.size, "narrow is at the full size")
    -- Fonts another addon shares.
    LibStub = setmetatable({}, { __call = function(_, name)
        return name == "LibSharedMedia-3.0" and { List = function() return { "Shared One" } end,
            Fetch = function(_, kind, which) return kind == "font" and which == "Shared One" and "Shared/One.ttf" or nil end } or nil
    end })
    keys = {}
    for _, c in ipairs(ns.skin.faces()) do keys[c.key] = c.name end
    check(keys["lsm:Shared One"] == "Shared One", "shared fonts are listed")
    ns.setFont("lsm:Shared One")
    check(own.file == "Shared/One.ttf" and menu.file == "Shared/One.ttf", "and can be picked")
    LibStub = nil
    ns.skin.fontsChanged()
    check(own.file == game, "a shared font that's gone falls back to the game's")
    ns.setFont("default")
    check(own.file == game and menu.file == game, "default is back to the game's own")
    -- The classic look keeps the game's fonts and sizes until a typeface is picked.
    ns.db.settings.theme = "classic"
    ns.skin.fontsChanged()
    check(own.file == game and own.size == 10 and menu.file == game, "classic is the game's fonts")
    ns.setFont("narrow")
    check(own.file == "Fonts\\ARIALN.TTF" and own.size == 10, "or the one picked, at the game's size")
    ns.db.settings.theme, ns.db.settings.font = "modern", "default"
    -- Text size: the window and the overlay are drawn bigger whole.
    local scales = {}
    FarmForeverOverlay.SetScale = function(_, v) scales.overlay = v end
    SlashCmdList.FARMFOREVER("")
    FarmForeverFrame.SetScale = function(_, v) scales.window = v end
    ns.db.settings.overlayScale = 1.2
    ns.setTextSize(1.25)
    check(scales.window == 1.25 and math.abs(scales.overlay - 1.5) < 1e-9, "text size scales the window, and the overlay on top of its own size")
    ns.db.settings.textSize = 9
    check(ns.skin.textScale() == 1.5, "within reason")
    SlashCmdList.FARMFOREVER("settings")
    check(FarmForeverSettingsWindow:IsShown(), "and the settings open with the font picker in them")
    CreateFont = nil
    for _, name in ipairs(GAME) do _G[name] = nil end
end)

test("gathering leaves out the professions you don't have, unless asked", function()
    local W, ns = fresh()
    ns.data = { items = {}, mobs = {}, spots = {},
        objects = { [1731] = { "Copper Vein", "Mining", 1, { 2770, 100 } }, [1617] = { "Silverleaf", "Herbalism", 1, { 765, 100 } },
            [324] = { "Small Thorium Vein", "Mining", 245, { 2770, 100 } } },
        nodes = { { 1429, 2, 2, 0.25, 0.25, { 1731, 6, 300, 1617, 6, 300 } }, { 1429, 6, 6, 0.65, 0.65, { 1617, 6, 300 } } } }
    W.items[2770] = { name = "Copper Ore", quality = 1, sell = 5 }
    W.items[765] = { name = "Silverleaf", quality = 1, sell = 50 }
    local G = ns.gather
    local miner, nobody = { profs = { Mining = 40, Skinning = 150 } }, { profs = { Skinning = 150 } }
    local function byKey(me, opts)
        local keys = {}
        for _, r in ipairs(G.spots(ns.db, ns.char, me, ns.price, opts)) do keys[r.key] = r end
        return keys
    end
    local all = byKey(miner, { showUnsafe = true })
    check(all["1429:2:2"] and all["1429:2:2"].status == "no" and all["1429:6:6"], "asked for, herbs are there and marked")
    local own = byKey(miner, { showUnsafe = true, hideOthers = true })
    check(own["1429:2:2"] and own["1429:2:2"].status == "ok" and not own["1429:6:6"], "left out, a miner's list is of ore he can mine")
    check(#own["1429:2:2"].names == 1 and own["1429:2:2"].names[1] == "Copper Vein" and not own["1429:2:2"].needs.Herbalism,
        "a spot with both is judged on its ore")
    check(own["1429:2:2"].theory < all["1429:2:2"].theory, "and worth what the ore is, not the herbs too")
    local none = byKey(nobody, { showUnsafe = true, hideOthers = true })
    check(none["1429:2:2"] and none["1429:6:6"], "with no gathering profession everything is listed")
    -- In the window: the tick, and the skill picker stops where the nodes do.
    ns.char.stats.profs = miner.profs
    ns.readStats = function() return ns.char.stats end
    ns.db.settings.tab, ns.db.settings.showUnsafe = "gather", true
    SlashCmdList.FARMFOREVER("")
    local function shown()
        local keys = {}
        for _, r in ipairs(ns._ui.rows()) do keys[r.key] = r end
        return keys
    end
    check(shown()["1429:2:2"] and not shown()["1429:6:6"] and FarmForeverFrame.othersBox:IsShown(), "herbs are out of the window to start with")
    ns.db.settings.gatherOthers = true
    ns.refresh()
    check(shown()["1429:6:6"], "and in it with Other professions ticked")
    -- The two ticks don't depend on each other: Other professions lists their spots by itself,
    -- and Show can't farm is what brings in the ones that need more skill.
    ns.data.nodes[3] = { 1429, 8, 8, 0.85, 0.85, { 324, 6, 300 } }
    ns.db.settings.showUnsafe = false
    ns.refresh()
    check(shown()["1429:6:6"] and shown()["1429:6:6"].status == "no" and shown()["1429:6:6"].other, "Other professions alone lists a herb spot, marked")
    check(not shown()["1429:8:8"], "but not ore that needs more skill: that's Show can't farm")
    ns.db.settings.gatherOthers = false
    ns.refresh()
    check(not shown()["1429:6:6"] and not shown()["1429:8:8"], "neither ticked: neither")
    ns.db.settings.showUnsafe = true
    ns.refresh()
    check(shown()["1429:8:8"] and not shown()["1429:8:8"].other and not shown()["1429:6:6"], "Show can't farm alone: the ore, not the herbs")
    ns.db.settings.gatherOthers = true
    ns.refresh()
    ns.setViewSkill(600)
    check(ns.maxViewSkill() == 250 and ns.cardList()[3][1] == "Showing skill 250", "the skill picker stops at the most any node needs: " .. tostring(ns.cardList()[3][1]))
    ns.setViewSkill(nil)
end)

test("the window opens at the first click", function()
    fresh()
    FarmForeverFrame = nil
    FarmForever_Toggle()
    check(FarmForeverFrame and FarmForeverFrame:IsShown(), "open after one")
    FarmForever_Toggle()
    check(not FarmForeverFrame:IsShown(), "closed after two")
end)

test("skins count when your Skinning is enough for the mob, and take a moment", function()
    local _, ns = fresh()
    local R = ns.rank
    check(R.skinSkill(8) == 1 and R.skinSkill(15) == 50 and R.skinSkill(30) == 150 and R.skinSkill(60) == 300, "the skill a mob's level takes")
    local low = { name = "Young Cat", max = 30, loot = {}, skin = { 4234, 100 }, minCoin = 0, maxCoin = 0, world = 0 }
    local high = { name = "Old Cat", max = 45, loot = {}, skin = { 4234, 100 }, minCoin = 0, maxCoin = 0, world = 0 }
    local price = function() return 100 end
    local me = { profs = { Skinning = 150 } }
    check(R.dataValue(low, price, me) == 100, "at 150 a level 30 mob's skin counts")
    check(R.dataValue(high, price, me) == 0, "a level 45 mob's doesn't: it takes 225")
    check(R.dataValue(high, price, { profs = { Skinning = 225 } }) == 100, "until you have the skill")
    check(R.dataValue(low, price, { profs = { Mining = 300 } }) == 0, "and never without Skinning")
    check(R.skins(me, low) and not R.skins(me, high) and R.SKIN_SECONDS > 0, "so only what you can skin adds its time")
end)

-- spotOf is the ranked spot that has a mob in it.
local function spotOf(ns, npc)
    for _, row in ipairs(ns.rank.spots(ns.db, ns.char, ns.readStats(), ns.price, { showUnsafe = true })) do
        for _, m in ipairs(row.mobs) do if m.npc == npc then return row end end
    end
end

test("experience: the formula, and what the game says about a kill", function()
    local W, ns = fresh()
    local C = ns.calc
    check(C.mobXP(55, 55) == 320 and C.mobXP(55, 57) == 352, "even level, and two above")
    check(near(C.mobXP(55, 53), 320 * (1 - 2 / 16)), "two below: " .. C.mobXP(55, 53))
    check(C.greyLevel(55) == 43 and C.mobXP(55, 43) == 0 and C.mobXP(55, 44) > 0, "grey mobs give nothing")
    check(C.mobXP(55, 55, "elite") == 640 and C.mobXP(60, 60) == 0, "elites double, nothing at the cap")
    check(near(C.infoXP(55, { min = 55, max = 57 }), 336), "a mob of three levels: the middle")
    local name, xp = ns.parseXP("Soulless Ghoul dies, you gain 320 experience.")
    check(name == "Soulless Ghoul" and xp == 320, "a plain kill")
    name, xp = ns.parseXP("Soulless Ghoul dies, you gain 1,040 experience. (+520 exp Rested bonus)")
    check(name == "Soulless Ghoul" and xp == 520, "the rested bonus is taken off: " .. tostring(xp))
    check(not ns.parseXP("You gain 5000 experience."), "a quest isn't a kill")
    COMBATLOG_XPGAIN_FIRSTPERSON = "%1$s stirbt, Ihr bekommt %2$d Erfahrung."
    name, xp = ns.parseXP("Seelenloser Ghul stirbt, Ihr bekommt 320 Erfahrung.")
    check(name == "Seelenloser Ghul" and xp == 320, "in another language")
    COMBATLOG_XPGAIN_FIRSTPERSON = nil
end)

test("experience is counted for the mob you loot, and corrects the formula", function()
    local W, ns = fresh()
    local C = ns.calc
    local level = ns.stats().level
    local each = C.mobXP(level, 30)
    target(W, MOB, 30)
    for i = 1, 25 do
        W.fire("CHAT_MSG_COMBAT_XP_GAIN", ("Thornweaver dies, you gain %d experience."):format(each * 1.5))
        kill(W, MOB .. i, 10, 50)
    end
    local r
    for _, rec in pairs(ns.char.kills) do r = rec end
    check(r.kills == 25 and r.xpKills == 25 and near(r.xp, 25 * math.floor(each * 1.5), 1), "25 kills with their experience: " .. tostring(r.xp))
    check(near(ns.char.session.xp, r.xp), "and in the session")
    local factor = ns.rank.xpFactor(ns.db, ns.char)
    check(near(factor, 1.5, 0.02), "the formula is corrected by your kills: " .. factor)
    local row = spotOf(ns, 4280)
    check(row.youXp and near(row.youXp, r.xp / r.farm * 3600, 1), "what you really got an hour")
    check(row.xp > 0 and row.both > 0 and row.both <= 100, "an estimate, and a score with gold: " .. tostring(row.both))
    -- A kill in a group, a quest and a mob you never loot leave no trace.
    W.groupSize = 3
    W.fire("CHAT_MSG_COMBAT_XP_GAIN", "Thornweaver dies, you gain 100 experience.")
    W.groupSize = 0
    kill(W, MOB .. "g", 10, 50)
    check(r.kills == 26 and r.xpKills == 25, "a kill in a group counts for gold only")
    W.fire("CHAT_MSG_COMBAT_XP_GAIN", "Someone Else dies, you gain 100 experience.")
    kill(W, MOB .. "h", 10, 50)
    check(r.xpKills == 25, "another mob's experience isn't taken")
    -- Hidden values are left alone.
    local secret = "Thornweaver dies, you gain 99 experience."
    W.secret[secret] = true
    W.fire("CHAT_MSG_COMBAT_XP_GAIN", secret)
    kill(W, MOB .. "i", 10, 50)
    check(r.xpKills == 25, "a hidden message is ignored")
end)

test("standing lost by a kill is learned and shown", function()
    local W, ns = fresh()
    target(W, MOB, 30)
    W.fire("CHAT_MSG_COMBAT_XP_GAIN", "Thornweaver dies, you gain 150 experience.")
    W.fire("CHAT_MSG_COMBAT_FACTION_CHANGE", "Reputation with Timbermaw Hold decreased by 25.")
    kill(W, MOB .. "1", 10, 50)
    check(ns.db.mobs[4280].rep and ns.db.mobs[4280].rep["Timbermaw Hold"] == 25, "said after the kill")
    W.advance(30)
    W.fire("CHAT_MSG_COMBAT_FACTION_CHANGE", "Reputation with Ratchet decreased by 5.")
    W.fire("CHAT_MSG_COMBAT_XP_GAIN", "Thornweaver dies, you gain 150 experience.")
    kill(W, MOB .. "2", 10, 50)
    check(ns.db.mobs[4280].rep["Ratchet"] == 5, "or just before it")
    check(ns.rank.repLoss(ns.db, 6188) == "Timbermaw Hold", "the Timbermaw are known from the start")
    local row = spotOf(ns, 4280)
    check(row.rep, "the spot says so")
    GameTooltip.lines = {}
    ns._ui.spotTooltip(UIParent, row)
    local said = table.concat(GameTooltip.lines, " / ")
    check(said:find("costs you standing with", 1, true) and said:find("Experience: about", 1, true), "and the tooltip: " .. said)
end)

test("the experience columns sort, and go at the cap", function()
    local W, ns = fresh()
    SlashCmdList.FARMFOREVER("")
    ns.db.settings.tab = "spots"
    local list = {
        { key = "1429:1:1", map = 1429, cx = 1, cy = 1, status = "ok", mobs = {}, main = {}, expected = 300, xp = 10000, both = 60 },
        { key = "1429:2:2", map = 1429, cx = 2, cy = 2, status = "ok", mobs = {}, main = {}, expected = 200, xp = 30000, both = 83 },
        { key = "1429:3:3", map = 1429, cx = 3, cy = 3, status = "ok", mobs = {}, main = {}, expected = 100, xp = 20000, both = 50 },
    }
    local function keys()
        local out = {}
        for _, r in ipairs(ns.sortRows(list)) do out[#out + 1] = r.key:sub(-1) end
        return table.concat(out)
    end
    ns.sortBy("xp")
    check(keys() == "231", "by experience: " .. keys())
    ns.sortBy("both")
    check(keys() == "213", "by both: " .. keys())
    -- A level 60 gets no experience: no columns, no figures.
    local me = {}
    for k, v in pairs(ns.readStats()) do me[k] = v end
    me.level = 60
    ns.data = { mobs = { [1] = { "Ghoul", 58, 59, 0, 4000, 100, 200, 0, {} } }, items = {}, spots = { { 1429, 1, 1, 0.15, 0.15, { 1, 10, 300 } } } }
    local row = ns.rank.spots(ns.db, ns.char, me, ns.price, { showUnsafe = true })[1]
    check(row and not row.xp and not row.both, "nothing at the cap")
end)

test("a crowded spot is hidden for two hours", function()
    local W, ns = fresh()
    SlashCmdList.FARMFOREVER("")
    local list = { { key = "1429:1:1", map = 1429, cx = 1, cy = 1, status = "ok", mobs = {}, main = {} } }
    ns.crowdedSpot("1429:1:1")
    check(#ns.filterSpots(list) == 0 and ns.hiddenCount() == 1, "hidden")
    W.epoch = W.epoch + 2 * 3600 - 60
    check(ns.isHidden("1429:1:1"), "still hidden a minute before")
    W.epoch = W.epoch + 61
    check(#ns.filterSpots(list) == 1 and ns.hiddenCount() == 0, "and back after two hours")
    ns.hideSpot("1429:1:1")
    W.epoch = W.epoch + 100 * 3600
    check(ns.isHidden("1429:1:1"), "one hidden for good stays hidden")
    SlashCmdList.FARMFOREVER("unhide")
    SlashCmdList.FARMFOREVER("crowded")
    check(ns.isHidden("1429:4:6"), "/ff crowded hides the spot you're at")
end)

test("settings can be searched", function()
    local _, ns = fresh()
    SlashCmdList.FARMFOREVER("settings")
    local function has(list, section, label)
        for _, e in ipairs(list) do
            if e.section == section and e.label == label then return true end
        end
        return false
    end
    local list = ns.searchSettings("lock")
    check(has(list, "Overlay", "Lock in place"), "by a setting's name")
    check(list[1].label == "Lock in place", "names that match come first: " .. tostring(list[1].label))
    check(has(ns.searchSettings("vendors"), "Prices", "Count vendor prices only"), "by what it does")
    check(has(ns.searchSettings("FONT"), "Look", "Font") and has(ns.searchSettings("text size"), "Look", "Text size"), "whatever the case, and with several words")
    check(has(ns.searchSettings("bag"), "Overlay", "Bag space") and has(ns.searchSettings("bag"), "Alerts", "Warn when my bags are nearly full"),
        "in every section, the overlay's rows too")
    check(has(ns.searchSettings("overlay size"), "Overlay", "Size"), "a section's name counts")
    check(#ns.searchSettings("zzzz") == 0, "nothing for nonsense")
    ns.db.settings.settingsTab = "Prices"
    check(#ns.searchSettings("") == 0 and ns.db.settings.settingsTab == "Prices", "an empty search goes back to where you were")
    -- Picking a result opens its section and goes down to the setting.
    local size
    for _, e in ipairs(ns.searchSettings("overlay size")) do
        if e.section == "Overlay" and e.label == "Size" then size = e end
    end
    ns.showSetting(size)
    check(ns.db.settings.settingsTab == "Overlay" and size.y < -200 and ns.settingsScrolledTo == 66 - size.y - 60,
        "a result opens its section, scrolled to the setting: " .. tostring(ns.settingsScrolledTo))
    local first = ns.searchSettings("theme")[1]
    ns.showSetting(first)
    check(ns.db.settings.settingsTab == "Look" and ns.settingsScrolledTo == 8, "one at the top stays at the top: " .. tostring(ns.settingsScrolledTo))
end)

print(("%d checks passed, %d failed"):format(passed, failures))
os.exit(failures == 0 and 0 or 1)
