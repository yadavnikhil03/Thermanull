"""Runs the real scripts against a fake phone in a temp directory. No root or device needed.

Linux only:  python3 -m unittest discover -s tests -v
"""
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "tools"))
import conf_codec  # noqa: E402

STUBS = {
    "getprop": 'cat "$R/props/$1" 2>/dev/null; true',
    "setprop": 'echo "$1" >> "$R/setprop_calls"',
    "stop": 'echo "stop $1" >> "$R/svc_calls"; printf stopped > "$R/props/init.svc.$1"',
    "start": 'echo "start $1" >> "$R/svc_calls"; s=running\n'
             # Fails the way a crashing daemon would, but only while our policy is mounted
             'if [ "$1" = thermal_core ] && [ -e "$R/reject" ] && [ -s "$R/proc/1/mountinfo" ]; then s=restarting; fi\n'
             'printf $s > "$R/props/init.svc.$1"',
    "nsenter": 'while [ "$1" != -- ]; do shift; done; shift; exec "$@"',
    # Bind mounts emulated by copying, with the original kept aside
    "mount": '[ -e "$R/mount_fails" ] && exit 1\n'
             'cp "$4" "$4.factory"; cp "$3" "$4"; echo "1 1 0:1 /adb/thermanull/x $4 rw" >> "$R/proc/1/mountinfo"',
    "umount": 'mv "$1.factory" "$1"; grep -vF " $1 " "$R/proc/1/mountinfo" > "$R/mi"; cat "$R/mi" > "$R/proc/1/mountinfo"; true',
    "chcon": "true",
    "sync": "true",
    "sleep": "true",
    "dumpsys": 'cat "$R/dumpsys" 2>/dev/null',
}

DUMPSYS = """Cached temperatures:
	Temperature{mValue=99.0, mType=0, mName=CPU, mStatus=0}
Current temperatures from HAL:
	Temperature{mValue=51.234, mType=0, mName=CPU, mStatus=0}
	Temperature{mValue=36.0, mType=2, mName=BATTERY, mStatus=0}
Current cooling devices from HAL:
"""


def sections(text):
    out = []
    for line in text.splitlines():
        if line.startswith("["):
            out.append((line.strip("[]"), {}))
        elif "=" in line and not line.startswith("#"):
            key, val = line.split("=", 1)
            out[-1][1][key] = val.strip()
    return out


def ints(value):
    return [int(x) for x in re.findall(r"\d+", value)]


