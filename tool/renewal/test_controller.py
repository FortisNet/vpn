"""Exercise real issuance and approvals with throwaway keys and simulated remote peers."""

from pathlib import Path
import unittest, sys, json, tempfile, subprocess, os, time, copy, hashlib
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import controller as c
from shared import core, trust, atomic
import receiver
from controller import health as read_health


class Renewal(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.p = p = Path(temp.name)
        self.events = []
        self.addCleanup(patch.stopall)
        patch.object(c, "state", p).start()
        patch.object(c, "journal", p / "journal.json").start()
        patch.object(core, "STATE", p).start()
        patch.object(core, "ISSUER", str(p)).start()
        patch.dict(os.environ, {"CREDENTIALS_DIRECTORY": str(p)}).start()

        def run(*args):
            subprocess.run(["openssl", *args], cwd=p, check=True, capture_output=True)

        run("genpkey", "-algorithm", "ed25519", "-out", "approval.pem")
        key = core.b64(
            core.openssl(
                "pkey", "-in", p / "approval.pem", "-pubout", "-outform", "der"
            )[-32:]
        )
        for m in [core, trust]:
            patch.object(m, "APPROVER", key).start()
        run(
            "req",
            "-new",
            "-x509",
            "-newkey",
            "ec",
            "-pkeyopt",
            "ec_paramgen_curve:P-256",
            "-nodes",
            "-keyout",
            "ca.key",
            "-subj",
            "/CN=FortisWire-Enrollment-Test",
            "-days",
            "200",
            "-addext",
            "basicConstraints=critical,CA:TRUE",
            "-out",
            "ca.pem",
        )
        old = {"ca": (p / "ca.pem").read_text()}
        for k in ("a", "b", "aclient", "bclient", "registry"):
            role = "client" if k.endswith("client") else "server"
            run(
                "req",
                "-new",
                "-newkey",
                "ec",
                "-pkeyopt",
                "ec_paramgen_curve:P-256",
                "-nodes",
                "-keyout",
                "leaf.key",
                "-subj",
                "/CN=" + role + ".test",
                "-out",
                "req",
            )
            run(
                "x509",
                "-req",
                "-in",
                "req",
                "-CA",
                "ca.pem",
                "-CAkey",
                "ca.key",
                "-days",
                "20",
                "-out",
                "leaf",
            )
            old[k] = (p / "leaf").read_text()
        patch.object(
            core,
            "APPROVED",
            {k: hashlib.sha256(core.pub(v)).hexdigest() for k, v in old.items()},
        ).start()
        new = core.stage(str(p / "renew-1"), old)
        self.assertGreater(core.expiry(new["ca"]), time.time() + 1000 * 86400)
        self.assertGreater(core.expiry(new["a"]), time.time() + 119 * 86400)
        now = int(time.time())
        self.group = core.signed_group(old, now - 10)
        c.verify_group(self.group)
        atomic(p / "active.json", self.group)
        self.items = [
            dict(
                gateway=ip,
                certificate=core.fingerprint(old[h + "client"]),
                until=now + 1000,
            )
            for ip, h in zip(core.IPS, "ab")
        ]
        self.job = dict(
            current=old,
            new=new,
            rotation=now,
            index=0,
            revision=now - 10,
            items=copy.deepcopy(self.items),
            phase="ready",
        )
        self.drained = set()
        self.fail_publish = False
        self.active = 0
        patch.object(c, "rpc", self.rpc).start()
        patch.object(c, "remote", self.remote).start()
        patch.object(c, "health", return_value={"connectedClients": 0}).start()
        patch.object(c, "wait_health").start()
        patch.object(c.time, "sleep").start()
        patch.object(core, "pins", lambda: self.group).start()

    def remote(self, h, op, body=""):
        self.events.append((h, op))
        if op == "status":
            return json.dumps(dict(connected=self.active, drain=h in self.drained))
        if op == "drain":
            self.drained.add(h)
        if op == "resume":
            self.drained.remove(h)
        if op == "install":
            self.assertIn(h, self.drained)

    def rpc(self, h, op, **data):
        self.events.append((h, op))
        if op == "policy":
            return self.items
        if op == "replace":
            self.assertEqual(self.items, data["expected"])
            self.items = data["items"]
        if op == "publish":
            self.assertGreater(data["group"]["revision"], self.group["revision"])
            self.group = data["group"]
            c.verify_group(self.group)
            if self.fail_publish:
                self.fail_publish = False
                raise RuntimeError("lost response")
        if op == "report":
            self.result = data["result"]

    def test_roll_and_resume_from_checkpoint(self):
        c.step(self.job)
        self.assertEqual(self.job["index"], 1)
        self.assertNotIn(("b", "install"), self.events)
        self.assertEqual(
            self.group["servers"][core.IPS[1]],
            core.b64(core.der(self.job["current"]["b"])),
        )
        c.step(json.loads(c.journal.read_text()))
        self.assertEqual([h for h, op in self.events if op == "install"], ["a", "b"])
        self.assertFalse(self.drained)

    def test_rollback_after_publication_uses_higher_revision(self):
        self.fail_publish = True
        original = self.group
        with self.assertRaisesRegex(RuntimeError, "lost response"):
            c.step(self.job)
        self.assertEqual(self.group["servers"], original["servers"])
        self.assertGreater(self.group["revision"], original["revision"] + 1)
        self.assertEqual(self.job["phase"], "ready")
        self.assertNotIn(("b", "install"), self.events)
        self.assertFalse(self.drained)

    def test_timer_restored_when_policy_update_fails(self):
        events = []

        def call(host, op, **data):
            if op == "replace":
                raise RuntimeError("publisher unavailable")
            events.append(data["action"])

        with patch.object(c, "rpc", call), self.assertRaisesRegex(
            RuntimeError, "publisher unavailable"
        ):
            c.maintenance(1, self.job["new"], [], self.items)
        self.assertEqual(events, ["stop", "restore"])

    def test_health_requires_all_signals(self):
        healthy = dict(
            checkedAt=int(time.time()),
            gateway=True,
            forwarding=True,
            dns=True,
            exit=True,
            connectedClients=0,
        )
        with patch.object(c, "remote", return_value=json.dumps(healthy)) as health:
            read_health("a")
            for update in (
                dict(checkedAt=0),
                dict(checkedAt=time.time() + 60),
                dict(exit=False),
                dict(gateway=False),
                dict(dns=False),
                dict(forwarding=False),
            ):
                health.return_value = json.dumps({**healthy, **update})
                with self.assertRaises(RuntimeError):
                    read_health("a")

    def test_lost_standby_never_restarts_the_healthy_node(self):
        c.health.side_effect = [
            {},
            {},
            {"connectedClients": 0},
            RuntimeError("standby"),
        ]
        with self.assertRaisesRegex(RuntimeError, "standby"):
            c.step(self.job)
        self.assertNotIn(("a", "install"), self.events)
        self.assertFalse(self.drained)

    def test_no_replacement_if_monitor_unavailable(self):
        c.health.side_effect = RuntimeError("no probe")
        with self.assertRaisesRegex(RuntimeError, "no probe"):
            c.step(self.job)
        self.assertEqual(self.events, [])

    def test_busy_and_operator_drain(self):
        self.active = 1
        with self.assertRaises(c.Busy):
            c.step(self.job)
        self.assertFalse(self.drained)
        self.drained.add("a")
        with self.assertRaises(c.Busy):
            c.step(self.job)
        self.assertIn("a", self.drained)
        self.assertNotIn(("a", "install"), self.events)

    def test_interrupted_change_requires_reconciliation(self):
        atomic(c.journal, {**self.job, "phase": "updating"})
        with self.assertRaises(RuntimeError):
            c.run()
        self.assertEqual(self.result, "recovery")
        self.assertNotIn(("a", "install"), self.events)

    def test_admin_report_only_allows_approved_fields(self):
        with self.assertRaises(RuntimeError):
            receiver.account("report", dict(result="healthy", private="secret"))
        with self.assertRaises(ValueError):
            receiver.account("shell", {})
        with self.assertRaises(RuntimeError):
            receiver.issuer("commit", {"rotation": "1; exit"})

    def test_replayed_or_changed_signature(self):
        with self.assertRaises(subprocess.CalledProcessError):
            c.verify_group({**self.group, "revision": self.group["revision"] - 1})
        with self.assertRaises(RuntimeError):
            receiver.checked({**self.job["current"], "a": self.job["current"]["b"]})


if __name__ == "__main__":
    unittest.main()
