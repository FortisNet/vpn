#!/bin/sh
# Repack a debug APK in private scratch. Never write to main/jniLibs or release.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out=$(cd "$1" && pwd)
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
ndk=${ANDROID_NDK_ROOT:-$sdk/ndk/28.2.13676358}
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export PATH="$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin:$sdk/build-tools/36.0.0:$sdk/cmake/3.22.1/bin:$PATH"
cd "$out"
sh "$root/../fortiswire/vpn/tests/prepare-aegis.sh" source-only
cpu="$ndk/sources/android/cpufeatures"
aarch64-linux-android28-clang -fPIC -O2 -c "$cpu/cpu-features.c" -o features.o
cmake -DCMAKE_C_FLAGS="-I$cpu" -G Ninja -S src -B lib -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-28 -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF
cmake --build lib -j4
ssl="$root/build/android-wire/openssl-3.5.10"
mode=-DFW_AEGIS_LOOPBACK
if test "${2:-}" = london; then mode=-DFW_AEGIS_LONDON; fi
compile() {
  aarch64-linux-android28-clang++ -std=c++20 -O2 -ffunction-sections -fdata-sections -static-libstdc++ "$mode" -DFW_REQUIRE_AEGIS \
    -I"$root/../fortiswire/vpn/include" -I"$root/native" -I"$ssl/include" -Isrc/src/include "$@" \
    lib/libaegis.a features.o -L"$ssl" -lssl -lcrypto -llog -Wl,--gc-sections,--exclude-libs,ALL,-z,max-page-size=16384,--no-undefined
}
if test "$mode" = -DFW_AEGIS_LOOPBACK; then compile "$root/tool/aegis-emulator-peer.cpp" -o peer; fi
mkdir -p lib/arm64-v8a
compile -fPIC -shared -fvisibility=hidden "$root/android/app/src/main/cpp/wire.cpp" -o lib/arm64-v8a/libfortis_client.so
cp "$root/build/app/outputs/flutter-apk/app-debug.apk" input.apk
zip -qd input.apk 'lib/arm64-v8a/libfortis_client.so' 'META-INF/*.SF' 'META-INF/*.RSA' 'META-INF/MANIFEST.MF'
zip -q0 input.apk lib/arm64-v8a/libfortis_client.so
zipalign -P 16 -f 4 input.apk aligned.apk
FW_PASS=$(openssl rand -hex 16)
export FW_PASS
"$JAVA_HOME/bin/keytool" -genkeypair -alias test -keyalg RSA -validity 1 -dname CN=FortisLab -keystore key.p12 -storepass:env FW_PASS
apksigner sign --ks key.p12 --ks-pass env:FW_PASS --out test.apk aligned.apk
apksigner verify test.apk
