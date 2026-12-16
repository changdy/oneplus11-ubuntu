#!/usr/bin/env bash
# Only for the disposable QEMU snapshot created by run-qemu.sh.
set -Eeuo pipefail
export LC_ALL=C
umask 077
[[ $(uname -m) == aarch64 && $(uname -r) == *-salami-phosh*-server ]]
[[ $(cat /sys/class/block/vda/serial) == salami-server-test && -x /opt/test/busybox ]]
[[ $(cat /proc/1/comm) == systemd && $(stat -fc %T /sys/fs/cgroup) == cgroup2fs ]]
cd /run
mkdir server-test
cd server-test
bb=/opt/test/busybox
passed=0
failures=0
trap 'echo "SALAMI_SERVER_ERROR ${check:-setup} line=$LINENO status=$?"' ERR

# shellcheck source=/dev/null
source /opt/test/kernel-checks.sh
containers() {
    /usr/local/sbin/salami-netfilter-transactions
    systemctl is-active docker.service containerd.service
    docker version --format '{{.Server.Version}}'
    docker compose version
    docker buildx version
    docker network inspect bridge --format '{{.Driver}}' | grep -Fx bridge
    mkdir ctx
    cp "$bb" ctx/busybox
    printf 'FROM scratch\nCOPY busybox /bin/busybox\n' > ctx/Dockerfile
    docker buildx build --network=none --load -t salami-check:local ctx
    docker run --rm --network none --pull never --cpus=0.5 --memory=64m --pids-limit=32 \
        salami-check:local /bin/busybox sh -ec '
        read quota period < /sys/fs/cgroup/cpu.max
        test "$((quota * 2))" = "$period"
        test "$(/bin/busybox cat /sys/fs/cgroup/memory.max)" = 67108864
        test "$(/bin/busybox cat /sys/fs/cgroup/pids.max)" = 32'
    # shellcheck source=/dev/null
    source /opt/test/container-network.sh
    dual_stack_transfer "$bb"
    echo 'Compose DNS, Buildx, cgroups, IPv4/IPv6 MASQUERADE and DNAT OK'
    /opt/test/check-docker-netns.sh < "$bb"
    systemctl is-active docker.service
}

zram() {
    awk '$1=="/dev/zram0" && $3>0 && $5==100 {print; ok=1} END {exit !ok}' /proc/swaps
    grep -F '[lz4]' /sys/block/zram0/comp_algorithm
    # Exercise compression on a second device. The live swap is never overwritten.
    local n
    n=$(cat /sys/class/zram-control/hot_add)
    [[ $n =~ ^[1-9][0-9]*$ ]]
    echo 8M > "/sys/block/zram$n/disksize"
    udevadm settle --timeout=15
    python3 /opt/test/direct-io.py zram "$n"
    awk '{print; ok=($1==4194304 && $2>0 && $2<$1)} END {exit !ok}' "/sys/block/zram$n/mm_stat"
    python3 /opt/test/direct-io.py release-zram "$n"
}

io() {
    # initramfs deliberately protects non-USB disks. Only touch a temporary
    # file on the emulated USB root, never a raw disk or a real partition.
    [[ $(blockdev --getro /dev/vda) == 1 ]]
    systemd-run --quiet --wait --pipe -p IOReadBandwidthMax="/var/tmp 1048576" \
        -p IOWriteBandwidthMax="/var/tmp 1048576" bash -ec '
        group=/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)
        cat "$group/io.max"
        grep -F "rbps=1048576 wbps=1048576" "$group/io.max"
        python3 /opt/test/direct-io.py io
        cat "$group/io.stat"
    '
}

for check in cpu smb wireguard containers cockpit zram io routing; do
    index=$((passed+failures+1))
    printf '\nSALAMI_SERVER_START %d %s\n' "$index" "$check"
    # Bash suppresses errexit throughout functions called in an 'if'.
    # A standalone subshell keeps errexit active for all individual assertions.
    set +e
    (set -e; "$check")
    status=$?
    set -e
    if [[ $status == 0 ]]; then
        echo "SALAMI_SERVER_PASS $index $check"
        passed=$((passed+1))
    else
        echo "SALAMI_SERVER_FAIL $index $check"
        failures=$((failures+1))
    fi
done
[[ $passed == 8 ]]
# Older archived images predate the NFS package. Only exercise a disposable
# QEMU snapshot with loopback networking and an empty exports table.
if [[ -x /usr/sbin/rpc.nfsd ]]; then
    check=nfs
    for unit in nfs-server.service rpcbind.service rpcbind.socket; do
        state=$(systemctl is-enabled "$unit" || true)
        echo "$unit: $state"
        [[ $state == disabled ]]
        [[ $(systemctl is-active "$unit" || true) == inactive ]]
    done
    install -d -m 0755 /srv/nfs/share /etc/exports.d
    echo salami-nfs > /srv/nfs/share/probe
    chmod 0644 /srv/nfs/share/probe
    echo '/srv/nfs/share 127.0.0.1(ro,sync,root_squash,no_subtree_check)' > /etc/exports.d/salami-test.exports
    systemctl start nfs-server.service
    exportfs -v
    mkdir nfs-client
    mount -t nfs -o vers=4,ro,retry=0 127.0.0.1:/srv/nfs/share nfs-client
    cmp /srv/nfs/share/probe nfs-client/probe
    umount nfs-client
    systemctl stop nfs-server.service
    echo SALAMI_NFS_V4_PASS
fi
echo SALAMI_SERVER_ALL_PASS
