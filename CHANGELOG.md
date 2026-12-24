# Changelog

## v1.1.0

Safety fixes. Updating is recommended for everyone on v1.0.0.

**Fixed: heat protection**
- Shell shutdown is back at the factory 63 °C in every profile. v1.0.0 raised it to 67–75 °C.
- The board limit now works. v1.0.0 did not let the SoC target drop below `limit - 9 °C`, so it could not cool the board down.
- Charging current steps use factory temperatures. v1.0.0 started them 1–2.5 °C late in most policies.
- Camera heat rules are factory again.
- Modem, display and other coolers are no longer reset. CPU/GPU caps are only cleared below 70 °C.
- Added a 60 °C shell backstop for CPU clocks, and removed an undocumented `LTF-disable-throttling` section.

**Fixed: behaviour**
- Stock now uses the phone's own files and restores the original scheduler values and services.
- With Magisk or a KernelSU metamodule, the bundled Balanced overlay could hide the saved profile during boot.
- Uninstalling no longer restarts services during early boot or deletes vendor files that are not ours.
- A killed command no longer leaves a lock that slows down every later one, and invalid input is rejected.
- WebUI: queued changes are no longer lost, failed changes revert, and old temperatures are never shown as current.

**Added**
- Automatic return to factory limits if `thermal_core` does not accept a profile.
- Self-disable after two unfinished boots, and a firmware check on every boot.
- Automated tests, CI, and `docs/SAFETY.md`.

**Changed**
- Sustained performance can be lower than v1.0.0 once the board is near its limit, because that limit is now real.
- The log moved to `/data/adb/thermanull/thermanull.log`.

## v1.0.0
- Initial release for Nothing CMF Phone 2 Pro (`Galaga` / `mt6878`, Android 15 & 16).
- Default `Balanced` profile (`95 °C` SoC / `60 °C` board) with `Cooler`, `Performance`, and `Stock` presets.
- Built-in WebUI (`webroot/`) with clamped thermal sliders, high-temperature warnings, and live temperature readout.
- Stops `frs` early frame caps and trims `ATMC` app throttling while preserving `119 °C` LVTS shutdown, JEITA battery/charging protection, `usb_board`, 5G PA, and camera shutoff.
- Compatible with Magisk, APatch, and KernelSU (including KernelSU v3 without a metamodule).
- Added GitHub Actions release workflow and `updateJson` auto-update support.
