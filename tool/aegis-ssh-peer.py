"""Run one unprivileged, non-forwarding test sink on the pinned London droplet."""
import hashlib
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile

home = Path.home() / ".ssh"
ssh = ["ssh", "-T", "-i", str(home / "digitalocean_id_ed25519"),
       "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8",
       "-o", "StrictHostKeyChecking=yes", "-o", "HostKeyAlgorithms=ssh-ed25519",
       "-o", f"UserKnownHostsFile={home / 'fortiswire-london.known_hosts'}", "alpine@138.68.172.190"]
adb = ["adb", "-s", "emulator-5584"]
if subprocess.check_output(adb + ["emu", "avd", "name"]).splitlines()[0] != b"FortisLab":
    raise SystemExit("FortisLab required")
directory = Path(sys.argv[1])
sink = Path(sys.argv[2]).resolve(strict=True)
files = {name: directory / name for name in ["ca.pem", "server.pem", "server.key", "client.pem"]}
files["sink"] = sink
archive = io.BytesIO()
with tarfile.open(fileobj=archive, mode="w", format=tarfile.USTAR_FORMAT) as tar:
    for name, source in files.items():
        tar.add(source, arcname=name, recursive=False)
digest = hashlib.sha256(archive.getvalue()).hexdigest()
folder = subprocess.check_output(ssh + [
    'set -e; test "$(uname -m)" = x86_64; grep -qx ID=fortis-node-os /etc/os-release; '
    'umask 077; mktemp -d /tmp/fw-aegis.XXXXXXXX'
], text=True).strip()
if not re.fullmatch(r"/tmp/fw-aegis\.[a-zA-Z0-9]{8}", folder):
    raise SystemExit("Invalid test directory")
cleanup = "for f in " + " ".join(files) + " test.tar; do if test -e $f; then unlink $f; fi; done"
try:
    subprocess.run(ssh + [f"set -e; cd {folder}; umask 077; cat > test.tar; "
                          f"echo '{digest}  test.tar' | sha256sum -c -; tar xf test.tar; "
                          "unlink test.tar; chmod 700 sink"], input=archive.getvalue(), check=True)
    with subprocess.Popen(adb + ["shell", "-T", "cd /data/local/tmp/fortis-aegis && chmod 700 peer && ./peer --pipe"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as pipe:
        try:
            with subprocess.Popen(ssh + [f"cd {folder} && timeout 110 ./sink"],
                                  stdin=pipe.stdout, stdout=pipe.stdin) as peer:
                try:
                    peer.wait(timeout=120)
                finally:
                    if peer.poll() is None:
                        peer.terminate()
        finally:
            if pipe.poll() is None:
                pipe.terminate()
finally:
    subprocess.run(ssh + [f"set -e; cd {folder}; {cleanup}; cd /; rmdir {folder}; test ! -e {folder}"], check=True)
    print("Verified temporary London sink cleanup", flush=True)
