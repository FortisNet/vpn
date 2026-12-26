#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
: "${FORTISWIRE_ISSUER_SPKI:?supply the approved issuer public key}"
test "${#FORTISWIRE_ISSUER_SPKI}" = 124
case "$FORTISWIRE_ISSUER_SPKI" in *[!A-Za-z0-9+/=]*) exit 2;; esac
. tool/openssl3.sh
out=build/mac-session
mkdir -p "$out"
printf 'let issuerPin = "%s"\n' "$FORTISWIRE_ISSUER_SPKI" > "$out/Pin.swift"
ssl=$(pkg-config --variable=libdir openssl)
c++ -std=c++20 -O2 -Inative -I../fortiswire/vpn/include $(pkg-config --cflags openssl) \
  -c ios/PacketTunnel/Wire.cpp -o "$out/Wire.o"
swiftc -O -parse-as-library -import-objc-header ios/PacketTunnel/Wire.h \
  ios/Shared/Identity.swift macos/FortisWire/Session.swift ios/Shared/ExitProbe.swift macos/FortisWire/Probe.swift "$out/Pin.swift" \
  "$out/Wire.o" "$ssl/libssl.a" "$ssl/libcrypto.a" -lc++ -o "$out/fortis-session"
