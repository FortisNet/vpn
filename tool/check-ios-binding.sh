#!/bin/sh
# Dart looks up this function at runtime. A dSYM or static archive can
# contain it even when the final executable no longer exports it.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
case "$1" in
  *.ipa) unzip -p "$1" Payload/Runner.app/Runner > "$tmp/Runner"; binary="$tmp/Runner" ;;
  *.xcarchive) binary="$1/Products/Applications/Runner.app/Runner" ;;
  *.app) binary="$1/Runner" ;;
  *) echo "Expected a device .app, .xcarchive or .ipa" >&2; exit 2 ;;
esac
xcrun dyld_info -arch arm64 -exports "$binary" > "$tmp/exports"
grep -Eq '[[:space:]]_fortis_device_bind_v1$' "$tmp/exports" || {
  echo "Missing iOS device binding export. Check hybrid linkage and Runner STRIP_STYLE." >&2
  exit 1
}
echo "iOS device binding export verified"
