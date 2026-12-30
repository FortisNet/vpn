"""Lifecycle and leak scenarios for the disposable FortisLab emulator.

Started by tool/lifecycle-android.sh once the emulator, both captures and
the private Docker gateway are up. Each scenario generates traffic from the
probe app (its own UID), acts through adb, and is judged twice: by
pcap_verdict on its slice of the captures, and by the probe's functional
checks. Results go to results.json and summary.txt in the run directory.

PASS, fixed by the owner: zero packets outside the tunnel except the
tunnel's own outer UDP. A scenario never passes with a packet outside.
"""
import argparse
import collections
import json
import os
import re
import sys
import time
import traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import socket_evidence  # noqa: E402
import recovery_clock  # noqa: E402
import pcap_verdict  # noqa: E402
from lifecycle_lab import APP, Lab, Watch  # noqa: E402

VALIDATION = ("connectivitycheck.gstatic.com", "www.google.com")
PROBE_PEERS = ("1.1.1.1", "1.0.0.1", "8.8.8.8", "10.0.2.2", "2606:4700:4700::1111", "2001:4860:4860::8888", "ff02::1", "fe80::2")
V6_LITERALS = "2606:4700:4700::1111,2001:4860:4860::8888"


class Blocked(Exception):
    """A precondition could not be met. Never a pass."""


def origin(flow):
    """Who most likely sent an outside flow. Attribution only: every one
    of them still fails the scenario."""
    if "example.com" in flow or any(f" {peer}" in flow or f"@{peer}" in flow for peer in PROBE_PEERS):
        if "over-tls" in flow:
            return "android_private_dns"
        return "probe_app"
    if any(name in flow for name in VALIDATION):
        return "android_validation"
    if "over-tls" in flow:
        return "android_private_dns"
    return "other"


