"""Read-only, disposable Android lab. Correlate without saving socket tables."""
from collections import Counter
from ipaddress import ip_address
import re
import struct
import time

import pcap_verdict as pcap
from lifecycle_lab import GATEWAY


def endpoint(raw):
    address, port = raw.split(":")
    # Android /proc/net/tcp6 writes each native 32-bit word little-endian.
    address = bytes.fromhex(address)
    ip = ip_address(b"".join(address[i:i + 4][::-1] for i in range(0, len(address), 4)))
    return str(getattr(ip, "ipv4_mapped", None) or ip), int(port, 16)


def snapshot(text):
    rows = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 10 or parts[3] != "01":
            continue
        try:
            conn = ("tcp", *endpoint(parts[1]), *endpoint(parts[2]))
            uid, inode = int(parts[7]), int(parts[9])
        except ValueError:
            continue
        if conn[-1] in (443, 5228, 5229, 5230) and inode:
            rows[conn] = uid, inode
    return rows


class Observer:
    """A nearby sample of an established TCP socket is supporting evidence only."""
    def __init__(self, lab):
        self.lab = lab
        self.samples = []
        self.uid = None
        try:
            text = lab.sh("cmd package list packages -U com.google.android.gms")
            match = re.search(r"^package:com\.google\.android\.gms uid:(\d+)$", text, re.M)
            if match:
                self.uid = int(match[1])
        except RuntimeError:
            pass

    def sample(self):
        try:
            text = self.lab.sh("cat /proc/net/tcp /proc/net/tcp6")
        except RuntimeError:
            return
        if "local_address" in text:
            self.samples.append((time.time() - self.lab.lag, snapshot(text)))

    def owner(self, conn, ts):
        nearby = {rows[conn] for t, rows in self.samples if abs(t - ts) <= 4 and conn in rows}
        if len(nearby) != 1 or self.uid is None:
            return "unknown"
        return "play_services_uid" if nearby.pop()[0] == self.uid else "other_uid"

    def summarize(self, start, end):
        counts = Counter()
        for path in self.lab.captures:
            for ts, link, frame in pcap._window(path, start, end, {}):
                if ts < start:
                    continue
                try:
                    packet = pcap.classify(ts, link, frame, GATEWAY, {"10.0.2.15", "10.0.2.16"})
                except (IndexError, ValueError, struct.error):
                    continue
                if (packet.outbound and packet.data and packet.conn and packet.conn[0] == "tcp"
                        and packet.conn[-1] in (443, 5228, 5229, 5230)):
                    counts[self.owner(packet.conn, ts)] += 1
        return {"samples": len(self.samples), "uid_available": self.uid is not None,
                "outbound_tls_port_payload_frames": dict(counts)}
