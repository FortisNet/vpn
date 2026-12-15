# Only sourced after bootstrap of a disposable FortisLab Android emulator.
set -eu
package=io.fortisnet.vpn
probe_pkg=io.fortisnet.probe
tools="$app/../node-os/tools/fortiswire"
peer=138.68.172.190
vm=${FW_LONDON_GUEST_DIR:-}
if test -n "$vm"; then
  case "$vm" in /tmp/fwvm????????) ;; *) exit 2 ;; esac
  case "${vm#/tmp/fwvm}" in *[!a-zA-Z0-9]*) exit 2 ;; esac
  test "${FW_LONDON_SOAK:-no}" = no
fi
soak=${FW_LONDON_SOAK:-no}
case "$soak" in yes|no) ;; *) exit 2 ;; esac
device() { adb -s "$FW_EMULATOR" "$@"; }
london() {
  ssh -T -i "$HOME/.ssh/digitalocean_id_ed25519" -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile="$HOME/.ssh/fortiswire-london.known_hosts" -o HostKeyAlgorithms=ssh-ed25519 \
    -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 "alpine@$peer" "$@"
}
direct=$(london 'grep -qx ID=fortis-node-os /etc/os-release && doas -n true && echo "${SSH_CONNECTION%% *}"')
python3 -c 'import sys,ipaddress; sys.exit(not ipaddress.IPv4Address(sys.argv[1]).is_global)' "$direct"
test "$direct" != "$peer"
if test -n "$vm"; then
  device emu avd name | tr -d '\r' | grep -qx FortisLab
  device shell pm disable-user --user 0 com.android.vending >/dev/null
  device emu network speed full | grep -q OK
elif test "$soak" = yes; then
  device emu network speed 20000:20000 | grep -q OK
fi
device install "$tmp/test.apk"
device install "$app/build/probe/outputs/apk/debug/probe-debug.apk"
(cd "$tmp"; sh "$app/../fortiswire/vpn/tests/credentials.sh")
echo london-aegis >"$tmp/scope"
echo "$peer" >"$tmp/endpoint"
. "$tools/android-enroll.sh"
enroll_android
activate_android
device shell am force-stop "$package"
verify_ip() {
  device shell am force-stop "$probe_pkg" >/dev/null
  device shell run-as "$probe_pkg" rm -f files/result files/timing
  device shell am start -W -n "$probe_pkg/.Check" --es expected "$1" --ez baseline "$2" >/dev/null
  result=
  for count in $(seq 1 50); do
    result=$(device exec-out run-as "$probe_pkg" cat files/result 2>/dev/null || true)
    case "$result" in ""|cat:*) sleep .2 ;; *) break ;; esac
  done
  timing=$(device exec-out run-as "$probe_pkg" cat files/timing)
  echo "$3 $result $timing"
  test "$result" = EXIT_MATCH || return 1
  case "$timing" in "stage=exit_$1 "*) ;; *) return 1 ;; esac
}
for startup in 1 2 3 4 5; do
  if verify_ip "$direct" true Before; then break; fi
  case "$result" in TIMEOUT|NETWORK_CHANGED) test "$startup" -lt 5 || exit 1 ;; *) exit 1 ;; esac
  sleep 3
