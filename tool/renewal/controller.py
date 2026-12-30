"""One isolated issuer-side timer. No Mac credentials or general remote shells."""

import base64, copy, fcntl, json, os, ssl, subprocess, sys, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from shared import atomic, core, day, require, state, trust

config = Path("/etc/fortis-renewal")
journal = state / "rotation.json"
core.STATE = state


class Busy(Exception):
    pass


def remote(host, op, body=""):
    target = json.loads((config / "hosts.json").read_text())[host]
    cmd = [
        "ssh",
        "-F",
        "/dev/null",
        "-i",
        str(Path(os.environ["CREDENTIALS_DIRECTORY"]) / "transport"),
        "-oBatchMode=yes",
        "-oIdentitiesOnly=yes",
        "-oStrictHostKeyChecking=yes",
        "-oConnectTimeout=8",
        "-oUserKnownHostsFile=" + str(config / "known_hosts"),
        target,
        op,
    ]
    return subprocess.check_output(cmd, input=body, text=True, timeout=80)


def rpc(host, op, **data):
    body = json.dumps(dict(op=op, data=data))
    if host == "c":
        return json.loads(remote(host, "publisher", body))
    require(host == "v", "unexpected receiver")
    return json.loads(
        subprocess.check_output(
            [
                "sudo",
                "-n",
                "/usr/bin/python3",
                "-I",
                str(Path(__file__).with_name("receiver.py")),
                "issuer",
            ],
            input=body,
            text=True,
            timeout=120,
        )
    )


def verify_group(group):
    trust.verify_catalogue(
        group,
        base64.b64decode(group["ca"], validate=True),
        int(time.time()),
        min_remaining=0,
    )


def health(h, after=0):
    check = json.loads(remote(h, "health"))
    require(
        after < check["checkedAt"]
        and 0 <= time.time() - check["checkedAt"] < 20
        and all(check[k] is True for k in ("gateway", "forwarding", "exit", "dns")),
        h + " health stale or failed",
    )
    return check


def wait_health(h):
    start = int(time.time())
    for _ in range(18):
        time.sleep(3)
        try:
            health(h, start)
            return
        except (RuntimeError, subprocess.SubprocessError, ValueError):
            pass
    raise RuntimeError("no fresh authenticated exit check")


def bundle(certs, h):
    return "".join(
        ssl.DER_cert_to_PEM_cert(core.der(certs[k])) for k in ("ca", h, h + "client")
    )


def inspect():
    group = core.pins()
    verify_group(group)
    require(
        group == json.loads((state / "active.json").read_text()),
        "unexpected signed inventory",
    )
    certs = rpc("v", "inventory")
    core.check_keys(certs)
    items = rpc("c", "policy")
    require(
        group["ca"] == core.b64(core.der(certs["ca"])) and len(items) == 2,
        "CA or policy drift",
    )
    dates = {k: core.expiry(v) for k, v in certs.items()}
    for i, h in enumerate("ab"):
        health(h)
        server, ca, pin = remote(h, "inventory").split("-----END CERTIFICATE-----")
        ip = core.IPS[i]
        require(
            core.der(server + "-----END CERTIFICATE-----")
            == core.der(certs[h])
            == base64.b64decode(group["servers"][ip])
            and core.der(ca.strip() + "\n-----END CERTIFICATE-----")
            == core.der(certs["ca"])
            and items[i]["gateway"] == ip
            and items[i]["certificate"]
            == pin.strip()
            == core.fingerprint(certs[h + "client"]),
            "peer drift",
        )
        remote(h, "validate", bundle(certs, h))
        dates["lease" + h.upper()] = items[i]["until"]
    dates.update(product=rpc("c", "product"), directory=group["until"])
    # Sign in memory and verify locally on every run. Nothing is published.
    verify_group(core.signed_group(certs, int(time.time())))
    return certs, items, group, dates


def maintenance(i, certs, expected, items):
    h = "ab"[i]

    def monitor(action, **kwargs):
        rpc("v", "monitor", index=i, action=action, **kwargs)

    try:
        monitor("stop")
        if items != expected:
            rpc("c", "replace", expected=expected, items=items)
        monitor("files", certs=certs)
        remote(h, "install", bundle(certs, h))
        monitor("restart")
    finally:
        monitor("restore")
    wait_health(h)


