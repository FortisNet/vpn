#!/bin/sh
# Apple Silicon, disposable ARM64 emulator only. No device or Mac route changes.
set -eu
release=no
if test "$#" = 1 && test "$1" = --release-smoke; then
  release=yes
  export FORTIS_EMULATOR_HEADLESS=yes
elif test "$#" = 2 && test "$1" = --london-udp; then
  test -s "$2"
  export FORTIS_EMULATOR_HEADLESS=yes FW_ANDROID_SCOPE=device
elif test "$#" = 1 && test "$1" = --aegis; then
  export FORTIS_EMULATOR_HEADLESS=yes FW_ANDROID_SCOPE=app
elif test "$#" = 1 && test "$1" = --local; then
  export FW_ANDROID_SCOPE=device
elif test "$#" = 4; then
  test -s "$2" && test -s "$3" && test -s "$4/SHA256SUMS" || exit 2
else
  echo 'usage: fortiswire-android.sh --release-smoke | --aegis | --london-udp TEST_BINARY | --local | IPV4 KNOWN_HOSTS IDENTITY SERVER_PACKAGE' >&2
  exit 2
fi
app=$(cd "$(dirname "$0")/.." && pwd)
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export FW_EMULATOR=emulator-5584
export FW_ANDROID_SCOPE="${FW_ANDROID_SCOPE:-device}"
case "$FW_ANDROID_SCOPE" in device|app) ;; *) exit 2;; esac
if adb devices | grep -q "^${FW_EMULATOR}[[:space:]]"; then
  echo 'Emulator port 5584 already in use' >&2
  exit 1
