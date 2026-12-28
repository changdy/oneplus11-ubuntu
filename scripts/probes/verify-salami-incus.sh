#!/usr/bin/env bash
# Non-destructive verification probe for Incus on OnePlus 11 (PHB110).
# Verifies services, D-Bus hygiene, held packages, subuid/subgid, DOCKER-USER rules,
# salami_net_guard 8443 drop rules, AppArmor confinement, unprivileged container lifecycle
# (uid_map, systemd state, outbound DNS/HTTPS, cgroup v2 limits, proxy device, cleanup),
# Docker/Immich health, and Web UI / API reachability.
set -euo pipefail

CLIENT_CERT=""
CLIENT_KEY=""
ENDPOINT="https://127.0.0.1:8443"
IMAGE_REF="images:ubuntu/26.04"
PROXY_PORT="18480"
SKIP_CONTAINER=0
SALAMI_USER="${SALAMI_USER:-salami}"
BRIDGE="${INCUS_BRIDGE:-incusbr0}"
IMMICH_PING_URL="${IMMICH_PING_URL:-http://127.0.0.1:2283/api/server/ping}"
HTTPS_TEST_URL="${HTTPS_TEST_URL:-https://ports.ubuntu.com}"

usage() {
    cat <<'EOF'
Usage: verify-salami-incus.sh [options]

Options:
  --client-cert PATH   Client certificate PEM for authenticated /1.0 API check
  --client-key PATH    Client private key PEM matching --client-cert
  --endpoint URL       Incus HTTPS endpoint (default: https://127.0.0.1:8443)
  --image REF          Container image ref for temp lifecycle test (default: images:ubuntu/26.04)
  --proxy-port PORT    Temporary host loopback port for proxy device test (default: 18480)
  --skip-container     Skip launching the temporary unprivileged test container
  -h, --help           Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --client-cert) CLIENT_CERT="${2:?missing value for --client-cert}"; shift 2 ;;
        --client-key)  CLIENT_KEY="${2:?missing value for --client-key}"; shift 2 ;;
        --endpoint)    ENDPOINT="${2:?missing value for --endpoint}"; shift 2 ;;
        --image)       IMAGE_REF="${2:?missing value for --image}"; shift 2 ;;
        --proxy-port)  PROXY_PORT="${2:?missing value for --proxy-port}"; shift 2 ;;
        --skip-container) SKIP_CONTAINER=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(cd -- "$script_dir/../.." && pwd)
held_file="$repo_root/config/salami-held-packages.txt"

pass_count=0
fail_count=0
skip_count=0

pass() { printf '[PASS] %s\n' "$*"; pass_count=$((pass_count + 1)); }
fail() { printf '[FAIL] %s\n' "$*" >&2; fail_count=$((fail_count + 1)); }
skip() { printf '[SKIP] %s\n' "$*"; skip_count=$((skip_count + 1)); }

run_priv() {
    if [[ $EUID == 0 ]]; then
        "$@"
    else
        sudo -n "$@"
    fi
}

