#!/bin/sh
# Build the shared ARM64 transport. Platform enrollment is selected by the Android source set.
set -eu
cd "$(dirname "$0")/.."
python3 -B tool/check-transport.py
sh tool/build-hybrid.sh android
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
if test ! -e openssl-4.1.1/.built; then
  tar xf "$protocol/.deps/openssl-4.1.1.tar.gz"
  (cd openssl-4.1.1
   ./Configure android-arm64 -D__ANDROID_API__=26 no-shared no-tests no-docs no-apps no-module no-dso -fPIC
   make -sj4 build_libs
   touch .built)
fi
aegis=$(sh "$protocol/scripts/fetch-aegis.sh")
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export PATH="$sdk/cmake/3.22.1/bin:$PATH"
cpu="$ANDROID_NDK_ROOT/sources/android/cpufeatures"
mkdir -p aegis-src
tar xzf "$aegis" -C aegis-src --strip-components=1
aarch64-linux-android26-clang -O2 -fPIC -c "$cpu/cpu-features.c" -o cpu-features.o
cmake -S aegis-src -B aegis -G Ninja -DCMAKE_C_FLAGS="-I$cpu" \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_ROOT/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-26 -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF
cmake --build aegis -j4
out="$root/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$out"
aarch64-linux-android26-clang++ -std=c++20 -O2 -ffunction-sections -fdata-sections -fPIC -shared -static-libstdc++ -fvisibility=hidden \
  -DFW_AEGIS_MANAGED -DFW_NATIVE_DTLS13 -DOPENSSL_API_COMPAT=30500 -Iaegis-src/src/include -I"$protocol/vpn/include" -I"$root/native" -Iopenssl-4.1.1/include "$root/android/app/src/main/cpp/wire.cpp" \
  aegis/libaegis.a cpu-features.o -Lopenssl-4.1.1 -lssl -lcrypto -llog -Wl,--gc-sections,--exclude-libs,ALL,-z,max-page-size=16384,--no-undefined -o "$out/libfortis_client.so"