@unittest.skipIf(os.name == "nt", "needs a POSIX system; use WSL on Windows")
class Phone(unittest.TestCase):
    def setUp(self):
        self.r = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.r)
        self.mod = self.r / "data/adb/modules/thermanull"
        self.mod.mkdir(parents=True)
        for item in ("bin", "overlays"):
            shutil.copytree(REPO / item, self.mod / item)
        for item in ("module.prop", "post-fs-data.sh", "service.sh", "action.sh", "uninstall.sh"):
            shutil.copy(REPO / item, self.mod / item)
        self.conf = self.r / "data/adb/thermanull"
        self.etc = self.r / "vendor/etc"
        shutil.copytree(REPO / "reference/thermal", self.etc / "thermal")
        shutil.copytree(REPO / "reference/advance_thermal_mitigation",
                        self.etc / "advance_thermal_mitigation")
        self.write("proc/1/mountinfo", "")
        self.write("dumpsys", DUMPSYS)
        for key, val in {
            "ro.product.device": "Galaga", "ro.hardware": "mt6878",
            "ro.build.version.sdk": "36", "sys.boot_completed": "1",
            "init.svc.thermal_core": "running", "init.svc.frs": "running",
            "init.svc.thermald": "stopped",
        }.items():
            self.write("props/" + key, val)
        self.zone = "sys/class/thermal/thermal_zone0/"
        self.write(self.zone + "type", "soc_max\n")
        self.write(self.zone + "mode", "enabled\n")
        self.write(self.zone + "temp", "45000\n")
        for i, kind in enumerate(("thermal-cpufreq-0", "mtk-charger-cooler", "mutt-pa", "backlight")):
            self.write(f"sys/class/thermal/cooling_device{i}/type", kind + "\n")
            self.write(f"sys/class/thermal/cooling_device{i}/cur_state", "3\n")
        self.pol = "sys/devices/system/cpu/cpufreq/policy0/"
        self.write(self.pol + "cpuinfo_max_freq", "2000000\n")
        self.write(self.pol + "scaling_max_freq", "1400000\n")
        self.write(self.pol + "sugov_ext/up_rate_limit_us", "777\n")
        self.write(self.pol + "sugov_ext/down_rate_limit_us", "888\n")
        for node in ("ttj", "max_ttj", "min_ttj", "target_tpcb"):
            self.write("sys/kernel/thermal/" + node, "factory\n")
        for name, body in STUBS.items():
            self.write("stubs/" + name, f'#!/bin/sh\nR="$THERMANULL_TEST_ROOT"\n{body}\n')
            (self.r / "stubs" / name).chmod(0o755)

    def write(self, rel, text):
        path = self.r / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def read(self, rel):
        return (self.r / rel).read_text().strip()

    def sh(self, script, *args, ok=True):
        env = dict(os.environ, THERMANULL_TEST_ROOT=str(self.r),
                   PATH=f"{self.r}/stubs:{os.environ['PATH']}")
        res = subprocess.run(["sh", str(self.mod / script), *args], env=env,
                             capture_output=True, text=True, timeout=60)
        if ok:
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertEqual(res.stderr, "")
        return res

    def ctl(self, *args, ok=True):
        return self.sh("bin/thermanull_ctl.sh", *args, ok=ok)

    def mounted(self, name="thermal.conf"):
        return conf_codec.decode((self.etc / "thermal" / name).read_text())

    def config(self):
        return json.loads(self.ctl("get_config").stdout)["config"]

    def status(self):
        return json.loads(self.ctl("status").stdout)

    def assert_factory(self):
        for sub in ("thermal", "advance_thermal_mitigation"):
            for ref in (REPO / "reference" / sub).iterdir():
                self.assertEqual((self.etc / sub / ref.name).read_bytes(), ref.read_bytes(), ref.name)

    # ------------------------------------------------------------ policy safety

    def test_every_setting_keeps_safety_invariants(self):
        for tpcb in range(53, 66):
            for tj in (85, 95, 102):
                self.ctl("set", f"TJ_MAX={tj}", f"TPCB_TARGET={tpcb}")
                conf = sections(self.mounted())
                skin = next(v for k, v in conf if k == "thermalhal-threshold")
                levels = ints(skin["threshold"])
                self.assertEqual(levels[-1], 63000, "shell shutdown must stay at factory")
                self.assertEqual(levels, sorted(set(levels)))
                ctrl = next(v for k, v in conf if k == "mtk-skin-control")
                self.assertEqual(int(ctrl["max_target_tj"]), tj * 1000)
                self.assertLessEqual(int(ctrl["min_target_tj"]), 60000)
                self.assertLess(int(ctrl["steady_target_tj"]), int(ctrl["max_target_tj"]))
                self.assertLess(int(ctrl["trip_tpcb"]), int(ctrl["target_tpcb"]))
                for table in (v for k, v in conf if k == "mtk-cpu-table-mapping"):
                    thr, freq = ints(table["threshold"]), ints(table["freq"])
                    self.assertEqual(thr, sorted(set(thr)))
                    self.assertEqual(freq, sorted(freq, reverse=True))
                    self.assertEqual(len(thr), len(freq))
                    self.assertEqual(len(thr), len(ints(table["hysteresis"])))
                    self.assertLessEqual(thr[-1], 60000)
                self.assertNotIn("LTF-disable-throttling", dict(conf))

    def test_factory_bounds(self):
        self.ctl("set", "TJ_MAX=85", "TPCB_TARGET=53")
        ours = dict(sections(self.mounted()))["thermalhal-threshold"]["threshold"]
        ref = conf_codec.decode((REPO / "reference/thermal/thermal.conf").read_text())
        self.assertEqual(ints(ours), ints(dict(sections(ref))["thermalhal-threshold"]["threshold"]))

    def test_charger_cooler_is_never_weaker_than_factory(self):
        for guard in ("always", "stock"):
            self.ctl("set", f"CHARGER_GUARD={guard}")
            for ref in (REPO / "reference/thermal").iterdir():
                factory = dict(sections(conf_codec.decode(ref.read_text())))["charger-cooler"]
                ours = dict(sections(self.mounted(ref.name)))["charger-cooler"]
                if factory["mode"] == "enabled" or guard == "always":
                    self.assertEqual(ours["mode"], "enabled", ref.name)
                for a, b in zip(ints(ours["threshold"]), ints(factory["threshold"])):
                    self.assertLessEqual(a, b, ref.name)
                self.assertEqual(ours["current"], factory["current"])

    def test_camera_rules_are_factory(self):
        for name in ("atmc.json", "atmc_ind.json"):
            old, new = (json.loads((REPO / d / name).read_text())
                        for d in ("reference/advance_thermal_mitigation", "overlays/atmc"))
            pick = lambda c: [s for s in c["scenes_config"] if "camera" in s["scene"]]  # noqa: E731
            self.assertEqual(pick(old), pick(new))
            self.assertTrue(pick(new))

    # ------------------------------------------------------------ controller

    def test_limits_are_clamped(self):
        self.ctl("set", "TJ_MAX=999", "TPCB_TARGET=010")
        cfg = self.config()
        self.assertEqual((cfg["tj_max"], cfg["tpcb_target"]), (102, 53))

    def test_bad_input_is_rejected(self):
        self.ctl("preset", "cooler")
        before = self.config()
        for args in (["preset", "turbo"], ["preset"], ["set"], ["set", "TJ_MAX=9-5"],
                     ["set", "TJ_MAX="], ["set", "NOPE=1"], ["set", "PRESET=max"], ["set", "x"]):
            res = self.ctl(*args, ok=False)
            self.assertNotEqual(res.returncode, 0, args)
            self.assertTrue(res.stderr, args)
        self.assertEqual(self.config(), before)

    def test_corrupt_config_loads_safely(self):
        self.write("data/adb/thermanull/config.prop", "PRESET=custom\nTJ_MAX=8-5\nTPCB_TARGET=$(id)\njunk\n")
        cfg = self.config()
        self.assertEqual((cfg["tj_max"], cfg["tpcb_target"]), (95, 60))

    def test_stock_restores_everything(self):
        self.ctl("preset", "max")
        self.assertEqual(self.read(self.pol + "sugov_ext/up_rate_limit_us"), "0")
        self.assertEqual(self.read("props/init.svc.frs"), "stopped")
        self.ctl("preset", "stock")
        self.assert_factory()
        self.assertEqual(self.read(self.pol + "sugov_ext/up_rate_limit_us"), "777")
        self.assertEqual(self.read(self.pol + "sugov_ext/down_rate_limit_us"), "888")
        self.assertEqual(self.read("props/init.svc.frs"), "running")
        self.assertEqual(self.read("props/init.svc.thermald"), "stopped", "was not running before")
        self.assertEqual(self.read("sys/kernel/thermal/target_tpcb"), "53000")
        self.assertEqual(self.status()["overlays_total"], 0)

    def test_stock_boot_touches_nothing(self):
        self.write("data/adb/thermanull/config.prop", "PRESET=stock\n")
        self.sh("post-fs-data.sh")
        self.sh("bin/thermanull_ctl.sh", "boot")
        self.assert_factory()
        self.assertFalse((self.r / "svc_calls").exists())
        self.assertEqual(self.read("sys/kernel/thermal/ttj"), "factory")
        self.assertEqual(self.read(self.pol + "scaling_max_freq"), "1400000")

    def test_only_cpu_caps_are_cleared_and_only_when_cool(self):
        self.write(self.zone + "temp", "82000\n")
        self.ctl("preset", "max")
        self.assertEqual(self.read("sys/class/thermal/cooling_device0/cur_state"), "3")
        self.assertEqual(self.read(self.pol + "scaling_max_freq"), "1400000")
        self.write(self.zone + "temp", "45000\n")
        self.ctl("preset", "balanced")
        self.assertEqual(self.read("sys/class/thermal/cooling_device0/cur_state"), "0")
        self.assertEqual(self.read(self.pol + "scaling_max_freq"), "2000000")
        for i in (1, 2, 3):
            self.assertEqual(self.read(f"sys/class/thermal/cooling_device{i}/cur_state"), "3")

    def test_rejected_policy_rolls_back(self):
        self.write("reject", "")
        res = self.ctl("preset", "max", ok=False)
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("returned to factory", res.stderr)
        self.assert_factory()
        self.assertEqual(self.config()["preset"], "stock")
        self.assertEqual(self.read("props/init.svc.thermal_core"), "running")

    def test_broken_awk_never_mounts_a_policy(self):
        self.write("stubs/awk", "#!/bin/sh\nexit 1\n")
        (self.r / "stubs/awk").chmod(0o755)
        self.assertNotEqual(self.ctl("preset", "max", ok=False).returncode, 0)
        self.assert_factory()

    def test_failed_mount_keeps_factory_file(self):
        self.write("mount_fails", "")
        self.ctl("preset", "balanced")
        self.assert_factory()
        self.assertEqual(self.status()["overlays_active"], 0)

    def test_unsupported_firmware_is_refused(self):
        self.write("props/ro.build.version.sdk", "37")
        self.assertNotEqual(self.ctl("preset", "max", ok=False).returncode, 0)
        self.assertNotEqual(self.ctl("boot", ok=False).returncode, 0)
        self.assert_factory()

    def test_stale_lock_is_recovered(self):
        self.write("dev/.thermanull/lock/pid", "999999")
        self.ctl("preset", "cooler")
        self.assertFalse((self.r / "dev/.thermanull/lock").exists())

    def test_log_mode_does_not_change_preset_or_restart(self):
        self.ctl("preset", "cooler")
        (self.r / "svc_calls").unlink()
        self.ctl("set", "LOG_MODE=diagnostic")
        self.assertEqual(self.config()["preset"], "cooler")
        self.assertFalse((self.r / "svc_calls").exists())

    def test_status(self):
        self.ctl("preset", "balanced")
        st = self.status()
        self.assertEqual((st["overlays_active"], st["overlays_total"]), (17, 17))
        self.assertEqual(st["temps"], {"cpu": "51.2", "gpu": "", "skin": "", "battery": "36.0"})
        self.assertTrue(st["safeguards"]["ok"])
        self.write("props/init.svc.thermal_core", "stopped")
        self.assertFalse(self.status()["safeguards"]["ok"])

    def test_action_summary(self):
        self.ctl("preset", "balanced")
        out = self.sh("action.sh").stdout
        self.assertIn("balanced (95C SoC / 60C PCB)", out)
        self.assertIn("17/17 active", out)
        self.assertIn("CPU 51.2C | GPU --C | BAT 36.0C", out)

    # ------------------------------------------------------------ boot and uninstall

    def reboot(self):
        shutil.rmtree(self.r / "dev", ignore_errors=True)
        for sub in ("thermal", "advance_thermal_mitigation"):
            shutil.copytree(REPO / "reference" / sub, self.etc / sub, dirs_exist_ok=True)
        self.write("proc/1/mountinfo", "")

    def test_saved_profile_is_mounted_early_without_services(self):
        self.ctl("preset", "max")
        self.reboot()
        (self.r / "svc_calls").unlink()
        self.sh("post-fs-data.sh")
        self.assertIn("target_tpcb= 64000", self.mounted())
        self.assertFalse((self.r / "svc_calls").exists())
        self.assertFalse((self.r / "setprop_calls").exists())
        self.ctl("boot")
        self.assertFalse((self.conf / "boot_pending").exists())

    def test_boot_loop_guard(self):
        self.ctl("preset", "max")
        for _ in range(2):
            self.reboot()
            self.sh("post-fs-data.sh")
            self.assertFalse((self.mod / "disable").exists())
        self.reboot()
        self.sh("post-fs-data.sh")
        self.assertTrue((self.mod / "disable").exists())
        self.assert_factory()

    def test_overlays_from_another_version_are_ignored(self):
        self.ctl("preset", "max")
        self.reboot()
        (self.conf / "active/.version").write_text("10000\n")
        self.sh("post-fs-data.sh")
        self.assert_factory()

    def test_uninstall(self):
        self.ctl("preset", "max")
        (self.r / "svc_calls").unlink()
        ours = (self.etc / "thermal/thermal.conf").read_text()
        self.write("data/vendor/.tp/ours.conf", ours)
        self.write("data/vendor/thermal/plain.conf", conf_codec.decode(ours))
        self.write("data/vendor/thermal/vendor.conf", (REPO / "reference/thermal/thermal.conf").read_text())
        self.sh("uninstall.sh")
        self.assert_factory()
        self.assertFalse(self.conf.exists())
        self.assertFalse((self.r / "data/vendor/.tp/ours.conf").exists())
        self.assertFalse((self.r / "data/vendor/thermal/plain.conf").exists())
        self.assertTrue((self.r / "data/vendor/thermal/vendor.conf").exists())
        self.assertFalse((self.r / "svc_calls").exists())


if __name__ == "__main__":
    unittest.main()
