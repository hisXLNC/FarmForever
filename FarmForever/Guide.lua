-- Guide: popular farm spots from WoW Forever gold farming guides, so you get suggestions for
-- places nobody using the addon has been yet. They're only a starting point: the guides say
-- these spots come from the original game and aren't all confirmed in Forever. As soon as
-- anyone sees the mobs there, or farms there, real numbers take over.
--
-- Each spot: map (the game's map ID), x and y (0 to 1), area, mobs, min and max level, kind of
-- mob (beasts and elementals drop no coin), cls (elite or not), what it's farmed for, drops
-- ({ [itemID] = rough share of kills that drop one }), needs (a profession), approx (the
-- coordinates are a rough place in the area, not from a guide), says (what guides quote).
-- Drop rates are rough typical values; real loot replaces them.

local _, ns = ...

-- Items
local LINEN, WOOL, SILK, MAGEWEAVE, RUNECLOTH, FELCLOTH = 2589, 2592, 4306, 4338, 14047, 14256
local E_EARTH, E_FIRE, E_AIR, E_WATER = 7067, 7068, 7069, 7070
local CORE_EARTH, HEART_FIRE, GLOBE_WATER, BREATH_WIND = 7075, 7077, 7079, 7081
local ESS_EARTH, ESS_FIRE, ESS_WATER, ESS_AIR = 7076, 7078, 7080, 7082
local ESS_UNDEATH, POWERFUL_MOJO, DEMONIC_RUNE = 12808, 12804, 12662
local RUGGED, DEVILSAUR, HEAVY_SCORPID, FROSTSABER, BLACK_SCALE = 8170, 15417, 15408, 15422, 15416

-- Maps
local EPL, WPL, WINTERSPRING, UNGORO, FELWOOD, SILITHUS = 1423, 1422, 1452, 1449, 1448, 1451
local TANARIS, BADLANDS, ARATHI, AZSHARA, FERALAS, HINTERLANDS = 1446, 1418, 1417, 1447, 1444, 1425
local SEARING, BURNING, WETLANDS, WESTFALL, ELWYNN = 1427, 1428, 1437, 1436, 1429

local function water() return { [E_WATER] = 0.2, [GLOBE_WATER] = 0.06, [ESS_WATER] = 0.06 } end

ns.GUIDE = {
    -- Levels 51-60
    { map = EPL, x = 0.51, y = 0.50, area = "Infectis Scar", mobs = "Water elementals", min = 56, max = 58, kind = "elemental",
        farm = { "Essence of Water" }, drops = water(), says = "25-60g an hour" },
    { map = EPL, x = 0.71, y = 0.34, area = "Pestilent Scar", mobs = "Water elementals", min = 56, max = 58, kind = "elemental",
        farm = { "Essence of Water" }, drops = water(), says = "25-60g an hour" },
    { map = EPL, x = 0.62, y = 0.80, area = "Lake Mereldar", mobs = "Water elementals", min = 56, max = 58, kind = "elemental",
        farm = { "Essence of Water" }, drops = water(), says = "25-60g an hour" },
    { map = EPL, x = 0.774, y = 0.759, area = "Tyr's Hand", mobs = "Scarlet Warders and Clerics", min = 53, max = 57, kind = "humanoid",
        farm = { "Runecloth" }, drops = { [RUNECLOTH] = 0.35 }, note = "Some guides say the mobs inside are elite groups." },
    { map = EPL, x = 0.70, y = 0.17, area = "Zul'Mashar", mobs = "Mossflayer trolls", min = 57, max = 59, kind = "humanoid", approx = true,
        farm = { "Runecloth", "Powerful Mojo" }, drops = { [RUNECLOTH] = 0.35, [POWERFUL_MOJO] = 0.15 }, says = "50-95g an hour" },
    { map = EPL, x = 0.57, y = 0.66, area = "Corin's Crossing", mobs = "Scourge", min = 56, max = 60, kind = "undead", approx = true,
        farm = { "Runecloth", "Essence of Undeath" }, drops = { [RUNECLOTH] = 0.35, [ESS_UNDEATH] = 0.08 } },
    { map = WPL, x = 0.375, y = 0.561, area = "Andorhal", mobs = "Skeletal Flayers and Sorcerers", min = 51, max = 58, kind = "undead",
        farm = { "Runecloth" }, drops = { [RUNECLOTH] = 0.3 }, says = "about 2g an hour from drops at vendor prices" },
    { map = WPL, x = 0.52, y = 0.80, area = "Sorrow Hill", mobs = "Skeletal Flayers and Sorcerers", min = 51, max = 58, kind = "undead",
        farm = { "Runecloth" }, drops = { [RUNECLOTH] = 0.3 } },
    { map = WINTERSPRING, x = 0.67, y = 0.36, area = "Winterfall Village", mobs = "Winterfall furbolgs", min = 53, max = 58, kind = "humanoid", approx = true,
        farm = { "Runecloth" }, drops = { [RUNECLOTH] = 0.35 } },
    { map = WINTERSPRING, x = 0.50, y = 0.12, area = "Frostsaber Rock", mobs = "Frostsabers", min = 55, max = 60, kind = "beast", approx = true,
        needs = "Skinning", farm = { "Rugged Leather", "Frostsaber Leather" }, drops = { [RUGGED] = 1.4, [FROSTSABER] = 0.3 },
        says = "27-40g an hour, players report 50-60g" },
    { map = UNGORO, x = 0.558, y = 0.744, area = "Devilsaur route", mobs = "Devilsaurs", min = 54, max = 56, kind = "beast", cls = "elite",
        needs = "Skinning", farm = { "Devilsaur Leather" }, drops = { [DEVILSAUR] = 1.5 }, says = "24-40g an hour when nobody else is there" },
    { map = UNGORO, x = 0.493, y = 0.501, area = "Fire Plume Ridge", mobs = "Scorching Elementals and Living Blazes", min = 53, max = 55, kind = "elemental",
        farm = { "Essence of Fire", "Heart of Fire" }, drops = { [E_FIRE] = 0.2, [HEART_FIRE] = 0.08, [ESS_FIRE] = 0.06 } },
    { map = FELWOOD, x = 0.359, y = 0.675, area = "Jadefire Glen", mobs = "Jadefire satyrs", min = 50, max = 54, kind = "demon",
        farm = { "Felcloth", "Runecloth" }, drops = { [FELCLOTH] = 0.05, [RUNECLOTH] = 0.25, [MAGEWEAVE] = 0.1, [DEMONIC_RUNE] = 0.04 } },
    { map = FELWOOD, x = 0.50, y = 0.20, area = "Irontree Woods", mobs = "Toxic Horrors", min = 53, max = 54, kind = "elemental", approx = true,
        farm = { "Essence of Water" }, drops = water() },
    { map = SILITHUS, x = 0.30, y = 0.22, area = "north-west camps", mobs = "Dust Stormers and Desert Rumblers", min = 55, max = 58, kind = "elemental", approx = true,
        farm = { "Essence of Air", "Essence of Earth" }, drops = { [E_AIR] = 0.15, [BREATH_WIND] = 0.06, [ESS_AIR] = 0.05, [ESS_EARTH] = 0.04 } },
    { map = SILITHUS, x = 0.45, y = 0.50, area = "open sands", mobs = "Stonelash Scorpids", min = 54, max = 58, kind = "beast", approx = true,
        needs = "Skinning", farm = { "Heavy Scorpid Scale", "Rugged Leather" }, drops = { [RUGGED] = 1.2, [HEAVY_SCORPID] = 0.4 } },
    { map = BURNING, x = 0.80, y = 0.55, area = "near Morgan's Vigil", mobs = "Black dragonkin", min = 50, max = 58, kind = "dragonkin", approx = true,
        needs = "Skinning", farm = { "Black Dragonscale" }, drops = { [BLACK_SCALE] = 0.6, [RUGGED] = 0.6 }, says = "40-55g an hour" },
    { map = AZSHARA, x = 0.514, y = 0.188, area = "Legash Encampment", mobs = "Legashi satyrs", min = 51, max = 53, kind = "demon",
        farm = { "Felcloth", "Runecloth" }, drops = { [FELCLOTH] = 0.05, [RUNECLOTH] = 0.3 } },
    { map = AZSHARA, x = 0.645, y = 0.205, area = "satyr camp east of Legash", mobs = "Legashi satyrs", min = 51, max = 53, kind = "demon",
        farm = { "Felcloth", "Runecloth" }, drops = { [FELCLOTH] = 0.05, [RUNECLOTH] = 0.3 } },
    -- Levels 41-50
    { map = TANARIS, x = 0.40, y = 0.545, area = "Dunemaul Compound", mobs = "Dunemaul ogres", min = 45, max = 48, kind = "humanoid",
        farm = { "Mageweave Cloth" }, drops = { [MAGEWEAVE] = 0.35 } },
    { map = TANARIS, x = 0.47, y = 0.655, area = "Eastmoon Ruins", mobs = "Dunemaul ogres", min = 45, max = 48, kind = "humanoid",
        farm = { "Mageweave Cloth" }, drops = { [MAGEWEAVE] = 0.35 } },
    { map = TANARIS, x = 0.406, y = 0.726, area = "Southmoon Ruins", mobs = "Dunemaul ogres", min = 45, max = 48, kind = "humanoid",
        farm = { "Mageweave Cloth" }, drops = { [MAGEWEAVE] = 0.35 } },
    { map = TANARIS, x = 0.73, y = 0.47, area = "Lost Rigger Cove", mobs = "Southsea pirates", min = 44, max = 48, kind = "humanoid", approx = true,
        farm = { "Mageweave Cloth" }, drops = { [MAGEWEAVE] = 0.35 } },
    { map = FERALAS, x = 0.74, y = 0.42, area = "Gordunni Outpost", mobs = "Gordunni ogres", min = 42, max = 47, kind = "humanoid", approx = true,
        farm = { "Mageweave Cloth" }, drops = { [MAGEWEAVE] = 0.3, [SILK] = 0.1 } },
    { map = HINTERLANDS, x = 0.32, y = 0.57, area = "Hiri'watha", mobs = "Vilebranch and Witherbark trolls", min = 42, max = 47, kind = "humanoid", approx = true,
        farm = { "Mageweave Cloth" }, drops = { [MAGEWEAVE] = 0.35 } },
    { map = SEARING, x = 0.50, y = 0.45, area = "The Cauldron", mobs = "Dark Iron Taskmasters and Slavers", min = 45, max = 48, kind = "humanoid", approx = true,
        farm = { "Mageweave Cloth" }, drops = { [MAGEWEAVE] = 0.35 } },
    -- Levels 31-40
    { map = BADLANDS, x = 0.167, y = 0.398, area = "western rock elementals", mobs = "Rock Elementals", min = 37, max = 44, kind = "elemental",
        farm = { "Elemental Earth" }, drops = { [E_EARTH] = 0.2, [CORE_EARTH] = 0.03 }, says = "about 10g an hour" },
    { map = BADLANDS, x = 0.429, y = 0.822, area = "southern rock elementals", mobs = "Rock Elementals", min = 37, max = 44, kind = "elemental",
        farm = { "Elemental Earth" }, drops = { [E_EARTH] = 0.2, [CORE_EARTH] = 0.03 }, says = "about 10g an hour" },
    { map = BADLANDS, x = 0.547, y = 0.839, area = "south-east rock elementals", mobs = "Rock Elementals", min = 37, max = 44, kind = "elemental",
        farm = { "Elemental Earth" }, drops = { [E_EARTH] = 0.2, [CORE_EARTH] = 0.03 }, says = "about 10g an hour" },
    { map = ARATHI, x = 0.256, y = 0.304, area = "Circle of West Binding", mobs = "Burning Exiles", min = 37, max = 39, kind = "elemental",
        farm = { "Elemental Fire" }, drops = { [E_FIRE] = 0.2 } },
    { map = ARATHI, x = 0.667, y = 0.298, area = "Circle of East Binding", mobs = "Cresting Exiles", min = 37, max = 39, kind = "elemental",
        farm = { "Elemental Water" }, drops = { [E_WATER] = 0.2 } },
    { map = ARATHI, x = 0.519, y = 0.506, area = "Circle of Outer Binding", mobs = "Thundering Exiles", min = 37, max = 39, kind = "elemental",
        farm = { "Elemental Air" }, drops = { [E_AIR] = 0.2 } },
    { map = ARATHI, x = 0.362, y = 0.583, area = "Circle of Inner Binding", mobs = "Rumbling Exiles", min = 37, max = 39, kind = "elemental",
        farm = { "Elemental Earth" }, drops = { [E_EARTH] = 0.2 } },
    { map = ARATHI, x = 0.68, y = 0.68, area = "Witherbark Village", mobs = "Witherbark trolls", min = 30, max = 36, kind = "humanoid", approx = true,
        farm = { "Silk Cloth" }, drops = { [SILK] = 0.35 } },
    -- Levels 1-30
    { map = WETLANDS, x = 0.55, y = 0.40, area = "gnoll camps", mobs = "Mosshide gnolls", min = 20, max = 26, kind = "humanoid", approx = true,
        farm = { "Wool Cloth", "Silk Cloth" }, drops = { [WOOL] = 0.3, [SILK] = 0.05 } },
    { map = WESTFALL, x = 0.43, y = 0.35, area = "Jangolode Mine", mobs = "Defias", min = 11, max = 15, kind = "humanoid", approx = true,
        farm = { "Linen Cloth" }, drops = { [LINEN] = 0.3 } },
    { map = ELWYNN, x = 0.39, y = 0.82, area = "Fargodeep Mine", mobs = "Kobolds and Defias", min = 5, max = 10, kind = "humanoid", approx = true,
        farm = { "Linen Cloth" }, drops = { [LINEN] = 0.3 } },
}
