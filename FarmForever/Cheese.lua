-- Cheese: the dungeons players have found a way to farm alone, what class it takes and how it's
-- done. Put together by hand from players' own guides (videos and written routes), in short: the
-- link in each is to the one it comes from, for the rest of it.
--
-- The gold is two figures, as they're far apart. "most" is what most players should make an hour:
-- Forever Stacks' estimate (foreverstacks.com/classes), from the drop chances, today's prices and
-- how fast players really do it. "low" and "high" are the best the guide's own player claims: a
-- good hour, near the best gear, often counting shards at launch-week prices. None of it is
-- worked out by the addon.
--
-- Left out on purpose: tricks Blizzard punishes, such as opening chests through walls (that got
-- players a week without trade, mail and auction house), and farms it has since emptied.
local _, ns = ...

local Z = { CHECKED = "17 December 2026" }
ns.cheese = Z

-- The classes, in the order of their buttons.
Z.CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local COLOR = { WARRIOR = "c69b6d", PALADIN = "f48cba", HUNTER = "aad372", ROGUE = "fff468", PRIEST = "ffffff",
    SHAMAN = "2a8fff", MAGE = "3fc7eb", WARLOCK = "8788ee", DRUID = "ff7c0a" }
function Z.className(token, plain)
    local name = token:sub(1, 1) .. token:sub(2):lower()
    return plain and name or ("|cff" .. (COLOR[token] or "ffffff") .. name .. "|r")
end

