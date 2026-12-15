"""Offline operator for a disposable FortisWire lab CA. Run inside a fresh private issuer directory."""
import argparse
import base64
import ipaddress
import json
import os
from pathlib import Path
import subprocess

ISSUER = Path(__file__).resolve().parents[2] / "node-os/tools/fortiswire/issue-device.sh"


def openssl(*args, data=None):
    return subprocess.check_output(["openssl", *args], input=data)


def encode(data):
    return base64.b64encode(data).decode("ascii")


def create(name, data):
    with open(name, "xb") as f:
        f.write(data)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["invite", "issue"])
    parser.add_argument("--gateway", type=ipaddress.IPv4Address)
    parser.add_argument("--dual", action="store_true")
    args = parser.parse_args()
    if Path(".").stat().st_mode & 0o077:
        parser.error("issuer directory must have mode 700")
    subprocess.run(["openssl", "verify", "-CAfile", "ca.pem", "-purpose", "sslserver",
                    "-verify_hostname", "server.test", "server.pem"], check=True)
    usage = openssl("x509", "-in", "server.pem", "-noout", "-ext", "extendedKeyUsage")
    if b"TLS Web Server Authentication" not in usage:
        parser.error("iOS requires an explicit serverAuth certificate. Regenerate the lab credentials.")
    if args.action == "invite":
        issuer = openssl("pkey", "-in", "ca.key", "-pubout", "-outform", "DER")
        if len(issuer) != 91 or Path("claimed").exists():
            parser.error("fresh P-256 lab issuer required")
        challenge = os.urandom(32)
        create("challenge", challenge)
        create("invite.json", json.dumps(dict(issuer=encode(issuer), challenge=encode(challenge))).encode())
        return
    if not args.gateway or args.gateway.is_multicast or args.gateway.is_unspecified:
        parser.error("provide --gateway with the authorized lab gateway IPv4 address")
    if Path("proof.json").stat().st_size > 1024:
        parser.error("oversized proof")
    request = json.loads(Path("proof.json").read_bytes())
    create("device.der", base64.b64decode(request["device"], validate=True))
    create("proof", base64.b64decode(request["proof"], validate=True))
    subprocess.run(["sh", str(ISSUER)], check=True)
    def cert(name):
        return encode(openssl("x509", "-in", name, "-outform", "DER"))
    body = json.dumps(dict(challenge=encode(Path("claimed").read_bytes()), gateway=str(args.gateway),
                           slot=1, dual=args.dual, ca=cert("ca.pem"), server=cert("server.pem"),
                           client=cert("device.pem")), separators=(",", ":")).encode()
    signature = openssl("dgst", "-sha256", "-sign", "ca.key", data=b"FortisWire iOS profile v1\n" + body)
    create("profile.json", json.dumps(dict(body=encode(body), signature=encode(signature))).encode())
    create("client-1.pem", Path("device.pem").read_bytes())


if __name__ == "__main__":
    main()