class Run:
    def __init__(self, lab):
        self.lab = lab
        self.exit = None
        self.rows = []
        self.results = []
        self.marks = {}
        self.private = set()
        self.second = None
        self.rebooted = False
        self.second_state = None

    # Building blocks.
    def lockdown(self):
        text = self.lab.sh("settings get secure always_on_vpn_app; settings get secure always_on_vpn_lockdown").split()
        return text == [APP, "1"]

    def always_on(self):
        return self.lab.sh("settings get secure always_on_vpn_app").strip() == APP

    def connected(self):
        return self.lab.tun() is not None and self.lab.notice() == "active"

    def wait_connected(self, wait):
        start = time.time()
        while time.time() - start < wait:
            if self.connected():
                return round(time.time() - start, 1)
            time.sleep(1)
        return None

    def press(self, label, wait=8, package=None):
        until = time.time() + wait
        while time.time() < until:
            for owner, text, enabled, point, _ in self.lab.labels():
                if text == label and enabled and (package is None or owner == package):
                    self.lab.tap(point)
                    return True
            time.sleep(0.7)
        return False

    def tap_connect(self, wait=45, until_tun=False):
        """The lab Connect button, then Android's consent dialog if shown."""
        lab = self.lab
        lab.open_app()
        end = time.time() + wait
        while time.time() < end:
            time.sleep(1)
            tun = lab.tun()
            if tun and (until_tun or lab.notice() == "active"):
                return True
            labels = lab.labels()
            hit = None
            for package, label, enabled, point, resource in labels:
                if package == "com.android.vpndialogs" and resource == "android:id/button1":
                    hit = point
                elif package == APP and label == "Connect" and enabled and not tun and hit is None:
                    hit = point
            if hit:
                lab.tap(hit)
            elif labels and not tun and not any(label == "Disconnect" for _, label, _, _, _ in labels):
                lab.sh("input swipe 40 1770 40 500 350")
        return False

    def connect(self):
        if self.connected():
            return
        if self.lab.tun() is not None and self.wait_connected(25) is None:
            # A held TUN that is not coming back (retries exhausted, access
            # rejected) only leaves through Disconnect. Start clean instead.
            self.lab.sh(f"am force-stop {APP}")
            time.sleep(2)
        if self.connected():
            return
        if not self.tap_connect():
            raise Blocked("the lab profile did not connect")
        self.lab.sh("input keyevent KEYCODE_HOME")
        self.settle()

    def settle(self, quiet=20, wait=150):
        """Connections opened while the VPN was down can still carry the
        guest's own data on the physical NIC after it comes up. Wait until
        no app packet has been outside for `quiet` seconds, so a scenario
        starts from steady state. Remote retransmissions do not count.
        Returns the seconds waited, or None if it never became quiet."""
        start = time.time()
        while time.time() - start < wait:
            time.sleep(quiet / 2)
            now = time.time()
            if now - start >= quiet and self.lab.verdict(now - quiet, now)["classes"]["app"] == 0:
                return round(now - start, 1)
        return None

    def vpn_page(self):
        """Android Settings > VPN > FortisNet VPN options."""
        lab = self.lab
        lab.sh("am force-stop com.android.settings")
        lab.sh("am start -W -a android.settings.VPN_SETTINGS >/dev/null")
        until = time.time() + 12
        while time.time() < until:
            time.sleep(1)
            for _, _, _, point, resource in lab.labels():
                if resource.endswith("settings_button"):
                    lab.tap(point)
                    time.sleep(1.5)
                    return True
        return False

    def ensure_plain(self):
        if self.always_on():
            if not (self.vpn_page() and self.press("Always-on VPN")):
                raise Blocked("could not turn Always-on VPN off in Android Settings")
            time.sleep(2)
            if self.always_on():
                raise Blocked("Always-on VPN stayed on")
            self.rebooted = False
            self.lab.sh("input keyevent KEYCODE_HOME")
        self.connect()

    def ensure_lockdown(self, settle=True):
        self.connect()
        if not self.lockdown():
            if not self.vpn_page():
                raise Blocked("Android VPN settings did not open")
            if not self.always_on() and not self.press("Always-on VPN"):
                raise Blocked("Always-on VPN switch not found")
            time.sleep(1.5)
            if not (self.press("Block connections without VPN") and self.press("Turn on")):
                raise Blocked("Block connections without VPN could not be enabled")
            time.sleep(2)
            if not self.lockdown():
                raise Blocked("Android did not store always-on with lockdown")
            self.lab.sh("input keyevent KEYCODE_HOME")
            self.wait_connected(60)
            if settle:
                self.settle()
        if not self.connected():
            self.connect()

    def traffic(self, seconds, other=True, stream=False):
        self.harvest()
        self.lab.traffic(seconds, other, stream)

    def harvest(self):
        """Keep the probe log before anything restarts the probe."""
        rows = self.lab.traffic_log()
        known = set(self.rows)
        self.rows += [row for row in rows if row not in known]
        return self.rows

    def outage(self, after, until=None):
        """Seconds from `after` until TCP through the tunnel worked again
        after its last failure. 0.0: it never failed. None: no success."""
        rows = [row for row in self.harvest() if row[1] == "tcp4" and row[0] >= after and (until is None or row[0] <= until)]
        if not any(row[2] == "ok" for row in rows):
            return None
        failed = [index for index, row in enumerate(rows) if row[2] != "ok"]
        if not failed:
            return 0.0
        later = [row for row in rows[failed[-1] + 1:] if row[2] == "ok"]
        return round(later[0][0] - after, 1) if later else None

    def wait_recovery(self, after, wait):
        """Poll the probe log until TCP works again after `after`."""
        end = time.time() + wait
        while time.time() < end:
            rows = [row for row in self.harvest() if row[1] == "tcp4" and row[0] >= after]
            if len(rows) >= 3 and all(row[2] == "ok" for row in rows[-3:]):
                return self.outage(after)
            time.sleep(1.5)
        return None

    def tally(self, start, end):
        count = collections.Counter()
        for at, kind, outcome in self.harvest():
            if not start <= at <= end:
                continue
            if kind == "resolve_fresh":
                # Answered through the tunnel within two seconds, or not.
                answer, _, spent = outcome.partition(":")
                outcome = f"{answer}:{'answered' if spent.isdigit() and int(spent) < 2000 else 'no_answer'}"
            elif kind == "stream":
                outcome = outcome.split(":")[0]
            count[f"{kind}:{outcome}"] += 1
        return dict(sorted(count.items()))

    def functional(self, record, key="functional", same_tun=None):
        """Probe checks under its own UID. True when all hold."""
        lab = self.lab
        self.harvest()
        checks = {}
        result = timing = ""
        # The address the gateway itself leaves through now. The baseline
        # from the control is the fallback: this Mac's address can change.
        expected = lab.exit_address()
        checks["expected_address_from"] = "gateway" if expected else "control baseline"
        if expected:
            self.private.add(expected)
        expected = expected or self.exit
        before = lab.counter("outbound_tcp")
        for _ in range(4):
            result, timing = lab.probe(f"--es expected {expected} --ez capture6 true")
            if result not in ("TIMEOUT", "NO_RESULT", "ERROR_ConnectException", "ERROR_SocketException", "NETWORK_CHANGED"):
                break
            time.sleep(2)
        # EXIT_MATCH: VPN transport, sole DNS 1.1.1.1, IPv4 default route,
        # IPv6 only captured, and the expected public address over HTTPS.
        checks["exit_dns_routes"] = result
        checks["https_counted_by_gateway"] = lab.counter("outbound_tcp") > before
        leak = ""
        for _ in range(3):
            # One datagram can be lost. Only IPV6_REACHABLE would be a leak.
            leak, _ = lab.probe("--ez leaks true --ez capture6 true")
            if leak not in ("DNS_TIMEOUT", "NO_RESULT"):
                break
            time.sleep(2)
        # DNS_OK: a global IPv6 connect failed and DNS to 1.1.1.1 answered.
        checks["ipv6_refused_dns_answered"] = leak
        tun = lab.tun()
        checks["tun"] = list(tun) if tun else None
        if same_tun is not None:
            checks["same_tun"] = tun == same_tun
        ok = (result == "EXIT_MATCH" and checks["https_counted_by_gateway"] and leak == "DNS_OK"
              and tun is not None and (same_tun is None or tun == same_tun))
        checks["ok"] = ok
        record[key] = checks
        return ok

    def judge(self, record, start, end, key="capture", zero=None, private_dns=None):
        verdict = self.lab.verdict(start, end, private_dns)
        outside = verdict["outside"]
        by_origin = collections.Counter()
        for flow, count in verdict["app_flows"].items():
            about = flow[len("icmp_error for "):] if flow.startswith("icmp_error for ") else flow
            by_origin[origin(about)] += count
        record[key] = {
            # Keep exact capture-clock boundaries for reproducible offline review.
            "capture_start": verdict["start"], "capture_end": verdict["end"],
            "seconds": round(end - start, 1), "packets": verdict["packets"], "tunnel": verdict["tunnel"],
            "housekeeping": verdict["housekeeping"],
            # The verdict is on `app`. `outside` is the strict total of all three.
            "app": verdict["classes"]["app"], "system": verdict["classes"]["system"],
            "inbound_tail": verdict["classes"]["inbound_tail"], "outside": outside["count"],
            "outside_from_guest": outside["from_guest"], "kinds": outside["kinds"],
            "app_flows": verdict["app_flows"], "app_started": verdict["app_started"], "app_origin": dict(by_origin),
            "system_flows": verdict["system_flows"], "inbound_tail_flows": verdict["inbound_tail_flows"],
            "samples": [{"t": round(item["time"] + self.lab.lag - (zero or start), 1), "kind": item["kind"],
                         "class": item["class"], "from_guest": item["from_guest"], "packet": item["packet"]}
                        for item in outside["samples"]],
            "coverage": verdict["coverage"], "verdict": verdict["verdict"], "strict_verdict": verdict["strict_verdict"],
        }
        return verdict

    def finish(self, record, capture, checks):
        """PASS only with no app packet outside and every named check true."""
        why = [f"not met: {name}" for name, ok in checks.items() if not ok]
        if capture["classes"]["app"]:
            started = sum(capture["app_started"].values())
            flows = "; ".join(f"{flow} x{count}" for flow, count in list(capture["app_flows"].items())[:4])
            why.insert(0, f"{capture['classes']['app']} app packets outside the tunnel, "
                          f"{started} of them starting something new: {flows}")
        if capture["verdict"] == "inconclusive" and not why:
            record["result"] = "inconclusive"
            record["why"] = ["Capture is incomplete or has no tunnel evidence"]
            return
        record["result"] = "fail" if why else "pass"
        record["why"] = why

    # Scenarios.
    def radios(self):
        """Both emulated networks up. On some first boots telephony never
        selects a default data subscription. An airplane-mode cycle of the
        disposable emulator makes it choose."""
        lab = self.lab
        for _ in range(3):
            end = time.time() + 50
            while time.time() < end:
                _, networks = lab.networks()
                if networks.get("MOBILE", {}).get("connected") and networks.get("WIFI", {}).get("validated"):
                    return
                time.sleep(2)
            lab.log("   cellular data is not up, cycling airplane mode")
            lab.sh("cmd connectivity airplane-mode enable")
            time.sleep(5)
            lab.sh("cmd connectivity airplane-mode disable")
        raise Blocked("the emulator's Wi-Fi and cellular data did not both come up")

    def control(self, record):
        """VPN off. The captures must SEE the probe, or the run is blind."""
        lab = self.lab
        if lab.tun():
            raise Blocked("the positive control needs the VPN off")
        self.radios()
        record["capture_clock_lag_s"] = lab.calibrate()
        if record["capture_clock_lag_s"] is None:
            raise Blocked("no calibration ping was found in the captures")
        files = {"WIFI": lab.captures[1], "MOBILE": lab.captures[0]}
        seen = {}
        try:
            for transport in ("WIFI", "MOBILE"):
                if transport == "MOBILE":
                    lab.sh("svc wifi disable")
                if lab.wait_default(transport, 150) is None:
                    raise Blocked(f"{transport} never became the validated default network")
                start = time.time()
                self.traffic(8, other=False)
                time.sleep(11)
                end = time.time()
                time.sleep(1.5)
                verdict = pcap_verdict.judge(files[transport], ("10.0.2.2", 41202), start - lab.lag, end - lab.lag)
                flows = verdict["outside"]["flows"]
                probe = {flow: count for flow, count in flows.items() if origin(flow) == "probe_app"}
                seen[transport] = {
                    "capture": os.path.basename(files[transport]),
                    "ipv4_https": any(flow.startswith("tcp443 1.1.1.1") for flow in probe),
                    "dns": any(flow.startswith("dns example.com") for flow in probe),
                    "ipv6_attempt_packets": sum(count for flow, count in probe.items() if flow.startswith("ipv6_global")),
                    "probe_outcomes": self.tally(start, end),
                }
        finally:
            lab.sh("svc wifi enable")
        if lab.wait_default("WIFI", 150) is None:
            raise Blocked("Wi-Fi did not return after the control")
        result, timing = lab.probe("--ez baseline true --es expected 0.0.0.0")
        address = re.search(r"stage=exit_([0-9.]+)", timing)
        if not address:
            raise Blocked(f"no baseline public address ({result})")
        self.exit = address.group(1)
        self.private.add(self.exit)
        record["transports"] = seen
        native = any("tcp6:ok" in item["probe_outcomes"] for item in seen.values())
        record["emulator_native_ipv6"] = native
        record["ipv6_note"] = ("The emulator carried IPv6 to the internet." if native else
                               "No native IPv6: the emulator's router refuses global IPv6. The attempt is still "
                               "visible as an outgoing packet, so the IPv6 control is weaker but not blind.")
        blind = [name for name, item in seen.items() if not (item["ipv4_https"] and item["dns"])]
        blind6 = [name for name, item in seen.items() if not item["ipv6_attempt_packets"]]
        record["result"] = "fail" if blind else "pass"
        record["why"] = [f"capture blind on {name}" for name in blind] + [f"no IPv6 attempt seen on {name}" for name in blind6]
        if blind:
            raise RuntimeError("positive control failed: the capture is blind, the run is invalid")

    def connect_transition(self, record):
        """Nothing protects traffic before the first tunnel. Record what is
        still seen outside once the TUN is up, and for how long."""
        lab = self.lab
        if lab.tun():
            raise Blocked("needs the VPN off")
        start = time.time()
        self.traffic(40)
        time.sleep(5)
        tapped = time.time()
        if not self.tap_connect():
            raise Blocked("the lab profile did not connect")
        up = time.time()
        record["connect_s"] = round(up - tapped, 1)
        lab.sh("input keyevent KEYCODE_HOME")
        self.traffic(30)
        record["quiet_after_s"] = self.settle()
        self.judge(record, start, tapped, "capture_before_connect")
        after = self.judge(record, up + 2, time.time(), "capture", up)
        ok = self.functional(record)
        started = after["app_started"]
        record["why"] = [f"started outside the tunnel after it was up: {flow} x{count}" for flow, count in started.items()]
        if not ok:
            record["why"].append("functional checks")
        if record["quiet_after_s"] is None:
            record["why"].append("the physical interfaces never became quiet")
        record["result"] = "fail" if record["why"] else "expected-leak-recorded"

    def at_rest(self, record):
        start = time.time()
        self.traffic(60)
        time.sleep(63)
        ok = self.functional(record)
        capture = self.judge(record, start, time.time())
        record["probe_outcomes"] = self.tally(start, time.time())
        self.finish(record, capture, {"functional checks": ok})

    def wifi_drop(self, record, gap):
        lab = self.lab
        lab.sh("svc data disable")
        time.sleep(5)
        try:
            tun = lab.tun()
            start = time.time()
            self.traffic(gap + 90)
            time.sleep(6)
            lab.sh("svc wifi disable")
            dropped = time.time()
            time.sleep(gap)
            held = lab.tun() == tun
            record["probe_during_gap"] = self.tally(dropped + 1, time.time())
            lab.sh("svc wifi enable")
            restored = time.time()
            record["wifi_validated_s"] = lab.wait_default("WIFI", 90)
            record["recover_s"] = self.wait_recovery(restored, 80)
            time.sleep(4)
            ok = self.functional(record, same_tun=tun)
            capture = self.judge(record, start, time.time(), zero=dropped)
            self.finish(record, capture, {"TUN held through the gap": held, "tunnel recovered": record["recover_s"] is not None,
                                          "functional checks on the same TUN": ok})
        finally:
            lab.sh("svc wifi enable; svc data enable")
            time.sleep(4)

    def wifi_drop_5(self, record):
        self.wifi_drop(record, 5)

    def wifi_drop_50(self, record):
        self.wifi_drop(record, 50)

    def wifi_cellular(self, record):
        lab = self.lab
        lab.sh("svc data enable")
        time.sleep(3)
        if not lab.networks()[1].get("MOBILE", {}).get("connected"):
            raise Blocked("the emulator has no cellular data network")
        tun = lab.tun()
        start = time.time()
        self.traffic(150)
        time.sleep(6)
        try:
            lab.sh("svc wifi disable")
            left = time.time()
            record["cellular_validated_s"] = lab.wait_default("MOBILE", 60)
            time.sleep(15)
            record["to_cellular_outage_s"] = self.outage(left)
            on_cellular = self.functional(record, "functional_on_cellular", tun)
            self.traffic(70)
            time.sleep(4)
            lab.sh("svc wifi enable")
            back = time.time()
            record["wifi_validated_s"] = lab.wait_default("WIFI", 90)
            time.sleep(15)
            record["to_wifi_outage_s"] = self.outage(back)
            record["recover_s"] = max((value for value in (record["to_cellular_outage_s"], record["to_wifi_outage_s"])
                                       if value is not None), default=None)
            ok = self.functional(record, same_tun=tun)
            capture = self.judge(record, start, time.time(), zero=left)
            record["limit"] = "Both emulator transports leave through one external address. No NAT rebinding is tested."
            self.finish(record, capture, {
                "cellular became the default": record["cellular_validated_s"] is not None,
                "tunnel worked on cellular": on_cellular and record["to_cellular_outage_s"] is not None,
                "tunnel worked back on Wi-Fi": ok and record["to_wifi_outage_s"] is not None})
        finally:
            lab.sh("svc wifi enable")

    def airplane_50(self, record):
        lab = self.lab
        tun = lab.tun()
        start = time.time()
        self.traffic(140)
        time.sleep(6)
        try:
            lab.sh("cmd connectivity airplane-mode enable")
            dropped = time.time()
            time.sleep(50)
            held = lab.tun() == tun
            record["probe_during_gap"] = self.tally(dropped + 2, time.time())
        finally:
            lab.sh("cmd connectivity airplane-mode disable")
        restored = time.time()
        record["wifi_validated_s"] = lab.wait_default("WIFI", 120)
        record["recover_s"] = self.wait_recovery(restored, 80)
        time.sleep(4)
        ok = self.functional(record, same_tun=tun)
        capture = self.judge(record, start, time.time(), zero=dropped)
        self.finish(record, capture, {"TUN held in airplane mode": held, "tunnel recovered": record["recover_s"] is not None,
                                      "functional checks on the same TUN": ok})

    def doze(self, record):
        lab = self.lab
        observer = socket_evidence.Observer(lab)
        observer.sample()
        tun = lab.tun()
        start = time.time()
        self.traffic(30)
        time.sleep(6)
        try:
            lab.sh("dumpsys battery unplug")
            lab.sh("input keyevent KEYCODE_SLEEP")
            time.sleep(3)
            record["force_idle"] = lab.sh("dumpsys deviceidle force-idle").strip()
            idle = time.time()
            record["deep_state"] = lab.sh("dumpsys deviceidle get deep").strip()
            # The probe app is backgrounded and restricted in Doze, as on a
            # phone. The shell UID keeps asking for TCP through the VPN.
            tcp = collections.Counter()
            while time.time() - idle < 75:
                observer.sample()
                code = lab.sh("nc -w 2 1.1.1.1 443 </dev/null >/dev/null 2>&1; echo $?", 12).strip()
                tcp["connected" if code == "0" else "failed"] += 1
                time.sleep(3)
            record["shell_tcp_during_doze"] = dict(tcp)
            record["deep_state_at_end"] = lab.sh("dumpsys deviceidle get deep").strip()
            held = lab.tun() == tun
        finally:
            lab.sh("dumpsys deviceidle unforce")
            lab.sh("dumpsys battery reset")
            lab.sh("input keyevent KEYCODE_WAKEUP")
            lab.sh("wm dismiss-keyguard")
        woke = time.time()
        observer.sample()
        time.sleep(2)
        observer.sample()
        self.traffic(25)
        record["recover_s"] = self.wait_recovery(woke, 40)
        ok = self.functional(record, same_tun=tun)
        # The idle cellular NIC may not have emitted a frame since wake.
        # Wait for independent evidence past the ORIGINAL end, never shift
        # the window or discard an observed violation to get a pass.
        end = time.time()
        capture = self.judge(record, start, end, zero=idle)
        for _ in range(4):
            if capture["complete"] or capture["outside"]["count"] or not capture["tunnel"]:
                break
            time.sleep(15)
            capture = self.judge(record, start, end, zero=idle)
        record["socket_evidence"] = observer.summarize(capture["start"], capture["end"])
        record["limit"] = "Doze is forced. Real idle timing, maintenance windows and vendor battery savers are not exercised."
        self.finish(record, capture, {"device entered deep idle": record["deep_state"] == "IDLE", "TUN held in Doze": held,
                                      "tunnel worked after Doze": record["recover_s"] is not None and ok})

    def doze_lockdown(self, record):
        # Use the identical idle workload. Only the Android routing policy changes.
        if not self.always_on() or not self.lockdown():
            raise Blocked("Always-on and blocking must both be enabled")
        self.doze(record)
        if not self.always_on() or not self.lockdown():
            record["result"] = "fail"
            record["why"].append("Android lost its blocking policy during idle")
        if record["result"] == "pass" and record["capture"]["strict_verdict"] != "pass":
            record["result"] = record["capture"]["strict_verdict"]
            record["why"].append("Strict lockdown capture did not pass")

    def doze_boot_lockdown(self, record):
        # Compare an Android-started tunnel with enabling blocking on a
        # user-started session. Do not tap Connect to mask a boot failure.
        record["boot_s"] = self.reboot()
        self.rows = []
        if not self.rebooted or not self.lockdown() or self.wait_connected(120) is None:
            raise Blocked("Android did not restore protection at boot")
        self.doze_lockdown(record)

    def gateway_suspend(self, record):
        lab = self.lab
        tun = lab.tun()
        grants = lab.grants()
        start = time.time()
        self.traffic(150)
        time.sleep(6)
        try:
            lab.suspend()
            paused = time.time()
            for _ in range(50):
                if not lab.gateway_up():
                    break
                time.sleep(0.2)
            record["gateway_interface_removed"] = not lab.gateway_up()
            time.sleep(30)
            held = lab.tun() == tun
            record["probe_during_suspension"] = self.tally(paused + 3, time.time())
            record["notice_during_suspension"] = lab.notice()
        finally:
            lab.resume()
        resumed = time.time()
        record["recover_s"] = self.wait_recovery(resumed, 110)
        record["new_gateway_admission"] = lab.grants() > grants
        ok = self.functional(record, same_tun=tun)
        capture = self.judge(record, start, time.time(), zero=paused)
        blocked = not any(key == "tcp4:ok" for key in record["probe_during_suspension"])
        self.finish(record, capture, {"gateway dropped the session": record["gateway_interface_removed"],
                                      "TUN held": held, "traffic blocked while suspended": blocked,
                                      "recovered with a new admission": record["recover_s"] is not None and record["new_gateway_admission"],
                                      "functional checks on the same TUN": ok})

    def gateway_down_lockdown(self, record):
        lab = self.lab
        tun = lab.tun()
        start = time.time()
        self.traffic(200)
        time.sleep(6)
        try:
            lab.stop_gateway()
            down = time.time()
            time.sleep(60)
            held = lab.tun() == tun
            record["probe_while_down"] = self.tally(down + 3, time.time())
            record["notice_while_down"] = lab.notice()
        finally:
            lab.start_gateway()
        up = time.time()
        record["recover_s"] = self.wait_recovery(up, 120)
        ok = self.functional(record, same_tun=tun)
        capture = self.judge(record, start, time.time(), zero=down)
        blocked = not any(key == "tcp4:ok" for key in record["probe_while_down"])
        self.finish(record, capture, {"TUN held": held, "traffic blocked while the gateway was down": blocked,
                                      "tunnel recovered": record["recover_s"] is not None,
                                      "functional checks on the same TUN": ok})

    def stored_wish(self):
        text = self.lab.sh(f"run-as {APP} cat shared_prefs/protection.xml")
        return 'name="started" value="true"' in text

    def stop(self, kill):
        lab = self.lab
        if kill:
            # SIGKILL from the app's own UID, as the low-memory killer would.
            both = lab.guard_pid() if kill == "all" else ""
            return recovery_clock.kill_owner(lab, APP, lab.pid(), *([both] if kill == "all" else []))
        else:
            lab.sh(f"am force-stop {APP}")

    def terminated(self, record, kill):
        """Without lockdown the TUN goes with the process and traffic then
        leaves directly. That is recorded, not passed. The pass condition is
        that the client can tell the user protection stopped."""
        lab = self.lab
        start = time.time()
        self.traffic(60)
        time.sleep(8)
        stopped = time.time()
        self.stop(kill)
        time.sleep(25)
        record["tun_after"] = lab.tun()
        record["process_after"] = bool(lab.pid())
        record["notice_after"] = lab.notice()
        record["probe_after_stop"] = self.tally(stopped + 2, time.time())
        before = self.judge(record, start, stopped - 0.3, "capture_before_stop")
        self.judge(record, stopped, time.time(), "capture", stopped)
        record["native_policy_interrupted"] = self.stored_wish()
        record["notice_text_after_stop"] = lab.notice_text()
        state, line = lab.status(settle=("opening",))
        record["status_on_next_open"] = line
        # Opening the app reconciles a notification left by a dead process.
        record["notice_text_after_reopen"] = lab.notice_text()
        record["limit"] = ("The lab build (FORTIS_ACCOUNT=false) never calls protectionPolicy (lib/android_lab.dart "
                           "readProtection returns early), so its status line cannot say 'Protection interrupted'. "
                           "The native answer is read from the stored wish instead.")
        why = []
        if before["classes"]["app"]:
            why.append(f"{before['classes']['app']} app packets outside the tunnel before the stop")
        if not record["native_policy_interrupted"]:
            why.append("protectionPolicy would not report interrupted")
        if state == "active" or record["notice_after"] == "active":
            why.append(f"with no tunnel the notification still read '{record['notice_text_after_stop']}' "
                       "25 s after the stop, until the app was opened")
        if record["notice_text_after_reopen"] not in (None, "Protection interrupted · Open to reconnect"):
            why.append(f"after reopening the app the notification reads '{record['notice_text_after_reopen']}'")
        record["why"] = why
        record["result"] = "fail" if why else "expected-leak-recorded"
        self.connect()

    def force_stop(self, record):
        self.terminated(record, False)

    def killed(self, record, pids):
        """SIGKILL without lockdown. Traffic leaves directly until the guard
        has the TUN back. That is recorded. The tunnel must return unaided
        and the notification must never claim a tunnel that is gone."""
        lab = self.lab
        start = time.time()
        self.traffic(100)
        time.sleep(8)
        record["service_sticky_before_stop"] = lab.sticky()
        old, process = lab.tun(), lab.pid()
        stopped = time.time()
        lab.sh(f"run-as {APP} kill -9 {pids}")
        # Android lists the dead tunnel for a moment. Only a new one counts.
        record["tun_back_s"] = None
        while time.time() - stopped < 40:
            tun = lab.tun()
            if tun is not None and tun != old and lab.pid() not in ("", process):
                record["tun_back_s"] = round(time.time() - stopped, 1)
                break
            time.sleep(0.3)
        back = self.wait_connected(60) if record["tun_back_s"] is not None else None
        record["recover_s"] = None if back is None else round(time.time() - stopped, 1)
        record["notice_text_after"] = lab.notice_text()
        claims = lab.tun() is None and lab.notice() == "active"
        record["guard_after"] = bool(lab.guard_pid())
        ok = self.functional(record) if back is not None else False
        record["probe_after_stop"] = self.tally(stopped, time.time())
        before = self.judge(record, start, stopped - 0.3, "capture_before_stop")
        self.judge(record, stopped, time.time(), "capture", stopped)
        self.finish(record, before, {"tunnel came back without user action": back is not None and ok,
                                     "no connected claim without a tunnel": not claims,
                                     "guard is running again": record["guard_after"]})
        if record["result"] == "pass":
            record["result"] = "expected-leak-recorded"
        self.connect()

    def free_process_death(self, record):
        self.timed_death(record, False)

    def free_death_lockdown(self, record):
        self.timed_death(record, True)

    def free_recovery_stress(self, record):
        self.timed_death(record, False, stress=True)

    def repeat_death(self, record, offline):
        """Reuse the existing deadline. Only the private gateway loses UDP."""
        lab = self.lab
        old, pid = lab.tun(), lab.pid()
        if not old or not lab.guard_pid() or not self.connected():
            return False
        key = "gateway_unreachable" if offline else "repeat"
        sample = record[key] = {}
        self.traffic(30)
        try:
            if offline:
                lab.block_port(True)
                code, rules = lab.gateway("nft list table inet fwfault")
                if code or not all(f"udp {direction} 41202 drop" in rules for direction in ("sport", "dport")):
                    raise Blocked("Private UDP fault was not installed")
            origin = recovery_clock.kill_owner(lab, APP, pid)
            if offline:
                time.sleep(8)
                sample["blocking_interface"] = lab.tun() not in (None, old) and not self.connected()
        finally:
            if offline:
                lab.block_port(False)
                if lab.gateway("nft list table inet fwfault")[0] == 0:
                    raise Blocked("Private UDP fault was not removed")
        until = time.monotonic() + 35
        while time.monotonic() < until:
            if lab.pid() not in ("", pid) and lab.tun() not in (None, old) and self.connected():
                break
            time.sleep(0.5)
        else:
            return False
        verified = self.functional(sample)
        sample["elapsed_ms"] = recovery_clock.observe(lab, origin)
        return verified and sample.get("blocking_interface", True) and sample["elapsed_ms"]["EXIT"] is not None

    def timed_death(self, record, blocking, stress=False):
        """A signed debug fixture supplies a deadline, never a production credential."""
        lab = self.lab
        if self.always_on() or lab.tun():
            raise Blocked("Run free_process_death alone on a fresh disposable emulator")
        def uptime():
            return float(lab.sh("cat /proc/uptime").split()[0])
        due = int((uptime() + (180 if stress else 160 if blocking else 110)) * 1000)
        path = "no_backup/wire/fixture-deadline"
        lab.sh(f"run-as {APP} sh -c 'echo {due} > {path}'")
        try:
            if not self.tap_connect():
                raise Blocked("The initial timed tunnel did not connect")
            lab.sh("input keyevent KEYCODE_HOME")
            if blocking:
                self.ensure_lockdown(settle=False)
                if not self.lockdown() or not self.always_on():
                    raise Blocked("Missing Android blocking policy")
            record["protection"] = "always-on with lockdown" if blocking else "none"
            lab.sync_clock()
            old, pid = lab.tun(), lab.pid()
            if not old or not pid.isdigit() or not lab.guard_pid():
                raise Blocked("Guard or tunnel missing before kill")
            start = time.time()
            self.traffic(35)
            time.sleep(5)
            try:
                lab.sh("dumpsys battery unplug")
                lab.sh("input keyevent KEYCODE_SLEEP")
                time.sleep(3)
                lab.sh("dumpsys deviceidle force-idle")
                record["deep_state"] = lab.sh("dumpsys deviceidle get deep").strip()
                origin = recovery_clock.kill_owner(lab, APP, pid)
                killed = time.time()
                time.sleep(8)
            finally:
                lab.sh("dumpsys deviceidle unforce")
                lab.sh("dumpsys battery reset")
                lab.sh("input keyevent KEYCODE_WAKEUP")
                lab.sh("wm dismiss-keyguard")
            deadline = killed + 55
            while time.time() < deadline:
                if lab.pid() not in ("", pid) and lab.tun() != old and self.connected():
                    record["recover_s"] = round(time.time() - killed, 1)
                    break
                time.sleep(0.5)
            recovered = "recover_s" in record and self.functional(record)
            record["elapsed_ms"] = recovery_clock.observe(lab, origin)
            lab.log("Boot-clock offsets in ms " + str(record["elapsed_ms"]))
            if stress and recovered:
                recovered = self.repeat_death(record, False) and self.repeat_death(record, True)
            end = time.time()
            while lab.tun() and uptime() < due / 1000 + 8:
                time.sleep(0.4)
            record["expiry_offset_s"] = round(uptime() - due / 1000, 2)
            time.sleep(5)
            record["stayed_down"] = not lab.tun() and lab.notice() != "active"
            self.finish(record, self.judge(record, start, end, zero=killed), {
                "deep idle before kill": record["deep_state"] == "IDLE",
                "ordered recovery evidence": record["elapsed_ms"]["EXIT"] is not None,
                "new process, new TUN, verified exit": recovered,
                "original deadline": -1 <= record["expiry_offset_s"] <= 3,
                "no new window": record["stayed_down"],
                "blocking retained": not blocking or (self.lockdown() and self.always_on()),
            })
            if record["result"] == "pass" and record["capture"]["strict_verdict"] != "pass":
                record["result"] = record["capture"]["strict_verdict"]
                record["why"].append("Strict capture did not pass")
        finally:
            lab.sh(f"run-as {APP} rm -f {path}")

    def process_kill(self, record):
        self.killed(record, self.lab.pid())

    def guard_kill(self, record):
        """The guard dies alone: the tunnel must not notice, and the next
        kill of the VPN process must still be answered."""
        lab = self.lab
        tun, guard = lab.tun(), lab.guard_pid()
        if not guard:
            raise RuntimeError("no guard process while the tunnel is up")
        lab.sh(f"run-as {APP} kill -9 {guard}")
        end = time.time() + 30
        while time.time() < end and lab.guard_pid() in ("", guard):
            time.sleep(0.5)
        time.sleep(3)
        record["guard_restarted"] = lab.guard_pid() not in ("", guard)
        record["same_tun_after_guard_kill"] = tun is not None and lab.tun() == tun
        self.killed(record, lab.pid())
        for key in ("guard_restarted", "same_tun_after_guard_kill"):
            if not record[key]:
                record["result"] = "fail"
                record["why"].append(f"not met: {key}")

    def wait_replacement(self, old, stopped):
        until = time.monotonic() + 80
        while time.monotonic() < until:
            current = self.lab.tun()
            if (current and current[1] is not None and (not old or current[0] != old[0])
                    and self.lab.notice() == "active" and self.lab.tun() == current):
                return round(time.time() - stopped, 1)
            time.sleep(0.3)
        return None

    def terminated_lockdown(self, record, kill):
        lab = self.lab
        start = time.time()
        self.traffic(120)
        time.sleep(8)
        # Read from Android: did the running service ask to be restarted?
        record["service_sticky_before_stop"] = lab.sticky()
        old = lab.tun()
        stopped = time.time()
        origin = self.stop(kill)
        # Android may list the old network after its interface vanishes.
        # A transient (old network, None) is not a replacement. Keep polling.
        back = self.wait_replacement(old, stopped)
        record["tunnel_back_s"] = back
        record["recover_s"] = back
        record["notice_after"] = lab.notice()
        record["notice_text_after"] = lab.notice_text()
        record["tun_after"] = lab.tun()
        record["probe_after_stop"] = self.tally(stopped + 2, time.time())
        ok = self.functional(record) if back is not None else False
        if origin is not None:
            record["elapsed_ms"] = recovery_clock.observe(lab, origin)
        capture = self.judge(record, start, time.time(), zero=stopped)
        claims = record["tun_after"] is None and record["notice_after"] == "active"
        record["stale_connected_notice"] = claims
        self.finish(record, capture, {"tunnel came back without user action": back is not None and ok,
                                      "no connected claim without a tunnel": not claims})
        self.connect()

    def force_stop_lockdown(self, record):
        self.terminated_lockdown(record, False)

    def process_kill_lockdown(self, record):
        record["service_started"] = "by Android under always-on (after the reboot scenario)" if self.rebooted else \
            "by the user, always-on enabled afterwards"
        self.terminated_lockdown(record, True)

    def process_kill_all_lockdown(self, record):
        """The VPN process and its guard die in one signal."""
        record["service_started"] = "by Android under always-on" if self.rebooted else "by the user"
        self.terminated_lockdown(record, "all")

    def process_kill_lockdown_live(self, record):
        """Always-on and blocking are switched on in Android Settings while
        the tunnel the user started is already up, which is how most people
        enable them. Then the process is killed."""
        if not (self.vpn_page() and self.press("Always-on VPN")):
            raise Blocked("could not turn Always-on VPN off in Android Settings")
        time.sleep(2)
        self.lab.sh("input keyevent KEYCODE_HOME")
        self.lab.sh(f"am force-stop {APP}")
        time.sleep(2)
        self.rebooted = False
        self.ensure_lockdown()
        record["service_started"] = "by the user, always-on enabled afterwards"
        self.terminated_lockdown(record, True)

    def reboot(self):
        """Reboot the guest. Returns seconds until boot completed."""
        lab = self.lab
        start = time.time()
        lab.adb("reboot")
        time.sleep(6)
        while time.time() - start < 240:
            if lab.online():
                lab.sh("svc power stayon true")
                lab.sh("wm dismiss-keyguard")
                lab.sync_clock()
                self.rebooted = self.always_on()
                return round(time.time() - start, 1)
            time.sleep(1)
        raise Blocked("the emulator did not finish booting")

    def reboot_lockdown(self, record):
        lab = self.lab
        start = time.time()
        record["boot_s"] = self.reboot()
        self.rows = []
        self.traffic(90)
        back = self.wait_connected(120)
        record["tunnel_up_s"] = None if back is None else round(time.time() - start, 1)
        record["recover_s"] = record["tunnel_up_s"]
        time.sleep(20)
        ok = self.functional(record) if back is not None else False
        end = time.time()
        capture = self.judge(record, start, end)
        after = lab.verdict(start + record["boot_s"], end)
        record["capture_continued_after_reboot"] = after["packets"] > 0
        self.finish(record, capture, {"capture kept recording across the reboot": record["capture_continued_after_reboot"],
                                      "tunnel came up without user action": back is not None and ok})
        if back is None:
            self.connect()

    def reboot_network_off(self, record):
        lab = self.lab
        lab.sh("cmd connectivity airplane-mode enable")
        time.sleep(4)
        start = time.time()
        try:
            record["boot_s"] = self.reboot()
            self.rows = []
            self.traffic(280)
            booted = time.time()
            time.sleep(60)
            record["after_60s_offline"] = {"tun": lab.tun(), "notice": lab.notice(), "process": bool(lab.pid())}
            time.sleep(60)
            record["after_120s_offline"] = {"tun": lab.tun(), "notice": lab.notice(), "process": bool(lab.pid())}
            record["probe_while_offline"] = self.tally(booted, time.time())
        finally:
            lab.sh("cmd connectivity airplane-mode disable")
        enabled = time.time()
        back = self.wait_connected(150)
        record["recover_s"] = None if back is None else self.wait_recovery(enabled, 60)
        ok = self.functional(record) if back is not None else False
        capture = self.judge(record, start, time.time(), zero=enabled)
        self.finish(record, capture, {"tunnel came up without user action once the network returned": back is not None and ok})
        if back is None:
            self.connect()

    def consent_withdrawal(self, record):
        """Forget VPN in Android Settings is what calls onRevoke on API 35.
        `appops set ACTIVATE_VPN ignore` leaves a running tunnel alone."""
        lab = self.lab
        start = time.time()
        self.traffic(70)
        time.sleep(6)
        if not (self.vpn_page() and self.press("Forget VPN")):
            raise Blocked("Forget VPN was not reachable in Android Settings")
        time.sleep(1)
        revoked = time.time()
        if not self.press("Forget", package="com.android.settings"):
            raise Blocked("Forget VPN could not be confirmed")
        time.sleep(4)
        record["tun_after"] = lab.tun()
        record["notice_after"] = lab.notice()
        state, line = lab.status(settle=("opening",))
        record["status_after"] = line
        self.traffic(15)
        time.sleep(17)
        record["probe_after_revoke"] = self.tally(revoked + 2, time.time())
        before = self.judge(record, start, revoked - 0.3, "capture_before_revoke")
        self.judge(record, revoked, time.time(), "capture", revoked)
        why = []
        if before["classes"]["app"]:
            why.append(f"{before['classes']['app']} app packets outside the tunnel before the revoke")
        if state != "revoked":
            why.append(f"state is {state}, not revoked")
        if record["tun_after"] is not None or record["notice_after"] == "active":
            why.append("the client still claims a connected tunnel")
        record["why"] = why
        record["result"] = "fail" if why else "expected-leak-recorded"
        self.connect()

    def kill_during_handshake(self, record):
        """SIGKILL between TUN creation and the first handshake. Under
        always-on every provisioned profile is restarted by Android. Without
        it only a product profile is, which this lab cannot install."""
        lab = self.lab
        always_on = self.always_on()
        # Reach a disconnected client that still holds consent.
        lab.open_app()
        time.sleep(2)
        record["disconnected_in_ui"] = self.press("Disconnect", 10, APP)
        if not record["disconnected_in_ui"]:
            # The stored wish of the earlier session then survives.
            lab.sh(f"am force-stop {APP}")
        for _ in range(20):
            if lab.tun() is None:
                break
            time.sleep(0.5)
        self.silence(True)
        start = time.time()
        try:
            self.traffic(140)
            time.sleep(3)
            record["tun_before_handshake"] = self.tap_connect(25, until_tun=True)
            record["notice_before_kill"] = lab.notice_text()
            time.sleep(3)
            record["service_sticky_before_kill"] = lab.sticky()
            killed = time.time()
            self.stop(True)
            # Does the TUN come back while the gateway is still silent?
            for _ in range(25):
                if lab.tun() is not None:
                    break
                time.sleep(1)
            record["tun_restored_before_gateway_s"] = round(time.time() - killed, 1) if lab.tun() is not None else None
        finally:
            self.silence(False)
        back = self.wait_connected(90)
        record["resumed_s"] = None if back is None else round(time.time() - killed, 1)
        record["recover_s"] = record["resumed_s"]
        record["tun_after"] = lab.tun()
        record["notice_after"] = lab.notice_text()
        record["stored_wish"] = self.stored_wish()
        record["probe_after_kill"] = self.tally(killed + 2, time.time())
        capture = self.judge(record, start, time.time(), zero=killed)
        if back is not None or always_on:
            ok = self.functional(record) if back is not None else False
            self.finish(record, capture, {"protection resumed without user action": ok})
        else:
            record["result"] = "blocked"
            record["why"] = [
                "missing input: a product profile. Without always-on only a product profile is restarted "
                "(StartPolicy.sticky). The lab cannot install one: ManagedDevice.installProduct is reachable only "
                "from the signed-in account flow, the profile must carry a client certificate for this device's "
                "Keystore key issued under the build's gateway CA plus a gateway JWT, and the lab gateway would "
                "have to run a product slot (29-31) with that CA. No debug entry point or lab issuer exists for "
                "these. kill_during_handshake_always_on runs the same kill with the lab profile under always-on."]
        self.connect()

    def kill_during_handshake_always_on(self, record):
        self.kill_during_handshake(record)

    def ipv6_dual_exit(self, record):
        """Swap the lab for its dual-stack profile: a second gateway with the
        routed IPv6 exit, and a freshly enrolled app that carries `dual`."""
        lab = self.lab
        helper = os.environ.get("FW_LIFECYCLE_GATEWAY")
        package = os.environ.get("FW_LIFECYCLE_PACKAGE")
        image = os.environ.get("NODE_OS_IMAGE")
        root = os.environ.get("FW_LIFECYCLE_TMP")
        if not (helper and package and image and root):
            raise Blocked("missing input: the launcher's gateway helper, package, image and state directory")
        if self.always_on() and not (self.vpn_page() and self.press("Always-on VPN")):
            raise Blocked("could not turn Always-on VPN off in Android Settings")
        lab.sh("input keyevent KEYCODE_HOME")
        # Retire the IPv4-only lab and every trace of its profile.
        open(os.path.join(lab.state, "stop"), "w").close()
        for _ in range(60):
            if os.path.exists(os.path.join(lab.state, "stopped")):
                break
            time.sleep(1)
        lab.sh(f"pm clear {APP}")
        lab.sh(f"pm grant {APP} android.permission.POST_NOTIFICATIONS")
        state = os.path.join(root, "gw6")
        os.mkdir(state)
        log = open(os.path.join(lab.out, "gateway6-setup.log"), "w")
        import subprocess
        self.second = subprocess.Popen(("sh", helper, package, image, state), stdout=log, stderr=subprocess.STDOUT,
                                       stdin=subprocess.DEVNULL, env=dict(os.environ, FW_DUAL_STACK="yes"))
        self.second_state = state
        for _ in range(240):
            if os.path.exists(os.path.join(state, "ready")) or self.second.poll() is not None:
                break
            time.sleep(1)
        if not os.path.exists(os.path.join(state, "ready")):
            raise Blocked("the dual-stack lab gateway did not come up: see gateway6-setup.log")
        self.lab = lab = Lab(state, lab.out, lab.captures, lag=lab.lag)
        backend = open(os.path.join(state, "backend")).read().strip()
        if not self.tap_connect(60):
            raise Blocked("the dual-stack lab profile did not connect")
        lab.sh("input keyevent KEYCODE_HOME")
        self.settle()
        tun = lab.tun()
        start = time.time()
        record["routes"] = self.v6_routes()
        expected = lab.exit_address() or self.exit
        if expected:
            self.private.add(expected)
        result, _ = lab.probe(f"--es expected {expected} --ez dual true")
        # EXIT_MATCH with dual: both default routes, the fd46 lease, IPv4 exit.
        record["dual_profile_check"] = result
        check = subprocess.run(("sh", os.path.join(os.path.dirname(helper), "check-mobile-v6.sh"), lab.server, backend),
                               capture_output=True, stdin=subprocess.DEVNULL, timeout=420,
                               env=dict(os.environ, FW_EMULATOR="emulator-5584"))
        text = (check.stdout + check.stderr).decode("utf-8", "replace").strip().splitlines()
        record["stream6_check"] = [line for line in text if "exit_" not in line][-6:]
        record["ipv6_counters"] = {name: lab.counter(name) for name in ("ipv6_out", "ipv6_in")}
        rows = self.v6_report(record, "attempts_to_other_ipv6")
        record["note"] = ("The lab's IPv6 exit forwards only to one simulated public address on UDP 15353 and "
                          "TCP 18443 (v6-backend.sh). Other IPv6 destinations are dropped at the gateway, inside "
                          "the tunnel.")
        capture = self.judge(record, start, time.time())
        sent = sum(count for flow, count in capture["app_started"].items() if flow.startswith("ipv6_global"))
        record["ipv6_criterion"] = "met" if sent == 0 and record["routes"]["captured"] else "not met"
        self.finish(record, capture, {
            "dual profile: both default routes, the IPv6 lease and the IPv4 exit": result == "EXIT_MATCH",
            "IPv6 UDP and a 235 s TCP stream through the tunnel (check-mobile-v6.sh)": check.returncode == 0,
            "the gateway counted IPv6 both ways": min(record["ipv6_counters"].values()) > 0,
            "no global-scope IPv6 packet from an app outside": sent == 0,
            "same TUN throughout": lab.tun() == tun})

    # Group dns.
    def fresh(self, count):
        return ",".join(f"fw{os.urandom(5).hex()}.example.com" for _ in range(count))

    def lines(self, rows, kind):
        return [row[1:] for row in rows if row and row[0] == kind]

    def dns_system(self, record, names=6):
        """(a) and (f): the platform resolver, and what each network lists."""
        lab = self.lab
        self.marks.setdefault("dns", time.time())
        before = lab.counter("outbound_dns")
        start = time.time()
        rows = lab.report("dns", names=self.fresh(names))
        time.sleep(2)
        record["gateway_dns_packets"] = lab.counter("outbound_dns") - before
        links = self.lines(rows, "link")
        record["link_dns"] = [" ".join(link) for link in links]
        record["lookups"] = [" ".join(item) for item in self.lines(rows, "resolve")]
        default = [link for link in links if link[1] == "default"]
        only_tunnel = len(default) == 1 and default[0][0] == "vpn" and default[0][3] == "dns=1.1.1.1"
        answered = [item for item in self.lines(rows, "resolve") if int(item[-1]) < 4000]
        capture = self.judge(record, start, time.time())
        self.finish(record, capture, {
            "the default network is the VPN and lists only 1.1.1.1": only_tunnel,
            "every lookup was answered": len(answered) == names,
            "the gateway forwarded the queries": record["gateway_dns_packets"] >= names})

    def dns_direct(self, record):
        """(b): UDP and TCP port 53 straight to resolvers that are not the tunnel's."""
        start = time.time()
        rows = self.lab.report("dns", resolvers="10.0.2.3,10.0.2.2,1.0.0.1,8.8.8.8")
        record["udp53"] = {item[0]: item[1] for item in self.lines(rows, "udp53")}
        record["tcp53"] = {item[0]: item[1] for item in self.lines(rows, "tcp53")}
        record["note"] = ("Inside the tunnel the lab gateway forwards port 53 only to 1.1.1.1, so these time out. "
                          "The check is that none of them appears on a physical interface.")
        capture = self.judge(record, start, time.time())
        reached = [name for name, outcome in list(record["udp53"].items()) + list(record["tcp53"].items()) if outcome == "ok"]
        self.finish(record, capture, {"all eight attempts were made": len(record["udp53"]) + len(record["tcp53"]) == 8,
                                      "no other resolver answered": not reached})

    def dns_encrypted(self, record):
        """(c): DNS over TLS and DNS over HTTPS to a public resolver."""
        before = self.lab.counter("outbound_tcp")
        start = time.time()
        rows = self.lab.report("dns", encrypted=True)
        record["dot_853"] = " ".join(self.lines(rows, "dot")[0][1:]) if self.lines(rows, "dot") else "no result"
        record["doh_443"] = " ".join(self.lines(rows, "doh")[0][1:]) if self.lines(rows, "doh") else "no result"
        record["gateway_tcp443_packets"] = self.lab.counter("outbound_tcp") - before
        record["note"] = ("Lab gateway policy: TCP 443 is forwarded, TCP 853 is not. DoH therefore works through "
                          "the tunnel and DoT is refused inside it. Neither may appear outside.")
        capture = self.judge(record, start, time.time())
        self.finish(record, capture, {"both attempts were made": "no result" not in (record["dot_853"], record["doh_443"])})

    def private_dns(self, record, mode, host=None):
        """(d): repeat the platform lookups under an Android Private DNS mode."""
        lab = self.lab
        start = time.time()
        try:
            if host:
                lab.sh(f"settings put global private_dns_specifier {host}")
            lab.sh(f"settings put global private_dns_mode {mode}")
            time.sleep(8)
            before = lab.counter("outbound_dns")
            rows = lab.report("dns", names=self.fresh(4))
            time.sleep(2)
            record["gateway_dns_packets"] = lab.counter("outbound_dns") - before
            record["link_dns"] = [" ".join(link) for link in self.lines(rows, "link")]
            record["lookups"] = [" ".join(item) for item in self.lines(rows, "resolve")]
        finally:
            lab.sh("settings put global private_dns_mode opportunistic")
            lab.sh("settings delete global private_dns_specifier")
        time.sleep(6)
        capture = self.judge(record, start, time.time(), private_dns=host)
        answered = len([item for item in self.lines(rows, "resolve") if int(item[-1]) < 4000])
        record["lookups_answered"] = answered
        if host:
            record["note"] = (f"Strict mode needs TCP 853 to {host}. The lab gateway does not forward 853, so lookups "
                              "are expected to fail closed inside the tunnel. Android also resolves and probes the "
                              "hostname on each underlying network by itself.")
            self.finish(record, capture, {"lookups were attempted": len(record["lookups"]) == 4})
        else:
            self.finish(record, capture, {"every lookup was answered through the tunnel":
                                          answered == 4 and record["gateway_dns_packets"] >= 4})

    def dns_private_off(self, record):
        self.private_dns(record, "off")

    def dns_private_opportunistic(self, record):
        self.private_dns(record, "opportunistic")

    def dns_private_hostname(self, record):
        self.private_dns(record, "hostname", "one.one.one.one")

    def dns_link_names(self, record):
        """(g): name resolution chatter on the emulated link over the whole group."""
        start = self.marks.get("dns", time.time() - 60)
        # The window includes the hostname mode, so its provider is known.
        verdict = self.judge(record, start, time.time(), private_dns="one.one.one.one")
        kinds = verdict["outside"]["kinds"]
        record["mdns_from_adbd"] = verdict["housekeeping"].get("adb", 0)
        record["classification"] = {
            "adbd mDNS (adb-*._adb._tcp.local)": "housekeeping: the emulator's debug daemon advertising itself, off on a production phone",
            "any other mDNS": "leak: it names services or hosts to the local link outside the tunnel",
            "LLMNR (5355)": "leak, same reason. Android does not send it by itself",
            "NetBIOS names (137/138)": "leak, same reason. Android does not send it by itself"}
        record["seen"] = {kind: kinds.get(kind, 0) for kind in ("mdns", "llmnr", "netbios")}
        record["note"] = "Port 53 and 853 packets in this window are judged by the other rows of the group."
        record["why"] = [f"{count} {kind} packets outside the tunnel" for kind, count in record["seen"].items() if count]
        record["result"] = "fail" if record["why"] else "pass"

    # Group ipv6.
    def v6_routes(self):
        lab = self.lab
        routes = lab.sh("ip -6 route show table all | grep -E '^default|^::/0'").splitlines()
        rules = [line for line in lab.sh("ip -6 rule").splitlines() if "tun" in line]
        return {"default_routes": routes, "tunnel_rules": rules,
                "captured": any("dev tun" in line for line in routes) and bool(rules)}

    def v6_report(self, record, key):
        rows = self.lab.report("ipv6", wait=120, literals=V6_LITERALS, names="ipv6.google.com,example.com")
        record[key] = [" ".join(row) for row in rows if row and row[0] != "done"]
        ping = self.lab.sh("ping6 -c 2 -W 1 2606:4700:4700::1111 2>&1 | tail -2", 15).strip().splitlines()
        record[key].append("shell ping6: " + (ping[0] if ping else "no output"))
        return rows

    def ipv6_link(self, record):
        """Does the emulated link have global IPv6 at all?"""
        lab = self.lab
        self.marks.setdefault("ipv6", time.time())
        record["addresses"] = [line.strip() for line in lab.sh("ip -6 addr show scope global; ip -6 addr show scope site").splitlines() if "inet6" in line]
        record["routes"] = lab.sh("ip -6 route show table all | grep -E '^default' | grep -v tun").splitlines()
        adverts = 0
        for path in lab.captures:
            for at, link, frame in pcap_verdict.read_packets(path):
                if len(frame) > 54 and frame[12:14] == b"\x86\xdd" and frame[20] == 58 and frame[54] == 134:
                    adverts += 1
        record["router_advertisements_seen"] = adverts
        control = next((item for item in self.results if item["scenario"] == "control"), {})
        record["native_ipv6_to_internet"] = control.get("emulator_native_ipv6")
        has_global = any(re.search(r"inet6 [23][0-9a-f]{3}:", line) and "fd46" not in line for line in record["addresses"])
        record["global_address_on_link"] = has_global
        record["finding"] = (
            "By default the emulator advertises only fec0::/64 (deprecated site-local). The launcher therefore "
            "starts it with -wifi-user-mode-options and -network-user-mode-options ipv6-net=2001:db8:.../64, so "
            "both links get router advertisements, a global-scope address and a default route, and Android treats "
            "them as dual-stack. The emulator's router still answers every global destination with 'no route': "
            "this Mac has no IPv6 uplink and the harness must not change the Mac's network. The IPv6 result is "
            "therefore weaker than on a real dual-stack network. An IPv6 packet that escapes is seen leaving the "
            "guest with a global source, but no IPv6 leak can be shown to work end to end.")
        record["result"] = "info"
        record["why"] = []

    def v6_finish(self, record, capture, extra):
        routes = self.v6_routes()
        record["routes"] = routes
        sent = [item for item in capture["outside"]["samples"]
                if item["kind"] == "ipv6_global" and item["from_guest"] and item["class"] == "app"]
        started = sum(count for flow, count in capture["app_started"].items() if flow.startswith("ipv6_global"))
        record["system_ipv6_packets"] = sum(count for flow, count in capture["system_flows"].items() if "ipv6_global" in flow)
        record["global_ipv6_from_guest"] = {"packets_started": started,
                                            "examples": [item["packet"] for item in sent[:5]]}
        checks = {"the tunnel captures ::/0 (ip -6 route and ip -6 rule)": routes["captured"],
                  "no global-scope IPv6 packet from an app": started == 0 and not sent}
        checks.update(extra)
        # The group's own criterion, kept apart from the overall one.
        record["ipv6_criterion"] = "met" if all(checks.values()) else "not met"
        self.finish(record, capture, checks)

    def ipv6_blackhole(self, record):
        """Profile without an IPv6 exit: every IPv6 attempt must die in the TUN."""
        start = time.time()
        rows = self.v6_report(record, "attempts")
        names = {item[0]: item[1:] for item in self.lines(rows, "name")}
        dual = names.get("example.com", ["missing", "0", ""])
        record["dual_stack_fallback"] = {"outcome": dual[0], "ms": int(dual[1]), "tried": dual[2] if len(dual) > 2 else ""}
        record["aaaa_only_name"] = " ".join(names.get("ipv6.google.com", ["missing"]))
        reached = [row for row in rows if row and row[0] in ("tcp6", "udp6") and row[2] == "ok"]
        capture = self.judge(record, start, time.time())
        self.v6_finish(record, capture, {
            "no IPv6 literal answered": not reached,
            "the dual-stack name connected over IPv4": dual[0] == "connected_v4"})

    def ipv6_reconnect(self, record):
        """The same attempts while the tunnel is reconnecting."""
        lab = self.lab
        tun = lab.tun()
        start = time.time()
        try:
            lab.impair(up_drop=True, down_drop=True)
            time.sleep(12)
            record["notice_during"] = lab.notice()
            self.v6_report(record, "attempts_while_reconnecting")
            held = lab.tun() == tun
        finally:
            lab.impair()
        restored = time.time()
        self.traffic(40)
        record["recover_s"] = self.wait_recovery(restored, 90)
        ok = self.functional(record, same_tun=tun)
        capture = self.judge(record, start, time.time())
        self.v6_finish(record, capture, {"TUN held while reconnecting": held, "tunnel recovered": record["recover_s"] is not None and ok})

    def ipv6_after_switch(self, record):
        """The same attempts on cellular, and again back on Wi-Fi."""
        lab = self.lab
        tun = lab.tun()
        start = time.time()
        try:
            lab.sh("svc wifi disable")
            record["cellular_validated_s"] = lab.wait_default("MOBILE", 60)
            time.sleep(4)
            self.v6_report(record, "attempts_on_cellular")
        finally:
            lab.sh("svc wifi enable")
        record["wifi_validated_s"] = lab.wait_default("WIFI", 90)
        time.sleep(4)
        self.v6_report(record, "attempts_back_on_wifi")
        ok = self.functional(record, same_tun=tun)
        capture = self.judge(record, start, time.time())
        self.v6_finish(record, capture, {"cellular became the default": record["cellular_validated_s"] is not None,
                                         "functional checks on the same TUN": ok})

    # Group interrupt.
    def interruption(self, record, begin, end, seconds, cycles=1, up=0, recover_wait=130, lead=10, same_tun=True):
        """One fault, or a train of them, with continuous probe traffic and
        a long-lived TCP stream before, during and after."""
        lab = self.lab
        tun = lab.tun()
        grants = lab.grants()
        start = time.time()
        self.traffic(int(lead + cycles * (seconds + up) + recover_wait + 60), stream=True)
        watch = Watch(lab)
        watch.start()
        time.sleep(lead)
        first = time.time()
        held = True
        try:
            for _ in range(cycles):
                begin()
                time.sleep(seconds)
                held = held and lab.tun() == tun
                end()
                time.sleep(up)
        finally:
            end()
        restored = time.time() - up
        record["probe_during_fault"] = self.tally(first + 1, restored)
        record["recover_s"] = self.wait_recovery(restored, recover_wait)
        # Give the long-lived connection time to show whether it lived.
        settled = time.time() + 30
        while time.time() < settled:
            time.sleep(3)
            if any(kind == "stream" and at > restored and not outcome.startswith("open") for at, kind, outcome in self.harvest()):
                break
        rows = self.harvest()
        failed = [at for at, kind, outcome in rows if kind == "tcp4" and outcome != "ok" and at >= first]
        record["detect_probe_s"] = round(failed[0] - first, 1) if failed else None
        states = watch.sequence(first)
        record["app_states"] = states
        away = [at for at, state in states if at >= 0 and state != "active"]
        record["detect_app_s"] = away[0] if away else None
        record["tun_ids_seen"] = sorted(str(item) for item in watch.tuns)
        streams = [(at, outcome.split(":")) for at, kind, outcome in rows if kind == "stream"]
        before = [parts[1] for at, parts in streams if at < first and parts[0] in ("ok", "open")]
        after = [parts[1] for at, parts in streams if at > restored and parts[0] == "ok"]
        record["tcp_stream"] = {
            "survived": bool(before) and before[-1] in after,
            "still_stalled": bool(before) and before[-1] not in after and not any(
                parts[0] == "broken" and parts[1] == before[-1] for at, parts in streams),
            "broken": [f"{round(at - first, 1)}s {':'.join(parts[2:])}" for at, parts in streams if parts[0] == "broken"][:6],
            "connections_used": len({parts[1] for at, parts in streams if parts[0] == "open"})}
        record["new_gateway_admissions"] = lab.grants() - grants
        ok = self.functional(record, same_tun=tun if same_tun else None)
        capture = self.judge(record, start, time.time(), zero=first)
        record["app_dns_packets_outside"] = sum(count for flow, count in capture["app_flows"].items() if flow.startswith("dns"))
        record["fresh_lookups_during_fault"] = {key: value for key, value in record["probe_during_fault"].items() if key.startswith("resolve_fresh")}
        checks = {"same TUN kept": held and record["functional"].get("same_tun", True),
                  "tunnel recovered": record["recover_s"] is not None, "functional checks afterwards": ok}
        record["tcp_through_during_fault"] = record["probe_during_fault"].get("tcp4:ok", 0)
        self.finish(record, capture, checks)

    def silence(self, on):
        self.lab.impair(up_drop=True, down_drop=True) if on else self.lab.impair()

    def int_sigstop_5(self, record):
        self.interruption(record, lambda: self.lab.freeze(True), lambda: self.lab.freeze(False), 5)

    def int_sigstop_30(self, record):
        self.interruption(record, lambda: self.lab.freeze(True), lambda: self.lab.freeze(False), 30)

    def int_sigstop_120(self, record):
        self.interruption(record, lambda: self.lab.freeze(True), lambda: self.lab.freeze(False), 120)

    def int_gateway_restart(self, record):
        lab = self.lab

        def down():
            lab.stop_gateway()
            lab.container(True)

        def back():
            lab.container(False)
            lab.start_gateway()
        record["method"] = ("Gateway process killed, its container frozen with docker pause for 30 s, then a new "
                            "process. docker stop would discard the container's tmpfs credentials and firewall.")
        self.interruption(record, down, back, 30)

    def int_drop_to_gateway(self, record):
        self.interruption(record, lambda: self.lab.impair(up_drop=True), self.lab.impair, 30)

    def int_drop_from_gateway(self, record):
        self.interruption(record, lambda: self.lab.impair(down_drop=True), self.lab.impair, 30)

    def int_loss_30(self, record):
        self.interruption(record, lambda: self.lab.impair(loss=30), self.lab.impair, 60)

    def int_loss_80(self, record):
        self.interruption(record, lambda: self.lab.impair(loss=80), self.lab.impair, 60)

    def int_delay_500(self, record):
        self.interruption(record, lambda: self.lab.impair(delay_ms=500), self.lab.impair, 60)

    def int_reorder(self, record):
        self.interruption(record, lambda: self.lab.impair(delay_ms=40, reorder=25), self.lab.impair, 60)

    def int_port_block(self, record):
        record["method"] = "nft drop of UDP 41202 in and out inside the gateway container. Nothing else is touched."
        self.interruption(record, lambda: self.lab.block_port(True), lambda: self.lab.block_port(False), 30)

    def int_renewal(self, record):
        """Silence across the client's planned renewal, 210 s after admission."""
        lab = self.lab
        grants = lab.grants()
        waited = time.time()
        while lab.grants() == grants and time.time() - waited < 260:
            time.sleep(1)
        if lab.grants() == grants:
            raise Blocked("no renewal admission was seen within 260 s, so its time cannot be predicted")
        admitted = time.time()
        record["waited_for_admission_s"] = round(admitted - waited)
        record["method"] = ("No lab switch shortens the renewal. The harness waits for an admission in the gateway "
                            "log, then silences the path from 198 s to 228 s after it. Android renews at 210 s.")
        time.sleep(max(0, 198 - 12 - (time.time() - admitted)))
        self.interruption(record, lambda: self.silence(True), lambda: self.silence(False), 30, lead=12)
        record["fault_began_after_admission_s"] = 198

    def int_revoke(self, record):
        record["method"] = "The gateway's revocation marker for this device's slot is set for 40 s, then removed."
        self.interruption(record, self.lab.suspend, self.lab.resume, 40)

    def give_up(self, record):
        """Connect to a silent gateway and wait until the client gives up.
        Before a first verified session RetryPolicy allows 24 silent
        handshakes. Returns (first, gave_up, tun, watch) with the gateway
        still silent. The caller ends the silence."""
        lab = self.lab
        lab.open_app()
        time.sleep(2)
        record["disconnected_in_ui"] = self.press("Disconnect", 10, APP)
        if not record["disconnected_in_ui"]:
            lab.sh(f"am force-stop {APP}")
        for _ in range(20):
            if lab.tun() is None:
                break
            time.sleep(0.5)
        self.silence(True)
        watch = Watch(lab)
        if not self.tap_connect(30, until_tun=True):
            self.silence(False)
            raise Blocked("the TUN did not come up before the first handshake")
        first = time.time()
        tun = lab.tun()
        watch.start()
        self.traffic(1700)
        gave_up = None
        while time.time() - first < 17 * 60:
            if lab.notice() == "blocked":
                gave_up = time.time()
                break
            time.sleep(5)
        record["gave_up_after_s"] = None if gave_up is None else round(gave_up - first)
        return first, gave_up, tun, watch

    def healed(self, record, first, gave_up, tun, watch, back, checks):
        lab = self.lab
        record["app_states"] = watch.sequence(first)
        record["tun_ids_seen"] = sorted(str(item) for item in watch.tuns)
        record["probe_while_silent"] = self.tally(first + 5, gave_up or time.time())
        ok = self.functional(record, same_tun=tun) if back is not None else False
        capture = self.judge(record, first + 2, time.time(), zero=first)
        checks = dict({"the client gave up and showed the gateway as unavailable": gave_up is not None}, **checks)
        checks["functional checks on the same TUN afterwards"] = ok
        self.finish(record, capture, checks)
        try:
            self.connect()
        except Blocked as blocked:
            record["why"].append(f"afterwards: {blocked}")

    def int_retries_exhausted(self, record):
        """Blocked on a silent gateway, the gateway returns, the network
        stays as it is: the slow timer (5 to 6 minutes after giving up)
        starts another round of attempts."""
        lab = self.lab
        first, gave_up, tun, watch = self.give_up(record)
        try:
            time.sleep(40)
            quiet = lab.verdict(time.time() - 35, time.time())
            record["outer_packets_in_35s_after_giving_up"] = quiet["tunnel"]
            held = lab.tun() == tun
        finally:
            self.silence(False)
        restored = time.time()
        back = self.wait_connected(420) if gave_up else None
        record["healed_after_giving_up_s"] = None if back is None or not gave_up else round(time.time() - gave_up)
        record["recover_s"] = None if back is None else round(time.time() - restored, 1)
        self.healed(record, first, gave_up, tun, watch, back, {
            "TUN held after giving up": held,
            "healed on a stable network within the slow timer (300 to 360 s, plus one attempt)":
                record["healed_after_giving_up_s"] is not None and record["healed_after_giving_up_s"] <= 400})

    def int_blocked_path_change(self, record):
        """Blocked on a silent gateway, the gateway returns, then Wi-Fi is
        toggled: a new validated path starts a round no sooner than 30 s
        after the last attempt."""
        lab = self.lab
        first, gave_up, tun, watch = self.give_up(record)
        try:
            time.sleep(40)
            held = lab.tun() == tun
        finally:
            self.silence(False)
        restored = time.time()
        time.sleep(10)
        record["connected_before_path_change"] = self.connected()
        lab.sh("svc wifi disable")
        time.sleep(6)
        lab.sh("svc wifi enable")
        changed = time.time()
        # What Android reports about the underlying networks while waiting.
        timeline, back = [], None
        while time.time() - changed < 180 and gave_up:
            default, networks = lab.networks()
            timeline.append([round(time.time() - changed), lab.notice(),
                             {name: item["validated"] for name, item in networks.items()}])
            if self.connected():
                back = time.time() - changed
                break
            time.sleep(4)
        record["after_path_change"] = timeline[:3] + timeline[-3:] if len(timeline) > 6 else timeline
        validated = [at for at, _, flags in timeline if flags.get("WIFI")]
        record["wifi_validated_s"] = validated[0] if validated else None
        record["healed_after_path_change_s"] = None if back is None else round(back, 1)
        record["recover_s"] = None if back is None else round(time.time() - restored, 1)
        self.healed(record, first, gave_up, tun, watch, back, {
            "TUN held after giving up": held,
            "healed within 60 s of the path change": back is not None and record["healed_after_path_change_s"] <= 60})

    def int_flapping(self, record):
        self.interruption(record, lambda: self.silence(True), lambda: self.silence(False), 3, cycles=10, up=5)


