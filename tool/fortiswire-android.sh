#!/bin/sh
# Apple Silicon, disposable ARM64 emulator only. No device or Mac route changes.
set -eu
if test "$#" = 1 && test "$1" = --local; then
  export FW_ANDROID_SCOPE=device
elif test "$#" = 4; then
  test -s "$2" && test -s "$3" && test -s "$4/SHA256SUMS" || exit 2
else
  echo 'usage: fortiswire-android.sh --local | IPV4 KNOWN_HOSTS IDENTITY SERVER_PACKAGE' >&2
  exit 2
fi
app=$(cd "$(dirname "$0")/.." && pwd)
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export JAVA_HOME=${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export FW_EMULATOR=emulator-5584
export FW_ANDROID_SCOPE=${FW_ANDROID_SCOPE:-device}
case "$FW_ANDROID_SCOPE" in device|app) ;; *) exit 2;; esac
if adb devices | grep -q "^$FW_EMULATOR[[:space:]]"; then
  echo 'Emulator port 5584 already in use' >&2
  exit 1
fi
(cd "$app"
 flutter pub get --offline
 sh tool/build-android-wire.sh
 flutter build apk --debug --target-platform android-arm64 --no-pub
 if test "$FW_ANDROID_SCOPE" = device; then
   (cd android; ./gradlew :probe:assembleDebug)
 fi)
tmp=$(mktemp -d)
export ANDROID_AVD_HOME="$tmp/avd"
mkdir "$ANDROID_AVD_HOME"
pid=
cleanup() {
  trap - EXIT
  if test -n "$pid" && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" || true
    wait "$pid" || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
echo no | avdmanager create avd -n FortisLab -k 'system-images;android-35;google_apis_playstore;arm64-v8a' -d pixel_6
# Bound incidental update traffic from the stock Play Store image.
emulator -avd FortisLab -port 5584 -netspeed 3072,3072 -no-audio -no-snapshot -no-boot-anim \
  -gpu swiftshader_indirect ${FORTIS_EMULATOR_HEADLESS:+-no-window} >"$tmp/boot.log" 2>&1 &
pid=$!
for n in $(seq 1 120); do
  kill -0 "$pid" || { tail "$tmp/boot.log"; exit 1; }
  if adb -s "$FW_EMULATOR" shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then break; fi
  sleep 1
done
adb -s "$FW_EMULATOR" emu avd name | tr -d '\r' | grep -qx FortisLab
adb -s "$FW_EMULATOR" install "$app/build/app/outputs/flutter-apk/app-debug.apk"
if test "$FW_ANDROID_SCOPE" = device; then
  adb -s "$FW_EMULATOR" install "$app/build/probe/outputs/apk/debug/probe-debug.apk"
fi
if test "$#" = 1; then
  FW_FLUTTER_TEST=emulator sh "$app/tool/fortiswire-internet.command"
  exit
fi
sh "$app/../node-os/tools/fortiswire/staging-test.sh" "$1" "$2" "$3" android "$4"
