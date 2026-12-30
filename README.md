# FarmForever

[![Tests](https://github.com/hisXLNC/FarmForever/actions/workflows/tests.yml/badge.svg)](https://github.com/hisXLNC/FarmForever/actions/workflows/tests.yml)

A World of Warcraft: Forever addon that finds where **your** character makes the most gold per hour. It takes your level, gear, stats and spec into account, and leaves out places you can't farm. It works entirely in the game: there's no app to install.

For every farm spot it shows an estimate, and the three numbers it's made from:

| | What it means |
|---|---|
| **Main drops** | The items that make most of the money there, each with its auction house price now (grey when only a vendor price is known, or a vendor pays more). Hover the spot for how often each drops, where its price comes from, and how the price moved this week. |
| **Expected** | The best guess of what you'll make an hour, and what the list is ranked by. Until someone has farmed a spot, it's the same as *By your stats* (marked *stats*). After that it moves towards what you and players like you actually made, the more time is spent farming there. |
| **By your stats** | Worked out from your character alone: how fast your level, gear and spec should kill the mobs there, resting, looting and walking time, and what they drop at current auction house prices. |
| **You made** | What you actually made an hour there, at about your current level. |
| **Players like you** | What other FarmForever players of about your level and gear made there (the middle figure of them). |
| **For you** | *safe*, *risky* or *can't*, judged against your character (below). Hover a spot for the reason. |

You don't have to kill or loot anything to get an estimate. Spots come from four places:
- **The game database:** every mob spawn in the world, with each mob's loot table, coin, health and respawn time. Every spot about your level gets a figure before anyone has farmed it: what a kill is worth from its loot table at your auction house prices, how much walking the number of mobs there means, and no more kills an hour than they respawn.

  The database is the original game's, updated with WoW: Forever's own changes: mobs whose levels, rank (Mine Spider is elite now) or spawns changed, about 350 mobs Forever added, and the items Forever says each mob drops. Drops Forever added show in a spot's tooltip with their prices, but nobody knows how often they drop, so they count for nothing until players loot them. The same goes for the spawns, respawns and coin of mobs Forever added: rough until players farm them. Zones Forever added (Zephras Isle, Riverglades, Mount Hyjal, Shen'dralas) are in too: no database has their map IDs, so FarmForever finds them by name in the game. For mobs Forever added, the database can't always tell a friendly NPC or a critter from a mob; once you see one in the game, it's left out. Festival and world-event mobs are left out, as they aren't always there.
- **Mobs you see:** their nameplates as you pass by, and mobs you hover over or target.
- **Other players:** their sightings and farming are shared, so spots you've never been to are listed too. A spot other players discovered is marked **found**, and FarmForever tells you in chat when one beats the best of the rest (at most once an hour; switch it off in Settings).
- **Popular farms from guides:** about 35 well-known open-world farms (elementals, cloth camps, skinning routes) for levels 5 to 60, marked *Guide* in blue. Guides say these come from the original game and aren't all confirmed in WoW: Forever, so real numbers replace them as soon as anyone sees or farms the mobs there.

The list is always ranked at your auction house prices. When a spot's main drop gets cheaper, the spot drops down the list. It's marked **over-farmed** when that drop's price has fallen 15% or more in a week, or half as much again is for sale. A spot is marked **busy** when other FarmForever players have farmed there in the last 3 hours, and its estimate is lowered, since there are fewer mobs to go round.

A spot is *safe* when its mobs are at most 1 level above you, aren't elites, die in under a minute, and cost you less than 60% of your health a kill (worked out from your health and armor against the mobs' level). Spots are hidden, and the overlay says farming there is ineffective, when:
- the mobs are 3 or more levels above you
- the mobs are elites. That's the default; tick **Include elite mobs** in Settings (or type `/ff elites`) and elites are judged like any mob, by whether your level, damage and health can handle them, and stay *risky* until you're 3 levels above them
- fewer than 3 mobs spawn there, so you'd stand waiting for them, unless players have really farmed it (20 kills counted there). A mob that was only seen in passing, somewhere the game database doesn't know, is *risky* until someone farms it
- the mobs would take more health than you have
- the mobs take over a minute to kill
- players like you keep dying there: more than one death in 20 kills, and at least 3 deaths, since one or two can be bad luck

