#!/usr/bin/env python3
"""Copy the game's files into the installed app's Documents/game over USB.

The app reads its data from <Documents>/game (ios/window_ios.m: ios_game_dir()), so this is the
whole installation step: install the .ipa once, run this, launch.

    python tools/push_game.py "C:\\Program Files (x86)\\DODI-Repacks\\Prince of Persia Warrior Within"
    python tools/push_game.py <dir> --skip-video     # core data only, for a first boot

Uses pymobiledevice3's house_arrest client, which talks to the same Apple Mobile Device service
iTunes uses; the phone only has to be plugged in and unlocked.
"""
import argparse
import asyncio
import sys
from pathlib import Path

from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.house_arrest import HouseArrestService

# not needed to play: wallpapers, the uninstaller, the widescreen launcher, old profiles
SKIP_TOP = {
    "Goodies",
    "Uninstall",
    "Prince-of-Persia-WW_WidescreenLauncher_v2-master",
    "GameProfiles",
    "POPWWProfiles",
}
SKIP_EXT = {".zip", ".pdf", ".exe"}  # exe: the game binary is shipped separately (see below)


def wanted(p: Path, skip_video: bool) -> bool:
    if p.name in SKIP_TOP:
        return False
    if p.suffix.lower() in SKIP_EXT and p.name.lower() != "pop2.exe":
        return False
    if skip_video and p.name.lower() == "video":
        return False
    return True


async def push(game: Path, bundle: str, remote: str, skip_video: bool, exe: Path) -> int:
    lockdown = create_using_usbmux()
    # documents_only: the service is rooted at Documents, so remote paths are relative to it
    async with await HouseArrestService.create(lockdown, bundle, documents_only=True) as afc:
        await afc.makedirs(remote)
        items = [p for p in sorted(game.iterdir()) if wanted(p, skip_video)]
        total = 0
        for p in items:
            size = sum(f.stat().st_size for f in p.rglob("*") if f.is_file()) if p.is_dir() else p.stat().st_size
            total += size
            print(f"[push] {p.name}  ({size / 1e6:.0f} MB)", flush=True)
            await afc.push(str(p), remote)
        # the recompiled code was translated from the UPX-unpacked exe: ship that one under the name
        # the profile looks for, whatever exe the folder happens to contain
        print(f"[push] {exe.name} -> {remote}/POP2.EXE  ({exe.stat().st_size / 1e6:.1f} MB)", flush=True)
        await afc.push(str(exe), f"{remote}/POP2.EXE")
        print(f"[push] done: {len(items)} entries, {total / 1e9:.2f} GB", flush=True)
    return total


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("game", type=Path, help="the PC game folder")
    ap.add_argument("--bundle", default="com.popww.ios")
    ap.add_argument("--remote", default="/game")
    ap.add_argument("--skip-video", action="store_true", help="skip Video/ (2 GB of cutscenes)")
    a = ap.parse_args()

    if not (a.game / "pop2.exe").exists():
        print(f"error: {a.game} does not look like the game folder (no pop2.exe)", file=sys.stderr)
        return 2
    asyncio.run(push(a.game, a.bundle, a.remote, a.skip_video))
    return 0


if __name__ == "__main__":
    sys.exit(main())
