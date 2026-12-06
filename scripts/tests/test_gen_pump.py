#!/usr/bin/env python3
"""Regression tests for scripts/gen_pump_data.py (gas pump layer rules).

Pure stdlib; the .tiles / lotheader / lotpack files are built with struct.
    python scripts/tests/test_gen_pump.py
"""
import struct
import sys
import tempfile
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(SCRIPTS_DIR))

import gen_pump_data as g  # noqa: E402


def _tiles(sheets):
    """sheets = [(name, [props dict per tile])] -> .tiles bytes."""
    out = b"tdef" + struct.pack("<ii", 1, len(sheets))
    for name, tiles in sheets:
        out += f"{name}\n{name}.png\n".encode() + struct.pack("<4i", 8, 16, 0, len(tiles))
        for props in tiles:
            out += struct.pack("<i", len(props))
            for k, v in props.items():
                out += f"{k}\n{v}\n".encode()
    return out


def _lotheader(names, min_level=0, max_level=0):
    out = b"LOTH" + struct.pack("<ii", 1, len(names)) + "".join(n + "\n" for n in names).encode()
    return out + struct.pack("<4i", 8, 8, min_level, max_level) + b"\0" * 16  # rooms etc. are not read


def _lotpack(levels, squares):
    """squares = {(chx, chy, z, x, y): [room id, tile index, ...]}; every other square empty (RLE runs).

    A one-item list writes only the count 1: such a square carries no room id or tiles (IsoLot.java:160-177)."""
    body, offsets = b"", []
    base = 12 + 8 * 1024
    for chx in range(32):
        for chy in range(32):
            offsets.append(base + len(body))
            run = 0
            for z in range(levels[0], levels[1] + 1):
                for x in range(8):
                    for y in range(8):
                        entry = squares.get((chx, chy, z, x, y))
                        if entry is None:
                            run += 1
                            continue
                        if run:
                            body += struct.pack("<ii", -1, run)
                            run = 0
                        body += struct.pack("<i", len(entry))
                        if len(entry) > 1:
                            body += struct.pack(f"<i{len(entry) - 1}I", entry[0], *entry[1:])
            if run:
                body += struct.pack("<ii", -1, run)
    return b"LOTP" + struct.pack("<ii", 1, 0) + struct.pack("<1024q", *offsets) + body


def test_fuel_tiles_picks_only_tiles_with_fuel_amount():
    with tempfile.TemporaryDirectory() as tmp:
        p = Path(tmp, "a.tiles")
        p.write_bytes(_tiles([("a", [{"Foo": "1"}, {"fuelAmount": "20000"}]), ("b", [{}, {"FuelAmount": "5"}])]))
        assert g.fuel_tiles(p) == {"a_1"}
        bad = Path(tmp, "bad.tiles")
        bad.write_bytes(b"xdef" + p.read_bytes()[4:])
        try:
            g.fuel_tiles(bad)
        except SystemExit:
            pass
        else:
            raise AssertionError("a file without the tdef magic must be rejected")


def test_pump_squares_decodes_rle_offsets_and_room_id():
    with tempfile.TemporaryDirectory() as tmp:
        names = ["floor_0", "pump_0"]
        Path(tmp, "3_5.lotheader").write_bytes(_lotheader(names, -1, 1))
        # room id 1 equals the pump index: reading it as a tile would add a false hit on the next square
        squares = {(3, 5, 0, 2, 7): [1, 0, 1], (3, 5, 0, 2, 6): [1, 0], (4, 5, 1, 0, 0): [0, 0]}
        Path(tmp, "world_3_5.lotpack").write_bytes(_lotpack((-1, 1), squares))
        found, stats = g.pump_squares(tmp, {"pump_0"})
        assert found == {(3 * 256 + 3 * 8 + 2, 5 * 256 + 5 * 8 + 7)}, found
        assert stats == {"cells": 1, "squares": 1, "upper": 0}


def test_count_one_square_has_no_payload_and_upper_floors_count():
    with tempfile.TemporaryDirectory() as tmp:
        Path(tmp, "0_0.lotheader").write_bytes(_lotheader(["floor_0", "pump_0"], 0, 1))
        # reading a room id after a count of 1 would shift every later square of the chunk
        squares = {(0, 0, 0, 0, 0): [7], (0, 0, 0, 0, 1): [1, 1], (0, 0, 1, 0, 0): [0, 1]}
        Path(tmp, "world_0_0.lotpack").write_bytes(_lotpack((0, 1), squares))
        found, stats = g.pump_squares(tmp, {"pump_0"})
        assert found == {(0, 0), (0, 1)}, found
        assert stats == {"cells": 1, "squares": 2, "upper": 1}, stats


def test_cell_without_pump_tiles_is_not_opened():
    with tempfile.TemporaryDirectory() as tmp:
        Path(tmp, "0_0.lotheader").write_bytes(_lotheader(["floor_0"]))  # no lotpack on purpose
        assert g.pump_squares(tmp, {"pump_0"}) == (set(), {"cells": 0, "squares": 0, "upper": 0})


