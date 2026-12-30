import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import Mock, call, patch

from test_pcap_verdict import GUEST, TUNNEL_OUT, hello, pcap, seg, tcp, udp, v6
import push_trial
from lifecycle_scenarios import Run, Blocked, SCENARIOS
import recovery_clock
import protection_report
import socket_evidence
from route_evidence import compare, summarize


class ClockTests(unittest.TestCase):
    def test_only_ordered_new_milestones(self):
        events = """AUTH 990
EXIT 1000
LOST 1005
REQUEST 1200
START 1230
INTERFACE 1430
AUTH 1600
AUTH 1720
STANDBY 1740
EXIT 1850"""
        self.assertEqual(recovery_clock.milestones(events, 1000), {
            "LOST": 5, "REQUEST": 200, "START": 230, "INTERFACE": 430,
            "AUTH": 600, "STANDBY": 740, "EXIT": 850,
        })

    def test_no_invented_recovery_when_guard_dies(self):
        marks = recovery_clock.milestones("START 20\nAUTH 30\nEXIT 40", 10)
        for key in ("EXIT", "AUTH", "LOST", "STANDBY"):
            self.assertIsNone(marks[key])

    def test_kill_requires_pid_and_positive_ack(self):
        lab = Mock()
        with self.assertRaises(ValueError):
            recovery_clock.kill_owner(lab, "app", "")
        lab.sh.assert_not_called()
        lab.sh.return_value = "12.34 22.55"
        with self.assertRaises(RuntimeError):
            recovery_clock.kill_owner(lab, "app", "83")
        lab.sh.return_value += "\nkilled"
        self.assertEqual(recovery_clock.kill_owner(lab, "app", "83"), 12340)


class StressTests(unittest.TestCase):
    def test_every_scheduled_scenario_has_a_handler(self):
        names = [item[0] for item in SCENARIOS]
        self.assertEqual(len(names), len(set(names)))
        for name in protection_report.SCENARIOS:
            self.assertIn(name, names)
            self.assertTrue(callable(getattr(Run, name)))

    def test_failed_fault_does_not_kill_and_always_restores_gateway(self):
        lab = Mock()
        run = Run(lab)
        run.connected = Mock(return_value=True)
        run.traffic = Mock()
        lab.gateway.return_value = 1, ""
        with self.assertRaises(Blocked):
            run.repeat_death({}, True)
        self.assertEqual(lab.block_port.call_args_list, [call(True), call(False)])
        lab.sh.assert_not_called()

    def test_stale_network_and_disappearing_replacement_keep_polling(self):
        lab = Mock()
        lab.tun.side_effect = [(1, None), None, (1, 12), (2, None), (2, 13), None, (3, 14), (3, 14)]
        lab.notice.return_value = "active"
        with patch("lifecycle_scenarios.time.sleep"), patch("lifecycle_scenarios.time.time", return_value=21):
            self.assertEqual(Run(lab).wait_replacement((1, 12), 18), 3)
        self.assertEqual(lab.tun.call_count, 8)

    def test_missing_replacement_times_out(self):
        with patch("lifecycle_scenarios.time.monotonic", side_effect=[1, 82]):
            self.assertIsNone(Run(Mock()).wait_replacement((1, 2), 0))

    def test_unconfirmed_boot_never_falls_back_to_manual_connect(self):
        run = Run(Mock())
        run.reboot = Mock(return_value=10)
        run.connect = Mock()
        with self.assertRaises(Blocked):
            run.doze_boot_lockdown({})
        run.connect.assert_not_called()


