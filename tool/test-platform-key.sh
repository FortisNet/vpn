#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# Use the app's static libraries when testing the managed transport.
if test -z "${FW_MANAGED_PREFIX:-}"; then
  . tool/openssl3.sh
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
(cd "$tmp"; sh "$OLDPWD/../fortiswire/vpn/tests/credentials.sh")
set --
if test "${FW_SANITIZE:-no}" = yes; then
  set -- -fsanitize=address,undefined -fno-omit-frame-pointer
  export UBSAN_OPTIONS=halt_on_error=1
fi
set -- "$@" -std=c++20 -Wall -Wextra -Werror -pthread -I../fortiswire/vpn/include -Inative
if test -n "${FW_MANAGED_PREFIX:-}"; then
  prefix=$FW_MANAGED_PREFIX
  c++ "$@" -DFW_NATIVE_DTLS13 -DFW_AEGIS_MANAGED -DOPENSSL_API_COMPAT=30500 \
    -I"$prefix/include" tool/platform_key_test.cpp "$prefix/libaegis.a" \
    "$prefix/libssl.a" "$prefix/libcrypto.a" -o "$tmp/check"
else
  c++ "$@" $(pkg-config --cflags openssl) tool/platform_key_test.cpp \
    -o "$tmp/check" $(pkg-config --libs openssl)
fi
(cd "$tmp"; ./check)
