# Limits and safety

Factory values come from decoding the policies in [`reference/`](../reference). Decode one yourself:

```bash
python tools/conf_codec.py decode reference/thermal/thermal.conf
```

## What each profile changes

| | Factory | Cooler | Balanced | Max | Allowed range |
|---|---|---|---|---|---|
| SoC target ceiling | 85 °C | 88 °C | 95 °C | 100 °C | 85–102 °C |
| Board target | 53 °C | 57 °C | 60 °C | 64 °C | 53–65 °C |
| CPU clock steps begin (shell) | 37–45 °C | 47 °C | 50 °C | 52 °C | 46–52 °C |
| Big cores start parking (board) | 56 °C | 65 °C | 65 °C | 68 °C | 56 / 65 / 68 °C |

Factory values vary between its 15 policies; the table shows the usual ones.

## What never changes

- **Shell shutdown: 63 °C.** Android powers the phone off at this level.
- **Lowest SoC target: 60 °C at most.** When the board passes its limit, the controller can still pull the
  SoC down to 60 °C. Factory policies use 50–60 °C.
- **Charging current steps** are never later than factory. *Charging Heat Guard* enables them in every
  policy, while factory enables them in only three.
- **60 °C shell backstop:** clocks drop to 1.2 GHz (small cores) and 1.0 GHz (big cores).
- **Camera rules**, including camera shutoff, are the factory ones.
- Charger, modem, camera and display coolers are never written to.

The kernel's own critical trips and the charger's battery protection are outside this module's reach. It does
not modify them, and it does not test them either.

## What happens when something goes wrong

| Problem | Response |
|---|---|
| Policy cannot be built or does not decode back correctly | Nothing is mounted; factory limits |
| `thermal_core` does not stay running with the new policy | Factory files restored, preset set to Stock |
| Android fails to finish booting twice in a row | The module disables itself on the next boot |
| An OTA moves the phone to an unsupported Android version | Factory limits; the log says why |

## Honest limitations

- Limits above factory mean a hotter phone and faster battery ageing. Software cannot remove that cost.
- `Unlock Game Clocks` uses the vendor's own `game_performance` rule (`thermal_disable: 1`) for all games.
  The vendor does not document how much that flag turns off. Genshin Impact keeps the factory exception.
- The automated tests run against a simulated phone. They check values and logic, not real temperatures.