class ReceiptTests(unittest.TestCase):
    def test_timeout_never_retries_a_message(self):
        receiver = Mock()
        receiver.registration.return_value = "token"
        send = Mock()
        with patch("push_trial.time.monotonic", side_effect=[1, 3]):
            result = push_trial.trial(receiver, "demo", "idle", send, 1)
        self.assertFalse(result["received"])
        self.assertIsNone(result["elapsed_ms"])
        self.assertEqual(send.call_count, 1)

    def test_receipt_is_bound_to_trial(self):
        receiver = push_trial.Receiver("test")
        receiver.read = Mock(return_value="a" * 32 + " 100")
        self.assertIsNone(receiver.receipt("b" * 32))
        self.assertEqual(receiver.receipt("a" * 32), 100)

    def test_mismatched_project_stops_before_send(self):
        receiver = push_trial.Receiver("test")
        receiver.read = Mock(return_value="other\n" + "x" * 44)
        send = Mock()
        with self.assertRaises(ValueError):
            push_trial.trial(receiver, "lab", "wake", send, 1)
        send.assert_not_called()

    def test_delivery_does_not_prove_routing_or_expose_registration(self):
        receiver = Mock()
        receiver.registration.return_value = "private-test-token"
        receiver.uptime.side_effect = [120, 250]
        receiver.receipt.return_value = 210
        send = Mock()
        report = push_trial.trial(receiver, "lab", "wake", send, 2)
        self.assertEqual(send.call_count, 1)
        self.assertTrue(report["received"])
        self.assertEqual(report["elapsed_ms"], 90)
        self.assertEqual(report["route"], "unverified")
        self.assertNotIn("private", json.dumps(report))


class RouteTests(unittest.TestCase):
    def summary(self, frames, source=GUEST, start=2, end=5):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "trace.pcap"
            path.write_bytes(pcap(frames))
            return summarize(path, [source], start, end, 3)

    def push(self, port=443, opened=1, name="alt1-mtalk.google.com"):
        f = (GUEST, 4567, "192.0.2.10", port)
        return [(0, TUNNEL_OUT), (opened, tcp(*f)), (opened + .1, seg(*f, "PA", hello(name))),
                (4, seg(*f, "PA", b"x" * 95)), (6, TUNNEL_OUT)]

    def test_preexisting_push_and_post_connect_push(self):
        for port in (443, 5228, 5229, 5230):
            before = self.summary(self.push(port))
            self.assertEqual(before["outbound"]["messaging_tcp_bytes"], 95)
            self.assertEqual(before["outbound"]["messaging_before_payload_frames"], 1)
            after = self.summary(self.push(port, 3.1))
            self.assertEqual(after["outbound"]["messaging_after_payload_frames"], 2)
            self.assertEqual(compare(after, before, False), "direct_messaging_observed")
            for secret in (GUEST, "192.0.2.10", "google.com"):
                self.assertNotIn(secret, json.dumps(after))

    def test_syn_retry_does_not_move_the_socket_past_connect(self):
        frames = self.push()
        frames[2] = (3.2, frames[2][1])
        frames.insert(2, (3.1, frames[1][1]))
        evidence = self.summary(frames)["outbound"]
        self.assertEqual(evidence["messaging_before_payload_frames"], 2)

    def test_truncated_ip_never_supports_clean_access(self):
        bad = self.summary([(0, TUNNEL_OUT), (2.1, TUNNEL_OUT[:-1]), (3, TUNNEL_OUT), (6, TUNNEL_OUT)])
        self.assertEqual(bad["unparsed_frames"], 1)
        self.assertEqual(compare(bad, self.summary(self.push()), True), "inconclusive")

    def test_unrelated_tls_and_tuple_reuse(self):
        self.assertNotIn("messaging_tcp_bytes", self.summary(self.push(name="notmtalk.google.com"))["outbound"])
        frames = self.push()
        frames.insert(3, (3.3, frames[1][1]))
        self.assertNotIn("messaging_tcp_bytes", self.summary(frames)["outbound"])

    def test_missing_or_silent_capture_never_qualifies(self):
        exit_link = self.summary(self.push())
        clean = self.summary([(0, TUNNEL_OUT), (3, TUNNEL_OUT), (6, TUNNEL_OUT)])
        self.assertEqual(compare(clean, exit_link, True), "exit_messaging_observed")
        self.assertEqual(compare(clean, exit_link, False), "inconclusive")
        self.assertEqual(compare(clean, clean, True), "inconclusive")
        wrong = self.summary(self.push(), source="192.0.2.99")
        self.assertEqual(compare(wrong, exit_link, True), "inconclusive")
        clean["bracketed"] = False
        self.assertEqual(compare(clean, exit_link, True), "inconclusive")

    def test_dns_syn_is_not_query(self):
        frames = [(3, tcp(GUEST, 1234, "192.0.2.10", 853)), (4, udp(GUEST, 1234, "192.0.2.1", 53))]
        evidence = self.summary(frames)["outbound"]
        self.assertEqual(evidence["tcp_853_syn"], 1)
        self.assertNotIn("tcp_853_payload_frames", evidence)
        self.assertEqual(evidence["udp_53_payload_frames"], 1)

    def test_v6_physical_direction_and_scope(self):
        packet = struct.pack("!HHHH", 49321, 9, 8, 0)
        src = "2001:db8::10"
        frames = [(3, v6(src, ip, 17, packet, inbound=True))
                  for ip in ("ff02::1", "fe80::2", "2606:4700:4700::1111")]
        frames.append((4, v6("fe80::2", src, 17, packet)))
        out = self.summary(frames, source=src)["outbound"]
        for kind in ("multicast", "link_local", "global"):
            self.assertEqual(out["ipv6_" + kind], 1)


