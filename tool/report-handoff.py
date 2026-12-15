"""Aggregate complete FW_BENCH_CAP loopback runs. All timings are host-local."""
import csv
import itertools
import statistics
import sys
from pathlib import Path

aegis = sys.argv[1:2] == ["--aegis"]
if aegis:
    del sys.argv[1]
groups = {}
for log in sys.argv[1:]:
    for row in csv.reader(Path(log).read_text().splitlines()):
        if not row or row[0] != "sample":
            continue
        _, cipher, limit, direction, size, iteration, *values = row
        series = groups.setdefault((cipher, direction, size, int(limit)), {})
        if iteration in series or len(values) != 4:
            raise ValueError("Invalid or duplicate sample")
        series[iteration] = list(map(float, values))

print("| Cipher | Direction | Sizes | Cap | Mbit/s | CPU s/GiB | p95 µs | p99 µs |")
print("| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |")
for key in itertools.product("ALC" if aegis else "AC", ("upload", "duplex"), ("mixed", "bulk"), (4,) if aegis else (1, 2, 4, 8)):
    samples = groups[key]
    if set(samples) != set("01234"):
        raise ValueError(f"Incomplete group {key}")
    stats = [f"{statistics.median(v):.1f}" for v in zip(*samples.values())]
    cipher, direction, size, cap = key
    print("|", " | ".join([{"A": "AES", "L": "AEGIS-128L", "C": "ChaCha"}[cipher], direction, size, str(cap), *stats]), "|")
