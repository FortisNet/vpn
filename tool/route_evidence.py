"""Aggregate outbound evidence on one link. No addresses, DNS names or packet bytes in output.

Use a capture beginning before Connect, with a dedicated test phone's source
addresses on that link. A quiet encrypted flow is never proof of delivery.
"""
import argparse
from collections import Counter
from ipaddress import ip_address
import json
import math
import re
import struct

import pcap_verdict as pcap


def outgoing(ts, link, data, sources):
    # Physical links don't have the emulator's magic MAC addresses. Require
    # the IP source explicitly. Never assume that every frame is the phone.
    if link == 1:
        if len(data) < 14:
            raise ValueError("short ethernet")
        kind = data[12:14]
        data = data[14:]
        while kind in (b"\x81\x00", b"\x88\xa8"):
            if len(data) < 4:
                raise ValueError("short VLAN")
            kind, data = data[2:4], data[4:]
        if kind not in (b"\x08\x00", b"\x86\xdd"):
            return None
    elif link not in (12, 101, 228, 229):
        raise ValueError("unsupported link")
    version = data[0] >> 4
    if version == 4 and len(data) >= 20:
        if not 20 <= (data[0] & 15) * 4 <= int.from_bytes(data[2:4], "big") <= len(data):
            raise ValueError("incomplete IPv4")
        data = data[:int.from_bytes(data[2:4], "big")]
        if ip_address(data[12:16]) in sources:
            return pcap._v4(ts, data, ("", -1), (), "", sent=True)
    elif version == 6 and len(data) >= 40:
        size = 40 + int.from_bytes(data[4:6], "big")
        if size > len(data):
            raise ValueError("incomplete IPv6")
        data = data[:size]
        if ip_address(data[8:24]) in sources:
            return pcap._v6(ts, data, sent=True)
    else:
        raise ValueError("malformed IP")


class Evidence:
    def __init__(self, start, end, connected):
        if not all(map(math.isfinite, (start, end, connected))) or end <= start:
            raise ValueError("Invalid capture interval")
        self.start, self.end, self.connected = start, end, connected
        self.counts = Counter()
        self.opened = {}
        self.messaging = set()

    def add(self, packet):
        if not packet or not packet.conn or packet.time >= self.end:
            return
        conn = packet.conn
        proto, _, _, peer, port = conn
        tcp = proto == "tcp"
        ip = ip_address(peer)
        if tcp and "S" in packet.flags:
            # A delayed retransmission of a SYN must not move an older
            # socket across the Connect boundary.
            if conn in self.messaging:
                self.opened.pop(conn, None)
            self.opened.setdefault(conn, packet.time)
            self.messaging.discard(conn)
        if tcp and port in (443, 5228, 5229, 5230):
            name = pcap._server_name(packet.data) or ""
            if re.fullmatch(r"(?:alt[0-9]+-)?mtalk\.google\.com", name.lower()):
                self.messaging.add(conn)
        if packet.time < self.start:
            return
        self.counts["transport_frames"] += 1
        if ip.version == 6:
            kind = ("multicast" if ip.is_multicast else "link_local" if ip.is_link_local
                    else "global" if ip.is_global else "other")
            self.counts["ipv6_" + kind] += 1
        if port in (53, 853):
            label = f"{proto}_{port}"
            if "S" in packet.flags:
                self.counts[label + "_syn"] += 1
            if packet.data:
                self.counts[label + "_payload_frames"] += 1
        if tcp and conn in self.messaging and packet.data:
            opened = self.opened.get(conn)
            when = ("unknown" if opened is None else
                    "before" if opened < self.connected else "after")
            self.counts["messaging_" + when + "_payload_frames"] += 1
            self.counts["messaging_tcp_bytes"] += len(packet.data)
        elif tcp and port in (5228, 5229, 5230):
            self.counts["push_port_unattributed_frames"] += 1
        if tcp and ("R" in packet.flags or "F" in packet.flags):
            self.messaging.discard(conn)
            self.opened.pop(conn, None)


def summarize(path, sources, start, end, connected):
    source_set = {ip_address(s) for s in sources}
    if not source_set:
        raise ValueError("Specify the source on this link")
    proof = Evidence(start, end, connected)
    quality = {}
    before = after = seen = False
    malformed = 0
    for ts, link, data in pcap.read_packets(path, evidence=quality):
        before |= ts <= start
        after |= ts >= end
        try:
            frame = outgoing(ts, link, data, source_set)
            seen |= frame is not None and start <= ts < end
            proof.add(frame)
        except (IndexError, ValueError, struct.error):
            malformed += 1
    return {"bracketed": before and after and not quality.get("truncated", False),
            "source_seen": seen, "unparsed_frames": malformed, "outbound": dict(proof.counts)}


def compare(access, exit_link, received):
    def observed(link):
        return link["outbound"].get("messaging_tcp_bytes", 0) > 0

    if observed(access):
        return "direct_messaging_observed"
    if not received or any(not link["bracketed"] or not link["source_seen"] or link["unparsed_frames"]
                           for link in (access, exit_link)):
        return "inconclusive"
    return "exit_messaging_observed" if observed(exit_link) else "inconclusive"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trial", required=True)
    parser.add_argument("--connected", type=float, required=True, help="Connect reference in capture epoch seconds")
    for role in ("access", "exit"):
        parser.add_argument("--" + role, required=True)
        parser.add_argument("--" + role + "-source", required=True, action="append")
    args = parser.parse_args()
    with open(args.trial) as f:
        trial = json.load(f)
    # Trial start/end and both captures must share a calibrated wall clock.
    interval = trial["start"], trial["end"], args.connected
    access = summarize(args.access, args.access_source, *interval)
    exit_link = summarize(args.exit, args.exit_source, *interval)
    qualified = trial.get("phase") in ("connected", "idle", "wake", "handover", "recovery")
    state = compare(access, exit_link, qualified and trial["received"] is True
                    and args.connected <= trial["start"])
    print(json.dumps({"access": access, "exit": exit_link, "evidence": state}))
    # Correlation cannot prove which encrypted message was delivered.
    return {"direct_messaging_observed": 1, "inconclusive": 2, "exit_messaging_observed": 0}[state]


if __name__ == "__main__":
    raise SystemExit(main())
