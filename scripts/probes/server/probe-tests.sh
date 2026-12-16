#!/usr/bin/env bash
# Results go to the USB-only report. Keys never leave the test directory.
set -Eeuo pipefail
umask 077
[[ $EUID == 0 && -d /sys/module/salami_trial_reset && $PWD == /run/qa ]]
grep -Eq '^server-probe-[0-9]{8}T[0-9]{6}Z$' /etc/build-id
[[ ! -e /dev/sda && -f /probe/tests.sh && ! -e /run/salami-userdata-trial ]]
# shellcheck source=/dev/null
source /probe/kernel-checks.sh
result=/run/report/result.txt
group=/sys/fs/cgroup
report() { printf '%s\n' "$*" >> "$result"; }

quota() {
    mkdir "$group/test-cpu"
    echo '25000 100000' > "$group/test-cpu/cpu.max"
    echo "$BASHPID" > "$group/test-cpu/cgroup.procs"
    [[ $(cat "$group/test-cpu/cpu.max") == '25000 100000' ]]
    end=$((SECONDS+3))
    while (( SECONDS < end )); do :; done
    n=$(awk '$1=="nr_throttled" {print $2}' "$group/test-cpu/cpu.stat")
    (( n > 0 ))
    report "CPU quota=25000/100000 throttled=$n"
}

cifs() {
    grep -qw cifs /proc/filesystems
    grep -Fxq '    interfaces = lo' /etc/samba/smb.conf
    local pw pid
    pw=$(head -c 24 /dev/urandom | base64)
    printf '%s\n%s\n' "$pw" "$pw" | smbpasswd -s -a salami
    printf 'username=salami\npassword=%s\n' "$pw" > smb.cred
    unset pw
    setsid smbd --foreground --no-process-group --debug-stdout --option='server min protocol=SMB3_11' &
    pid=$!
    trap 'kill "$pid" 2>/dev/null || true' EXIT
    for _ in {1..80}; do
        if grep -q '0100007F:01BD ' /proc/net/tcp; then break; fi
        sleep .1
    done
    grep -q '0100007F:01BD ' /proc/net/tcp
    mkdir share
    mount.cifs //127.0.0.1/salami "$PWD/share" -o "credentials=$PWD/smb.cred,vers=3.1.1,iocharset=utf8,nosuid,nodev,noexec"
    head -c 65536 /dev/urandom > sample
    cp sample share/照片.bin
    umount share
    cmp sample /srv/salami/照片.bin
    mv /srv/salami/照片.bin /srv/salami/return.bin
    mount.cifs //127.0.0.1/salami "$PWD/share" -o "credentials=$PWD/smb.cred,vers=3.1.1,iocharset=utf8,ro"
    cmp sample share/return.bin
    umount share
    rm smb.cred
    kill "$pid"
    trap - EXIT
    report 'SMB 3.1.1 65536 bytes authenticated RW, RO remount OK'
}

swap_test() {
    [[ -b /dev/zram0 && $(cat /sys/block/zram0/disksize) == 0 ]]
    echo lz4 > /sys/block/zram0/comp_algorithm
    echo 32M > /sys/block/zram0/disksize
    mkswap /dev/zram0
    /usr/sbin/swapon -p 100 /dev/zram0
    awk '$1=="/dev/zram0" && $3>0 && $5==100 {ok=1} END {exit !ok}' /proc/swaps
    grep -Fq '[lz4]' /sys/block/zram0/comp_algorithm
    report 'ZRAM swap lz4 priority=100'
}

bandwidth() {
    local index dev
    index=$(cat /sys/class/zram-control/hot_add)
    [[ $index == 1 && $(cat /sys/block/zram1/disksize) == 0 ]]
    echo 8M > /sys/block/zram1/disksize
    dev=$(cat /sys/block/zram1/dev)
    mkdir "$group/test-io"
    echo "$dev rbps=1048576 wbps=1048576" > "$group/test-io/io.max"
    grep -Fq "$dev rbps=1048576 wbps=1048576" "$group/test-io/io.max"
    echo "$BASHPID" > "$group/test-io/cgroup.procs"
    /probe/io >> "$result"
    awk '$1==4194304 && $2>0 && $2<$1 {ok=1;print "ZRAM compressed_bytes=" $2} END {exit !ok}' \
        /sys/block/zram1/mm_stat >> "$result"
    echo 1 > /sys/block/zram1/reset
    echo 1 > /sys/class/zram-control/hot_remove
    [[ ! -e /sys/block/zram1 ]]
}

probe() {
    case "$1" in
        1) quota ;;
        2) cifs ;;
        3) wireguard; report 'WG handshake and bidirectional ping OK' ;;
        6) swap_test ;;
        7) bandwidth ;;
        8) routing; report 'IPv4 IPv6 table 101 before during after OK' ;;
    esac
}
fail=0
for task in 1 2 3 6 7 8; do
    report "START $task"
    set +e
    (set -e; trap 'report "ERROR $task line=$LINENO rc=$?"' ERR; probe "$task")
    rc=$?
    set -e
    if (( rc == 0 )); then report "PASS $task"; else report "FAIL $task"; fail=1; fi
done
[[ ! -e /dev/sda && ! -d /sys/module/phy_qcom_qmp_ufs ]]
report "END errors=$fail uptime=$(cut -d' ' -f1 /proc/uptime)"
exit "$fail"