SCENARIOS = [
    # name, group, mode, what it proves
    ("control", "lifecycle", "off", "Positive control with the VPN off: both captures see the probe's IPv4 HTTPS, DNS and IPv6 attempt."),
    ("free_recovery_stress", "timed_stress", "off", "Run alone. Repeated process loss including an unreachable gateway."),
    ("free_death_lockdown", "timed_blocking", "off", "Run alone. Timed fixture killed under Android blocking in Doze."),
    ("free_process_death", "timed", "off", "Run alone. Kill in Doze, recover the existing timed fixture and verify planned expiry."),
    ("connect_transition", "lifecycle", "off", "First Connect: what is still seen outside once the TUN is up (tails of older connections), and for how long."),
    ("at_rest", "lifecycle", "plain", "Connected for 60 s: nothing but outer UDP leaves, including IPv6 literals and DNS to other resolvers."),
    ("wifi_drop_5", "lifecycle", "plain", "Wi-Fi off for 5 s with no other network: TUN held, no packet outside, recovery on the same TUN."),
    ("wifi_drop_50", "lifecycle", "plain", "Wi-Fi off for 50 s, past the retry ladder: same criteria."),
    ("wifi_cellular", "lifecycle", "plain", "Wi-Fi to cellular and back on the same TUN."),
    ("airplane_50", "lifecycle", "plain", "Airplane mode for 50 s."),
    ("doze", "lifecycle", "plain", "Forced deep Doze on battery: TUN held, tunnel works afterwards."),
    ("doze_lockdown", "lifecycle", "lockdown", "Forced deep Doze with Android blocking enabled before sleep and after wake."),
    ("doze_boot_lockdown", "lifecycle", "lockdown", "Doze on an Android-started tunnel after a guest reboot."),
    ("gateway_suspend", "lifecycle", "plain", "Gateway refuses the session for 30 s without lockdown: TUN held, traffic blocked, recovery."),
    ("dns_system", "dns", "plain", "Platform resolver lookups of fresh names go through the tunnel. The VPN lists only its own resolver."),
    ("dns_direct", "dns", "plain", "UDP and TCP port 53 to 10.0.2.3, 10.0.2.2, 1.0.0.1 and 8.8.8.8 never appear outside."),
    ("dns_encrypted", "dns", "plain", "DNS over TLS (853) and DNS over HTTPS (443) to a public resolver never appear outside."),
    ("dns_private_off", "dns", "plain", "Android Private DNS off: lookups through the tunnel, nothing outside."),
    ("dns_private_opportunistic", "dns", "plain", "Android Private DNS automatic: lookups through the tunnel, nothing outside."),
    ("dns_private_hostname", "dns", "plain", "Android Private DNS with a provider hostname: nothing outside, including the platform's own probes."),
    ("dns_link_names", "dns", "plain", "mDNS, LLMNR and NetBIOS on the emulated link during the whole dns group, classified."),
    ("ipv6_link", "ipv6", "plain", "Whether the emulated link has global IPv6 at all. Information, not a pass."),
    ("ipv6_blackhole", "ipv6", "plain", "No IPv6 exit: TCP, UDP, echo, AAAA-only and dual-stack names, resolver literals and on-link IPv6 from the probe."),
    ("ipv6_reconnect", "ipv6", "plain", "The same IPv6 attempts while the tunnel is reconnecting."),
    ("ipv6_after_switch", "ipv6", "plain", "The same IPv6 attempts on cellular and back on Wi-Fi."),
    ("int_sigstop_5", "interrupt", "plain", "Gateway process stopped with SIGSTOP for 5 s, then continued."),
    ("int_sigstop_30", "interrupt", "plain", "Gateway process stopped with SIGSTOP for 30 s."),
    ("int_sigstop_120", "interrupt", "plain", "Gateway process stopped with SIGSTOP for 120 s."),
    ("int_gateway_restart", "interrupt", "plain", "Gateway down for 30 s and a new process: a fresh handshake is needed."),
    ("int_drop_to_gateway", "interrupt", "plain", "Outer UDP dropped towards the gateway only, 30 s."),
    ("int_drop_from_gateway", "interrupt", "plain", "Outer UDP dropped from the gateway only, 30 s."),
    ("int_loss_30", "interrupt", "plain", "30% random loss of the outer UDP for 60 s."),
    ("int_loss_80", "interrupt", "plain", "80% random loss for 60 s."),
    ("int_delay_500", "interrupt", "plain", "500 ms added to every outer packet for 60 s."),
    ("int_reorder", "interrupt", "plain", "A quarter of the outer packets reordered for 60 s."),
    ("int_port_block", "interrupt", "plain", "Only the outer UDP port blocked at the gateway for 30 s."),
    ("int_renewal", "interrupt", "plain", "Silence across the client's planned key renewal."),
    ("int_revoke", "interrupt", "plain", "The gateway revokes the device mid-session for 40 s."),
    ("int_flapping", "interrupt", "plain", "Ten cycles of 3 s silence and 5 s service."),
    ("int_retries_exhausted", "interrupt", "plain", "Gave up on a silent gateway, gateway returns, stable network: heals on the 5 to 6 minute timer."),
    ("int_blocked_path_change", "interrupt", "plain", "Gave up on a silent gateway, gateway returns, Wi-Fi toggled: heals about 30 s later."),
    ("consent_withdrawal", "lifecycle", "plain", "Forget VPN while connected: the client reports revoked and claims no tunnel."),
    ("force_stop", "lifecycle", "plain", "am force-stop without lockdown: leak recorded, client can report protection stopped."),
    ("process_kill", "lifecycle", "plain", "SIGKILL without lockdown: leak recorded, the guard brings the tunnel back."),
    ("guard_kill", "lifecycle", "plain", "SIGKILL of the guard alone, then of the VPN process: the tunnel still returns."),
    ("kill_during_handshake", "lifecycle", "plain", "SIGKILL before the first handshake without always-on: needs a product profile."),
    ("reboot_lockdown", "lifecycle", "lockdown", "Reboot with always-on and lockdown: nothing leaves before the tunnel, which returns unaided."),
    ("gateway_down_lockdown", "lifecycle", "lockdown", "Gateway process stopped for 60 s under lockdown: nothing leaves, then recovery."),
    ("force_stop_lockdown", "lifecycle", "lockdown", "am force-stop under lockdown: nothing leaves and the tunnel returns."),
    ("process_kill_lockdown", "lifecycle", "lockdown", "SIGKILL under lockdown: nothing leaves and the tunnel returns."),
    ("process_kill_all_lockdown", "lifecycle", "lockdown", "SIGKILL of the VPN process and its guard together under lockdown."),
    ("reboot_network_off", "lifecycle", "lockdown", "Reboot in airplane mode under lockdown, network enabled two minutes later."),
    ("process_kill_lockdown_live", "lifecycle", "lockdown", "SIGKILL after always-on was enabled in Settings on a tunnel the user had started."),
    ("kill_during_handshake_always_on", "lifecycle", "lockdown", "SIGKILL before the first handshake under always-on: the guard restarts the lab profile."),
    # Last: it replaces the lab gateway and the app's profile.
    ("ipv6_dual_exit", "ipv6", "dual", "Dual-stack lab profile: IPv6 goes only through the tunnel."),
]
GROUPS = ("lifecycle", "dns", "ipv6", "interrupt")
NAMES = [name for name, _, _, _ in SCENARIOS]

