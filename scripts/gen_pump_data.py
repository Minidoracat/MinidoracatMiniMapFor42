#!/usr/bin/env python3
"""Bake the gas pump layer into MinidoracatMiniMapPumpData.lua.

Source: lot tiles whose tile definition carries the `fuelAmount` property. The
engine gives such an object fuel and the refuel menu (PZ 42.22.2
IsoObject.java:2538-2560); in vanilla that is exactly 8 sprites,
location_shop_fossoil_01_12..15 and location_shop_gas2go_01_12..15
(newtiledefinitions.tiles, fuelAmount = 20000). Rules:

1. squares -- every map square holding one of those tiles, any level
              (de-duplicated by x, y; vanilla has all of them at z = 0).
2. pumps   -- 4-neighbour connected squares are one pump (one pump sprite
              covers 2 squares).
3. sites   -- pumps 20 tiles or less apart are one site; one icon per site
              at the centre of its box (vanilla: 290 squares, 149 pumps,
              46 sites; any gap from 19 to 30 gives the same 46).
4. samples -- vanilla only: the sites in VANILLA_SAMPLES are a tile sample
              area, not a station, and are dropped (vanilla ends at 141
              pumps, 45 sites). bake() does not drop them, so map mods keep
              all their sites.

Map mods only add tiles through their own tiledefs (mod.info `tiledef=`), so
bake() takes those as extra_tiledefs (mod_tiledefs finds them). The map pack
bakes its maps with bake() too (MinidoracatMiniMapModMapsFor42
scripts/gen_map_resources.py).

The lot formats are read here directly (only the tile name table and the
square tile lists); layout as in MinidoracatMapRendering
src/formats/lotheader.rs:1-10 and lotpack.rs:1-12. Pump tiles are not touched
by the engine's Fix2x rename (MapRendering src/fix2x.rs:176-180), so names are
used as stored. A cell whose lotheader names no pump tile is not opened.

Usage:
    python scripts/gen_pump_data.py [--vanilla-maps DIR] [--pz-media DIR] [--out PATH]
"""
import argparse
import re
import struct
from pathlib import Path

from gen_parking_data import DEFAULT_VANILLA_MAPS, PZ_PATH, SHARED_LUA_DIR, _box, _cluster

DEFAULT_OUT = SHARED_LUA_DIR / "MinidoracatMiniMapPumpData.lua"
PZ_MEDIA = PZ_PATH / "media"
SITE_GAP = 20
FUEL_KEY = "fuelAmount"
CHUNKS, CHUNK = 32, 8
_LOTHEADER = re.compile(r"^(-?\d+)_(-?\d+)\.lotheader$")
_TILEDEF = re.compile(r"^\s*tiledef\s*=\s*(\S+)", re.IGNORECASE | re.MULTILINE)
# Vanilla tile sample area, by site box (x1, y1, x2, y2): north edge across the river at (15027, 514), the
# 8 pump sprites one square each on grass, none touching, no building within 600 squares (world_58_2.lotpack).
# The user ruled on 2026-12-06 not to mark it.
VANILLA_SAMPLES = frozenset({(15027, 514, 15033, 517)})


class _Reader:
    def __init__(self, data, path):
        self.data, self.pos, self.path = data, 0, path

    def i32(self):
        v = struct.unpack_from("<i", self.data, self.pos)[0]
        self.pos += 4
        return v

    def line(self):
        end = self.data.index(b"\n", self.pos)
        s = self.data[self.pos:end].decode("latin-1").strip()
        self.pos = end + 1
        return s


def fuel_tiles(tiles_path):
    """Tile names `<sheet>_<index>` whose properties include fuelAmount in one .tiles file."""
    r = _Reader(Path(tiles_path).read_bytes(), tiles_path)
    if r.data[:4] != b"tdef":
        raise SystemExit(f"{tiles_path}: not a tile definition file (magic {r.data[:4]!r})")
    r.pos = 4
    version, sheets = r.i32(), r.i32()
    if version != 1:
        raise SystemExit(f"{tiles_path}: unsupported tile definition version {version}")
    out = set()
    for _ in range(sheets):
        name = r.line()
        r.line()  # image
        _w, _h, _sheet_id, count = r.i32(), r.i32(), r.i32(), r.i32()
        for i in range(count):
            for _ in range(r.i32()):
                if r.line() == FUEL_KEY:
                    out.add(f"{name}_{i}")
                r.line()  # value
    if r.pos != len(r.data):
        raise SystemExit(f"{tiles_path}: {len(r.data) - r.pos} trailing bytes")
    return out


def vanilla_tiledefs(pz_media=PZ_MEDIA):
    """The game's tile definitions (IsoWorld loads media/tile_definitions/*.tiles, .patch.tiles add properties)."""
    return sorted(Path(pz_media, "tile_definitions").glob("*.tiles"))


