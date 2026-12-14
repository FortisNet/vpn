"""Read 30 seconds of FortisLab app CPU and memory counters. No route changes."""
import csv
import re
import subprocess
import sys
import time

APP = "io.fortisnet.vpn"


def device(*args):
    return subprocess.check_output(
        ["adb", "-s", "emulator-5584", *args], text=True, timeout=8
    ).strip()


def sample(pid):
    raw = device("shell", "run-as", APP, "cat", f"/proc/{pid}/stat")
    fields = raw.rsplit(") ", 1)[1].split()  # first field after comm is state (3)
    stamp = time.monotonic()
    info = device("shell", "dumpsys", "meminfo", str(pid))
    memory = re.search(r"TOTAL PSS:\s*(\d+)\s+TOTAL RSS:\s*(\d+)\s+TOTAL SWAP PSS:\s*(\d+)", info)
    if not memory or device("shell", "pidof", APP) != pid:
        raise RuntimeError("missing memory counters or process changed")
    return stamp, fields[19], int(fields[11]) + int(fields[12]), memory.groups()


def main():
    if (device("emu", "avd", "name").splitlines()[0] != "FortisLab" or
            device("shell", "getprop", "ro.hardware") != "ranchu"):
        sys.exit("FortisLab emulator required")
    pid = device("shell", "pidof", APP)
    if not pid.isdecimal():
        sys.exit("expected one running VPN app")
    hz = int(device("shell", "getconf", "CLK_TCK"))
    output = csv.writer(sys.stdout, lineterminator="\n")
    output.writerow(["elapsed_s", "interval_s", "cpu_ticks", "ticks_per_s", "cpu_one_core_pct",
                     "total_pss_kib", "rss_kib", "swap_pss_kib"])
    start, instance, ticks, _ = sample(pid)
    previous = start
    for i in range(1, 7):
        time.sleep(max(0, start + 5 * i - time.monotonic()))
        now, identity, counter, memory = sample(pid)
        if identity != instance or counter < ticks:
            sys.exit("VPN app restarted during sampling")
        seconds = now - previous
        output.writerow([round(now - start, 3), round(seconds, 3), counter - ticks, hz,
                         round(100 * (counter - ticks) / hz / seconds, 2), *memory])
        previous, ticks = now, counter


if __name__ == "__main__":
    main()
