"""Offline verdict on an emulator NIC capture: what left outside the tunnel.

The capture is everything the Android guest sent or received on its emulated
"physical" interfaces. The only user-plane traffic allowed there is the
tunnel's own outer UDP to the gateway endpoint. Everything else is reported.

PASS means zero packets outside the tunnel. The housekeeping allowlist is
link plumbing that cannot carry user data and never leaves the emulated
link. Each kind is counted and printed so a reader can audit it:

  arp           IPv4 neighbour resolution on the emulated link.
  dhcp          UDP 68<->67 lease traffic with the emulator's built-in server.
  dhcpv6        UDP 546<->547, link-local only.
  ndp           ICMPv6 router and neighbour discovery (types 133-137).
                Hop limit 255, never forwarded by a router.
  mld           ICMPv6 multicast listener reports (130-132, 143), link-local.
  igmp          IPv4 group membership reports, TTL 1, never routed.
  eapol         802.1X/WPA handshake frames with the emulated access point.
  adb           adbd's own plumbing: its mDNS service advertisement
                (adb-*._adb._tcp.local, link-local multicast) and TCP to guest
                port 5555 from the emulator host. A production phone has adbd
                off. The adb session itself uses a virtual pipe, not the NIC.
  tunnel_error  An ICMP error, either direction, that quotes the tunnel's own
                outer UDP packet (the relay was down, or the app's socket was
                gone when a gateway packet arrived). It says nothing the
                outer flow does not already show.
  link_error    An ICMP error that quotes one of the plumbing packets above,
                such as the emulator router refusing adbd's multicast.

Not allowed, on purpose: DNS to any resolver including the emulator's own
(10.0.2.3 / fec0::3), any other mDNS, LLMNR, NetBIOS names, NTP, any TCP, any ICMP echo, any IPv6 that is
not the discovery traffic above. Standard library only.
"""
import argparse
import ipaddress
import json
import struct
import sys

HOUSEKEEPING = ("arp", "dhcp", "dhcpv6", "ndp", "mld", "igmp", "eapol", "adb", "tunnel_error", "link_error")
GLOBAL_V6 = ipaddress.ip_network("2000::/3")
EMULATOR_MACS = (b"\x52\x55\x0a", b"\x52\x56\x00")


def read_packets(path):
    """Yield (timestamp_seconds, linktype, frame) from pcap or pcapng.

    A capture still being written may end mid-record. Stop there quietly.
    """
    with open(path, "rb") as stream:
        magic = stream.read(4)
        if len(magic) < 4:
            return
        if magic == b"\x0a\x0d\x0d\x0a":
            yield from _pcapng(magic + stream.read())
            return
        formats = {b"\xd4\xc3\xb2\xa1": ("<", 1e-6), b"\xa1\xb2\xc3\xd4": (">", 1e-6),
                   b"\x4d\x3c\xb2\xa1": ("<", 1e-9), b"\xa1\xb2\x3c\x4d": (">", 1e-9)}
        if magic not in formats:
            raise ValueError("not a pcap or pcapng capture")
        order, unit = formats[magic]
        rest = stream.read(20)
        if len(rest) < 20:
            return
        link = struct.unpack(order + "I", rest[16:20])[0]
        record = struct.Struct(order + "IIII")
        while True:
            head = stream.read(16)
            if len(head) < 16:
                return
            seconds, fraction, kept, _ = record.unpack(head)
            frame = stream.read(kept)
            if len(frame) < kept:
                return
            yield seconds + fraction * unit, link, frame


def _pcapng(data):
    order = "<"
    interfaces = []
    at = 0
    while at + 12 <= len(data):
        kind = struct.unpack(order + "I", data[at:at + 4])[0]
        if kind == 0x0A0D0D0A:
            order = "<" if data[at + 8:at + 12] == b"\x4d\x3c\x2b\x1a" else ">"
            interfaces = []
        size = struct.unpack(order + "I", data[at + 4:at + 8])[0]
        if size < 12 or at + size > len(data):
            return
        body = data[at + 8:at + size - 4]
        if kind == 1:
            link = struct.unpack(order + "H", body[:2])[0]
            unit = 1e-6
            option = 8
            while option + 4 <= len(body):
                code, length = struct.unpack(order + "HH", body[option:option + 4])
                if code == 0:
                    break
                if code == 9 and length == 1:
                    value = body[option + 4]
                    unit = 2.0 ** -(value & 0x7F) if value & 0x80 else 10.0 ** -value
                option += 4 + (length + 3) // 4 * 4
            interfaces.append((link, unit))
        elif kind == 6 and len(body) >= 20:
            index, high, low, kept, _ = struct.unpack(order + "IIIII", body[:20])
            if index < len(interfaces):
                link, unit = interfaces[index]
                yield ((high << 32) | low) * unit, link, body[20:20 + kept]
        at += size


