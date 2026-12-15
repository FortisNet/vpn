#!/bin/sh
# Build the shared ARM64 transport. Platform enrollment is selected by the Android source set.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
protocol=$(cd ../fortiswire && pwd)
sh "$protocol/scripts/fetch-openssl.sh"
export ANDROID_NDK_ROOT="${ANDROID_NDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/28.2.13676358}"
case $(uname -s) in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) exit 2 ;;
esac
export PATH="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/$host/bin:$PATH"
mkdir -p build/android-wire
cd build/android-wire
if test ! -e openssl-3.5.10/.built; then
  tar xf "$protocol/.deps/openssl-3.5.10.tar.gz"
  (cd openssl-3.5.10
   ./Configure android-arm64 -D__ANDROID_API__=26 no-shared no-tests no-docs no-apps no-module no-dso -fPIC
   make -sj4 build_libs
   touch .built)
fi
out="$root/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$out"
aarch64-linux-android26-clang++ -std=c++20 -O2 -ffunction-sections -fdata-sections -fPIC -shared -static-libstdc++ -fvisibility=hidden \
  -I"$protocol/vpn/include" -I"$root/native" -Iopenssl-3.5.10/include "$root/android/app/src/main/cpp/wire.cpp" \
  -Lopenssl-3.5.10 -lssl -lcrypto -llog -Wl,--gc-sections,--exclude-libs,ALL,-z,max-page-size=16384,--no-undefined -o "$out/libfortis_client.so"
