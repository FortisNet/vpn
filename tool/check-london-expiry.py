"""Read-only independent alarm. No SSH, operator keys or renewal privileges."""
import base64
import hashlib
from pathlib import Path
import runpy
import tempfile
import time

trust = runpy.run_path(str(Path(__file__).with_name("check-gateway-trust.py")))
DAY = 86400


def check():
    addresses = trust["live_addresses"]()
    group = trust["read_record"](addresses[0])
    der = base64.b64decode(group["ca"], validate=True)
    now = int(time.time())
    # The embedded public approver authenticates replacement CAs. A fixed
    # fingerprint here would make an approved CA renewal break the alarm.
    trust["verify_catalogue"](group, der, now)
    openssl = trust["openssl"]
    with tempfile.TemporaryDirectory() as folder:
        ca = Path(folder) / "ca.pem"
        ca.write_bytes(openssl("x509", "-inform", "DER", data=der))
        # Recheck the signature, all member URLs, CA and server chains.
        groups = trust["check"](ca, hashlib.sha256(der).hexdigest(), addresses=addresses)
    for group in groups:
        check_deadlines(group, now, openssl)


def check_deadlines(group, now, openssl):
    if group["until"] <= now + 45 * DAY:
        raise ValueError("Signed gateway list expires within 45 days")
    for name, encoded in {"CA": group["ca"], **group["servers"]}.items():
        days = 240 if name == "CA" else 45
        raw = base64.b64decode(encoded, validate=True)
        args = ("x509", "-inform", "DER", "-noout")
        print(name, openssl(*args, "-enddate", data=raw).decode().strip(),
              f"(minimum {days} days)", flush=True)
        openssl(*args, "-checkend", str(days * DAY), data=raw)


if __name__ == "__main__":
    check()
