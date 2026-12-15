"""Compare equal numbers of seals and authenticated opens from benchmark-aead.cpp."""
import csv
import math
import statistics
import sys

algorithms = ['AES-128-GCM', 'ChaCha20-Poly1305', 'AEGIS-128L', 'AEGIS-128X2', 'AEGIS-128X4']
sizes = [64, 256, 512, 1280, 1420, 16384]
values = {}
with open(sys.argv[1], newline='') as source:
    for row in csv.DictReader(source):
        key = int(row['bytes']), row['cipher'], row['direction'], int(row['round'])
        ns = float(row['ns_per_record'])
        if key in values or not math.isfinite(ns) or ns <= 0:
            raise ValueError(f'Invalid measurement {key}')
        values[key] = ns

def cost(n, algorithm):
    return sum(statistics.median(values.pop((n, algorithm, d, i)) for i in range(1, 8))
               for d in ('seal', 'open'))

print('| Bytes | ' + ' | '.join(algorithms) + ' |')
print('| ---: ' * 6 + '|')
for size in sizes:
    times = [cost(size, a) for a in algorithms]
    print(f'| {size} | ' + ' | '.join(f'{times[0]/t:.2f}×' for t in times) + ' |')
if values:
    raise ValueError('Unexpected measurements')