def mod_tiledefs(mod_root):
    """The .tiles files a mod declares in mod.info (`tiledef=<name> <number>` -> media/<name>.tiles).

    Undeclared .tiles files are not loaded by the engine, so they are skipped. Per name the newest
    version folder wins, then common/, then the mod root."""
    mod_root = Path(mod_root)
    names = set()
    for info in mod_root.rglob("mod.info"):
        names.update(n.lower() for n in _TILEDEF.findall(info.read_text(encoding="utf-8", errors="replace")))
    if not names:
        return []

    def rank(path):
        folder = path.parent.parent.name  # the folder holding media/: a version folder, common, or the mod itself
        if re.fullmatch(r"\d+(?:\.\d+)*", folder):  # 42, 42.13; not a mod root named like 99Map
            version = [int(p) for p in folder.split(".")][:3]
            return (0, tuple(-v for v in version + [0] * (3 - len(version))), str(path))
        return (1 if folder.lower() == "common" else 2, (), str(path))

    found = {}
    for path in sorted(mod_root.rglob("*.tiles"), key=rank):
        stem = path.name[:-len(".tiles")].lower()
        if path.parent.name.lower() == "media" and stem in names and stem not in found:
            found[stem] = path
    return [found[n] for n in sorted(found)]


def _lotheader_tiles(path):
    r = _Reader(Path(path).read_bytes(), path)
    if r.data[:4] != b"LOTH":
        raise SystemExit(f"{path}: not a B42 lotheader (magic {r.data[:4]!r})")
    r.pos = 4
    version, count = r.i32(), r.i32()
    if version != 1:
        raise SystemExit(f"{path}: unsupported lotheader version {version}")
    names = [r.line() for _ in range(count)]
    width, height, min_level, max_level = r.i32(), r.i32(), r.i32(), r.i32()
    if width != CHUNK or height != CHUNK:
        raise SystemExit(f"{path}: chunk size {width}x{height}, expected {CHUNK}")
    return names, min_level, max_level


def _lotpack_hits(path, cx, cy, levels, want):
    """(x, y, z) of every square holding a tile index in `want`."""
    data = Path(path).read_bytes()
    if data[:4] != b"LOTP" or struct.unpack_from("<i", data, 4)[0] != 1:
        raise SystemExit(f"{path}: not a version 1 lotpack")
    offsets = struct.unpack_from(f"<{CHUNKS * CHUNKS}q", data, 12)
    min_level, max_level = levels
    hits = []
    for chx in range(CHUNKS):
        for chy in range(CHUNKS):
            pos, skip = offsets[chx * CHUNKS + chy], 0
            for z in range(min_level, max_level + 1):
                for x in range(CHUNK):
                    for y in range(CHUNK):
                        if skip > 0:
                            skip -= 1
                            continue
                        count = struct.unpack_from("<i", data, pos)[0]
                        pos += 4
                        if count == -1:
                            skip = struct.unpack_from("<i", data, pos)[0] - 1  # the run includes this square
                            pos += 4
                        elif count > 1:
                            tiles = struct.unpack_from(f"<{count - 1}I", data, pos + 4)  # skip the room id
                            pos += 4 * count
                            if any(t in want for t in tiles):
                                hits.append((cx * 256 + chx * CHUNK + x, cy * 256 + chy * CHUNK + y, z))
    return hits


def pump_squares(map_dir, fuel):
    """Squares of one map directory holding a fuel tile: (set of (x, y), stats)."""
    squares, upper, cells = set(), set(), 0
    for header in sorted(Path(map_dir).glob("*.lotheader")):
        m = _LOTHEADER.match(header.name)
        if not m:
            continue
        names, min_level, max_level = _lotheader_tiles(header)
        want = {i for i, n in enumerate(names) if n in fuel}
        if not want:
            continue
        cx, cy = int(m.group(1)), int(m.group(2))
        pack = header.with_name(f"world_{cx}_{cy}.lotpack")
        if not pack.is_file():
            raise SystemExit(f"{header}: names pump tiles but {pack.name} is missing")
        hits = _lotpack_hits(pack, cx, cy, (min_level, max_level), want)
        if hits:
            cells += 1
        for x, y, z in hits:
            squares.add((x, y))
            if z != 0:
                upper.add((x, y))
    return squares, {"cells": cells, "squares": len(squares), "upper": len(upper)}


def group_units(squares):
    """4-neighbour connected squares -> one pump each: sorted [(x, y, w, h)] bounding rects."""
    left, units = set(squares), []
    while left:
        stack = [left.pop()]
        group = list(stack)
        while stack:
            x, y = stack.pop()
            for n in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                if n in left:
                    left.remove(n)
                    stack.append(n)
                    group.append(n)
        xs, ys = [p[0] for p in group], [p[1] for p in group]
        units.append((min(xs), min(ys), max(xs) - min(xs) + 1, max(ys) - min(ys) + 1))
    return sorted(units)


def group_sites(units):
    """Pumps SITE_GAP tiles or less apart -> sites: [{rects, box}] sorted by box; box = (x1, y1, x2, y2)."""
    boxes = [(x, y, x + w - 1, y + h - 1) for x, y, w, h in units]
    sites = [{"rects": sorted(rects), "box": _box(rects)} for rects in _cluster(units, boxes, SITE_GAP)]
    return sorted(sites, key=lambda s: (s["box"], s["rects"]))


