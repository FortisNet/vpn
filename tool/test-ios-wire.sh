#!/bin/sh
# macOS only. Uses disposable software SecKey and localhost sockets, no VPN settings.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for mode in auto chacha; do
  mkdir -m 700 "$tmp/$mode"
  if test "$mode" = chacha; then
    cp ../node/vpn/include/point_worker.hpp ../node/vpn/include/session.hpp "$tmp/"
    sed 's/return device_suites(detect_gcm_hardware());/return Suite::chacha;/' ../node/vpn/include/cipher_policy.hpp >"$tmp/cipher_policy.hpp"
  fi
  (cd "$tmp/$mode"; sh "$root/../node/vpn/tests/credentials.sh")
  for file in ios/PacketTunnel/Wire.cpp tool/ios/Loopback.cpp; do
    c++ -std=c++20 -Wall -Wextra -Werror -I"$tmp" -Inative -I../node/vpn/include -Iios/PacketTunnel \
      $(pkg-config --cflags openssl) -c "$file" -o "$tmp/$(basename "$file").o"
  done
  swiftc -import-objc-header tool/ios/Loopback.h ios/Shared/Identity.swift tool/ios/main.swift \
    "$tmp/"*.o -lc++ $(pkg-config --libs openssl) -o "$tmp/check"
  (cd "$tmp/$mode"; "$tmp/check" "$root/tool/ios-enroll.py")
  mkdir -m 700 "$tmp/$mode-managed"
  (cd "$tmp/$mode-managed"; sh "$root/../node/vpn/tests/credentials.sh"
    "$tmp/check" "$root/tool/ios/managed.py")
done
