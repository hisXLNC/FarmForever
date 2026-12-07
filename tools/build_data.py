#!/usr/bin/env python3
"""Build FarmForever/Data.lua from the VMaNGOS world database and QuestieDB.

Usage:  python3 tools/build_data.py [--data-dir DIR] [--out FarmForever/Data.lua]

What it does (Python 3 standard library only, plus git, 7z and MariaDB):
  1. Fetches the sources with plain `git clone` over HTTPS (shallow, sparse):
     - vmangos/core            sql/migrations + the CI workflow naming the base dump
     - brotalnia/database      the base world dump VMaNGOS builds on (a .7z of a .sql)
     - Questie/QuestieDB       Questie's data provider: WoW Forever map bounds
                               (data/Forever/conversion.json) and Forever NPC/object
                               spawns, used to decide which zone a spawn belongs to
  2. Starts a private, throwaway MariaDB server inside the data dir, imports the base
     dump and every VMaNGOS world migration (exactly what VMaNGOS' own CI does), so the
     database matches the current VMaNGOS development branch.
  3. Reads the tables it needs and writes Data.lua (format documented in the header of
     the generated file and in the FarmForever README).

Needs: git, 7z (apt: p7zip-full), mariadbd + mariadb client (apt: mariadb-server).
The first run takes a few minutes (mostly applying ~1200 migrations); later runs
reuse the database while the VMaNGOS commit is unchanged.
"""

import argparse
import collections
import datetime
import json
import math
import os
import re
import shutil
import subprocess
import sys
import time

VMANGOS_URL = "https://github.com/vmangos/core"
BASEDB_URL = "https://github.com/brotalnia/database"
QUESTIEDB_URL = "https://github.com/Questie/QuestieDB"

PATCH = 10            # VMaNGOS content patch 10 = 1.12
MAX_LEVEL = 63
MIN_CHANCE = 0.5      # percent
SPOT_MIN_SPAWNS = 4
GRID = 10

# Creature types to drop: 8 critter, 11 totem, 12 non-combat pet.
SKIP_TYPES = {8, 11, 12}
# Ranks kept: 0 normal, 1 elite, 2 rare elite, 4 rare (3 = boss is dropped).
KEEP_RANKS = {0, 1, 2, 4}
# creature.spawn_flags: 0x02 disabled, 0x40 not visible, 0x80 spawns dead.
BAD_SPAWN_FLAGS = 0x02 | 0x40 | 0x80
# creature_template.static_flags1: 0x08 unkillable, 0x20 immune to players,
# 0x200 not selectable.
BAD_STATIC_FLAGS = 0x08 | 0x20 | 0x200
# creature_template.flags_extra: 0x80 invisible (triggers), 0x400 guard,
# 0x4000 appears dead.
BAD_EXTRA_FLAGS = 0x80 | 0x400 | 0x4000

# Player faction templates (FactionTemplate.dbc): Human, Dwarf, Night Elf, Gnome /
# Orc, Undead, Tauren, Troll.  Race mask bits for the reputation check alongside.
ALLIANCE_TEMPLATES = (1, 3, 4, 115)
HORDE_TEMPLATES = (2, 5, 6, 116)
ALLIANCE_RACES = 1 | 4 | 8 | 64
HORDE_RACES = 2 | 16 | 32 | 128

# Gathering nodes: Lock.dbc is not in the world database, so the lock ids used by
# herb and mineral nodes (gameobject_template.data0 of type-3 objects) are listed
# here with their profession and required skill (1.12 values).
GATHER_LOCKS = {
    # Herbalism
    29: ("Herbalism", 1),     # Peacebloom, Silverleaf
    30: ("Herbalism", 15),    # Earthroot
    9: ("Herbalism", 50),     # Mageroyal
    31: ("Herbalism", 70),    # Briarthorn
    519: ("Herbalism", 85),   # Stranglekelp
    11: ("Herbalism", 100),   # Bruiseweed
    32: ("Herbalism", 115),   # Wild Steelbloom
    33: ("Herbalism", 120),   # Grave Moss
    45: ("Herbalism", 125),   # Kingsblood
    27: ("Herbalism", 150),   # Liferoot
    47: ("Herbalism", 160),   # Fadeleaf
    521: ("Herbalism", 170),  # Goldthorn
    49: ("Herbalism", 185),   # Khadgar's Whisker
    51: ("Herbalism", 195),   # Wintersbite
    50: ("Herbalism", 205),   # Firebloom
    439: ("Herbalism", 210),  # Purple Lotus
    440: ("Herbalism", 220),  # Arthas' Tears
    441: ("Herbalism", 230),  # Sungrass
    442: ("Herbalism", 235),  # Blindweed
    443: ("Herbalism", 245),  # Ghost Mushroom
    444: ("Herbalism", 250),  # Gromsblood
    1119: ("Herbalism", 260),  # Golden Sansam
    1120: ("Herbalism", 270),  # Dreamfoil
    1121: ("Herbalism", 280),  # Mountain Silversage
    1122: ("Herbalism", 285),  # Plaguebloom
    1123: ("Herbalism", 290),  # Icecap
    1124: ("Herbalism", 300),  # Black Lotus
    # Mining
    38: ("Mining", 1),        # Copper Vein
    39: ("Mining", 65),       # Tin Vein, Incendicite Mineral Vein
    40: ("Mining", 75),       # Silver Vein, Lesser Bloodstone Deposit
    41: ("Mining", 125),      # Iron Deposit
    42: ("Mining", 155),      # Gold Vein
    379: ("Mining", 175),     # Mithril Deposit
    380: ("Mining", 230),     # Truesilver Deposit
    719: ("Mining", 230),     # Dark Iron Deposit
    400: ("Mining", 245),     # Small Thorium Vein
    939: ("Mining", 275),     # Rich Thorium Vein
}


def log(*a):
    print("[build_data]", *a, file=sys.stderr, flush=True)


def run(cmd, **kw):
    log("$", " ".join(cmd) if isinstance(cmd, list) else cmd)
    return subprocess.run(cmd, check=True, **kw)


def git_out(repo, *args):
    return subprocess.run(["git", "-C", repo] + list(args), check=True,
                          capture_output=True, text=True).stdout.strip()


# --------------------------------------------------------------------------- fetch

def sparse_clone(url, dest, paths):
    """Shallow, blobless, sparse clone of the default branch: only the blobs of `paths`
    are downloaded, in one batch at checkout. Re-running updates to the latest commit."""
    fresh = not os.path.isdir(os.path.join(dest, ".git"))
    if fresh:
        if os.path.exists(dest):
            shutil.rmtree(dest)
        run(["git", "clone", "--depth", "1", "--filter=blob:none", "--no-checkout", url, dest])
    else:
        run(["git", "-C", dest, "fetch", "--depth", "1", "origin"])
    run(["git", "-C", dest, "sparse-checkout", "set", "--no-cone"] + list(paths))
    run(["git", "-C", dest, "reset", "-q", "--hard", "HEAD" if fresh else "@{u}"])
    return git_out(dest, "rev-parse", "HEAD")


QUESTIEDB_PATHS = [
    "/data/Forever/conversion.json",
    "/data/Forever/foreverNpcDB.lua",
    "/data/Forever/foreverObjectDB.lua",
    # Forever delta (docs/forever-delta-base.md): enums, field keys and correction providers
    "/src/corrections/enum/",
    "/src/meta/npcMeta.lua",
    "/src/meta/itemMeta.lua",
    "/src/meta/objectMeta.lua",
    "/support/Forever/Zones/areaIdToUiMapId.lua",   # Forever-only zones and their names
    "/src/corrections/Forever/generated/foreverBaseNpc.lua",
    "/src/corrections/Forever/generated/foreverBaseItem.lua",
    "/src/corrections/Forever/generated/foreverBaseObject.lua",
    "/src/corrections/Forever/foreverNPCFixes.lua",
    "/src/corrections/Forever/foreverItemFixes.lua",
    "/src/corrections/Forever/foreverObjectFixes.lua",
]


def fetch_sources(data):
    os.makedirs(data, exist_ok=True)
    vm = os.path.join(data, "vmangos")
    vm_sha = sparse_clone(VMANGOS_URL, vm, ["/sql/migrations/",
                                            "/.github/workflows/development-db-dump.yaml"])
    wf = open(os.path.join(vm, ".github/workflows/development-db-dump.yaml")).read()
    m = re.search(r"WORLD_DB_ARCHIVE:\s*(\S+)", wf)
    if not m:
        sys.exit("could not find WORLD_DB_ARCHIVE in the VMaNGOS workflow")
    archive = m.group(1)
    base = os.path.join(data, "brotalnia")
    base_sha = sparse_clone(BASEDB_URL, base, ["/%s.7z" % archive])
    qdb = os.path.join(data, "questiedb")
    q_sha = sparse_clone(QUESTIEDB_URL, qdb, QUESTIEDB_PATHS)
    log("vmangos", vm_sha, "| base dump", archive, base_sha, "| QuestieDB", q_sha)
    return dict(vm=vm, vm_sha=vm_sha, archive=archive, base=base, base_sha=base_sha,
                qdb=qdb, q_sha=q_sha)


