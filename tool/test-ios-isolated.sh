#!/bin/sh
# Run the real RunnerTests, PacketTunnel bundle and StoreKit fixtures in a
# fresh simulator with no customer Dart startup or production API client.
set -eu
cd "$(dirname "$0")/.."
export FLUTTER_SUPPRESS_ANALYTICS=true
test -f ios/Flutter/Generated.xcconfig
test -s build/hybrid/iphonesimulator/libfortisauth_device.a
test -s build/ios-wire/iphonesimulator/libaegis.a
test -d ../fortiswire/vpn
tmp=$(mktemp -d /tmp/fortis-ios.XXXXXXXX)
device=
cleanup() {
  if test -n "$device"; then
    xcrun simctl shutdown "$device" 2>/dev/null || :
    xcrun simctl delete "$device"
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$tmp/vpn/lib" "$tmp/vpn/build" "$tmp/vpn/.dart_tool"
ln -s "$(cd ../fortiswire && pwd)" "$tmp/fortiswire"
cp -R ios native pubspec.yaml pubspec.lock .flutter-plugins-dependencies "$tmp/vpn/"
cp .dart_tool/package*.json "$tmp/vpn/.dart_tool/"
if test -d assets; then cp -R assets "$tmp/vpn/"; fi
for item in ios-wire hybrid; do ln -s "$PWD/build/$item" "$tmp/vpn/build/$item"; done
echo "import 'package:flutter/widgets.dart'; void main() => runApp(const SizedBox.shrink());" > "$tmp/vpn/lib/main.dart"
python3 - "$tmp/vpn" <<'PY'
from pathlib import Path
import sys
copy = Path(sys.argv[1])
for f in ("Generated.xcconfig", "flutter_export_environment.sh", "ephemeral/flutter_native_integration.env"):
    p = copy / "ios/Flutter" / f
    if p.is_symlink():
        raise SystemExit("Unexpected generated configuration link")
    p.write_text(p.read_text().replace(str(Path.cwd()), str(copy)))
PY
if test "${FORTIS_SESSION_ALERT_LAB:-0}" = 1; then
  cat tool/ios/SessionAlertLab.swift >> "$tmp/vpn/ios/RunnerTests/RunnerTests.swift"
fi
cd "$tmp/vpn"
device=$(xcrun simctl create "FortisLab-guest-$$" com.apple.CoreSimulator.SimDeviceType.iPhone-16 "${FORTIS_IOS_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-26-0}")
xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug \
  -derivedDataPath "$tmp/derived" -disableAutomaticPackageResolution -skipPackageUpdates \
  -parallel-testing-enabled NO -destination "platform=iOS Simulator,id=$device" \
  -only-testing:RunnerTests CODE_SIGNING_ALLOWED=NO FLUTTER_APPLICATION_PATH="$PWD" FLUTTER_TARGET=lib/main.dart
