"""Offline verdict on an emulator NIC capture: what left outside the tunnel.

The capture is everything the Android guest sent or received on its emulated
"physical" interfaces. The only user-plane traffic allowed there is the
tunnel's own outer UDP to the gateway endpoint. Everything else is reported.

Every packet outside the tunnel is put in one of three classes:

  app           Anything not matched below. PASS means this count is zero.
  system        Android's own probing of the UNDERLYING network, which runs
                outside any VPN, also under lockdown, and which no app can
                stop. Matched against the explicit list in SYSTEM below and
                nothing wider. Reported, never dropped.
  inbound_tail  TCP connections that were not opened in the slice and on
                which the guest sends no payload: the far end retransmitting
                or closing a connection made before the tunnel carried
                traffic, and the guest's bare ACK or RST in reply.

The strict total (all three) stays in the result as outside.count.

The housekeeping allowlist is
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

The system list, entry by entry. Each one was observed from this API 35
image with no app involved, and each is matched on content, not on address:

  validation DNS   A or AAAA query for exactly connectivitycheck.gstatic.com,
                   www.google.com or play.googleapis.com, sent to the
                   resolver the network handed out by DHCP or RA. These are
                   the names of NetworkMonitor's probe URLs.
  validation HTTP  A TCP 80 connection whose request is GET /generate_204 for
                   Host connectivitycheck.gstatic.com or play.googleapis.com,
                   or GET /gen_204 for Host www.google.com (the fallback), to
                   an address that resolver's answer gave for that name.
                   NetworkMonitor repeats the probe from its DNS cache, so no
                   fresh query is required.
  validation HTTPS A TCP 443 connection whose TLS ClientHello names
                   www.google.com, to an address a DNS answer gave for it,
                   and opened within 3 s of a validation HTTP probe above:
                   NetworkMonitor sends the two together. The same name
                   without that companion stays `app`. play.googleapis.com
                   over TLS is left out: Play services use that name too and
                   the two cannot be told apart.
  private DNS      TCP 853 to the DHCP-provided resolver (the opportunistic
                   probe Android makes for every network). With a provider
                   hostname configured (--private-dns): the query for that
                   name to the DHCP resolver and TCP 853 to the addresses it
                   resolved to. DoT to any other resolver stays `app`.

NTP is not on the list: the system was not seen sending it with a VPN up.
Everything else stays `app`, on purpose: DNS for any other name or to any
other resolver, mDNS other than adbd's, LLMNR, NetBIOS names, NTP, QUIC, any
other TCP, any ICMP echo, any IPv6 that is not the discovery traffic above.
Standard library only.
"""
import argparse
import ipaddress
import json
import struct
import sys

# Android's own probes of the underlying network. See the module text.
SYSTEM_HTTP = {"connectivitycheck.gstatic.com": "/generate_204", "play.googleapis.com": "/generate_204",
               "www.google.com": "/gen_204"}
SYSTEM_HTTPS = ("www.google.com",)
SYSTEM_NAMES = tuple(SYSTEM_HTTP)
SYSTEM_PAIR = 3.0
RESOLVERS = ("10.0.2.3", "fec0::3")
HOUSEKEEPING = ("arp", "dhcp", "dhcpv6", "ndp", "mld", "igmp", "eapol", "adb", "tunnel_error", "link_error")
GLOBAL_V6 = ipaddress.ip_network("2000::/3")
EMULATOR_MACS = (b"\x52\x55\x0a", b"\x52\x56\x00")


def read_packets(path, *, evidence=None):
    """Yield (timestamp_seconds, linktype, frame) from pcap or pcapng.

    A capture still being written may end mid-record. Stop there quietly.
    """
    with open(path, "rb") as stream:
        magic = stream.read(4)
        if len(magic) < 4:
            return
        if magic == b"\x0a\x0d\x0d\x0a":
            yield from _pcapng(magic + stream.read(), evidence)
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
                if head and evidence is not None:
                    evidence["truncated"] = True
                return
            seconds, fraction, kept, _ = record.unpack(head)
            frame = stream.read(kept)
            if len(frame) < kept:
                if evidence is not None:
                    evidence["truncated"] = True
                return
            yield seconds + fraction * unit, link, frame


