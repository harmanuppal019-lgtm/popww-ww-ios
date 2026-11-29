#!/usr/bin/env python3
"""Drive the installed app from this PC: launch, kill, screenshot, fresh logs.

    python tools/device.py launch          # (re)launch the game, lift its jetsam cap, print PID
    python tools/device.py kill            # stop it
    python tools/device.py shot            # work/screen.png of the phone's screen
    python tools/device.py log --tail 40   # pull Documents/popww.log and show the end
    python tools/device.py push work/env.txt /Documents/env.txt
    python tools/device.py run             # kill+launch+memlimitoff, wait, screenshot, log tail

The app id is resolved on the device (Sideloadly appends the signing team id).
Launch/screenshot/memlimitoff use pymobiledevice3's DVT client, i.e. the same
services Xcode uses; iOS 17+ sets up its tunnel automatically.
"""
import argparse
import asyncio
import json
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_BUNDLE = "com.popww.ios"
DEFAULT_OUT = HERE.parent / "work" / "screen.png"


# ---------------------------------------------------------------- device id ---
def installed_bundles(prefix: str) -> list[str]:
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.installation_proxy import InstallationProxyService

    async def go():
        lockdown = await create_using_usbmux()
        async with InstallationProxyService(lockdown=lockdown) as proxy:
            return await proxy.get_apps(application_type="User")

    apps = asyncio.run(go())
    return sorted(a for a in apps if a.startswith(prefix))


def resolve(prefix: str) -> str:
    found = installed_bundles(prefix)
    if not found:
        raise SystemExit(f"error: no installed app starts with {prefix}")
    return found[0]


# ---------------------------------------------------------------------- dvt ---
def dvt(*args: str) -> subprocess.CompletedProcess:
    cmd = [sys.executable, "-m", "pymobiledevice3", "developer", "dvt", *args]
    return subprocess.run(cmd, capture_output=True, text=True, timeout=300)


def launch(bundle: str) -> int:
    r = dvt("launch", bundle, "--kill-existing", "--no-suspended")
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        raise SystemExit(f"error: launch failed ({r.returncode})")
    digits = "".join(ch if ch.isdigit() else " " for ch in r.stdout).split()
    pid = int(digits[-1]) if digits else 0
    print(f"[device] launched {bundle} pid={pid}")
    if pid:
        m = dvt("memlimitoff", str(pid))
        print("[device] jetsam limit lifted" if m.returncode == 0
              else f"[device] memlimitoff declined: {(m.stdout + m.stderr).strip()[:200]}")
    return pid


def kill(bundle: str) -> None:
    r = dvt("pkill", bundle, "--bundle")
    print(f"[device] kill {'ok' if r.returncode == 0 else (r.stdout + r.stderr).strip()[:200]}")


def screenshot(out: Path) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    r = dvt("screenshot", str(out))
    if r.returncode != 0:
        sys.stderr.write(r.stdout + r.stderr)
        raise SystemExit("error: screenshot failed")
    print(f"[device] screenshot -> {out} ({out.stat().st_size / 1024:.0f} KB)")


# ---------------------------------------------------------------------- afc ---
def afc_push(local: Path, remote: str, bundle: str) -> None:
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.house_arrest import HouseArrestService

    async def go():
        lockdown = await create_using_usbmux()
        async with await HouseArrestService.create(lockdown, bundle, documents_only=False) as afc:
            await afc.push(str(local), remote)

    asyncio.run(go())
    print(f"[device] {local} -> {remote}")


def pull_log(out: Path, bundle: str, tail: int) -> None:
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.house_arrest import HouseArrestService

    async def go():
        lockdown = await create_using_usbmux()
        async with await HouseArrestService.create(lockdown, bundle, documents_only=False) as afc:
            return await afc.get_file_contents("/Documents/popww.log")

    data = asyncio.run(go())
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(data)
    print(f"[device] log {len(data)} bytes -> {out}")
    if tail:
        print("--- log ---")
        for line in out.read_text(errors="replace").splitlines()[-tail:]:
            print(line)


def pull_crash(out: Path) -> None:
    """Newest POPWW crash report, if the app died on its own."""
    out.mkdir(parents=True, exist_ok=True)
    r = subprocess.run([sys.executable, "-m", "pymobiledevice3", "crash", "pull", str(out),
                        "--match", "^POPWW"], capture_output=True, text=True, timeout=600)
    files = sorted(out.glob("POPWW-*.ips"), key=lambda p: p.stat().st_mtime)
    print(f"[device] crash reports: {len(files)}" + (f", newest {files[-1].name}" if files else ""))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["launch", "kill", "shot", "log", "push", "run", "bundles", "crash"])
    ap.add_argument("args", nargs="*")
    ap.add_argument("--bundle", default=DEFAULT_BUNDLE, help="prefix; the team id is resolved on the device")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    ap.add_argument("--log-out", type=Path, default=HERE.parent / "work" / "popww.log")
    ap.add_argument("--tail", type=int, default=0)
    ap.add_argument("--wait", type=int, default=12, help="seconds to let the game run before the screenshot (run)")
    a = ap.parse_args()

    if a.cmd == "bundles":
        for b in installed_bundles(a.bundle):
            print(b)
        return 0
    if a.cmd == "crash":
        pull_crash(HERE.parent / "work" / "crashes")
        return 0
    bundle = resolve(a.bundle)

    if a.cmd == "launch":
        launch(bundle)
    elif a.cmd == "kill":
        kill(bundle)
    elif a.cmd == "shot":
        screenshot(a.out)
    elif a.cmd == "log":
        pull_log(a.log_out, bundle, a.tail)
    elif a.cmd == "push":
        if len(a.args) != 2:
            raise SystemExit("usage: device.py push <local> <remote>")
        afc_push(Path(a.args[0]), a.args[1], bundle)
    elif a.cmd == "run":
        kill(bundle)
        launch(bundle)
        if a.wait:
            time.sleep(a.wait)
        screenshot(a.out)
        pull_log(a.log_out, bundle, a.tail or 40)
    return 0


if __name__ == "__main__":
    sys.exit(main())