def publish(job, certs):
    revision = max(int(time.time()), job["revision"] + 1)
    require(revision <= time.time() + 60, "clock behind inventory")
    group = core.signed_group(certs, revision)
    verify_group(group)
    job["revision"] = revision
    atomic(journal, job)  # Even a lost acknowledgement consumes the revision.
    rpc("v", "publish", rotation=job["rotation"], group=group)
    require(core.pins() == group, "published record mismatch")
    atomic(state / "active.json", group)


def drain(h):
    remote(h, "drain")
    for _ in range(12):
        status = json.loads(remote(h, "status"))
        require(status["drain"] is True, "lost maintenance drain")
        if status["connected"] == 0 and health(h)["connectedClients"] == 0:
            return
        time.sleep(5)
    raise Busy()


def step(job):
    i = job["index"]
    h = "ab"[i]
    other = "ba"[i]
    health(other)
    health(h)
    before = job["current"]
    updated = {**before, **{k: job["new"][k] for k in ("ca", h, h + "client")}}
    items = copy.deepcopy(job["items"])
    items[i].update(
        certificate=core.fingerprint(updated[h + "client"]),
        until=core.expiry(updated[h + "client"]) - 60,
    )
    remote(h, "validate", bundle(updated, h))
    require(
        core.pins() == json.loads((state / "active.json").read_text())
        and rpc("c", "policy") == job["items"],
        "inventory changed during rotation",
    )
    if json.loads(remote(h, "status"))["drain"]:
        raise Busy()
    job["phase"] = "draining"
    atomic(journal, job)
    try:
        drain(h)
        health(other)
    except Exception:
        # A failed standby check before replacement must never restart the healthy node.
        # The receiver only resumes a drain it owns.
        remote(h, "resume")
        job["phase"] = "ready"
        atomic(journal, job)
        raise
    try:
        job["phase"] = "updating"
        atomic(journal, job)
        maintenance(i, updated, job["items"], items)
        publish(job, updated)
        wait_health(h)
    except Exception:
        # Restore this peer only. The other peer may already have been renewed.
        current = rpc("c", "policy")
        require(current in (items, job["items"]), "publisher moved during rollback")
        maintenance(i, before, current, job["items"])
        publish(job, before)
        remote(h, "resume")
        job["phase"] = "ready"
        atomic(journal, job)
        raise
    remote(h, "resume")
    job.update(index=i + 1, current=updated, items=items, phase="ready")
    atomic(journal, job)
    # Preserve the newly confirmed peer if the standby fails independently.
    wait_health(other)


def run():
    dates = {}
    revision = 0
    result = "failed"
    try:
        if not journal.exists():
            old, items, group, dates = inspect()
            revision = group["revision"]
            now = int(time.time())
            if not core.due(old, items, now):
                result = "healthy"
                return
            require(now > revision, "clock behind inventory")
            new = rpc("v", "stage", rotation=now)
            core.check_keys(new)
            require(
                all(core.expiry(p) > now + 46 * day for p in new.values()),
                "issued lifetime too short",
            )
            atomic(
                journal,
                dict(
                    phase="ready",
                    rotation=now,
                    index=0,
                    revision=revision,
                    current=old,
                    new=new,
                    items=items,
                ),
            )
        job = json.loads(journal.read_text())
        require(job["phase"] == "ready", "interrupted change requires reconciliation")
        while job["index"] < 2:
            step(job)
        rpc("v", "commit", rotation=job["rotation"])
        _, _, group, dates = inspect()
        revision = group["revision"]
        journal.unlink()
        result = "renewed"
    except Busy:
        result = "deferred"
    finally:
        if (
            result == "failed"
            and journal.exists()
            and json.loads(journal.read_text())["phase"] != "ready"
        ):
            result = "recovery"
        print("Renewal:", result, flush=True)
        rpc(
            "c",
            "report",
            checked=int(time.time()),
            expires=dates,
            revision=revision,
            result=result,
        )
        if dates:
            for k, v in dates.items():
                if v - time.time() <= day * ({"ca": 240, "product": 180}.get(k, 45)):
                    print("Deadline approaching", k, v, flush=True)


if __name__ == "__main__":
    os.umask(0o077)
    with (state / "lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if sys.argv[1:] == ["--check"]:
            print(inspect()[3])
        elif sys.argv[1:] == ["--apply"]:
            run()
        else:
            raise SystemExit("use --check or --apply")
