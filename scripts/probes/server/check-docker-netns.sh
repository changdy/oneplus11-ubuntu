#!/usr/bin/env bash
# One-shot ARM64 Docker test. Feed the verified static BusyBox on stdin.
# Use a separate daemon in private namespaces. Never use the owner's socket.
set -euo pipefail
[[ $EUID == 0 && $(uname -m) == aarch64 && $(cat /proc/1/comm) == systemd ]]
if ! declare -F dual_stack_transfer >/dev/null; then
    # shellcheck source=/dev/null
    source "$(dirname "$0")/container-network.sh"
fi

private_docker() {
    set -Eeuo pipefail
    trap 'echo "DOCKER_PRIVATE_ERROR line=$LINENO status=$? step=$step"' ERR
    local step=namespaces
    umask 077
    [[ $$ == 1 && $(readlink /proc/self/ns/net) != "$1" && $(readlink /proc/self/ns/mnt) != "$2" ]]
    [[ $(ip -o link show | awk -F ': ' '{print $2}') == lo ]]
    step='readonly'
    [[ ,$(findmnt -rn -o VFS-OPTIONS -T /), == *,ro,* ]]
    step=cgroup
    local group parent daemon
    group=$(cut -d: -f3 /proc/self/cgroup)
    [[ $group == /system.slice/run-*.service/runner ]]
    parent=${group%/runner}/containers
    step=tmpfs
    mount -t tmpfs -o size=384m,nosuid,nodev,mode=0755 tmpfs /run
    mount -t tmpfs -o size=32m,nosuid,nodev,mode=1777 tmpfs /tmp
    [[ $(stat -fc %T /run) == tmpfs && $(stat -fc %T /tmp) == tmpfs ]]
    step=sockets
    [[ ! -e /run/docker.sock && ! -e /run/containerd ]]
    step=busybox
    cd /run
    mkdir -m700 work
    cd work
    export HOME=$PWD DOCKER_CONFIG=$PWD/client DOCKER_HOST=unix:///run/test-docker.sock
    export DOCKER_CLI_HINTS=false COMPOSE_ANSI=never
    mkdir ctx
    cat > ctx/busybox
    echo '52151e7f322f926b64049cdaa1410dc3ea6485525e0624b05813791c219ae933  ctx/busybox' |
        sha256sum --strict --quiet -c -
    chmod 0755 ctx/busybox
    printf 'FROM scratch\nCOPY busybox /bin/busybox\n' > ctx/Dockerfile
    printf '{}\n' > daemon.json
    ip link set lo up
    step=daemon
    dockerd -H "$DOCKER_HOST" --config-file="$PWD/daemon.json" \
        --pidfile=/run/test-docker.pid --data-root=/run/test-data --exec-root=/run/test-exec \
        --exec-opt native.cgroupdriver=cgroupfs --cgroup-parent="$parent" \
        >daemon.log 2>&1 &
    daemon=$!
    for _ in {1..60}; do
        if [[ -S /run/test-docker.sock ]] && docker info --format '{{.DockerRootDir}}' >root 2>/dev/null; then
            break
        fi
        kill -0 "$daemon" || { echo 'Private Docker daemon failed to start'; return 1; }
        sleep 1
    done
    [[ $(cat root) == /run/test-data && $(cat /run/test-docker.pid) == "$daemon" ]]
    echo 'DOCKER_PRIVATE_READY'
    step=build
    docker buildx build --network=none --load -t salami-check:local ctx >build.log 2>&1
    echo 'DOCKER_PRIVATE_BUILT'
    step=network
    dual_stack_transfer "$PWD/ctx/busybox"
    step=shutdown
    kill -TERM "$daemon"
    wait "$daemon"
    echo 'DOCKER_PRIVATE_PASS Buildx Compose DNS IPv4 IPv6 MASQUERADE DNAT'
}

# Only the temporary service receives a delegated cgroup, with the daemon in
# a leaf so its container cgroups can be siblings under the same service.
program="$(declare -f dual_stack_transfer private_docker)"$'\nprivate_docker "$@"'
exec systemd-run --quiet --wait --pipe --collect --expand-environment=no -p Delegate=yes -p DelegateSubgroup=runner \
    -p ProtectSystem=strict -p RuntimeMaxSec=210 -p TimeoutStopSec=10 -p MemoryMax=768M \
    unshare --mount --propagation private --net --ipc --uts --pid --fork --kill-child --mount-proc \
    env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C bash -c "$program" docker-test \
    "$(readlink /proc/self/ns/net)" "$(readlink /proc/self/ns/mnt)"
