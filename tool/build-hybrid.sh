#!/bin/sh
# Build optional device enrollment support before flutter build.
set -eu
cd "$(dirname "$0")/.."
base="$PWD/build/hybrid"
source_dir="${FORTISAUTH_SOURCE:-$PWD/../fortisauth}/device"
build() {
  dest=$1
  shift
  cmake -S "$source_dir" -B "$base/$dest" -DCMAKE_BUILD_TYPE=Release "$@"
  cmake --build "$base/$dest" --target fortisauth_device -j4
}
case "$1" in
android)
  ndk="${ANDROID_NDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/28.2.13676358}"
  build android -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-26
  mkdir -p android/app/src/main/jniLibs/arm64-v8a
  cp "$base/android/libfortisauth_device.so" android/app/src/main/jniLibs/arm64-v8a/
  ;;
ios)
  for sdk in iphoneos iphonesimulator; do
    archs=arm64
    # Flutter links both simulator slices, including on Apple Silicon.
    if [ "$sdk" = iphonesimulator ]; then archs="arm64;x86_64"; fi
    build "$sdk" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES="$archs" -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY
  done
  echo 'OTHER_LDFLAGS = $(inherited) -force_load "$(PROJECT_DIR)/../build/hybrid/$(PLATFORM_NAME)/libfortisauth_device.a" -Wl,-u,_fortis_device_bind_v1 -lc++' > "$base/ios.xcconfig"
  ;;
macos)
  build macosx -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0
  echo 'OTHER_LDFLAGS = $(inherited) -force_load "$(PROJECT_DIR)/../build/hybrid/macosx/libfortisauth_device.a" -Wl,-u,_fortis_device_bind_v1 -lc++' > "$base/macos.xcconfig"
  ;;
*) echo 'Expected android, ios or macos' >&2; exit 2 ;;
esac
