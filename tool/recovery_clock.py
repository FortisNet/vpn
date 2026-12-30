"""Elapsed milliseconds from an emulator kill. No device identifiers or raw logs."""
import re
from decimal import Decimal

EVENTS = ("LOST", "REQUEST", "START", "INTERFACE", "AUTH", "EXIT", "STANDBY")


def kill_owner(lab, app, *processes):
    """Only called from the disposable FortisLab harness after checking its owner."""
    if not processes or not all(re.fullmatch(r"[1-9][0-9]*", pid) for pid in processes):
        raise ValueError("Expected a running emulator process")
    # /proc/uptime uses the same boot clock as elapsedRealtime, rounded down
    # to 10 ms. Sample immediately before signalling, inside the same shell.
    result = lab.sh(f"cat /proc/uptime && run-as {app} kill -9 {' '.join(processes)} && echo killed")
    if not result.strip().endswith("killed"):
        raise RuntimeError("Could not terminate test process")
    return int(Decimal(result.split()[0]) * 1000)


def milestones(text, origin):
    """Missing evidence remains null. Do not pair an old exit with a new TUN."""
    times = dict.fromkeys(EVENTS)
    for line in text.splitlines():
        match = re.fullmatch(r"([A-Z]+) ([0-9]+)", line.strip())
        if not match:
            continue
        key, raw = match.groups()
        t = int(raw) - origin
        if t < 0 or key not in times or times[key] is not None:
            continue
        prior = {"INTERFACE": "START", "AUTH": "INTERFACE", "EXIT": "AUTH",
                 "STANDBY": "AUTH"}.get(key)
        if prior and (times[prior] is None or times[prior] > t):
            continue
        times[key] = t
    return times


def observe(lab, origin):
    return milestones(lab.adb("logcat", "-d", "-v", "raw", "-s", "FortisClock:I"), origin)
