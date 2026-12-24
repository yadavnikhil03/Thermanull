# Thermanull: thermal control for the CMF Phone 2 Pro

[![CI](https://github.com/yadavnikhil03/Thermanull/actions/workflows/ci.yml/badge.svg)](https://github.com/yadavnikhil03/Thermanull/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/yadavnikhil03/Thermanull)](https://github.com/yadavnikhil03/Thermanull/releases/latest)
[![License](https://img.shields.io/github/license/yadavnikhil03/Thermanull)](LICENSE)

Root module that relaxes early thermal throttling on the **Nothing CMF Phone 2 Pro** (`Galaga`, Dimensity 7300 Pro
`mt6878`, Android 15 and 16 / SDK 35 and 36 only), within fixed limits.

Factory policies start cutting CPU clocks at 37–45 °C shell temperature. Thermanull moves that to about 50 °C and
raises the SoC and board targets, while keeping the factory 63 °C shell shutdown and charging thresholds.

> [!WARNING]
> Your phone will run hotter than factory, and heat ages the battery faster. Avoid Max while charging. You use this
> at your own risk; see [Limits and safety](docs/SAFETY.md) for exact values.

## Screenshots

<p>
  <img src="docs/screenshots/main-dark.png" width="24%" alt="Main screen, dark theme">
  <img src="docs/screenshots/main-light.png" width="24%" alt="Main screen, light theme">
  <img src="docs/screenshots/more.png" width="24%" alt="Core offload and scheduler options">
  <img src="docs/screenshots/logs.png" width="24%" alt="Log viewer">
</p>

<sub>v1.1.0 WebUI rendered in a desktop browser with sample readings.</sub>

## Profiles

| Profile | SoC / board target | Use |
|---|---|---|
| Cooler | 88 / 57 °C | Daily use |
| **Balanced** (default) | 95 / 60 °C | Recommended |
| Max | 100 / 64 °C | Short gaming sessions |
| Stock | 85 / 53 °C | The phone's own policies, untouched |

Custom targets are limited to 85–102 °C (SoC) and 53–65 °C (board).

## Install

1. Download the ZIP from [Releases](../../releases/latest).
2. Flash it in KernelSU, KernelSU Next, APatch or Magisk 20.4+, then reboot.
3. Open the WebUI from the module card. On Magisk, use KsuWebUI or WebUI X.

No metamodule is needed. Installation stops on any other device or Android version.

## Updates

New versions come straight from this repository. Your root manager checks
[`update.json`](update.json) and shows an **Update** button on the module card. Your settings are kept.

## If something goes wrong

- **Too hot:** select **Stock**. It applies immediately.
- **Boot loop:** the module disables itself after two unfinished boots. You can also use your root manager's safe mode.
- **Remove it:** uninstall in the root manager and reboot.

From a root shell:

```bash
su -c 'sh /data/adb/modules/thermanull/bin/thermanull_ctl.sh preset stock'
```

## FAQ

**My CMF Phone 2 Pro overheats. Will this cool it down?** No. It trades heat for speed. For less heat, remove the
case, lower game graphics and avoid playing while charging.

**When does the phone throttle from the factory?** Its default policy starts lowering CPU clocks at about 39–41 °C
shell temperature. See [Limits and safety](docs/SAFETY.md) for how that compares.

**How do I root the phone first?** Follow the
[CMF Phone 2 Pro guide](https://github.com/yadavnikhil03/CMF-Phone-2-Pro-Guide).

**Does it work on the CMF Phone 1 or other phones?** No, installation stops on any other device.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for the layout, tests and release steps.

## License

[GPL-3.0](LICENSE), Copyright (C) 2026 [yadavnikhil03](https://github.com/yadavnikhil03)
