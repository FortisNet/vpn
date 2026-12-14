"""Drive the operator issuer with the actual Swift proof in a disposable test."""
import json
from pathlib import Path
import sqlite3
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "node-os/tools/fortiswire"))
from enrollment import Authority, require


def grant(message):
    header, pem = message.split(b"\n", 1)
    if header.startswith(b"revoke 1 "):
        require(header[7:] == Path("revocation-id").read_bytes())
        return b"ok " + header + b"\n"
    require(header.startswith(b"grant 1 "))
    Path("client-1.pem").write_bytes(pem)
    Path("revocation-id").write_bytes(header.removeprefix(b"grant "))
    return b"ok " + header + b"\n"


authority = Authority(sqlite3.connect("state.sqlite3"), grant)
if sys.argv[1] == "invite":
    Path("accounts.json").write_text(json.dumps(dict(gateway="127.0.0.1", enrollmentHost="enroll.fortisnet.io", slots={"1": "apple"})))
    invite = authority.handle("apple", dict(action="app-invite", slot=1))
    Path("invite.json").write_text(json.dumps(invite))
else:
    require(sys.argv[1] in ("issue", "renew"))
    if sys.argv[1] == "renew":
        authority.clock = lambda: authority.device(1)["created"] + 64800
    proof = json.loads(Path("proof.json").read_bytes())
    envelope = authority.exchange(proof)
    Path("profile.json").write_text(json.dumps(envelope))