tmp_ct="incus-verify-tmp-$$"
created_ct=0
cleanup() {
    if (( created_ct )); then
        incus delete -f "$tmp_ct" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

# 1. Systemd units
lxcfs_unit="lxcfs.service"
if systemctl list-unit-files incus-lxcfs.service >/dev/null 2>&1; then
    lxcfs_unit="incus-lxcfs.service"
fi
for unit in incus.service incus.socket "$lxcfs_unit" salami-incus-docker-coexist.service salami-net-guard.service; do
    if systemctl is-active --quiet "$unit"; then
        pass "unit active: $unit"
    else
        fail "unit not active: $unit ($(systemctl is-active "$unit" 2>/dev/null || echo missing))"
    fi
done

# 2. D-Bus hygiene
if pgrep -x dbus-daemon >/dev/null 2>&1; then
    pass "dbus-daemon process running"
else
    fail "dbus-daemon process not running"
fi
if dpkg-query -W -f='${db:Status-Abbrev}\n' dbus-broker 2>/dev/null | grep -q '^ii'; then
    fail "dbus-broker is installed"
else
    pass "dbus-broker absent"
fi

# 3. Held packages
if [[ -f $held_file ]]; then
    held_list=$(apt-mark showhold 2>/dev/null || true)
    missing_holds=()
    while IFS= read -r line; do
        line=${line%%#*}
        line=$(printf '%s' "$line" | tr -d '[:space:]')
        [[ -z $line ]] && continue
        if ! printf '%s\n' "$held_list" | grep -Fxq "$line"; then
            missing_holds+=("$line")
        fi
    done < "$held_file"
    if (( ${#missing_holds[@]} == 0 )); then
        pass "all held packages from config/salami-held-packages.txt remain held"
    else
        fail "packages no longer held: ${missing_holds[*]}"
    fi
else
    skip "config/salami-held-packages.txt not found at $held_file"
fi

# 4. incus-admin membership & subordinate IDs
if id -nG "$SALAMI_USER" 2>/dev/null | tr ' ' '\n' | grep -Fxq incus-admin; then
    pass "user '$SALAMI_USER' is in incus-admin group"
else
    fail "user '$SALAMI_USER' is not in incus-admin group"
fi

for subfile in /etc/subuid /etc/subgid; do
    if grep -Fxq 'root:1000000:1000000000' "$subfile" 2>/dev/null; then
        pass "$subfile contains root:1000000:1000000000"
    else
        fail "$subfile missing root:1000000:1000000000"
    fi
done

# 5. DOCKER-USER coexistence rules
if rules=$(run_priv iptables -S DOCKER-USER 2>/dev/null); then
    if printf '%s\n' "$rules" | grep -Fq -- "-i $BRIDGE -j ACCEPT" \
        && printf '%s\n' "$rules" | grep -Eq -- "-o $BRIDGE .*--ctstate RELATED,ESTABLISHED -j ACCEPT"; then
        pass "DOCKER-USER allows $BRIDGE forwarding"
    else
        fail "DOCKER-USER missing $BRIDGE ACCEPT rules"
    fi
else
    skip "could not read iptables DOCKER-USER (need root or passwordless sudo)"
fi

# 6. salami_net_guard cellular 8443 drop rule
if guard=$(run_priv nft list table inet salami_net_guard 2>/dev/null); then
    if printf '%s\n' "$guard" | grep -Eq 'iifname .*("wwan\*"|"rmnet\*").*tcp dport .*8443.*drop' \
        && printf '%s\n' "$guard" | grep -Eq 'iifname .*("wwan\*"|"rmnet\*").*udp dport .*8443.*drop'; then
        pass "salami_net_guard drops TCP/UDP 8443 on cellular interfaces"
    else
        fail "salami_net_guard missing TCP/UDP 8443 drop rule on cellular interfaces"
    fi
else
    skip "could not read nft table inet salami_net_guard (need root or passwordless sudo)"
fi

# 7. AppArmor status
if command -v aa-status >/dev/null 2>&1; then
    if run_priv aa-status --enabled >/dev/null 2>&1; then
        pass "AppArmor enabled"
    else
        fail "AppArmor not enabled"
    fi
else
    skip "aa-status not installed"
fi

# 8. Unprivileged test container lifecycle
if (( SKIP_CONTAINER )); then
    skip "temporary container lifecycle check (--skip-container)"
elif ! command -v incus >/dev/null 2>&1; then
    fail "incus CLI not installed"
else
    if incus launch "$IMAGE_REF" "$tmp_ct" </dev/null >/dev/null; then
        created_ct=1
        pass "launched unprivileged test container $tmp_ct ($IMAGE_REF)"

        # Wait up to 45s for container systemd to reach running/degraded and acquire IPv4.
        ct_state=""
        for _ in $(seq 1 45); do
            ct_state=$(incus exec "$tmp_ct" -- systemctl is-system-running </dev/null 2>/dev/null || true)
            if [[ $ct_state == running || $ct_state == degraded ]]; then
                break
            fi
            sleep 1
        done
        if [[ $ct_state == running ]]; then
            pass "container systemd state: running"
        else
            fail "container systemd state: ${ct_state:-unknown}"
        fi

        # Verify unprivileged uid_map.
        uid_map=$(incus exec "$tmp_ct" -- cat /proc/self/uid_map </dev/null 2>/dev/null || true)
        if printf '%s\n' "$uid_map" | awk '$1 == 0 && $2 >= 100000 { found=1 } END { exit !found }'; then
            pass "unprivileged uid_map verified ($(printf '%s' "$uid_map" | tr -s ' '))"
        else
            fail "unexpected uid_map: $uid_map"
        fi

        # Verify AppArmor confinement for container.
        if aa_out=$(run_priv aa-status 2>/dev/null); then
            if printf '%s\n' "$aa_out" | grep -q "incus-${tmp_ct}_"; then
                pass "AppArmor profile active for $tmp_ct"
            else
                fail "AppArmor profile not found for $tmp_ct"
            fi
        else
            skip "cannot query aa-status for $tmp_ct profile"
        fi

        # Verify outbound DNS + HTTPS.
        https_ok=0
        if incus exec "$tmp_ct" -- bash -c "command -v curl >/dev/null && curl -fsSIL --max-time 15 '$HTTPS_TEST_URL' >/dev/null" </dev/null 2>/dev/null; then
            https_ok=1
        elif incus exec "$tmp_ct" -- python3 -c "import urllib.request; urllib.request.urlopen('$HTTPS_TEST_URL', timeout=15).close()" </dev/null 2>/dev/null; then
            https_ok=1
        fi
        if (( https_ok )); then
            pass "container outbound DNS + HTTPS OK ($HTTPS_TEST_URL)"
        else
            fail "container outbound DNS + HTTPS failed ($HTTPS_TEST_URL)"
        fi

        # Verify cgroup v2 limits.cpu (cpuset pinning), limits.cpu.allowance (CFS quota), and limits.memory enforcement.
        incus config set "$tmp_ct" limits.cpu=2 limits.cpu.allowance=25ms/100ms limits.memory=512MiB </dev/null >/dev/null
        sleep 1
        cpuset_eff=$(incus exec "$tmp_ct" -- cat /sys/fs/cgroup/cpuset.cpus.effective </dev/null 2>/dev/null || true)
        nproc_val=$(incus exec "$tmp_ct" -- nproc </dev/null 2>/dev/null || true)
        cpu_max=$(incus exec "$tmp_ct" -- cat /sys/fs/cgroup/cpu.max </dev/null 2>/dev/null || true)
        mem_max=$(incus exec "$tmp_ct" -- cat /sys/fs/cgroup/memory.max </dev/null 2>/dev/null || true)
        if [[ $nproc_val == "2" ]]; then
            pass "cgroup v2 cpuset enforced for limits.cpu=2 (cpuset.cpus.effective=${cpuset_eff:-unknown}, nproc=$nproc_val)"
        else
            fail "unexpected nproc for limits.cpu=2: ${nproc_val:-missing} (cpuset.cpus.effective=${cpuset_eff:-missing})"
        fi
        if [[ $cpu_max == "25000 100000" ]]; then
            pass "cgroup v2 cpu.max enforced for limits.cpu.allowance=25ms/100ms: $cpu_max"
        else
            fail "unexpected cgroup v2 cpu.max: ${cpu_max:-missing}"
        fi
        if [[ $mem_max == "536870912" ]]; then
            pass "cgroup v2 memory.max enforced for limits.memory=512MiB: $mem_max"
        else
            fail "unexpected cgroup v2 memory.max: ${mem_max:-missing}"
        fi

        # Verify proxy device forwarding.
        incus exec "$tmp_ct" -- bash -c "nohup python3 -m http.server 18080 --bind 127.0.0.1 >/dev/null 2>&1 </dev/null & echo \$! >/tmp/verify-http.pid" </dev/null 2>/dev/null
        sleep 1
        incus config device add "$tmp_ct" verify-proxy proxy "listen=tcp:127.0.0.1:${PROXY_PORT}" "connect=tcp:127.0.0.1:18080" </dev/null >/dev/null
        if curl -fsS --max-time 5 "http://127.0.0.1:${PROXY_PORT}/" >/dev/null 2>&1; then
            pass "proxy device forwarded host 127.0.0.1:${PROXY_PORT} -> container 127.0.0.1:18080"
        else
            fail "proxy device forwarding failed on host 127.0.0.1:${PROXY_PORT}"
        fi
        incus config device remove "$tmp_ct" verify-proxy </dev/null >/dev/null 2>&1 || true

        # Clean up test container.
        incus delete -f "$tmp_ct" </dev/null >/dev/null
        created_ct=0
        if incus info "$tmp_ct" </dev/null >/dev/null 2>&1; then
            fail "failed to delete temporary container $tmp_ct"
        else
            pass "temporary container $tmp_ct deleted cleanly"
        fi
    else
        fail "failed to launch test container $tmp_ct ($IMAGE_REF)"
    fi
fi

# 9. Docker / Immich health
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    immich_ok=1
    for c in immich_server immich_postgres immich_redis immich_machine_learning; do
        status=$(docker inspect -f '{{.State.Health.Status}}' "$c" 2>/dev/null || echo missing)
        if [[ $status != healthy ]]; then
            fail "Docker container $c health: $status"
            immich_ok=0
        fi
    done
    if (( immich_ok )); then
        pass "all 4 Immich Docker containers healthy"
    fi
    if curl -fsS --max-time 5 "$IMMICH_PING_URL" >/dev/null 2>&1; then
        pass "Immich ping OK ($IMMICH_PING_URL)"
    else
        fail "Immich ping failed ($IMMICH_PING_URL)"
    fi
else
    skip "docker not accessible for Immich health check"
fi

# 10. Web UI / API reachability
ui_code=$(curl -k -s -o /dev/null -w '%{http_code}' --max-time 5 "${ENDPOINT}/ui/" || echo 000)
if [[ $ui_code == "200" ]]; then
    pass "Web UI reachable (${ENDPOINT}/ui/ HTTP 200)"
else
    fail "Web UI check returned HTTP $ui_code (${ENDPOINT}/ui/)"
fi

if [[ -n $CLIENT_CERT || -n $CLIENT_KEY ]]; then
    if [[ ! -r $CLIENT_CERT || ! -r $CLIENT_KEY ]]; then
        fail "client cert or key not readable"
    else
        api_json=$(curl -k -sS --max-time 5 --cert "$CLIENT_CERT" --key "$CLIENT_KEY" "${ENDPOINT}/1.0" || true)
        if printf '%s\n' "$api_json" | grep -q '"auth":"trusted"'; then
            pass "client-cert API auth trusted (${ENDPOINT}/1.0)"
        else
            fail "client-cert API auth did not return trusted (${ENDPOINT}/1.0)"
        fi
    fi
else
    skip "client-cert /1.0 API check (no --client-cert/--client-key provided)"
fi

printf '=== Summary: %d passed, %d failed, %d skipped ===\n' "$pass_count" "$fail_count" "$skip_count"
(( fail_count == 0 ))
