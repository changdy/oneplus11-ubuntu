#!/bin/sh
# Run as PID 1 inside the disposable ARM64 QEMU guest.
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
test "$$" -eq 1
bb=$(command -v busybox)

finish() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        printf 'SALAMI_DOCKER_NAT_FAIL status=%s\n' "$status"
        test ! -r /run/docker.log || tail -80 /run/docker.log
        dmesg | tail -45
    fi
    sync
    "$bb" poweroff -f
}
trap finish EXIT
set -x
# The installed PHB110 boot already moved its /run (including paired modules).
if ! grep -q ' /run tmpfs ' /proc/mounts; then
    mount -t tmpfs -o mode=0755 tmpfs /run
fi
mount -t cgroup2 cgroup2 /sys/fs/cgroup
mount -t securityfs securityfs /sys/kernel/security
ip link set lo up

uname -r
dpkg-query -W docker.io containerd iptables nftables
iptables --version | grep -F '(nf_tables)'
ip6tables --version | grep -F '(nf_tables)'
nft --version

/usr/local/sbin/salami-netfilter-transactions

modprobe nf_conntrack_netlink
ip netns add upstream
ip link add upstream-host type veth peer name upstream-peer netns upstream
ip address add 198.18.0.1/30 dev upstream-host
ip link set upstream-host up
ip -n upstream address add 198.18.0.2/30 dev upstream-peer
ip -n upstream link set upstream-peer up
ip -n upstream link set lo up
test -z "$(ip -n upstream route show default)"
mkdir -p /run/upstream-www
echo upstream-ok > /run/upstream-www/index.html
ip netns exec upstream "$bb" httpd -f -p 198.18.0.2:18081 -h /run/upstream-www &

ip netns exec upstream nft -f - <<'NFT'
add table ip source_check
add chain ip source_check input { type filter hook input priority filter; policy accept; }
add rule ip source_check input ip saddr 198.18.0.1 tcp dport 18081 counter
NFT

# In the PHB110 fixture /run/systemd/system contains initramfs drop-ins,
# but PID 1 is this shell. There is no system manager to create scopes.
if [ -n "${SALAMI_DOCKER_WRAPPER:-}" ]; then
    "$SALAMI_DOCKER_WRAPPER" --userland-proxy=false > /run/docker.log 2>&1 &
else
    echo '{"exec-opts":["native.cgroupdriver=cgroupfs"]}' > /run/docker.json
    dockerd --config-file /run/docker.json --userland-proxy=false > /run/docker.log 2>&1 &
fi
dockerd_pid=$!
for attempt in $(seq 1 60); do
    docker info >/dev/null 2>&1 && break
    kill -0 "$dockerd_pid"
    sleep 1
done
docker version
docker network inspect bridge -f '{{.Driver}} {{(index .IPAM.Config 0).Subnet}}' | grep '^bridge '

mkdir -p /run/container-root/bin /run/container-root/www
cp "$bb" /run/container-root/bin/busybox
echo container-ok > /run/container-root/www/index.html
tar -C /run/container-root -cf - . | docker import - salami-nat-test:local
docker run --rm --network bridge --pull never salami-nat-test:local \
    /bin/busybox wget -T 5 -qO- http://198.18.0.2:18081/ | grep -Fx upstream-ok
ip netns exec upstream nft list chain ip source_check input | grep -E 'counter packets [1-9][0-9]* '
iptables-nft -t nat -nvxL POSTROUTING | awk '$3 == "MASQUERADE" && $1 > 0 {print; found=1} END {exit !found}'
echo SALAMI_DOCKER_BRIDGE_MASQUERADE_PASS

docker run -d --network bridge --pull never --name nat-web -p 198.18.0.1:18080:8080 \
    salami-nat-test:local /bin/busybox httpd -f -p 8080 -h /www
for attempt in $(seq 1 10); do
    if ip netns exec upstream "$bb" wget -T 2 -qO- http://198.18.0.1:18080/ > /run/inbound-body; then
        break
    fi
    sleep 1
done
grep -Fx container-ok /run/inbound-body
iptables-nft -t nat -nvxL DOCKER | awk '$3 == "DNAT" && $1 > 0 {print; found=1} END {exit !found}'
echo SALAMI_DOCKER_BRIDGE_DNAT_PASS
docker rm -f nat-web

docker network create nat-dns
docker run -d --network nat-dns --pull never --name nat-web \
    salami-nat-test:local /bin/busybox httpd -f -p 8080 -h /www
docker run --rm --network nat-dns --pull never salami-nat-test:local \
    /bin/busybox wget -T 5 -qO- http://nat-web:8080/ | grep -Fx container-ok
docker rm -f nat-web
docker network rm nat-dns
echo SALAMI_DOCKER_NAT_PASS
