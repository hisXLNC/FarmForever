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
    q_sha = sparse_clone(QUESTIEDB_URL, qdb, ["/data/Forever/conversion.json",
                                              "/data/Forever/foreverNpcDB.lua",
                                              "/data/Forever/foreverObjectDB.lua"])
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


# --------------------------------------------------------------------------- geometry

class Maps:
    """WoW Forever zone/city map frames (UiMapAssignment bounds of the Forever client,
    as recorded by QuestieDB's Era->Forever conversion manifest)."""

    def __init__(self, conversion_json):
        conv = json.load(open(conversion_json))
        self.zones = []           # (uiMapID, mapID, areaID, left, right, top, bottom)
        self.by_area = {}
        self.by_ui = {}
        for t in conv["geometry"]["transforms"]:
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
    for e, r in ct.items():
        (_, _, name, lmin, lmax, faction, npcf, ctype, rank, ucls, hpm, loot_id, skin_id,
         gmin, gmax, sf1, fx, civ) = r
        lmin, lmax, rank = int(lmin), int(lmax), int(rank)
        if int(npcf):
            why["npc flags"] += 1; continue
        if int(ctype) in SKIP_TYPES:
            why["critter/totem/pet"] += 1; continue
        if rank not in KEEP_RANKS:
            why["boss rank"] += 1; continue
        if lmin < 1 or lmax > MAX_LEVEL:
            why["level"] += 1; continue
        if int(sf1) & BAD_STATIC_FLAGS or int(fx) & BAD_EXTRA_FLAGS:
            why["unattackable/trigger/guard flags"] += 1; continue
        if int(civ):
            why["civilian"] += 1; continue
        if not attackable(int(faction)):
            why["friendly faction"] += 1; continue
        # Health at maxLevel, as Creature::SelectLevel computes it (rate config 1.0).
        hp = cls_hp.get((int(ucls), lmax)) or cls_hp.get((1, lmax)) or 0
        mobs[e] = dict(name=name, lmin=lmin, lmax=lmax, rank=rank,
                       health=max(1, int(round(hp * float(hpm)))) if hp else 0,
                       gmin=int(gmin), gmax=int(gmax), loot=int(loot_id), skin=int(skin_id))
    log("creature templates kept:", len(mobs), "dropped:", dict(why))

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
    spawns = collections.defaultdict(list)   # (ui, cx, cy) -> [(npc, weight, respawn, x, y)]
    for npc, w, resp, ui, x, y in placed:
        cx, cy = min(GRID - 1, max(0, int(x * GRID))), min(GRID - 1, max(0, int(y * GRID)))
        spawns[(ui, cx, cy)].append((npc, w, resp, x, y))

    spots = []
    used_mobs = set()
    for (ui, cx, cy), lst in sorted(spawns.items()):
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
        mobs_here = sorted(per.items(), key=lambda kv: (-kv[1][0], kv[0]))
        spots.append((ui, cx, cy, mx, my, [(n, a[0], a[1] / a[0]) for n, a in mobs_here
                                           if round(a[0], 2) > 0]))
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
        for item, chance in sorted(agg.items(), key=lambda kv: (-kv[1], kv[0])):
            if chance >= MIN_CHANCE:
                lst.append((item, min(chance, 100.0)))
                used_items.add(item)
        return lst, v

    out_mobs = {}
    for e in sorted(used_mobs):
        m = mobs[e]
        loot, v = direct(cl, m["loot"]) if m["loot"] else ([], 0.0)
        skin = None
        if m["skin"] and sl.has(m["skin"]):
            skin, _ = direct(sl, m["skin"])
        out_mobs[e] = (m["name"], m["lmin"], m["lmax"], m["rank"], m["health"], m["gmin"], m["gmax"],
                       int(round(v)), loot, skin)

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
        lst = [(i, min(c, 100.0)) for i, c in sorted(agg.items(), key=lambda kv: (-kv[1], kv[0])) if c >= MIN_CHANCE]
        objects[e] = [name, prof, skill, lst]
    event_g = {int(g) for g, ev in db.query("SELECT guid, event FROM game_event_gameobject") if int(ev) > 0}
    gspawns = collections.defaultdict(list)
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
        cx, cy = min(GRID - 1, max(0, int(x * GRID))), min(GRID - 1, max(0, int(y * GRID)))
        gspawns[(z[0], cx, cy)].append((oid, w, resp, x, y))
    nodes, used_objects = [], set()
    for (ui, cx, cy), lst in sorted(gspawns.items()):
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
        lst = [(o, a[0], a[1] / a[0]) for o, a in sorted(per.items(), key=lambda kv: (-kv[1][0], kv[0]))
               if round(a[0], 3) > 0]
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
    return dict(items=out_items, mobs=out_mobs, spots=spots, objects=objects, nodes=nodes,
                forever_build=maps.build)


# --------------------------------------------------------------------------- output

def lstr(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def num(x, places=2):
    if isinstance(x, int):
        return str(x)
    r = round(x, places)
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
    L.append("-- items[id] = { name, quality, sellPrice, bonding }")
    L.append("-- mobs[id] = { name, minLevel, maxLevel, rank, healthAtMaxLevel, minCoin, maxCoin, worldDropValue, loot, skinning }")
    L.append("-- spots[i] = { uiMapID, cellX, cellY, meanX, meanY, { npcID, spawnCount, respawnSec, ... } }")
    L.append("local _, ns = ...")
    L.append("ns.data = {")
    L.append('  built = "%s",' % built)
    L.append('  sources = "VMaNGOS %s, Questie %s",' % (vm[:7], q[:7]))
    L.append("  items = {")
    for i, (name, ql, sell, bond) in sorted(res["items"].items()):
        L.append("[%d]={%s,%d,%d,%d}," % (i, lstr(name), ql, sell, bond))
    L.append("  },")
    L.append("  mobs = {")
    pairs = lambda p: (str(p[0]), num(p[1]))
    for e, m in sorted(res["mobs"].items()):
        name, lmin, lmax, rank, hp, gmin, gmax, v, loot, skin = m
        s = "[%d]={%s,%d,%d,%d,%d,%d,%d,%d,%s" % (e, lstr(name), lmin, lmax, rank, hp, gmin, gmax, v,
                                                  flat(loot, pairs))
        if skin is not None:
            s += "," + flat(skin, pairs)
        L.append(s + "},")
    L.append("  },")
    L.append("  spots = {")
    triple = lambda t: (str(t[0]), num(t[1]), str(int(round(t[2]))))
    for ui, cx, cy, mx, my, lst in res["spots"]:
        L.append("{%d,%d,%d,%s,%s,%s}," % (ui, cx, cy, num(mx, 4), num(my, 4), flat(lst, triple)))
    L.append("  },")
    L.append("  objects = {")
    for o, (name, prof, skill, lst) in sorted(res["objects"].items()):
        L.append("[%d]={%s,%s,%d,%s}," % (o, lstr(name), lstr(prof), skill, flat(lst, pairs)))
    L.append("  },")
    L.append("  nodes = {")
    triple3 = lambda t: (str(t[0]), num(t[1], 3), str(int(round(t[2]))))
    for ui, cx, cy, mx, my, lst in res["nodes"]:
        L.append("{%d,%d,%d,%s,%s,%s}," % (ui, cx, cy, num(mx, 4), num(my, 4), flat(lst, triple3)))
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
