# FortisWire mobile packet processing experiment

15 December 2026 · Apple M3 Max · macOS 27.2.1

Keep the adaptive production limit at **four ready packets per wakeup**. Eight improved bulk transfer in the first run but lost mixed duplex throughput in the repeat. The repeat also increased CPU seconds per GiB for mixed duplex on both ciphers. This is insufficient evidence to change the default for all users.

## Method and limits

The [loopback harness](../tool/ios/Loopback.cpp) runs a real mobile transport and a gateway in one process over localhost UDP. Each has its own datagram adapter and credentials. The client signs through a disposable software key. These numbers include both workers and the test driver. There is no physical network, OS VPN interface, internet exit, Secure Enclave or Flutter rendering in the timed interval. Do not interpret them as device battery life, public internet speed, WAN latency or a comparison with another VPN.

Each burst contains eight packets per active direction. Bulk uses 1420 bytes each. Mixed uses 64, 256, 1420, 1280, 256, 64, 1420 and 1420 bytes. Duplex sends both ways and counts the sum of the payloads. Every burst checks received bytes. There are 50 warm-up bursts, then five timed samples of 600 bursts for each workload. Each table cell is the median of those five measurements. p95 and p99 are burst completion times. CPU is process CPU seconds per GiB of inner traffic. The short runs are sensitive to host scheduling. No setting is a proven winner.

A default Darwin datagram receive buffer measured 4096 bytes on this host. The initial burst test failed at the sender. The completed runs requested 65536 bytes on both ends of each local packet socket. The app requests that minimum where available, leaving larger buffers intact. This increases the queue budget and can add queueing delay. No packet waits for a batch to fill. The limit applies only to opportunistic reads with no concurrent network wakeup. Each encrypted record still carries one IP packet.

## First pass

Test order was 4, 1, 8, 2. AES means AES-128-GCM and ChaCha means ChaCha20-Poly1305.

| Cipher | Direction | Sizes | Cap | Mbit/s | CPU s/GiB | p95 µs | p99 µs |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| AES | upload | mixed | 1 | 717.1 | 23.1 | 76.0 | 79.0 |
| AES | upload | mixed | 2 | 844.7 | 18.7 | 66.4 | 101.2 |
| AES | upload | mixed | 4 | 841.6 | 17.8 | 72.4 | 96.5 |
| AES | upload | mixed | 8 | 882.7 | 16.9 | 59.9 | 62.2 |
| AES | upload | bulk | 1 | 1326.0 | 12.4 | 76.0 | 90.2 |
| AES | upload | bulk | 2 | 1477.1 | 10.4 | 76.1 | 134.6 |
| AES | upload | bulk | 4 | 1523.6 | 9.8 | 69.5 | 90.8 |
| AES | upload | bulk | 8 | 1554.0 | 9.4 | 63.2 | 75.9 |
| AES | duplex | mixed | 1 | 1006.8 | 20.0 | 111.5 | 176.5 |
| AES | duplex | mixed | 2 | 1013.6 | 20.0 | 107.9 | 139.1 |
| AES | duplex | mixed | 4 | 1047.7 | 19.1 | 103.0 | 122.0 |
| AES | duplex | mixed | 8 | 1072.4 | 18.7 | 100.1 | 104.5 |
| AES | duplex | bulk | 1 | 1817.7 | 11.1 | 111.5 | 160.1 |
| AES | duplex | bulk | 2 | 1836.5 | 11.0 | 107.9 | 137.4 |
| AES | duplex | bulk | 4 | 1870.6 | 10.7 | 106.9 | 143.7 |
| AES | duplex | bulk | 8 | 1969.8 | 10.1 | 100.8 | 104.6 |
| ChaCha | upload | mixed | 1 | 644.3 | 24.9 | 88.0 | 126.8 |
| ChaCha | upload | mixed | 2 | 778.3 | 20.6 | 69.2 | 74.3 |
| ChaCha | upload | mixed | 4 | 787.6 | 19.5 | 67.6 | 89.4 |
| ChaCha | upload | mixed | 8 | 806.2 | 18.7 | 67.5 | 90.1 |
| ChaCha | upload | bulk | 1 | 1197.4 | 13.5 | 81.6 | 90.4 |
| ChaCha | upload | bulk | 2 | 1343.0 | 11.9 | 74.8 | 82.5 |
| ChaCha | upload | bulk | 4 | 1377.2 | 11.3 | 73.2 | 98.5 |
| ChaCha | upload | bulk | 8 | 1399.1 | 10.8 | 69.4 | 86.4 |
| ChaCha | duplex | mixed | 1 | 973.4 | 20.4 | 114.4 | 132.7 |
| ChaCha | duplex | mixed | 2 | 971.9 | 20.5 | 110.5 | 123.6 |
| ChaCha | duplex | mixed | 4 | 975.6 | 20.2 | 109.8 | 128.4 |
| ChaCha | duplex | mixed | 8 | 1032.6 | 19.3 | 105.2 | 113.2 |
| ChaCha | duplex | bulk | 1 | 1638.7 | 11.9 | 122.7 | 151.0 |
| ChaCha | duplex | bulk | 2 | 1712.8 | 11.6 | 117.1 | 145.8 |
| ChaCha | duplex | bulk | 4 | 1674.4 | 11.7 | 122.0 | 171.6 |
| ChaCha | duplex | bulk | 8 | 1892.4 | 10.4 | 108.6 | 118.6 |

