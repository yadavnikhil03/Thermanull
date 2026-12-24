#!/usr/bin/env python3
"""Derive overlays/atmc/*.json from the factory files in reference/.

Only the sustained-performance limits are removed. Camera, brightness, modem, Wi-Fi hotspot
and background-app rules keep their factory values. Use --check to verify without writing.
"""
import json
import pathlib
import sys

REPO = pathlib.Path(__file__).resolve().parent.parent
SRC = REPO / "reference" / "advance_thermal_mitigation"
DST = REPO / "overlays" / "atmc"


def drop_units(entry, units):
    kept = []
    for level in entry["level_configs"]:
        unit_configs = {k: v for k, v in level["unit_configs"].items() if k not in units}
        if unit_configs:
            kept.append({"level": level["level"], "unit_configs": unit_configs})
    entry["level_configs"] = kept


def relax(cfg):
    scenes = {s["scene"]: s for s in cfg["scenes_config"]}
    drop_units(scenes["default_scene"], {"cpu", "fps"})
    # Factory already ships an unthrottled "game_performance" scene. Use its rule for every
    # game, on top of the factory brightness steps.
    # Titles the vendor singles out in apps_config (Genshin Impact) keep their own rule.
    scenes["game"]["level_configs"] = (
        scenes["game_performance"]["level_configs"] + scenes["game"]["level_configs"])
    for app in cfg["apps_config"]:
        # Early CPU caps in social/video apps; the last-resort level 11 cap stays.
        app["level_configs"] = [
            level for level in app["level_configs"]
            if not (level["level"] < 11 and set(level["unit_configs"]) == {"cpu"})
        ]
    cfg["buffer_rate_config"] = []
    return cfg


def main():
    check = "--check" in sys.argv[1:]
    for name in ("atmc.json", "atmc_ind.json"):
        cfg = relax(json.loads((SRC / name).read_text(encoding="utf-8")))
        text = json.dumps(cfg, indent=2) + "\n"
        out = DST / name
        if check:
            if out.read_text(encoding="utf-8") != text:
                sys.exit(f"{out} is out of date; run tools/gen_atmc.py")
        else:
            out.write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
