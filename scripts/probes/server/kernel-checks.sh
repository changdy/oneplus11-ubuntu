#!/usr/bin/env bash
# Common tests for disposable QEMU roots and the verified read-only RAM trial.
cpu() {
    systemd-run --quiet --wait --pipe -p CPUQuota=25% bash -ec '
        group=/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)
        read -r quota period < "$group/cpu.max"
        test "$((quota * 4))" = "$period"
        echo "cpu.max $quota $period"
        end=$((SECONDS + 3))
        while (( SECONDS < end )); do :; done
        awk "/^nr_throttled / {print; ok=\$2>0} END {exit !ok}" "$group/cpu.stat"
    '
}

smb() {
    local directory=${1:-/srv/salami}
    [[ $(testparm -s --section-name=salami --parameter-name=path 2>/dev/null) == "$directory" ]]
    if systemctl is-active --quiet smbd.service; then return 1; fi
    if systemctl is-enabled --quiet smbd.service; then return 1; fi
    testparm -s --parameter-name=interfaces 2>/dev/null | grep -Fx lo
    local pw
    pw=$(openssl rand -hex 24)
    printf '%s\n%s\n' "$pw" "$pw" | smbpasswd -s -a salami
    printf 'username=salami\npassword=%s\n' "$pw" > smb.cred
    unset pw
    systemctl start smbd
    mkdir share
    mount -t cifs //127.0.0.1/salami share -o "credentials=$PWD/smb.cred,vers=3.1.1,iocharset=utf8,nosuid,nodev,noexec"
    head -c 65536 /dev/urandom > sample
    cp sample share/照片.bin
    umount share
    cmp sample "$directory"/照片.bin
    mv "$directory"/照片.bin "$directory"/return.bin
    mount -t cifs //127.0.0.1/salami share -o "credentials=$PWD/smb.cred,vers=3.1.1,ro,iocharset=utf8"
    cmp sample share/return.bin
    umount share
    rm smb.cred
    systemctl stop smbd
    echo 'SMB 3.1.1 authenticated write and remount read OK'
}

wireguard() {
    # Create both tunnel endpoints in the same network namespace, so their
    # UDP sockets keep using loopback after moving one endpoint to the peer.
    ip netns add wgpeer
    wg genkey > host.key
    wg genkey > peer.key
    ip link add wg-a type wireguard
    ip link add wg-b type wireguard
    wg set wg-a listen-port 51821 private-key host.key peer "$(wg pubkey < peer.key)" \
        allowed-ips 192.0.2.2/32 endpoint 127.0.0.1:51822
    wg set wg-b listen-port 51822 private-key peer.key peer "$(wg pubkey < host.key)" \
        allowed-ips 192.0.2.1/32 endpoint 127.0.0.1:51821
    rm host.key peer.key
    ip link set wg-b netns wgpeer
    ip -n wgpeer link set lo up
    ip -n wgpeer addr add 192.0.2.2/30 dev wg-b
    ip -n wgpeer link set wg-b up
    ip addr add 192.0.2.1/30 dev wg-a
    ip link set wg-a up
    ping -c 2 -w 8 192.0.2.2
    ip netns exec wgpeer ping -c 2 -w 8 192.0.2.1
    wg show wg-a latest-handshakes | awk '$2>0 {ok=1} END {exit !ok}'
    wg show wg-a transfer | awk '$2>0 && $3>0 {ok=1} END {exit !ok}'
    ip link del wg-a
    ip netns del wgpeer
}

cockpit() {
    systemctl is-active cockpit.socket
    ss -Hlnt 'sport = :9090' | awk '{print; n++; if ($4=="127.0.0.1:9090") ok=1} END {exit !(n==1 && ok)}'
    curl --noproxy '*' --max-time 30 -kfsS https://127.0.0.1:9090/ping | grep -i service
    curl --noproxy '*' --max-time 30 -kfsS https://127.0.0.1:9090/ > dashboard.html
    grep -qi cockpit dashboard.html
    test -f /usr/share/cockpit/systemd/manifest.json
    test -f /usr/share/cockpit/metrics/manifest.json
    cockpit-bridge --version | sed -n '1,3p'
    # Check the installed dashboard's actual samplers as a regular user.
    (cd / && runuser -u salami -- python3 -) <<'PY'
from collections import defaultdict
from cockpit.samples import CPUSampler, MemorySampler, DiskSampler, NetworkSampler

data = defaultdict(dict)
for sampler in CPUSampler, MemorySampler, DiskSampler, NetworkSampler:
    sampler().sample(data)
for key in ("cpu.basic.user", "memory.used", "disk.all.read"):
    assert data[key] > 0, key
    print(key, data[key])
assert data["network.interface.rx"]["lo"] > 0
print("network.interface.rx", data["network.interface.rx"]["lo"])
PY
}

routing() {
    ip netns add router
    ip netns add peer
    ip -n router link add rt-out type veth peer name rt-in netns peer
    ip -n router link set lo up
    ip -n peer link set lo up
    ip -n router link set rt-out up
    ip -n peer link set rt-in up
    ip -n router addr add 198.19.0.1/30 dev rt-out
    ip -n peer addr add 198.19.0.2/30 dev rt-in
    ip -n peer addr add 203.0.113.1/32 dev lo
    ip -n router -6 addr add fd42:30::1/64 dev rt-out nodad
    ip -n peer -6 addr add fd42:30::2/64 dev rt-in nodad
    ip -n peer -6 addr add fd42:31::1/128 dev lo nodad
    local family target via source
    for family in -4 -6; do
        if [[ $family == -4 ]]; then
            target=203.0.113.1 via=198.19.0.2 source=198.19.0.1
        else
            target=fd42:31::1 via=fd42:30::2 source=fd42:30::1
        fi
        ip -n router "$family" route add table 101 default via "$via" dev rt-out
        if ip -n router "$family" route get "$target" from "$source" 2>/dev/null; then return 1; fi
        ip -n router "$family" rule add pref 100 from "$source" lookup 101
        ip -n router "$family" route get "$target" from "$source" | grep -F 'table 101'
        ip netns exec router ping "$family" -I "$source" -w 6 -c 2 "$target"
        ip -n router "$family" rule del pref 100
        if ip -n router "$family" route get "$target" from "$source" 2>/dev/null; then return 1; fi
    done
    ip netns del router
    ip netns del peer
}
