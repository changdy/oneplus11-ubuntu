#!/usr/bin/env bash
# Exercise the kernel NAT path without touching Docker, the host interfaces or
# forwarding settings. All network and filesystem changes die with this process.
set -euo pipefail
[[ $EUID == 0 ]]
if [[ $# == 0 ]]; then
    exec unshare --net --mount --propagation private --pid --fork --kill-child --mount-proc \
        bash "$0" "$(readlink /proc/self/ns/net)" "$(readlink /proc/self/ns/mnt)"
fi
[[ $# == 2 && $$ == 1 && $(readlink /proc/self/ns/net) != "$1" && $(readlink /proc/self/ns/mnt) != "$2" ]]
[[ $(ip -o link show | awk -F ': ' '{print $2}') == lo ]]
mount -t tmpfs -o size=4m,nosuid,nodev,noexec tmpfs /run
cd /run
export HOME=/run TMPDIR=/run
ip link set lo up
for ns in inside outside; do
    ip netns add "$ns"
    ip -n "$ns" link set lo up
    ip link add "$ns" type veth peer name eth0 netns "$ns"
    ip link set "$ns" up
    ip -n "$ns" link set eth0 up
    case "$ns" in
        inside) net=1 ;;
        outside) net=2 ;;
    esac
    ip addr add "198.18.$net.1/30" dev "$ns"
    ip -6 addr add "fd42:$net::1/64" dev "$ns" nodad
    ip -n "$ns" addr add "198.18.$net.2/30" dev eth0
    ip -n "$ns" -6 addr add "fd42:$net::2/64" dev eth0 nodad
    # Only inside has a default route. Send the return traffic via NAT.
    if [[ $ns == inside ]]; then
        ip -n inside route add default via 198.18.1.1
        ip -n inside -6 route add default via fd42:1::1
    fi
    mkdir "$ns"
    echo "$ns" > "$ns/index.html"
    for addr in "198.18.$net.2" "fd42:$net::2"; do
        ip netns exec "$ns" python3 -IB -m http.server 8080 --bind "$addr" --directory "$ns" >/dev/null 2>&1 &
    done
done
echo 1 > /proc/sys/net/ipv4/ip_forward
echo 1 > /proc/sys/net/ipv6/conf/all/forwarding
for family in 4 6; do
    if [[ $family == 4 ]]; then
        tool=iptables-nft internal=198.18.1.2 external=198.18.2.2 gateway=198.18.2.1
    else
        tool=ip6tables-nft internal='[fd42:1::2]' external='[fd42:2::2]' gateway='[fd42:2::1]'
    fi
    "$tool" -t nat -A POSTROUTING -o outside -j MASQUERADE
    "$tool" -t nat -A PREROUTING -i outside -p tcp --dport 18080 -j DNAT --to-destination "$internal:8080"
    fetch() {
        ip netns exec "$1" curl -q --noproxy '*' --max-time 3 --retry 3 --retry-connrefused \
            --retry-delay 1 -gfsS "http://$2/" | grep -Fx "$3"
    }
    fetch inside "$external:8080" outside
    fetch outside "$gateway:18080" inside
    "$tool" -t nat -nvxL POSTROUTING | awk '$1>0 && $3=="MASQUERADE" {hit=1} END {exit !hit}'
    "$tool" -t nat -nvxL PREROUTING | awk '$1>0 && $3=="DNAT" {hit=1} END {exit !hit}'
    echo "NETNS_PASS IPv$family MASQUERADE DNAT"
done
