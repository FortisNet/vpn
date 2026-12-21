# Sourced only after the disposable FortisLab emulator has booted.
device() { adb -s "$FW_EMULATOR" "$@"; }
package=io.fortisnet.vpn
tools="$app/../node-os/tools/fortiswire"
device install "$tmp/test.apk"
(cd "$tmp"; sh "$app/../fortiswire/vpn/tests/credentials.sh")
echo app >"$tmp/scope"
echo 127.0.0.1 >"$tmp/endpoint"
. "$tools/android-enroll.sh"
enroll_android
activate_android
device shell am force-stop "$package"
remote=/data/local/tmp/fortis-aegis
device shell mkdir -m 700 "$remote"
if test -n "${FW_AEGIS_LONDON_SINK:-}"; then
  device push "$tmp/peer" "$remote/peer"
  python3 -u "$app/tool/aegis-ssh-peer.py" "$tmp" "$FW_AEGIS_LONDON_SINK" >"$tmp/peer.log" 2>&1 &
else
  for file in ca.pem server.pem server.key client.pem peer; do
    device push "$tmp/$file" "$remote/$file"
  done
  device shell "cd $remote && chmod 700 peer && ./peer" >"$tmp/peer.log" 2>&1 &
fi
peer_pid=$!
device shell am start -W -n "$package/.MainActivity"
verified=no
for attempt in $(seq 1 18); do
  sleep 1
  # A live chart can keep accessibility events busy indefinitely. Only use
  # local screenshot recognition after the disposable peer proves delivery.
  if test -z "${FW_AEGIS_LONDON_SINK:-}" && grep -q 'Authenticated inner packet received' "$tmp/peer.log"; then
    device exec-out screencap -p >"$tmp/active.png"
    if swift "$app/tool/read-lab-status.swift" "$tmp/active.png"; then
      verified=yes
    fi
    rm -f "$tmp/active.png"
  fi
  if test "$verified" != yes; then
    device shell uiautomator dump /sdcard/aegis.xml >/dev/null || continue
    device exec-out cat /sdcard/aegis.xml >"$tmp/ui.xml"
    if grep -q 'AEGIS-128L' "$tmp/ui.xml" && grep -q 'Authenticated inner packet received' "$tmp/peer.log"; then
      verified=yes
    fi
  fi
  if test "$verified" = yes; then
    cat "$tmp/peer.log"
    echo 'Flutter AEGIS-128L status and delivery passed on disposable Android TUN'
    device shell am force-stop "$package"
    if test -n "${FW_AEGIS_LONDON_SINK:-}"; then
      wait "$peer_pid" || { cat "$tmp/peer.log"; exit 1; }
      grep 'Verified temporary London sink cleanup' "$tmp/peer.log"
    fi
    break
  fi
  if ! kill -0 "$peer_pid" 2>/dev/null; then cat "$tmp/peer.log"; exit 1; fi
  tap=$(python3 "$app/tool/aegis-button.py" "$tmp/ui.xml")
  case "$tap" in
    "") device shell input swipe 40 1770 40 500 350 ;;
    wait) ;;
    *) device shell input tap $tap ;;
  esac
done
if test "$verified" != yes; then
  cat "$tmp/peer.log"
  device logcat -d -s FortisWire
  exit 1
fi