What you really do counts for more than these rules: mobs you keep killing without dying are *risky* after 5 kills and *safe* after 20. That goes for elites too when they're included; with elites off, they stay out.

A spot is marked *risky* instead of hidden when the mobs are 2 levels above you, a kill costs most of your health, or players like you sometimes die there (at least 2 deaths).

Your own messages never count as another player's, however the game writes your name on them.

## Install

1. Download `FarmForever-vX.Y.Z.zip` from [Releases](https://github.com/hisXLNC/FarmForever/releases).
2. Unpack it into `World of Warcraft\_forever_\Interface\AddOns`, so that you end up with `AddOns\FarmForever\FarmForever.toc`.
3. Start the game and type `/ff`.

To try a copy of the source instead, `python tools/install.py "<...>\Interface\AddOns"` copies it in and stamps it with the last release's number and `-dev`.

If the game lists the addon as out of date, type `/dump (select(4, GetBuildInfo()))` in chat. Put the number it shows on the first line of `FarmForever.toc`.

## Using it

- `/ff` opens the window, which has **Farm spots**, **Gathering**, **Dungeons**, **Class farms**, **History** and **Places** tabs.
  - **Cards** under the tabs sum up what the tab shows: the best spot for you now, the spot you're in and your kill speed; on History, today, the last 7 days, your best session and your average.
  - **Search** the farm spots and gathering spots by place, mob or what drops, and narrow them with **Safe only**, **This zone** and **Starred**.
  - **Star** a spot (click its star, or right-click the row) to keep it at the top. Right-click a row to **hide** a spot you don't want suggested; `/ff unhide` or Settings > Farming brings hidden spots back. **Too crowded** in the same menu (or `/ff crowded` where you stand) hides it for 2 hours only.
  - **XP/h** and **Gold+XP**, until level 60: the experience a spot should give an hour, and how good it is for gold and experience together. Click either heading to list the spots by it.
  - **loses rep** marks spots where a kill costs you standing with a faction. FarmForever learns that from what the game says after a kill.
  - Next to a price, an orange **3 listed** means few are for sale, so it may sell slowly or for less, and a grey **6d old** means the price hasn't been seen for that long (Settings > Prices sets how old counts). When far fewer than usual are for sale, at many times an item's usual price, its usual price counts instead.
  - **Gathering** ranks herb and ore spots the same way, from what you and others gathered and every node in the game database, and marks the ones that need more skill than you have.
  - On Gathering, the **Skill needed** column says the most skill a node there needs (green when you have it), and **If skill were** shows what you could gather if your Mining or Herbalism were at another skill (only the ones you have; both if you have neither), up to the most any node needs. Nodes of a gathering profession you don't have are left out, so a miner sees ore and no herbs; tick **Other professions** to see them too. Tick **Show can't farm** to list the spots that need more skill than you have.
  - **Dungeons** judges every dungeon as a farm for you alone: what a run of all you can kill makes and takes, what it makes an hour run after run, and whether you'd live through it. Each mob's real health, damage and loot are used, and how many come at you at once. **Safe** means you should manage all of it, **risky** that some of it is too much for you; hover a row to see which mobs. Bosses' soulbound gear counts at vendor price, and no more than 5 runs an hour count, as that's all the game allows. Runs you or players like you do alone move the estimate to what's really made; group runs are listed apart. It doesn't know about keys, or tricks of your class.
  - **Class farms** lists the dungeons players of each class have found a way to farm alone: the trick, step by step, what it needs, and the link to their own guide. **Expect** is what most players should make an hour ([Forever Stacks](https://foreverstacks.com/classes/)' estimate); **Best claimed** is what the guide's own player says, usually a good hour in top gear. It opens on your class; the buttons show the others.
  - **History** lists your past sessions: where, how long, how many kills and what you made an hour.
  - **Places** is a log of the time you spend in each place (zone and subzone), day by day, with your kills there and what you gained (coin, and items at what they sold for when you looted them). Time away (AFK) isn't counted. Settings > Your data sets how long it's kept: from today only to a year, or forever (30 days to start with).
  - Hover a spot to see each mob's kill time and value per kill, and its best drops.
  - Click a spot to route there. With [Polestar](https://www.curseforge.com/wow/addons/polestar) installed, its arrow takes you around the terrain, by flight path and boat when that's quicker, and lets go when you arrive. Otherwise [TomTom](https://www.curseforge.com/wow/addons/tomtom)'s arrow points the way. Either way the spot gets a pin on your map.
  - With Polestar, the **Trip** column says how long it takes to get there from where you are, and the list counts it: a spot a little richer but 40 minutes away doesn't beat a good one next door.
  - Hover a spot to see what to farm there, its main drops at your prices and how those prices moved this week.
  - **For level** shows where to farm at another level. Type a level, use the arrows, or scroll the mouse wheel over it; **Mine** goes back to yours. FarmForever imagines you geared as well for that level as you are now, so mobs of that level take about as long to kill as mobs of your level do now: your damage, health and armor are multiplied by how much more health that level's mobs have. Those figures are shown in blue and marked *imagined*, the columns say which level they're for, and the top line compares the imagined damage with yours. *You made* then shows what you made when you were about that level. The overlay and chat suggestions always stay on your real level.
  - Click any column heading to sort by it, again to turn it round, and once more for the usual order. Drag the edge of a heading to resize that column (double-click the edge to reset it); the window widens with it. Drag the bottom-right corner to make the list taller.
- **The overlay** is a small panel you can drag anywhere, with where you are and the session's time on top, then what you've gained and your gold an hour in large figures. Each row has a label:
  - **Gained:** what you've gained this session, roughly (the coin you looted plus the items at what they sell for now), how much an hour, and the coin and items apart
  - **Today:** all you've gained today
  - **Goal:** when you set a gold goal for the day (Settings > Overlay, or `/ff goal 500`), a bar shows how far along you are and how long it'll take at your rate
  - **Pace:** your kills and how long each takes, against how long it could
  - **Spot:** how you're doing against the spot's estimate; hover the overlay to see what the estimate is made of
  - **Better:** a better spot nearby, if there is one
  - **Drops here:** a table of the mats that drop from the mobs you're killing now (the ones you've killed in the last 3 minutes): how many you got, the chance a kill drops each, what each sells for, and how its price moved this week. Grey vendor trash is added up on one line.
  - **Last line:** the room left in your bags, and how old your auction prices are
  Set it to **compact** (Settings > Overlay, its right-click menu, or `/ff compact`) and it shrinks to one line, with what you've gained, the rate and the time, until the mouse is over it.
  Settings > Overlay > Rows picks which rows it shows: the coin and items split, today's total, the kill pace, how the spot is doing, a better spot, the drops, bag space and price age.
  Right-click the overlay for options. Set it to click through (in settings, its right-click menu, or `/ff clickthrough`) and the mouse goes to the game behind it; hold Alt to click, drag or right-click it.
- **The minimap button** opens the window; right-click it for settings, drag it to move it.
- **Settings:** Esc > Options > AddOns > FarmForever, or `/ff settings`, with a search box that finds a setting by its name or by what it does and takes you to it, and seven sections: **Look** (the modern flat theme, or classic with the game's own windows and buttons; `/ff theme modern` or `/ff theme classic`; and the font and text size, for the window and the overlay), **Overlay** (what it shows, compact, the gold goal, lock, click through, size, opacity, background), **Farming** (elite mobs, places you can't farm, time per kill, hidden spots), **Prices** (auction house reading, vendor-only prices, how old a price can be, the few-listed warning), **Alerts** (better spots, new spots, bags nearly full, a recap when a session ends, the minimap button), **Sharing** and **Your data**.
- **More commands:**
  - `/ff overlay` shows or hides the overlay.
  - `/ff compact` shrinks the overlay to one line, or back. `/ff goal 500` sets a gold goal for the day (0 for none).
  - `/ff crowded` hides the spot you're at for 2 hours. `/ff unhide` brings back the spots you hid.
  - `/ff clickthrough` lets clicks go through the overlay to the game, or stops that. Hold Alt to use the overlay while it's on.
  - `/ff go` routes you to the best spot for you right now.
  - `/ff new` starts a new session.
  - `/ff export` gives you your data as a code to paste to friends (on Discord, say), and `/ff import` adds a friend's code. Handy when the hidden channel doesn't work for you.
  - `/ff contribute` gives you a code to send in to the **shared store**, so players who install the addon later start with your data (see Sharing below).
  - `/ff check` shows whether everything is working: stats, nameplates, kills, the auction house, sharing and the game database. Copy it into a bug report if something's off.
  - `/ff minimap` shows or hides the minimap button.
  - `/ff help` lists the commands.

## How it works

**Experience.** It comes from the same kills an hour as the gold, times what a mob of its level gives at yours: the original game's formula at first, corrected by what your own kills gave once 20 have been counted. The rested bonus isn't counted, as it runs out, and neither are kills in a group. Once you farm a spot, its figure moves towards what you really got there. Experience isn't shared with other players.

**Skinning.** A mob's skins count towards what a kill is worth when you know Skinning and have the skill its level takes (five times its level past 20, ten a level from 10 to 20), and skinning adds a few seconds to each kill.

**Kill speed and danger.** FarmForever reads your character sheet whenever you're out of combat, and works out the damage you should deal from:
- your weapon damage and speed
- your critical strike chance
- your spell power and spell critical strike chance
- your class and spec, for example a hunter's pet and a caster's spells

It compares that with the mob's health (from targeting it), its level and whether it's an elite. That gives how long a kill should take, how much health it costs you (after your armor), and how long you'd rest between kills. Add the time you spend looting and walking to the next mob, and you get kills per hour. Kills per hour times what a kill is worth is what you should make. Under **Settings**, you can change the looting and walking time.

**Finding spots.** Whenever a mob's nameplate shows up, or you hover over or target a mob, out of combat, FarmForever notes the mob's level, health and kind, and the spot you're at. Each map is split into a 10 by 10 grid of spots. Enemy nameplates need to be switched on (press V) for this to work as you ride around.

Until someone loots a mob, its value per kill comes from the game database's loot table, or a guess from its level when it isn't in the database. The loot table counts as 20 kills, so real loot takes over as kills add up. The tooltip says where each figure comes from.

**Drop chances on WoW: Forever.** The loot tables come from the original game, and WoW: Forever changed some drops and added others. So FarmForever also ships the drop chances players counted on WoW: Forever itself, from [Drop Tables](https://github.com/valcheffnet/DropTables): over 100,000 kills of about 2,600 mobs, skinning included. They're blended with the original tables, each counted kill weighing as much as one of the table's 20. A mob counted often therefore goes by what really drops on Forever, and the drops Forever added get a chance once players have seen them. A drop Forever added that never showed up in 50 or more counted kills is listed as rare. All of this is in the addon itself, so you don't need any other addon for it.

**Loops.** Where a spot's mobs or nodes come back too slowly to keep you busy for an hour, the figure is for a loop: you clear the spot, then the best of the spots around it, and come back. An hour is filled with the spot itself first and then with the neighbours that pay best for the time they take, the ride there included. Mob loops take in the spots right next to it that are no more dangerous for you; gathering loops take in the spots up to two away that you have the skill for. A loop is listed once, at the best spot in it (marked *loop*, and the tooltip says what it takes in), and a spot belongs to one loop only, so no mobs or nodes are counted twice.

**Lucky drops.** A recipe worth 250g that drops once in three hours doesn't make a spot worth 80g an hour, as most hours see none. A drop you'd see less than once an hour counts for less the rarer it is, a drop players only counted a few times counts by the least it's likely to be, and the tooltip names the best one a spot could still give you.

**Node spacing.** Other players are taken to get to half of the herbs and ore first, so you also ride to spots that are empty. Each kind of node counts by how many of it come up in an hour. How long a node takes is worked out from how many are up in the spot at a time: the more there are, the closer together they are. The ride between them is at the speed the addon has seen you ride (on foot until it has), plus about 20 seconds to gather, loot and mount again. Where the database doesn't know how many nodes there are, it's a minute a node.

**Mob density and respawns.** A spot is a tenth of the map each way. The looting and walking time per kill is 15 seconds, or the time you really take once you've made 100 kills (or what you set in Settings). In a spot with fewer than 8 spawns you walk further, up to two and a half times as long. And you can't kill mobs faster than they come back: with 2 mobs respawning every 5 minutes, you get at most 24 kills an hour however fast you are. The tooltip shows the spawns, respawn time and both kill rates.

**Learning your real kill speed.** How fast you really kill (time in combat a kill) is compared with how fast your stats say you should, and the stats figure is corrected by it. With few kills of your own, players of your class, spec and level count instead.

**Guide spots** are worked out the same way as the others: how fast you should kill their mobs, and what they drop at your prices. The drop rates are rough typical ones until someone loots there. Skinning farms are ruled out if you don't have Skinning. A spot's place on the map is rough when the guides didn't give coordinates, and its tooltip says so.

**Trips.** The list is ranked by the estimate over an hour's farming once you've counted the trip there. So with a 20 minute trip, a spot counts for three quarters of its estimate. Trip times come from Polestar's travel planner (`Polestar.Nav.API`), which counts flight paths, boats and your Hearthstone. Without Polestar, trips aren't counted.

**Prices over time.** Each time FarmForever reads the auction house, it keeps that day's price and how many were for sale, for the last 14 days, for things mobs drop. That's how it tells a falling price or a glut from a normal day.

**Expected.** *By your stats* counts as half an hour of farming. *Players like you* counts for the time they spent there, up to 4 hours. Your own time there counts double, since it's you. *Expected* is the average of the three, weighted by those times. So it starts from your stats, and the more anyone farms a spot, the more it reflects what was really made there.

**Measuring.** WoW: Forever, like Midnight, doesn't let addons read the combat log, so FarmForever measures from what it can see:
- **Kills** are the corpses you loot.
- **Kill time** is your time in combat. If you loot several corpses after one fight, the fight's time is split between them.
- **Farming time** is the time between kills.

Coin and items looted are recorded per mob and per spot, and the same goes for whole dungeon runs.

**Prices.** FarmForever reads the auction house itself. When you open the auction house, it asks the game for the list of every auction and reads it in the background. The game allows that about once every 15 minutes. If TradeSkillMaster or Auctionator already asked, the game hands their list to FarmForever too, so nothing is scanned twice. It takes a fair price from the cheapest 15% of what's listed, so one silly cheap listing doesn't set the price.

FarmForever also reads the prices other addons keep, when they're loaded:

| Addon | What FarmForever reads |
|---|---|
| TradeSkillMaster | its market value (counted as a day old, since it's a two-week average) |
| Auctionator | its price, and how many days old it is |
| NaowhForever | Auction Prices: the lowest buyout from its scans, or from the prices it ships with |
| Mastercraft | its price book; where it kept every listing, FarmForever takes its own fair price from them |
| CheapUpgrades | the lowest price on the last day it saw the item |
| OneForAll | its scan's prices of gear that binds when equipped |

Other addons' prices are only read, as and when they're needed. FarmForever never changes them, and never shares them with other players: only your own scans are shared.

If several sources have a price, the newest one wins: your own scan, prices other players shared, or one of these addons. Another addon's price only replaces your own scan's when it's over an hour newer: your scan gives a fair price and knows how many were for sale, while other addons mostly keep the cheapest listing, often from the very same scan. Your own auctions aren't counted. Then:
- the auction house's 5% cut comes off
- items with only a few for sale count for less, since they sell slowly
- items that bind when picked up count at the vendor price, and quest items at nothing
- nothing counts for less than a vendor pays for it

**Sharing.** Each player's copy of the addon shares, over a hidden chat channel (and your guild):
- per mob and spot: kills, kill and farming time, coin and drops, plus deaths, along with the player's level, item level and class
- mobs they've seen and where: level, health and kind
- dungeon runs
- auction house prices for the items mobs drop

FarmForever never shares names of who you were with, your bags or your gold.

The game blocks addon messages in combat and in dungeons, so the addon waits until you're out of both. Other players' numbers only count towards "players like you" when they were within 3 levels of you, with gear of about the same item level. Messages that don't add up, such as 10 gold of coin from one mob or a kill every 2 seconds, are ignored. Shared prices are the middle of several players' reports, and only for your own realm and faction.

You can switch sharing off in Settings (or `/ff share off`).

**The shared store.** The hidden channel only reaches players who are online with you, so a new player would start with nothing but the game database. The store fixes that: it's everyone's farming data put together, kept in this repository (`store/`) and shipped with the addon (`FarmForever/Store.lua`).

To add yours, type `/ff contribute` (or Settings > Sharing > **Send my data to the store**), copy the code, and paste it into the [Contribute farming data](https://github.com/hisXLNC/FarmForever/issues/new?template=contribute.yml) form, which needs a free GitHub account. The code has what you killed and gathered and where, how long it took, what dropped, and your level, item level and class. It has no character name (just a random id your copy of the addon made up), no gold, no bags and no auction prices. Within a few minutes it's checked by the same rules as messages from other players, added, and the form closes itself; it comes with the addon from the next release, which is published by itself within a day of new data coming in. A code from a GitHub account less than two weeks old waits for a maintainer to look at it first. Sending again replaces what you sent before, and what you sent in isn't counted back to you as another player. Store data counts for half a year.

## Tests

```bash
lua5.1 tests/run.lua
```

`tests/wow.lua` is a small stand-in for the game. The tests play scenes through the addon:
- finding spots from nameplates, without killing anything
- the estimate moving towards real results
- guide spots, Skinning farms, falling prices and busy spots
- routing with Polestar, TomTom and the map pin, and trip times in the ranking
- farming and looting
- fights with several mobs
- deaths and dungeon runs
- hidden ("secret") values
- sharing in both directions, including bad messages
- reading the auction house
- prices from other addons: TradeSkillMaster, Auctionator, NaowhForever, Mastercraft, CheapUpgrades and OneForAll
- ranking spots by level, gear and safety
- the window, the overlay and the settings
- the game database: loot tables, mob density, respawns and auction prices
- drop chances counted on WoW: Forever, blended into the loot tables
- what drops from the mobs you're killing, on the overlay, as you move on to other mobs
- spots players discover, and the chat announcement
- learning kill speed, gathering, history, share codes and the minimap button

## License

FarmForever is free software under the [GNU General Public License v3.0](LICENSE): use it, share it and change it, and if you share a changed copy, share its source too.

Copyright (c) 2026 hisXLNC.

The game database (`FarmForever/Data.lua`) is built by `tools/build_data.py` from:
- the [VMaNGOS](https://github.com/vmangos/core) world database (GPL-2.0 or later), for mobs, loot tables, spawns and respawn times
- [QuestieDB](https://github.com/Questie/QuestieDB)'s WoW: Forever data (offered under GPL-3.0): its map bounds and spawn positions, to place spawns on Forever's maps, and its Forever changes to mobs, their spawns and drops

The commits used are named at the top of the file.

The shared store (`FarmForever/Store.lua`) is built by `tools/store.lua` from the codes players send in, by the Store workflow.

The class farms (`FarmForever/Cheese.lua`) are written by hand, in short, from players' own videos and written routes, which each one names and links. Farms Blizzard has emptied or punished people for are left out. They aren't part of the refresh below.

What's in the dungeons (`FarmForever/Dungeons.lua`) is built by `tools/build_dungeons.py` from the [base world database](https://github.com/brotalnia/database) VMaNGOS starts from (GPL-2.0). It needs only Python and, as dungeons don't change, isn't part of the refresh below.

The drop chances counted on WoW: Forever (`FarmForever/Drops.lua`) are built by `tools/build_drops.py` from the shared database of [Drop Tables](https://github.com/valcheffnet/DropTables): data by **Forever Drop Tables contributors, https://github.com/valcheffnet/DropTables**, under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). It includes counts from Blackthornes Farmer (MIT license, Copyright (c) 2026 Blackthornes), "Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0" and "Data from Everloot (https://everloot.app), CC BY-SA 4.0". FarmForever changed it: it added up the counts of every group size and turned them into each item's chance a kill drops it. `Drops.lua` is shared under CC BY-SA 4.0 like its source; [FarmForever/LICENSE-DropTables.txt](FarmForever/LICENSE-DropTables.txt) has the notices and the license. Only Drop Tables' data is used, none of its code.

```bash
python tools/build_drops.py
```

**Staying up to date.** The "Refresh data" workflow (`.github/workflows/data.yml`) rebuilds the drop chances every day, after Drop Tables refreshes its own data, and the game database from VMaNGOS and QuestieDB every Monday. It checks the data and runs the tests, and when the data really changed (not just its date or the sources' commit ids) it commits it and publishes the next patch version as a pre-release. Run it by hand from the Actions tab, with or without the game database, or as a dry run that only keeps the files.