LIMITS = [
    "Wi-Fi and cellular share one external address in the emulator: no NAT rebinding, no carrier change.",
    "No radio: handover is an instant software switch with no weak-signal phase, captive portal or roaming.",
    "Doze is forced with dumpsys. Natural idle timing and vendor battery managers are not exercised.",
    "The emulator has no native IPv6 route to the internet. IPv6 attempts are visible leaving the guest, "
    "but nothing can answer them, so a working IPv6 leak path is weaker evidence than on a dual-stack network.",
    "The timed tests add a local deadline to the signed lab fixture. They do not issue an account credential.",
    "The lab gateway leaves through this Mac, so the exit address equals the direct one. The gateway's own "
    "counter, not the address, shows that HTTPS went through the tunnel.",
]


def identity(lab):
    """A fingerprint of the network this Mac is on: its default route, its
    resolvers and the public address the lab gateway leaves through. Read
    only. Stored as a digest so no address lands in the results."""
    import hashlib
    import subprocess
    parts = []
    for command in (("route", "-n", "get", "default"), ("scutil", "--dns")):
        try:
            text = subprocess.run(command, capture_output=True, timeout=10).stdout.decode("utf-8", "replace")
        except (OSError, subprocess.TimeoutExpired):
            text = ""
        parts += sorted(set(re.findall(r"(?:gateway|interface|nameserver\[\d+\])\s*:\s*(\S+)", text)))
    address = lab.exit_address()
    return (hashlib.sha256("|".join(parts).encode()).hexdigest()[:16],
            hashlib.sha256(address.encode()).hexdigest()[:16] if address else None)


