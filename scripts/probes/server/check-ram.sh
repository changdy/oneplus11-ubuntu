#!/usr/bin/env bash
# Run as root only from a verified read-only server trial. No boot operations.
set -Eeuo pipefail
umask 077
export LC_ALL=C
trial=/run/salami-userdata-trial
trap 'echo "SALAMI_RAM_FAIL line=$LINENO status=$?"' ERR
[[ $EUID == 0 && $# == 1 ]]
deadline=180
if [[ $1 =~ ^split1-server-[0-9a-f]{16}$ ]]; then
    trial=/run/salami-server-trial
    deadline=360
    [[ $(uname -r) == 7.3.5-salami-phosh-adsp-rpmh-trial ]]
    pair=$(cat /run/salami-usb-voice/active)
    [[ $pair =~ ^[0-9a-f]{64}\ [0-9a-f]{64}$ ]]
    printf '%s\0' "$pair" | cmp - /sys/firmware/devicetree/base/oneplus,salami-voice-pair
    printf '%s  /sys/kernel/notes\n' "${pair%% *}" | sha256sum --quiet --strict -c -
    grep -Fq " /usr/lib/modules/$(uname -r) tmpfs ro," /proc/mounts
    grep -Fq 'MM pair active' /run/evidence/report.txt
    grep -Fq 'USB voice pair active' /run/evidence/report.txt
    [[ $(systemctl get-default) == graphical.target ]]
else
    [[ $1 =~ ^server-rpmh-ram-[0-9]{8}T[0-9]{6}Z$ && $(uname -r) == 7.3.5-salami-phosh-adsp-rpmh-trial-server ]]
fi
[[ $(cat "$trial/boot-id") == "$1" ]]
[[ $(stat -fc %T /run) == tmpfs && -d /sys/module/salami_trial_reset ]]
grep -q ' / overlay rw,' /proc/mounts
grep -q " $trial/lower ext4 ro," /proc/mounts
declare -A seen=()
for lun in {0..5}; do
    disk=$(cat "/run/luns/$lun")
    [[ $disk =~ ^[sv]d[a-z]$ && $(cat "/sys/block/$disk/ro") == 1 && ! -v seen[$disk] ]]
    seen[$disk]=1
    for part in /sys/block/"$disk"/*/partition; do
        [[ ! -e $part || $(cat "${part%/*}/ro") == 1 ]]
    done
done
systemctl is-active --quiet salami-rpmh-trial-return.timer
grep -Fxq "OnBootSec=${deadline}s" /etc/systemd/system/timers.target.wants/salami-rpmh-trial-return.timer
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
source "$here/kernel-checks.sh"
work=$(mktemp -d /run/salami-check.XXXXXXXX)
cd "$work"

isolated() {
    # Keep temporary ports, routes and named network namespaces off the SSH link.
    unshare --mount --propagation private --net --pid --fork --kill-child --mount-proc \
        bash -euo pipefail -c '
        [[ $$ == 1 ]]
        source "$1/kernel-checks.sh"
        mount -t tmpfs -o size=8m,mode=0700 tmpfs /run
        cd /run
        ip link set lo up
        "$2"
    ' private "$here" "$1"
}

echo "SALAMI_RAM_START uptime=$(cut -d' ' -f1 /proc/uptime)"
cpu
[[ ! -e /var/lib/samba/private/passdb.tdb ]]
smb /run/salami-server/share
isolated wireguard
systemctl is-active docker.service containerd.service
[[ $(docker --host=unix:///run/docker.sock info --format '{{.DockerRootDir}}') == /run/salami-server/docker ]]
echo 'Docker RAM storage OK'
if [[ $deadline == 360 ]]; then
    export DOCKER_HOST=unix:///run/docker.sock DOCKER_CONFIG="$work/client"
    docker network inspect bridge --format '{{.Driver}}' | grep -Fx bridge
    docker buildx version
    docker compose version
    # Probe traffic in private namespaces. No routes or test ports on the phone.
    bash "$here/check-docker-netns.sh" < "$here/busybox"
    systemctl is-active --quiet docker
fi
cockpit
awk '$1=="/dev/zram0" && $3>0 && $5==100 {print; ok=1} END {exit !ok}' /proc/swaps
grep -F '[lz4]' /sys/block/zram0/comp_algorithm
systemd-run --quiet --wait --pipe --collect -p IOAccounting=yes -p Delegate=io -p RuntimeMaxSec=45 \
    /usr/bin/python3 -IB "$here/direct-io.py" ram
isolated routing
systemctl is-active --quiet salami-rpmh-trial-return.timer
echo "SALAMI_RAM_PASS uptime=$(cut -d' ' -f1 /proc/uptime)"
