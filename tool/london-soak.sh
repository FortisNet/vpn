# Sourced only by test-london-udp.sh in the disposable emulator.
initial=$(tun_index)
test -n "$initial"
guard_tun() { test "$(tun_index)" = "$initial" || { echo "VPN interface replaced or lost"; exit 1; }; }
observe() {
  guard_tun
  if verify_ip "$peer" false "$1"; then
    guard_tun
    return 0
  fi
  guard_tun
  case "$result" in TIMEOUT|ERROR_ConnectException|ERROR_SocketException) return 1 ;; *) exit 1 ;; esac
}
recover() {
  for retry in 1 2 3 4 5 6; do
    if observe "$1-$retry"; then return 0; fi
    sleep 2
  done
  echo "No recovery after $1"
  exit 1
}
wifi() {
  device shell svc wifi "$1"
  for poll in $(seq 1 30); do
    guard_tun
    device shell dumpsys connectivity >"$tmp/transport"
    active=$(awk '/Active default network:/ {print $4;exit}' "$tmp/transport")
    if grep -F "NetworkAgentInfo{network{$active}" "$tmp/transport" | grep -F "ni{$2" | grep -q IS_VALIDATED; then
      echo "Validated $2 after wifi $1"
      return 0
    fi
    sleep 1
  done
  echo "Could not confirm $2"
  exit 1
}
leak_check() {
  guard_tun
  device shell am force-stop "$probe_pkg"
  device shell run-as "$probe_pkg" rm -f files/result
  device shell am start -W -n "$probe_pkg/.Check" --ez leaks true >/dev/null
  for attempt in $(seq 1 30); do
    outcome=$(device exec-out run-as "$probe_pkg" cat files/result 2>/dev/null || true)
    case "$outcome" in ""|cat:*) sleep .2 ;; *) break ;; esac
  done
  echo "IPv4-only probe $outcome expected=$1"
  test "$outcome" = "$1"
  guard_tun
}
device shell svc data enable
device emu network capture start "$tmp/switch.pcap" | grep -q OK
wifi enable WIFI
recover wifi
leak_check DNS_OK
wifi disable MOBILE
recover mobile
leak_check DNS_OK
wifi enable WIFI
recover restored
london "doas -n touch $dir/pause"
for poll in $(seq 1 10); do
  if london "doas -n test -e $dir/paused"; then break; fi
  sleep .2
done
london "doas -n test -e $dir/paused"
leak_check DNS_TIMEOUT
if observe outage; then echo 'Unexpected internet access during outage'; exit 1; fi
london "doas -n test -e $dir/paused"
echo 'Blocked while isolated gateway unavailable'
sleep 15
recover outage-recovery
leak_check DNS_OK
device emu network capture stop | grep -q OK
packets() { tcpdump -nn -r "$tmp/switch.pcap" "$1" >"$tmp/packets" && wc -l <"$tmp/packets"; }
outer=$(packets "udp and dst host $peer and dst port 41212")
bypass=$(packets '(dst host 1.1.1.1 and (dst port 53 or dst port 443)) or (ip6 and dst net 2000::/3)')
echo "Switch and outage capture outer=$outer direct_probe_or_global_ipv6=$bypass"
test "$outer" -gt 0 && test "$bypass" -eq 0 || exit 1
before=$(grep -c 'Private point active' "$tmp/server.log")
start=$(date +%s)
samples=0
interruptions=0
while test "$(($(date +%s)-start))" -lt 3600; do
  sleep 20
  samples=$((samples+1))
  if ! observe "steady-$samples-$(date -u +%T)"; then
    interruptions=$((interruptions+1))
    observe "retry-$samples" || exit 1
  fi
done
after=$(grep -c 'Private point active' "$tmp/server.log")
echo "Steady elapsed=$(($(date +%s)-start)) probes=$samples interruptions=$interruptions new_sessions=$((after-before))"
test "$((after-before))" -ge 15