class SocketTests(unittest.TestCase):
    def test_mapped_and_native_endpoints(self):
        self.assertEqual(socket_evidence.endpoint("0000000000000000FFFF00001002000A:01BB"),
                         (GUEST, 443))
        self.assertEqual(socket_evidence.endpoint("B80D0120000000000000000001000000:146C"),
                         ("2001:db8::1", 5228))
        rows = socket_evidence.snapshot("header\n0: 1002000A:01BB 01010101:146C 01 a b c 100 0 909")
        self.assertEqual(rows, {("tcp", GUEST, 443, "1.1.1.1", 5228): (100, 909)})

    def test_ambiguous_and_stale_owner_are_unknown(self):
        lab = Mock()
        lab.sh.return_value = "package:com.google.android.gms uid:100"
        observer = socket_evidence.Observer(lab)
        observer.samples = [(12, {"flow": (100, 5)})]
        self.assertEqual(observer.owner("flow", 13), "play_services_uid")
        self.assertEqual(observer.owner("flow", 17), "unknown")
        observer.samples.append((13, {"flow": (100, 7)}))
        self.assertEqual(observer.owner("flow", 13), "unknown")


class ReportTests(unittest.TestCase):
    def test_live_failure_is_never_upgraded_by_replay(self):
        row = dict(live="fail", strict_replay="pass", complete=True, outbound={})
        self.assertEqual(protection_report.outcome([row]), 1)
        row["live"] = "inconclusive"
        self.assertEqual(protection_report.outcome([row]), 2)
        row["live"] = "pass"
        self.assertEqual(protection_report.outcome([row]), 0)
        row["strict_replay"] = "fail"
        self.assertEqual(protection_report.outcome([row]), 1)
        self.assertEqual(protection_report.outcome([]), 2)

    def test_both_captures_required_and_only_numeric_fields_exported(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root)
            report = {"valid": True, "results": [{"scenario": "control", "result": "pass"},
                      {"scenario": "doze", "result": "pass", "why": ["private"],
                       "functional": {"ok": True}, "elapsed_ms": {"LOST": 2, "EXIT": "private"},
                       "capture": {"capture_start": 1, "capture_end": 4}}]}
            (path / "results.json").write_text(json.dumps(report))
            for name in ("cell", "wifi"):
                (path / f"capture-{name}.pcap").write_bytes(pcap([(0, TUNNEL_OUT), (2, TUNNEL_OUT),
                                                               (5, TUNNEL_OUT)]))
            rows = list(protection_report.report(path))
            self.assertEqual(protection_report.outcome(rows), 0)
            self.assertNotIn("private", json.dumps(rows))
            (path / "capture-cell.pcap").write_bytes(pcap([(0, TUNNEL_OUT), (2, TUNNEL_OUT)]))
            self.assertEqual(protection_report.outcome(list(protection_report.report(path))), 2)
            report["valid"] = False
            (path / "results.json").write_text(json.dumps(report))
            with self.assertRaises(ValueError):
                list(protection_report.report(path))


if __name__ == "__main__":
    unittest.main()
