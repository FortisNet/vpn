#!/bin/sh
# Lifecycle and leak harness. Apple Silicon, disposable ARM64 emulator on
# port 5584 and a private Docker gateway only. No device, no change to this
# Mac's routes, DNS or VPN settings, no staging or live gateway.
#
# QEMU records every frame the guest sends or receives on its two emulated
# NICs. tool/pcap_verdict.py judges each scenario's slice: anything other
# than the tunnel's own outer UDP is reported as outside the tunnel.
set -eu
usage() {
  echo 'usage: lifecycle-android.sh [--skip-build] [--resume RUN_DIR] [--list] [GROUP|SCENARIO ...]' >&2
  exit 2
}
build=yes
resume=
while test "$#" -gt 0; do
  case "$1" in
    --skip-build) build=no; shift ;;
    # Results are written after every scenario. A cut-off run is finished
    # by naming its directory: only rows without a verdict run again.
    --resume) test -s "${2:-}/results.json" || usage; resume=$(cd "$2" && pwd); shift 2 ;;
    --list) exec python3 -B "$(dirname "$0")/lifecycle_scenarios.py" --list ;;
    -*) usage ;;
    *) break ;;
  esac
done
app=$(cd "$(dirname "$0")/.." && pwd)
python3 -B "$app/tool/lifecycle_scenarios.py" ${resume:+--resume "$resume"} --validate "$@"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export FW_EMULATOR=emulator-5584
export FLUTTER_SUPPRESS_ANALYTICS=true
export BUILDER="${BUILDER:-fortis-kernel-toolchain-qualification:20261202}"
export NODE_OS_IMAGE="${NODE_OS_IMAGE:-fortis-node-os:fortiswire-exit-aarch64}"
# A missing input is a blocked run, never a pass.
blocked() { echo "BLOCKED: $1" >&2; exit 3; }
if adb devices | grep -q "^${FW_EMULATOR}[[:space:]]"; then
  blocked 'emulator port 5584 is already in use'
fi
docker image inspect "$BUILDER" "$NODE_OS_IMAGE" >/dev/null 2>&1 ||
  blocked "Docker images $BUILDER and $NODE_OS_IMAGE are required"
if test -z "${FW_GATEWAY_PACKAGE:-}"; then
  docker image inspect fortis-node-native-build:local-aarch64 >/dev/null 2>&1 ||
    blocked "Static gateway compiler image required when no prebuilt package is provided"
fi
api=${FORTIS_LAB_API:-35}
case "$api" in 34|35|36) ;; *) blocked 'Choose Android API 34, 35 or 36' ;; esac
image="system-images;android-$api;google_apis_playstore;arm64-v8a"
test -d "$ANDROID_HOME/system-images/android-$api/google_apis_playstore/arm64-v8a" || blocked "SDK component $image"
test -s "$app/../fortiswire/.deps/openssl-4.1.1.tar.gz" || blocked 'pinned OpenSSL archive in ../fortiswire/.deps'
test -s "$app/../fortiswire/.deps/libaegis-fb173f3ea32e16c1c93c43035804ba6daf3adc59.tar.gz" || blocked 'pinned libaegis archive in ../fortiswire/.deps'
aapt="$ANDROID_HOME/build-tools/36.0.0/aapt2"
test -x "$aapt" || blocked 'SDK Build Tools 36.0.0'
apk="$app/build/app/outputs/flutter-apk/app-debug.apk"
probe="$app/build/probe/outputs/apk/debug/probe-debug.apk"
if test "$build" = yes; then
  (cd "$app"
   flutter pub get --offline || blocked 'offline Flutter packages'
   sh tool/build-android-wire.sh
   # Debug only. The property lets the emulator select this build as the
   # always-on VPN. FORTIS_ACCOUNT=false shows the lab Connect control and
   # keeps the account service out of the run.
   flutter build apk --debug --target-platform android-arm64 --no-pub --dart-define=FORTIS_ACCOUNT=false \
     --android-project-arg=fortis-always-on=true
   (cd android; ./gradlew :probe:assembleDebug))
fi
test -s "$apk" && test -s "$probe" || blocked 'debug APK and probe APK (run without --skip-build)'
"$aapt" dump xmltree --file AndroidManifest.xml "$apk" |
  grep -A1 'android.net.VpnService.SUPPORTS_ALWAYS_ON' | grep -q '=true' ||
  blocked 'the debug APK was built without -Pfortis-always-on=true'
# Same package cache as fortiswire-internet.command. FW_GATEWAY_PACKAGE
# selects an already built static package instead.
if test -n "${FW_GATEWAY_PACKAGE:-}"; then
  package=$(cd "$FW_GATEWAY_PACKAGE" && pwd)
