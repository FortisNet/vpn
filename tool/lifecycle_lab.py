"""Device, gateway and capture access for tool/lifecycle_scenarios.py.

Every adb call names the disposable emulator. Every gateway call goes to the
one Docker container started by node-os/tools/fortiswire/lifecycle-gateway.sh.
"""
import json
import os
import re
import subprocess
import threading
import time
from xml.etree import ElementTree

import pcap_verdict

SERIAL = "emulator-5584"
APP = "io.fortisnet.vpn"
PROBE = "io.fortisnet.probe"
GATEWAY = ("10.0.2.2", 41202)
# What the emulated networks hand out: DHCP on both, and the router
# advertisement of each documentation prefix the launcher sets.
RESOLVERS = ("10.0.2.3", "fec0::3", "2001:db8:5584::3", "2001:db8:5585::3")

# Status lines from lib/tunnel_status.dart, mapped to the native state.
STATUS = {
    "HTTPS verified": "active",
    "Tunnel open · HTTPS failed": "active",
    "Checking example.com…": "active",
    "Authenticating gateway…": "opening",
    "Reconnecting · VPN traffic paused": "reconnecting",
    "Service unreachable · Retrying · VPN traffic paused": "networkRetry",
    "Gateway lost · VPN traffic paused": "blocked",
    "Access denied · VPN traffic paused": "accessRejected",
    "Verification failed · VPN traffic paused": "invalidCredentials",
    "Protection interrupted · Reconnect": "interrupted",
    "Protection turned off by Android or another VPN app · Reconnect": "revoked",
    "Waiting for Android permission": "permission",
    "VPN permission denied": "denied",
    "Tunnel unavailable": "failed",
    "Disconnected": "down",
}
# Foreground notice from FortisService.onStartCommand.
NOTICE = {
    "Tunnel connected · Open to check protection": "active",
    "Tunnel connected · Android blocking enabled": "active",
    "Protection interrupted · Open to reconnect": "interrupted",
    "Access needs attention · Traffic paused": "rejected",
    "Gateway unavailable · Traffic paused": "blocked",
    "Reconnecting · Traffic paused": "reconnecting",
    "Checking connection…": "opening",
    "Connecting…": "opening",
}


