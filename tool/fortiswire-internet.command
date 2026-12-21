#!/bin/sh
# Docker Desktop on Apple Silicon. Keep the host routing table unchanged.
set -eu
cd "$(dirname "$0")/.."
test -f .dart_tool/package_config.json || flutter pub get --offline
case "$#:${1:-}" in
  0:) ;;
  1:--private)
    unset FORTISWIRE_INTERNET
    export FLUTTER_SUPPRESS_ANALYTICS=true
    export BUILDER=${BUILDER:-fortis-kernel-toolchain-qualification:20261202}
    export NODE_OS_IMAGE=${NODE_OS_IMAGE:-fortis-node-os:fortiswire-exit-aarch64}
    docker image inspect "$BUILDER" "$NODE_OS_IMAGE" fortis-node-native-build:local-aarch64 >/dev/null
    test -s ../fortiswire/.deps/openssl-3.5.10.tar.gz
    test -s ../fortiswire/.deps/libaegis-fb173f3ea32e16c1c93c43035804ba6daf3adc59.tar.gz
    ;;
  *) echo "usage: fortiswire-internet.command [--private]" >&2; exit 2 ;;
esac
cd ../fortiswire
key=$(shasum -a 256 vpn/point/build-static.sh vpn/Makefile vpn/include/*.hpp vpn/fortiswire/include/fortiswire/*.hpp vpn/src/*.cpp | shasum -a 256 | cut -c1-16)
cache=$PWD/build/fortiswire-exit-$key
if ! test -f "$cache/SHA256SUMS"; then
  mkdir -p build
  tmp=$(mktemp -d "$PWD/build/fw.XXXXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  sh vpn/point/build-static.sh aarch64 "$tmp/package"
  mv "$tmp/package" "$cache"
  rmdir "$tmp"
  trap - EXIT
fi
cd ../node-os
if test "${1:-}" = --private; then
  # The separate gateway harness creates two internal-only Docker networks.
  FW_FLUTTER_TEST=1 FW_ROUTED_V6=0 sh tools/fortiswire/gateway-test.sh "$cache" "$NODE_OS_IMAGE"
  FW_FLUTTER_TEST=0 FW_ROUTED_V6=1 sh tools/fortiswire/gateway-test.sh "$cache" "$NODE_OS_IMAGE"
  exit 0
fi
export FW_FLUTTER_TEST=${FW_FLUTTER_TEST:-run}
exec sh tools/fortiswire/internet-test.sh "$cache" "${NODE_OS_IMAGE:-fortis-node-os:fortiswire-exit-aarch64}"
