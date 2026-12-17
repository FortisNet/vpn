import unittest

from radio_bursts import bursts, covered_ms, summarize


class RadioMetadataTests(unittest.TestCase):
    def test_exact_boundary_and_overlapping_tails(self):
        times = [0, 30_000_000, 80_000_000]
        self.assertEqual(bursts(times, 50), 2)
        self.assertEqual(covered_ms(times, 50), 130)
        self.assertEqual(covered_ms(times, 20), 60)
        self.assertEqual(covered_ms([], 20), 0)

    def test_cross_direction_grouping_and_sort(self):
        lines = [
            "1.060 IP 10.0.0.1.21 > 192.0.2.1.33: UDP, length 29",
            "1.040 IP 192.0.2.1.33 > 10.0.0.1.21: UDP, length 29",
            "1.010 IP 10.0.0.1.21 > 192.0.2.1.33: UDP, length 29",
        ]
        sample = summarize(lines, {"192.0.2.1"})
        self.assertEqual(sample["bursts"][50], {"outbound": 2, "both": 1, "covered_ms": 100})
        self.assertEqual(sample["udp_payload_bytes"], 87)
        for bad in ([], lines[:1], ["truncated"]):
            with self.assertRaises(ValueError):
                summarize(bad, {"192.0.2.1"})
        with self.assertRaises(ValueError):
            summarize(lines, {"192.0.2.2"})


if __name__ == "__main__":
    unittest.main()