def _name(payload):
    """First question name of a DNS message, or None."""
    try:
        # A response may carry no question. Its first record name follows.
        if len(payload) < 13 or not any(payload[4:12]):
            return None
        at, labels = 12, []
        while payload[at]:
            size = payload[at]
            if size > 63:
                if size < 192 or labels:
                    break
                return None
            labels.append(payload[at + 1:at + 1 + size].decode("ascii", "replace"))
            at += 1 + size
        return ".".join(labels).lower()
    except IndexError:
        return None


def _answers(payload):
    """(name, address) pairs from the A/AAAA answers of a DNS response."""
    found = []
    try:
        if len(payload) < 12 or not payload[2] & 0x80:
            return found
        name = _name(payload)
        questions, answers = struct.unpack("!HH", payload[4:8])
        at = 12
        for _ in range(questions):
            while payload[at] and payload[at] < 64:
                at += 1 + payload[at]
            at += 2 if payload[at] else 1
            at += 4
        for _ in range(answers):
            while payload[at] and payload[at] < 64:
                at += 1 + payload[at]
            at += 2 if payload[at] else 1
            kind, _, _, size = struct.unpack("!HHIH", payload[at:at + 10])
            at += 10
            if kind == 1 and size == 4:
                found.append((name, str(ipaddress.IPv4Address(payload[at:at + 4]))))
            elif kind == 28 and size == 16:
                found.append((name, str(ipaddress.IPv6Address(payload[at:at + 16]))))
            at += size
    except (IndexError, ValueError, struct.error):
        pass  # A capture with a snap length cuts long answers short.
    return found


class Packet:
    """One classified frame. kind is `tunnel`, a housekeeping kind or a leak kind."""

    def __init__(self, time, kind, summary, outbound=None, peer=None, payload=b"", flow=None):
        self.time = time
        self.kind = kind
        self.summary = summary
        self.outbound = outbound
        self.peer = peer
        self.payload = payload
        # Aggregation key for the report: what was talked to, and about what.
        self.flow = flow or (f"{kind} {peer}" if peer else kind)
        # False only for a TCP segment that is not a bare SYN: the tail of a
        # connection that already existed, not something newly started.
        self.starts = True
        self.outside = kind != "tunnel" and kind not in HOUSEKEEPING


def _transport(proto, body, quoted=False):
    """(name, source port, destination port, payload) for TCP and UDP.
    A packet quoted inside an ICMP error may stop after the ports."""
    if proto == 17 and len(body) >= 8:
        source, target = struct.unpack("!HH", body[:4])
        return "udp", source, target, body[8:]
    if proto == 6 and (len(body) >= 20 or (quoted and len(body) >= 4)):
        source, target = struct.unpack("!HH", body[:4])
        return "tcp", source, target, body[(body[12] >> 4) * 4:] if len(body) >= 20 else b""
    return None, 0, 0, b""


def _flags(proto, body):
    """TCP flags as letters, or an empty string."""
    if proto != 6 or len(body) < 14:
        return ""
    return "".join(letter for letter, bit in zip("FSRPA", (1, 2, 4, 8, 16)) if body[13] & bit)


def _port_kind(name, source, target, payload):
    """(kind, text, detail). detail names the DNS question when there is one."""
    ports = {source, target}
    if 53 in ports:
        question = _name(payload if name == "udp" else payload[2:]) or "?"
        return "dns", f"dns {name} {question}", question
    if 853 in ports:
        return "dns", "dns over tls", "over-tls"
    if name == "udp" and 5353 in ports:
        subject = _name(payload) or "?"
        # adbd advertises itself for wireless debugging. Emulator plumbing.
        own = subject.endswith("_adb._tcp.local") or subject.startswith("adb-")
        return ("adb" if own else "mdns"), f"mdns {subject}", subject
    if 5355 in ports:
        return "llmnr", f"llmnr {_name(payload) or '?'}", None
    if name == "udp" and ports & {137, 138}:
        return "netbios", "netbios name service", None
    if name == "udp" and 123 in ports:
        return "ntp", "ntp", None
    if 443 in ports:
        return ("tcp443", "tcp 443", None) if name == "tcp" else ("quic", "udp 443", None)
    if name == "tcp" and 80 in ports:
        return "tcp80", "tcp 80", None
    return f"{name}_other", f"{name} {source}>{target}", None


