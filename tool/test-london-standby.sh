#!/bin/sh
# Isolated Android lab only. The already connected app starts on London 01.
# No identity creation, credential reads, node changes or host route changes.
set -eu
case ${ANDROID_SERIAL:-} in
  emulator-[0-9]*) ;;
  *) echo 'Specify ANDROID_SERIAL for a disposable emulator.' >&2; exit 2 ;;
esac
device() { adb -s "$ANDROID_SERIAL" "$@"; }
[ "$(device shell getprop ro.kernel.qemu)" = 1 ]
[ "$(device shell id -u)" = 0 ]
case ${1:-pair} in
  pair|heartbeat|retention) ;;
  *) echo 'Usage: test-london-standby.sh [pair|heartbeat|retention]' >&2; exit 2 ;;
esac
device shell sh -s "${1:-pair}" <<'ANDROID'
set -eu
app=io.fortisnet.vpn
probe=io.fortisnet.probe
owner=$(pidof "$app")
test -n "$owner"
pm path "$probe" | grep -q '^package:'
test -d /sys/class/net/tun0
tun=$(cat /sys/class/net/tun0/ifindex)
events() { logcat --pid="$owner" -d -v epoch -s FortisWire:I; }
ready() {
  for i in $(seq 1 80); do
    test "$(pidof "$app")" = "$owner"
    test "$(cat /sys/class/net/tun0/ifindex)" = "$tun"
    if events | grep -v "Owner check" | tail -1 | grep -q 'Standby verified'; then return; fi
    sleep .25
  done
  echo 'No verified standby' >&2
  exit 1
}
prepare() {
  am force-stop "$probe"
  run-as "$probe" mkdir -p files
  run-as "$probe" rm -f files/result files/timing
}
verify() {
  am start -n "$probe/.Check" --es expected "$1" --ez recovery true >/dev/null
  for i in $(seq 1 400); do
    if test -s "/data/data/$probe/files/result"; then
      end=$(date +%s.%N)
      result=$(run-as "$probe" cat files/result)
      if test "$result" = EXIT_MATCH; then return; fi
      echo "Exit verification failed: $result" >&2
      exit 1
    fi
    sleep .02
  done
  echo 'No probe result' >&2
  exit 1
}
trial() (
  src=$1; dst=$2; mode=$3
  ready
  prepare
  verify "$src"
  prepare
  if test "$mode" = hard; then
    rule() { iptables "$1" OUTPUT -p udp -d "$src" --dport 41230 -j DROP; }
  else
    rule() { iptables "$1" INPUT -p udp -s "$src" --sport 41230 -j DROP; }
  fi
  if rule -C 2>/dev/null; then echo 'Fault rule already present' >&2; exit 1; fi
  inserted=0
  cleanup() { if test "$inserted" = 1; then rule -D; fi; }
  trap cleanup EXIT
  trap 'exit 1' HUP INT TERM
  start=$(date +%s.%N)
  rule -I
  inserted=1
  verify "$dst"
  rule -D
  inserted=0
  ready
  events | awk -v src="$src" -v dst="$dst" -v mode="$mode" -v start="$start" -v end="$end" '
    $1+0 > start && /Standby promoted reason=/ { promoted=$1; count++; cause=$NF }
    promoted && /Standby verified/ { verified=$1 }
    END {
      if (count!=1 || !verified || verified<promoted || promoted>end || end<start) {
        print "Invalid timing sequence, promotions=" (count+0) " verified=" (verified+0)
        exit 1
      }
      if ((mode=="hard" && cause!="reason=write") || (mode=="silent" && cause!="reason=silence")) {
        print "Unexpected promotion reason", mode, cause
        exit 1
      }
      printf "%s,%s,%s,%s,%.0f,%.0f,%.0f\n", src,dst,mode,cause,
             (promoted-start)*1000,(end-start)*1000,(verified-promoted)*1000
    }'
)
if test "$1" = heartbeat || test "$1" = retention; then
  # The current London profile has 57-byte IPv4 heartbeats. Check the
  # actual drop counter so a changed wire size cannot pass silently.
  ready
  prepare
  verify 138.68.172.190
  rule() {
    iptables "$1" INPUT -p udp -s 138.68.172.190 --sport 41230 \
      -m length --length 57 -m limit --limit 1/min --limit-burst 1 -j DROP
  }
  if rule -C 2>/dev/null; then echo 'Fault rule already present' >&2; exit 1; fi
  start=$(date +%s.%N)
  rule -I
  trap 'rule -D' EXIT
  trap 'exit 1' HUP INT TERM
  sleep 3
  iptables -nvL INPUT | awk '/138[.]68[.]172[.]190/ && /spt:41230/ && /length 57/ { drops+=$1 }
      END {
        print "matching heartbeat drops=" (drops+0)
        if (drops!=1) exit 1
      }'
  rule -D
  trap - EXIT HUP INT TERM
  prepare
  verify 138.68.172.190
  ready
  events | awk -v start="$start" -v mode="$1" '
    $1+0 > start && /Owner check started/ { checked++ }
    $1+0 > start && /Standby promoted|Worker stopped/ { switched++ }
    END {
      print "owner checks=" (checked+0) " promotions or worker stops=" (switched+0)
      if (switched || checked>1) exit 1
      if (mode=="heartbeat" && checked!=1) {
        print "Exit retained but the explicit owner-check branch was not exercised"
        exit 1
      }
    }'
  echo 'Dropped one heartbeat and retained London 01 on the original interface'
  exit 0
fi
echo 'from,to,fault,logged_reason,promotion_ms,https_ms,rebuild_ms'
for mode in hard silent; do
  trial 138.68.172.190 157.245.44.97 "$mode"
  trial 157.245.44.97 138.68.172.190 "$mode"
done
ANDROID