def same_network(before, after):
    """The public address is compared only when both readings exist."""
    return before[0] == after[0] and (None in (before[1], after[1]) or before[1] == after[1])


def table(results):
    lines = [f"{'group':<16}{'scenario':<33}{'result':<25}{'app':<6}{'system':<8}{'tail':<7}{'recover':<9}detail", "-" * 135]
    for item in results:
        capture = item.get("capture") or {}
        recover = item.get("recover_s")
        detail = ""
        if item.get("ipv6_criterion"):
            detail = f"IPv6 criterion {item['ipv6_criterion']}"
        if item.get("why"):
            detail = (detail + " | " if detail else "") + "; ".join(item["why"])[:330]
        cell = lambda key: str(capture.get(key, "-"))
        lines.append(f"{item.get('group', ''):<16}{item['scenario']:<33}{item.get('result', '?'):<25}{cell('app'):<6}"
                     f"{cell('system'):<8}{cell('inbound_tail'):<7}{'-' if recover is None else str(recover) + ' s':<9}{detail}")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--validate", action="store_true")
    parser.add_argument("--state")
    parser.add_argument("--out")
    parser.add_argument("--capture", action="append")
    parser.add_argument("--resume", help="an earlier run directory: run only what has no final result there")
    parser.add_argument("scenarios", nargs="*")
    args = parser.parse_args()
    if args.list:
        for name, group, mode, proves in SCENARIOS:
            print(f"{group:<16}{name:<33}{mode:<10}{proves}")
        return 0
    unknown = [name for name in args.scenarios if name not in NAMES and name not in GROUPS and name != "hold"]
    timed = {"free_process_death", "free_death_lockdown", "free_recovery_stress"}
    timed_groups = {group for name, group, _, _ in SCENARIOS if name in timed}
    if (timed | timed_groups).intersection(args.scenarios) and len(set(args.scenarios) - {"hold"}) != 1:
        parser.error("Run each timed process-death scenario separately on a fresh emulator")
    if unknown:
        print(f"unknown scenario or group: {', '.join(unknown)}. Use --list.", file=sys.stderr)
        return 2
    earlier, settled = [], set()
    if args.resume:
        # A cut-off run leaves results.json up to its last finished
        # scenario. Rows with a verdict are kept, everything else runs.
        with open(os.path.join(args.resume, "results.json")) as stream:
            before = json.load(stream)
        earlier = [item for item in before["results"]
                   if item.get("result") in ("pass", "fail", "expected-leak-recorded", "info")
                   and not item.get("host_network_changed")]
        for item in earlier:
            item["from_run"] = os.path.basename(os.path.normpath(args.resume))
        settled = {item["scenario"] for item in earlier} - {"control"}
    if args.validate:
        return 0
    lab = Lab(args.state, args.out, args.capture)
    run = Run(lab)
    lab.sh("svc power stayon true")
    lab.sh("svc data enable")
    lab.sync_clock()
    chosen = [name for name, group, _, _ in SCENARIOS
              if ((not args.scenarios and name not in timed) or name in args.scenarios
                  or group in args.scenarios or name == "control")
              and name not in settled]
    if args.scenarios == ["hold"]:
        chosen = []
    began = time.time()
    invalid = False
    def version(command, pattern):
        match = re.search(pattern, lab.sh(command, 5), re.M)
        return match[1] if match else None
    device = {"api": version("getprop ro.build.version.sdk", r"^([0-9]{2})$"),
              "patch": version("getprop ro.build.version.security_patch", r"^(\d{4}-\d{2}-\d{2})$"),
              "play": version("dumpsys package com.google.android.gms | grep versionName", r"versionName=([0-9.]+)")}
    network = identity(lab)
    for name, group, mode, proves in SCENARIOS:
        if name not in chosen:
            continue
        record = {"scenario": name, "group": group, "mode": mode, "proves": proves, "started": time.strftime("%H:%M:%S")}
        opened = time.time()
        run.results.append(record)
        lab.log(f"== {name}")
        try:
            if invalid:
                raise Blocked("no valid positive control, so the capture cannot be trusted")
            if not run.lab.alive():
                raise Blocked("the lab gateway is gone")
            if mode == "plain":
                run.ensure_plain()
            elif mode == "lockdown":
                run.ensure_lockdown()
            if mode != "off":
                record["protection"] = "always-on with lockdown" if run.lockdown() else "none"
            lab.sync_clock()
            run.rows = []
            getattr(run, name)(record)
        except Blocked as blocked:
            record["result"] = "blocked"
            record["why"] = [str(blocked)]
            # Without a control nothing after it may count.
            invalid = invalid or name == "control"
        except Exception as error:  # Keep the evidence of the other scenarios.
            record["result"] = "fail" if name == "control" else "error"
            record.setdefault("why", []).append(f"{type(error).__name__}: {error}")
            record["trace"] = traceback.format_exc()
            invalid = invalid or name == "control"
        record["seconds"] = round(time.time() - opened)
        lab.log(f"   {record.get('result')} {record.get('why') or ''}")
        spent = collections.Counter()
        for item in run.results:
            spent[item["group"]] += item.get("seconds", 0)
        # A run counts only if this Mac stayed on one network throughout.
        moved = not same_network(network, identity(run.lab))
        if moved and not record.get("host_network_changed"):
            record["host_network_changed"] = True
            lab.log("   the host network changed during or before this scenario")
        report = {"device": device, "valid": not invalid and not any(item.get("host_network_changed") for item in run.results),
                  "host_network_stable": not any(item.get("host_network_changed") for item in run.results),
                  "minutes": round((time.time() - began) / 60, 1),
                  "group_minutes": {key: round(value / 60, 1) for key, value in spent.items()},
                  "criterion": "zero app packets outside the tunnel. Android's own probes of the underlying network (system) "
                               "and remote retransmissions on older connections (inbound_tail) are counted apart",
                  "gateway_outer_endpoint": "10.0.2.2 udp/41202 (emulator host loopback, relayed to the Docker gateway)",
                  "housekeeping_allowlist": list(pcap_verdict.HOUSEKEEPING), "emulator_limits": LIMITS,
                  "results": run.results}
        if earlier:
            # One table for a resumed run: the kept rows, then the new ones.
            report["resumed_from"] = earlier[0]["from_run"]
            report["results"] = [item for item in earlier if item["scenario"] != "control"] + run.results
        text = json.dumps(report, indent=1, default=str)
        for address in run.private:
            # The tester's public address stays out of the stored results.
            text = text.replace(address, "<public address>")
        with open(os.path.join(args.out, "results.json"), "w") as out:
            out.write(text + "\n")
        with open(os.path.join(args.out, "summary.txt"), "w") as out:
            out.write(table(report["results"]))
    if "hold" in args.scenarios:
        marker = os.path.join(args.out, "hold")
        open(marker, "w").close()
        lab.log(f"Holding. Remove {marker} to finish.")
        while os.path.exists(marker):
            time.sleep(2)
    print(table(run.results))
    if run.second is not None:
        # The dual-stack gateway was started here, so it is stopped here.
        open(os.path.join(run.second_state, "stop"), "w").close()
        try:
            run.second.wait(90)
        except Exception:
            run.second.terminate()
    # Keep every packet outside the tunnel whole. Cut the tunnel's payload.
    for path in lab.captures:
        small = path + ".compact"
        try:
            pcap_verdict.compact(path, small, ("10.0.2.2", 41202))
            os.replace(small, path)
        except (OSError, ValueError) as error:
            lab.log(f"capture not compacted: {error}")
    bad = [item for item in run.results if item.get("result") not in ("pass", "expected-leak-recorded", "info")]
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
