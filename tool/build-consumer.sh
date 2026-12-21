#!/bin/sh
# Supply a PEM gateway CA and its independently verified lower-case DER SHA-256.
# No CA download, private material or arbitrary Dart overrides.
set -eu
umask 077
test "$#" = 3 || { echo "usage: $0 check|apk|ios|appbundle public-ca.pem expected-sha256" >&2; exit 2; }
case "$1" in check|apk|ios|appbundle) ;; *) exit 2;; esac
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
test "$(grep -c '^-----BEGIN ' "$2")" = 1
grep -qx -- '-----BEGIN CERTIFICATE-----' "$2"
openssl x509 -in "$2" -outform DER -out "$tmp/ca.der"
test "$(openssl dgst -sha256 -r "$tmp/ca.der" | awk '{print $1}')" = "$3" || {
  echo 'Unexpected gateway CA fingerprint' >&2; exit 1;
}
openssl x509 -in "$2" -noout -text | grep -q 'CA:TRUE'
openssl verify -CAfile "$2" "$2"
openssl x509 -in "$2" -checkend 604800 -noout
pin=$(openssl base64 -A -in "$tmp/ca.der")
cat >"$tmp/tester.json" <<JSON
{"FORTIS_ACCOUNT":true,"FORTIS_DIRECT_PRODUCT":true,"FORTIS_GATEWAY_CA":"$pin","FORTIS_HYBRID_IDENTITY":true,"FORTIS_ADAPTIVE_SESSION":true,"FORTIS_PAYMENTS":false}
JSON
test "$1" != check || exit 0
cd "$(dirname "$0")/.."
case "$1" in
  apk) set -- apk --target-platform android-arm64 ;;
  appbundle) set -- appbundle --target-platform android-arm64 ;;
  ios) set -- ios --no-codesign ;;
esac
flutter --no-version-check build "$@" --release --no-pub --dart-define-from-file="$tmp/tester.json"
