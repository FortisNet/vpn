"""Validate the approved trust anchor and the exact pins used on new binds.

Check the catalogue signature separately from the expected release CA fingerprint.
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
import time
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


def live_addresses():
    with urllib.request.build_opener(NoRedirect).open(
            "https://vpn.fortisnet.io/api/nodes", timeout=10) as response:
        raw = response.read(1048577)
    if len(raw) > 1048576:
        raise ValueError("oversized directory")
    listing = json.loads(raw)
    if listing.get("version") != 1 or not isinstance(listing.get("nodes"), list):
        raise ValueError("invalid directory")
    addresses = [row["ipv4"] for row in listing["nodes"] if row.get("vpnReady") is True]
    if (not addresses or len(set(addresses)) != len(addresses)
            or any(not isinstance(ip, str) or not ipaddress.IPv4Address(ip).is_global for ip in addresses)):
        raise ValueError("empty or invalid gateway roster")
    return addresses


def openssl(*args, data=None):
    return subprocess.run(["openssl", *args], input=data, stdout=subprocess.PIPE,
                          check=True).stdout


APPROVER = 'ye3AX3tPQ8LL4XZYB0USg1kb5m6ZUgkjJr4WEInipqw='


def verify_catalogue(group, der, now):
    # Verify the same canonical bytes the phone accepts. The signature
    # covers the CA, exact peer set, expiry and monotonic revision.
    version, until = group.get('revision'), group.get('until')
    if (group.get('ca') != base64.b64encode(der).decode()
            or type(version) is not int or type(until) is not int
            or not 1798512629 <= version <= now + 300
            or not now + 30*86400 < until <= version + 121*86400
            or not isinstance(group.get('signature'), str)):
        raise ValueError('invalid signed gateway metadata')
    servers = group['servers']
    body = '\n'.join(['fortisnet.io/gateway/v1', str(version), str(until), group['ca'],
                     *[f'{ip}={servers[ip]}' for ip in sorted(servers)]])
    with tempfile.TemporaryDirectory() as tmp:
        key, message, signature = [Path(tmp)/n for n in ('key', 'message', 'signature')]
        key.write_text('-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEA'+APPROVER+'\n-----END PUBLIC KEY-----\n')
        message.write_bytes(body.encode())
        signature.write_bytes(base64.b64decode(group['signature'], validate=True))
        openssl('pkeyutl','-verify','-rawin','-pubin','-inkey',key,'-in',message,'-sigfile',signature)


def verify_export(ipa, der):
    # Verify the actual Flutter payload after Xcode export, independent of
    # which build wrapper supplied the Dart defines.
    with zipfile.ZipFile(ipa) as bundle:
        payload = bundle.read("Payload/Runner.app/Frameworks/App.framework/App")
    if APPROVER.encode() not in payload and APPROVER.encode('utf-16le') not in payload:
        raise ValueError("approval key missing from exported iOS app")
    expected = base64.b64encode(der)
    if expected not in payload and expected.decode().encode('utf-16le') not in payload:
        raise ValueError("approved CA missing from exported iOS app")


def check(ca, fingerprint, read=read_record, release=True, ipa=None, addresses=None):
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
    groups = []
    checked = set()
    for address in (live_addresses() if addresses is None else addresses):
        if address in checked:
            continue
        group = read(address)
        servers = group.get("servers")
        if group.get("version") != 1 or not isinstance(servers, dict) or not 1 <= len(servers) <= 2 or address not in servers:
            raise ValueError("invalid or inconsistent gateway group")
        if read is read_record:
            verify_catalogue(group, der, int(time.time()))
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
        groups.append(group)
        checked.update(servers)
    if not groups:
        raise ValueError("empty gateway roster")
    if read is read_record and len({g["revision"] for g in groups}) != 1:
        raise ValueError("inconsistent catalogue revisions")
    if errors:
        raise ValueError(", ".join(errors))
    return groups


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
