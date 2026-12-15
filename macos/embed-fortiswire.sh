#!/bin/sh
set -eu
pin="$SRCROOT/../build/macos-wire/issuer.spki"
mkdir -p "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
resource="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Issuer.spki"
if test -s "$pin"; then
  install -m 644 "$pin" "$resource"
else
  rm -f "$resource"
  echo "warning: Missing FortisWire issuer pin. Native enrollment disabled."
fi
rm -f "$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers/fortis-session"
core="${FORTISWIRE_SOURCE:-$SRCROOT/../../fortiswire/vpn/fortiswire}"
dest="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
lib="$dest/libfortiswire.dylib"
if ! test -f "$core/api.cpp"; then
  rm -f "$lib"
  echo "FortisWire source absent. Desktop diagnostics unavailable."
  exit 0
fi
mkdir -p "$dest"
set --
for arch in $ARCHS; do
  set -- "$@" -arch "$arch"
done
if test "$CONFIGURATION" = Debug; then
  set -- "$@" "$core/preview.cpp"
fi
xcrun --sdk macosx clang++ "$@" -std=c++20 -O2 -dynamiclib -fvisibility=hidden \
  -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" -install_name @rpath/libfortiswire.dylib \
  -I"$core/include" "$core/api.cpp" -o "$lib"
if test "${CODE_SIGNING_ALLOWED:-YES}" = YES; then
  /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$lib"
fi
