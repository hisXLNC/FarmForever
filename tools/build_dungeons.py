#!/usr/bin/env python3
"""Build FarmForever/Dungeons.lua: what's in each dungeon, for judging it as a solo farm.

Usage:  python tools/build_dungeons.py world_full_14_june_2021.sql [--out FarmForever/Dungeons.lua]

Reads the base world dump VMaNGOS builds on (https://github.com/brotalnia/database, GPL-2.0;
unpack the .7z first, on Windows with `tar -xf`). It needs Python alone: the dump is read as
text. Dungeons were finished when that dump was made and don't change, so unlike Data.lua this
isn't part of the weekly refresh (.github/workflows/data.yml); run it by hand when needed.
"""

import argparse
import collections
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_data import (BAD_SPAWN_FLAGS, MIN_CHANCE, PATCH, SKIP_TYPES, flat, lstr, num, steady)

TABLES = ("map_template", "areatrigger_teleport", "creature", "creature_template", "creature_loot_template",
          "reference_loot_template", "skinning_loot_template", "item_template", "conditions",
          "pool_creature", "pool_template", "game_event_creature")
PULL_YARDS = 10       # mobs standing this close together come at you together
PULL_MAX = 5
# creature_template.unit_flags: 0x2 not attackable, 0x100 immune to players, 0x2000000 not selectable
BAD_UNIT_FLAGS = 0x2 | 0x100 | 0x2000000

# Dungeons whose wings are places of their own, split by the entrance each mob is nearest to:
# map -> { wing: (x, y) of its entrance }. The other dungeons are one place.
WINGS = {
    189: {"Graveyard": (1687, 1050), "Library": (255, -209), "Armory": (1610, -323), "Cathedral": (855, 1321)},
}
EXTRA_LOOT_FLAG = 0x80   # creature_template.flags_extra: invisible trigger


def read_tables(path):
    """Every row of the tables wanted, as dicts."""
    out = {t: [] for t in TABLES}
    head = re.compile(r"INSERT INTO `(\w+)` \(([^)]*)\) VALUES")
    value = re.compile(r"\s*(?:'((?:[^'\\]|\\.|'')*)'|([^,']+))\s*(?:,|$)")
    table = cols = None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if line.startswith("INSERT INTO"):
                m = head.match(line)
                table = m.group(1) if m and m.group(1) in out else None
                cols = [c.strip(" `") for c in m.group(2).split(",")] if table else None
            elif table and line.startswith("\t("):
                body = line.strip()
                done = body.endswith(";")
                body = body.rstrip(",;")[1:-1]
                vals = [a if b == "" else b.strip() for a, b in value.findall(body)]
                if len(vals) != len(cols):
                    sys.exit("can't read a row of %s: %s" % (table, body[:200]))
                out[table].append(dict(zip(cols, vals)))
                if done:
                    table = None
    for t in TABLES:
        if not out[t]:
            print("note: no rows of", t, file=sys.stderr)
    return out


def text(s):
    return s.replace("\\'", "'").replace("''", "'").replace('\\"', '"').replace("\\\\", "\\")


def current(r):
    return int(r.get("patch_min") or 0) <= PATCH <= int(r.get("patch_max") or PATCH)


def latest(rows, key="entry"):
    out = {}
    for r in sorted((r for r in rows if int(r["patch"]) <= PATCH), key=lambda r: int(r["patch"])):
        out[int(r[key])] = r
    return out