fi
(cd "$app"
 if test "$1" = --aegis; then
   # The disposable peer needs the explicit lab controls. Do not contact the
   # account service, resolve a live directory, or install missing build inputs.
   test -f .dart_tool/package_config.json
   test -s ../fortiswire/.deps/openssl-3.5.10.tar.gz
   test -s ../fortiswire/.deps/libaegis-fb173f3ea32e16c1c93c43035804ba6daf3adc59.tar.gz
   (cd android; ./gradlew --offline :app:assembleDebug -Ptarget-platform=android-arm64 \
      -Pdart-defines="$(printf %s FORTIS_ACCOUNT=false | base64)")
   exit 0
 fi
 flutter pub get --offline
 if test "$release" = yes; then
   sh tool/build-consumer.sh apk "${FW_TEST_CA_PEM:?Supply a disposable CA}" "${FW_TEST_CA_SHA256:?Supply its DER fingerprint}"
   exit 0
 fi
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
if test "$1" = --london-udp; then
  if test -n "${FW_LONDON_GUEST_DIR:-}"; then
    cp "$app/build/app/outputs/flutter-apk/app-debug.apk" "$tmp/test.apk"
    unzip -p "$tmp/test.apk" lib/arm64-v8a/libfortis_client.so >"$tmp/client.so"
    grep -aFq EXPORTER-FortisWire-Gateway-AEGIS-128L-v1 "$tmp/client.so"
    if grep -aFq EXPORTER-FortisWire-London "$tmp/client.so"; then exit 1; fi
  else
    sh "$app/tool/build-aegis-emulator.sh" "$tmp" london
  fi
elif test "$1" = --aegis; then
  sh "$app/tool/build-aegis-emulator.sh" "$tmp"
fi
if test "$release" = yes; then
  # Single-use signing material stays in the disposable emulator directory.
  FW_TEST_PASS=$(openssl rand -hex 16)
  export FW_TEST_PASS
  "$JAVA_HOME/bin/keytool" -genkeypair -alias smoke -keyalg RSA -validity 1 -dname CN=FortisLab \
    -keystore "$tmp/key.p12" -storepass:env FW_TEST_PASS
  "$ANDROID_HOME/build-tools/36.0.0/apksigner" sign --ks "$tmp/key.p12" --ks-pass env:FW_TEST_PASS \
    --out "$tmp/smoke.apk" "$app/build/app/outputs/flutter-apk/app-release.apk"
  unset FW_TEST_PASS
fi
echo no | avdmanager create avd -n FortisLab -k 'system-images;android-35;google_apis_playstore;arm64-v8a' -d pixel_6
# The London soak judges what left outside the tunnel. QEMU records each
# emulated NIC itself: `mynet` is cellular, `virtio-wifi` is Wi-Fi. The
# emulator's own capture (-tcpdump, `emu network capture`) sees only the
# cellular NIC and is blind while Wi-Fi is the default network.
capture=
if test "$1" = --london-udp; then
  capture="-qemu -object filter-dump,id=fwcell,netdev=mynet,file=$tmp/nic-cell.pcap,maxlen=65535 -object filter-dump,id=fwwifi,netdev=virtio-wifi,file=$tmp/nic-wifi.pcap,maxlen=65535"
fi
# Bound incidental update traffic from the stock Play Store image.
# shellcheck disable=SC2086
emulator -avd FortisLab -port 5584 -netspeed 3072,3072 -no-audio -no-snapshot -no-boot-anim \
  -gpu swiftshader_indirect ${FORTIS_EMULATOR_HEADLESS:+-no-window} $capture >"$tmp/boot.log" 2>&1 &
pid=$!
for _ in $(seq 1 120); do
  kill -0 "$pid" || { tail "$tmp/boot.log"; exit 1; }
  if adb -s "$FW_EMULATOR" shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then break; fi
  sleep 1
done
adb -s "$FW_EMULATOR" emu avd name | tr -d '\r' | grep -qx FortisLab
if test "$1" = --london-udp; then
  . "$app/tool/test-london-udp.sh"
  exit 0
elif test "$1" = --aegis; then
  if test -z "${FW_AEGIS_LONDON_SINK:-}"; then
    echo "Isolating FortisLab before APK install"
    adb -s "$FW_EMULATOR" shell cmd connectivity airplane-mode enable
    adb -s "$FW_EMULATOR" shell svc wifi disable
    adb -s "$FW_EMULATOR" shell svc data disable
    for i in $(seq 1 20); do
      routes=$(adb -s "$FW_EMULATOR" shell 'ip -4 route show table all && ip -6 route show table all')
      # Android keeps a local discard route on dummy0 even in airplane mode.
      routes=$(printf '%s\n' "$routes" | sed '/^default dev dummy0 /d')
      if ! printf '%s\n' "$routes" | grep -q '^default '; then break; fi
      sleep 1
    done
    adb -s "$FW_EMULATOR" shell cmd connectivity airplane-mode | grep -q enabled || {
      echo 'Airplane mode unavailable' >&2; exit 1;
    }
    if printf '%s\n' "$routes" | grep '^default '; then
      echo 'FortisLab still has an external route' >&2; exit 1
    fi
    echo "FortisLab offline, no external default routes"
  fi
  . "$app/tool/test-aegis-emulator.sh"
  exit 0
fi
if test "$release" = yes; then
  device() { adb -s "$FW_EMULATOR" "$@"; }
  device shell cmd connectivity airplane-mode enable
  device shell svc wifi disable
  device shell svc data disable
  device shell cmd connectivity airplane-mode | grep -q enabled
  for _ in $(seq 1 20); do
    routes=$(device shell 'ip -4 route show table all && ip -6 route show table all')
    if ! printf '%s\n' "$routes" | grep '^default ' | grep -v 'dev dummy0'; then break; fi
    sleep 1
  done
  if printf '%s\n' "$routes" | grep '^default ' | grep -v 'dev dummy0'; then
    echo 'Refusing to launch release with external routes' >&2
    exit 1
  fi
  device install "$tmp/smoke.apk"
  device shell am start -W -n io.fortisnet.vpn/.MainActivity
  for _ in $(seq 1 12); do
    sleep 1
    device shell uiautomator dump /sdcard/smoke.xml >/dev/null || continue
    device exec-out cat /sdcard/smoke.xml >"$tmp/screen"
    if grep -Eq 'Full emulator|No device profile|Simulate connection' "$tmp/screen"; then
      echo 'Operator or simulation controls are exposed on first launch' >&2
      exit 1
    fi
    # The dashboard exposes its connection state rather than a title in
    # accessibility. Require the correct app and both offline controls.
    if grep -Fq 'package="io.fortisnet.vpn"' "$tmp/screen" &&
       grep -Eq 'VPN disconnected|VPN rozłączony' "$tmp/screen" &&
       grep -Eq 'Quick Connect|Szybkie połączenie' "$tmp/screen" &&
       grep -Eq 'Settings and logs|Ustawienia i dzienniki' "$tmp/screen"; then
      echo 'Offline consumer dashboard is present. Device eligibility still needs an isolated online test.'
      exit 0
    fi
    device shell input swipe 30 1800 30 500 350
  done
  echo 'Release consumer dashboard unavailable' >&2
  exit 1
fi
adb -s "$FW_EMULATOR" install "$app/build/app/outputs/flutter-apk/app-debug.apk"
if test "$FW_ANDROID_SCOPE" = device; then
  adb -s "$FW_EMULATOR" install "$app/build/probe/outputs/apk/debug/probe-debug.apk"
fi
if test "$#" = 1; then
  FW_FLUTTER_TEST=emulator sh "$app/tool/fortiswire-internet.command"
  exit
fi
sh "$app/../node-os/tools/fortiswire/staging-test.sh" "$1" "$2" "$3" android "$4"