else
  package=$(cd "$app/../fortiswire"
    key=$(shasum -a 256 vpn/point/build-static.sh vpn/Makefile vpn/include/*.hpp vpn/fortiswire/include/fortiswire/*.hpp vpn/src/*.cpp | shasum -a 256 | cut -c1-16)
    cache=$PWD/build/fortiswire-exit-$key
    if ! test -f "$cache/SHA256SUMS"; then
      mkdir -p build
      stage=$(mktemp -d "$PWD/build/fw.XXXXXXXX")
      sh vpn/point/build-static.sh aarch64 "$stage/package" >&2
      mv "$stage/package" "$cache"
      rmdir "$stage"
    fi
    echo "$cache")
fi
test -f "$package/SHA256SUMS" || blocked 'static gateway package'
run="$app/build/lifecycle/run-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$run"
tmp=$(mktemp -d)
export ANDROID_AVD_HOME="$tmp/avd"
mkdir "$ANDROID_AVD_HOME" "$tmp/gw"
pid=
gateway=
cleanup() {
  trap - EXIT
  if test -n "$gateway" && kill -0 "$gateway" 2>/dev/null; then
    touch "$tmp/gw/stop"
    wait "$gateway" || true
  fi
  if test -f "$tmp/gw/server.log"; then cp "$tmp/gw/server.log" "$run/gateway.log"; fi
  if test -n "$pid" && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" || true
    wait "$pid" || true
  fi
  rm -rf "$tmp"
  echo "Results in $run"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
window=-no-window
if test "${FORTIS_EMULATOR_WINDOW:-no}" = yes; then window=; fi
echo no | avdmanager create avd -n FortisLab -k "$image" -d pixel_6 >/dev/null
# One capture per emulated NIC, written by QEMU itself: `mynet` is the
# cellular interface (eth0), `virtio-wifi` is Wi-Fi (wlan0). They belong to
# the emulator process, so they keep recording across a guest reboot.
# The emulator's own -tcpdump and `emu network capture` are not used: they
# record only the cellular NIC. No -netspeed: with traffic shaping this
# emulator writes some delayed frames as garbage, and an unreadable frame
# counts as outside the tunnel. Whole frames are recorded. The runner
# compacts both files when it finishes.
# By default the emulator advertises only a site-local IPv6 prefix. A
# documentation prefix gives both links a global-scope address and a default
# route, so Android treats them as dual-stack and really tries IPv6. Nothing
# can answer: this Mac's own network is not changed.
# FORTIS_EMULATOR_ARGS adds emulator options for an experiment. Word
# splitting is intended.
# shellcheck disable=SC2086
emulator -avd FortisLab -port 5584 -no-audio -no-snapshot -no-boot-anim \
  -gpu swiftshader_indirect $window \
  -wifi-user-mode-options ipv6-net=2001:db8:5584::/64 \
  -network-user-mode-options ipv6-net=2001:db8:5585::/64 ${FORTIS_EMULATOR_ARGS:-} -qemu \
  -object "filter-dump,id=fwcell,netdev=mynet,file=$run/capture-cell.pcap,maxlen=65535" \
  -object "filter-dump,id=fwwifi,netdev=virtio-wifi,file=$run/capture-wifi.pcap,maxlen=65535" \
  >"$run/emulator.log" 2>&1 &
pid=$!
for _ in $(seq 1 240); do
  kill -0 "$pid" || { tail "$run/emulator.log"; exit 1; }
  if adb -s "$FW_EMULATOR" shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then break; fi
  sleep 1
done
device() { adb -s "$FW_EMULATOR" "$@"; }
device emu avd name | tr -d '\r' | grep -qx FortisLab
test "$(device shell getprop ro.hardware | tr -d '\r')" = ranchu
# Bound incidental update traffic from the stock Play Store image.
device shell pm disable-user --user 0 com.android.vending >/dev/null
device install "$apk" >/dev/null
device install "$probe" >/dev/null
device shell pm grant io.fortisnet.vpn android.permission.POST_NOTIFICATIONS
FW_LAB_TTL="${FW_LAB_TTL:-10800}" sh "$app/../node-os/tools/fortiswire/lifecycle-gateway.sh" \
  "$package" "$NODE_OS_IMAGE" "$tmp/gw" >"$run/gateway-setup.log" 2>&1 &
gateway=$!
for _ in $(seq 1 180); do
  if test -e "$tmp/gw/ready"; then break; fi
  kill -0 "$gateway" 2>/dev/null || { tail -20 "$run/gateway-setup.log"; exit 1; }
  sleep 1
done
test -e "$tmp/gw/ready" || { tail -20 "$run/gateway-setup.log"; exit 1; }
status=0
# ipv6_dual_exit swaps the lab for its dual-stack profile and needs these.
export FW_LIFECYCLE_GATEWAY="$app/../node-os/tools/fortiswire/lifecycle-gateway.sh"
export FW_LIFECYCLE_PACKAGE="$package" FW_LIFECYCLE_TMP="$tmp"
python3 -B "$app/tool/lifecycle_scenarios.py" ${resume:+--resume "$resume"} --state "$tmp/gw" --out "$run" \
  --capture "$run/capture-cell.pcap" --capture "$run/capture-wifi.pcap" "$@" || status=$?
exit "$status"