class Loot:
    """A loot table, with mangos' rules for groups and references (as in build_data.py)."""

    def __init__(self, rows, holiday):
        self.t = collections.defaultdict(list)
        for r in rows:
            if current(r) and int(r["condition_id"]) not in holiday:
                self.t[int(r["entry"])].append((int(r["item"]), float(r["ChanceOrQuestChance"]), int(r["groupid"]),
                                                int(r["mincountOrRef"]), int(r["maxcount"])))

    def effective(self, entry):
        """[(item, chance%, average count, reference or None)], quest drops left out"""
        out, groups = [], collections.defaultdict(list)
        for r in self.t.get(entry, ()):
            groups[r[2]].append(r)
        for g, rows in groups.items():
            used = sum(abs(r[1]) for r in rows) if g else 0
            equal = [r for r in rows if r[1] == 0] if g else []
            each = max(0.0, 100.0 - used) / len(equal) if equal else 0
            for item, chance, _, low, high in rows:
                if chance < 0:
                    continue
                c = each if g and chance == 0 else min(chance, 100.0)
                if low < 0:
                    out.append((item, c, max(1, high), -low))
                else:
                    out.append((item, c, (low + high) / 2.0, None))
        return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dump")
    here = os.path.dirname(os.path.abspath(__file__))
    ap.add_argument("--out", default=os.path.join(here, "..", "FarmForever", "Dungeons.lua"))
    args = ap.parse_args()
    T = read_tables(args.dump)

    holiday = {int(r["condition_entry"]) for r in T["conditions"] if int(r["type"]) == 12}
    items, ct = latest(T["item_template"]), latest(T["creature_template"])
    maps = {i: text(r["map_name"]) for i, r in latest(T["map_template"]).items() if int(r["map_type"]) == 1}
    entry_level = {}
    for r in T["areatrigger_teleport"]:
        m = int(r["target_map"])
        if m in maps and int(r["patch"]) <= PATCH:
            entry_level[m] = min(entry_level.get(m, 99), int(r["required_level"]))
    cl, rl, sl = (Loot(T[t], holiday) for t in ("creature_loot_template", "reference_loot_template", "skinning_loot_template"))

    def sells(item):
        return item in items and int(items[item]["class"]) != 12

    refs = {}

    def ref_value(ref, depth=0):
        """What one roll of a shared table is worth to a vendor."""
        if ref not in refs:
            v = 0.0
            for item, chance, count, sub in rl.effective(ref):
                if sub:
                    v += chance / 100 * count * (ref_value(sub, depth + 1) if depth < 8 else 0)
                elif sells(item):
                    v += chance / 100 * count * int(items[item]["sell_price"])
            refs[ref] = v
        return refs[ref]

    used_items = set()

    def drops(store, entry):
        """What one kill gives of each item (in %: 250 is two and a half), and the value of shared tables."""
        agg, v = collections.Counter(), 0.0
        for item, chance, count, ref in store.effective(entry):
            if ref:
                v += chance / 100 * count * ref_value(ref)
            elif sells(item):
                agg[item] += chance * count
        lst = [(i, c) for i, c in sorted(agg.items(), key=lambda kv: (-steady(kv[1]), kv[0])) if steady(c) >= MIN_CHANCE]
        used_items.update(i for i, _ in lst)
        return lst, v

    # Pools: how many of their mobs are there at once.
    limit = {int(r["entry"]): int(r["max_limit"]) for r in T["pool_template"] if current(r)}
    members = collections.Counter(int(r["pool_entry"]) for r in T["pool_creature"] if current(r))
    pooled = {}
    for r in T["pool_creature"]:
        p = int(r["pool_entry"])
        if current(r) and 0 < limit.get(p, 0) < members[p]:
            pooled[int(r["guid"])] = limit[p] / members[p]
    event = {int(r["guid"]) for r in T["game_event_creature"] if int(r["event"]) > 0}

    def fights(t):
        return (int(t["npc_flags"]) == 0 and int(t["type"]) not in SKIP_TYPES and not int(t["civilian"])
                and not int(t["unit_flags"]) & BAD_UNIT_FLAGS and not int(t["flags_extra"]) & EXTRA_LOOT_FLAG)

    def pays(t):
        return int(t["loot_id"]) > 0 or int(t["gold_max"]) > 0

    spawns = collections.defaultdict(list)        # map -> [(npc, weight, x, y, z)]
    for r in T["creature"]:
        m, guid = int(r["map"]), int(r["guid"])
        if m not in maps or not current(r) or guid in event or int(r["spawn_flags"]) & BAD_SPAWN_FLAGS:
            continue
        ids = [i for i in (int(r[k]) for k in ("id", "id2", "id3", "id4")) if i]
        for i in ids:
            if i in ct and fights(ct[i]):
                spawns[m].append((i, pooled.get(guid, 1.0) / len(ids), float(r["position_x"]), float(r["position_y"]),
                                  float(r["position_z"])))

    mobs, out = {}, []
    for m in sorted(spawns):
        # Mobs that give nothing are in the way only when they're on the side of those that do.
        sides = {ct[s[0]]["faction"] for s in spawns[m] if pays(ct[s[0]])}
        lst = [s for s in spawns[m] if pays(ct[s[0]]) or ct[s[0]]["faction"] in sides]
        wings = collections.defaultdict(list)
        for s in lst:
            w = WINGS.get(m)
            wings[min(w, key=lambda k: math.dist(w[k], s[2:4])) if w else ""].append(s)
        for wing, here_ in sorted(wings.items()):
            count, near = collections.Counter(), collections.Counter()
            for npc, w, x, y, z in here_:
                pull = sum(o[1] for o in here_ if math.dist((x, y, z), o[2:5]) <= PULL_YARDS)
                count[npc] += w
                near[npc] += w * min(PULL_MAX, max(1.0, pull))
            if sum(count.values()) < 10:
                continue
            rows = [(npc, n, near[npc] / n) for npc, n in sorted(count.items())]
            out.append((m, maps[m], wing, entry_level.get(m, 1), rows))
            for npc in count:
                mobs[npc] = ct[npc]

    L = ["-- FarmForever dungeons: generated by tools/build_dungeons.py, do not edit by hand.",
         "-- Source: brotalnia/database %s, the base of the VMaNGOS world database (GPL-2.0)." % os.path.basename(args.dump)[:-4],
         "-- items and mobs: as in Data.lua, for those it doesn't have. A mob's 12th value is the damage a second",
         "--   it deals before armor; a chance over 100 is for a stack or a sure drop of several.",
         "-- dungeons[i] = { instanceID, name, wing or \"\", level to get in, { npcID, how many, how many come together, ... } }",
         "local _, ns = ...", "ns.dungeonData = {", "  mobs = {"]
    for npc, t in sorted(mobs.items()):
        loot, v = drops(cl, int(t["loot_id"]))
        skin = drops(sl, int(t["skinning_loot_id"]))[0] if int(t["skinning_loot_id"]) else None
        swing = max(0.5, int(t["base_attack_time"]) / 1000)
        dps = (float(t["dmg_min"]) + float(t["dmg_max"])) / 2 / swing
        pair = lambda p: (str(p[0]), num(p[1]))
        L.append("[%d]={%s,%s,%s,%s,%d,%s,%s,%d,%s,%s,nil,%d}," % (
            npc, lstr(text(t["name"])), t["level_min"], t["level_max"], t["rank"], int(t["health_max"]),
            t["gold_min"], t["gold_max"], round(v), flat(loot, pair), flat(skin, pair) if skin else "nil", round(dps)))
    L += ["  },", "  items = {"]
    for i in sorted(used_items):
        t = items[i]
        L.append("[%d]={%s,%s,%s,%s}," % (i, lstr(text(t["name"])), t["quality"], t["sell_price"], t["bonding"]))
    L += ["  },", "  dungeons = {"]
    for m, name, wing, lvl, rows in out:
        L.append("{%d,%s,%s,%d,%s}," % (m, lstr(name), lstr(wing), lvl, flat(rows, lambda r: (str(r[0]), num(r[1]), num(r[2], 1)))))
    L += ["  },", "}", ""]
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(L))
    print("wrote %s: %d dungeons, %d mobs, %d items" % (args.out, len(out), len(mobs), len(used_items)))
    for m, name, wing, lvl, rows in out:
        lv = sorted(int(ct[r[0]]["level_max"]) for r in rows for _ in range(max(1, round(r[1]))))
        dps = sorted((float(ct[r[0]]["dmg_max"]) / (int(ct[r[0]]["base_attack_time"]) / 1000)) for r in rows)
        print("%4d %-24s %-10s enter %2d  mobs %4d  levels %d-%d (mid %d)  pull %.1f  dps mid %d" % (
            m, name, wing, lvl, sum(r[1] for r in rows), lv[0], lv[-1], lv[len(lv) // 2],
            sum(r[1] * r[2] for r in rows) / sum(r[1] for r in rows), dps[len(dps) // 2]))


if __name__ == "__main__":
    main()