# --------------------------------------------------------------------------- MariaDB

class DB:
    def __init__(self, root):
        self.root = os.path.abspath(root)
        self.sock = os.path.join(self.root, "sock")
        self.datadir = os.path.join(self.root, "db")
        self.proc = None

    def client(self, *extra):
        return ["mariadb", "--no-defaults", "-S", self.sock, "-uroot",
                "--max_allowed_packet=256M"] + list(extra)

    def start(self):
        os.makedirs(self.root, exist_ok=True)
        if not os.path.isdir(os.path.join(self.datadir, "mysql")):
            run(["mariadb-install-db", "--no-defaults", "--datadir=" + self.datadir,
                 "--auth-root-authentication-method=normal", "--user=" + _user()],
                stdout=subprocess.DEVNULL)
        if os.path.exists(self.sock) and self.ping():
            log("reusing running MariaDB at", self.sock)
            return
        self.proc = subprocess.Popen(
            ["mariadbd", "--no-defaults", "--datadir=" + self.datadir,
             "--socket=" + self.sock, "--skip-networking", "--user=" + _user(),
             "--max_allowed_packet=256M", "--innodb_buffer_pool_size=512M",
             "--pid-file=" + os.path.join(self.root, "pid"),
             "--log-error=" + os.path.join(self.root, "err.log")])
        for _ in range(120):
            if self.ping():
                return
            time.sleep(0.5)
        sys.exit("MariaDB did not start; see " + os.path.join(self.root, "err.log"))

    def ping(self):
        return subprocess.run(["mariadb-admin", "--no-defaults", "-S", self.sock, "-uroot",
                               "ping"], capture_output=True).returncode == 0

    def stop(self):
        if self.proc:
            subprocess.run(["mariadb-admin", "--no-defaults", "-S", self.sock, "-uroot",
                            "shutdown"], capture_output=True)
            self.proc.wait(timeout=120)
            self.proc = None

    def execfile(self, path, db="mangos"):
        with open(path, "rb") as f:
            run(self.client(db), stdin=f)

    def query(self, sql):
        """Rows as lists of strings (None for NULL)."""
        out = subprocess.run(self.client("mangos", "--batch", "--skip-column-names", "-e", sql),
                             check=True, capture_output=True).stdout.decode("utf-8")
        rows = []
        for line in out.split("\n"):
            if not line:
                continue
            rows.append([None if v == "NULL" else _unescape(v) for v in line.split("\t")])
        return rows


def _user():
    import getpass
    return getpass.getuser()


_ESC = {"n": "\n", "t": "\t", "\\": "\\", "0": "\0"}


def _unescape(v):
    if "\\" not in v:
        return v
    return re.sub(r"\\(.)", lambda m: _ESC.get(m.group(1), m.group(1)), v)


def build_world_db(db, src):
    marker = os.path.join(db.root, "built-from")
    want = "%s %s" % (src["archive"], src["vm_sha"])
    if os.path.exists(marker) and open(marker).read().strip() == want:
        log("world database already built for", want)
        return
    work = os.path.join(db.root, "import")
    os.makedirs(work, exist_ok=True)
    sql = os.path.join(work, src["archive"] + ".sql")
    if not os.path.exists(sql):
        run(["7z", "e", "-y", "-o" + work, os.path.join(src["base"], src["archive"] + ".7z")],
            stdout=subprocess.DEVNULL)
    run(db.client("-e", "DROP DATABASE IF EXISTS mangos; "
                        "CREATE DATABASE mangos DEFAULT CHARSET utf8 COLLATE utf8_general_ci;"))
    log("importing base world dump (about 10 s)")
    db.execfile(sql)
    mig = os.path.join(src["vm"], "sql", "migrations")
    names = sorted(n for n in os.listdir(mig) if n.endswith("_world.sql"))
    merged = os.path.join(work, "world_db_updates.sql")
    with open(merged, "wb") as out:          # same as sql/migrations/merge.sh
        for n in names:
            with open(os.path.join(mig, n), "rb") as f:
                out.write(f.read())
                out.write(b"\n")
    log("applying %d world migrations (a couple of minutes)" % len(names))
    db.execfile(merged)
    with open(marker, "w") as f:
        f.write(want + "\n")


# --------------------------------------------------------------------------- Lua literal

_TOK = re.compile(r"""\s*(?:(--[^\n]*)|([{}\[\]=,;])|(-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)|'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)"|([A-Za-z_]\w*))""", re.S)


def parse_lua_table(text):
    """Parse a Lua table constructor of numbers/strings/nil/booleans/nested tables."""
    pos = 0
    n = len(text)

    def tok():
        nonlocal pos
        while True:
            m = _TOK.match(text, pos)
            if not m:
                if text[pos:].strip() == "":
                    return None
                raise ValueError("bad Lua at %d: %r" % (pos, text[pos:pos + 40]))
            pos = m.end()
            if m.group(1):
                continue
            if m.group(2):
                return ("p", m.group(2))
            if m.group(3):
                s = m.group(3)
                return ("v", float(s) if ("." in s or "e" in s or "E" in s) else int(s))
            if m.group(4) is not None:
                return ("v", _lua_unescape(m.group(4)))
            if m.group(5) is not None:
                return ("v", _lua_unescape(m.group(5)))
            w = m.group(6)
            return ("v", {"nil": None, "true": True, "false": False}.get(w, w))

    def peek():
        nonlocal pos
        save = pos
        t = tok()
        pos = save
        return t

    def value():
        t = tok()
        if t == ("p", "{"):
            return table()
        if t[0] == "v":
            return t[1]
        raise ValueError("unexpected %r" % (t,))

    def table():
        arr, d, i = [], {}, 1
        while True:
            t = peek()
            if t == ("p", "}"):
                tok()
                break
            if t == ("p", "["):
                tok()
                k = value()
                assert tok() == ("p", "]")
                assert tok() == ("p", "=")
                d[k] = value()
            else:
                d[i] = value()
                i += 1
            t = tok()
            if t == ("p", "}"):
                break
            assert t in (("p", ","), ("p", ";")), t
        return d

    assert tok() == ("p", "{")
    return table()


def _lua_unescape(s):
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), s)


def load_questie(path, var):
    text = open(path, encoding="utf-8").read()
    m = re.search(re.escape(var) + r"\s*=\s*\[\[return\s*(\{.*\})\s*\]\]", text, re.S)
    return parse_lua_table(m.group(1))


# --------------------------------------------------------------------------- Forever delta

