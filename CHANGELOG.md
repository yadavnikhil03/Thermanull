# Changelog

## v1.0.0
- Initial release for Nothing CMF Phone 2 Pro (`Galaga` / `mt6878`, Android 15 & 16).
- Default `Balanced` profile (`95 °C` SoC / `60 °C` board) with `Cooler`, `Performance`, and `Stock` presets.
- Built-in WebUI (`webroot/`) with clamped thermal sliders, high-temperature warnings, and live temperature readout.
- Stops `frs` early frame caps and trims `ATMC` app throttling while preserving `119 °C` LVTS shutdown, JEITA battery/charging protection, `usb_board`, 5G PA, and camera shutoff.
- Compatible with Magisk, APatch, and KernelSU (including KernelSU v3 without a metamodule).
- Added GitHub Actions release workflow and `updateJson` auto-update support.
