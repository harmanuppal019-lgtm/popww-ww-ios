# POPWW iOS — handoff

## Where things are

- Project: `C:\Users\Harman\popww-ios` (moved out of `%TEMP%` on 2026-11-29; ~2.1 GB)
- Remote: `https://github.com/harmanuppal019-lgtm/popww-ww-ios` (`main`)
- Game data (never uninstall, never delete): `C:\Program Files (x86)\DODI-Repacks\Prince of Persia Warrior Within`
- Device tools: `tools/device.py` (launch/screenshot/log/push), `tools/afc.py` (Documents get/put/ls)
- Logs: pulled to `work/popww.log`; build IPAs staged to `Desktop\POPWW-<sha>.ipa`
- Rollback: `Desktop\POPWW-16c4ab9-rollback.ipa` (stable, pre-affine HUD)
- Last HUD build: `Desktop\POPWW-61bef86.ipa`

## Device / app constraints

- iPhone 12 mini (`iPhone13,1`), iOS 27.2.1. No Mac; build on GitHub Actions, sign/install with Sideloadly.
- Never uninstall the app: 3.47 GB of game data lives in Documents and would be lost. Always install over it.
- Only real save is in profile `HJ`. Test gameplay there; do not repeatedly load the story save.
- Native logical screen 1170x540 (physical 2436x1125). Widescreen/full-screen, >= 30 fps.
- HUD: keep the game's art; transform only screen-space HUD draws. Menus and Bink subtitles must stay untouched.

## Native front-end (this change)

The app now boots into a native profile/save menu instead of the game's PC cursor menu.

- `ios/rc_profiles.m/.h` — reads `<Documents>/game/POPWWProfiles/<dir>/Profile.DAT` and `SaveN.SAV`
  (POP4/SAV4, JAMCRC). Lists profiles and saves, creates a profile from `DefaultProfile.DAT` with
  the UTF-16 name patched, and deletes a profile directory.
- `ios/rc_menu.m` — the native UI (profile sidebar, Continue/New Game/Load Game, save picker,
  Controls, Settings, Quit). It is installed above the touch overlay and hides the overlay while up.
- When the player starts something, the menu drives the game's hidden profile menu with
  `gamephase_menu_tap`: profile row -> SELECT -> main-menu item. It then dismisses itself once the
  phase leaves 1 (play or movie).
- `ios/touch_ios.m` — phase gating: play (0) shows stick/buttons/look, movie (2) shows only a small
  Skip button, game menus (1) show only the look/tap area. Held inputs are released on transitions.
  Skip now calls `bink_skip()` directly instead of pressing Esc.
- `host/gamephase.c` — the tap seek now wakes a hidden cursor and estimates x and y scale separately.
  This fixes the cursor stopping above a target at 2436x1125.

### Game menu calibration

Coordinates are read from `Documents/menu.txt` at every action, so they can be changed over USB:

```
profile_x=0.205
profile_y=0.320
profile_dy=0.058
select_x=0.060
select_y=0.735
continue_x=0.500
continue_y=0.300
newgame_x=0.500
newgame_y=0.380
load_x=0.500
load_y=0.460
save_x=0.500
save_y=0.300
save_dy=0.060
```

Missing action coordinates stop after selecting the profile, leaving the game's own main menu
visible. The current defaults only have the profile row and SELECT (measured from
`work/rec_menu/00240.jpg`); main-menu items must be measured next.

Profile row order is directory creation order: `prince` (older) then `HJ`, so HJ is row 1 at
`y = 0.320 + 0.058 = 0.378`. The earlier `0.205,0.316` tap was hitting PRINCE, not HJ.

### Remote testing

`Documents/tap.txt` accepts:

- `x,y[,delay_ms]` — tap (existing behaviour)
- `key=<hid usage>` — press/release a key (e.g. `key=82` = Up)
- `menu=hide` / `menu=show` — toggle the native front-end
- `action=continue`, `action=newgame`, `action=select=HJ`, `action=load=1`

`RC_NATIVE_MENU=0` in `env.txt` starts with the PC profile menu exposed (calibration/escape hatch).

## Current HUD model (commit 61bef86)

The game maps its 640x480 HUD into a centred 720x332 box at 1170x540:
`x = 225 + 1.125 xd`, `y = 101.7 + 0.692 yd`; art is stretched 1.625x horizontally.

Per-block screen-space affine (`host/render_rec.c`, `host/render_wgpu.c`):

- dial (`vs 0x10083`, top-left): `x' = s(x-225)`, `y' = s*1.625(y-101.7)` — pinned top-left, circular;
- wide bottom bar: `sx = 1.077`, `sy = s` about bottom-centre;
- everything else: `sx = s`, `sy = s*1.625` about the block anchor.

`s = 1.75` (`RC_HUD_SCALE`). A new block is classified and anchored from its completed rectangle and is
transformed from its next frame, so fading icons cannot move or distort it. Scaling is play-only by default
(`RC_HUD_PHASE=1`).

The WGSL uniform is now a full affine: `u.hud = (sx, sy, ox, oy)` in clip space; `u.hud.x == 0` means off.
`host/vshader.c` already calls `hudscale()`, so CPU-compiled shaders use the same affine.

## Diagnostics

`RC_HUD_DEBUG=1` in `Documents/env.txt`:
- `[hudx]` — pre-transformed (FVF) draws the HUD test rejected, with rect, texture, `why` and state. `why`:
  3 phase, 4 prims, 5 shader not listed, 6 state, 7 budget, 8 bounds/size.
- `[hudp]` — small blended shader draws not in `RC_HUD_VS`, measured but not transformed.
- `RC_HUD_DEBUG=2` logs every rejected FVF draw, not only wide/short ones.

`RC_LOG_UI=1` logs every scaled HUD draw every 2 s, now including `cls`, `scale sx,sy` and `off tx,ty`.
`RC_HUD_STATE=0` disables the blended/no-depth-write filter; use it only for diagnosis.

## Next test procedure

1. Build this change on Actions, stage the IPA, install **over** the existing app.
2. Launch. The native profile menu should appear; it should show HJ (newest save: chapter 9,
   3:05:35) and PRINCE.
3. Add `RC_NATIVE_MENU=0` and `RC_LOG_PAGES=1` to `Documents/env.txt`, relaunch, and drive the game's
   profile menu with `tap.txt` to capture the main menu. Measure Continue/New Game/Load Game.
4. Put those coordinates in `Documents/menu.txt`; test Continue without repeatedly loading the save.
5. Remove `RC_NATIVE_MENU` from `env.txt` and verify the native menu flow end to end.
6. Restore `env.txt` defaults (`RC_LOG_FPS=1`, `RC_HUD_SCALE=1.75`, `RC_LOG_UI=1`) when done.

## Open issues

- Main-menu/load-screen coordinates are not calibrated yet.
- A profile created natively is not in the game's in-memory list until the app is restarted (the message
  in the create-profile alert says so). Re-entering the profile page in-game may be enough; test later.
- HUD tutorial text is still tiny; the health-bar draw is still unidentified. See the notes above.
