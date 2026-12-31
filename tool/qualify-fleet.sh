#!/bin/sh
# Run from the app checkout. Pass the default IP first, then the other IPs.
set -eu
umask 077
test "$#" -gt 0 || exit 2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
url=https://vpn.fortisnet.io
curl --max-time 15 -fsS "$url/api/nodes" | jq -e '.clientIp="198.51.100.9"' >"$tmp/directory-public.json"
for peer in default "$@"; do
  case "$peer" in default) ;; ''|*[!0-9.]*) exit 2;; esac
  curl --max-time 15 -fsS "$url/v1/pins/$peer.json" >"$tmp/$peer.pin"
done
IFS=,
flutter test --no-pub -r expanded "--dart-define=FLEET_SNAPSHOT=$tmp" "--dart-define=FLEET_IPS=$*" tool/qualify_fleet_test.dart
