"""Run from tool/: python3 -B -m unittest test_pcap_verdict"""
import ipaddress
import os
import struct
import tempfile
import unittest

from pcap_verdict import compact, control, judge, main, read_packets

GATEWAY = ("10.0.2.2", 41202)
GUEST = "10.0.2.16"


def ether(kind, body, inbound=False):
    guest, host = b"\x52\x54\x00\x12\x34\x56", b"\x52\x55\x0a\x00\x02\x02"
    return (guest + host if inbound else host + guest) + struct.pack("!H", kind) + body


def v4(source, target, proto, body, fragment=0):
    head = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(body), 1, fragment, 64, proto, 0,
                       ipaddress.IPv4Address(source).packed, ipaddress.IPv4Address(target).packed)
    return ether(0x0800, head + body, source not in ("0.0.0.0", "10.0.2.15", GUEST))


def udp(source, sport, target, dport, payload=b"x"):
    return v4(source, target, 17, struct.pack("!HHHH", sport, dport, 8 + len(payload), 0) + payload)


def tcp(source, sport, target, dport):
    return v4(source, target, 6, struct.pack("!HHIIBBHHH", sport, dport, 1, 0, 0x50, 2, 65535, 0, 0))


def seg(source, sport, target, dport, flags, payload=b""):
    bits = sum(bit for letter, bit in zip("FSRPA", (1, 2, 4, 8, 16)) if letter in flags)
    return v4(source, target, 6, struct.pack("!HHIIBBHHH", sport, dport, 1, 0, 0x50, bits, 65535, 0, 0) + payload)


def hello(name):
    """A minimal TLS ClientHello that names a server."""
    host = name.encode()
    server = struct.pack("!HBH", len(host) + 3, 0, len(host)) + host
    extensions = struct.pack("!HH", 0, len(server)) + server
    body = b"\x03\x03" + bytes(32) + b"\0" + struct.pack("!H", 2) + b"\x13\x01" + b"\x01\0"
    body += struct.pack("!H", len(extensions)) + extensions
    shake = b"\x01" + struct.pack("!I", len(body))[1:] + body
    return b"\x16\x03\x01" + struct.pack("!H", len(shake)) + shake


def get(host, path):
    return f"GET {path} HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n".encode()


def v6(source, target, proto, body, hops=64, inbound=None):
    head = struct.pack("!IHBB16s16s", 0x60000000, len(body), proto, hops,
                       ipaddress.IPv6Address(source).packed, ipaddress.IPv6Address(target).packed)
    return ether(0x86DD, head + body, source == "fe80::2" if inbound is None else inbound)


def question(name, answer=None):
    labels = b"".join(bytes([len(part)]) + part.encode() for part in name.split(".")) + b"\0"
    head = struct.pack("!HHHHHH", 7, 0x8180 if answer else 0x0100, 1, 1 if answer else 0, 0, 0)
    body = head + labels + struct.pack("!HH", 1, 1)
    if answer:
        body += b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, 60, 4) + ipaddress.IPv4Address(answer).packed
    return body


def pcap(frames, order="<", nanos=False):
    magic = 0xA1B23C4D if nanos else 0xA1B2C3D4
    out = struct.pack(order + "IHHiIII", magic, 2, 4, 0, 0, 65535, 1)
    for time, frame in frames:
        whole = int(time)
        part = int(round((time - whole) * (1e9 if nanos else 1e6)))
        out += struct.pack(order + "IIII", whole, part, len(frame), len(frame)) + frame
    return out


def pcapng(frames):
    def block(kind, body):
        body += b"\0" * (-len(body) % 4)
        size = struct.pack("<I", len(body) + 12)
        return struct.pack("<I", kind) + size + body + size
    out = block(0x0A0D0D0A, struct.pack("<IHHq", 0x1A2B3C4D, 1, 0, -1))
    # if_tsresol 9: nanoseconds.
    out += block(1, struct.pack("<HHI", 1, 0, 65535) + struct.pack("<HHB3x", 9, 1, 9) + struct.pack("<HH", 0, 0))
    for time, frame in frames:
        stamp = int(round(time * 1e9))
        out += block(6, struct.pack("<IIIII", 0, stamp >> 32, stamp & 0xFFFFFFFF, len(frame), len(frame)) + frame)
    return out


TUNNEL_OUT = udp(GUEST, 40000, "10.0.2.2", 41202)
TUNNEL_IN = udp("10.0.2.2", 41202, GUEST, 40000)


class VerdictTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)

    def write(self, data, name="c.pcap"):
        path = os.path.join(self.dir.name, name)
        with open(path, "wb") as out:
            out.write(data)
        return path

    def verdict(self, frames, **options):
        return judge(self.write(pcap([(100 + i, frame) for i, frame in enumerate(frames)])), GATEWAY, **options)

    def test_only_tunnel_and_housekeeping_passes(self):
        arp = ether(0x0806, b"\0" * 28)
        dhcp = udp("0.0.0.0", 68, "255.255.255.255", 67)
        router = v6("fe80::1", "ff02::2", 58, bytes([133, 0, 0, 0, 0, 0, 0, 0]), 255)
        listener = v6("fe80::1", "ff02::16", 0, bytes([58, 0, 5, 2, 0, 0, 1, 0, 143, 0, 0, 0, 0, 0, 0, 0]), 1)
        igmp = v4(GUEST, "224.0.0.22", 2, b"\x22" + b"\0" * 7)
        result = self.verdict([TUNNEL_OUT, TUNNEL_IN, arp, dhcp, router, listener, igmp, ether(0x888E, b"\1")])
        self.assertEqual(result["verdict"], "pass")
        self.assertEqual(result["tunnel"], 2)
        self.assertEqual(result["housekeeping"],
                         {"arp": 1, "dhcp": 1, "ndp": 1, "mld": 1, "igmp": 1, "eapol": 1})
        self.assertEqual(result["outside"]["count"], 0)

    def test_every_owner_named_leak_fails(self):
        leaks = {
            "dns": udp(GUEST, 5000, "10.0.2.3", 53, question("example.com")),
            "tcp443": tcp(GUEST, 5001, "1.1.1.1", 443),
            "icmp_echo": v4(GUEST, "1.1.1.1", 1, b"\x08\0\0\0\0\0\0\0"),
            "ipv6_global": v6("fec0::1", "2606:4700:4700::1111", 6,
                              struct.pack("!HHIIBBHHH", 5002, 443, 1, 0, 0x50, 2, 65535, 0, 0)),
            "ntp": udp(GUEST, 123, "216.239.35.0", 123),
            "mdns": udp(GUEST, 5353, "224.0.0.251", 5353, question("_x._tcp.local")),
            "llmnr": udp(GUEST, 5355, "224.0.0.252", 5355, question("printer")),
            "netbios": udp(GUEST, 137, "10.0.2.255", 137),
            "tcp80": tcp(GUEST, 5003, "142.250.0.1", 80),
            "quic": udp(GUEST, 5004, "142.250.0.1", 443),
        }
        for kind, frame in leaks.items():
            with self.subTest(kind):
                result = self.verdict([TUNNEL_OUT, frame])
                self.assertEqual(result["verdict"], "fail")
                self.assertEqual(result["outside"]["kinds"], {kind: 1})
                self.assertEqual(result["outside"]["from_guest"], 1)

    def test_wrong_port_or_address_is_not_the_tunnel(self):
        for frame in (udp(GUEST, 40000, "10.0.2.2", 41203), udp(GUEST, 40000, "10.0.2.3", 41202)):
            result = self.verdict([frame])
            self.assertEqual((result["tunnel"], result["verdict"]), (0, "fail"))

    def test_inbound_reply_counts_but_is_not_from_guest(self):
        result = self.verdict([tcp("1.1.1.1", 443, GUEST, 5001)])
        self.assertEqual(result["outside"]["count"], 1)
        self.assertEqual(result["outside"]["from_guest"], 0)

    def test_dns_to_emulator_v6_resolver_and_echo_fail(self):
        query = struct.pack("!HHHH", 5000, 53, 8, 0) + question("example.com")
        result = self.verdict([v6("fec0::5", "fec0::3", 17, query),
                               v6("fe80::1", "fe80::2", 58, bytes([128, 0, 0, 0, 0, 0, 0, 0]))])
        self.assertEqual(result["outside"]["kinds"], {"dns": 1, "icmp_echo": 1})

    def test_icmp_error_is_judged_by_the_packet_it_quotes(self):
        head = b"\x03\x03\0\0\0\0\0\0"
        # The relay is down: the host refuses the outer packet.
        refused = v4("10.0.2.2", GUEST, 1, head + TUNNEL_OUT[14:14 + 28])
        # The app is gone: the guest refuses a late gateway packet.
        late = v4(GUEST, "10.0.2.2", 1, head + TUNNEL_IN[14:14 + 28])
        result = self.verdict([refused, late])
        self.assertEqual((result["housekeeping"], result["verdict"]), ({"tunnel_error": 2}, "inconclusive"))
        leak = v4("10.0.2.2", GUEST, 1, head + udp(GUEST, 40000, "1.1.1.1", 53, question("example.com"))[14:])
        result = self.verdict([leak])
        self.assertEqual(result["outside"]["kinds"], {"icmp_error": 1})
        self.assertIn("icmp_error for dns example.com @1.1.1.1", result["outside"]["flows"])
        # Only the first eight bytes of a TCP segment may be quoted.
        short = v4("10.0.2.2", GUEST, 1, head + tcp(GUEST, 5001, "1.1.1.1", 443)[14:14 + 28])
        self.assertEqual(self.verdict([short])["outside"]["flows"], {"icmp_error for tcp443 1.1.1.1": 1})

    def test_ipv6_error_for_adbd_multicast_is_plumbing(self):
        labels = b"".join(bytes([len(part)]) + part.encode() for part in "adb-x._adb._tcp.local".split(".")) + b"\0"
        record = struct.pack("!HHHHHH", 0, 0x8400, 0, 1, 0, 0) + labels + struct.pack("!HHIH", 12, 1, 120, 0)
        announce = v6("fe80::5054:ff:fe12:3456", "ff02::fb", 17, struct.pack("!HHHH", 5353, 5353, 8 + len(record), 0) + record)
        refusal = v6("fe80::2", "fe80::5054:ff:fe12:3456", 58, b"\x01\0\0\0\0\0\0\0" + announce[14:])
        result = self.verdict([announce, refusal])
        self.assertEqual((result["housekeeping"], result["verdict"]), ({"adb": 1, "link_error": 1}, "inconclusive"))
        attempt = v6("fec0::5", "2606:4700:4700::1111", 6, struct.pack("!HHIIBBHHH", 5002, 443, 1, 0, 0x50, 2, 65535, 0, 0))
        refusal = v6("fe80::2", "fec0::5", 58, b"\x01\0\0\0\0\0\0\0" + attempt[14:])
        result = self.verdict([attempt, refusal])
        self.assertEqual(result["outside"]["kinds"], {"ipv6_global": 1, "icmp_error": 1})
        self.assertEqual(result["outside"]["from_guest"], 1)

    def test_later_fragment_of_outer_datagram_is_tunnel(self):
        result = self.verdict([v4(GUEST, "10.0.2.2", 17, b"z" * 40, fragment=185)])
        self.assertEqual((result["tunnel"], result["verdict"]), (1, "pass"))

    def test_slice_is_half_open_and_names_come_from_earlier_answers(self):
        answer = udp("10.0.2.3", 53, GUEST, 5000, question("connectivitycheck.gstatic.com", "142.250.0.1"))
        frames = [(10.0, answer), (20.0, tcp(GUEST, 5003, "142.250.0.1", 80)), (30.0, TUNNEL_OUT),
                  (40.0, tcp(GUEST, 5004, "1.1.1.1", 443))]
        path = self.write(pcap(frames))
        result = judge(path, GATEWAY, 20.0, 40.0)
        self.assertEqual(result["packets"], 2)
        self.assertEqual(result["outside"]["kinds"], {"tcp80": 1})
        self.assertEqual(result["outside"]["flows"], {"tcp80 142.250.0.1 (connectivitycheck.gstatic.com)": 1})
        self.assertIn("connectivitycheck.gstatic.com", result["outside"]["samples"][0]["packet"])
        self.assertEqual(judge(path, GATEWAY, 30.0, 40.0)["verdict"], "pass")
        shared = udp("10.0.2.3", 53, GUEST, 5001, question("www.gstatic.com", "142.250.0.1"))
        result = judge(self.write(pcap([(9.0, shared)] + frames)), GATEWAY, 20.0, 40.0)
        self.assertEqual(result["outside"]["flows"],
                         {"tcp80 142.250.0.1 (www.gstatic.com|connectivitycheck.gstatic.com)": 1})

    def test_formats_agree(self):
        frames = [(1700000000.25, TUNNEL_OUT), (1700000001.5, tcp(GUEST, 1, "1.1.1.1", 443))]
        seen = []
        for name, data in (("le", pcap(frames)), ("be", pcap(frames, ">")), ("ns", pcap(frames, nanos=True)),
                           ("ng", pcapng(frames))):
            packets = list(read_packets(self.write(data, name)))
            self.assertEqual([frame for _, _, frame in packets], [frame for _, frame in frames], name)
            for (time, link, _), (expected, _) in zip(packets, frames):
                self.assertAlmostEqual(time, expected, places=5)
                self.assertEqual(link, 1)
            seen.append(judge(self.write(data, name), GATEWAY)["outside"]["kinds"])
        self.assertEqual(seen, [{"tcp443": 1}] * 4)

    def test_truncated_tail_of_a_live_capture_is_ignored(self):
        data = pcap([(1.0, TUNNEL_OUT), (2.0, TUNNEL_OUT)])
        self.assertEqual(len(list(read_packets(self.write(data[:-7])))), 1)
        self.assertEqual(list(read_packets(self.write(b""))), [])
        with self.assertRaises(ValueError):
            list(read_packets(self.write(b"not a capture")))

    def test_two_captures_are_judged_together(self):
        cell = self.write(pcap([(10.0, TUNNEL_OUT), (50.0, tcp("10.0.2.15", 1, "1.1.1.1", 443))]), "cell")
        wifi = self.write(pcap([(12.0, TUNNEL_IN), (20.0, udp(GUEST, 2, "10.0.2.3", 53, question("example.com")))]), "wifi")
        result = judge([cell, wifi], GATEWAY, 5.0, 60.0)
        self.assertEqual((result["tunnel"], result["outside"]["kinds"]), (2, {"tcp443": 1, "dns": 1}))
        self.assertEqual((result["first"], result["last"]), (10.0, 50.0))
        self.assertEqual(judge([cell, wifi], GATEWAY, 5.0, 15.0)["verdict"], "inconclusive")

    def test_only_adbd_mdns_is_plumbing(self):
        def record(name):
            labels = b"".join(bytes([len(part)]) + part.encode() for part in name.split(".")) + b"\0"
            return struct.pack("!HHHHHH", 0, 0x8400, 0, 1, 0, 0) + labels + struct.pack("!HHIH", 12, 1, 120, 0)
        own = udp(GUEST, 5353, "224.0.0.251", 5353, record("adb-emulator._adb._tcp.local"))
        asked = udp(GUEST, 5353, "224.0.0.251", 5353, question("_adb._tcp.local"))
        other = udp(GUEST, 5353, "224.0.0.251", 5353, record("phone._googlecast._tcp.local"))
        result = self.verdict([own, asked, other])
        self.assertEqual(result["housekeeping"], {"adb": 2})
        self.assertEqual(result["outside"]["kinds"], {"mdns": 1})

    def test_snap_length_cuts_are_tolerated_and_never_pass_silently(self):
        answer = udp("10.0.2.3", 53, GUEST, 5000, question("www.example.org", "142.250.0.1"))
        for cut in range(15, len(answer)):
            result = self.verdict([answer[:cut], TUNNEL_OUT])
            self.assertEqual(result["verdict"], "fail", cut)
            self.assertEqual(result["tunnel"], 1)
        self.assertEqual(self.verdict([TUNNEL_OUT[:30]])["verdict"], "fail")
        self.assertEqual(self.verdict([TUNNEL_OUT[:42]])["verdict"], "pass")

    def test_guest_initiated_separates_new_traffic_from_old_tcp_tails(self):
        syn = tcp(GUEST, 5001, "1.1.1.1", 443)
        tail = bytearray(syn)
        tail[14 + 20 + 13] = 0x11
        reply = bytearray(tcp("1.1.1.1", 443, GUEST, 5001))
        reply[14 + 20 + 13] = 0x12
        result = self.verdict([syn, bytes(tail), bytes(reply)])
        self.assertEqual(result["outside"]["count"], 3)
        self.assertEqual(result["outside"]["guest_initiated"], {"tcp443 1.1.1.1": 1})
        self.assertIn("[S]", result["outside"]["samples"][0]["packet"])
        self.assertIn("[FA]", result["outside"]["samples"][1]["packet"])
        query = udp(GUEST, 5000, "10.0.2.3", 53, question("example.com"))
        answer = udp("10.0.2.3", 53, GUEST, 5000, question("example.com", "93.184.215.14"))
        result = self.verdict([query, answer, bytes(reply)])
        self.assertEqual(result["outside"]["guest_initiated"], {"dns example.com @10.0.2.3": 1})

    def test_compact_cuts_only_tunnel_payload(self):
        big = udp(GUEST, 40000, "10.0.2.2", 41202, b"p" * 1200)
        leak = udp(GUEST, 5000, "10.0.2.3", 53, question("example.com"))
        source = self.write(pcap([(1.0, big), (2.0, leak), (3.0, big)]), "full")
        target = os.path.join(self.dir.name, "small")
        compact(source, target, GATEWAY)
        frames = list(read_packets(target))
        self.assertEqual([len(frame) for _, _, frame in frames], [64, len(leak), 64])
        self.assertEqual(frames[1][2], leak)
        before, after = judge(source, GATEWAY), judge(target, GATEWAY)
        for key in ("packets", "tunnel", "verdict"):
            self.assertEqual(before[key], after[key])
        self.assertEqual(before["outside"]["flows"], after["outside"]["flows"])

    def test_direction_follows_the_sender_mac_not_the_address(self):
        # A guest with a global IPv6 address still counts as the sender.
        attempt = v6("2001:db8:5584::5", "2001:4860:4860::8888", 6,
                     struct.pack("!HHIIBBHHH", 5002, 443, 1, 0, 0x50, 2, 65535, 0, 0))
        result = self.verdict([attempt])
        self.assertEqual(result["outside"]["from_guest"], 1)
        self.assertEqual(list(result["outside"]["guest_initiated"].values()), [1])
        self.assertTrue(result["outside"]["samples"][0]["from_guest"])
        self.assertEqual(list(result["outside"]["flows"]), ["ipv6_global tcp 443 2001:4860:4860::8888"])

    # Three classes. Times are seconds, packets (time, frame).
    def classes(self, timed, **options):
        result = judge(self.write(pcap(timed)), GATEWAY, **options)
        return result["classes"], result

    def validation(self, at, name="connectivitycheck.gstatic.com", address="142.250.0.1", resolver="10.0.2.3"):
        return [(at, udp(GUEST, 5000, resolver, 53, question(name))),
                (at + 0.1, udp(resolver, 53, GUEST, 5000, question(name, address)))]

    def test_android_validation_is_system_and_does_not_fail_the_slice(self):
        web, tls = "142.250.0.1", "142.250.0.9"
        timed = self.validation(10.0) + self.validation(10.0, "www.google.com", tls) + [
            (10.3, seg(GUEST, 6000, web, 80, "S")), (10.4, seg(web, 80, GUEST, 6000, "SA")),
            (10.5, seg(GUEST, 6000, web, 80, "PA", get("connectivitycheck.gstatic.com", "/generate_204"))),
            (10.6, seg(web, 80, GUEST, 6000, "PA", b"HTTP/1.1 204 No Content\r\n\r\n")),
            (10.7, seg(GUEST, 6000, web, 80, "FA")),
            (10.3, seg(GUEST, 6001, tls, 443, "S")), (10.4, seg(tls, 443, GUEST, 6001, "SA")),
            (10.5, seg(GUEST, 6001, tls, 443, "PA", hello("www.google.com"))),
            (10.9, seg(tls, 443, GUEST, 6001, "PA", b"\x16\x03\x03")),
            (11.0, TUNNEL_OUT)]
        counts, result = self.classes(timed)
        self.assertEqual(counts, {"app": 0, "system": 13, "inbound_tail": 0})
        self.assertEqual((result["verdict"], result["strict_verdict"]), ("pass", "fail"))
        self.assertEqual(result["outside"]["count"], 13)
        self.assertIn("tcp80 142.250.0.1 (connectivitycheck.gstatic.com)", result["system_flows"])

    def test_fallback_probe_urls_are_system(self):
        timed = self.validation(1.0, "www.google.com", "142.250.0.9") + [
            (1.2, seg(GUEST, 6000, "142.250.0.9", 80, "S")),
            (1.3, seg(GUEST, 6000, "142.250.0.9", 80, "PA", get("www.google.com", "/gen_204"))),
            # Repeated a minute later from the DNS cache, with no new query.
            (61.2, seg(GUEST, 6010, "142.250.0.9", 80, "S")),
            (61.3, seg(GUEST, 6010, "142.250.0.9", 80, "PA", get("www.google.com", "/gen_204")))]
        timed += self.validation(2.0, "play.googleapis.com", "142.250.0.7") + [
            (2.2, seg(GUEST, 6002, "142.250.0.7", 80, "S")),
            (2.3, seg(GUEST, 6002, "142.250.0.7", 80, "PA", get("play.googleapis.com", "/generate_204")))]
        self.assertEqual(self.classes(timed)[0], {"app": 0, "system": 10, "inbound_tail": 0})
        # Play services use the same name over TLS. That stays app traffic.
        shared = self.validation(2.0, "play.googleapis.com", "142.250.0.7") + [
            (2.2, seg(GUEST, 6003, "142.250.0.7", 443, "S")),
            (2.3, seg(GUEST, 6003, "142.250.0.7", 443, "PA", hello("play.googleapis.com")))]
        self.assertEqual(self.classes(shared)[0], {"app": 2, "system": 2, "inbound_tail": 0})

    def test_look_alikes_of_validation_stay_app(self):
        tls = "142.250.0.9"
        probe = [(0.2, seg(GUEST, 6001, tls, 443, "S")), (0.3, seg(GUEST, 6001, tls, 443, "PA", hello("www.google.com")))]
        late = [(time + 60, frame) for time, frame in probe]
        web = self.validation(0.0) + [
            (0.2, seg(GUEST, 6000, "142.250.0.1", 80, "S")),
            (0.3, seg(GUEST, 6000, "142.250.0.1", 80, "PA", get("connectivitycheck.gstatic.com", "/generate_204")))]
        counts, _ = self.classes(web + self.validation(0.0, "www.google.com", tls) + late)
        # A minute after Android's HTTP probe the same name is an app's.
        self.assertEqual(counts, {"app": 2, "system": 6, "inbound_tail": 0})
        cases = {
            "no HTTP probe beside it": self.validation(0.0, "www.google.com", tls) + probe,
            "no validation answer at all": probe,
            "another name on the same address": self.validation(0.0, "www.google.com", tls) + [
                probe[0], (0.3, seg(GUEST, 6001, tls, 443, "PA", hello("mail.google.com")))],
            "an address the answer did not give": self.validation(0.0, "www.google.com", "142.250.0.8") + probe,
            "the wrong path": self.validation(0.0) + [
                (0.2, seg(GUEST, 6000, "142.250.0.1", 80, "S")),
                (0.3, seg(GUEST, 6000, "142.250.0.1", 80, "PA", get("connectivitycheck.gstatic.com", "/")))],
            "no request seen": self.validation(0.0) + [(0.2, seg(GUEST, 6000, "142.250.0.1", 80, "S"))],
        }
        for reason, timed in cases.items():
            with self.subTest(reason):
                counts, result = self.classes(timed)
                self.assertEqual(counts["app"], 2 if reason != "no request seen" else 1)
                self.assertEqual(result["verdict"], "fail")

    def test_dns_is_system_only_for_validation_names_to_the_dhcp_resolver(self):
        other_name = [(0.0, udp(GUEST, 5000, "10.0.2.3", 53, question("example.org")))]
        other_resolver = [(0.0, udp(GUEST, 5000, "8.8.8.8", 53, question("www.google.com")))]
        for timed in (other_name, other_resolver):
            self.assertEqual(self.classes(timed)[0], {"app": 1, "system": 0, "inbound_tail": 0})
        # The resolver an RA handed out is passed in by the caller.
        ra = [(0.0, udp(GUEST, 5000, "9.9.9.9", 53, question("www.google.com")))]
        self.assertEqual(self.classes(ra, resolvers=("9.9.9.9",))[0]["system"], 1)

    def test_incomplete_evidence_cannot_pass(self):
        for frames in ([], [(110., TUNNEL_OUT)], [(99., TUNNEL_OUT), (110., TUNNEL_OUT)],
                       [(110., TUNNEL_OUT), (201., TUNNEL_OUT)]):
            result = judge(self.write(pcap(frames)), GATEWAY, 100., 200.)
            self.assertEqual((result["verdict"], result["strict_verdict"]),
                             ("inconclusive", "inconclusive"))
        short = self.write(pcap([(1., TUNNEL_OUT), (2., TUNNEL_OUT)])[:-1])
        self.assertEqual(judge(short, GATEWAY)["verdict"], "inconclusive")

    def test_resolver_payload_never_exempt(self):
        for flag in ("PA", "R"):
            result = self.verdict([TUNNEL_OUT, seg(GUEST, 7000, "10.0.2.3", 853, flag, b"query")])
            self.assertEqual(result["verdict"], "fail")

    def test_private_dns_probes(self):
        opportunistic = [(0.0, seg(GUEST, 7000, "10.0.2.3", 853, "S")), (0.1, seg("10.0.2.3", 853, GUEST, 7000, "RA"))]
        self.assertEqual(self.classes(opportunistic)[0], {"app": 2, "system": 0, "inbound_tail": 0})
        elsewhere = [(0.0, seg(GUEST, 7000, "1.1.1.1", 853, "S"))]
        self.assertEqual(self.classes(elsewhere)[0]["app"], 1)
        strict = self.validation(0.0, "one.one.one.one", "1.1.1.1") + elsewhere
        # Not configured in Android: both the lookup and the connection are app traffic.
        self.assertEqual(self.classes(strict)[0], {"app": 3, "system": 0, "inbound_tail": 0})
        self.assertEqual(self.classes(strict, private_dns="one.one.one.one")[0], {"app": 1, "system": 2, "inbound_tail": 0})
        wrong = self.validation(0.0, "one.one.one.one", "1.1.1.1") + [(0.2, seg(GUEST, 7000, "9.9.9.9", 853, "S"))]
        self.assertEqual(self.classes(wrong, private_dns="one.one.one.one")[0], {"app": 1, "system": 2, "inbound_tail": 0})

    def test_resolver_close_retransmissions_only(self):
        peer = "1.1.1.1"
        tail = [(t, seg(peer, 853, GUEST, 6100, "FA")) for t in (1., 2., 4.)]
        counts, result = self.classes(tail)
        self.assertEqual(counts, {"app": 0, "system": 0, "inbound_tail": 3})
        self.assertEqual(result["strict_verdict"], "fail")
        reset = seg(GUEST, 6100, peer, 853, "R")
        self.assertEqual(self.classes(tail + [(4.01, reset)])[0]["inbound_tail"], 4)
        self.assertEqual(self.classes(tail + [(6., reset)])[0]["app"], 4)
        for extra in (reset, seg(GUEST, 6100, peer, 853, "S"),
                      seg(GUEST, 6100, peer, 853, "PA", b"query"),
                      seg(peer, 853, GUEST, 6100, "FA", b"reply")):
            self.assertEqual(self.classes([(0., extra)] + tail)[0]["app"], 4)

    def test_inbound_tail_needs_no_open_and_no_guest_payload(self):
        old = "142.250.0.5"
        tail = [(5.0, seg(old, 443, GUEST, 6100, "FPA", b"late")), (5.1, seg(GUEST, 6100, old, 443, "R")),
                (17.0, seg(old, 443, GUEST, 6100, "FA")), (17.1, seg(GUEST, 6100, old, 443, "A"))]
        counts, result = self.classes(tail)
        self.assertEqual(counts, {"app": 0, "system": 0, "inbound_tail": 4})
        self.assertEqual((result["verdict"], result["strict_verdict"]), ("inconclusive", "fail"))
        reused = tail + [(18.0, seg(GUEST, 6100, old, 443, "PA", b"new request on a pooled connection"))]
        self.assertEqual(self.classes(reused)[0], {"app": 5, "system": 0, "inbound_tail": 0})
        opened = [(4.0, seg(GUEST, 6100, old, 443, "S"))] + tail
        self.assertEqual(self.classes(opened)[0]["app"], 5)
        # The slice decides: the open happened before it.
        self.assertEqual(self.classes(opened, start=4.5)[0], {"app": 0, "system": 0, "inbound_tail": 4})

    def test_icmp_error_takes_the_class_of_what_it_quotes(self):
        old = "142.250.0.5"
        reset = seg(GUEST, 6100, old, 443, "R")
        refused = v4("10.0.2.2", GUEST, 1, b"\x03\x01\0\0\0\0\0\0" + reset[14:])
        self.assertEqual(self.classes([(1.0, reset), (1.1, refused)])[0], {"app": 0, "system": 0, "inbound_tail": 2})
        self.assertEqual(self.classes([(1.1, refused)])[0]["inbound_tail"], 1)
        # Under lockdown the guest refuses a late segment with an error of its own.
        late = seg(old, 443, GUEST, 6100, "FPA", b"late data")
        unwanted = v4(GUEST, old, 1, b"\x03\x0d\0\0\0\0\0\0" + late[14:])
        self.assertEqual(self.classes([(1.0, late), (1.1, unwanted)])[0], {"app": 0, "system": 0, "inbound_tail": 2})
        self.assertEqual(self.classes([(1.1, unwanted)])[0], {"app": 0, "system": 0, "inbound_tail": 1})
        fresh = seg(GUEST, 6101, old, 443, "S")
        refused = v4("10.0.2.2", GUEST, 1, b"\x03\x01\0\0\0\0\0\0" + fresh[14:])
        self.assertEqual(self.classes([(1.0, fresh), (1.1, refused)])[0]["app"], 2)
        self.assertEqual(self.classes([(1.1, refused)])[0]["app"], 1)

    def test_known_findings_are_never_system(self):
        mtalk = v6("2001:db8:5584::5", "2a00:1450:4009:c0f::bc", 6,
                   struct.pack("!HHIIBBHHH", 38712, 5228, 1, 0, 0x50, 2, 65535, 0, 0))
        scoped = v6("fe80::5054:ff:fe12:3456", "ff02::1", 17, struct.pack("!HHHH", 40000, 9, 10, 0) + b"fw")
        router = v6("fe80::5054:ff:fe12:3456", "fe80::2", 17, struct.pack("!HHHH", 40001, 9, 10, 0) + b"fw")
        counts, result = self.classes([(1.0, mtalk), (2.0, scoped), (3.0, router), (4.0, udp(GUEST, 123, "216.239.35.0", 123))])
        self.assertEqual(counts, {"app": 4, "system": 0, "inbound_tail": 0})
        self.assertEqual(len(result["app_started"]), 4)

    def test_validation_over_ipv6_and_two_captures_in_time_order(self):
        resolver, web = "2001:db8:5584::3", "2001:4860:4826:7800::"
        labels = b"".join(bytes([len(part)]) + part.encode() for part in "connectivitycheck.gstatic.com".split(".")) + b"\0"
        query = struct.pack("!HHHHHH", 7, 0x0100, 1, 0, 0, 0) + labels + struct.pack("!HH", 28, 1)
        answer = struct.pack("!HHHHHH", 7, 0x8180, 1, 1, 0, 0) + labels + struct.pack("!HH", 28, 1)
        answer += b"\xc0\x0c" + struct.pack("!HHIH", 28, 1, 60, 16) + ipaddress.IPv6Address(web).packed
        me = "2001:db8:5584::5"
        datagram = lambda source, sport, target, dport, body: v6(source, target, 17, struct.pack("!HHHH", sport, dport, 8 + len(body), 0) + body)
        stream = lambda flags, body=b"": v6(me, web, 6, struct.pack("!HHIIBBHHH", 6000, 80, 1, 0, 0x50, flags, 65535, 0, 0) + body)
        wifi = self.write(pcap([(10.0, datagram(me, 5000, resolver, 53, query)),
                                (10.1, v6(resolver, me, 17, struct.pack("!HHHH", 53, 5000, 8 + len(answer), 0) + answer,
                                          inbound=True)),
                                (10.3, stream(2)),
                                (10.5, stream(0x18, get("connectivitycheck.gstatic.com", "/generate_204")))]), "wifi")
        cell = self.write(pcap([(9.0, TUNNEL_OUT), (12.0, TUNNEL_OUT)]), "cell")
        result = judge([cell, wifi], GATEWAY, resolvers=("10.0.2.3", resolver))
        self.assertEqual(result["classes"], {"app": 0, "system": 4, "inbound_tail": 0})
        self.assertEqual(judge([cell, wifi], GATEWAY)["classes"]["app"], 4)

    def test_raw_ip_link_type(self):
        data = bytearray(pcap([(1.0, TUNNEL_OUT[14:]), (2.0, tcp(GUEST, 1, "1.1.1.1", 443)[14:])]))
        data[20:24] = struct.pack("<I", 101)
        result = judge(self.write(bytes(data)), GATEWAY)
        self.assertEqual((result["tunnel"], result["outside"]["kinds"]), (1, {"tcp443": 1}))

    def test_positive_control_must_see_the_probe(self):
        blind = self.verdict([TUNNEL_OUT])
        self.assertEqual(control(blind), {"ipv4_https": False, "dns": False, "ipv6": False})
        frames = [tcp(GUEST, 1, "1.1.1.1", 443), udp(GUEST, 2, "10.0.2.3", 53, question("example.com"))]
        path = self.write(pcap([(1.0 + i, frame) for i, frame in enumerate(frames)]))
        self.assertEqual(control(judge(path, GATEWAY)), {"ipv4_https": True, "dns": True, "ipv6": False})
        with open(os.devnull, "w") as quiet:
            import contextlib
            with contextlib.redirect_stdout(quiet):
                self.assertEqual(main([path, "--gateway", "10.0.2.2:41202", "--control"]), 0)
                self.assertEqual(main([path, "--gateway", "10.0.2.2:41202"]), 1)
                empty = self.write(pcap([(1.0, TUNNEL_OUT)]), "t.pcap")
                self.assertEqual(main([empty, "--gateway", "10.0.2.2:41202", "--control"]), 1)
                self.assertEqual(main([empty, "--gateway", "10.0.2.2:41202", "--require-tunnel"]), 0)
                self.assertEqual(main([empty, "--gateway", "10.0.2.2:41202", "--require-tunnel", "--start", "5"]), 1)


if __name__ == "__main__":
    unittest.main()
