#!/bin/sh
# Run inside an empty scratch directory. Build a test sink or the separate, fixed London gateway.
set -eu
app=$(cd "$(dirname "$0")/.." && pwd)
sh "$app/../fortiswire/vpn/tests/prepare-aegis.sh" source-only
tag=$(docker build --platform linux/amd64 -q - <<'BUILD'
FROM alpine:3.23
RUN apk add --no-cache build-base linux-headers cmake openssl-dev openssl openssl-libs-static
BUILD
)
case "${1:-sink}" in sink|london|london-guest) ;; *) exit 2 ;; esac
docker run --rm -e "TARGET=${1:-sink}" --platform linux/amd64 --network none --cap-drop ALL \
  -v "$PWD:/out" -v "$app/../fortiswire/vpn/include:/vpn/include:ro" \
  -v "$app/../fortiswire/vpn/fortiswire/include:/vpn/fortiswire/include:ro" \
  -v "$app/../fortiswire/vpn/src:/vpn/src:ro" -v "$app/tool:/tool:ro" "$tag" sh -ec '
cd /tmp
cmake -S /out/src -B lib -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
cmake --build lib -j4
if test "$TARGET" != sink; then
  extra="-DFW_AEGIS_LONDON -DFW_REQUIRE_AEGIS"
  if test "$TARGET" = london-guest; then extra="-DFW_AEGIS_MANAGED"; fi
  c++ -static -O2 -std=c++20 -I/vpn/include -DFW_KERNEL_GATEWAY $extra -I/out/src/src/include \
    /vpn/src/fortiswired.cpp lib/libaegis.a -lssl -lcrypto -pthread -o /out/london
  strip /out/london
  exit 0
fi
c++ -static -O2 -std=c++20 -I/vpn/include -DFW_AEGIS_LOOPBACK -DFW_REQUIRE_AEGIS -DFW_SSH_TEST_PEER \
 -I/out/src/src/include /tool/aegis-emulator-peer.cpp lib/libaegis.a -lssl -lcrypto -pthread -o /out/sink
strip /out/sink'