def _error(time, quoted, version, gateway, guests, host, where, outbound, peer):
    """An ICMP error is judged by the packet it quotes: an error about the
    tunnel's outer UDP or about link plumbing is plumbing. An error about
    anything else is the echo of a leak."""
    about = _v4(time, quoted, gateway, guests, host, True) if version == 4 else _v6(time, quoted, gateway, guests, host, True)
    if about.kind == "tunnel":
        return Packet(time, "tunnel_error", f"icmp error for tunnel {where}", outbound, peer)
    if not about.outside:
        return Packet(time, "link_error", f"icmp error for {about.kind} {where}", outbound, peer)
    return Packet(time, "icmp_error", f"icmp error for [{about.summary}] {where}", outbound, peer,
                  flow=f"icmp_error for {about.flow}")


def classify(time, link, frame, gateway, guests, host="10.0.2.2"):
    """Return a Packet. gateway is (address, udp port). guests is a set of
    the guest's own IPv4 addresses, used only to tell direction."""
    if link == 1:
        if len(frame) < 14:
            return Packet(time, "l2_other", "short frame")
        ether = struct.unpack("!H", frame[12:14])[0]
        body = frame[14:]
        if ether == 0x8100 and len(body) >= 4:
            ether = struct.unpack("!H", body[2:4])[0]
            body = body[4:]
    elif link in (101, 228, 229, 12):
        if not frame:
            return Packet(time, "l2_other", "empty frame")
        ether = 0x86DD if frame[0] >> 4 == 6 else 0x0800
        body = frame
    else:
        return Packet(time, "l2_other", f"unsupported link type {link}")
    if ether == 0x0806:
        return Packet(time, "arp", "arp")
    if ether == 0x888E:
        return Packet(time, "eapol", "eapol")
    # The emulator's router, resolver and IPv6 router use fixed MAC prefixes.
    # Any other sender on the emulated link is the guest, whatever address
    # it currently holds. Without Ethernet the addresses decide.
    sent = frame[6:9] not in EMULATOR_MACS if link == 1 else None
    if ether == 0x0800:
        return _v4(time, body, gateway, guests, host, sent=sent)
    if ether == 0x86DD:
        return _v6(time, body, gateway, guests, host, sent=sent)
    return Packet(time, "l2_other", f"ethertype 0x{ether:04x}")


def _v4(time, body, gateway, guests, host, quoted=False, sent=None):
    if len(body) < 20:
        return Packet(time, "ip_other", "short ipv4")
    size = (body[0] & 15) * 4
    proto = body[9]
    source = str(ipaddress.IPv4Address(body[12:16]))
    target = str(ipaddress.IPv4Address(body[16:20]))
    # A packet quoted in an error from the router was sent by the guest.
    outbound = quoted or (source in guests or source == "0.0.0.0" if guests else not source.startswith(host))
    if sent is not None and not quoted:
        outbound = sent
    peer = target if outbound else source
    fragment = struct.unpack("!H", body[6:8])[0] & 0x1FFF
    inner = body[size:]
    where = f"{source} > {target}"
    if proto == 2:
        return Packet(time, "igmp", f"igmp {where}", outbound, peer)
    if proto == 1:
        kind = inner[0] if inner else -1
        if kind in (3, 11, 12) and len(inner) >= 8 + 28 and not quoted:
            return _error(time, inner[8:], 4, gateway, guests, host, where, outbound, peer)
        name = "icmp_echo" if kind in (0, 8) else "icmp_other"
        return Packet(time, name, f"icmp type {kind} {where}", outbound, peer)
    if fragment and proto == 17 and gateway[0] in (source, target):
        # A later fragment of the outer datagram has no UDP header.
        return Packet(time, "tunnel", f"tunnel fragment {where}", outbound, peer)
    name, sport, dport, payload = _transport(proto, inner, quoted)
    if name is None:
        return Packet(time, "ip_other", f"ip proto {proto} {where}", outbound, peer)
    if name == "udp":
        if (target, dport) == gateway or (source, sport) == gateway:
            return Packet(time, "tunnel", f"tunnel {where}", outbound, peer)
        if {sport, dport} == {67, 68}:
            return Packet(time, "dhcp", f"dhcp {where}", outbound, peer)
    if name == "tcp" and ((source == host and dport == 5555) or (target == host and sport == 5555)):
        return Packet(time, "adb", f"adb {where}", outbound, peer)
    kind, text, detail = _port_kind(name, sport, dport, payload)
    flags = _flags(proto, inner)
    packet = Packet(time, kind, f"{text} {where}" + (f" [{flags}]" if flags else ""), outbound, peer,
                    payload if kind == "dns" and name == "udp" else b"",
                    f"{kind} {detail} @{peer}" if detail else None)
    packet.starts = name != "tcp" or flags == "S"
    return packet


