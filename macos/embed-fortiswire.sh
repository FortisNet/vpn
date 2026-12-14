#!/bin/sh
set -eu
core="${FORTISWIRE_SOURCE:-$SRCROOT/../../node/vpn/fortiswire}"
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
