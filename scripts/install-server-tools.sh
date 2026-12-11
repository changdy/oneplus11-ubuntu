#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID != 0 || $# -gt 1 || ( $# == 1 && $1 != --with-docker ) ]]; then
    echo "Usage: sudo bash $0 [--with-docker]" >&2
    exit 2
fi

project=$(cd -- "$(dirname -- "$0")/.." && pwd)
mapfile -t packages < <(awk '!/^#/ && NF {print $1}' "$project/config/server-packages.txt")
[[ ${#packages[@]} -gt 0 ]]

if [[ $# == 1 ]]; then
    packages+=(docker.io)
    docker_config=/etc/docker/daemon.json
    bridge_config=$project/config/docker-daemon-no-bridge.json
    if [[ -e $docker_config || -L $docker_config ]]; then
        if ! cmp -s "$bridge_config" "$docker_config"; then
            echo "Review the existing $docker_config before using --with-docker." >&2
            exit 1
        fi
    elif dpkg-query -W -f='${db:Status-Status}' docker.io 2>/dev/null | grep -qx installed; then
        echo 'Docker Engine is already installed. Review its current network configuration first.' >&2
        exit 1
    else
        prepare_docker_config=1
    fi
fi

export LC_ALL=C
apt=(apt-get -o Acquire::Retries=1 -o Acquire::http::Timeout=12
    -o Acquire::https::Timeout=12 -o DPkg::Lock::Timeout=30 -o Dpkg::Use-Pty=0)
install_args=(--no-install-recommends --no-upgrade --no-remove install "${packages[@]}")
plan=$("${apt[@]}" -s "${install_args[@]}")
printf '%s\n' "$plan"
if grep -qE '^Inst [^ ]+ \[' <<< "$plan"; then
    echo 'The APT plan upgrades installed packages. Review it before an online installation.' >&2
    exit 1
fi

if [[ ${prepare_docker_config:-0} == 1 ]]; then
    install -d -m 755 /etc/docker
    # Reserve the pathname without overwriting a configuration created in parallel.
    (set -o noclobber; umask 022; cat "$bridge_config" > "$docker_config")
fi
DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l "${apt[@]}" -y "${install_args[@]}"
dpkg-query -W -f '${db:Status-Status}\t${Package}\t${Version}\n' "${packages[@]}" |
    awk -F '\t' '$1 != "installed" { exit 1 } { print $2 "\t" $3 }'