done
cp "$2" "$tmp/london"
cp "$tmp/client.pem" "$tmp/client-1.pem"
cp "$tools/london-udp.sh" "$tmp/"
openssl x509 -in "$tmp/client.pem" -outform DER -out "$tmp/client.der"
shasum -a 256 "$tmp/client.der" | cut -d" " -f1 >"$tmp/client.id"
(cd "$tmp"; COPYFILE_DISABLE=1 tar cf bundle.tar client.id ca.pem server.pem server.key client-1.pem london london-udp.sh)
digest=$(shasum -a 256 "$tmp/bundle.tar" | cut -d' ' -f1)
dir=$(london 'doas -n mktemp -d /run/fwudpXXXXXXXX')
case "$dir" in /run/fwudp????????) ;; *) exit 2 ;; esac
case "${dir#/run/fwudp}" in *[!a-zA-Z0-9]*) exit 2 ;; esac
echo "Temporary London directory $dir"
session=
finish_udp() {
  trap - EXIT HUP INT TERM
  status=0
  device shell am force-stop "$package" || true
  if test -n "$session"; then
    london "doas -n touch $dir/stop" || status=1
    wait "$session" || status=1
    cat "$tmp/server.log"
  fi
  london "doas -n sh -ec 'cd $dir
    test ! -e /sys/class/net/fwpoint10
    if grep -qi \":A0FC \" /proc/net/udp; then exit 1; fi
    nft list chain inet fortis input >rules
    if grep -F \"${dir##*/}\" rules; then exit 1; fi
    test \"\$(cat /proc/sys/net/ipv4/conf/eth0/forwarding)\" = 1
    for file in bundle.tar client.id ca.pem server.pem server.key client-1.pem london london-udp.sh add.nft remove.nft rules ready stop pause.nft pause paused; do
      if test -f \"\$file\"; then unlink \"\$file\"; fi
    done
    cd /; rmdir $dir; echo Verified London UDP cleanup'" || status=1
  cleanup
  if test "$status" != 0; then exit 1; fi
}
trap finish_udp EXIT
trap 'exit 1' HUP INT TERM
london "doas -n sh -ec 'cd $dir; umask 077; cat >bundle.tar; echo \"$digest  bundle.tar\" | sha256sum -c -; tar xf bundle.tar; unlink bundle.tar; chown 0:0 ./*; chmod 600 server.key; chmod 700 london'" <"$tmp/bundle.tar"
london "doas -n sh -ec 'cd $dir; exec sh london-udp.sh $direct $soak $vm'" </dev/null >"$tmp/server.log" 2>&1 &
session=$!
for attempt in $(seq 1 15); do
  if london "doas -n test -e $dir/ready"; then break; fi
  kill -0 "$session"
  sleep .4
done
london "doas -n test -e $dir/ready"
if test -n "$vm"; then
  for attempt in $(seq 1 30); do
    if grep -q FW-EXIT-READY "$tmp/server.log"; then break; fi
    kill -0 "$session"
    sleep .5
  done
  grep -q FW-EXIT-READY "$tmp/server.log"
fi
device shell am start -W -n "$package/.MainActivity" >/dev/null
tap_action() {
  taps=0
  for attempt in $(seq 1 12); do
    sleep 1
    device shell uiautomator dump /sdcard/udp.xml >/dev/null || continue
    device exec-out cat /sdcard/udp.xml >"$tmp/ui.xml"
    if test "$1" = connect && grep -q 'AEGIS-128L' "$tmp/ui.xml"; then return 0; fi
    if test "$1" = disconnect && grep -q 'content-desc="Disconnected"' "$tmp/ui.xml"; then
      test "$taps" -gt 0
      echo "Flutter reports Disconnected after $taps tap(s)"
      return 0
    fi
    tap=$(python3 "$app/tool/aegis-button.py" "$tmp/ui.xml" "$1")
    case "$tap" in
      "") device shell input swipe 40 1770 40 500 350 ;;
      wait) ;;
      *)
        echo "Android $1 tap at $tap"
        device shell input tap $tap
        taps=$((taps+1))
        if test "$1" = disconnect && test "$taps" = 3; then
          echo "Disconnect did not complete"
          return 1
        fi
        ;;
    esac
  done
  device logcat -d -s FortisWire
  return 1
}
tun_index() {
  device shell dumpsys connectivity | sed -n '/InterfaceName: tun0 /s/.*NetworkAgentInfo{network{\([0-9]*\)}.*/\1/p' | head -1
}
tap_action connect
test -n "$(tun_index)" || { echo "Missing Android VPN network"; exit 1; }
grep -q 'Private point active' "$tmp/server.log"
echo 'Flutter reports AEGIS-128L, strict London UDP session active'
for n in 1 2 3; do
  if ! verify_ip "$peer" false "Connected-$n"; then
    test "$soak" = yes && test "$result" = TIMEOUT || exit 1
    verify_ip "$peer" false "Connected-$n-retry"
  fi
  sleep 1
done
grep -q 'FortisWire kernel received IP record' "$tmp/server.log"
grep -q 'FortisWire kernel sent IP record' "$tmp/server.log"
echo 'Verified bidirectional FortisWire kernel records'
if test "$soak" = yes; then . "$app/tool/london-soak.sh"; fi
device shell am start -W -n "$package/.MainActivity" >/dev/null
tap_action disconnect
for count in $(seq 1 20); do
  if test -z "$(tun_index)"; then break; fi
  sleep .25
done
if test -n "$(tun_index)"; then echo "Android TUN still present"; exit 1; fi
verify_ip "$direct" true After