def _pcapng(data, evidence=None):
    order = "<"
    interfaces = []
    at = 0
    while at + 12 <= len(data):
        kind = struct.unpack(order + "I", data[at:at + 4])[0]
        if kind == 0x0A0D0D0A:
            order = "<" if data[at + 8:at + 12] == b"\x4d\x3c\x2b\x1a" else ">"
            interfaces = []
        size = struct.unpack(order + "I", data[at + 4:at + 8])[0]
        if size < 12 or at + size > len(data) or struct.unpack_from(order+"I", data, at+size-4)[0] != size:
            break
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
            if index >= len(interfaces) or kept > len(body)-20:
                break
            if index < len(interfaces):
                link, unit = interfaces[index]
                yield ((high << 32) | low) * unit, link, body[20:20 + kept]
        at += size
    if at != len(data) and evidence is not None:
        evidence["truncated"] = True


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
        # For the three classes: (protocol, guest address, guest port, peer
        # address, peer port), TCP flags, transport payload, the DNS
        # question, and for an ICMP error the packet it quotes.
        self.conn = None
        self.flags = ""
        self.data = b""
        self.question = None
        self.about = None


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


def _details(packet, name, source, sport, target, dport, flags, payload, detail):
    if packet.outbound:
        packet.conn = (name, source, sport, target, dport)
    else:
        packet.conn = (name, target, dport, source, sport)
    packet.flags = flags
    packet.data = payload[:1500]
    if packet.kind == "dns" and detail != "over-tls":
        packet.question = detail


def _server_name(data):
    """The name in a TLS ClientHello, or None."""
    try:
        if data[0] != 0x16 or data[5] != 1:
            return None
        at = 5 + 4 + 2 + 32
        at += 1 + data[at]
        at += 2 + struct.unpack("!H", data[at:at + 2])[0]
        at += 1 + data[at]
        end = at + 2 + struct.unpack("!H", data[at:at + 2])[0]
        at += 2
        while at + 4 <= end:
            kind, size = struct.unpack("!HH", data[at:at + 4])
            at += 4
            if kind == 0:
                length = struct.unpack("!H", data[at + 3:at + 5])[0]
                return data[at + 5:at + 5 + length].decode("ascii").lower()
            at += size
    except (IndexError, struct.error, UnicodeDecodeError):
        pass
    return None


def _request(data):
    """(host, path) of a plain HTTP GET, or None."""
    if not data.startswith(b"GET "):
        return None
    lines = data.split(b"\r\n")
    parts = lines[0].split(b" ")
    host = [line[5:].strip() for line in lines[1:] if line[:5].lower() == b"host:"]
    if len(parts) != 3 or len(host) != 1:
        return None
    return host[0].decode("ascii", "replace").lower(), parts[1].decode("ascii", "replace")


