"""Validate the approved trust anchor and the exact pins used on new binds.

The catalogue can supply leaves only. Never use it to bootstrap a new root.
Production reads the public directory. Tests inject an offline reader.
"""
import argparse
import base64
import hashlib
import ipaddress
import json
from pathlib import Path
import subprocess
import tempfile
import urllib.request
import zipfile


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def read_record(name):
    url = "https://vpn.fortisnet.io/v1/pins/" + name + ".json"
    with urllib.request.build_opener(NoRedirect).open(url, timeout=10) as reply:
        data = reply.read(20001)
    if len(data) > 20000:
        raise ValueError("oversized pin record")
    return json.loads(data)


def openssl(*args, data=None):
    return subprocess.run(["openssl", *args], input=data, stdout=subprocess.PIPE,
                          check=True).stdout


def verify_export(ipa, der):
    # Verify the actual Flutter payload after Xcode export, independent of
    # which build wrapper supplied the Dart defines.
    with zipfile.ZipFile(ipa) as bundle:
        payload = bundle.read("Payload/Runner.app/Frameworks/App.framework/App")
    expected = base64.b64encode(der)
    if expected not in payload and expected.decode().encode('utf-16le') not in payload:
        raise ValueError("approved CA missing from exported iOS app")


def check(ca, fingerprint, read=read_record, release=True, ipa=None):
    source = ca.read_bytes()
    if source.count(b"-----BEGIN ") != 1 or not source.strip().startswith(b"-----BEGIN CERTIFICATE-----"):
        raise ValueError("expected one public CA certificate")
    der = openssl("x509", "-in", ca, "-outform", "DER")
    if hashlib.sha256(der).hexdigest() != fingerprint:
        raise ValueError("unexpected gateway CA fingerprint")
    if b"CA:TRUE" not in openssl("x509", "-in", ca, "-noout", "-text"):
        raise ValueError("not a CA")
    openssl("verify", "-trusted", ca, ca)
    if ipa is not None:
        verify_export(ipa, der)
    if not release:
        openssl("x509", "-in", ca, "-checkend", str(7 * 86400), "-noout")
        return
    errors = []
    try:
        openssl("x509", "-in", ca, "-checkend", str(180 * 86400), "-noout")
    except subprocess.CalledProcessError:
        errors.append("gateway CA has less than 180 days remaining")
    group = read("default")
    servers = group.get("servers")
    if group.get("version") != 1 or not isinstance(servers, dict) or not 1 <= len(servers) <= 2:
        raise ValueError("invalid default pin group")
    if len(set(servers.values())) != len(servers):
        raise ValueError("duplicate gateway certificate")
    with tempfile.TemporaryDirectory() as folder:
        for host, value in servers.items():
            if not ipaddress.IPv4Address(host).is_global or read(host) != group:
                raise ValueError("invalid or inconsistent gateway group")
            raw = base64.b64decode(value, validate=True)
            leaf = Path(folder) / "leaf.pem"
            leaf.write_bytes(openssl("x509", "-inform", "DER", data=raw))
            if (openssl("x509", "-in", leaf, "-outform", "DER") != raw or
                    b"CA:TRUE" in openssl("x509", "-in", leaf, "-text", "-noout")):
                raise ValueError("expected a single end-entity certificate")
            openssl("verify", "-trusted", ca, "-purpose", "sslserver", leaf)
            try:
                openssl("x509", "-in", leaf, "-checkend", str(30 * 86400), "-noout")
            except subprocess.CalledProcessError:
                errors.append(host + " has less than 30 days remaining")
    if errors:
        raise ValueError(", ".join(errors))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("ca", type=Path)
    parser.add_argument("fingerprint")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--tester", action="store_true")
    group.add_argument("--ipa", type=Path)
    args = parser.parse_args()
    try:
        check(args.ca, args.fingerprint, release=not args.tester, ipa=args.ipa)
    except (ValueError, TypeError, AttributeError, OSError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError) as exc:
        raise SystemExit(f"Gateway trust check failed. {exc}") from exc
