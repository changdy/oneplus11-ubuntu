#!/bin/sh
set -eu

if [ "$#" -ne 1 ] || [ "$(id -u)" -ne 0 ]; then
    echo 'Usage (root in RAM trial): verify-docker-bridge.sh BUSYBOX' >&2
    exit 2
fi
busybox=$(realpath -e "$1")
test -x "$busybox"
test -s /run/salami-userdata-trial/boot-id
test "$(findmnt -n -o FSTYPE /)" = overlay

# Docker, its containerd, and the test peer share a disposable mount namespace.
# The bridge and firewall rules live in a separate network namespace.
exec unshare --mount --net --propagation private -- sh -eu -s -- "$busybox" <<'ISOLATED'
busybox=$1
ip link set lo up
trial=$(mktemp -d /run/salami-docker-bridge.XXXXXXXX)
socket=unix://$trial/docker.sock
namespace=salami-external-$$
host_if=slout$$
peer_if=slpeer$$
outside_ip=198.18.77.2
host_ip=198.18.77.1
published_port=32117
daemon_pid=
httpd_pid=
docker() { command docker -H "$socket" "$@"; }
cleanup() {
    if [ -n "$daemon_pid" ]; then
        timeout 5 docker -H "$socket" rm -f salami-bridge-proof >/dev/null 2>&1 || :
        kill "$daemon_pid" 2>/dev/null || :
        wait "$daemon_pid" 2>/dev/null || :
    fi
    if [ -n "$httpd_pid" ]; then
        kill "$httpd_pid" 2>/dev/null || :
        wait "$httpd_pid" 2>/dev/null || :
    fi
    ip link del "$host_if" 2>/dev/null || :
    ip netns del "$namespace" 2>/dev/null || :
    rm -rf -- "$trial"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

ip netns add "$namespace"
ip link add "$host_if" type veth peer name "$peer_if" netns "$namespace"
ip addr add "$host_ip/30" dev "$host_if"
ip link set "$host_if" up
ip -n "$namespace" addr add "$outside_ip/30" dev "$peer_if"
ip -n "$namespace" link set "$peer_if" up
ip -n "$namespace" link set lo up
# This namespace has only an on-link route, so a Docker subnet source cannot receive replies.
test -z "$(ip -n "$namespace" route show default)"
mkdir "$trial/outside"
printf '%s\n' 'salami-docker-bridge-egress' > "$trial/outside/index.html"
ip netns exec "$namespace" "$busybox" httpd -f -p "$outside_ip:8080" -h "$trial/outside" &
httpd_pid=$!

printf '%s\n' '{"features":{"containerd-snapshotter":false}}' > "$trial/daemon.json"
dockerd --config-file "$trial/daemon.json" --data-root "$trial/data" --exec-root "$trial/exec" \
    --pidfile "$trial/dockerd.pid" --host "$socket" --storage-driver=vfs \
    --bip=172.30.219.1/24 --userland-proxy=false > "$trial/dockerd.log" 2>&1 &
daemon_pid=$!
attempt=0
until docker info >/dev/null 2>&1; do
    if ! kill -0 "$daemon_pid" 2>/dev/null || [ "$attempt" -ge 45 ]; then
        cat "$trial/dockerd.log" >&2
        exit 1
    fi
    attempt=$((attempt + 1))
    sleep 1
done

mkdir -p "$trial/image/bin" "$trial/image/www"
install -m755 "$busybox" "$trial/image/bin/busybox"
printf '%s\n' 'salami-docker-bridge-ingress' > "$trial/image/www/index.html"
tar -c -C "$trial/image" . | docker import - salami-bridge-proof:local
actual=$(docker run --rm --network bridge salami-bridge-proof:local \
    /bin/busybox wget -q -T 8 -O - "http://$outside_ip:8080/")
test "$actual" = salami-docker-bridge-egress
iptables -w 5 -t nat -nvxL POSTROUTING |
    awk '$3 == "MASQUERADE" && $1 > 0 {print; hit=1} END {exit !hit}'
echo SALAMI_DOCKER_BRIDGE_EGRESS_OK

docker run -d --name salami-bridge-proof --network bridge -p "$host_ip:$published_port:8080" \
    salami-bridge-proof:local /bin/busybox httpd -f -p 8080 -h /www
iptables -w 5 -t nat -S DOCKER | grep -- "--dport $published_port.*-j DNAT"
attempt=0
until actual=$(ip netns exec "$namespace" "$busybox" wget -q -T 2 -O - "http://$host_ip:$published_port/"); do
    attempt=$((attempt + 1))
    test "$attempt" -lt 5
    sleep 1
done
test "$actual" = salami-docker-bridge-ingress
iptables -w 5 -t nat -nvxL DOCKER |
    awk '$3 == "DNAT" && $1 > 0 {print; hit=1} END {exit !hit}'
echo SALAMI_DOCKER_BRIDGE_INGRESS_OK
ISOLATED