def _v6(time, body, gateway=None, guests=(), host=None, quoted=False, sent=None):
    if len(body) < 40:
        return Packet(time, "ipv6_other", "short ipv6")
    proto = body[6]
    source = ipaddress.IPv6Address(body[8:24])
    target = ipaddress.IPv6Address(body[24:40])
    inner = body[40:]
    # Skip hop-by-hop, routing and destination options.
    while proto in (0, 43, 60) and len(inner) >= 8:
        proto, inner = inner[0], inner[(inner[1] + 1) * 8:]
    where = f"{source} > {target}"
    local = lambda a: a.is_link_local or a.is_unspecified or (a.is_multicast and a.packed[1] & 15 <= 2)
    scope = "ipv6_global" if target in GLOBAL_V6 else "ipv6_other"
    # The emulator's router is fe80::2. Everything else on the link is the guest.
    outbound = quoted or (str(source) != "fe80::2" and source not in GLOBAL_V6)
    if sent is not None and not quoted:
        outbound = sent
    peer = str(target if outbound else source)
    if proto == 58 and inner:
        kind = inner[0]
        if 133 <= kind <= 137:
            return Packet(time, "ndp", f"icmpv6 {kind} {where}", outbound, peer)
        if kind in (130, 131, 132, 143):
            return Packet(time, "mld", f"icmpv6 {kind} {where}", outbound, peer)
        if kind in (128, 129):
            return Packet(time, "icmp_echo", f"icmpv6 echo {where}", outbound, peer)
        if 1 <= kind <= 4 and len(inner) >= 8 + 40 and not quoted:
            return _error(time, inner[8:], 6, gateway, guests, host, where, outbound, peer)
        return Packet(time, scope, f"icmpv6 {kind} {where}", outbound, peer)
    name, sport, dport, payload = _transport(proto, inner, quoted)
    if name == "udp" and {sport, dport} == {546, 547} and local(source) and local(target):
        return Packet(time, "dhcpv6", f"dhcpv6 {where}", outbound, peer)
    if name is None:
        return Packet(time, scope, f"ipv6 ip proto {proto} {where}", outbound, peer)
    kind, text, detail = _port_kind(name, sport, dport, payload)
    if kind not in ("dns", "adb", "mdns", "llmnr"):
        kind = scope
    flags = _flags(proto, inner)
    packet = Packet(time, kind, f"ipv6 {text} {where}" + (f" [{flags}]" if flags else ""), outbound, peer,
                    payload if kind == "dns" and name == "udp" else b"",
                    f"{kind} {detail} @{peer}" if detail else f"{kind} {text} {peer}")
    packet.starts = name != "tcp" or flags == "S"
    return packet


def _window(path, start, end):
    """Packets up to `end`, starting ten minutes early to learn DNS names."""
    for time, link, frame in read_packets(path):
        if end is not None and time >= end:
            return
        if start is None or time >= start - 600:
            yield time, link, frame


