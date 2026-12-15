#!/bin/bash
# One prepared attempt. Never start a remote processor or request a reboot.
set -euo pipefail
umask 077
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
root=/var/lib/salami-ssc-once
release=7.3.5-salami-phosh-adsp-rpmh-trial
module=/lib/modules/$release/kernel/drivers/misc/fastrpc.ko
node=/dev/fastrpc-adsp
lock=/run/salami-als.lock

stop() { echo "Skipping early SSC: $*" >&2; exit 2; }
stamp() {
    read -r elapsed _ </proc/uptime
    echo "SSC $1 uptime=$elapsed s"
}
before() {
    read -r elapsed _ </proc/uptime || return 1
    [[ $elapsed =~ ^[0-9]+[.][0-9]+$ ]] && (( ${elapsed%%.*} < $1 ))
}
running() {
    local r
    for r in /sys/class/remoteproc/remoteproc*; do
        if [[ -f $r/name && $(<"$r/name") == adsp && $(<"$r/state") == running ]]; then
            return 0
        fi
    done
    return 1
}
check_boot() {
    # Verify kernel label, device number, size in sectors and both edges.
    local part key value dev numbers major minor sectors digest actual
    read -r sectors digest <boot-a.check || return 1
    [[ $sectors =~ ^[0-9]+$ && $digest =~ ^[0-9a-f]{64}$ ]] && (( sectors >= 256 )) || return 1
    for part in /sys/class/block/sd*; do
        [[ -f $part/uevent ]] || continue
        while IFS='=' read -r key value; do
            [[ $key == PARTNAME && $value == boot_a ]] || continue
            dev=/dev/${part##*/}
            [[ -b $dev && $(<"$part/size") == "$sectors" ]] || return 1
            numbers=$(stat -Lc '%t:%T' "$dev") || return 1
            IFS=: read -r major minor <<<"$numbers"
            [[ $(<"$part/dev") == "$((16#$major)):$((16#$minor))" ]] || return 1
            actual=$({
                dd if="$dev" bs=65536 count=1 status=none &&
                dd if="$dev" bs=65536 iflag=skip_bytes skip="$(((sectors - 128) * 512))" count=1 status=none
            } | sha256sum) || return 1
            [[ ${actual%% *} == "$digest" ]] || return 1
            return 0
        done <"$part/uevent"
    done
    return 1
}

cd -P "$root"
[[ $EUID == 0 && $# == 0 && $PWD == "$root" && $(stat -c '%u:%a' .) == 0:700 ]] || stop "directory"
[[ -d armed ]] || exit 0
rmdir armed
sync .
stamp claimed
before 26 || stop "late start"
[[ $(uname -r) == "$release" && $(findmnt -no FSTYPE -T /run) == tmpfs ]] || stop "system"
[[ -f early.sha256 && ! -L early.sha256 ]] || stop "missing preflight"
sha256sum --strict --quiet -c early.sha256
check_boot || stop "boot_a mismatch"
running || stop "ADSP unavailable"
[[ ! -e $lock && ! -L $lock ]] || stop "competing trial"
set -C
exec 9>"$lock"
set +C
flock -n 9
# An exit before extraction must not strand the normal interactive probe.
trap 'if [[ ! -s $lock && $lock -ef /proc/$$/fd/9 ]]; then rm -- "$lock"; fi' EXIT
stamp verified
if [[ ! -d /sys/module/fastrpc ]]; then
    before 26 || stop "late module"
    timeout -k 1 4 /usr/sbin/insmod "$module" || [[ -d /sys/module/fastrpc ]] || stop "module"
fi
while [[ ! -c $node ]]; do
    before 26 || stop "missing FastRPC"
    sleep 0.1
done
before 26 && running || stop "late FastRPC"
stamp bridge
work=$(mktemp -d /run/salami-als.XXXXXXXX)
: >"$work/survey.log"
tar --extract --file=snapshot.tar --directory="$work" --no-same-owner
cd "$work"
stamp unpacked
[[ -d live/sensors/persist && -x bin/salami-ssc-direct ]] || stop "snapshot"
# Use a single direct listener. Leave any existing QRTR service or client alone.
lookup=$(timeout 2 qrtr-lookup 400) || stop "QRTR lookup"
if awk '$1 == 400 && $4 == 5 {found=1} END {exit !found}' <<<"$lookup"; then
    stop "SSC already published"
fi
if fuser -s "$node"; then
    stop "FastRPC in use"
elif (( $? != 1 )); then
    stop "cannot establish FastRPC availability"
fi
running && before 28 || stop "missed attachment window"
stamp launching
# Start the native listener and the parser concurrently. Both are confined
# to the same transient unit. Recheck the deadline in the listener itself.
rc=0
systemd-run --quiet --collect --wait --pipe --expand-environment=no --unit="${PWD##*/}-sensors" \
    -p DefaultDependencies=no -p Conflicts=shutdown.target -p Before=shutdown.target \
    -p ProtectSystem=strict -p ProtectHome=yes -p "ReadWritePaths=$PWD/live/sensors/persist" \
    -p NoNewPrivileges=yes -p CapabilityBoundingSet= -p UMask=0077 \
    -p RuntimeMaxSec=130s -p MemoryMax=96M -p LimitFSIZE=12582912 \
    /bin/bash -p -o pipefail -c '
        SALAMI_SSC_EARLY=1 SALAMI_SSC_SURVEY=1 SALAMI_LIGHT_SECONDS=10 \
            "$1/bin/salami-ssc-direct" -f /dev/fastrpc-adsp -d adsp -s -R "$1/live" 2>&1 |
            /usr/bin/python3 -ISB "$1/bin/check-salami-light.py" --survey --boot-evidence --direct-input
    ' survey "$PWD" >survey.log 2>&1 || rc=$?
stamp "finished rc=$rc"
exit "$rc"
