#!/usr/bin/env bash
# Test the HTTP worker and bridge only. No host socket, PAM login or TLS termination.
set -euo pipefail
[[ $EUID == 0 && $(uname -m) == aarch64 && $(cat /proc/1/comm) == systemd ]]
[[ $# == 1 && $1 =~ ^[a-f0-9]{64}$ ]]

isolated_dashboard() {
    set -Eeuo pipefail
    trap 'echo "COCKPIT_PRIVATE_ERROR line=$LINENO status=$?"' ERR
    [[ $$ == 1 && $(readlink /proc/self/ns/net) != "$1" && $(readlink /proc/self/ns/mnt) != "$2" ]]
    [[ $(ip -o link show | awk -F ': ' '{print $2}') == lo ]]
    [[ ,$(findmnt -rn -o VFS-OPTIONS -T /), == *,ro,* ]]
    mount -t tmpfs -o size=64m,nosuid,nodev,mode=0755 tmpfs /run
    mount -t tmpfs -o size=16m,nosuid,nodev,mode=1777 tmpfs /tmp
    cd /run
    cat > program.tar.gz
    printf '%s  program.tar.gz\n' "$3" | sha256sum --strict --quiet -c -
    tar -mxzf program.tar.gz --no-same-owner
    mount -t overlay overlay -o ro,nosuid,nodev,lowerdir=/run/usr/share:/usr/share /usr/share
    ip link set lo up
    runuser -u salami -- env HOME=/tmp PYTHONPATH=/run/usr/lib/python3/dist-packages \
        PYTHONDONTWRITEBYTECODE=1 /run/usr/bin/cockpit-bridge --version | grep -i version
    runuser -u salami -- env HOME=/tmp /run/usr/lib/cockpit/cockpit-ws --no-tls \
        --address=127.0.0.1 --port=9090 >worker.log 2>&1 &
    local worker=$!
    curl -q --noproxy '*' --max-time 5 --retry 8 --retry-connrefused --retry-delay 1 \
        -fsS http://127.0.0.1:9090/ping | grep -iq service
    ss -Hlnt 'sport = :9090' | awk '$4=="127.0.0.1:9090" {ok=1} END {exit !(NR==1 && ok)}'
    for path in / /cockpit/static/login.js /cockpit/static/login.css; do
        curl -q --noproxy '*' --max-time 10 -fsS "http://127.0.0.1:9090$path" -o page
        test -s page
        if [[ $path == / ]]; then grep -iq cockpit page; fi
    done
    kill -TERM "$worker"
    wait "$worker" || :
    echo 'COCKPIT_PRIVATE_PASS bridge HTTP ping login HTML JS CSS loopback'
}

program="$(declare -f isolated_dashboard)"$'\nisolated_dashboard "$@"'
exec systemd-run --quiet --wait --pipe --collect --expand-environment=no \
    -p ProtectSystem=strict -p RuntimeMaxSec=80 -p MemoryMax=384M \
    unshare --mount --propagation private --net --ipc --uts --pid --fork --kill-child --mount-proc \
    env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 bash -c "$program" cockpit-test \
    "$(readlink /proc/self/ns/net)" "$(readlink /proc/self/ns/mnt)" "$1"
