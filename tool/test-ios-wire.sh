#!/bin/sh
# macOS only. Uses disposable software SecKey and localhost sockets, no VPN settings.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
# The app ships OpenSSL 3.5. Homebrew's default can be 4, which deprecates
# calls used here. OPENSSL_PREFIX selects another OpenSSL 3 installation.
if test -z "${OPENSSL_PREFIX:-}"; then
  for formula in openssl@3.5 openssl@3; do
    OPENSSL_PREFIX=$(brew --prefix --installed "$formula" 2>/dev/null) && break
  done
fi
export PKG_CONFIG_PATH="${OPENSSL_PREFIX:-/missing}/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export PATH="${OPENSSL_PREFIX:-/missing}/bin:$PATH"
case "$(pkg-config --modversion openssl 2>/dev/null) $(openssl version)" in
  3.*" OpenSSL 3."*) ;;
  *) echo 'OpenSSL 3 is required: brew install openssl@3.5' >&2; exit 1 ;;
esac
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
options=""
if test -n "${FW_BENCH_CAP:-}"; then
  case "$FW_BENCH_CAP" in 1|2|4|8) ;; *) exit 2 ;; esac
  options="-O2 -DFW_BENCH_CAP=$FW_BENCH_CAP"
fi
modes="auto chacha"
if test "${FW_TEST_AEGIS:-no}" = yes; then
  modes="auto aegis chacha"
  cd "$tmp"
  sh "$root/tool/unpack-lab-aegis.sh"
  cmake -S src -B lib -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
  cmake --build lib -j4
  if test "${FW_AEGIS_FIRST:-no}" = yes; then modes="aegis auto chacha"; fi
  cd "$root"
fi
credentials() {
   sh "$root/../fortiswire/vpn/tests/credentials.sh"
   printf '%s\n' 'basicConstraints=critical,CA:FALSE' 'subjectAltName=DNS:server.test' 'keyUsage=critical,digitalSignature' 'extendedKeyUsage=serverAuth' >standby.ext
   openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj /CN=server.test -keyout standby.key -out standby.csr
   openssl x509 -req -in standby.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 1 -extfile standby.ext -outform DER -out standby.der
}
for mode in $modes; do
  mkdir -m 700 "$tmp/$mode"
  if test "$mode" = chacha; then
    cp ../fortiswire/vpn/include/point_worker.hpp ../fortiswire/vpn/include/session.hpp "$tmp/"
    sed 's/return device_suites(detect_gcm_hardware());/return Suite::chacha;/' ../fortiswire/vpn/include/cipher_policy.hpp >"$tmp/cipher_policy.hpp"
  fi
  if test -n "$options"; then
    # Change only the local test copy. Keep duplex wakeups capped at one.
    sed "s/min<size_t>(4, drain.limit)/min<size_t>($FW_BENCH_CAP, drain.limit)/g" \
      ../fortiswire/vpn/include/point_worker.hpp >"$tmp/point_worker.hpp"
    test "$(grep -c "min<size_t>($FW_BENCH_CAP, drain.limit)" "$tmp/point_worker.hpp")" = 2
  fi
  (cd "$tmp/$mode"; credentials)
  set --
  if test "$mode" = aegis; then
    set -- -DFW_AEGIS_LOOPBACK -DFW_REQUIRE_AEGIS -I"$tmp/src/src/include"
  fi
  for file in ios/PacketTunnel/Wire.cpp tool/ios/Loopback.cpp; do
    c++ $options "$@" -DFW_LOOPBACK_TEST -std=c++20 -Wall -Wextra -Werror -I"$tmp" -Inative -I../fortiswire/vpn/include -Iios/PacketTunnel \
      $(pkg-config --cflags openssl) -c "$file" -o "$tmp/$(basename "$file").o"
  done
  set --
  if test "$mode" = aegis; then set -- "$tmp/lib/libaegis.a"; fi
  swiftc -import-objc-header tool/ios/Loopback.h ios/Shared/Identity.swift tool/ios/main.swift \
    "$tmp/"*.o "$@" -lc++ $(pkg-config --libs openssl) -o "$tmp/check"
  (cd "$tmp/$mode"; "$tmp/check" "$root/tool/ios-enroll.py")
  mkdir -m 700 "$tmp/$mode-managed"
  (cd "$tmp/$mode-managed"; credentials
    "$tmp/check" "$root/tool/ios/managed.py")
done
