#!/usr/bin/env python3
"""Pull the app's popww.log (Documents/popww.log) over USB, for the test loop.

    python tools/pull_log.py                       # bundle id guessed from the installed app list
    python tools/pull_log.py --bundle com.popww.ios.HNTP6G55JF --out work/popww.log
    python tools/pull_log.py --tail 60             # print the last lines as well

Sideloadly appends the signing team id to the bundle identifier, so the installed id is usually
com.popww.ios.<TEAMID>; the default below finds it on the device.
"""
import argparse
import asyncio
import sys
from pathlib import Path

from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.house_arrest import HouseArrestService
from pymobiledevice3.services.installation_proxy import InstallationProxyService


async def installed_bundles(prefix: str) -> list[str]:
    lockdown = await create_using_usbmux()
    async with InstallationProxyService(lockdown=lockdown) as proxy:
        apps = await proxy.get_apps(application_type="User")
    return sorted(a for a in apps if a.startswith(prefix))


async def pull(bundle: str, out: Path) -> int:
    lockdown = await create_using_usbmux()
    async with await HouseArrestService.create(lockdown, bundle, documents_only=False) as afc:
        data = await afc.get_file_contents("/Documents/popww.log")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(data)
    return len(data)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--bundle", default="")
    ap.add_argument("--prefix", default="com.popww.ios")
    ap.add_argument("--out", type=Path, default=Path("work/popww.log"))
    ap.add_argument("--tail", type=int, default=0)
    a = ap.parse_args()

    bundle = a.bundle
    if not bundle:
        found = asyncio.run(installed_bundles(a.prefix))
        if not found:
            print(f"error: no installed app starts with {a.prefix}", file=sys.stderr)
            return 2
        bundle = found[0]
        print(f"[log] bundle: {bundle}")

    size = asyncio.run(pull(bundle, a.out))
    print(f"[log] {size} bytes -> {a.out}")
    if a.tail:
        for line in a.out.read_text(errors="replace").splitlines()[-a.tail:]:
            print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
