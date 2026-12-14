#!/bin/bash
set -euo pipefail
umask 077
export LC_ALL=C
cd /run/salami-als.rugApWch
exec >>adsp-status.log 2>&1
p=/sys/class/remoteproc/remoteproc1
test "$(sha256sum /sys/kernel/notes | cut -d' ' -f1)" = 27ffc4426d6d835b1b5eefed88942f827b15e3239f1eb6652fc42dd916d14395
test "$(sha256sum /lib/firmware/qcom/sm8550/oneplus/salami/adsp.mdt | cut -d' ' -f1)" = e8087043291a00b847b0eb681c759df7e9965494540e1b1440aff01ced209509
grep -azxq oneplus,salami /proc/device-tree/compatible
date -Is

test "$(cat $p/name)" = adsp
test "$(cat $p/firmware)" = qcom/sm8550/oneplus/salami/adsp.mdt
test "$(cat $p/state)" = running
test "$(cat /sys/class/remoteproc/remoteproc0/state)" = running
test "$(wc -l < adsp.sha)" = 61
manifest=$PWD/adsp.sha
(cd /lib/firmware/qcom/sm8550/oneplus/salami; sha256sum --quiet -c "$manifest")
printf 'Firmware files verified\n'
test "$(cat /sys/class/power_supply/qcom-battmgr-bat/capacity)" -gt 40
if qrtr-lookup 400 | grep -Eq '^\s+400\s'; then exit 1; fi
test "$(systemctl show "${PWD##*/}-rpc2" -p MainPID --value)" = 17906
cp -a data live3
for s in /proc/asound/card0/pcm*/sub*/status; do grep -qx closed "$s"; done
calls=$(mmcli -m any --voice-list-calls -K)
echo "$calls" | grep -E '^modem\.voice\.call +: 0$'
echo "idle"
systemctl stop "${PWD##*/}-rpc2"
if fuser -s /dev/fastrpc-adsp; then exit 1; fi
if [ "${1:-}" != "one-adsp-cycle" ]; then exit 1; fi
restore() {
  if [ "$(cat $p/state)" = offline ]; then
    echo 'restoring ADSP'
    echo start > "$p/state"
  fi
}
trap restore EXIT
date -Is
echo stop > "$p/state"
echo "state after request: $(cat $p/state)"
if [ "$(cat "$p/state")" != offline ]; then
  echo start > "$p/state"
  exit 1
fi
restore
test "$(cat $p/state)" = running
trap - EXIT
date -Is
echo "ADSP running"
for x in {1..100}; do if [ -c /dev/fastrpc-adsp ]; then break; fi; sleep .1; done
test -c /dev/fastrpc-adsp
unit=${PWD##*/}-rpc3
systemd-run --quiet --collect --unit="$unit" -p ProtectSystem=strict -p ProtectHome=yes -p "ReadWritePaths=$PWD/live3/sensors/persist" -p NoNewPrivileges=yes -p CapabilityBoundingSet= -p UMask=0077 -p RuntimeMaxSec=2400s -p MemoryMax=96M -p LimitFSIZE=25165824 -p StandardOutput=file:$PWD/rpc3.log -p StandardError=inherit "$PWD/hexagonrpcd-verbose" -f /dev/fastrpc-adsp -d adsp -s -R "$PWD/live3"
for x in {1..90}; do
 if qrtr-lookup 400 | grep -E '^\s+400\s'; then
   date -Is; LD_LIBRARY_PATH="$PWD/bin" timeout 24 stdbuf -oL bin/ssccli --sensor=light --timeout=19 | while IFS= read -r line; do printf '%s %s\n' "$(date -Iseconds)" "$line"; done
   break
 fi
 sleep 1
done
date -Is
cat /sys/class/remoteproc/*/state
wc -l rpc3.log
cat /sys/class/power_supply/qcom-battmgr-bat/{charge_control_start_threshold,charge_control_end_threshold,status}
