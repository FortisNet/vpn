"""Key and deadline boundaries. Rotation tests live in renewal/."""

import importlib.util
import json
from pathlib import Path
import ssl
import unittest
from unittest.mock import patch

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


if __name__ == "__main__":
    unittest.main()