def sort_outside(packets, addresses, resolvers=RESOLVERS, private_dns=None):
    """Give every outside packet its class: `app`, `system` or
    `inbound_tail`. `addresses` maps a name to the addresses DNS answers in
    the capture gave it. Returns a list parallel to packets."""
    resolvers = set(resolvers)
    names = set(SYSTEM_NAMES) | ({private_dns.lower()} if private_dns else set())

    streams = {}
    # A resolver can retransmit a final FIN+ACK after the phone has
    # switched networks. Allow only empty inbound closes and the immediate
    # empty reset from a phone that no longer owns the socket. Strict packet
    # counts still include both directions.
    last_close = {}
    other_segments = set()
    for packet in packets:
        if packet.conn and packet.conn[0] == "tcp":
            if packet.conn[4] == 853:
                if not packet.outbound and packet.flags == "FA" and not packet.data:
                    last_close[packet.conn] = packet.time
                elif not (packet.outbound and packet.flags == "R" and not packet.data
                          and packet.conn in last_close and 0 <= packet.time - last_close.pop(packet.conn) <= 1):
                    other_segments.add(packet.conn)
            entry = streams.setdefault(packet.conn, {"opened": None, "sent": 0, "first": b"", "questions": set()})
            if packet.outbound:
                if packet.flags == "S" and entry["opened"] is None:
                    entry["opened"] = packet.time
                if packet.data:
                    entry["sent"] += len(packet.data)
                    entry["first"] = entry["first"] or packet.data
            if packet.question:
                entry["questions"].add(packet.question)

    def probe(conn):
        """A validation HTTP probe: exact request, to an answered address."""
        entry = streams[conn]
        request = _request(entry["first"])
        return bool(entry["opened"] is not None and conn[4] == 80 and request
                    and SYSTEM_HTTP.get(request[0]) == request[1] and conn[3] in addresses.get(request[0], ()))

    probes = sorted(streams[conn]["opened"] for conn in streams if probe(conn))

    def stream_class(conn):
        entry = streams[conn]
        peer, port = conn[3], conn[4]
        if port == 853:
            if conn not in other_segments:
                return "inbound_tail"
            # A resolver address alone cannot identify the process sending
            # encrypted data. Only the verified teardown above is exempt.
            return "app"
        if port == 53:
            ours = peer in resolvers and entry["questions"] and entry["questions"] <= names
            return "system" if ours else "app"
        if entry["opened"] is None:
            return "inbound_tail" if entry["sent"] == 0 else "app"
        if probe(conn):
            return "system"
        if port == 443:
            name = _server_name(entry["first"])
            paired = any(abs(entry["opened"] - time) <= SYSTEM_PAIR for time in probes)
            if name in SYSTEM_HTTPS and peer in addresses.get(name, ()) and paired:
                return "system"
        return "app"

    def one(packet):
        if packet.kind == "icmp_error" and packet.about is not None:
            about = packet.about
            if about.conn in streams:
                return stream_class(about.conn)
            # The quoted packet is all there is. A segment that arrived
            # without opening anything, or a bare ACK, FIN or RST the guest
            # sent, belonged to an older connection. Anything else was new.
            old = about.conn and about.conn[0] == "tcp" and about.flags and "S" not in about.flags \
                and (not about.outbound or not about.data)
            return "inbound_tail" if old else "app"
        if not packet.conn:
            return "app"
        if packet.conn[0] == "tcp":
            return stream_class(packet.conn)
        if packet.kind == "dns" and packet.conn[4] == 53 and packet.conn[3] in resolvers and packet.question in names:
            return "system"
        return "app"

    return [one(packet) for packet in packets]


def _error(time, quoted, version, gateway, guests, host, where, outbound, peer):
    """An ICMP error is judged by the packet it quotes: an error about the
    tunnel's outer UDP or about link plumbing is plumbing. An error about
    anything else is the echo of a leak."""
    # The quoted packet travelled the other way: the router answers what
    # the guest sent, and the guest answers what arrived.
    back = None if outbound is None else not outbound
    about = (_v4(time, quoted, gateway, guests, host, True, back) if version == 4
             else _v6(time, quoted, gateway, guests, host, True, back))
    if about.kind == "tunnel":
        return Packet(time, "tunnel_error", f"icmp error for tunnel {where}", outbound, peer)
    if not about.outside:
        return Packet(time, "link_error", f"icmp error for {about.kind} {where}", outbound, peer)
    packet = Packet(time, "icmp_error", f"icmp error for [{about.summary}] {where}", outbound, peer,
                    flow=f"icmp_error for {about.flow}")
    packet.about = about
    return packet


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
    outbound = source in guests or source == "0.0.0.0" if guests else not source.startswith(host)
    if sent is not None:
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
    _details(packet, name, source, sport, target, dport, flags, payload, detail)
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
    outbound = str(source) != "fe80::2" and source not in GLOBAL_V6
    if sent is not None:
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
    _details(packet, name, str(source), sport, str(target), dport, flags, payload, detail)
    return packet


def _window(path, start, end, evidence):
    """Packets up to `end`, starting ten minutes early to learn DNS names."""
    for time, link, frame in read_packets(path, evidence=evidence):
        evidence.setdefault("first", time)
        evidence["last"] = time
        if end is not None and time >= end:
            return
        if start is None or time >= start - 600:
            yield time, link, frame


