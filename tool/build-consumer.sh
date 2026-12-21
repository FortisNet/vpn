#!/bin/sh
# Supply a PEM gateway CA and its independently verified lower-case DER SHA-256.
# No CA download, private material or arbitrary Dart overrides.
set -eu
umask 077
tier=${FORTIS_ENV:-tester}
case "$tier" in tester) payments=false; tester=true;; review) payments=true; tester=false;; *) echo "Only isolated tester and review builds are enabled" >&2; exit 2;; esac
echo "Shared app ID: installing over Fortis VPN may replace it and reuse data. Use a dedicated test device." >&2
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
probe=$(python3 -c 'import ipaddress,sys; print(ipaddress.IPv4Address(sys.argv[1]))' "${FORTIS_TRIAL_ACCOUNT_IP:?Set the fleet account IPv4 address}")
cat >"$tmp/tester.json" <<JSON
{"FORTIS_TESTER":$tester,"FORTIS_TRIAL_ACCOUNT_IP":"$probe","FORTIS_ACCOUNT":true,"FORTIS_DIRECT_PRODUCT":true,"FORTIS_GATEWAY_CA":"$pin","FORTIS_HYBRID_IDENTITY":true,"FORTIS_ADAPTIVE_SESSION":true,"FORTIS_PAYMENTS":$payments}
JSON
test "$1" != check || exit 0
cd "$(dirname "$0")/.."
source_root=$PWD
out="$tmp/vpn"
mkdir -p "$out/build/android-wire"
touch "$out/.isolated-build"
for repo in fortisauth fortiswire node-os; do ln -s "$source_root/../$repo" "$tmp/$repo"; done
rsync -a --exclude=.gradle --exclude=build --exclude=Pods --exclude=.symlinks --exclude=ephemeral \
  --exclude='*.keystore' --exclude='*.jks' --exclude='*.p12' --exclude=key.properties \
  --exclude=local.properties --exclude=Generated.xcconfig --exclude=flutter_export_environment.sh \
  lib android ios native tool pubspec.yaml pubspec.lock "$out/"
for dir in assets fonts; do if test -d "$dir"; then cp -R "$dir" "$out/"; fi; done
if test "$1" != ios && test -d build/android-wire/openssl-3.5.10; then cp -R build/android-wire/openssl-3.5.10 "$out/build/android-wire/"; fi
python3 -B tool/consumer-sources.py "$out" "$tier"
cd "$out"
flutter --no-version-check pub get --offline
target=$1
case "$1" in
  apk) set -- apk --target-platform android-arm64 ;;
  appbundle) set -- appbundle --target-platform android-arm64 ;;
  ios) sh tool/build-ios-wire.sh; set -- ios --no-codesign ;;
esac
flutter --no-version-check build "$@" --release --no-pub --dart-define-from-file="$tmp/tester.json"
# Flutter generates gradlew and local.properties inside this disposable tree.
if test "$target" = appbundle && test "${FORTIS_ANDROID_UNIT_TESTS:-0}" = 1; then
  (cd android && ./gradlew :app:testDebugUnitTest)
fi
case "$target" in
  apk) artifact=build/app/outputs/flutter-apk/app-release.apk;;
  appbundle) artifact=build/app/outputs/bundle/release/app-release.aab;;
  ios) artifact=build/ios/iphoneos/Runner.app;;
esac
test -e "$artifact"
mkdir -p "$source_root/$(dirname "$artifact")"
if test -d "$artifact"; then
  rsync -a --delete "$artifact/" "$source_root/$artifact/"
else
  cp "$artifact" "$source_root/$artifact"
fi
