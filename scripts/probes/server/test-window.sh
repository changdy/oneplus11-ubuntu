#!/usr/bin/env bash
# Rehearse the short checks without changing the trial image or its deadlines.
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
trial=$(realpath -e "${1:?server RAM trial}")
base=$(realpath -e "${2:?disposable systemd root}")
out=$(realpath -m "${3:?new output directory}")
id=$(cat "$trial/build-id.txt")
[[ $EUID == 0 && $# == 3 && $id =~ ^server-rpmh-ram-[0-9]{8}T[0-9]{6}Z$ ]]
[[ $base != / && $out != "$base"/* && -f $base/etc/salami-userdata-build ]]
mkdir -m0700 "$out"
root=$(mktemp -d "$out/fixture.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
cp -a "$base/." "$root/"
units=$root/etc/systemd/system
[[ $(realpath -e "$units/multi-user.target.wants") == "$units/multi-user.target.wants" ]]
[[ $(realpath -e "$root/opt") == "$root/opt" ]]
[[ ! -e $units/salami-ram-check.service && ! -L $units/salami-ram-check.service ]]
mkdir -m0755 "$root/opt/ram-check"
install -m0644 "$here"/{check-ram.sh,kernel-checks.sh,direct-io.py} "$root/opt/ram-check/"
sha256sum "$here"/{check-ram.sh,kernel-checks.sh,direct-io.py,test-return.py,test-window.sh} \
    "$here/../phb110_qemu.py" "$trial/SHA256SUMS" > "$out/inputs.sha256"
cat > "$units/salami-ram-check.service" <<UNIT
[Unit]
After=local-fs.target swap.target docker.service cockpit.socket salami-rpmh-trial-return.timer network.target
[Service]
Type=oneshot
RuntimeDirectory=salami-ram-check
RuntimeDirectoryMode=0700
ExecStartPre=/usr/bin/cp -a /opt/ram-check/. /run/salami-ram-check/
ExecStart=/usr/bin/bash /run/salami-ram-check/check-ram.sh $id
StandardOutput=tty
StandardError=inherit
TTYPath=/dev/ttyAMA0
UNIT
chmod 0644 "$units/salami-ram-check.service"
ln -s ../salami-ram-check.service "$units/multi-user.target.wants/"
python3 -B "$here/test-return.py" "$trial" "$out/boot" --systemd-root "$root"
sha256sum --strict --quiet -c "$out/inputs.sha256"
# A serial console can prefix the first line with a terminal query.
awk -F'uptime=' '
    /SALAMI_RAM_START uptime=[0-9]/ {started = $NF+0}
    /SALAMI_RAM_PASS uptime=[0-9]/ {finished = $NF+0}
    /SALAMI_RAM_FAIL/ {failed = 1}
    END {
        if (failed || !started || finished <= started || finished >= 180) exit 1
        printf "PASS checks %.2fs to %.2fs, %.2fs spare\n", started, finished, 180-finished
    }
' "$out/boot/serial.log"
