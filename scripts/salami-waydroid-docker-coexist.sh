#!/usr/bin/env bash
# Idempotently allow Waydroid bridge traffic (waydroid0) through Docker's DOCKER-USER chain.
# Installed to /usr/local/sbin/salami-waydroid-docker-coexist.sh.
# Never flushes tables or modifies incusbr0 / Docker / salami_net_guard rules.
set -euo pipefail

BRIDGE="${WAYDROID_BRIDGE:-waydroid0}"
WAIT_SECONDS="${COEXIST_WAIT_SECONDS:-30}"
IPTABLES="${IPTABLES_BIN:-iptables}"
ONCE=0

if [[ ${1:-} == "--once" ]]; then
    ONCE=1
fi

wait_for_ready() {
    local deadline=$((SECONDS + WAIT_SECONDS))
    local bridge_ready=0
    local chain_ready=0

    while (( SECONDS <= deadline )); do
        if [[ -d "/sys/class/net/$BRIDGE" ]]; then
            bridge_ready=1
        fi
        if "$IPTABLES" -n -L DOCKER-USER >/dev/null 2>&1; then
            chain_ready=1
        fi
        if (( bridge_ready && chain_ready )); then
            return 0
        fi
        if (( ONCE )); then
            break
        fi
        sleep 1
    done

    if (( ! bridge_ready )); then
        echo "Waydroid interface '$BRIDGE' not present (skipping rule check if --once)." >&2
        return 1
    fi
    if (( ! chain_ready )); then
        echo "iptables chain 'DOCKER-USER' not present (Docker may not be running)." >&2
        return 2
    fi
    return 1
}

if ! wait_for_ready; then
    rc=$?
    if (( ONCE && rc == 2 )); then
        # No Docker FORWARD DROP policy active without DOCKER-USER.
        exit 0
    fi
    exit "$rc"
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