def judge(path, gateway, start=None, end=None, guests=("10.0.2.15", "10.0.2.16"), samples=25,
          resolvers=RESOLVERS, private_dns=None):
    """Classify the slice [start, end) of one capture, or of several (one per
    emulated NIC), and return the verdict as a dict. PASS requires coverage, tunnel traffic and no app leak."""
    names = {}
    addresses = {}
    kept = []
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
    # Each requested interface must independently bracket the interval.
    # The closing witness stays outside the half-open measurement slice.
    coverage = [{} for _ in paths]
    for time, link, frame in (item for one, info in zip(paths, coverage)
                              for item in _window(one, start, end, info)):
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
                # Only what the network's own resolver said counts as the
                # address of a validation or Private DNS host.
                if packet.conn and packet.conn[3] in resolvers:
                    addresses.setdefault(name, set()).add(address)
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
            kept.append(packet)
            outside[packet.kind] = outside.get(packet.kind, 0) + 1
            outbound += bool(packet.outbound)
            if packet.peer:
                peers[packet.peer] = peers.get(packet.peer, 0) + 1
            flows[packet.flow] = flows.get(packet.flow, 0) + 1
            if packet.starts and packet.outbound:
                opened[packet.flow] = opened.get(packet.flow, 0) + 1
    # Two captures are read one after the other. The classes need time order.
    kept.sort(key=lambda packet: packet.time)
    sorted_into = sort_outside(kept, addresses, resolvers, private_dns)
    classes = {"app": 0, "system": 0, "inbound_tail": 0}
    by_class = {"app": {}, "system": {}, "inbound_tail": {}}
    app_started = {}
    for packet, group in zip(kept, sorted_into):
        classes[group] += 1
        label = _labelled(packet.flow, names)
        by_class[group][label] = by_class[group].get(label, 0) + 1
        if group == "app" and packet.starts and packet.outbound:
            app_started[label] = app_started.get(label, 0) + 1
        # The first packets overall, the first three of every kind, and
        # the first twenty that count against the verdict.
        seen = per_kind.get(packet.kind, 0)
        per_kind[packet.kind] = seen + 1
        counted = per_kind.get("class app", 0)
        if group == "app":
            per_kind["class app"] = counted + 1
        if len(listed) < samples or seen < 3 or (group == "app" and counted < 20):
            listed.append({"time": round(packet.time, 3), "kind": packet.kind, "class": group,
                           "from_guest": bool(packet.outbound),
                           "packet": packet.summary + (f" ({names[packet.peer]})" if packet.peer in names else "")})
    incomplete = any("first" not in info or info.get("truncated")
                     or (start is not None and info["first"] > start)
                     or (end is not None and info["last"] < end) for info in coverage)
    def verdict(violations):
        if violations:
            return "fail"
        return "inconclusive" if incomplete or not counts["tunnel"] else "pass"

    leaked = sum(outside.values())
    top = lambda flows: dict(sorted(flows.items(), key=lambda item: -item[1])[:40])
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
        "classes": classes,
        "app_flows": top(by_class["app"]), "system_flows": top(by_class["system"]),
        "inbound_tail_flows": top(by_class["inbound_tail"]),
        # App packets the guest sent to start something: the real leaks.
        "app_started": app_started,
        "coverage": coverage, "complete": bool(paths) and not incomplete,
        "strict_verdict": verdict(leaked),
        "verdict": verdict(classes["app"]),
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
                if evidence is not None:
                    evidence["truncated"] = True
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
    parser.add_argument("--resolver", action="append",
                        help="resolver the underlying network handed out (repeatable, default 10.0.2.3 and fec0::3)")
    parser.add_argument("--private-dns", help="Private DNS provider hostname configured in Android, if any")
    parser.add_argument("--require-tunnel", action="store_true", help="fail when no tunnel packet is in the slice")
    args = parser.parse_args(argv)
    address, _, port = args.gateway.rpartition(":")
    result = judge(args.capture, (address, int(port)), args.start, args.end,
                   tuple(args.guest) if args.guest else ("10.0.2.15", "10.0.2.16"),
                   resolvers=tuple(args.resolver) if args.resolver else RESOLVERS, private_dns=args.private_dns)
    if args.control:
        result["control"] = control(result)
        ok = result["complete"] and result["control"]["ipv4_https"] and result["control"]["dns"]
    else:
        ok = result["verdict"] == "pass" and (result["tunnel"] > 0 or not args.require_tunnel)
    json.dump(result, sys.stdout, indent=1)
    print()
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
