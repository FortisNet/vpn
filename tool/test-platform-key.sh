#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. tool/openssl3.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
(cd "$tmp"; sh "$OLDPWD/../fortiswire/vpn/tests/credentials.sh")
set --
if test "${FW_SANITIZE:-no}" = yes; then
  set -- -fsanitize=address,undefined -fno-omit-frame-pointer
  export UBSAN_OPTIONS=halt_on_error=1
fi
c++ "$@" -std=c++20 -Wall -Wextra -Werror -pthread -I../fortiswire/vpn/include -Inative \
  $(pkg-config --cflags openssl) tool/platform_key_test.cpp -o "$tmp/check" $(pkg-config --libs openssl)
(cd "$tmp"; ./check)