def test_group_units_joins_only_edge_neighbours():
    assert g.group_units({(0, 0), (0, 1), (1, 2)}) == [(0, 0, 1, 2), (1, 2, 1, 1)]


def test_group_sites_gap_20_joins_21_splits():
    joined = g.group_sites([(0, 0, 1, 2), (21, 0, 1, 2)])  # 20 empty tiles between them
    assert joined == [{"rects": [(0, 0, 1, 2), (21, 0, 1, 2)], "box": (0, 0, 21, 1)}], joined
    split = g.group_sites([(22, 0, 1, 2), (0, 0, 1, 2)])
    assert [s["box"] for s in split] == [(0, 0, 0, 1), (22, 0, 22, 1)], split


def test_mod_tiledefs_only_declared_files_newest_version_first():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "42").mkdir()
        (root / "42" / "mod.info").write_text("name=X\ntiledef=Foo 900\n", encoding="utf-8")
        for folder in ("common", "42", "42.13"):
            (root / folder / "media").mkdir(parents=True, exist_ok=True)
            (root / folder / "media" / "Foo.tiles").write_bytes(b"")
        (root / "common" / "media" / "Bar.tiles").write_bytes(b"")
        assert g.mod_tiledefs(root) == [root / "42.13" / "media" / "Foo.tiles"]
        digit_root = Path(tmp, "99Map")  # a mod folder whose name starts with digits is not a version folder
        (digit_root / "42" / "media").mkdir(parents=True)
        (digit_root / "media").mkdir()
        (digit_root / "42" / "mod.info").write_text("tiledef=Foo 900\n", encoding="utf-8")
        for folder in (digit_root, digit_root / "42"):
            (folder / "media" / "Foo.tiles").write_bytes(b"")
        assert g.mod_tiledefs(digit_root) == [digit_root / "42" / "media" / "Foo.tiles"]


def test_bake_reads_extra_tiledefs_and_renders_entry():
    with tempfile.TemporaryDirectory() as tmp:
        media, maps = Path(tmp, "media"), Path(tmp, "maps")
        (media / "tile_definitions").mkdir(parents=True)
        maps.mkdir()
        (media / "tile_definitions" / "v.tiles").write_bytes(_tiles([("v", [{"fuelAmount": "20000"}])]))
        extra = Path(tmp, "Mod.tiles")
        extra.write_bytes(_tiles([("m", [{}, {"fuelAmount": "100"}])]))
        Path(maps, "0_0.lotheader").write_bytes(_lotheader(["ground_0", "m_1", "v_0"]))
        squares = {(1, 1, 0, 0, 0): [0, 0, 1], (1, 1, 0, 0, 1): [0, 1], (1, 1, 0, 3, 0): [0, 2]}
        Path(maps, "world_0_0.lotpack").write_bytes(_lotpack((0, 0), squares))
        entries, stats = g.bake(maps, [extra], pz_media=media)
        assert stats == {"cells": 1, "squares": 3, "upper": 0, "tiles": 2, "pumps": 2, "sites": 1}, stats
        assert g.render_entry(entries[0]) == (
            "{ n = 2, r = { { x = 8, y = 8, w = 1, h = 2 }, { x = 11, y = 8, w = 1, h = 1 } }, "
            "b = { x = 8, y = 8, w = 4, h = 2 } }")
        only_vanilla, _ = g.bake(maps, pz_media=media)
        assert [len(e["rects"]) for e in only_vanilla] == [1]
        empty = Path(tmp, "empty")
        empty.mkdir()
        assert g.bake(empty, pz_media=media) == ([], {"cells": 0, "squares": 0, "upper": 0, "tiles": 1,
                                                       "pumps": 0, "sites": 0})


def test_drop_samples_only_listed_box_and_stops_when_it_is_gone():
    sites = [{"rects": [(0, 0, 1, 2)], "box": (0, 0, 0, 1)},
             {"rects": [(50, 0, 1, 1), (52, 0, 1, 1)], "box": (50, 0, 52, 0)}]
    stats = {"pumps": 3, "sites": 2}
    kept = g.drop_samples(sites, stats, samples={(50, 0, 52, 0)})
    assert [s["box"] for s in kept] == [(0, 0, 0, 1)], kept
    assert stats == {"pumps": 1, "sites": 1, "skipped_sites": 1, "skipped_pumps": 2}, stats
    try:
        g.drop_samples(kept, {"pumps": 1, "sites": 1}, samples={(50, 0, 52, 0)})
    except SystemExit:
        pass
    else:
        raise AssertionError("a listed sample box that is gone must stop the bake")


if __name__ == "__main__":
    _names = sorted(name for name in globals()
                    if name.startswith("test_") and callable(globals()[name]))
    for _name in _names:
        globals()[_name]()
    print("test_gen_pump: OK")