def bake(map_dir, extra_tiledefs=(), pz_media=PZ_MEDIA):
    """Pump sites of one map directory: (entries, stats). Fuel tiles = vanilla tiledefs + extra_tiledefs."""
    fuel = set()
    for path in [*vanilla_tiledefs(pz_media), *extra_tiledefs]:
        fuel |= fuel_tiles(path)
    squares, stats = pump_squares(map_dir, fuel)
    units = group_units(squares)
    sites = group_sites(units)
    stats.update(tiles=len(fuel), pumps=len(units), sites=len(sites))
    return sites, stats


def drop_samples(sites, stats, samples=VANILLA_SAMPLES):
    """Drop the sites whose box is in `samples`; a listed box that is gone means the map changed, so stop."""
    boxes = {s["box"] for s in sites}
    missing = sorted(samples - boxes)
    if missing:
        raise SystemExit(f"sample sites not found, the map changed; re-check them by hand: {missing}")
    kept = [s for s in sites if s["box"] not in samples]
    pumps = sum(len(s["rects"]) for s in sites if s["box"] in samples)
    stats.update(pumps=stats["pumps"] - pumps, sites=len(kept),
                 skipped_sites=len(sites) - len(kept), skipped_pumps=pumps)
    return kept


def render_entry(site):
    """One site as a Lua table constructor (contract in render_lua). The map pack uses it too."""
    rects = ", ".join(f"{{ x = {x}, y = {y}, w = {w}, h = {h} }}" for x, y, w, h in site["rects"])
    x1, y1, x2, y2 = site["box"]
    return (f"{{ n = {len(site['rects'])}, r = {{ {rects} }}, "
            f"b = {{ x = {x1}, y = {y1}, w = {x2 - x1 + 1}, h = {y2 - y1 + 1} }} }}")


def render_lua(entries, stats, gen_command):
    skipped = (f"，扣掉圖塊樣本區 {stats['skipped_sites']} 處 {stats['skipped_pumps']} 台"
               if stats.get("skipped_sites") else "")
    lines = [
        "-- MinidoracatMiniMapPumpData.lua",
        "-- 由 scripts/gen_pump_data.py 產生，請勿手動編輯。重新產生：",
        f"--   {gen_command}",
        "--",
        f"-- 來源：原版 tiledef 帶 fuelAmount 的 {stats['tiles']} 種圖塊；{stats['cells']} 個 cell 共 "
        f"{stats['squares']} 格 → 相連的格算一台、20 格內算一處{skipped}：{stats['pumps']} 台、{stats['sites']} 處。",
        "-- 判定規則見產生器檔頭。",
        "-- 消費契約（MinidoracatMiniMapResources.lua pumpEntries、MinidoracatMiniMapPumps.lua）：",
        "-- 陣列，每項一處 { n=<台數>, r={ {x,y,w,h},.. }, b={x,y,w,h} }（世界 square 座標）；",
        "-- r＝每一台的外接矩形（n 筆），b＝整處外框（含全部 r），圖標與搜尋落點在 b 的中心。",
        "-- 迭代一律用 n 與 count（Kahlua # 不可信）。地圖優先序沿用 MinidoracatMiniMapPOIData 的 cells300。",
        "",
        "MinidoracatMiniMapPumpData = {",
    ]
    lines += [f"    {render_entry(s)}," for s in entries]
    lines += ["}", "", f"MinidoracatMiniMapPumpData.count = {len(entries)}", ""]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--vanilla-maps", type=Path, default=DEFAULT_VANILLA_MAPS,
                        help="vanilla map directory (lotheaders, lotpacks)")
    parser.add_argument("--pz-media", type=Path, default=PZ_MEDIA, help="game media directory (tile_definitions/)")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="output .lua path")
    args = parser.parse_args()
    if not any(args.vanilla_maps.glob("*.lotheader")):
        parser.error(f"no lotheaders in {args.vanilla_maps}; set PZ_PATH or pass --vanilla-maps")
    if not vanilla_tiledefs(args.pz_media):
        parser.error(f"no tile definitions in {args.pz_media / 'tile_definitions'}; pass --pz-media")

    entries, stats = bake(args.vanilla_maps, pz_media=args.pz_media)
    entries = drop_samples(entries, stats)
    text = render_lua(entries, stats, "python scripts/gen_pump_data.py")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print(f"fuel tiles:  {stats['tiles']}")
    print(f"cells:       {stats['cells']}")
    print(f"squares:     {stats['squares']}  (above ground: {stats['upper']})")
    print(f"pumps:       {stats['pumps']}")
    print(f"sites:       {stats['sites']}  (sample sites dropped: {stats['skipped_sites']}, "
          f"{stats['skipped_pumps']} pumps)")
    print(f"output:      {args.out}")


if __name__ == "__main__":
    main()
