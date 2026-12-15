#!/bin/sh
# Build both FFI variants separately to catch accidental preview exports.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
case $(uname -s) in
  Darwin) suffix=dylib ;;
  Linux) suffix=so ;;
  *) echo 'Use macOS or Linux for the native desktop checks' >&2; exit 2 ;;
esac
for mode in Release Debug; do
  cmake -S ../fortiswire/vpn/fortiswire -B "$tmp/$mode" -DCMAKE_BUILD_TYPE="$mode" \
    -DFORTISWIRE_DESKTOP_PREVIEW=ON
  cmake --build "$tmp/$mode"
  ctest --test-dir "$tmp/$mode" --output-on-failure
done
export FORTISWIRE_RELEASE_LIBRARY="$tmp/Release/libfortiswire.$suffix"
export FORTISWIRE_PREVIEW_LIBRARY="$tmp/Debug/libfortiswire.$suffix"
export FORTISWIRE_TEST_LIBRARY="$FORTISWIRE_RELEASE_LIBRARY"
flutter test --no-pub test/fortiswire_test.dart
sh tool/test-platform-key.sh
