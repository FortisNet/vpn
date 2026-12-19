#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
sh tool/build-hybrid.sh macos
sh ../fortiswire/scripts/fetch-openssl.sh
archive="$PWD/../fortiswire/.deps/openssl-3.5.10.tar.gz"
for arch in "${@:-arm64}"; do
  case "$arch" in arm64|x86_64) ;; *) exit 2;; esac
  dst="$PWD/build/macos-wire/$arch"
  mkdir -p "$dst"
  if ! test -f "$dst/.built-3.5.10"; then
    (cd "$dst"
     tar -xzf "$archive" --strip-components=1
     ./Configure "darwin64-$arch-cc" -mmacosx-version-min=12.0 no-shared no-module no-dso no-tests no-apps no-docs no-engine
     make -sj6 build_libs
     touch .built-3.5.10)
  fi
  sh tool/build-apple-aegis.sh "$dst" "macosx" "${arch}-apple-macos12.0"
  test -s "$dst/libssl.a" && test -s "$dst/libcrypto.a" || exit 1
done