## Repeat

Only 8 and 4 were repeated, in that order.

| Cipher | Direction | Sizes | Cap | Mbit/s | CPU s/GiB | p95 µs | p99 µs |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| AES | upload | mixed | 4 | 717.0 | 19.7 | 104.2 | 130.2 |
| AES | upload | mixed | 8 | 873.1 | 16.8 | 60.5 | 62.8 |
| AES | upload | bulk | 4 | 1529.3 | 9.7 | 65.5 | 73.2 |
| AES | upload | bulk | 8 | 1539.6 | 9.5 | 64.8 | 76.8 |
| AES | duplex | mixed | 4 | 1081.9 | 18.3 | 98.6 | 102.8 |
| AES | duplex | mixed | 8 | 1003.6 | 20.2 | 106.5 | 111.4 |
| AES | duplex | bulk | 4 | 1900.2 | 10.4 | 138.4 | 158.0 |
| AES | duplex | bulk | 8 | 1909.4 | 10.6 | 112.6 | 160.5 |
| ChaCha | upload | mixed | 4 | 792.1 | 19.3 | 65.3 | 67.4 |
| ChaCha | upload | mixed | 8 | 800.4 | 18.9 | 69.1 | 93.5 |
| ChaCha | upload | bulk | 4 | 1355.8 | 11.3 | 69.7 | 71.2 |
| ChaCha | upload | bulk | 8 | 1361.0 | 11.0 | 70.9 | 81.9 |
| ChaCha | duplex | mixed | 4 | 994.7 | 19.8 | 108.6 | 113.2 |
| ChaCha | duplex | mixed | 8 | 973.0 | 20.4 | 110.7 | 115.3 |
| ChaCha | duplex | bulk | 4 | 1727.7 | 11.3 | 114.8 | 118.9 |
| ChaCha | duplex | bulk | 8 | 1770.8 | 11.1 | 115.1 | 130.8 |

## Reproduction

Run on a Mac with the sibling Node and Node OS checkouts. The script builds temporary workers with a different read cap for each trial. It does not modify the installed VPN or system routes.

```sh
mkdir -p build/packet-study
for cap in 4 1 8 2; do
  FW_BENCH_CAP="$cap" sh tool/test-ios-wire.sh > "build/packet-study/cap$cap.log" || exit 1
done
python3 tool/report-handoff.py build/packet-study/cap*.log
```

[Stored samples](handoff-samples) also work with the reporter. Pass the four cap files for the first table. Substitute repeat4 and repeat8 for cap4 and cap8 to recalculate the second comparison.
