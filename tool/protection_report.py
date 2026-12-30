"""Replay disposable emulator trials, emitting only counts and relative delays."""
import argparse
from collections import Counter
import json
from pathlib import Path
import struct
import re

import pcap_verdict as pcap
from lifecycle_lab import GATEWAY, RESOLVERS
from recovery_clock import EVENTS
from route_evidence import Evidence

GUESTS = {"10.0.2.15", "10.0.2.16"}
SCENARIOS = {"doze_boot_lockdown", "dns_private_hostname", "dns_private_opportunistic",
             "dns_direct", "dns_encrypted", "ipv6_blackhole", "dns_link_names","doze", "doze_lockdown", "free_process_death", "free_death_lockdown",
             "free_recovery_stress", "process_kill_all_lockdown", "process_kill_lockdown",
             "wifi_cellular", "ipv6_after_switch"}


def outbound(files, start, end):
    # A first outer datagram is only a timing reference. It cannot tell us
    # whether a connection is authenticated, or who owns a system socket.
    first = None
    for path in files:
        for ts, link, frame in pcap._window(path, None, first or end, {}):
            try:
                q = pcap.classify(ts, link, frame, GATEWAY, GUESTS)
            except (IndexError, ValueError, struct.error):
                continue
            if q.outbound and q.kind == "tunnel":
                first = ts
                break
    if first is None:
        return None
    totals = Counter()
    for path in files:
        evidence = Evidence(start, end, first)
        for ts, link, frame in pcap._window(path, None, end, {}):
            try:
                packet = pcap.classify(ts, link, frame, GATEWAY, GUESTS)
                if packet.outbound and packet.kind != "tunnel":
                    evidence.add(packet)
            except (IndexError, ValueError, struct.error):
                evidence.counts["unparsed"] += 1
        totals.update(evidence.counts)
    return dict(totals)


def offsets(record):
    return {k: v for k, v in record.get("elapsed_ms", {}).items()
            if k in EVENTS and (v is None or type(v) is int and v >= 0)}


def report(directory):
    data = json.loads((directory / "results.json").read_text())
    files = [str(directory / ("capture-" + link + ".pcap")) for link in ("cell", "wifi")]
    rows = data["results"]
    valid = (data.get("valid") is True and rows and rows[0]["scenario"] == "control"
             and rows[0].get("result") == "pass" and len(rows) > 1)
    if not valid:
        raise ValueError("invalid control")
    for row in rows[1:]:
        if row["scenario"] not in SCENARIOS or "from_run" in row:
            raise ValueError("use a fresh protection trial")
        live = row["result"] if row.get("result") in ("pass", "fail", "inconclusive") else "blocked"
        if "capture" not in row:
            yield {"scenario": row["scenario"], "live": live, "strict_replay": "inconclusive",
                   "complete": False, "outbound": None, "elapsed_ms": offsets(row)}
            continue
        capture = row["capture"]
        start, end = capture["capture_start"], capture["capture_end"]
        provider = "one.one.one.one" if row["scenario"] in ("dns_private_hostname", "dns_link_names") else None
        replay = pcap.judge(files, GATEWAY, start, end, resolvers=RESOLVERS, private_dns=provider)
        counts = outbound(files, start, end)
        device = {k: v for k, v in data.get("device", {}).items()
                  if k in ("api", "patch", "play") and isinstance(v, str)
                  and re.fullmatch(r"[0-9.-]{1,20}", v)}
        socket_counts = row.get("socket_evidence", {}).get("outbound_tls_port_payload_frames", {})
        yield {"device": device,
               "socket_frames": {k: v for k, v in socket_counts.items()
                                 if k in ("play_services_uid", "other_uid", "unknown") and type(v) is int},
               "scenario": row["scenario"], "live": live, "strict_replay": replay["strict_verdict"],
               "complete": replay["complete"], "classes": replay["classes"], "outbound": counts,
               "exit_verified": (row["functional"].get("ok") is True) if "functional" in row else None,
               "elapsed_ms": offsets(row),
               **{k: offsets(row[k]) for k in ("repeat", "gateway_unreachable") if k in row}}


def outcome(rows):
    if any("fail" in (r["live"], r["strict_replay"]) for r in rows):
        return 1
    if not rows or any(r["live"] != "pass" or r["strict_replay"] != "pass" or not r["complete"]
                       or r.get("exit_verified") is False
                       or r["outbound"] is None or r["outbound"].get("unparsed") for r in rows):
        return 2
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    parser.add_argument("--expect", nargs="+", choices=sorted(SCENARIOS))
    args = parser.parse_args()
    try:
        rows = list(report(args.run))
    except (ValueError, KeyError, OSError, TypeError, IndexError, struct.error):
        print('{"evidence":"inconclusive"}')
        return 2
    print(json.dumps(rows))
    if args.expect and Counter(args.expect) != Counter(r["scenario"] for r in rows):
        return 2
    return outcome(rows)


if __name__ == "__main__":
    raise SystemExit(main())
