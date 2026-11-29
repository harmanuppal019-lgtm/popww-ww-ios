# iOS port

Native arm64 build of the recompiled game. No Wine, no emulator: the same generated C that the
Android app runs, compiled by clang for iOS, with a UIKit window and touch overlay in place of
`host/window.c`.

| File | Role |
|---|---|
| `CMakeLists.txt` | the app target: generated C + runtime + host + the three `.m` files |
| `app_ios.m` | `UIApplicationMain`, app delegate, log file, `env.txt` |
| `window_ios.m` | the `CAMetalLayer` wgpu draws into, game folder, MFi controllers |
| `touch_ios.m` | virtual stick, look/click area, action buttons, menu taps |
| `profile_pop2.h` | game profile (install root, registry, Hardware.INI, game addresses) |
| `Info.plist.in` | landscape-only, Files-app file sharing, full-screen |
| `build_deps.sh` | wgpu-native (Metal) and FFmpeg (Bink) for `aarch64-apple-ios` |

## Build

Needs macOS with Xcode. On Windows, push and let `.github/workflows/ios.yml` build it.

```sh
./ios/build_deps.sh deps                     # once; ~15 min cold, cached afterwards

cmake -B build-ios -G Xcode \
      -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
      -DRC_REPO="$PWD" -DWGPU="$PWD/deps/wgpu" -DFFMPEG="$PWD/deps/ffmpeg"
cmake --build build-ios --config Release

mkdir -p Payload && cp -R build-ios/Release-iphoneos/POPWW.app Payload/
zip -qry POPWW-unsigned.ipa Payload
```

## Install (from Windows)

1. Sideloadly → drag `POPWW-unsigned.ipa` → your Apple ID → Start. Free accounts re-sign every 7 days.
2. On the phone: `On My iPhone → Warrior Within → game` and copy the whole game folder there
   (Files app, or iTunes/Finder file sharing). This survives rebuilds, so later installs are ~60 MB.
3. Launch. `Documents/popww.log` has the host log; `Documents/env.txt` sets `RC_*` variables, e.g.

```
RC_LOG_IMPORTS=1
RC_LOG_FPS=1
RC_LOG_D3D=2
```

## Notes

- **Threading.** UIKit owns the main thread. `rc_main()` creates the window, starts the game on its own
  thread, and returns; the run loop then services touch and controller events. Same shape as Android.
- **Stack.** The game thread gets 64 MB instead of the desktop build's 256 MB: iOS refuses larger
  secondary stacks, and 64 MB is several times what the translated code needs.
- **Memory.** The runtime reserves a 4 GiB guest window with `MAP_NORESERVE`; only touched pages count
  against jetsam. The real risk is the asset cache, not the reservation.
- **Backup.** Exclude `Documents/game` from iCloud backup (3.3 GB) once the app is stable.
- **Movies.** Bink is decoded by FFmpeg into a texture and its audio is mixed through DirectSound.
