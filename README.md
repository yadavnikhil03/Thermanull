# Thermanull

Thermal control module for the **Nothing CMF Phone 2 Pro** (`Galaga` / Dimensity 7300 Pro `mt6878`, Android 15–16).

## What it does
Stock thermal configs start throttling around `37–48 °C` skin temp and cap game frame rates early via `frs` and `ATMC`. Thermanull relaxes those limits while keeping bounded SoC (`85–102 °C`) and motherboard (`53–65 °C`) ceilings in place.

Hardware protections remain active regardless of profile:
- `119 °C` LVTS / `soc_max` critical thermal shutdown
- Battery JEITA temperature limits (`50–60 °C`) and `charger-cooler` current scaling
- `usb_board` Type-C thermal cutoff & 5G PA limits
- Camera overheat shutdown (`ATMC`)

## WebUI Controls
Open **WebUI** from the module card in **KernelSU**, **APatch**, or **KsuWebUI / WebUI-X** (Magisk):
- **Profiles:** `Cooler` (`88/57 °C`), `Balanced` (`95/60 °C`, default), `Performance` (`100/64 °C`), `Stock` (`85/53 °C`)
- **Limits:** `CPU & GPU Limit` (`85–102 °C`) and `Motherboard Limit` (`53–65 °C`)
- **Features:** Big-core thermal offload threshold, `sugov_ext` scheduler responsiveness, `frs` FPS unlock, charging heat protection, and `ATMC` app limit toggle

## Compatibility
- **KernelSU / KernelSU Next:** Works with or without a metamodule (`post-fs-data.sh` handles early PID-1 bind-mounts automatically when no overlay metamodule is installed).
- **APatch:** Supported (`customize.sh` + early bind-mount + WebUI).
- **Magisk v20.4+:** Supported (`Action` button status + WebUI via KsuWebUI/WebUI-X).
- **OTA Updates:** Built-in `updateJson` support for in-app updates across Magisk, KernelSU, and APatch.

## Installation & Uninstall
1. Download `thermanull-vX.Y.Z.zip` from [Releases](../../releases/latest).
2. Flash in KernelSU, APatch, or Magisk Manager and reboot.
3. To uninstall, remove the module in your root manager and reboot (`uninstall.sh` unmounts overlays and clears cached configs).

## Building / Releasing via GitHub Actions
Push a tag matching `vX.Y.Z` (or run the workflow from the Actions tab):
```bash
git tag v1.0.0
git push origin v1.0.0
```
The workflow validates scripts, updates `module.prop` and `update.json`, packages the flashable zip, and publishes the GitHub Release.

## License
Copyright (C) 2026 [yadavnikhil03](https://github.com/yadavnikhil03).  
Licensed under the [GNU General Public License v3.0](LICENSE) (`GPL-3.0`).