local YT = "https://www.youtube.com/watch?v="
local BOOST = "https://rankedboost.com/world-of-warcraft/forever/gold-farming/dungeon-farming/"
-- Each farm: iid is the dungeon's id (Dungeons.lua; the ones new in Forever have none), wing its
-- wing there and part the same for dungeons that list doesn't split, level the one it's done
-- from, low and high the gold an hour they claim (aim when it's only what they hope for), run the minutes and per the gold of one run, day
-- the month and day it was posted (of 2026), risk what goes wrong, side the faction it's for.
Z.farms = {
    -- Warrior
    { id = "zf-warrior", most = 34, iid = 209, name = "Zul'Farrak", class = "WARRIOR", spec = "Fury with two weapons", level = 60,
        low = 85, high = 85, run = 9, title = "bosses, blues disenchanted",
        needs = "Enchanting 1, cheap elixirs",
        steps = { "Go for the bosses and leave the trash: 8 or 9 minutes.",
            "That's too fast for 5 runs an hour, so do three runs like that, and the pyramid event on the other two.",
            "Disenchant the blues worth less than a Large Radiant Shard (about half of them) and sell the rest to a vendor.",
            "Leave out the Precision talent: these mobs are far enough below you." },
        risk = "It lives off the shard price, which has come down since. Near 60s a shard, Maraudon pays more.",
        by = "ATD", day = 1207, url = YT .. "cfU7RWfUgSY" },
    { id = "zf-warrior-pvp", most = 34, iid = 209, name = "Zul'Farrak", class = "WARRIOR", spec = "Fury with two weapons", level = 60,
        low = 30, high = 60, run = 10, per = { 8, 10 }, title = "five bosses in PvP gear",
        needs = "nothing special",
        steps = { "Kill five bosses, and any rare that's up on the way.",
            "About 10 minutes, then out and reset. The hourly limit leaves time to spare, so there's no need to rush." },
        by = "imasheepsux", day = 1204, url = YT .. "JhRBmzmGq8o&t=876s" },
    { id = "mara-warrior", most = 19, iid = 349, name = "Maraudon", class = "WARRIOR", spec = "Fury or Protection", level = 60,
        low = 50, high = 63, title = "back door to the bosses",
        needs = "Scepter of Celebras, a shield (a Thorium Spike on it helps)",
        steps = { "Use the Scepter of Celebras to skip the two outer wings. You get it from a quest, on one normal clear.",
            "Skip the crocodiles. Kill the rock elementals on the way, for Elemental Earth.",
            "Kill Landslide, Princess Theradras and Rotgrip, and sell their weapons to a vendor. Quick, that's about 10g in 10 minutes; with all the elementals, 22g in 21.",
            "Set your hearthstone in Desolace and sell every three or four runs. Mining adds the Mithril inside." },
        risk = "A friend or second account to reset it saves a lot of walking.",
        by = "ATD, PILAV TV", day = 1129, url = YT .. "Iz-zkvCJrB0" },
    { id = "bmh-warrior", most = 38, name = "Blackmaw Hold", class = "WARRIOR", spec = "Fury", level = 60,
        low = 50, high = 90, title = "the four druid spawns",
        needs = "pre-raid gear, Swiftness Potions",
        steps = { "Run in on a Swiftness Potion and plan the route around the four Blackmaw druids.",
            "Each has about a 7% chance of the Timbermaw tunic recipe, which sold for 50 to 90g.",
            "The other elites can drop Furbolg Berserker Boots. Coin and greens alone make about 45g an hour." },
        risk = "A lot of it is luck, and it's not for a fresh 60. The room of non-elite devotees is the one Blizzard emptied, and punished people for: leave it.",
        by = "Hardaek, ATD", day = 1203, url = YT .. "GJXOa53-78U&t=85s" },
    { id = "krol-warrior", most = 34, name = "Krol'dok Stronghold", class = "WARRIOR", spec = "Fury or Protection", level = 60,
        low = 45, high = 55, run = 60, title = "one long clear for plate",
        needs = "nothing special",
        steps = { "Go in by the cave west of the gates, in the Riverglades.",
            "Pull five or more elites at a time: they're far below you.",
            "Clear it all in about an hour, for the plate that isn't soulbound, and sell that at the auction house." },
        risk = "Check first that the plate sells on your realm.",
        by = "Gold Route", day = 1129, url = "https://goldroute.net/farms/warrior/" },
    { id = "sfk-warrior", most = 19, iid = 33, name = "Shadowfang Keep", class = "WARRIOR", spec = "Fury or Protection", level = 60,
        low = 25, high = 30, run = 7, per = { 5.5, 5.5 }, title = "the whole keep in one pull",
        needs = "4 pieces of the Krol'dok set, Uther's Strength, Chained Essence of Eranikus",
        steps = { "Run through and gather all of it, about 110 mobs. At 60 they barely hurt.",
            "The set and the two trinkets kill them while they hit you.",
            "Loot, reset, again. A Tanning Rack adds to it some days." },
        by = "KallTorak", day = 1129, url = YT .. "hxoxyiN0zew&t=421s" },
    { id = "lord-warrior", name = "Ruins of Lordaeron", class = "WARRIOR", spec = "Protection", level = 15, side = "Horde",
        low = 11, high = 20, run = 10, title = "short loop from level 15",
        needs = "a shield",
        steps = { "Clear the spiders, then the banshees and wraiths, then the gargoyles.", "Leave and reset: about 10 minutes." },
        risk = "The gold is from the beta, so don't count on it.",
        by = "Gold Route", day = 1129, url = "https://goldroute.net/farms/warrior/" },

    -- Paladin
    { id = "zf-paladin", most = 38, iid = 209, name = "Zul'Farrak", class = "PALADIN", spec = "Protection or Retribution", level = 60,
        low = 55, high = 65, run = 12, per = { 11, 13 }, title = "five bosses, no big pulls",
        needs = "Mallet of Zul'Farrak",
        steps = { "Ride past the trash. Summon Gahz'rilla with the Mallet first: the hardest one, out of the way.",
            "The wall skip: wedge into the corner, get off your mount and hop across. If you fall, walk back up.",
            "At the fourth boss, pull the guards and step behind the pillar. The boss goes back and you fight the guards alone.",
            "Pull Hydromancer Velratha together with Antu'sul, and kill her first, for her totems.",
            "Take any rare that's up: that's what made the best hour, 83g." },
        by = "Itsfred", day = 1211, url = YT .. "dc-8rzxN5eQ" },
    { id = "stocks-paladin", most = 30, iid = 34, name = "Stormwind Stockade", class = "PALADIN", spec = "Protection", level = 60, side = "Alliance",
        low = 60, high = 70, run = 12, per = { 13, 13 }, title = "both wings in big pulls",
        needs = "4 pieces of the Krol'dok set; a Skullflame Shield helps",
        steps = { "Take your level 60 gear off and put the Krol'dok set on (it's level 40): it heals you when you block.",
            "Pull big packs in both wings and let them kill themselves on you.",
            "Sell in Stormwind every two runs, repair every five." },
        risk = "Those were 35 to 40 minutes of runs: with the hourly limit a real hour made about 40 to 45g. Protection also got a little slower on December 7.",
        by = "Riyani", day = 1126, url = YT .. "5iZUquDZoeg" },
    { id = "krol-paladin", most = 23, name = "Krol'dok Stronghold", class = "PALADIN", spec = "Protection", level = 60,
        low = 30, high = 59, title = "ogres in big pulls",
        needs = "4 pieces of the Krol'dok set, Uther's Strength",
        steps = { "Gather big packs of the ogres and hold them on your shield.",
            "59g was the best hour, with one 26g recipe in it. 30 to 50 is usual." },
        by = "CaptnCanes", day = 1206, url = YT .. "yDINtMw165c" },
    { id = "mara-paladin", most = 36, iid = 349, name = "Maraudon", class = "PALADIN", spec = "Protection", level = 60,
        low = 20, high = 45, run = 12, per = { 9, 9 }, title = "bosses in simple gear",
        needs = "ordinary dungeon blues; the Scepter of Celebras to skip in",
        steps = { "Kill the bosses of the inner part and sell their weapons to a vendor.", "Reset, again: five runs fit in an hour." },
        by = "CaptnCanes", day = 1125, url = YT .. "WSrfInDlUCs&t=915s" },
    { id = "strat-paladin", most = 16, iid = 329, name = "Stratholme", class = "PALADIN", spec = "Protection", level = 58,
        title = "the undead streets",
        needs = "Key to the City, a good shield, mana potions",
        steps = { "Go in by the service gate. Everything here is undead, so Exorcism and Holy Wrath work on all of it.",
            "Take one pack at a time, about seven mobs, into a corner. Consecration only hits four properly now, so half a street at once no longer works.",
            "Do Elders' Square, Festival Lane and King's Square. Leave the Gauntlet: it's all elites." },
        by = "WarcraftMaps", day = 1209, url = "https://warcraftmaps.com/gold/farms/paladin-stratholme-undead" },
    { id = "rfc-paladin", iid = 389, name = "Ragefire Chasm", class = "PALADIN", spec = "Protection", level = 20, side = "Horde",
        title = "a first solo farm, 20 to 26",
        needs = "a shield, Exorcism and Consecration (both at 20)",
        steps = { "Put up Seal of Fury, Retribution Aura and Righteous Fury.",
            "Pull with Exorcism from far off, then step back into the tunnel: the shamans stop casting and walk to you.",
            "Kill the shamans first: they heal.",
            "Sell in Orgrimmar, right outside." },
        risk = "Not much gold, but it comes early. Seen done in the beta.",
        by = "WarcraftMaps", day = 1126, url = "https://warcraftmaps.com/gold/farms/paladin-ragefire-chasm-low-level" },

    -- Hunter
    { id = "dmn-hunter", most = 45, iid = 429, name = "Dire Maul", part = "North", class = "HUNTER", spec = "Marksmanship", level = 60,
        low = 75, high = 92, run = 15, per = { 23, 25 }, title = "Tribute: only the king dies",
        needs = "Engineering 200 (Large Seaforium Charge), Lesser Invisibility Potion",
        steps = { "Sneak past the guards with your pet and Feign Death. Every guard you kill or reset takes an item out of the chest.",
            "Drink a Lesser Invisibility Potion for Guard Slip'kik's room, and blow the second door open with the charge.",
            "Keep your pet in combat with both King Gordok and Cho'Rush: then Feign Death doesn't reset them.",
            "Don't sit down to drink in that fight. If the king goes back, the tribute is lost.",
            "Open the chest. Disenchant blues worth less than a Large Brilliant Shard." },
        risk = "Hard to learn: with the walk in and the runs that fail, 40 to 50g an hour is what to count on. The chest's soulbound loot can't be handed to someone you invite afterwards any more.",
        by = "Ksuper, Arwoht, Vonahbi", day = 1209, url = YT .. "DS8tZ_oM9M4" },
    { id = "mara-hunter", most = 38, iid = 349, name = "Maraudon", class = "HUNTER", spec = "pet talents", level = 60,
        low = 40, high = 50, run = 12, per = { 6.5, 12.5 }, title = "Rotgrip, Gizlock, Princess",
        needs = "a pet that can tank, mana food and elixirs",
        steps = { "Your pet tanks. Serpent Sting does most of the damage now; Arcane Shot hardly any.",
            "Kite Rotgrip in Aspect of the Cheetah.",
            "Princess Theradras can't be stung, so save your mana for her." },
        by = "Arwoht", day = 1205, url = YT .. "ocyQaBuLYoA" },
    { id = "ulda-hunter", most = 30, iid = 70, name = "Uldaman", class = "HUNTER", spec = "any", level = 60,
        low = 40, high = 65, run = 14, per = { 13, 13 }, title = "back door, beasts into traps",
        needs = "Volley, Explosive and Frost Trap",
        steps = { "Go in by the back door.", "Pull the beasts and bats into your traps, and Volley them.", "Loot, leave, reset." },
        risk = "Timed before December 4, when Volley got a 30-second cooldown: expect less.",
        by = "Topfrag", day = 1130, url = YT .. "m9BtnJtyCyc" },
    { id = "smgy-hunter", iid = 189, wing = "Graveyard", name = "Scarlet Monastery", class = "HUNTER", spec = "Beast Mastery", level = 32,
        title = "door to Thalnos",
        needs = "a sturdy pet of your level, Freezing Trap",
        steps = { "Pull from as far as you can and fight in the corridor behind you, where nothing else sees it.",
            "The pet holds the first mob, a Freezing Trap the second. Feign Death if it goes wrong.",
            "Kill Vishas, look over the cloister for a rare (Azshir, Fallen Champion, Ironspine), and end on Bloodmage Thalnos.",
            "Sell the silk, and sell or disenchant the blues." },
        by = "WarcraftMaps", day = 1126, url = "https://warcraftmaps.com/gold/farms/hunter-scarlet-graveyard" },

    -- Rogue
    { id = "brd-rogue", most = 36, iid = 230, name = "Blackrock Depths", class = "ROGUE", spec = "Deathmark build with Preparation", level = 60,
        low = 106, high = 112, run = 12, per = { 22, 22 }, title = "pickpocket, and burst three bosses",
        needs = "pre-raid gear and world buffs; no keys",
        steps = { "Sprint through in stealth and pickpocket every pack on the way.",
            "Hurley Blackbreath: open with Premeditation, Deathmark, Shank and Rupture, then Preparation and Vanish.",
            "Finish on Verek and Warder Stilgiss. 12 minutes makes five runs an hour.",
            "With Enchanting: take Pyromancer Loregrain first as well, and disenchant the blues." },
        risk = "The 106 to 112g were show hours, with world buffs and near the best gear. Without Enchanting the same route is said to make 60 to 70g at best, and most players make far less. One wipe costs about 10 minutes.",
        by = "Sqwurrelly, KonradWoW", day = 1209, url = YT .. "Cc0eNb0LUPE" },
    { id = "brd-rogue-keys", most = 36, iid = 230, name = "Blackrock Depths", class = "ROGUE", spec = "damage build", level = 60,
        low = 81, high = 88, run = 15, per = { 22, 30 }, title = "Relic Coffers and two bosses",
        needs = "11 Relic Coffer Keys a run (bought under 30s), boot speed",
        steps = { "Stealth to the Black Vault and kill Warder Stilgiss and Verek.",
            "Open 11 of the 12 coffers, never the last: that wakes the constructs and spawns Doomgrip.",
            "Stop buying keys when they cost about 50s each." },
        by = "Sqwurrelly, FraGDhaT", day = 1204, url = YT .. "JEQaJ4jHjbo" },
    { id = "brd-rogue-pick", most = 34, iid = 230, name = "Blackrock Depths", class = "ROGUE", spec = "any", level = 58,
        low = 45, high = 55, run = 20, per = { 15, 18 }, title = "pickpocket only, no fights",
        needs = "no gear at all",
        steps = { "Stay in stealth and pickpocket along the Dark Iron Highway, the Ring of Law and the Grim Guzzler.",
            "About 20 minutes a lap, then leave and reset." },
        by = "KonradWoW", day = 1123, url = YT .. "nP9rs-GIMp8" },
    { id = "zf-rogue", most = 37, iid = 209, name = "Zul'Farrak", class = "ROGUE", spec = "any", level = 60,
        low = 80, high = 89, title = "every boss, blues disenchanted",
        needs = "Enchanting, Mallet of Zul'Farrak, near pre-raid gear",
        steps = { "Kill all the bosses, Gahz'rilla and the pyramid event.", "Disenchant what's worth less than a Large Radiant Shard, sell the rest to a vendor." },
        risk = "That hour counted shards at about 2g 50s. They sell for under 2g now.",
        by = "Atixus", day = 1203, url = YT .. "DhacQGzXxhA" },
    { id = "dme-rogue", most = 27, iid = 429, name = "Dire Maul", part = "East", class = "ROGUE", spec = "any", level = 60,
        low = 70, high = 70, title = "four chests, three book spots",
        needs = "Lockpicking; someone in your group to reset it for you",
        steps = { "Stealth to the four chests and the three places a Dusty Tome can lie.", "A class book can sell for 50g, so much of it comes in lumps. This is the average of six hours." },
        by = "Rogue's Diary", day = 1128, url = YT .. "3RRlGN5juyE&t=309s" },
    { id = "ulda-rogue", most = 45, iid = 70, name = "Uldaman", class = "ROGUE", spec = "Combat or Subtlety", level = 58,
        low = 65, high = 65, title = "stealth to the bosses",
        needs = "Enchanting, boot speed; auction house gear is enough",
        steps = { "Sneak past the trash and kill only the bosses.", "Disenchant what they drop: the shards are the money.", "Look out for the level 40 to 43 packs: they can still kill you when they catch you." },
        risk = "The quick runs for just the first boss no longer pay: its blues sell for half.",
        by = "Forever Stacks", day = 1130, url = "https://foreverstacks.com/classes/rogue/" },
    { id = "smgy-rogue", iid = 189, wing = "Graveyard", name = "Scarlet Monastery", class = "ROGUE", spec = "Subtlety", level = 30,
        title = "stealth to the rares",
        needs = "Preparation; an Advanced Target Dummy helps",
        steps = { "Stealth past the two Sentries: along the west wall for the first, Distract for the second.",
            "Look which rare is up: Azshir the Sleepless, Fallen Champion or Ironspine.",
            "Fight it with Riposte and stuns, and sell the blue. Nothing up? Leave and reset." },
        risk = "Ironspine's poison cloud is the hardest. The chests that paid here in the beta are gone.",
        by = "WarcraftMaps, Gold Route", day = 1126, url = "https://warcraftmaps.com/gold/farms/rogue-scarlet-graveyard-chests" },
    { id = "gnomer-rogue", iid = 90, name = "Gnomeregan", class = "ROGUE", spec = "any", level = 30,
        title = "Viscous Fallout alone",
        needs = "sharpening stones",
        steps = { "Jump down onto the cog to get to his room.",
            "He walks all around it. First clear the oozes and elementals by the outer wall, then pull him there, your back to the wall.",
            "Use sharpening stones: poisons do nothing to him." },
        risk = "A vendor pays for what he drops, so it's small money.",
        by = "Ranked Boost, Gold Route", day = 1129, url = BOOST },
    { id = "rfk-rogue", iid = 47, name = "Razorfen Kraul", class = "ROGUE", spec = "any", level = 30,
        title = "stealth to Aggem Thorncurse",
        needs = "Kick",
        steps = { "Stealth right, then left, to Aggem.", "Kill the boar spirits he calls as they come, and Kick his Chain Heal.", "Sell Thornspike to a vendor." },
        risk = "About 70s a run: small money.",
        by = "Ranked Boost, Gold Route", day = 1129, url = BOOST },
    { id = "wc-rogue", iid = 43, name = "Wailing Caverns", class = "ROGUE", spec = "any", level = 20,
        title = "Lord Cobrahn",
        needs = "Sap, bandages",
        steps = { "Sap Cobrahn, and bandage when you need to.", "Kill his pythons.", "When he turns into a snake, burst him down.", "He can drop the Leggings of the Fang." },
        by = "Gold Route", day = 1129, url = "https://goldroute.net/farms/rogue/" },

    -- Priest
    { id = "dme-priest", most = 27, iid = 429, name = "Dire Maul", part = "East", class = "PRIEST", spec = "Shadow", level = 60,
        low = 60, high = 90, title = "books, bosses and chests",
        needs = "Strong Anti-Venom, mana food; Enchanting, Herbalism or Mining add to it",
        steps = { "Levitate to drop down into the lower part.",
            "Pull Hydrospawn up and down the ledge, and kill the small Hydrolings first, while they're at half health.",
            "Pulled too much? Stand on a pillar: the pack resets.",
            "Look at every place a book can lie. Books and the Ace of Elementals are the big money." },
        risk = "With no book at all it's about 60 to 70g an hour.",
        by = "TempOH", day = 1208, url = YT .. "aCdunKp3fp8" },
    { id = "mara-priest", most = 35, iid = 349, name = "Maraudon", class = "PRIEST", spec = "Shadow", level = 60,
        low = 45, high = 50, run = 10, per = { 9, 9 }, title = "Gizlock, Princess, Rotgrip",
        needs = "Scepter of Celebras",
        steps = { "Skip to the waterfall with the Scepter.", "Put up Shadow Protection and Fear Ward.",
            "Kill Tinkerer Gizlock, Princess Theradras and Rotgrip: 9 to 12 minutes.", "Mining adds about 5g an hour." },
        by = "Toleduck, CTkidney", day = 1129, url = YT .. "yTdwrGYOpNY" },

    -- Shaman
    { id = "mara-shaman", most = 19, iid = 349, name = "Maraudon", class = "SHAMAN", spec = "Enhancement or Elemental", level = 60,
        low = 45, high = 60, run = 10, title = "three bosses (Tauren outrun them)",
        needs = "Scepter of Celebras; near pre-raid gear unless you're a Tauren",
        steps = { "Tauren: build up Plainsrunning on the way, and circle Princess's rock shocking her. Do the same to Rotgrip on Water Walking, and he never touches you.",
            "Anyone else: burst Tinkerer Gizlock with a two-hander.",
            "For Princess Theradras take a shield and Flametongue, and use Flame and Frost Shock: Nature does nothing to her. Step out of her dust cloud and heal.",
            "Keep your trinket and a potion for Rotgrip. Luffa, or Stoneform for a Dwarf, takes his bleed off." },
        by = "NickTew, Phemeto", day = 1209, url = YT .. "K7vkYO9AFOc" },
    { id = "scholo-shaman", iid = 289, name = "Scholomance", class = "SHAMAN", spec = "Elemental", level = 58,
        title = "two rooms for Dark Runes",
        needs = "mana potions, an Ankh, and the key if the door wants one",
        steps = { "Only do the Chamber of Summoning and the hall beside it: the Dark Summoners and Necromancers there carry the runes.",
            "Fight from a doorway. Stoneclaw Totem takes the pack off you, Earth Shock stops Shadow Bolt Volley.",
            "Leave the Reliquary alone." },
        risk = "Don't open chests through walls in here: players lost trade, mail and the auction house for a week over it.",
        by = "WarcraftMaps", day = 1126, url = "https://warcraftmaps.com/gold/farms/shaman-scholomance-dark-runes" },

    -- Mage
    { id = "shaper-mage", most = 29, name = "Shaper's Terrace", class = "MAGE", spec = "Frost", level = 60,
        low = 100, high = 100, run = 23, per = { 39, 40 }, title = "everything around the crystals",
        needs = "Skinning or a friend helps",
        steps = { "Skip the bosses and gather almost everything in the place: about 6 minutes.",
            "Bring it to the last room and kite it back and forth around the crystals with Blizzard, about 16 minutes.",
            "Past about 120 mobs you gain little: Blizzard's damage is capped." },
        risk = "Only one pull was timed. Looting and gathering again take time, so even an expert's hour is nearer 45 to 60g. How the pack runs around the crystals is the trick, so it may be changed.",
        by = "Solheim Gaming, Frostadamus", day = 1129, url = YT .. "waY-rqLjj1s&t=203s" },
    { id = "krol-mage", most = 45, name = "Krol'dok Stronghold", class = "MAGE", spec = "Frost", level = 60,
        low = 100, high = 100, aim = true, run = 12, per = { 20, 20 }, title = "80 to 100 ogres in one pull",
        needs = "about 3,000 health, 5,000 mana, 200 Spirit, the Insight enchant",
        steps = { "First kill the two groups of three wolf riders: their roots are what gets you killed.",
            "Start where the marked boss stands and let the ogres pull each other, without waking him.",
            "Use mana potions and all three mana gems as you go." },
        risk = "100g is what the player aims for, not a timed hour. After hours of practice one pull in ten still ends in death.",
        by = "Paz Indoors, Ashenwave", day = 1207, url = YT .. "981rRtoxESQ" },
    { id = "st-mage", most = 20, iid = 109, name = "Sunken Temple", class = "MAGE", spec = "Frost", level = 52,
        low = 40, high = 80, run = 15, per = { 24, 25 }, title = "the ledge pull, while you level",
        needs = "Skinning for the higher figure",
        steps = { "Gather a big pack and Blizzard it from the ledge.", "Skin it all: that's the difference between 40 and 80g.", "About four runs an hour, with good experience from 52." },
        by = "Broog", day = 1116, url = YT .. "ThMKbcktgdw&t=801s" },
    { id = "dmn-mage", most = 16, iid = 429, name = "Dire Maul", part = "North", class = "MAGE", spec = "Frost", level = 58,
        low = 35, high = 50, run = 12, title = "hyena packs",
        needs = "nothing special",
        steps = { "Gather the hyenas in the north wing and kill them together.", "Sell the loot, leave, reset." },
        by = "Gold Route", day = 1129, url = "https://goldroute.net/farms/mage/" },
    { id = "mara-mage", iid = 349, name = "Maraudon", class = "MAGE", spec = "Frost", level = 54,
        title = "in at orange, out at purple",
        needs = "boot speed, Nature and Shadow Protection Potions",
        steps = { "Go in by the orange side. The larvae in the Noxious Hollow come eight at a time: Frost Nova, then Blizzard.",
            "Cross by the gap at the blue pool to the purple side, and walk out of its door: no hearthstone needed.",
            "Pick the herbs and ore on the way." },
        by = "WarcraftMaps", day = 1126, url = "https://warcraftmaps.com/gold/farms/mage-maraudon" },
    { id = "smcath-mage", iid = 189, wing = "Cathedral", name = "Scarlet Monastery", class = "MAGE", spec = "Frost", level = 60,
        title = "Mograine calls everyone",
        needs = "Ice Block and Ice Barrier",
        steps = { "Run past the courtyard into the Cathedral and wake Scarlet Commander Mograine: everything left alive inside comes to you.",
            "When your first Ice Barrier breaks, Ice Block: the pack bunches up around you.",
            "Kill the pack, then Mograine and Whitemane." },
        risk = "Do it at 60: mobs hit harder in Forever and your slows are weaker.",
        by = "WarcraftMaps, Ranked Boost", day = 1126, url = "https://warcraftmaps.com/gold/farms/mage-scarlet-cathedral" },

    -- Warlock
    { id = "dme-warlock", most = 27, iid = 429, name = "Dire Maul", part = "East", class = "WARLOCK", spec = "Affliction", level = 60,
        low = 54, high = 59, run = 22, per = { 20, 30 }, title = "books, herbs, a borrowed demon",
        needs = "a sacrificed Felhunter, boot speed; Herbalism for that figure",
        steps = { "Take over a Hellcaller with Subjugate Demon and set it on the imps, then on Hydrospawn.",
            "Look at the book spots and chests, and pick the herbs." },
        risk = "Much of it is books, which may not drop.",
        by = "Grapemint, Solelock", day = 1214, url = YT .. "Dn6f-9HfQxs" },
    { id = "mara-warlock", most = 35, iid = 349, name = "Maraudon", class = "WARLOCK", spec = "Affliction", level = 60,
        low = 40, high = 50, run = 11, per = { 8, 10 }, title = "Rotgrip walks, you don't wait",
        needs = "Scepter of Celebras, boot speed, a sacrificed Felhunter",
        steps = { "From the ledge, put Bane of Doom on Rotgrip and walk off. He needs over a minute to reach you.",
            "Meanwhile kill Tinkerer Gizlock from range, out of his gun's reach.",
            "Kite Rotgrip towards the Princess with your damage over time on him. He slows down when he's low.",
            "Circle Princess Theradras for about two and a half minutes. Her dust cloud is when you can stand and cast." },
        risk = "If a hydra comes along with Rotgrip, put Curse of Exhaustion on it and kite both.",
        by = "Railgan, Solelock", day = 1204, url = YT .. "RrxFkbhFJ8k" },
    { id = "smgy-warlock", most = 4, iid = 189, wing = "Graveyard", name = "Scarlet Monastery", class = "WARLOCK", spec = "any", level = 30,
        title = "rares with a Voidwalker",
        needs = "a Voidwalker, and a Felhunter for Azshir",
        steps = { "Send Eye of Kilrogg ahead to see which rare is up.", "Put your damage over time on it while the Voidwalker holds it.", "For Azshir the Sleepless use the Felhunter, to dispel his drain." },
        by = "Gold Route", day = 1129, url = "https://goldroute.net/farms/warlock/" },

    -- Druid
    { id = "brd-druid", most = 36, iid = 230, name = "Blackrock Depths", class = "DRUID", spec = "Feral", level = 60,
        low = 60, high = 86, run = 21, per = { 30, 30 }, title = "stealth between the bosses",
        needs = "pre-raid gear",
        steps = { "Stealth past the dogs along the left wall.",
            "Kill Bael'Gar, then in the Grim Guzzler the Barman and Phalanx: 13 minutes, out and reset.",
            "Or go on to seven bosses, with Lord Incendius last: 21 minutes for about 30g.",
            "Leave the fire elementals near the end: not worth the time." },
        by = "Lederen", day = 1209, url = YT .. "xMBl7xGAvjE" },
    { id = "zf-druid", most = 38, iid = 209, name = "Zul'Farrak", class = "DRUID", spec = "Feral or Balance", level = 58,
        low = 40, high = 70, title = "bosses, and the pyramid once",
        needs = "Mallet of Zul'Farrak; Enchanting for the higher figure",
        steps = { "Kill the bosses, with the pyramid event once an hour.", "Summon Gahz'rilla with the Mallet.", "With Enchanting, disenchant what's worth less than a Large Radiant Shard." },
        by = "Forever Stacks", day = 1208, url = "https://foreverstacks.com/classes/druid/" },
    { id = "ulda-druid", most = 13, iid = 70, name = "Uldaman", class = "DRUID", spec = "Feral", level = 60,
        low = 60, high = 60, run = 12, per = { 12, 12 }, title = "more than the first boss",
        needs = "Enchanting helps",
        steps = { "Don't stop at the first boss: go on to the next ones as well." },
        risk = "Only told in a video about Maraudon, not shown. The Obsidian Sentinel's blues sell for half of what they did.",
        by = "Lederen", day = 1127, url = YT .. "ht3CrjrwbdY&t=219s" },
    { id = "mara-druid", most = 35, iid = 349, name = "Maraudon", class = "DRUID", spec = "Feral or Balance", level = 60,
        low = 50, high = 50, run = 12, per = { 10, 15 }, title = "four bosses",
        needs = "a water walking elixir as Balance; someone to reset it",
        steps = { "Kill Landslide, Princess Theradras, Rotgrip and Tinkerer Gizlock.", "Balance: use the water walking elixir for Rotgrip.", "The two-handed weapons sell best at a vendor." },
        by = "Lederen, Holdherhand", day = 1127, url = YT .. "JXDjpqfQor0" },
    { id = "stocks-druid", most = 23, iid = 34, name = "Stormwind Stockade", class = "DRUID", spec = "Feral", level = 60, side = "Alliance",
        low = 34, high = 40, run = 10, per = { 6.8, 6.8 }, title = "needs the least gear",
        needs = "nothing",
        steps = { "Clear it in about 10 minutes, then sell in Stormwind outside.", "The hourly limit leaves 10 minutes free: use them at the auction house." },
        by = "Lederen", day = 1203, url = YT .. "XRxkODvbllU" },
}

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
function Z.dayText(day) return (day % 100) .. " " .. MONTHS[math.floor(day / 100)] end

local function span(low, high, unit)
    local function n(v) return v == math.floor(v) and ("%d"):format(v) or ("%.1f"):format(v) end
    return (low ~= high and (n(low) .. "-" .. n(high)) or n(high)) .. unit
end
function Z.goldText(f) return f.high and (span(f.low, f.high, "g/h") .. (f.aim and " aim" or "")) end
function Z.runText(f) return f.per and span(f.per[1], f.per[2], "g") end
function Z.place(f)
    local part = f.wing or f.part
    return f.name .. (part and (" " .. part) or "")
end
function Z.mostText(f) return f.most and ("%dg/h"):format(f.most) end
function Z.mid(f) return f.high and (f.low + f.high) / 2 end
-- rank is what the farms are put in order by: what most make, or a claim nobody checked at less
-- than half, as the ones that were checked came out at about that.
function Z.rank(f) return f.most or (f.high and Z.mid(f) * 0.4) or 0 end

-- Since the first days of December the mobs of level 50+ dungeons hit harder and some of what
-- their bosses drop sells for a fifth, so a figure from before then is likely too high.
local TOUGH = { [109] = true, [230] = true, [289] = true, [329] = true, [349] = true, [429] = true }
function Z.dated(f) return (f.high and f.day < 1207 and (TOUGH[f.iid or 0] or f.name == "Shaper's Terrace")) and true or false end

-- rows lists the farms of a class (or "ALL"), the ones you could do now first, best gold first.
function Z.rows(class, level, side)
    local list = {}
    for _, f in ipairs(Z.farms) do
        if class == "ALL" or f.class == class then
            local row = { key = "cheese:" .. f.id, farm = f }
            if f.side and side and f.side ~= side then row.status, row.why = "no", f.side .. " only"
            elseif level >= f.level then row.status, row.why = "ok", "level OK"
            else row.status, row.why = level >= f.level - 3 and "risky" or "no", "from " .. f.level end
            list[#list + 1] = row
        end
    end
    table.sort(list, function(a, b)
        if (a.status == "ok") ~= (b.status == "ok") then return a.status == "ok" end
        local x, y = Z.rank(a.farm), Z.rank(b.farm)
        if x ~= y then return x > y end
        return a.key < b.key
    end)
    return list
end

-- of lists a class's farms in a dungeon (one wing of it, where the farm is in one).
function Z.of(iid, wing, class)
    local list = {}
    for _, f in ipairs(Z.farms) do
        if iid and f.iid == iid and f.class == class and (not f.wing or not wing or wing == "" or f.wing == wing) then list[#list + 1] = f end
    end
    return list
end

-- text is the whole guide, as lines of { text, r, g, b }.
function Z.text(f)
    local out = {}
    local function add(t, r, g, b) out[#out + 1] = { t, r or 1, g or 1, b or 1 } end
    add(Z.className(f.class, true) .. " (" .. (f.spec == "any" and "any spec" or f.spec) .. "), from level " .. f.level .. (f.side and (", " .. f.side .. " only") or "") .. ".")
    if f.most then add("Expect about " .. f.most .. "g an hour. That's Forever Stacks' estimate for most players, at mid-December prices in the US.", 1, 0.82, 0) end
    if f.high then
        add((f.aim and "What its player aims for: " or "Best claimed: ") .. span(f.low, f.high, "g/h") .. (Z.runText(f) and (", " .. Z.runText(f) .. " a run") or "")
            .. (f.run and (", about " .. f.run .. " minutes a run") or "") .. "."
            .. (f.most and "" or " Nobody has checked that, so expect well under half."), 0.8, 0.8, 0.8)
    elseif not f.most then
        add("Nobody says what it makes an hour.", 1, 0.82, 0)
    end
    add("You need: " .. f.needs .. ".", 0.8, 0.8, 0.8)
    for i, s in ipairs(f.steps) do add(i .. ". " .. s) end
    if f.risk then add("Careful: " .. f.risk, 1, 0.67, 0.2) end
    if Z.dated(f) then add("From before December 7. Since then the mobs here hit 10% harder and some boss materials sell for a fifth, so that claim is likely too high now.", 1, 0.67, 0.2) end
    add("By " .. f.by .. ", " .. Z.dayText(f.day) .. ".", 0.6, 0.6, 0.6)
    return out
end

-- The guide in a window, with the link to copy: the game can't open a web page.
local win
function Z.show(f)
    if not win then
        win = ns.skin.window("FarmForeverGuide", "FarmForever guide")
        win:SetSize(520, 400)
        win:SetPoint("CENTER")
        win:SetFrameStrata("DIALOG")
        win:SetMovable(true)
        win:EnableMouse(true)
        win:RegisterForDrag("LeftButton")
        win:SetScript("OnDragStart", win.StartMoving)
        win:SetScript("OnDragStop", win.StopMovingOrSizing)
        tinsert(UISpecialFrames, "FarmForeverGuide")
        win.head = win:CreateFontString(nil, "OVERLAY", ns.skin.font("large"))
        win.head:SetPoint("TOPLEFT", 16, -38)
        win.head:SetWidth(488)
        win.head:SetJustifyH("LEFT")
        win.body = win:CreateFontString(nil, "OVERLAY", ns.skin.font("normal"))
        win.body:SetPoint("TOPLEFT", 16, -64)
        win.body:SetWidth(488)
        win.body:SetJustifyH("LEFT")
        win.hint = win:CreateFontString(nil, "OVERLAY", ns.skin.font("dim"))
        win.hint:SetPoint("BOTTOMLEFT", 16, 42)
        win.hint:SetText("The full guide: click the link, press Ctrl+C, and paste it in your browser.")
        win.link = ns.skin.edit(win)
        win.link:SetSize(480, 22)
        win.link:SetPoint("BOTTOMLEFT", 20, 14)
        win.link:SetAutoFocus(false)
        win.link:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
        win.link:SetScript("OnEscapePressed", function() win:Hide() end)
        -- It's there to copy: typing in it puts the link back.
        win.link:SetScript("OnTextChanged", function(self, typed)
            if typed and win.url then
                self:SetText(win.url)
                self:HighlightText()
            end
        end)
    end
    win.url = f.url
    win.head:SetText(Z.place(f) .. ": " .. f.title)
    local parts = {}
    for _, l in ipairs(Z.text(f)) do
        parts[#parts + 1] = ("|cff%02x%02x%02x%s|r"):format(l[2] * 255, l[3] * 255, l[4] * 255, l[1])
    end
    win.body:SetText(table.concat(parts, "\n\n"))
    win.link:SetText(f.url)
    local h = win.body.GetStringHeight and win.body:GetStringHeight()
    win:SetHeight(math.max(260, (type(h) == "number" and h or 260) + 64 + 76))
    win:SetScale(ns.skin.textScale())
    win:Show()
    if win.Raise then win:Raise() end
    return win
end
