#!/usr/bin/env bash
# Idempotently allow Incus bridge traffic through Docker's DOCKER-USER iptables chain.
# Installed to /usr/local/sbin/salami-incus-docker-coexist.sh.
set -euo pipefail

BRIDGE="${INCUS_BRIDGE:-incusbr0}"
WAIT_SECONDS="${COEXIST_WAIT_SECONDS:-30}"
IPTABLES="${IPTABLES_BIN:-iptables}"

deadline=$((SECONDS + WAIT_SECONDS))
bridge_ready=0
chain_ready=0

while (( SECONDS <= deadline )); do
    if [[ -d "/sys/class/net/$BRIDGE" ]]; then
        bridge_ready=1
    fi
    if "$IPTABLES" -n -L DOCKER-USER >/dev/null 2>&1; then
        chain_ready=1
    fi
    if (( bridge_ready && chain_ready )); then
        break
    fi
    sleep 1
done

if (( ! bridge_ready )); then
    echo "Timed out after ${WAIT_SECONDS}s waiting for network interface '$BRIDGE'." >&2
    exit 1
fi
if (( ! chain_ready )); then
    echo "Timed out after ${WAIT_SECONDS}s waiting for iptables chain 'DOCKER-USER'." >&2
    exit 1
fi

ensure_rule() {
    local -a rule=("$@")
    if ! "$IPTABLES" -C DOCKER-USER "${rule[@]}" 2>/dev/null; then
        "$IPTABLES" -I DOCKER-USER 1 "${rule[@]}"
    fi
}

# Insert return rule first so outbound rule ends up at position 1.
ensure_rule -o "$BRIDGE" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
ensure_rule -i "$BRIDGE" -j ACCEPT

"$IPTABLES" -S DOCKER-USER