class Lab:
    def __init__(self, state, out, captures, lag=0.0):
        self.state = state
        self.out = out
        self.captures = captures
        self.server = open(os.path.join(state, "server")).read().strip()
        self.client = open(os.path.join(state, "client")).read().strip()
        self.command = open(os.path.join(state, "gateway-command")).read().strip()
        self.skew = 0.0
        self.lag = lag
        self.journal = open(os.path.join(out, "run.log"), "a")

    def log(self, text):
        line = f"{time.strftime('%H:%M:%S')} {text}"
        print(line, flush=True)
        self.journal.write(line + "\n")
        self.journal.flush()

    # Device.
    def adb(self, *args, timeout=40):
        try:
            done = subprocess.run(("adb", "-s", SERIAL) + args, capture_output=True, timeout=timeout,
                                  stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            return ""
        return done.stdout.decode("utf-8", "replace").replace("\r", "")

    def sh(self, command, timeout=40):
        return self.adb("shell", command, timeout=timeout)

    def online(self):
        return self.sh("getprop sys.boot_completed", 8).strip() == "1"

    def sync_clock(self):
        """Device wall clock minus host wall clock, for the probe's log."""
        before = time.time()
        text = self.sh("date +%s%N").strip()
        after = time.time()
        if text.isdigit():
            self.skew = int(text) / 1e9 - (before + after) / 2

    def labels(self):
        """Visible (package, label, enabled, centre) from the accessibility tree."""
        # The dump fails while a live chart keeps the UI busy. Never reuse an old file.
        self.sh("rm -f /sdcard/lifecycle.xml; uiautomator dump /sdcard/lifecycle.xml >/dev/null 2>&1", 25)
        text = self.adb("exec-out", "cat", "/sdcard/lifecycle.xml", timeout=15)
        found = []
        if not text.startswith("<?xml"):
            return found
        try:
            for node in ElementTree.fromstring(text).iter("node"):
                label = node.get("content-desc") or node.get("text")
                if not label:
                    continue
                x, y, right, bottom = map(int, re.findall(r"\d+", node.get("bounds")))
                found.append((node.get("package"), label, node.get("enabled") == "true",
                              ((x + right) // 2, (y + bottom) // 2), node.get("resource-id")))
        except ElementTree.ParseError:
            pass
        return found

    def open_app(self):
        self.sh(f"am start -W -n {APP}/.MainActivity >/dev/null")

    def tap(self, point):
        self.sh(f"input tap {point[0]} {point[1]}")

    def status(self, wait=14, settle=()):
        """Open the app and read its status line. Returns (state, line).
        `settle` names transient states to wait out."""
        self.open_app()
        seen = (None, None)
        until = time.time() + wait
        while time.time() < until:
            time.sleep(1)
            for package, label, _, _, _ in self.labels():
                if package == APP and label in STATUS:
                    seen = (STATUS[label], label)
            if seen[0] and seen[0] not in settle:
                break
        return seen

    def notice(self):
        """State shown by the service's ongoing notification, or None."""
        text = self.sh("dumpsys notification --noredact", 20)
        for block in text.split("NotificationRecord(")[1:]:
            if f"pkg={APP} " not in block and f"pkg={APP}\n" not in block:
                continue
            for line, state in NOTICE.items():
                if line in block:
                    return state
            return "other"
        return None

    def notice_text(self):
        """The notification's own text, or None when there is none."""
        text = self.sh("dumpsys notification --noredact", 20)
        for block in text.split("NotificationRecord(")[1:]:
            if f"pkg={APP} " in block or f"pkg={APP}\n" in block:
                found = re.search(r"android\.text=\w+ \((.*?)\)\n", block)
                return found.group(1) if found else "?"
        return None

    def networks(self):
        """dumpsys connectivity as {transport: {id, validated, iface}} plus the default id."""
        text = self.sh("dumpsys connectivity", 25)
        default = re.search(r"Active default network: (\d+)", text)
        found = {}
        for match in re.finditer(r"NetworkAgentInfo\{network\{(\d+)\}.*?ni\{(\w+)(.*?)InterfaceName: (\S+)", text):
            head = match.group(3)
            found[match.group(2)] = {"id": int(match.group(1)), "validated": "IS_VALIDATED" in head,
                                     "iface": match.group(4), "connected": " CONNECTED" in head}
        return (int(default.group(1)) if default else None), found

    def tun(self):
        """(Android network id, kernel interface index) of the VPN, or None."""
        _, networks = self.networks()
        vpn = networks.get("VPN")
        if not vpn:
            return None
        index = re.match(r"(\d+):", self.sh(f"ip addr show {vpn['iface']}").strip() or "")
        return vpn["id"], int(index.group(1)) if index else None

    def wait_default(self, transport, wait=60):
        """Seconds until `transport` is the validated default underlay, or None."""
        start = time.time()
        while time.time() - start < wait:
            _, networks = self.networks()
            item = networks.get(transport)
            others = [n for name, n in networks.items() if name not in (transport, "VPN") and n["validated"]]
            if item and item["validated"] and (transport == "WIFI" or not others):
                return round(time.time() - start, 1)
            time.sleep(1)
        return None

    def sticky(self):
        """Whether Android will restart the VPN service after a kill:
        the service's last onStartCommand returned START_STICKY. None
        when there is no service record."""
        text = self.sh(f"dumpsys activity services {APP}/.FortisService", 20)
        found = re.search(r"stopIfKilled=(true|false)", text)
        return None if not found else found.group(1) == "false"

    def pid(self):
        return self.sh(f"pidof {APP}").strip()

    def guard_pid(self):
        """The process that restarts the VPN service (GuardService)."""
        return self.sh(f"pidof {APP}:guard").strip()

    # Probe app, separate UID.
    def probe(self, *extras, wait=14):
        """One Check run. Returns (result, timing)."""
        self.sh(f"am force-stop {PROBE}")
        self.sh(f"run-as {PROBE} rm -f files/result files/timing")
        self.sh(f"am start -W -n {PROBE}/.Check {' '.join(extras)} >/dev/null")
        result = ""
        until = time.time() + wait
        while time.time() < until:
            result = self.adb("exec-out", "run-as", PROBE, "cat", "files/result").strip()
            if result and not result.startswith("cat:"):
                break
            result = ""
            time.sleep(0.3)
        timing = self.adb("exec-out", "run-as", PROBE, "cat", "files/timing").strip()
        return result or "NO_RESULT", "" if timing.startswith("cat:") else timing

    def traffic(self, seconds, other=True, stream=False):
        """Start the probe's traffic loop. It stays the resumed activity.
        `stream` adds one long-lived TLS connection with periodic requests."""
        self.sh(f"am force-stop {PROBE}")
        self.sh(f"run-as {PROBE} rm -f files/loop")
        self.sh(f"am start -W -n {PROBE}/.Check --ei loop {seconds} --ez other {str(other).lower()} "
                f"--ez stream {str(stream).lower()} >/dev/null")

    def report(self, what, wait=90, **extras):
        """One-shot probe report (`dns` or `ipv6`). Returns its lines, split."""
        self.sh(f"am force-stop {PROBE}")
        self.sh(f"run-as {PROBE} rm -f files/report")
        words = " ".join(f"--ez {key} true" if value is True else f"--es {key} {value}" for key, value in extras.items())
        self.sh(f"am start -W -n {PROBE}/.Check --es report {what} {words} >/dev/null")
        until = time.time() + wait
        lines = []
        while time.time() < until:
            lines = self.adb("exec-out", "run-as", PROBE, "cat", "files/report").splitlines()
            if lines and lines[-1] == "done":
                break
            time.sleep(1)
        return [line.split() for line in lines if line and not line.startswith("cat:")]

    def traffic_log(self):
        """[(host seconds, kind, outcome)] from the probe's loop so far."""
        rows = []
        for line in self.adb("exec-out", "run-as", PROBE, "cat", "files/loop").splitlines():
            parts = line.split()
            if len(parts) == 3 and parts[0].isdigit():
                rows.append((int(parts[0]) / 1000 - self.skew, parts[1], parts[2]))
        return rows

    # Gateway container.
    def gateway(self, script, timeout=20):
        done = subprocess.run(("docker", "exec", self.server, "sh", "-ec", script), capture_output=True,
                              timeout=timeout, stdin=subprocess.DEVNULL)
        return done.returncode, done.stdout.decode("utf-8", "replace")

    def grants(self):
        return int(self.gateway("grep -c '^Private point active$' server.log || true")[1].strip() or 0)

    def gateway_up(self):
        return self.gateway("test -d /sys/class/net/fwpoint0")[0] == 0

    def suspend(self):
        self.gateway("set -C; : > revoked-1")

    def resume(self):
        self.gateway("rm -f revoked-1")

    def stop_gateway(self):
        """Kill the gateway process. Its sessions are lost and the outer
        port answers with ICMP until a new process starts."""
        self.gateway("killall fortiswired; sleep 1; ! pidof fortiswired")

    def start_gateway(self):
        if not self.alive():
            subprocess.run(("docker", "exec", "-d", self.server, "sh", "-ec", self.command), check=True)

    def freeze(self, stopped):
        """SIGSTOP or SIGCONT every gateway process."""
        self.gateway(f"killall -{'STOP' if stopped else 'CONT'} fortiswired")

    def container(self, paused):
        subprocess.run(("docker", "pause" if paused else "unpause", self.server), capture_output=True)

    def block_port(self, blocked):
        """Drop only the outer UDP port inside the gateway's own namespace."""
        if blocked:
            self.gateway("nft add table inet fwfault; "
                         "nft 'add chain inet fwfault in { type filter hook input priority -10; }'; "
                         "nft 'add chain inet fwfault out { type filter hook output priority -10; }'; "
                         "nft add rule inet fwfault in udp dport 41202 drop; "
                         "nft add rule inet fwfault out udp sport 41202 drop")
        else:
            self.gateway("nft delete table inet fwfault 2>/dev/null || true")

    def impair(self, **rule):
        """Set the fault hop between the relay and the gateway. No
        arguments clears it. See node-os/tools/fortiswire/lifecycle_impair.py."""
        subprocess.run(("docker", "exec", "-i", self.client, "sh", "-ec",
                        "cat > /run/fw/impair.new && mv /run/fw/impair.new /run/fw/impair.json"),
                       input=json.dumps(rule).encode(), capture_output=True, timeout=20)

    def alive(self):
        return self.gateway("pidof fortiswired >/dev/null")[0] == 0

    def exit_address(self):
        """The public address the gateway itself leaves through right now,
        or None. BusyBox wget does not verify the certificate, so this only
        tells the probe what to expect. The probe verifies TLS itself."""
        try:
            text = self.gateway("wget -T 6 -qO- https://1.1.1.1/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p'", 15)[1].strip()
        except subprocess.TimeoutExpired:
            return None
        return text if re.fullmatch(r"[0-9.]{7,15}", text) else None

    def counter(self, name):
        text = self.gateway(f"nft list counter inet fortis {name}")[1]
        match = re.search(r"packets (\d+)", text)
        return int(match.group(1)) if match else -1

    # Capture.
    def calibrate(self):
        """QEMU stamps packets with its start second plus the guest's
        virtual clock, which runs up to a second behind the host clock.
        Measure that with pings to the emulator's router while the VPN is
        off. `lag` is host time minus capture time."""
        found = []
        for _ in range(4):
            before = time.time()
            self.sh("ping -c 1 -W 1 10.0.2.2 >/dev/null 2>&1", 10)
            after = time.time()
            time.sleep(1.2)
            for path in self.captures:
                for at, _, frame in pcap_verdict.read_packets(path):
                    if (before - 3 <= at <= after + 3 and len(frame) > 34 and frame[12:14] == b"\x08\x00"
                            and frame[23] == 1 and frame[34] == 8 and frame[30:34] == bytes((10, 0, 2, 2))):
                        # adb spends most of the call before ping sends.
                        found.append(before + 0.75 * (after - before) - at)
        if not found:
            return None
        found.sort()
        self.lag = found[len(found) // 2]
        return round(self.lag, 3)

    def verdict(self, start, end, private_dns=None):
        """Judge host-clock times [start, end). Times in the result stay on
        the capture clock: add `lag` to compare them with host time."""
        time.sleep(max(0.0, end + 1.5 - time.time()))
        return pcap_verdict.judge(self.captures, GATEWAY, start - self.lag, end - self.lag,
                                  resolvers=RESOLVERS, private_dns=private_dns)


class Watch(threading.Thread):
    """Samples the service's notification and the TUN while a fault runs.
    `sequence(zero)` is the list of [seconds since zero, state] changes."""

    def __init__(self, lab):
        super().__init__(daemon=True)
        self.lab = lab
        self.changes = []
        self.tuns = set()
        self.running = True

    def run(self):
        last = object()
        while self.running:
            state = self.lab.notice() or "none"
            if state != last:
                self.changes.append((time.time(), state))
                last = state
            self.tuns.add(self.lab.tun())
            time.sleep(1.5)

    def sequence(self, zero):
        self.running = False
        self.join(30)
        return [[round(at - zero, 1), state] for at, state in self.changes]
