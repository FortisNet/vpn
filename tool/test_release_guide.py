"""Check documentation only. Never build or contact a fleet."""
from pathlib import Path
import unittest


class ReleaseGuide(unittest.TestCase):
    def test_production_inputs(self):
        guide = (Path(__file__).resolve().parents[1] / "RELEASE.md").read_text()
        section = guide.partition("## Production build path")[2].split("\n## ")[0]
        for name in ("ACCOUNT", "DIRECT_PRODUCT", "GATEWAY_CA",
                     "HYBRID_IDENTITY", "ADAPTIVE_SESSION", "PAYMENTS", "DIRECT_DISTRIBUTION"):
            self.assertIn("FORTIS_" + name, section)
        self.assertNotIn("FORTIS_TRIAL_ACCOUNT_IP", section)
        for text in ("--dart-define-from-file", "raw build", "sandbox", "signing"):
            self.assertIn(text, section)


if __name__ == "__main__":
    unittest.main()
