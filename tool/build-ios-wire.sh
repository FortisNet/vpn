#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
python3 -B tool/check-transport.py
sh tool/build-hybrid.sh ios
sh ../fortiswire/scripts/fetch-openssl.sh
archive="$PWD/../fortiswire/.deps/openssl-4.1.1.tar.gz"
mkdir -p build/ios-wire
for sdk in iphoneos iphonesimulator; do
  case "$sdk" in
    iphoneos) target=ios64-xcrun; triple=arm64-apple-ios15.0 ;;
    iphonesimulator) target=iossimulator-arm64-xcrun; triple=arm64-apple-ios15.0-simulator ;;
  esac
  dst="$PWD/build/ios-wire/$sdk"
  mkdir -p "$dst"
  if test ! -f "$dst/.built-4.1.1"; then
    (cd "$dst"
     tar -xzf "$archive" --strip-components=1
     ./Configure "$target" --target="$triple" no-shared no-module no-dso no-tests no-apps no-docs no-engine
     make -sj6 build_libs
     touch .built-4.1.1)
  fi
  sh tool/build-apple-aegis.sh "$dst" "$sdk" "$triple"
  test -s "$dst/libssl.a" && test -s "$dst/libcrypto.a" || exit 1
done
