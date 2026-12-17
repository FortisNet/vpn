"""Summarize metadata from tcpdump -tt -nn filtered to the test gateway UDP ports.

Input is IPv4 packet summaries on stdin, never payloads. A burst starts
after at least the indicated quiet interval. These are packet timing
proxies, not observed cellular radio states or energy measurements.
"""
import argparse
import ipaddress
import json
import re
import sys

LINE = re.compile(
    r"^(\d+)\.(\d{1,9}) IP ([\d.]+)\.\d+ > ([\d.]+)\.\d+: UDP, length (\d+)$"
)


def bursts(times, gap_ms):
    return int(bool(times)) + sum(
        b - a >= gap_ms * 1_000_000 for a, b in zip(times, times[1:])
    )


def covered_ms(times, tail_ms):
    """Union of fixed post-packet activity windows, including the final tail."""
    if not times:
        return 0
    tail = tail_ms * 1_000_000
    return round((tail + sum(min(b - a, tail) for a, b in zip(times, times[1:]))) / 1_000_000)


def summarize(lines, gateways):
    both, tx, rx = [], [], []
    payload = 0
    for number, line in enumerate(lines, 1):
        match = LINE.fullmatch(line.strip())
        if not match:
            raise ValueError(f"Unexpected packet summary at line {number}")
        seconds, fraction, src, dst, size = match.groups()
        if (src in gateways) == (dst in gateways):
            raise ValueError(f"Expected one gateway at line {number}")
        stamp = int(seconds) * 1_000_000_000 + int(fraction.ljust(9, "0"))
        both.append(stamp)
        (tx if dst in gateways else rx).append(stamp)
        payload += int(size)
    if not tx or not rx:
        raise ValueError("Expected bidirectional traffic")
    # Different emulator threads can deliver adjacent timestamps out of order.
    for times in (both, tx, rx):
        times.sort()
    return {
        "outbound": len(tx), "inbound": len(rx), "udp_payload_bytes": payload,
        "bursts": {gap: {"outbound": bursts(tx, gap), "both": bursts(both, gap),
                         "covered_ms": covered_ms(both, gap)}
                   for gap in (20, 50, 100, 200, 500)},
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gateway", nargs="+", type=ipaddress.IPv4Address)
    print(json.dumps(summarize(sys.stdin, set(map(str, parser.parse_args().gateway)))))
