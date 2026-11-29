#!/usr/bin/env python3
"""Tiny AFC file tool for the installed app: ls, get, put, rm, mkdir.

    python tools/afc.py ls  /Documents/game/POPWWProfiles
    python tools/afc.py get /Documents/game/POPWWProfiles/HJ/Profile.DAT out.dat
    python tools/afc.py put local.dat /Documents/game/POPWWProfiles/HJ/Profile.DAT
    python tools/afc.py rm  /Documents/game/POPWWProfiles/prince
"""
import asyncio
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from device import DEFAULT_BUNDLE, resolve  # noqa: E402


def afc_for(bundle):
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.house_arrest import HouseArrestService

    async def go():
        lockdown = await create_using_usbmux()
        return await HouseArrestService.create(lockdown, bundle, documents_only=False)

    return asyncio.run(go())


async def run(cmd, bundle, args):
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.house_arrest import HouseArrestService

    lockdown = await create_using_usbmux()
    async with await HouseArrestService.create(lockdown, bundle, documents_only=False) as afc:
        if cmd == "ls":
            d = args[0] if args else "/Documents"
            for e in await afc.listdir(d):
                st = await afc.stat(d.rstrip("/") + "/" + e)
                kind = "d" if (st.get("st_mode", 0) & 0o170000) == 0o040000 else "f"
                print(f"{kind} {st.get('st_size', 0):>12} {e}")
        elif cmd == "get":
            data = await afc.get_file_contents(args[0])
            out = Path(args[1]) if len(args) > 1 else Path(args[0]).name
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(data)
            print(f"{args[0]} -> {out} ({len(data)} bytes)")
        elif cmd == "put":
            await afc.push(args[0], args[1])
            print(f"{args[0]} -> {args[1]}")
        elif cmd == "rm":
            await afc.rm(args[0])
            print(f"removed {args[0]}")
        elif cmd == "mkdir":
            await afc.mkdir(args[0])
            print(f"mkdir {args[0]}")
        else:
            raise SystemExit(f"unknown command {cmd}")


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    cmd = sys.argv[1]
    args = sys.argv[2:]
    bundle = resolve(DEFAULT_BUNDLE)
    asyncio.run(run(cmd, bundle, args))


if __name__ == "__main__":
    main()
