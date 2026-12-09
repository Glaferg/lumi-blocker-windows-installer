#!/usr/bin/env python3
"""Drive Lumi-Windows without the Mac display.

Screenshots come from the guest framebuffer. Keys and clicks are sent to
the virtual machine, so they still work after the Mac screen locks.
"""

import os
import sys
import time

VM = "Lumi-Windows"
VBOX = "/usr/local/bin/VBoxManage"
HERE = os.path.dirname(os.path.abspath(__file__))


def vbox(*args):
    import subprocess
    result = subprocess.run([VBOX, *args], text=True, capture_output=True)
    if result.returncode != 0:
        sys.stderr.write(result.stderr or result.stdout)
        raise SystemExit(result.returncode)
    return result.stdout


def shot(path=None):
    path = path or os.path.join(HERE, time.strftime("shot-%H%M%S.png"))
    vbox("controlvm", VM, "screenshotpng", path)
    print(path)
    return path


def keys(text):
    vbox("controlvm", VM, "keyboardputstring", text)


def click(x, y, button=1):
    sys.path.insert(
        0,
        "/Applications/VirtualBox.app/Contents/MacOS/sdk/installer/python/vboxapi/src",
    )
    from vboxapi import VirtualBoxManager

    manager = VirtualBoxManager(None, None)
    virtualbox = manager.getVirtualBox()
    session = manager.getSessionObject(virtualbox)
    machine = virtualbox.findMachine(VM)
    machine.lockMachine(session, manager.constants.LockType_Shared)
    try:
        mouse = session.console.mouse
        mouse.putMouseEventAbsolute(int(x), int(y), 0, 0, int(button))
        mouse.putMouseEventAbsolute(int(x), int(y), 0, 0, 0)
    finally:
        session.unlockMachine()
    print(f"click {x} {y}")


def main(argv):
    if len(argv) < 2:
        raise SystemExit("usage: guest_drive.py shot [file] | key TEXT | click X Y")
    command = argv[1]
    if command == "shot":
        shot(argv[2] if len(argv) > 2 else None)
    elif command == "key":
        keys(" ".join(argv[2:]))
    elif command == "click":
        click(argv[2], argv[3])
    else:
        raise SystemExit(f"unknown command {command}")


if __name__ == "__main__":
    main(sys.argv)
