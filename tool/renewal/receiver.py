"""Fixed operations for the issuer (sudo) and publisher (forced SSH command)."""

import json, os, sys, time, ssl, base64, fcntl
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from shared import core, trust, atomic, require, day


def public_pem(pem):
    return ssl.DER_cert_to_PEM_cert(core.der(pem))


def checked(certs):
    certs = {k: public_pem(v) for k, v in certs.items()}
    core.check_keys(certs)
    return certs


def inventory():
    result = {
        "ca": Path(core.ISSUER, "ca.pem").read_text(),
        "registry": Path("/var/lib/fortis-enroll/registry/server.pem").read_text(),
    }
    for i, h in enumerate("ab"):
        for name, suffix in [("server", ""), ("client", "client")]:
            result[h + suffix] = Path(core.monitor(i), name + ".pem").read_text()
    return checked(result)


def issuer(op, data):
    core.STATE = Path("/root")
    if op == "inventory":
        return inventory()
    if op == "monitor":
        i = data["index"]
        require(type(i) == int and i in (0, 1), "unknown peer")
        suffix = "02" if i else ""
        unit = "fortis-london" + suffix + "-health"
        if data["action"] == "stop":
            core.local(f"systemctl stop {unit}.timer {unit}.service")
        elif data["action"] == "restore":
            core.local(f"systemctl start {unit}.timer")
        elif data["action"] == "restart":
            core.local(f"docker restart -t 3 fortis-london-monitor{suffix}")
        else:
            require(data["action"] == "files", "unknown monitor action")
            core.monitor_files(i, checked(data["certs"]))
        return True
    rev = data["rotation"]
    require(
        type(rev) == int and 1798512629 <= rev <= time.time() + 60, "invalid rotation"
    )
    folder = "/root/renew-" + str(rev)
    if op == "stage":
        require(abs(time.time() - rev) < 120, "old request")
        return core.stage(folder, inventory())
    require(Path(folder).is_dir(), "missing rotation")
    if op == "publish":
        group = data["group"]
        require(
            set(group) == {"ca", "signature", "version", "until", "servers", "revision"}
            and group["version"] == 1
            and set(group["servers"]) == set(core.IPS),
            "invalid inventory",
        )
        trust.verify_catalogue(
            group,
            base64.b64decode(group["ca"], validate=True),
            int(time.time()),
            min_remaining=0,
        )
        for key, encoded in [
            ("ca", group["ca"]),
            *zip("ab", [group["servers"][ip] for ip in core.IPS]),
        ]:
            pem = ssl.DER_cert_to_PEM_cert(base64.b64decode(encoded, validate=True))
            require(
                core.hashlib.sha256(core.pub(pem)).hexdigest() == core.APPROVED[key],
                "wrong gateway key",
            )
        core.publish(group, folder, str(group["revision"]))
    elif op == "commit":
        core.commit_issuer(folder)
    else:
        raise ValueError("unknown issuer operation")
    return True


def account(op, data):
    if op == "policy":
        return core.policy()
    if op == "product":
        path = core.local(
            r"""pid=$(systemctl show -p MainPID --value fortis-london-publisher)
tr '\0' '\n' </proc/$pid/environ | sed -n 's/^VPN_PRODUCT_DIR=//p'"""
        )
        return core.expiry(Path(path, "product-ca.pem").read_text())
    if op == "replace":
        require(
            len(data["items"]) == 2 and data["expected"] == core.policy(),
            "policy drift",
        )
        core.set_policy(data["items"])
        return True
    if op == "report":
        # Only numeric timestamps and enumerated events cross into the admin.
        require(
            data["result"] in ("healthy", "renewed", "deferred", "failed", "recovery"),
            "invalid event",
        )
        require(
            set(data) == {"result", "checked", "expires", "revision"}
            and type(data["checked"]) == int
            and abs(time.time() - data["checked"]) < 180
            and type(data["revision"]) == int,
            "invalid timestamp",
        )
        dates = data["expires"]
        require(
            set(dates)
            <= set(core.APPROVED) | {"directory", "product", "leaseA", "leaseB"}
            and all(type(v) == int for v in dates.values()),
            "invalid deadlines",
        )
        path = Path("/var/lib/fortis-renewal-report/status.json")
        old = json.loads(path.read_text()) if path.exists() else {}
        if not dates:
            data["expires"] = old.get("expires", {})
            data["revision"] = old.get("revision", 0)
        history = old.get("history", [])
        if (
            data["result"] != old.get("result")
            or not history
            or data["checked"] - history[0]["checked"] >= day
        ):
            history.insert(
                0, {key: data[key] for key in ("result", "checked", "revision")}
            )
        data["history"] = history[:60]
        atomic(path, data, 0o640)
        return True
    raise ValueError("unknown publisher operation")


if __name__ == "__main__":
    # Never search the controller's writable state directory for root imports.
    os.chdir("/")
    os.environ.clear()
    os.environ["PATH"] = "/usr/sbin:/usr/bin:/sbin:/bin"
    os.umask(0o077)
    role = sys.argv[1]
    require(role in ("issuer", "publisher"), "unknown role")
    with open("/run/fortis-renewal-" + role + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        request = json.loads(sys.stdin.buffer.read(65537))
        print(
            json.dumps(
                (issuer if role == "issuer" else account)(
                    request["op"], request["data"]
                )
            )
        )