def judge(path, gateway, start=None, end=None, guests=("10.0.2.15", "10.0.2.16"), samples=25):
    """Classify the slice [start, end) of one capture, or of several (one per
    emulated NIC), and return the verdict as a dict."""
    names = {}
    counts = {"tunnel": 0}
    house = dict.fromkeys(HOUSEKEEPING, 0)
    outside = {}
    outbound = 0
    listed = []
    peers = {}
    flows = {}
    opened = {}
    per_kind = {}
    total = first = last = 0
    paths = [path] if isinstance(path, str) else list(path)
    for time, link, frame in (item for one in paths for item in _window(one, start, end)):
        try:
            packet = classify(time, link, frame, gateway, set(guests))
        except (IndexError, ValueError, struct.error):
            # Never guess. An unreadable frame counts as outside the tunnel.
            packet = Packet(time, "unparsed", f"unparsed frame of {len(frame)} bytes")
        # Learn names from responses up to ten minutes before the slice too.
        if packet.kind == "dns" and packet.payload:
            for name, address in _answers(packet.payload):
                # One address can serve several names. Keep the first few.
                known = names.setdefault(address, name)
                if name and name not in known.split("|") and known.count("|") < 2:
                    names[address] = f"{known}|{name}"
        if start is not None and time < start:
            continue
        total += 1
        first = min(first or time, time)
        last = max(last, time)
        if packet.kind == "tunnel":
            counts["tunnel"] += 1
        elif not packet.outside:
            house[packet.kind] += 1
        else:
            outside[packet.kind] = outside.get(packet.kind, 0) + 1
            outbound += bool(packet.outbound)
            if packet.peer:
                peers[packet.peer] = peers.get(packet.peer, 0) + 1
            flows[packet.flow] = flows.get(packet.flow, 0) + 1
            if packet.starts and packet.outbound:
                opened[packet.flow] = opened.get(packet.flow, 0) + 1
            # The first packets overall, and the first three of every kind.
            seen = per_kind.get(packet.kind, 0)
            per_kind[packet.kind] = seen + 1
            if len(listed) < samples or seen < 3:
                label = names.get(packet.peer)
                listed.append({"time": round(time, 3), "kind": packet.kind,
                               "from_guest": bool(packet.outbound),
                               "packet": packet.summary + (f" ({label})" if label else "")})
    leaked = sum(outside.values())
    return {
        "capture": paths, "start": start, "end": end, "packets": total,
        "first": first, "last": last,
        "tunnel": counts["tunnel"],
        "housekeeping": {kind: count for kind, count in house.items() if count},
        "outside": {"count": leaked, "from_guest": outbound, "kinds": outside,
                    "peers": {peer + (f" ({names[peer]})" if peer in names else ""): count
                              for peer, count in sorted(peers.items(), key=lambda item: -item[1])[:15]},
                    "flows": {_labelled(flow, names): count
                              for flow, count in sorted(flows.items(), key=lambda item: -item[1])[:80]},
                    # Sent by the guest and not the tail of an older TCP
                    # connection: a new connection, a datagram, an echo.
                    "guest_initiated": {_labelled(flow, names): count for flow, count in opened.items()},
                    "samples": listed},
        "verdict": "pass" if leaked == 0 else "fail",
    }


def compact(source, target, gateway, keep=64):
    """Copy a classic pcap, cutting only tunnel packets down to `keep`
    bytes. Everything outside the tunnel stays whole as evidence."""
    with open(source, "rb") as stream, open(target, "wb") as out:
        head = stream.read(24)
        formats = {b"\xd4\xc3\xb2\xa1": "<", b"\xa1\xb2\xc3\xd4": ">", b"\x4d\x3c\xb2\xa1": "<", b"\xa1\xb2\x3c\x4d": ">"}
        if len(head) < 24 or head[:4] not in formats:
            raise ValueError("not a classic pcap capture")
        order = formats[head[:4]]
        link = struct.unpack(order + "I", head[20:24])[0]
        out.write(head)
        record = struct.Struct(order + "IIII")
        while True:
            item = stream.read(16)
            if len(item) < 16:
                return
            seconds, fraction, kept, size = record.unpack(item)
            frame = stream.read(kept)
            if len(frame) < kept:
                return
            try:
                tunnel = classify(0, link, frame, gateway, set()).kind == "tunnel"
            except (IndexError, ValueError, struct.error):
                tunnel = False
            if tunnel:
                frame = frame[:keep]
            out.write(record.pack(seconds, fraction, len(frame), size) + frame)


def _labelled(flow, names):
    address = flow.rsplit(" ", 1)[-1].lstrip("@")
    return f"{flow} ({names[address]})" if address in names else flow


def control(result):
    """What a VPN-off positive control must show, from a judge() result."""
    kinds = result["outside"]["kinds"]
    return {"ipv4_https": kinds.get("tcp443", 0) > 0, "dns": kinds.get("dns", 0) > 0,
            "ipv6": kinds.get("ipv6_global", 0) > 0}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("capture", nargs="+", help="one capture per emulated NIC")
    parser.add_argument("--gateway", required=True, help="outer endpoint as ADDRESS:UDP_PORT")
    parser.add_argument("--start", type=float, help="slice start, capture clock seconds")
    parser.add_argument("--end", type=float, help="slice end, exclusive")
    parser.add_argument("--guest", action="append", help="guest IPv4 address (repeatable)")
    parser.add_argument("--control", action="store_true",
                        help="positive control: exit 0 only if IPv4 HTTPS and DNS were SEEN outside")
    parser.add_argument("--require-tunnel", action="store_true", help="fail when no tunnel packet is in the slice")
    args = parser.parse_args(argv)
    address, _, port = args.gateway.rpartition(":")
    result = judge(args.capture, (address, int(port)), args.start, args.end,
                   tuple(args.guest) if args.guest else ("10.0.2.15", "10.0.2.16"))
    if args.control:
        result["control"] = control(result)
        ok = result["control"]["ipv4_https"] and result["control"]["dns"]
    else:
        ok = result["verdict"] == "pass" and (result["tunnel"] > 0 or not args.require_tunnel)
    json.dump(result, sys.stdout, indent=1)
    print()
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
