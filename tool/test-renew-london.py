"""Exercise the actual rotation order entirely offline."""

import importlib.util
import json
from pathlib import Path
import ssl
import tempfile
import unittest
from unittest.mock import patch, call

spec = importlib.util.spec_from_file_location(
    "renew", Path(__file__).with_name("renew-london.py")
)
r = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)
fixture = json.loads(
    (Path(__file__).parents[1] / "test/fixtures/london-trust.json").read_text()
)
import base64

pem = ssl.DER_cert_to_PEM_cert(base64.b64decode(fixture["ca"]))


class Rotation(unittest.TestCase):
    def test_thresholds(self):
        with patch.object(r, "expiry", side_effect=lambda value: value * 86400):
            for ca, leaf, policy, expected in [
                (241, 46, 46, False),
                (240, 46, 46, True),
                (241, 45, 46, True),
                (241, 46, 45, True),
            ]:
                self.assertEqual(
                    r.due({"ca": ca, "a": leaf}, [{"until": policy * 86400}], 0),
                    expected,
                )

    def test_wrong_key_stops_rotation(self):
        with self.assertRaisesRegex(RuntimeError, "key changed"):
            r.check_keys(dict.fromkeys(r.APPROVED, pem))

    def test_no_work_on_busy_node(self):
        with patch.object(
            r, "health", side_effect=[None, RuntimeError("in use")]
        ), patch.object(r, "ssh") as ssh:
            with self.assertRaisesRegex(RuntimeError, "in use"):
                r.roll(0, {}, [])
            ssh.assert_not_called()

    def test_monitor_timer_restored_after_failure(self):
        with patch.object(r, "health"), patch.object(r, "ssh") as ssh, patch.object(
            r, "set_policy", side_effect=RuntimeError("publisher")
        ):
            with self.assertRaisesRegex(RuntimeError, "publisher"):
                r.roll(1, {}, [])
            self.assertEqual(
                ssh.call_args, call("v", "systemctl start fortis-london02-health.timer")
            )

    def test_failed_publication_never_restarts_standby(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(
            r, "STATE", Path(folder)
        ), patch.object(r, "signed_group", return_value=fixture), patch.object(
            r, "roll"
        ) as roll, patch.object(
            r, "publish", side_effect=RuntimeError("web")
        ), patch.object(
            r, "ssh"
        ) as ssh:
            (Path(folder) / "renew-1").mkdir()
            with self.assertRaisesRegex(RuntimeError, "web"):
                r.install("/root/renew-1", {"b": pem}, [{}, {}], {"aclient": pem})
            self.assertEqual(roll.call_count, 1)
            self.assertEqual(roll.call_args.args[0], 0)
            ssh.assert_not_called()

    def test_health_requires_all_signals_and_fresh_timestamp(self):
        data = dict(
            checkedAt=100,
            gateway=True,
            forwarding=True,
            exit=True,
            dns=True,
            connectedClients=0,
        )
        with patch.object(r.time, "time", return_value=119), patch.object(
            r, "ssh"
        ) as ssh:
            ssh.return_value = json.dumps(data)
            r.health("a", 99, True)
            for update in [
                dict(checkedAt=99),
                dict(checkedAt=120),
                dict(connectedClients=1),
                dict(exit=False),
                dict(dns=False),
                dict(forwarding=False),
                dict(gateway=False),
            ]:
                ssh.return_value = json.dumps({**data, **update})
                with self.assertRaises(RuntimeError):
                    r.health("a", idle=True)


if __name__ == "__main__":
    unittest.main()
