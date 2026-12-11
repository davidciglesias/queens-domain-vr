# Queen's Domain VR

An unofficial VR mod for Queen's Domain, running through [UEVR](https://github.com/praydog/UEVR).
Version 0.2.6.

## Features

- Motion-based melee: swing the controller to attack, hold to charge, release to strike.
- Cross-shoulder weapon switching on the right hand, and a left-hand throwable switch.
- A belt at the waist holding consumables, with the weakest owned healer pinned for quick use.
- Throwables and finger knives: open the left hand to carry knives.
- Arm-mounted HUD panels that follow the hand, and IK arms that track the controllers.
- Melee weapons held by the handle, through the closed fist like a real grip with the edge facing forward (long weapons near the end of the shaft, for full reach; punch blades in line with the knuckles); hold X then press A (keep both held) to re-grip any held weapon your own way (slide your hand along the shaft, twist to turn the weapon in your fist, e.g. a hammer head to the side), saved per weapon; a left-hand buzz near secret walls you can open.
- Levers pulled by hand: grab the handle and pull it over (floor levers flip side to side; push it back where the game allows).
- The lantern hangs on your left hip while equipped, swinging as you move; take it in the left hand to carry its light.
- Left-hand aim, a higher-contrast crosshair, and an optional black background behind menus.
- A grouped options panel for toggling the above.

## Requirements

- Queen's Domain (Steam) and a working VR setup in SteamVR.
- [UEVR Nightly 01143](https://github.com/praydog/UEVR-nightly/releases/tag/nightly-01143-4ee5c6b6162dee2291fc75f9dfc57667f6d45a2d) (commit `4ee5c6b`, the tested build) or newer, installed separately. The 1.05 release is
  too old: the mod fails at start with `attempt to index a nil value (global 'json')`.
No native plugins are needed: the release is pure Lua.

## Install

The release zip, `QueensDomain-Win64-Shipping.zip`, is a UEVR profile: UEVR settings, the mod scripts, the bundled Lua
libraries and their data.

1. Open UEVR's injector and click **Import Config**. Select `QueensDomain-Win64-Shipping.zip`. Leave it as a zip; do not extract it.
2. Start SteamVR, launch the game, and inject with UEVR.

Import adds files to the existing profile and overwrites files of the same name, including UEVR's settings
(`config.txt`). When upgrading, delete the old `scripts` folder first.
Your saved panel values (`data/user_configuration.json`) are not in the zip, so they are kept. To get the new defaults,
use the reset-all button in the mod's panel, or delete that file before starting the game.

Motion controls and IK arms are on by default.

### Steam Frame controllers

UEVR has no default bindings for them. With the game running, open SteamVR Settings > Controllers > Manage Controller
Bindings, edit the game's binding, and bind as clicks:

| Button | UEVR action |
|---|---|
| Right Menu | System Button |
| Left View | A Button Touch Left (opens the status screen) |
| D-pad | DPad Up / Down / Left / Right |

Save the binding. If a button stops working later, check it again: a Steam update can replace the game's binding.

The View button only opens the status screen after you tick "Open the status screen with View / Back" under
Inventory in the mod's panel (off by default). If it then opens on its own, check that nothing binds
**A Button Touch Left** to a touch input.

Building from source: the repository holds only the mod's own scripts; the libraries come from the zip.

## Dev tools

These are for development and are not needed to play.

- **Tests:** install Python with `pip install lupa`, then run `python tools/run_tests.py` from the repository root.
  The suite runs the Lua unit tests and syntax-checks the scripts.
- **Self-test launcher** (`tools/selftest_launch.ps1`): starts SteamVR, the game and UEVR injection in one step.
  Set these environment variables first:
  - `QD_UEVR_DIR`: the folder containing `UEVRInjector.exe` (required unless you pass `-NoInject`).
  - `QD_STEAM`: the Steam root. Defaults to the registry's Steam path.
  - `QD_STEAMVR`: the SteamVR folder. Defaults to `<Steam>\steamapps\common\SteamVR`.
- **Fake headset** (`tools/fakevr/`): a scripted test headset for SteamVR. See [tools/fakevr/README.md](tools/fakevr/README.md).
  Its scripts honour the same `QD_STEAM` and `QD_STEAMVR` variables.
- **Screenshots** (`tools/screenshot.ps1`): captures the game window as a downscaled JPEG.
- **Release build** (`python tools/build_release.py`): writes `dist/QueensDomain-Win64-Shipping.zip` with the developer bridge stripped.

## Known limitations

- Aim assist uses visibility traces only. The object-type trace fails on the UEVR build tested, so it is switched off for the session.
- Tested on a fake headset with the title, file select and in-world views, plus the inventory and ranged fire. Full melee and belt testing is still on the test sheet.

## Legal

This is an unofficial fan mod. It is not affiliated with or endorsed by the game's developers or publisher,
and it contains no game assets.

The mod is licensed under the GNU Affero General Public License v3.0; see [LICENSE](LICENSE).
Third-party credits are in [ATTRIBUTIONS.md](ATTRIBUTIONS.md).
