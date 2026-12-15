#!/bin/sh
# Docker Desktop on Apple Silicon. Keep the host routing table unchanged.
set -eu
cd "$(dirname "$0")/.."
test -f .dart_tool/package_config.json || flutter pub get --offline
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
export FW_FLUTTER_TEST=${FW_FLUTTER_TEST:-run}
exec sh tools/fortiswire/internet-test.sh "$cache" "${NODE_OS_IMAGE:-fortis-node-os:fortiswire-exit-aarch64}"
