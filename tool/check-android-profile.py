"""Exercise profile rejection on a provisioned FortisLab emulator after Disconnect."""
import re
import subprocess
import time
import xml.etree.ElementTree as ET

APP = "io.fortisnet.vpn"


def device(*args):
    return subprocess.check_output(
        ["adb", "-s", "emulator-5584", *args], text=True, timeout=15
    ).strip()


def private(command):
    device("shell", f"run-as {APP} sh -c 'cd no_backup/wire && {command}'")


def screen(label):
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        xml = device("exec-out", "uiautomator", "dump", "/dev/tty")
        if "</hierarchy>" in xml:
            root = ET.fromstring(xml.split("</hierarchy>")[0] + "</hierarchy>")
            for node in root.iter("node"):
                if node.get("package") != APP:
                    continue
                if label in (node.get("text"), node.get("content-desc")):
                    return node.get("bounds")
        time.sleep(0.3)
    raise RuntimeError(f"Expected {label}")


def tap(label):
    left, top, right, bottom = map(int, re.findall(r"\d+", screen(label)))
    device("shell", "input", "tap", str((left + right) // 2), str((top + bottom) // 2))


def require_down():
    if "tun0" in device("shell", "ls", "/sys/class/net").split():
        raise RuntimeError("Unexpected tunnel")


def main():
    if (device("emu", "avd", "name").splitlines()[0] != "FortisLab" or
            device("shell", "getprop", "ro.hardware") != "ranchu"):
        raise RuntimeError("FortisLab emulator required")
    screen("Disconnected")
    require_down()
    private("test -s profile.mac && test -f public && test ! -e saved")
    # New process per trial so a previous error cannot satisfy the next check.
    # Extra whitespace leaves the PEM and trimmed endpoint semantically valid.
    for name in ("server.pem", "endpoint", "public", "profile.mac"):
        device("shell", "am", "force-stop", APP)
        private(f"mv {name} saved")
        try:
            if name in ("server.pem", "endpoint"):
                private(f"(cat saved && echo) > {name}")
            device("shell", "am", "start", "-W", "-n", APP + "/.MainActivity")
            screen("Disconnected")
            tap("Connect")
            screen("Start the staging launcher first" if name == "profile.mac"
                   else "Tunnel unavailable")
            require_down()
            print("Rejected", name, flush=True)
        finally:
            private(f"mv saved {name}")
    tap("Connect")
    screen("HTTPS verified")
    if "tun0" not in device("shell", "ls", "/sys/class/net").split():
        raise RuntimeError("Missing tunnel after recovery")
    tap("Disconnect")
    screen("Disconnected")
    require_down()
    print("Restored original profile, verified HTTPS and disconnected")


if __name__ == "__main__":
    main()