# QuestieDB's WoW Forever corrections are Lua modules (docs/forever-delta-base.md). They are
# loaded by a real Lua 5.1 with stub QuestieLoader/QuestieDB/ZoneDB/Phasing modules whose
# field keys and enums come from QuestieDB's own definitions, then dumped as JSON.
DELTA_DUMPER = r'''-- Load QuestieDB's Forever correction providers with stub modules and dump them as JSON.
-- usage: lua5.1 <this file> <QuestieDB checkout>  (writes JSON to stdout)
local root = assert(arg[1], "QuestieDB checkout")
local Lib = { Meta = {} }
local function run(path)
    assert(loadfile(root .. "/" .. path))("QuestieDB", Lib)
end
run("src/corrections/enum/constants.lua") -- creates Lib.Enum
for _, f in ipairs({ "expansions", "factions", "icons", "items", "npcs", "phases", "professions",
    "quests", "waypoints", "zones" }) do
    run("src/corrections/enum/" .. f .. ".lua")
end
for _, f in ipairs({ "npcMeta", "itemMeta", "objectMeta" }) do run("src/meta/" .. f .. ".lua") end
local E = Lib.Enum

local function strict(name, t)
    return setmetatable(t, { __index = function(_, k) error(name .. "." .. tostring(k) .. " is not defined", 2) end })
end
-- Field keys plus the table-operation keys (tablePatch.lua: _add = field + 1000, _remove = -field).
local function keys(name, meta)
    local out = {}
    for field, index in pairs(meta.keys) do
        out[field] = index
        out[field .. "_add"] = index + 1000
        out[field .. "_remove"] = -index
    end
    return strict(name, out)
end

local QuestieDB = {
    npcKeys = keys("npcKeys", Lib.Meta.Npc),
    itemKeys = keys("itemKeys", Lib.Meta.Item),
    objectKeys = keys("objectKeys", Lib.Meta.Object),
    npcRanks = strict("npcRanks", E.npcRanks),
    npcFlags = strict("npcFlags", E.byExpansion.Forever.npcFlags),
    itemClasses = strict("itemClasses", E.itemClasses),
    waypointPresets = strict("waypointPresets", E.waypointPresets),
}
local imports = {
    QuestieDB = QuestieDB,
    ZoneDB = { zoneIDs = strict("zoneIDs", E.zoneIDs) },
    Phasing = { phases = strict("phases", E.phases) },
}
local modules = {}
QuestieLoader = {
    CreateModule = function(_, name) modules[name] = modules[name] or {} return modules[name] end,
    ImportModule = function(_, name) return assert(imports[name] or modules[name], "unknown module " .. name) end,
}

local function provider(path, module)
    assert(loadfile(root .. "/" .. path))()
    return modules[module]:Load()
end

local out = {
    npcKeys = Lib.Meta.Npc.keys, itemKeys = Lib.Meta.Item.keys, objectKeys = Lib.Meta.Object.keys,
    zoneIDs = E.zoneIDs,
    generated = {
        npc = provider("src/corrections/Forever/generated/foreverBaseNpc.lua", "ForeverBaseNpc"),
        item = provider("src/corrections/Forever/generated/foreverBaseItem.lua", "ForeverBaseItem"),
        object = provider("src/corrections/Forever/generated/foreverBaseObject.lua", "ForeverBaseObject"),
    },
    authored = {
        npc = provider("src/corrections/Forever/foreverNPCFixes.lua", "ForeverNpcFixes"),
        item = provider("src/corrections/Forever/foreverItemFixes.lua", "ForeverItemFixes"),
        object = provider("src/corrections/Forever/foreverObjectFixes.lua", "ForeverObjectFixes"),
    },
}

-- JSON: every Lua table becomes {"t": [[key, value], ...]} so numeric keys and holes survive.
local buf = {}
local function str(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" end
        return string.format("\\u%04x", c:byte())
    end) .. '"'
end
local function enc(v)
    local t = type(v)
    if t == "table" then
        buf[#buf + 1] = '{"t":['
        local first = true
        for k, x in pairs(v) do
            if not first then buf[#buf + 1] = "," end
            first = false
            buf[#buf + 1] = "["
            enc(k)
            buf[#buf + 1] = ","
            enc(x)
            buf[#buf + 1] = "]"
        end
        buf[#buf + 1] = "]}"
    elseif t == "string" then
        buf[#buf + 1] = str(v)
    elseif t == "number" then
        assert(v == v and v ~= math.huge and v ~= -math.huge, "bad number")
        buf[#buf + 1] = (v % 1 == 0 and math.abs(v) < 2 ^ 53) and string.format("%d", v) or string.format("%.17g", v)
    elseif t == "boolean" then
        buf[#buf + 1] = tostring(v)
    else
        error("cannot encode " .. t)
    end
end
enc(out)
io.write(table.concat(buf))
'''


def _lua_json(v):
    if isinstance(v, dict) and "t" in v:
        return {_lua_json(k): _lua_json(x) for k, x in v["t"]}
    return v


def lua_list(t):
    """A decoded Lua sequence {1=a, 2=b} as a Python list."""
    if isinstance(t, dict):
        return [t[k] for k in sorted(k for k in t if isinstance(k, int))]
    return list(t or [])


def load_forever_delta(qdb):
    import tempfile
    lua = shutil.which("lua5.1") or shutil.which("lua")
    if not lua:
        sys.exit("missing lua5.1: apt-get install -y lua5.1")
    with tempfile.TemporaryDirectory() as tmp:
        script = os.path.join(tmp, "dump_forever_delta.lua")
        with open(script, "w") as f:
            f.write(DELTA_DUMPER)
        out = subprocess.run([lua, script, os.path.abspath(qdb)], check=True, capture_output=True).stdout
    raw = _lua_json(json.loads(out.decode("utf-8")))
    ops = {}
    for ent, keyname in (("npc", "npcKeys"), ("item", "itemKeys"), ("object", "objectKeys")):
        names = {v: k for k, v in raw[keyname].items()}
        per = collections.defaultdict(list)    # id -> [(field, "set"|"add"|"remove", value)]
        for part in ("generated", "authored"):  # load order: generated delta, then authored fixes
            for eid, row in raw[part][ent].items():
                for k in sorted(row, key=lambda k: (k < 0, k >= 1000, abs(k) % 1000)):
                    if k >= 1000:
                        per[eid].append((names[k - 1000], "add", row[k]))
                    elif k < 0:
                        per[eid].append((names[-k], "remove", row[k]))
                    else:
                        per[eid].append((names[k], "set", row[k]))
        ops[ent] = per
    return ops


def load_new_zones(qdb, known_ui):
    """Forever AreaIDs whose map has no Classic uiMapID: {areaID: zone name}.

    QuestieDB's support/Forever/Zones/areaIdToUiMapId.lua maps every Forever AreaID to its
    uiMapID; the DBC zone name is only in each line's comment ("[16593] = 2521, -- Zephras
    Isle"), so the names are read from the text. Sub-areas ("X -> Parent") take the parent's
    name; dungeon areas and the continent/world maps are skipped."""
    path = os.path.join(qdb, "support/Forever/Zones/areaIdToUiMapId.lua")
    rows = re.findall(r"^\s*\[(\d+)\]\s*=\s*(\d+),\s*--\s*(.+?)\s*$", open(path, encoding="utf-8").read(), re.M)
    ui_name = {}
    for area, ui, comment in rows:
        if "->" not in comment and "dungeon" not in comment.lower() and "Synthetic" not in comment:
            ui_name.setdefault(int(ui), comment)
    out = {}
    for area, ui, comment in rows:
        ui = int(ui)
        if ui in known_ui or ui in (0, 947, 1414, 1415) or ui not in ui_name:
            continue
        if "dungeon" in comment.lower():
            continue
        out[int(area)] = ui_name[ui]
    return out


def spawn_points(spawns):
    """{zoneID: {1: {1: x, 2: y}}} -> [(zoneID, x/100, y/100)]"""
    out = []
    for zone, pts in (spawns or {}).items():
        for p in lua_list(pts):
            if isinstance(p, dict) and isinstance(p.get(1), (int, float)) and isinstance(p.get(2), (int, float)):
                out.append((zone, p[1] / 100.0, p[2] / 100.0))
    return out


# --------------------------------------------------------------------------- geometry

class Maps:
    """WoW Forever zone/city map frames (UiMapAssignment bounds of the Forever client,
    as recorded by QuestieDB's Era->Forever conversion manifest)."""

    def __init__(self, conversion_json):
        conv = json.load(open(conversion_json))
        self.zones = []           # (uiMapID, mapID, areaID, left, right, top, bottom)
        self.by_area = {}
        self.by_ui = {}
        self.all_ui = set()       # every Classic frame, battlegrounds included
        for t in conv["geometry"]["transforms"]:
            self.all_ui.add(t["ui_map_id"])
            if t["map_id"] not in (0, 1):
                continue          # battlegrounds
            b = t["target_bounds"]
            z = (t["ui_map_id"], t["map_id"], t["area_id"], b["left"], b["right"], b["top"], b["bottom"])
            self.zones.append(z)
            self.by_area[t["area_id"]] = z
            self.by_ui[t["ui_map_id"]] = z
        self.build = conv["geometry"].get("target_build")

    @staticmethod
    def to_ui(z, wx, wy):
        _, _, _, left, right, top, bottom = z
        return (left - wy) / (left - right), (top - wx) / (top - bottom)

    @staticmethod
    def to_world(z, x, y):
        _, _, _, left, right, top, bottom = z
        return top - y * (top - bottom), left - x * (left - right)

    def candidates(self, mapid, wx, wy):
        out = []
        for z in self.zones:
            if z[1] != mapid:
                continue
            x, y = self.to_ui(z, wx, wy)
            if 0 <= x < 1 and 0 <= y < 1:
                out.append((z, x, y))
        return out


