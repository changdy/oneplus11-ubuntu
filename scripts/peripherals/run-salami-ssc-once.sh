#!/bin/bash
# One prepared attempt per invocation. Never start a remote processor or reboot.
set -euo pipefail
umask 077
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
root=/var/lib/salami-ssc-once
mode=once
if [[ $# == 1 && $1 == --display ]]; then
    mode=display
    root=/var/lib/salami-ssc-display
    shift
fi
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
    local block= page= profile
    if [[ $mode == display && -f bin/boards ]]; then
        profile=$(/bin/bash -p bin/match-phb110-board.sh --display) || return 1
        read -r sectors digest block page <<<"$profile" || return 1
        [[ $block =~ ^[0-9]+$ && $page =~ ^[0-9a-f]{64}$ ]] || return 1
    else
        read -r sectors digest <boot-a.check || return 1
    fi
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
            if [[ -n $page ]]; then
                actual=$(dd if="$dev" bs=4096 count=1 skip="$block" status=none | sha256sum) || return 1
                [[ ${actual%% *} == "$page" ]] || return 1
            fi
            return 0
        done <"$part/uevent"
    done
    return 1
}

published() {
    awk '$1 == 400 && $4 == 5 {found=1} END {exit !found}' <<<"$1"
}
start_proxy() {
    running || stop "ADSP unavailable after discovery"
    : >/run/salami-ssc-display.ready
    systemctl --no-block start iio-sensor-proxy.service
    stamp "desktop proxy requested"
}

cd -P "$root"
[[ $EUID == 0 && $# == 0 && $PWD == "$root" && $(stat -c '%u:%a' .) == 0:700 ]] || stop "directory"
if [[ $mode == once ]]; then
    [[ -d armed ]] || exit 0
    rmdir armed
    sync .
else
    [[ ! -e /var/lib/salami-ssc-once/armed ]] || stop "one-boot trial armed"
fi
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
if [[ $mode == display ]]; then
    # systemd removes the private RuntimeDirectory even after a timeout.
    work=/run/salami-ssc-display
    [[ ! -L $work && $(stat -c '%u:%a' "$work") == 0:700 ]] || stop "runtime directory"
else
    work=$(mktemp -d /run/salami-als.XXXXXXXX)
fi
: >"$work/survey.log"
tar --extract --file=snapshot.tar --directory="$work" --no-same-owner
cd "$work"
stamp unpacked
[[ -d live/sensors/persist && -x bin/salami-ssc-direct ]] || stop "snapshot"
# Use a single direct listener. Leave any existing QRTR service or client alone.
lookup=$(timeout 2 qrtr-lookup 400) || stop "QRTR lookup"
if published "$lookup"; then
    [[ $mode == display ]] || stop "SSC already published"
    # Let the standard libssc drivers discover an existing service.
    start_proxy
    exit 0
fi
if fuser -s "$node"; then
    stop "FastRPC in use"
elif (( $? != 1 )); then
    stop "cannot establish FastRPC availability"
fi
running && before 28 || stop "missed attachment window"
stamp launching
# dbus.socket appeared at 31 s on the reference boot. Spawn the protected
# worker directly. Only setpriv needs SETPCAP, to empty the bounding set.
rc=0
timeout -k 2 130 /usr/bin/bwrap --die-with-parent --unshare-pid --cap-drop ALL --cap-add CAP_SETPCAP --clearenv \
    --setenv PATH /usr/bin:/bin --setenv LC_ALL C.UTF-8 \
    --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib \
    --ro-bind /etc/ld.so.cache /etc/ld.so.cache --ro-bind-try /etc/localtime /etc/localtime \
    --proc /proc --remount-ro /proc --dev /dev --dev-bind /dev/fastrpc-adsp /dev/fastrpc-adsp \
    --ro-bind-try /run/systemd/journal/socket /run/systemd/journal/socket \
    --ro-bind "$PWD/bin" /trial/bin --ro-bind "$PWD/live" /trial/live \
    --bind "$PWD/live/sensors/persist" /trial/live/sensors/persist \
    --chdir /trial --remount-ro / -- \
    /usr/bin/setpriv --no-new-privs --bounding-set=-all --inh-caps=-all --ambient-caps=-all -- \
    /bin/bash -p -eo pipefail -c '
        zero=0; nnp=0
        while read -r field value; do
            case $field in
                CapInh:|CapPrm:|CapEff:|CapBnd:|CapAmb:)
                    [[ $value == 0000000000000000 ]] || exit 3
                    ((++zero)) ;;
                NoNewPrivs:) nnp=$value ;;
            esac
        done </proc/self/status
        [[ $zero == 5 && $nnp == 1 && ! -e /run/dbus/system_bus_socket ]] || exit 3
        read -r elapsed _ </proc/uptime
        echo "SSC isolated uptime=$elapsed s"
        if [[ $1 == display ]]; then
            export SALAMI_SSC_EARLY=1 SALAMI_SSC_DISPLAY=1 SALAMI_LIGHT_SECONDS=15
            exec ./bin/salami-ssc-direct -f /dev/fastrpc-adsp -d adsp -s -R "$PWD/live"
        fi
        SALAMI_SSC_EARLY=1 SALAMI_SSC_SURVEY=1 SALAMI_LIGHT_SECONDS=10 \
            ./bin/salami-ssc-direct -f /dev/fastrpc-adsp -d adsp -s -R "$PWD/live" 2>&1 |
            /usr/bin/python3 -ISB ./bin/check-salami-light.py --survey --boot-evidence --direct-input
    ' ssc "$mode" >survey.log 2>&1 || rc=$?
stamp "finished rc=$rc"
if [[ $mode == display && $rc == 0 ]]; then
    grep -Fxq 'SSC display discovery complete' survey.log || stop "incomplete discovery"
    for attempt in {1..8}; do
        if lookup=$(timeout 2 qrtr-lookup 400) && published "$lookup"; then
            start_proxy
            exit 0
        fi
        sleep 0.5
    done
    stop "SSC service unavailable after discovery"
fi
exit "$rc"
