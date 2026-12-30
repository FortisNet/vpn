"""One explicitly requested data-only FCM trial to a connected, dedicated lab device.

The APK registers itself. No registration token is accepted from a caller,
written to the report, put in a command argument or printed on failure.
"""
import argparse
import json
import re
import secrets
import subprocess
import sys
import time
from decimal import Decimal

APP = "io.fortisnet.pushlab"
PHASES = ("baseline", "connected", "idle", "wake", "handover", "recovery")


class Receiver:
    def __init__(self, serial):
        self.serial = serial

    def adb(self, *args, data=None):
        return subprocess.run(["adb", "-s", self.serial, *args], input=data,
                              capture_output=True, check=True, timeout=12).stdout.decode().strip()

    def read(self, name):
        return self.adb("exec-out", "run-as", APP, "cat", "no_backup/" + name)

    def arm(self, nonce):
        self.adb("shell", "-T", "run-as", APP, "sh", "-c",
                 "'umask 077; cat > no_backup/expected'", data=nonce.encode())
        if self.read("expected") != nonce:
            raise ValueError("Receiver unavailable")

    def registration(self, project):
        saved, token = self.read("registration").splitlines()
        if saved != project or not re.fullmatch(r"[A-Za-z0-9_:.-]{32,4096}", token):
            raise ValueError("Mismatched receiver")
        return token

    def uptime(self):
        return int(Decimal(self.adb("shell", "cat", "/proc/uptime").split()[0]) * 1000)

    def receipt(self, nonce):
        try:
            value = self.read("receipt")
        except subprocess.CalledProcessError:
            return None
        match = re.fullmatch(r"([a-f0-9]{32}) ([0-9]+)", value)
        return int(match[2]) if match and match[1] == nonce else None


def trial(receiver, project, phase, send, timeout):
    token = receiver.registration(project)
    nonce = secrets.token_hex(16)
    receiver.arm(nonce)
    before = receiver.uptime()
    start = time.time()
    send(project, token, nonce)
    limit = time.monotonic() + timeout
    delivered = None
    while time.monotonic() < limit:
        stamp = receiver.receipt(nonce)
        if stamp is not None and before <= stamp <= receiver.uptime() + 10:
            delivered = stamp - before
            break
        time.sleep(1)
    return {"phase": phase, "start": start, "end": time.time(),
            "received": delivered is not None, "elapsed_ms": delivered,
            "route": "unverified"}


def send_fcm(project, token, nonce):
    import firebase_admin
    from firebase_admin import messaging
    from datetime import timedelta
    app = firebase_admin.initialize_app(options={"projectId": project})
    try:
        messaging.send(messaging.Message(token=token, data={"trial": nonce},
                       android=messaging.AndroidConfig(priority="normal", ttl=timedelta(minutes=5))), app=app)
    finally:
        firebase_admin.delete_app(app)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--project", required=True)
    parser.add_argument("--phase", choices=PHASES, required=True)
    parser.add_argument("--send-one", action="store_true", required=True)
    parser.add_argument("--timeout", type=int, default=120)
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.:-]*", args.device):
        parser.error("Select one dedicated device by serial")
    if not 1 <= args.timeout <= 300:
        parser.error("Use 1 to 300 seconds")
    try:
        result = trial(Receiver(args.device), args.project, args.phase, send_fcm, args.timeout)
    except Exception as exc:
        # SDK and adb exceptions may contain registration tokens or device names.
        print("No verified trial. Check the lab project, app, USB and ADC (" +
              type(exc).__name__ + ").", file=sys.stderr)
        return 2
    print(json.dumps(result))
    return 0 if result["received"] else 1


if __name__ == "__main__":
    sys.exit(main())