class ZoneClassifier:
    """Decide which zone map a world position belongs to, where zone rectangles overlap.
    Uses QuestieDB spawn points (each tagged with its AreaTable zone): first the entity's
    own Questie spawns, then the nearest Questie points of any entity."""

    CELL = 100.0

    def __init__(self, maps, entities):
        self.maps = maps
        self.own = {}                              # id -> [(map, wx, wy, ui)]
        self.grid = collections.defaultdict(list)  # (map, cx, cy) -> [(wx, wy, ui)]
        for eid, spawns in entities.items():
            pts = []
            for area, coords in (spawns or {}).items():
                z = maps.by_area.get(area)
                if not z or not isinstance(coords, dict):
                    continue
                for c in coords.values():
                    if not isinstance(c, dict) or c.get(1) is None or c.get(2) is None:
                        continue
                    if c[1] < 0 or c[2] < 0:
                        continue
                    wx, wy = maps.to_world(z, c[1] / 100.0, c[2] / 100.0)
                    pts.append((z[1], wx, wy, z[0]))
                    self.grid[(z[1], int(wx // self.CELL), int(wy // self.CELL))].append((wx, wy, z[0]))
            if pts:
                self.own[eid] = pts
        self.stats = collections.Counter()

    def classify(self, eid, mapid, wx, wy):
        cands = self.maps.candidates(mapid, wx, wy)
        if not cands:
            self.stats["outside"] += 1
            return None
        if len(cands) == 1:
            self.stats["single"] += 1
            return cands[0]
        ids = {c[0][0]: c for c in cands}
        best = None
        for (m, px, py, ui) in self.own.get(eid, ()):
            if m == mapid and ui in ids:
                d = (px - wx) ** 2 + (py - wy) ** 2
                if best is None or d < best[0]:
                    best = (d, ui)
        if best and best[0] < 300.0 ** 2:
            self.stats["own"] += 1
            return ids[best[1]]
        cx, cy = int(wx // self.CELL), int(wy // self.CELL)
        for r in (1, 2, 4, 8):
            near = []
            for ix in range(cx - r, cx + r + 1):
                for iy in range(cy - r, cy + r + 1):
                    for (px, py, ui) in self.grid.get((mapid, ix, iy), ()):
                        if ui in ids:
                            near.append(((px - wx) ** 2 + (py - wy) ** 2, ui))
            if len(near) >= 3 or (near and r == 8):
                near.sort()
                votes = collections.Counter()
                for d, ui in near[:7]:
                    votes[ui] += 1.0 / (1.0 + math.sqrt(d))
                self.stats["neighbours"] += 1
                return ids[votes.most_common(1)[0][0]]
        # Nothing known nearby: take the frame in which the point is most central.
        self.stats["central"] += 1
        return max(cands, key=lambda c: min(c[1], 1 - c[1], c[2], 1 - c[2]))


# --------------------------------------------------------------------------- world data

def latest(rows, key=0):
    """Per key, keep the last row: queries sort by (key, patch/build) and filter to <= PATCH."""
    out = {}
    for r in rows:
        out[int(r[key])] = r
    return out


class Loot:
    """Loot tables with VMaNGOS/mangos rules."""

    def __init__(self, db, table, event_conditions):
        self.t = collections.defaultdict(list)
        for entry, item, chance, group, mincount, maxcount, cond in db.query(
                "SELECT entry, item, ChanceOrQuestChance, groupid, mincountOrRef, maxcount, condition_id "
                "FROM %s WHERE patch_min <= %d AND patch_max >= %d" % (table, PATCH, PATCH)):
            if int(cond) in event_conditions:
                continue           # holiday-only drops
            self.t[int(entry)].append((int(item), float(chance), int(group), int(mincount), int(maxcount)))

    def has(self, entry):
        return bool(self.t.get(entry))

    def effective(self, entry):
        """[(item, chancePercent, avgCount, isQuest, refEntry or None, repeats)]"""
        rows = self.t.get(entry, ())
        out = []
        groups = collections.defaultdict(list)
        for r in rows:
            if r[2] == 0:
                item, chance, _, mincount, maxcount = r
                ref = -mincount if mincount < 0 else None
                quest = chance < 0
                c = min(abs(chance), 100.0)
                if ref:
                    out.append((item, c, 1.0, quest, ref, max(1, maxcount)))
                else:
                    out.append((item, c, (mincount + maxcount) / 2.0, quest, None, 1))
            else:
                groups[r[2]].append(r)
        for g in groups.values():
            explicit = [r for r in g if r[1] != 0]
            equal = [r for r in g if r[1] == 0]
            used = 0.0
            for item, chance, _, mincount, maxcount in explicit:
                c = max(0.0, min(abs(chance), 100.0 - used))
                used += c
                ref = -mincount if mincount < 0 else None
                out.append((item, c, 1.0 if ref else (mincount + maxcount) / 2.0, chance < 0, ref,
                            max(1, maxcount) if ref else 1))
            if equal:
                each = max(0.0, 100.0 - used) / len(equal)
                for item, chance, _, mincount, maxcount in equal:
                    ref = -mincount if mincount < 0 else None
                    out.append((item, each, 1.0 if ref else (mincount + maxcount) / 2.0, False, ref,
                                max(1, maxcount) if ref else 1))
        return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    here = os.path.dirname(os.path.abspath(__file__))
    ap.add_argument("--data-dir", default=os.environ.get("FF_DATA_DIR", "/tmp/farmforever-data"),
                    help="where sources and the temporary database live (default %(default)s)")
    ap.add_argument("--out", default=os.path.join(here, "..", "FarmForever", "Data.lua"))
    ap.add_argument("--no-fetch", action="store_true", help="use the sources already in --data-dir")
    args = ap.parse_args()
    data = os.path.abspath(args.data_dir)

    for tool in ("git", "7z", "mariadbd", "mariadb", "mariadb-install-db"):
        if not shutil.which(tool):
            sys.exit("missing %s: apt-get install -y git p7zip-full mariadb-server" % tool)

    if args.no_fetch:
        src = dict(vm=os.path.join(data, "vmangos"), base=os.path.join(data, "brotalnia"),
                   qdb=os.path.join(data, "questiedb"))
        src["vm_sha"] = git_out(src["vm"], "rev-parse", "HEAD")
        src["base_sha"] = git_out(src["base"], "rev-parse", "HEAD")
        src["q_sha"] = git_out(src["qdb"], "rev-parse", "HEAD")
        wf = open(os.path.join(src["vm"], ".github/workflows/development-db-dump.yaml")).read()
        src["archive"] = re.search(r"WORLD_DB_ARCHIVE:\s*(\S+)", wf).group(1)
    else:
        src = fetch_sources(data)

    db = DB(os.path.join(data, "mariadb"))
    db.start()
    try:
        build_world_db(db, src)
        result = extract(db, src)
    finally:
        db.stop()
    write_lua(result, src, os.path.abspath(args.out))
    maps_of = collections.defaultdict(set)
    for s in result["spots"]:
        for i in range(0, len(s[5])):
            maps_of[s[5][i][0]].add(s[0])
    for kind in ("changed", "added"):
        ids = result["examples"][kind]
        step = max(1, len(ids) // 10)
        for e in ids[::step][:10]:
            m = result["mobs"][e]
            log("example %s: %d %s, levels %d-%d, rank %d, maps %s" % (
                kind, e, m[0], m[1], m[2], m[3], ",".join(sorted(str(x) for x in maps_of[e]))))


def extract(db, src):
    maps = Maps(os.path.join(src["qdb"], "data/Forever/conversion.json"))
    log("loading QuestieDB Forever spawns")
    qnpc = load_questie(os.path.join(src["qdb"], "data/Forever/foreverNpcDB.lua"), "QuestieDB.npcData")
    qobj = load_questie(os.path.join(src["qdb"], "data/Forever/foreverObjectDB.lua"), "QuestieDB.objectData")
    npc_cls = ZoneClassifier(maps, {k: v.get(7) for k, v in qnpc.items() if isinstance(v, dict)})
    obj_cls = ZoneClassifier(maps, {k: v.get(4) for k, v in qobj.items() if isinstance(v, dict)})
    # Combined point cloud as a fallback for areas where one kind is sparse.
    for k, v in obj_cls.grid.items():
        npc_cls.grid[k].extend(v)
    for k, v in list(npc_cls.grid.items()):
        obj_cls.grid[k] = v

    log("reading world database")
    event_conditions = {int(r[0]) for r in db.query("SELECT condition_entry FROM conditions WHERE type = 12")}

    # ---- factions
    ft = latest(db.query("SELECT id, build, faction_id, our_mask, friendly_mask, hostile_mask, "
                         "enemy_faction1, enemy_faction2, enemy_faction3, enemy_faction4, "
                         "friend_faction1, friend_faction2, friend_faction3, friend_faction4 "
                         "FROM faction_template WHERE build <= 5875 ORDER BY id, build"))
    fac = latest(db.query("SELECT id, build, reputation_list_id, base_rep_race_mask1, base_rep_race_mask2, "
                          "base_rep_race_mask3, base_rep_race_mask4, base_rep_value1, base_rep_value2, "
                          "base_rep_value3, base_rep_value4 FROM faction WHERE build <= 5875 ORDER BY id, build"))

    def friendly(mob_t, pl_t):
        a, p = [int(x) for x in ft[mob_t]], [int(x) for x in ft[pl_t]]
        if p[2] in a[6:10]:
            return False
        if p[2] in a[10:14]:
            return True
        return bool((a[4] & p[3]) or (a[3] & p[4]))

    def rep_friendly(faction_id, races):
        f = fac.get(faction_id)
        if not f or int(f[2]) < 0:
            return None
        # Friendly (>= 3000) by default for any race of the team.
        return any(int(f[3 + i]) & races and int(f[7 + i]) >= 3000 for i in range(4))

    def hostile(mob_t, pl_t):
        a, p = [int(x) for x in ft[mob_t]], [int(x) for x in ft[pl_t]]
        return p[2] in a[6:10] or bool(a[5] & p[3])

    def attackable(template):
        """Attackable by players and not part of a reputation faction they would be
        killing for nothing (Booty Bay, Argent Dawn, Cenarion Circle at neutral...)."""
        if template not in ft:
            return False
        faction_id = int(ft[template][2])
        f = fac.get(faction_id)
        if f and int(f[2]) >= 0 and not any(hostile(template, p)
                                            for p in ALLIANCE_TEMPLATES + HORDE_TEMPLATES):
            return False
        for races, players in ((ALLIANCE_RACES, ALLIANCE_TEMPLATES), (HORDE_RACES, HORDE_TEMPLATES)):
            if rep_friendly(faction_id, races):
                return False
            if any(friendly(template, p) for p in players):
                return False
        return True

    # ---- items
    items = latest(db.query("SELECT entry, patch, name, quality, sell_price, bonding, class "
                            "FROM item_template WHERE patch <= %d ORDER BY entry, patch" % PATCH))

    # ---- creature templates
    cls_hp = {(int(c), int(l)): float(h) for c, l, h in db.query(
        "SELECT class, level, health FROM creature_classlevelstats")}
    ct = latest(db.query("SELECT entry, patch, name, level_min, level_max, faction, npc_flags, type, rank, "
                         "unit_class, health_multiplier, loot_id, skinning_loot_id, gold_min, gold_max, "
                         "static_flags1, flags_extra, civilian "
                         "FROM creature_template WHERE patch <= %d ORDER BY entry, patch" % PATCH))
    mobs = {}
    why = collections.Counter()
    excluded_names = collections.defaultdict(set)   # lower-case name -> exclusion reasons
    for e, r in ct.items():
        excluded_names[r[2].lower()]  # every VMaNGOS name gets an entry
        (_, _, name, lmin, lmax, faction, npcf, ctype, rank, ucls, hpm, loot_id, skin_id,
         gmin, gmax, sf1, fx, civ) = r
        lmin, lmax, rank = int(lmin), int(lmax), int(rank)
        if int(npcf):
            why["npc flags"] += 1; excluded_names[name.lower()].add("npc flags"); continue
        if int(ctype) in SKIP_TYPES:
            why["critter/totem/pet"] += 1; excluded_names[name.lower()].add("critter/totem/pet"); continue
        if rank not in KEEP_RANKS:
            why["boss rank"] += 1; excluded_names[name.lower()].add("boss rank"); continue
        if lmin < 1 or lmax > MAX_LEVEL:
            why["level"] += 1; excluded_names[name.lower()].add("level"); continue
        if int(sf1) & BAD_STATIC_FLAGS or int(fx) & BAD_EXTRA_FLAGS:
            why["unattackable/trigger/guard flags"] += 1; excluded_names[name.lower()].add("unattackable/trigger/guard flags"); continue
        if int(civ):
            why["civilian"] += 1; excluded_names[name.lower()].add("civilian"); continue
        if not attackable(int(faction)):
            why["friendly faction"] += 1; excluded_names[name.lower()].add("friendly faction"); continue
        # Health at maxLevel, as Creature::SelectLevel computes it (rate config 1.0).
        hp = cls_hp.get((int(ucls), lmax)) or cls_hp.get((1, lmax)) or 0
        mobs[e] = dict(name=name, lmin=lmin, lmax=lmax, rank=rank,
                       health=max(1, int(round(hp * float(hpm)))) if hp else 0,
                       gmin=int(gmin), gmax=int(gmax), loot=int(loot_id), skin=int(skin_id),
                       ucls=int(ucls), hpm=float(hpm))
    log("creature templates kept:", len(mobs), "dropped:", dict(why))
    kept_names = {m["name"].lower() for m in mobs.values()}
    TOWN = {"npc flags", "friendly faction", "civilian", "unattackable/trigger/guard flags"}
    CITIES = {1453, 1454, 1455, 1456, 1457, 1458}

    def health_at(ucls, hpm, level):
        hp = cls_hp.get((ucls, level))
        return max(1, int(round(hp * hpm))) if hp else None

    # ---- pools (expected fraction of members that are up at once)
    pool_t = {int(r[0]): int(r[1]) for r in db.query(
        "SELECT entry, max_limit FROM pool_template WHERE patch_min <= %d AND patch_max >= %d" % (PATCH, PATCH))}
    pool_members = collections.defaultdict(list)   # pool -> [(kind, id, chance)]
    for g, p, ch in db.query("SELECT guid, pool_entry, chance FROM pool_creature WHERE patch_min <= %d AND patch_max >= %d" % (PATCH, PATCH)):
        pool_members[int(p)].append(("c", int(g), float(ch)))
    for g, p, ch in db.query("SELECT guid, pool_entry, chance FROM pool_gameobject WHERE patch_min <= %d AND patch_max >= %d" % (PATCH, PATCH)):
        pool_members[int(p)].append(("g", int(g), float(ch)))
    for p, mother, ch in db.query("SELECT pool_id, mother_pool, chance FROM pool_pool"):
        pool_members[int(mother)].append(("p", int(p), float(ch)))
    member_w = {}
    parent_of = {}
    for p, mem in pool_members.items():
        limit = pool_t.get(p, 0)
        n = len(mem)
        explicit = sum(m[2] for m in mem if m[2] > 0)
        nzero = sum(1 for m in mem if m[2] <= 0)
        for kind, i, ch in mem:
            if limit <= 0 or limit >= n:
                w = 1.0
            elif explicit > 0 and limit == 1:
                w = ch / 100.0 if ch > 0 else max(0.0, 100.0 - explicit) / 100.0 / max(1, nzero)
            else:
                w = float(limit) / n
            member_w[(kind, i)] = (w, p)
            if kind == "p":
                parent_of[i] = p

    def pool_weight(kind, i):
        w, seen = 1.0, set()
        key = (kind, i)
        while key in member_w and len(seen) < 10:
            pw, p = member_w[key]
            w *= pw
            seen.add(p)
            key = ("p", p)
        return w

    # ---- creature spawns
    event_c = {int(g) for g, ev in db.query("SELECT guid, event FROM game_event_creature") if int(ev) > 0}
    # Event mobs: every VMaNGOS spawn of the creature belongs to a game event (holidays etc.).
    spawn_kinds = collections.defaultdict(set)
    for row in db.query("SELECT guid, id, id2, id3, id4, id5 FROM creature "
                        "WHERE patch_min <= %d AND patch_max >= %d" % (PATCH, PATCH)):
        for i in row[1:6]:
            if int(i):
                spawn_kinds[int(i)].add(int(row[0]) in event_c)
    event_only = {i for i, k in spawn_kinds.items() if k == {True}}
    event_names = {ct[i][2].lower() for i in event_only if i in ct}
    placed = []                              # [npc, weight, respawn, uiMap, x, y]
    for row in db.query("SELECT guid, id, id2, id3, id4, id5, map, position_x, position_y, "
                        "spawntimesecsmin, spawntimesecsmax, spawn_flags FROM creature "
                        "WHERE map IN (0, 1) AND patch_min <= %d AND patch_max >= %d" % (PATCH, PATCH)):
        guid = int(row[0])
        ids = [int(i) for i in row[1:6] if int(i)]
        if not ids or int(row[11]) & BAD_SPAWN_FLAGS or guid in event_c:
            continue
        keep = [i for i in ids if i in mobs]
        if not keep:
            continue
        w = pool_weight("c", guid) / len(ids)
        if w <= 0:
            continue
        mapid, wx, wy = int(row[6]), float(row[7]), float(row[8])
        resp = (int(row[9]) + int(row[10])) / 2.0
        if resp <= 0:
            continue
        for npc in keep:
            hit = npc_cls.classify(npc, mapid, wx, wy)
            if not hit:
                continue
            z, x, y = hit
            placed.append([npc, w, resp, z[0], x, y])
    log("creature spawns placed:", len(placed), "zone decisions:", dict(npc_cls.stats))

    # Rare and rare-elite mobs with long timers often have many alternative spawn points
    # without a pool; only one of them is up at a time, so spread a weight of 1 over them.
    rare_total = collections.Counter()
    rare_resp = collections.defaultdict(list)
    for p in placed:
        if mobs[p[0]]["rank"] in (2, 4):
            rare_total[p[0]] += p[1]
            rare_resp[p[0]].append(p[2])
    capped = 0
    for p in placed:
        t = rare_total.get(p[0], 0)
        if t > 1 and sum(rare_resp[p[0]]) / len(rare_resp[p[0]]) >= 3600:
            p[1] /= t
            capped += 1
    log("rare spawn points spread out:", capped)

    # ---- WoW Forever delta (QuestieDB): levels/ranks/names, friendliness, spawns, new mobs
    delta = load_forever_delta(src["qdb"])
    resp_by_npc = {int(i): float(r) for i, r in db.query(
        "SELECT id, AVG((spawntimesecsmin + spawntimesecsmax) / 2) FROM creature GROUP BY id")}
    vm_output = {p[0] for p in placed}           # mobs that had open-world spawns before the delta
    forever = collections.Counter()
    changed, added, dropped = set(), set(), set()
    half_level, event_hits = [], []
    unmapped = collections.Counter()

    def delta_record(base, ops):
        """Scalars after the delta; spawn operations in order."""
        rec, spawn_ops = dict(base), []
        for field, op, value in ops:
            if field == "spawns":
                spawn_ops.append((op, value))
            elif op == "set":
                rec[field] = value
        return rec, spawn_ops

    new_zones = load_new_zones(src["qdb"], maps.all_ui)
    log("Forever-only zones:", sorted(set(new_zones.values())))

    def to_ui(points):
        """Delta points -> (uiMapID or new-zone name, x, y)."""
        out = []
        for zone, x, y in points:
            z = maps.by_area.get(zone)
            key = z[0] if z else new_zones.get(zone)
            if key is None or not (0 <= x <= 1 and 0 <= y <= 1):
                unmapped[zone] += 1
                continue
            out.append((key, x, y))
        return out

    def apply_spawn_ops(current, spawn_ops, weight, resp):
        """current: [(ui, x, y, w, resp)]; set replaces, add appends, remove drops points
        within half a map percent of a removed point."""
        for op, value in spawn_ops:
            pts = to_ui(spawn_points(value))
            if op == "set":
                current = [(ui, x, y, weight, resp) for ui, x, y in pts]
            elif op == "add":
                current = current + [(ui, x, y, weight, resp) for ui, x, y in pts]
            else:
                current = [c for c in current if not any(
                    c[0] == ui and abs(c[1] - x) < 0.005 and abs(c[2] - y) < 0.005 for ui, x, y in pts)]
        return current

    def friendly_or_flagged(rec):
        return bool(rec.get("friendlyToFaction")) or bool(rec.get("npcFlags"))

    by_npc = collections.defaultdict(list)
    for npc, w, resp, ui, x, y in placed:
        by_npc[npc].append((ui, x, y, w, resp))
    qkeys = ("name", "minLevelHealth", "maxLevelHealth", "minLevel", "maxLevel", "rank", "spawns",
             "waypoints", "zoneID", "questStarts", "questEnds", "factionID", "friendlyToFaction",
             "subName", "npcFlags")
    for npc, ops in sorted(delta["npc"].items()):
        if npc in ct:
            if npc not in mobs:
                continue                      # filtered out on VMaNGOS data (vendors, critters...)
            m = mobs[npc]
            rec, spawn_ops = delta_record({}, ops)
            if friendly_or_flagged(rec):
                del mobs[npc]
                by_npc.pop(npc, None)
                if npc in vm_output:
                    dropped.add(npc)
                continue
            if npc in event_only and spawn_ops:
                event_hits.append((npc, m["name"], "delta spawns ignored"))
                spawn_ops = []                # holiday/event mob: stays out entirely
            before = (m["name"], m["lmin"], m["lmax"], m["rank"])
            if isinstance(rec.get("name"), str) and rec["name"]:
                m["name"] = rec["name"]
            new_min = rec["minLevel"] if isinstance(rec.get("minLevel"), int) and rec["minLevel"] > 0 else None
            new_max = rec["maxLevel"] if isinstance(rec.get("maxLevel"), int) and rec["maxLevel"] > 0 else None
            lmin, lmax = new_min or m["lmin"], new_max or m["lmax"]
            if (new_min is None) != (new_max is None):
                # Only one end changed: distrust it when it stretches the range past 5 levels
                # or moves that end more than 10 levels (e.g. Broken Tooth 37-60).
                moved = abs((new_min or 0) - m["lmin"]) if new_min else abs(new_max - m["lmax"])
                if max(lmin, lmax) - min(lmin, lmax) > 5 or moved > 10:
                    half_level.append((npc, m["name"], "%d-%d" % (m["lmin"], m["lmax"]),
                                       "min %d" % new_min if new_min else "max %d" % new_max))
                    lmin, lmax = m["lmin"], m["lmax"]
            m["lmin"], m["lmax"] = lmin, max(lmin, lmax)
            if isinstance(rec.get("rank"), int):
                m["rank"] = rec["rank"]
            if m["rank"] not in KEEP_RANKS or m["lmax"] > MAX_LEVEL:
                del mobs[npc]
                by_npc.pop(npc, None)
                forever["dropped as boss/over level %d" % MAX_LEVEL] += 1
                continue
            if (m["name"], m["lmin"], m["lmax"], m["rank"]) != before:
                m["health"] = health_at(m["ucls"], m["hpm"], m["lmax"]) or m["health"]
                changed.add(npc)
                forever["changed name/level/rank"] += 1
            if spawn_ops:
                cur = by_npc.get(npc, [])
                resp = (sum(c[4] for c in cur) / len(cur)) if cur else resp_by_npc.get(npc, 300.0)
                by_npc[npc] = apply_spawn_ops(cur, spawn_ops, 1.0, resp or 300.0)
                changed.add(npc)
                forever["changed spawns"] += 1
        else:
            q = qnpc.get(npc)
            base = {qkeys[i - 1]: v for i, v in q.items()} if isinstance(q, dict) else {}
            rec, spawn_ops = delta_record(base, ops)
            lmin, lmax = rec.get("minLevel"), rec.get("maxLevel")
            lmin = lmin if isinstance(lmin, int) and lmin > 0 else None
            lmax = lmax if isinstance(lmax, int) and lmax > 0 else None
            if lmin is None and lmax is None:
                forever["new: no levels"] += 1
                continue
            lmin, lmax = lmin or lmax, max(lmax or lmin, lmin or lmax)
            if friendly_or_flagged(rec):
                forever["new: friendly or flagged"] += 1
                continue
            # The delta often leaves friendliness unstated for new copies of town NPCs: drop a
            # new mob whose name VMaNGOS only has on friendly, flagged or civilian NPCs.
            nm = (rec.get("name") or "").lower()
            if nm and nm not in kept_names and excluded_names.get(nm, set()) & TOWN:
                forever["new: same name as a VMaNGOS town NPC"] += 1
                continue
            if nm and nm in event_names:
                event_hits.append((npc, rec.get("name"), "new mob with an event mob's name dropped"))
                continue
            rank = rec.get("rank") if isinstance(rec.get("rank"), int) else 0
            if rank not in KEEP_RANKS or lmax > MAX_LEVEL:
                forever["new: boss or over level %d" % MAX_LEVEL] += 1
                continue
            pts = apply_spawn_ops([(ui, x, y, 1.0, 300.0) for ui, x, y in to_ui(spawn_points(base.get("spawns")))],
                                  spawn_ops, 1.0, 300.0)
            pts = sorted(set(pts), key=lambda p: (str(p[0]), p[1], p[2]))           # Questie lists can repeat a point
            if not pts:
                forever["new: no spawns on a known map"] += 1
                continue
            if all(isinstance(p[0], int) and p[0] in CITIES for p in pts):
                forever["new: only in capital cities"] += 1
                continue
            mobs[npc] = dict(name=rec.get("name") or "NPC %d" % npc, lmin=lmin, lmax=lmax, rank=rank,
                             health=health_at(1, 1.0, lmax), gmin=None, gmax=None, loot=0, skin=0,
                             ucls=1, hpm=1.0, new=True)
            by_npc[npc] = pts
            added.add(npc)
    placed = [[npc, w, resp, ui, x, y] for npc, lst in by_npc.items() if npc in mobs
              for ui, x, y, w, resp in lst]
    log("Forever delta: changed %d, added %d, dropped as friendly/flagged %d; %s; unmapped spawn zones %s"
        % (len(changed), len(added), len(dropped), dict(forever), dict(unmapped.most_common(8))))
    for h in half_level:
        log("half-changed levels ignored: %d %s (VMaNGOS %s, delta %s)" % h)
    for h in event_hits:
        log("event mob: %d %s: %s" % h)

    spawns = collections.defaultdict(list)   # (ui, cx, cy) -> [(npc, weight, respawn, x, y)]
    for npc, w, resp, ui, x, y in placed:
        cx, cy = min(GRID - 1, max(0, int(x * GRID))), min(GRID - 1, max(0, int(y * GRID)))
        spawns[(ui, cx, cy)].append((npc, w, resp, x, y))

    spots = []
    used_mobs = set()
    for (ui, cx, cy), lst in sorted(spawns.items(), key=lambda kv: (isinstance(kv[0][0], str), str(kv[0][0]) if isinstance(kv[0][0], str) else kv[0][0], kv[0][1], kv[0][2])):
        total = sum(s[1] for s in lst)
        if total < SPOT_MIN_SPAWNS - 1e-9:
            continue
        mx = sum(s[1] * s[3] for s in lst) / total
        my = sum(s[1] * s[4] for s in lst) / total
        per = collections.OrderedDict()
        for npc, w, resp, x, y in lst:
            a = per.setdefault(npc, [0.0, 0.0])
            a[0] += w
            a[1] += w * resp
        mobs_here = sorted(per.items(), key=lambda kv: (-steady(kv[1][0]), kv[0]))
        spots.append((ui, cx, cy, mx, my, [(n, a[0], a[1] / a[0]) for n, a in mobs_here
                                           if round(steady(a[0]), 2) > 0]))
        used_mobs.update(t[0] for t in spots[-1][5])
    log("spots:", len(spots), "mobs in spots:", len(used_mobs))

    # ---- loot
    cl = Loot(db, "creature_loot_template", event_conditions)
    rl = Loot(db, "reference_loot_template", event_conditions)
    sl = Loot(db, "skinning_loot_template", event_conditions)

    def is_quest_item(item):
        it = items.get(item)
        return it is None or int(it[6]) == 12

    ref_cache = {}

    def ref_value(ref, depth=0):
        """Expected vendor value (copper) of one roll of a reference table."""
        if ref in ref_cache:
            return ref_cache[ref]
        if depth > 8:
            return 0.0
        v = 0.0
        for item, chance, count, quest, sub, rep in rl.effective(ref):
            if quest:
                continue
            if sub:
                v += chance / 100.0 * rep * ref_value(sub, depth + 1)
            elif not is_quest_item(item):
                v += chance / 100.0 * count * int(items[item][4])
        ref_cache[ref] = v
        return v

    used_items = set()

    def direct(store, entry):
        lst, v = [], 0.0
        agg = collections.OrderedDict()
        for item, chance, count, quest, ref, rep in store.effective(entry):
            if quest:
                continue
            if ref:
                v += chance / 100.0 * rep * ref_value(ref)
                continue
            if is_quest_item(item):
                continue
            agg[item] = agg.get(item, 0.0) + chance
        for item, chance in sorted(agg.items(), key=lambda kv: (-steady(kv[1]), kv[0])):
            if steady(chance) >= MIN_CHANCE:
                lst.append((item, min(chance, 100.0)))
                used_items.add(item)
        return lst, v

    def all_items(store, entry, depth=0):
        """Every item a loot table can produce, at any chance, references included."""
        out = set()
        for item, chance, count, quest, ref, rep in store.effective(entry):
            if ref:
                if depth < 8:
                    out |= all_items(rl, ref, depth + 1)
            else:
                out.add(item)
        return out

    out_mobs = {}
    for e in sorted(used_mobs):
        m = mobs[e]
        loot, v = direct(cl, m["loot"]) if m["loot"] else ([], 0.0)
        skin = None
        if m["skin"] and sl.has(m["skin"]):
            skin, _ = direct(sl, m["skin"])
        out_mobs[e] = [m["name"], m["lmin"], m["lmax"], m["rank"], m["health"] or None, m["gmin"], m["gmax"],
                       int(round(v)), loot, skin, None]

    # ---- Forever extra drops: items QuestieDB's delta says a mob drops in Forever but that its
    # VMaNGOS loot table does not have. Chances are unknown, so ids only.
    extra_items = {}                                   # item -> (name, class) from the delta
    droppers = collections.defaultdict(set)
    for item, ops in delta["item"].items():
        rec = {}
        gen_set = None
        for field, op, value in ops:
            if field == "npcDrops":
                ids = {int(i) for i in lua_list(value) if isinstance(i, (int, float))}
                if op == "set":
                    droppers[item] = set(ids)
                elif op == "add":
                    droppers[item] |= ids
                else:
                    droppers[item] -= ids
            elif op == "set" and field in ("name", "class"):
                rec[field] = value
        extra_items[item] = (rec.get("name"), rec.get("class"))
    n_extra, skipped_quest, skipped_noname = 0, 0, 0
    loot_sets = {}
    extra_by_mob = collections.defaultdict(list)
    for item in sorted(droppers):
        name, iclass = extra_items.get(item, (None, None))
        vm = items.get(item)
        if (vm and int(vm[6]) == 12) or iclass == 12:
            skipped_quest += 1
            continue
        if not vm and not name:
            skipped_noname += 1
            continue
        for npc in sorted(droppers[item]):
            if npc not in out_mobs:
                continue
            m = mobs[npc]
            if npc not in loot_sets:
                loot_sets[npc] = all_items(cl, m["loot"]) if m["loot"] else set()
            if item in loot_sets[npc]:
                continue
            extra_by_mob[npc].append(item)
            n_extra += 1
    extra_names = {}
    for npc, lst in extra_by_mob.items():
        out_mobs[npc][10] = lst
        for item in lst:
            if item in items:
                used_items.add(item)
            else:
                extra_names[item] = extra_items[item][0]
    forever["extraDrops"] = n_extra
    log("Forever extra drops: %d on %d mobs (%d quest items and %d unnamed items skipped)"
        % (n_extra, len(extra_by_mob), skipped_quest, skipped_noname))

    # ---- gathering nodes
    gt = latest(db.query("SELECT entry, patch, name, type, data0, data1 FROM gameobject_template "
                         "WHERE patch <= %d ORDER BY entry, patch" % PATCH))
    gl = Loot(db, "gameobject_loot_template", event_conditions)
    objects = {}
    for e, (_, _, name, gtype, lock, lootid) in gt.items():
        if int(gtype) != 3 or int(lock) not in GATHER_LOCKS:
            continue
        prof, skill = GATHER_LOCKS[int(lock)]
        agg = collections.OrderedDict()

        def walk(store, entry, mult, depth=0):
            for item, chance, count, quest, ref, rep in store.effective(entry):
                if quest:
                    continue
                if ref:
                    if depth < 8:
                        walk(rl, ref, mult * chance / 100.0 * rep, depth + 1)
                    continue
                if is_quest_item(item):
                    continue
                agg[item] = agg.get(item, 0.0) + mult * chance
        walk(gl, int(lootid), 1.0)
        lst = [(i, min(c, 100.0)) for i, c in sorted(agg.items(), key=lambda kv: (-steady(kv[1]), kv[0])) if steady(c) >= MIN_CHANCE]
        objects[e] = [name, prof, skill, lst]
    event_g = {int(g) for g, ev in db.query("SELECT guid, event FROM game_event_gameobject") if int(ev) > 0}
    by_obj = collections.defaultdict(list)       # object -> [(ui, x, y, weight, respawn)]
    for guid, oid, mapid, wx, wy, rmin, rmax, sflags in db.query(
            "SELECT guid, id, map, position_x, position_y, spawntimesecsmin, spawntimesecsmax, spawn_flags "
            "FROM gameobject WHERE map IN (0, 1) AND patch_min <= %d AND patch_max >= %d" % (PATCH, PATCH)):
        oid, guid = int(oid), int(guid)
        if oid not in objects or int(sflags) & 0x02 or guid in event_g:
            continue
        w = pool_weight("g", guid)
        resp = (abs(int(rmin)) + abs(int(rmax))) / 2.0
        if w <= 0 or resp <= 0:
            continue
        hit = obj_cls.classify(oid, int(mapid), float(wx), float(wy))
        if not hit:
            continue
        z, x, y = hit
        by_obj[oid].append((z[0], x, y, w, resp))

    # Forever delta for herb and ore nodes. A delta spawn point gets the share of points that
    # are up at once in VMaNGOS' pools for that node (same object, else same name), so the
    # counts stay "expected nodes up" like the VMaNGOS ones; respawn likewise, else 300 s.
    by_name = collections.defaultdict(list)
    for oid, lst in by_obj.items():
        by_name[objects[oid][0]].extend(lst)

    def share(lst):
        if not lst:
            return 1.0, 300.0
        return sum(c[3] for c in lst) / len(lst), sum(c[4] for c in lst) / len(lst)
    node_changed, node_added = 0, 0
    template_by_name = {}
    for oid, o in sorted(objects.items()):
        template_by_name.setdefault(o[0], o)
    qokeys = ("name", "questStarts", "questEnds", "spawns", "zoneID", "factionID", "waypoints")
    for oid, ops in sorted(delta["object"].items()):
        if not any(f == "spawns" for f, _, _ in ops):
            continue
        if oid in gt:
            if oid not in objects:
                continue                      # not a herb or ore node
            w, resp = share(by_obj.get(oid) or by_name.get(objects[oid][0]))
            _, spawn_ops = delta_record({}, ops)
            by_obj[oid] = apply_spawn_ops(by_obj.get(oid, []), spawn_ops, w, resp)
            node_changed += 1
        else:
            q = qobj.get(oid)
            base = {qokeys[i - 1]: v for i, v in q.items() if i <= len(qokeys)} if isinstance(q, dict) else {}
            rec, spawn_ops = delta_record(base, ops)
            tmpl = template_by_name.get(rec.get("name"))
            if not tmpl:
                continue                      # not a known herb or ore node
            w, resp = share(by_name.get(tmpl[0]))
            pts = apply_spawn_ops([(ui, x, y, w, resp) for ui, x, y in to_ui(spawn_points(base.get("spawns")))],
                                  spawn_ops, w, resp)
            if pts:
                objects[oid] = list(tmpl)
                by_obj[oid] = pts
                node_added += 1
    log("Forever delta nodes: %d objects respawned, %d new node objects" % (node_changed, node_added))
    gspawns = collections.defaultdict(list)
    for oid, lst in by_obj.items():
        for ui, x, y, w, resp in lst:
            cx, cy = min(GRID - 1, max(0, int(x * GRID))), min(GRID - 1, max(0, int(y * GRID)))
            gspawns[(ui, cx, cy)].append((oid, w, resp, x, y))
    nodes, used_objects = [], set()
    for (ui, cx, cy), lst in sorted(gspawns.items(), key=lambda kv: (isinstance(kv[0][0], str), str(kv[0][0]) if isinstance(kv[0][0], str) else kv[0][0], kv[0][1], kv[0][2])):
        total = sum(s[1] for s in lst)
        if total <= 0:
            continue
        mx = sum(s[1] * s[3] for s in lst) / total
        my = sum(s[1] * s[4] for s in lst) / total
        per = collections.OrderedDict()
        for oid, w, resp, x, y in lst:
            a = per.setdefault(oid, [0.0, 0.0])
            a[0] += w
            a[1] += w * resp
        lst = [(o, a[0], a[1] / a[0]) for o, a in sorted(per.items(), key=lambda kv: (-steady(kv[1][0]), kv[0]))
               if round(steady(a[0]), 3) > 0]
        if lst:
            nodes.append((ui, cx, cy, mx, my, lst))
        used_objects.update(t[0] for t in lst)
    objects = {k: v for k, v in objects.items() if k in used_objects}
    for o in objects.values():
        for i, _ in o[3]:
            used_items.add(i)
    log("gathering objects:", len(objects), "node cells:", len(nodes), "zone decisions:", dict(obj_cls.stats))

    out_items = {}
    for i in sorted(used_items):
        it = items[i]
        out_items[i] = (it[2], int(it[3]), int(it[4]), int(it[5]))
    for i, name in extra_names.items():
        out_items[i] = (name, 1, 0, 0)           # not in VMaNGOS: quality/price unknown
    summary = dict(changed=len(changed & set(out_mobs)), added=len(added & set(out_mobs)),
                   dropped=len(dropped), extraDrops=n_extra)
    log("forever summary:", summary)
    return dict(items=out_items, mobs=out_mobs, spots=spots, objects=objects, nodes=nodes,
                forever_build=maps.build, forever=summary,
                examples=dict(changed=sorted(changed & set(out_mobs)), added=sorted(added & set(out_mobs))))


# --------------------------------------------------------------------------- output

def lstr(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def steady(x):
    """Drops float noise from sums whose order follows the database's row order, so a value
    on a rounding boundary (0.1225) rounds the same way in every build of the same sources."""
    return round(x, 9)


def num(x, places=2):
    if isinstance(x, int):
        return str(x)
    r = round(steady(x), places)
    if r == int(r):
        return str(int(r))
    return ("%.*f" % (places, r)).rstrip("0").rstrip(".")


def flat(pairs, fmt):
    return "{" + ",".join(",".join(fmt(p)) for p in pairs) + "}"


def write_lua(res, src, out):
    built = datetime.date.today().isoformat()
    vm, q = src["vm_sha"], src["q_sha"]
    L = []
    L.append("-- FarmForever game data: generated by tools/build_data.py, do not edit by hand.")
    L.append("-- Sources: VMaNGOS world database (GPL-2.0) %s, Questie NPC spawns (GPL-3.0) %s." % (vm, q))
    L.append("-- VMaNGOS = vmangos/core sql/migrations at %s applied to brotalnia/database %s (%s)."
             % (vm, src["archive"], src["base_sha"]))
    L.append("-- Questie = Questie/QuestieDB %s: WoW Forever map bounds (client %s) and zone assignment."
             % (q, res.get("forever_build") or "?"))
    L.append("-- Forever delta = Questie/QuestieDB %s src/corrections/Forever: generated delta-base, then authored"
             % q)
    L.append("--   fixes, applied on top of VMaNGOS (names, levels, ranks, friendliness, spawns, new mobs, drops).")
    L.append("-- items[id] = { name, quality, sellPrice, bonding }  (Forever-only items: quality 1, price 0)")
    L.append("-- mobs[id] = { name, minLevel, maxLevel, rank, healthAtMaxLevel|nil, minCoin|nil, maxCoin|nil,")
    L.append("--              worldDropValue, loot, skinning|nil, extraDrops|nil }  (extraDrops: Forever drops, chance unknown)")
    L.append("-- spots[i] = { uiMapID or zoneName, cellX, cellY, meanX, meanY, { npcID, spawnCount, respawnSec, ... } }")
    L.append("--   (zoneName: a zone Forever added that has no Classic uiMapID, e.g. \"Zephras Isle\"; resolve in game)")
    L.append("local _, ns = ...")
    L.append("ns.data = {")
    L.append('  built = "%s",' % built)
    L.append('  sources = "VMaNGOS %s, Questie %s, QuestieDB Forever delta %s",' % (vm[:7], q[:7], q[:7]))
    fv = res["forever"]
    L.append("  forever = { changed = %d, added = %d, dropped = %d, extraDrops = %d },"
             % (fv["changed"], fv["added"], fv["dropped"], fv["extraDrops"]))
    L.append("  items = {")
    for i, (name, ql, sell, bond) in sorted(res["items"].items()):
        L.append("[%d]={%s,%d,%d,%d}," % (i, lstr(name), ql, sell, bond))
    L.append("  },")
    L.append("  mobs = {")
    pairs = lambda p: (str(p[0]), num(p[1]))
    opt = lambda x: "nil" if x is None else str(x)
    for e, m in sorted(res["mobs"].items()):
        name, lmin, lmax, rank, hp, gmin, gmax, v, loot, skin, extra = m
        L.append("[%d]={%s,%d,%d,%d,%s,%s,%s,%d,%s,%s,%s}," % (
            e, lstr(name), lmin, lmax, rank, opt(hp), opt(gmin), opt(gmax), v, flat(loot, pairs),
            "nil" if skin is None else flat(skin, pairs),
            "nil" if not extra else "{" + ",".join(str(i) for i in extra) + "}"))
    L.append("  },")
    L.append("  spots = {")
    triple = lambda t: (str(t[0]), num(t[1]), str(int(round(t[2]))))
    mapkey = lambda ui: lstr(ui) if isinstance(ui, str) else str(ui)
    for ui, cx, cy, mx, my, lst in res["spots"]:
        L.append("{%s,%d,%d,%s,%s,%s}," % (mapkey(ui), cx, cy, num(mx, 4), num(my, 4), flat(lst, triple)))
    L.append("  },")
    L.append("  objects = {")
    for o, (name, prof, skill, lst) in sorted(res["objects"].items()):
        L.append("[%d]={%s,%s,%d,%s}," % (o, lstr(name), lstr(prof), skill, flat(lst, pairs)))
    L.append("  },")
    L.append("  nodes = {")
    triple3 = lambda t: (str(t[0]), num(t[1], 3), str(int(round(t[2]))))
    for ui, cx, cy, mx, my, lst in res["nodes"]:
        L.append("{%s,%d,%d,%s,%s,%s}," % (mapkey(ui), cx, cy, num(mx, 4), num(my, 4), flat(lst, triple3)))
    L.append("  },")
    L.append("}")
    text = "\n".join(L) + "\n"
    tmp = out + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(tmp, out)
    log("wrote %s (%d bytes): %d items, %d mobs, %d spots, %d objects, %d nodes" % (
        out, len(text.encode("utf-8")), len(res["items"]), len(res["mobs"]), len(res["spots"]),
        len(res["objects"]), len(res["nodes"])))


if __name__ == "__main__":
    main()
